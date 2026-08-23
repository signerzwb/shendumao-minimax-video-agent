[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$GeneratorScript,
    [Parameter(Mandatory = $true)]
    [string]$AuditScript,
    [string]$Prompt,
    [string[]]$ReferenceImages = @(),
    [string[]]$ReferenceAudios = @(),
    [string]$ReferenceAudioMode = "none",
    [double]$Megapixels = 0.8,
    [string]$AspectRatio = "9:16 (Portrait Widescreen)",
    [double]$DurationSeconds = 8,
    [int]$Steps = 8,
    [Int64]$Seed = -1,
    [string]$CachePreset = "stable",
    [switch]$DisableAcceleration,
    [switch]$UseMemEffSagePatch,
    [switch]$UseGgufUnetOnly,
    [string]$GgufUnetName = "MiniMax-H3-Ref2VA-Q4_K_M.gguf",
    [string]$ClipName = "qwen3-vl-32b-minimax-h3-fp8-comfyui.safetensors",
    [string]$UnetName = "",
    [string]$LoraName = "video\minimax_h3_fl2v_turbo_8step_v1.0_comfyui_bf16.safetensors",
    [string]$ApiUrl = "http://127.0.0.1:8112",
    [string]$OutputName = "H3_local",
    [string]$ComfyRoot = "SET_YOUR_COMFYUI_ROOT",
    [int]$MaxRetries = 3
)

$ErrorActionPreference = "Stop"

function Invoke-Once {
    param([Int64]$UseSeed)

    $splat = @{
        Prompt = $Prompt
        ReferenceImages = $ReferenceImages
        ReferenceAudios = $ReferenceAudios
        ReferenceAudioMode = $ReferenceAudioMode
        Megapixels = $Megapixels
        AspectRatio = $AspectRatio
        DurationSeconds = $DurationSeconds
        Steps = $Steps
        Seed = $UseSeed
        CachePreset = $CachePreset
        ApiUrl = $ApiUrl
        OutputName = $OutputName
        ComfyRoot = $ComfyRoot
    }
    if ($DisableAcceleration) { $splat.DisableAcceleration = $true }
    if ($UseMemEffSagePatch) { $splat.UseMemEffSagePatch = $true }
    if ($UseGgufUnetOnly) {
        $splat.UseGgufUnetOnly = $true
        $splat.GgufUnetName = $GgufUnetName
    }
    if ($ClipName) { $splat.ClipName = $ClipName }
    if ($UnetName) { $splat.UnetName = $UnetName }
    if ($LoraName) { $splat.LoraName = $LoraName }

    $outputText = (& $GeneratorScript @splat 2>&1 | Out-String)
    $outputText = $outputText -replace "\x1b\[[0-9;]*m", ""
    Write-Host $outputText
    $recordMatch = [regex]::Match($outputText, "Run record:\s*(.+?run\.json)")
    if (-not $recordMatch.Success) {
        throw "Could not locate H3 run record in generator output."
    }
    $runPath = $recordMatch.Groups[1].Value.Trim()
    $run = Get-Content -Raw -Encoding UTF8 -LiteralPath $runPath | ConvertFrom-Json
    $videoPath = $run.videos[0].path
    if (-not (Test-Path -LiteralPath $videoPath)) {
        throw "H3 output video not found: $videoPath"
    }
    $env:VIDEO_PATH = $videoPath
    $env:USE_VISION = "1"
    & python -X utf8 $AuditScript
    return @{
        ExitCode = $LASTEXITCODE
        VideoPath = $videoPath
        RunPath = $runPath
    }
}

$attempt = 0
$last = $null
while ($attempt -le $MaxRetries) {
    $useSeed = if ($Seed -lt 0) { [Math]::Abs([DateTime]::UtcNow.Ticks % 9007199254740991) } else { $Seed + $attempt }
    Write-Host "Attempt $($attempt + 1) with seed $useSeed"
    $last = Invoke-Once -UseSeed $useSeed
    if ($last.ExitCode -eq 0) {
        Write-Host "Orientation audit passed: $($last.VideoPath)"
        return
    }
    if ($last.ExitCode -eq 3) {
        Write-Host "Orientation audit inconclusive; manual review required: $($last.VideoPath)"
        return
    }
    Write-Host "Orientation audit failed (exit $($last.ExitCode)). Retrying with a new seed."
    Start-Sleep -Seconds 5
    $attempt++
}

throw "Orientation audit still failing after retries: $($last.VideoPath)"
