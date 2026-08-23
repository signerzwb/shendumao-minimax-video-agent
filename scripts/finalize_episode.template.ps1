# 粗剪拼接模板（选片 -> 复制到 03_片段 -> 可选 ASR -> ffmpeg 拼接）。
# 用法：powershell -File finalize_episode.template.ps1 <ProjectRoot> <EpisodeTag> <EpisodeTitle> [-SkipAsr]
# EpisodeTag = 批次 transcript 里的结果标签（如 EP1 / J1，对应 "... RESULT" 与 "BATCH_..._DONE"）
param([string]$ProjectRoot = "SET_PROJECT_ROOT", [string]$EpisodeTag = "EP1", [string]$EpisodeTitle = "本集", [switch]$SkipAsr)
$ErrorActionPreference = "Stop"
$project = $ProjectRoot
$ff  = if ($env:FFMPEG_EXE) { $env:FFMPEG_EXE } else { Join-Path $env:COMFYUI_ROOT "models\upscale_video\Topaz Video AI\ffmpeg.exe" }
$ffp = if ($env:FFPROBE_EXE) { $env:FFPROBE_EXE } else { Join-Path $env:COMFYUI_ROOT "models\upscale_video\Topaz Video AI\ffprobe.exe" }
$transcript = Join-Path $project '05_日志\run_batch_transcript.log'
$asrDir = Join-Path $project '05_日志\asr'
$clipsDir = Join-Path $project '03_片段'
$outDir = Join-Path $project '04_剪辑'
New-Item -ItemType Directory -Force -Path $asrDir | Out-Null
New-Item -ItemType Directory -Force -Path $clipsDir | Out-Null
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$text = (Get-Content -Path $transcript -Raw -ErrorAction SilentlyContinue)
if ($null -eq $text -or $text -notmatch ('{0} RESULT|BATCH_{0}_DONE' -f $EpisodeTag)) { Write-Output 'BATCH_NOT_DONE'; exit 1 }
$banner = @($text -split "\r?\n" | Where-Object { $_ -match ('{0} RESULT' -f $EpisodeTag) } | Select-Object -Last 1)
Write-Output ('BANNER: ' + $banner)
function Get-SelectedMp4 {
    param([string]$OutputName)
    $rx = [regex]"(?:Orientation audit passed|manual review required):\s*([^\r\n]+)"
    $ms = [regex]::Matches($text, $rx)
    $hit = $ms | Where-Object { $_.Groups[1].Value -like ("*" + $OutputName + "*") } | Select-Object -Last 1
    if ($hit) { return $hit.Groups[1].Value.Trim() }
    return $null
}
# ---- 本集单元表（按实际改）----
$units = @("U01","U02")
$sel = @()
foreach ($n in $units) {
  $p = Get-SelectedMp4 ($n + "_v1")
  if ($null -eq $p -or -not (Test-Path -LiteralPath $p)) { Write-Output ("MISSING {0} : {1}" -f $n, $p); continue }
  $copy = Join-Path $clipsDir ($n + "_v1.mp4")
  Copy-Item -LiteralPath $p -Destination $copy -Force
  $sel += $copy
  Write-Output ("CLIP {0} <- {1}" -f $n, $p)
}
if ($sel.Count -lt $units.Count) { Write-Output 'ASSEMBLY_ABORTED: missing clips, rerun batch for failed units'; exit 2 }
if (-not $SkipAsr) {
  for ($i = 0; $i -lt $units.Count; $i++) {
    $n = $units[$i]
    $json = Join-Path $asrDir ($n + "_v1.json")
    if (Test-Path -LiteralPath $json) { Write-Output ("ASR-EXISTS {0}" -f $n); continue }
    $payload = '{"audio_path": "' + ($sel[$i] -replace '\\','/') + '", "language": "zh"}'
    try {
      $resp = Invoke-RestMethod -Method Post -Uri $env:ASR_URL -ContentType 'application/json; charset=utf-8' -Body ([System.Text.Encoding]::UTF8.GetBytes($payload)) -TimeoutSec 600
      ($resp | ConvertTo-Json -Depth 10) | Set-Content -LiteralPath $json -Encoding UTF8
      $t = [string]$resp.text
      if ($null -eq $t) { $t = '' }
      $t2 = ($t -replace '\s','')
      Write-Output ("ASR {0} len={1} :: {2}" -f $n, $t2.Length, $t2.Substring(0, [Math]::Min(60, $t2.Length)))
    } catch {
      Write-Output ("ASR-FAIL {0}: {1}" -f $n, $_.Exception.Message)
    }
  }
}
function Get-Dur { param([string]$f) $o = & $ffp -v error -show_entries format=duration -of csv $f; return ([double]($o -join ',').Split(',')[-1]) }
function Has-Audio { param([string]$f) $o = & $ffp -v error -select_streams a -show_entries stream=codec_type -of csv $f; return ([string]$o -match 'audio') }
$files = $sel
$names = $units
$arg = @(); $vIdx = @(); $aIdx = @(); $cur = 0
for ($i = 0; $i -lt $files.Count; $i++) {
  $f = $files[$i]
  if (-not (Test-Path -LiteralPath $f)) { Write-Output ("INPUT-MISSING {0}: {1}" -f $names[$i], $f); exit 3 }
  $hasA = Has-Audio $f
  $arg += '-i'; $arg += $f
  $vIdx += $cur
  if ($hasA) { $aIdx += $cur; $cur += 1 }
  else { Write-Output ("SILENT-AUDIO-FOR {0}" -f $names[$i]); $dur = Get-Dur $f; $arg += '-f','lavfi','-t',([string]$dur),'-i','anullsrc=channel_layout=stereo:sample_rate=48000'; $aIdx += $cur; $cur += 2 }
}
$fc = ''
for ($i = 0; $i -lt $names.Count; $i++) {
  $fc += ('[{0}:v]scale=-2:720,crop=1280:720,setsar=1,fps=24[v{1}]' -f $vIdx[$i], $i) + ';'
  $fc += ('[{0}:a]aformat=sample_rates=48000:channel_layouts=stereo[a{1}]' -f $aIdx[$i], $i) + ';'
}
$fc += ([string]::Join('', @(0..($names.Count-1) | ForEach-Object { "[v$_][a$_]" }))) + ('concat=n={0}:v=1:a=1[vout][aout]' -f $names.Count)
$out = Join-Path $outDir ($EpisodeTitle + '_粗剪.mp4')
$arg += ('-filter_complex', $fc, '-map', '[vout]', '-map', '[aout]', '-c:v', 'h264_nvenc', '-preset', 'p5', '-cq', '20', '-c:a', 'aac', '-b:a', '192k', '-r', '24', '-movflags', '+faststart', '-y', $out)
Write-Output ('FFMPEG: {0} inputs -> {1}' -f $names.Count, $out)
& $ff -hide_banner -loglevel error @arg
if ($LASTEXITCODE -ne 0) { Write-Output ("FFMPEG-FAIL exit={0}" -f $LASTEXITCODE); exit 4 }
$dur = Get-Dur $out
$sz = (Get-Item -LiteralPath $out).Length
Write-Output ("ROUGHCUT_OK {0} dur={1}s size={2}b" -f $out, $dur, $sz)
Write-Output 'FINALIZE_DONE'
