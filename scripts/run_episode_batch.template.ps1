# 单集批次模板（resume-safe）。用法：powershell -File run_episode_batch.template.ps1 <ProjectRoot> <SharedAssetsRoot>
# ProjectRoot      = 本集项目根（含 01_提示词 02_音色参考 03_角色资产 04_场景道具 05_日志 tools）
# SharedAssetsRoot = 共享角色/场景/音色资产库（跨集复用的角色图与音色 wav）
# 环境变量 AGENT_TOOLS_ROOT 指向本仓库 scripts 目录
param([string]$ProjectRoot = "SET_PROJECT_ROOT", [string]$SharedAssetsRoot = "SET_SHARED_ASSETS_ROOT")
$ErrorActionPreference = "Continue"
$project = $ProjectRoot
$mbproject = $SharedAssetsRoot
$tools = $env:AGENT_TOOLS_ROOT
$wrapper = Join-Path $tools "h3_generate_with_audit.ps1"
$gen = Join-Path $tools "h3_local_generate.ps1"
$audit = Join-Path $tools "audit_h3_orientation_landscape.py"
$prompts = Join-Path $project "01_提示词"
$voiceDir = Join-Path $project "02_音色参考"
$transcript = Join-Path $project "05_日志\run_batch_transcript.log"
Start-Transcript -Path $transcript -Append

$env:USE_VISION = "1"
$env:USE_FACE = "1"

# ---- 资产路径（按本集实际填写）----
$dai = Join-Path $project "03_角色资产\主角_例_v1_1024.png"
$zz  = Join-Path $mbproject "03_角色资产\01_例_角色A_v1_1024.png"
$bb  = Join-Path $mbproject "03_角色资产\02_例_角色B_v1_1024.png"
$s1  = Join-Path $project "04_场景道具\01_例_场景A_v1_1024.png"
$s2  = Join-Path $project "04_场景道具\02_例_场景B_v1_1024.png"
$zzRef = Join-Path $voiceDir "RefA_v1.wav"
$bbRef = Join-Path $voiceDir "RefB_v1.wav"

function Get-SelectedMp4 {
    param([string]$OutputName)
    if (-not (Test-Path -LiteralPath $transcript)) { return $null }
    $text = ((Get-Content -Path $transcript -ErrorAction SilentlyContinue) | Out-String)
    $rx = [regex]"(?:Orientation audit passed|manual review required):\s*([^\r\n]+)"
    $ms = [regex]::Matches($text, $rx)
    $hit = $ms | Where-Object { $_.Groups[1].Value -like ("*" + $OutputName + "*") } | Select-Object -Last 1
    if ($hit) { return $hit.Groups[1].Value.Trim() }
    return $null
}

function Invoke-Unit {
    param([string]$Unit, [string]$PromptFile, [string[]]$Images, [double]$Seconds, [Int64]$Seed, [string[]]$RefAudio = @())
    $OutputName = $Unit + "_v1"
    $done = Get-SelectedMp4 -OutputName $OutputName
    if ($done) { Write-Output ("SKIP {0}: already selected in transcript: {1}" -f $Unit, $done); return }
    foreach ($ra in $RefAudio) {
        if (-not (Test-Path -LiteralPath $ra)) { throw ("Reference audio missing for {0}: {1}" -f $Unit, $ra) }
    }
    foreach ($im in $Images) {
        if (-not (Test-Path -LiteralPath $im)) { throw ("Reference image missing for {0}: {1}" -f $Unit, $im) }
    }
    $prompt = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $prompts $PromptFile)
    $splat = @{
        GeneratorScript = $gen
        AuditScript = $audit
        Prompt = $prompt
        ReferenceImages = $Images
        Megapixels = 0.8
        AspectRatio = "16:9 (Widescreen)"
        DurationSeconds = $Seconds
        Steps = 8
        Seed = $Seed
        CachePreset = "stable"
        DisableAcceleration = $true
        UseMemEffSagePatch = $true
        ClipName = "qwen3vl_32b_minimax_h3_bf16.safetensors"
        UnetName = "minimax_h3_ref2va_pruned_int8_convrot.safetensors"
        LoraName = "video\minimax_h3_fl2v_turbo_8step_v1.0_comfyui_bf16.safetensors"
        ApiUrl = "http://127.0.0.1:8111"
        OutputName = $OutputName
        ComfyRoot = $env:COMFYUI_ROOT
        MaxRetries = 3
        ReferenceAudioMode = "timbre"
    }
    if ($RefAudio.Count -gt 0) { $splat.ReferenceAudios = $RefAudio }
    & $wrapper @splat
    if (Get-SelectedMp4 -OutputName $OutputName) {
        Write-Output ("UNIT {0} OK" -f $Unit)
    } else {
        Write-Output ("UNIT {0} FAILED - no audit line in transcript; remaining units continue." -f $Unit)
    }
}

# ---- 本集单元表（示例：12 单元。新角色首句单元之后必须插入音色切取门控，见下）----
Invoke-Unit -Unit "U01" -PromptFile "U01_例.txt" -Images @($dai, $zz, $s1) -Seconds 10 -Seed 2026010101 -RefAudio @($zzRef)
# 新角色首次发声的单元跑完后，切音色锚（示例门控）：
# $src = Get-SelectedMp4 -OutputName "U01_v1"
# python -X utf8 (Join-Path $tools "extract_voice_refs.py") $src 5.0 10.0 (Join-Path $voiceDir "Dai_ref_v1.wav")

Invoke-Unit -Unit "U02" -PromptFile "U02_例.txt" -Images @($dai, $zz, $bb, $s2) -Seconds 10 -Seed 2026010102 -RefAudio @($zzRef, $bbRef)

$okN = 0; $badN = 0; $missing = @()
foreach ($n in @("U01","U02")) {
    if (Get-SelectedMp4 -OutputName ($n + "_v1")) { $okN++ } else { $badN++; $missing += $n }
}
Write-Output ("BATCH RESULT: {0} ok, {1} failed: {2}" -f $okN, $badN, ($missing -join ","))
Stop-Transcript
Write-Output "BATCH_DONE"
