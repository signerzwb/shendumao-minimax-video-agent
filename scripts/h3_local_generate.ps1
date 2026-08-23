[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Prompt,

    [string[]]$ReferenceImages = @(),
    [string[]]$ReferenceAudios = @(),
    [string[]]$ReferenceVideos = @(),
    [string[]]$ReferenceVideoAudios = @(),
    [ValidateSet("none", "timbre", "exact_dialogue")]
    [string]$ReferenceAudioMode = "none",
    [double]$Megapixels = 0.3,
    [ValidateSet("1:1 (Square)", "2:3 (Portrait Photo)", "3:2 (Photo)", "3:4 (Portrait Standard)", "4:3 (Standard)", "9:16 (Portrait Widescreen)", "16:9 (Widescreen)", "21:9 (Ultrawide)")]
    [string]$AspectRatio = "16:9 (Widescreen)",
    [double]$DurationSeconds = 5.0,
    [ValidateRange(1, 100)]
    [int]$Steps = 20,
    [Int64]$Seed = -1,
    [ValidateSet("match", "max")]
    [string]$ReferenceImageSize = "match",
    [ValidateSet("stable", "balanced", "fast")]
    [string]$CachePreset = "balanced",
    [switch]$DisableAcceleration,
    [switch]$UseGguf,
    [switch]$UseGgufUnetOnly,
    [int]$MaxReferenceSide = 0,
    [string]$GgufUnetName = "MiniMax-H3-Ref2VA-Q4_K_M.gguf",
    [string]$GgufClipName = "qwen3vl_32b_minimax_h3-Q4_K_M.gguf",
    [ValidateSet("wan", "minimax")]
    [string]$GgufClipType = "wan",
    [string]$ClipName = "qwen3vl_32b_minimax_h3_int8_convrot.safetensors",
    [string]$UnetName = "",
    [string]$LoraName = "",
    [ValidateSet("22", "5", "39", "56")]
    [string]$ContextLength = "22",
    [int]$AudioContextLength = 22,
    [int]$ChainFrom = 0,
    [int]$ChainSaveAs = 0,
    [string]$ChainFolder = "h3_context/clip",
    [switch]$KeepModelsLoaded,
    [switch]$UseMemEffSagePatch,
    [string]$OutputName = "H3_local",
    [string]$ComfyRoot = "SET_YOUR_COMFYUI_ROOT",
    [string]$ApiUrl = "http://127.0.0.1:8111",
    [switch]$ValidateOnly,
    [int]$PollSeconds = 5,
    [int]$TimeoutSeconds = 7200
)

$ErrorActionPreference = "Stop"

Add-Type -AssemblyName System.Drawing -ErrorAction Stop

function Assert-OfficialRef2VAPrompt {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Text,
        [int]$ReferenceImageCount,
        [int]$ReferenceAudioCount
    )

    if ($ReferenceImageCount -eq 0) {
        return
    }

    $requiredSections = @(
        "subject_definitions", "summary", "retention_analysis",
        "detailed_description", "overall_soundscape", "non_diegetic_music"
    )
    $headings = [regex]::Matches($Text, "(?m)^(?<name>[a-z_]+):\s*$")
    $actualSections = @($headings | ForEach-Object { $_.Groups["name"].Value })
    $issues = [System.Collections.Generic.List[string]]::new()

    if ($actualSections.Count -ne $requiredSections.Count -or @($actualSections | Where-Object { $_ -notin $requiredSections }).Count -gt 0) {
        $issues.Add("The prompt may contain only the six official Ref2VA sections: $($requiredSections -join ', ').")
    }
    elseif (($actualSections -join '|') -ne ($requiredSections -join '|')) {
        $issues.Add("Official Ref2VA sections must appear once and in this exact order: $($requiredSections -join ' -> ').")
    }

    $sections = @{}
    for ($index = 0; $index -lt $headings.Count; $index++) {
        $start = $headings[$index].Index + $headings[$index].Length
        $end = if ($index + 1 -lt $headings.Count) { $headings[$index + 1].Index } else { $Text.Length }
        $sections[$headings[$index].Groups["name"].Value] = $Text.Substring($start, $end - $start).Trim()
    }
    foreach ($section in $requiredSections) {
        if ([string]::IsNullOrWhiteSpace($sections[$section])) {
            $issues.Add("$section must not be empty.")
        }
    }

    if ($sections.ContainsKey("summary") -and $sections["summary"] -notmatch "^\[[^\]]+\]\s+") {
        $issues.Add("summary must begin with an official bracketed task type, for example [reference generation].")
    }
    if ($sections.ContainsKey("detailed_description")) {
        $detail = $sections["detailed_description"]
        if ($detail -notmatch "(?s)\[Shot 1\]") {
            $issues.Add("detailed_description must begin its playback plan with [Shot 1].")
        }
        $laterShots = [regex]::Matches($detail, "\[Shot (?<number>[2-9][0-9]*)\](?<body>.*?)((?=\[Shot [0-9]+\])|$)", [System.Text.RegularExpressions.RegexOptions]::Singleline)
        foreach ($shot in $laterShots) {
            if ($shot.Groups["body"].Value -notmatch "^\s*At \d{2}:\d{2}\.\d{3},") {
                $issues.Add("Shot $($shot.Groups['number'].Value) must start with 'At MM:SS.mmm,' immediately after its shot label.")
            }
        }
        if ($detail -match "(?i)\b(lip control rule|production_controls|dialogue_control|audio_policy|silent_rationale|quality_guardrails)\s*:") {
            $issues.Add("Custom production-control sections are not permitted inside detailed_description; use the official six sections only.")
        }
        if ($detail -match "<d>" -and $detail -notmatch "\(S[1-9][0-9]*\)") {
            $issues.Add("Every dialogue or lyric block requires a stable speaker ID such as (S1) in detailed_description.")
        }
    }
    if ($sections.ContainsKey("overall_soundscape") -and $sections["overall_soundscape"] -match "<d>") {
        $issues.Add("overall_soundscape may not repeat dialogue or lyrics; place them only in detailed_description.")
    }
    if ($ReferenceAudioCount -gt 0 -and $sections.ContainsKey("subject_definitions") -and $sections["subject_definitions"] -notmatch "<Audio 1>") {
        $issues.Add("Every supplied reference audio requires a matching <Audio N> definition in subject_definitions.")
    }

    if ($issues.Count -gt 0) {
        throw "Official MiniMax H3 Ref2VA prompt validation failed:`n - $($issues -join "`n - ")"
    }
}

if ($ReferenceImages.Count -gt 9) {
    throw "MiniMax H3 accepts at most 9 reference images."
}
if ($ReferenceAudios.Count -gt 3) {
    throw "MiniMax H3 accepts at most 3 standalone reference audio files."
}
if ($ReferenceVideos.Count -gt 3) {
    throw "MiniMax H3 accepts at most 3 reference videos."
}
if ($ReferenceVideoAudios.Count -gt $ReferenceVideos.Count) {
    throw "ReferenceVideoAudios cannot exceed ReferenceVideos count."
}
# Audio roles, speakers, and exact dialogue must be declared in the official Ref2VA fields.
# Do not inject a second, competing prompt preamble around user-authored structure.
if ($Megapixels -le 0) {
    throw "Megapixels must be greater than zero."
}
if ($DurationSeconds -lt 3 -or $DurationSeconds -gt 15) {
    throw "DurationSeconds must be between 3 and 15."
}
if ($Prompt -match '保持完整一致|保持场景一致') {
    throw "Banned prompt phrase detected: '保持完整一致' / '保持场景一致'. Describe concrete retained attributes and allow crop/recomposition to the target aspect ratio."
}
if ($ChainFrom -lt 0 -or $ChainSaveAs -lt 0) {
    throw "ChainFrom and ChainSaveAs must be zero or positive."
}
if (($ChainFrom -gt 0 -or $ChainSaveAs -gt 0) -and [string]::IsNullOrWhiteSpace($ChainFolder)) {
    throw "ChainFolder is required when ChainFrom or ChainSaveAs is set."
}

Assert-OfficialRef2VAPrompt -Text $Prompt -ReferenceImageCount $ReferenceImages.Count -ReferenceAudioCount ($ReferenceAudios.Count + $ReferenceVideoAudios.Count)
if ($ValidateOnly) {
    Write-Host "PASS Official MiniMax H3 Ref2VA prompt validation."
    return
}
if ($ChainFrom -gt 0 -and $ChainSaveAs -gt 0 -and $ChainSaveAs -le $ChainFrom) {
    throw "ChainSaveAs must be greater than ChainFrom (save the current clip as the next slot)."
}

$fixturePath = Join-Path $ComfyRoot "user\h3_regression\fixtures\h3_r2v_api_fixture.json"
if (-not (Test-Path -LiteralPath $fixturePath)) {
    throw "H3 API fixture was not found: $fixturePath"
}

try {
    $queue = Invoke-RestMethod -Uri "$ApiUrl/queue" -TimeoutSec 15
} catch {
    throw "ComfyUI is not reachable at $ApiUrl. Start the local server first. $($_.Exception.Message)"
}
if (@($queue.queue_running).Count -gt 0 -or @($queue.queue_pending).Count -gt 0) {
    throw "ComfyUI already has active or pending work. Wait for it to finish before submitting another H3 task."
}

$runId = "{0}_{1}" -f (Get-Date -Format "yyyyMMdd_HHmmss"), $PID
$toolRoot = Split-Path -Parent $PSCommandPath
$runDir = Join-Path $toolRoot "runs\$runId"
$inputSubfolder = "h3_local/$runId"
$inputDir = Join-Path $ComfyRoot ("input\" + ($inputSubfolder -replace "/", "\"))
New-Item -ItemType Directory -Force -Path $runDir, $inputDir | Out-Null

if ($Seed -lt 0) {
    $Seed = [Math]::Abs([DateTime]::UtcNow.Ticks % 9007199254740991)
}

function Copy-ReferenceFile {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SourcePath,
        [Parameter(Mandatory = $true)]
        [string]$Prefix
    )

    $resolved = (Resolve-Path -LiteralPath $SourcePath).Path
    $destinationName = "{0}_{1}" -f $Prefix, [IO.Path]::GetFileName($resolved)
    $destinationPath = Join-Path $inputDir $destinationName

    $resized = $false
    $isImage = $resolved -match '\.(png|jpe?g|webp|bmp)$'
    if ($MaxReferenceSide -gt 0 -and $isImage) {
        $sourceImage = [System.Drawing.Image]::FromFile($resolved)
        try {
            $maxSide = [Math]::Max($sourceImage.Width, $sourceImage.Height)
            if ($maxSide -gt $MaxReferenceSide) {
                $scale = [double]$MaxReferenceSide / $maxSide
                $newWidth = [Math]::Max(2, [Math]::Round($sourceImage.Width * $scale))
                $newHeight = [Math]::Max(2, [Math]::Round($sourceImage.Height * $scale))
                $newWidth -= $newWidth % 2
                $newHeight -= $newHeight % 2

                $destinationPath = [IO.Path]::ChangeExtension($destinationPath, ".png")
                $destinationName = [IO.Path]::GetFileName($destinationPath)
                $bitmap = New-Object System.Drawing.Bitmap($newWidth, $newHeight)
                try {
                    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
                    try {
                        $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
                        $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
                        $graphics.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
                        $graphics.DrawImage($sourceImage, 0, 0, $newWidth, $newHeight)
                        $bitmap.Save($destinationPath, [System.Drawing.Imaging.ImageFormat]::Png)
                    } finally {
                        $graphics.Dispose()
                    }
                } finally {
                    $bitmap.Dispose()
                }
                $resized = $true
            }
        } finally {
            $sourceImage.Dispose()
        }
    }

    if (-not $resized) {
        Copy-Item -LiteralPath $resolved -Destination $destinationPath -Force
    }
    return "$inputSubfolder/$destinationName"
}

function Copy-ReferenceVideoFile {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SourcePath,
        [Parameter(Mandatory = $true)]
        [string]$Prefix
    )

    $resolved = (Resolve-Path -LiteralPath $SourcePath).Path
    $destinationName = "{0}_{1}" -f $Prefix, [IO.Path]::GetFileName($resolved)
    $destinationPath = Join-Path $inputDir $destinationName
    Copy-Item -LiteralPath $resolved -Destination $destinationPath -Force
    return "$inputSubfolder/$destinationName"
}

function Test-VideoHasAudio {
    param([Parameter(Mandatory = $true)][string]$Path)

    $ffprobe = if ($env:FFPROBE_EXE) { $env:FFPROBE_EXE } else { Join-Path $ComfyRoot "models\upscale_video\Topaz Video AI\ffprobe.exe" }
    if (-not (Test-Path -LiteralPath $ffprobe)) {
        return $false
    }
    try {
        $probe = & $ffprobe -v error -select_streams a -show_entries stream=codec_type -of json $Path 2>$null | Out-String
        $parsed = $probe | ConvertFrom-Json
        return @($parsed.streams).Count -gt 0
    } catch {
        return $false
    }
}

function Add-GraphNode {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Graph,
        [Parameter(Mandatory = $true)]
        [string]$NodeId,
        [Parameter(Mandatory = $true)]
        [string]$ClassType,
        [Parameter(Mandatory = $true)]
        [object]$Inputs,
        [string]$Title = ""
    )

    if ($null -ne $Graph.PSObject.Properties[$NodeId]) {
        $Graph.PSObject.Properties.Remove($NodeId)
    }
    $node = [ordered]@{
        inputs = $Inputs
        class_type = $ClassType
    }
    if (-not [string]::IsNullOrWhiteSpace($Title)) {
        $node._meta = [ordered]@{ title = $Title }
    }
    $Graph | Add-Member -NotePropertyName $NodeId -NotePropertyValue ([pscustomobject]$node)
}

function Get-HistoryEntry {
    param([string]$PromptId)

    $history = Invoke-RestMethod -Uri "$ApiUrl/history/$PromptId" -TimeoutSec 120
    $property = $history.PSObject.Properties[$PromptId]
    if ($null -eq $property) {
        return $null
    }
    return $property.Value
}

function Release-H3Resources {
    if ($KeepModelsLoaded.IsPresent) {
        return [pscustomobject]@{ requested = $false; reason = "keep_models_loaded" }
    }

    try {
        $releaseBody = @{ unload_models = $true; free_memory = $true } | ConvertTo-Json -Compress
        Invoke-RestMethod -Method Post -Uri "$ApiUrl/free" -ContentType "application/json; charset=utf-8" -Body $releaseBody -TimeoutSec 90 | Out-Null
        return [pscustomobject]@{ requested = $true; succeeded = $true }
    } catch {
        # The completed video remains valid even if an already-unhealthy server cannot release memory.
        return [pscustomobject]@{ requested = $true; succeeded = $false; error = $_.Exception.Message }
    }
}

$graph = Get-Content -LiteralPath $fixturePath -Raw -Encoding utf8 | ConvertFrom-Json
foreach ($requiredNodeId in @("92", "115", "119", "120", "123", "124", "125", "126", "127", "128", "129", "130", "131", "132", "136", "137", "138")) {
    if ($null -eq $graph.PSObject.Properties[$requiredNodeId]) {
        throw "The H3 fixture is missing required node $requiredNodeId."
    }
}

if (-not [string]::IsNullOrWhiteSpace($UnetName) -and -not $UseGguf -and -not $UseGgufUnetOnly) {
    $graph.'127'.inputs.unet_name = $UnetName
}

if (-not [string]::IsNullOrWhiteSpace($ClipName) -and -not $UseGguf) {
    $graph.'128'.inputs.clip_name = $ClipName
}

if (-not [string]::IsNullOrWhiteSpace($LoraName)) {
    Add-GraphNode -Graph $graph -NodeId "148" -ClassType "LoraLoaderModelOnly" -Inputs ([pscustomobject]@{
        lora_name = $LoraName
        strength_model = 1.0
        model = @("127", 0)
    }) -Title "LoRA Loader"
}

if ($UseGguf -or $UseGgufUnetOnly) {
    $graph.'127' = [pscustomobject]@{
        inputs = [pscustomobject]@{ unet_name = $GgufUnetName }
        class_type = "UnetLoaderGGUF"
    }
    if ($UseGguf) {
        $graph.'128' = [pscustomobject]@{
            inputs = [pscustomobject]@{ clip_name = $GgufClipName; type = $GgufClipType }
            class_type = "CLIPLoaderGGUF"
        }
    }
    if ($null -eq $graph.PSObject.Properties["142"]) {
        Add-GraphNode -Graph $graph -NodeId "142" -ClassType "PathchSageAttentionKJ" -Inputs ([pscustomobject]@{
            sage_attention = "auto"
            allow_compile = $true
            model = @("127", 0)
        }) -Title "Patch Sage Attention KJ"
    } else {
        $graph.'142'.inputs.model = @("127", 0)
    }
}

$graph.'115'.inputs.aspect_ratio = $AspectRatio
$graph.'115'.inputs.megapixels = $Megapixels
$graph.'124'.inputs.scheduler = "simple"
$graph.'124'.inputs.steps = $Steps
$graph.'129'.inputs.noise_seed = $Seed
$graph.'132'.inputs.value = $DurationSeconds
$graph.'136'.inputs.ref_image_size = $ReferenceImageSize
$graph.'138'.inputs.value = $Prompt

$safeOutputName = $OutputName -replace '[\\/:*?"<>|]', '_'
$graph.'92'.inputs.filename_prefix = "video/H3_local/$runId/$safeOutputName"

if ($DisableAcceleration) {
    if ($null -ne $graph.PSObject.Properties["143"]) {
        $graph.PSObject.Properties.Remove("143")
    }
    $modelSource = if (-not [string]::IsNullOrWhiteSpace($LoraName)) { @("148", 0) } else { @("127", 0) }
    $graph.'124'.inputs.model = $modelSource
    $graph.'126'.inputs.model = $modelSource
    if ($UseMemEffSagePatch) {
        Add-GraphNode -Graph $graph -NodeId "149" -ClassType "MiniMaxH3MemoryEfficientSageAttentionPatch" -Inputs ([pscustomobject]@{
            model = $modelSource
        }) -Title "MiniMax H3 Mem Eff Sage Attention Patch"
        $graph.'124'.inputs.model = @("149", 0)
        $graph.'126'.inputs.model = @("149", 0)
    }
} else {
    # Use the current combined SageAttention + FirstBlockCache node from the local plugin.
    $objectInfo = Invoke-RestMethod -Uri "$ApiUrl/object_info" -TimeoutSec 60
    if ($null -eq $objectInfo.H3CombinedAcceleration) {
        throw "H3CombinedAcceleration is not available. Restart ComfyUI after installing or updating the H3 acceleration plugin."
    }
    $sageInputName = "Sage" + ([string][char]0x6A21) + ([string][char]0x5F0F)
    $cacheInputName = ([string][char]0x7F13) + ([string][char]0x5B58) + ([string][char]0x6863) + ([string][char]0x4F4D)
    $autoMode = (([string][char]0x81EA) + ([string][char]0x52A8) + " Auto" + ([string][char]0xFF08) + ([string][char]0x63A8) + ([string][char]0x8350) + " Recommended" + ([string][char]0xFF09))
    $cacheValues = @{
        stable = (([string][char]0x7A33) + ([string][char]0x5B9A) + " Stable")
        balanced = (([string][char]0x5747) + ([string][char]0x8861) + " Balanced")
        fast = (([string][char]0x5FEB) + ([string][char]0x901F) + " Fast")
    }
    $combinedInputs = [ordered]@{
        model = if (-not [string]::IsNullOrWhiteSpace($LoraName)) { @("148", 0) } else { @("127", 0) }
        verbose = $true
        report_tag = $runId
    }
    $combinedInputs[$sageInputName] = $autoMode
    $combinedInputs[$cacheInputName] = $cacheValues[$CachePreset]
    $combinedSchema = $objectInfo.H3CombinedAcceleration.input.optional
    if ($null -ne $combinedSchema) {
        $optionalNames = @($combinedSchema.PSObject.Properties.Name)
        $solModeName = @($optionalNames | Where-Object { $_ -like "*Sol-Attn*Mode*" })[0]
        $sinkName = @($optionalNames | Where-Object { $_ -like "*Conditioning sink*" })[0]
        $reorderName = @($optionalNames | Where-Object { $_ -like "*Token reorder*" })[0]
        $curveName = @($optionalNames | Where-Object { $_ -like "*Morton curve*" })[0]
        $int8Name = @($optionalNames | Where-Object { $_ -like "*INT8 QK*" })[0]

        if ($solModeName) {
            $combinedInputs[$solModeName] = @($combinedSchema.PSObject.Properties[$solModeName].Value[0] | Where-Object { $_ -like "*Disabled*" })[0]
        }
        if ($sinkName) {
            $combinedInputs[$sinkName] = $combinedSchema.PSObject.Properties[$sinkName].Value[0][0]
        }
        if ($reorderName) {
            $combinedInputs[$reorderName] = $false
        }
        if ($curveName) {
            $combinedInputs[$curveName] = @($combinedSchema.PSObject.Properties[$curveName].Value[0] | Where-Object { $_ -like "2d_frame*" })[0]
        }
        if ($int8Name) {
            $combinedInputs[$int8Name] = $false
        }
    }
    Add-GraphNode -Graph $graph -NodeId "143" -ClassType "H3CombinedAcceleration" -Inputs ([pscustomobject]$combinedInputs) -Title "H3 Combined Acceleration V2"
    $graph.'124'.inputs.model = @("143", 0)
    $graph.'126'.inputs.model = @("143", 0)
}

$referenceInputs = $graph.'136'.inputs
foreach ($propertyName in @($referenceInputs.PSObject.Properties.Name)) {
    if ($propertyName -like "ref_images.*" -or $propertyName -like "ref_videos.*" -or $propertyName -like "ref_video_audios.*" -or $propertyName -like "ref_audios.*") {
        $referenceInputs.PSObject.Properties.Remove($propertyName)
    }
}

$imageMappings = @()
for ($index = 0; $index -lt $ReferenceImages.Count; $index++) {
    $relativePath = Copy-ReferenceFile -SourcePath $ReferenceImages[$index] -Prefix ("picture_{0:D2}" -f ($index + 1))
    $nodeId = if ($index -eq 0) { "137" } else { [string](200 + $index) }
    if ($index -eq 0) {
        $graph.'137'.inputs.image = $relativePath
    } else {
        Add-GraphNode -Graph $graph -NodeId $nodeId -ClassType "LoadImage" -Inputs ([pscustomobject]@{ image = $relativePath }) -Title ("Reference Picture {0}" -f ($index + 1))
    }
    $inputName = "ref_images.ref_image_$index"
    $referenceInputs | Add-Member -NotePropertyName $inputName -NotePropertyValue @($nodeId, 0)
    $imageMappings += [pscustomobject]@{
        tag = "<Picture $($index + 1)>"
        source = (Resolve-Path -LiteralPath $ReferenceImages[$index]).Path
        comfy_input = $relativePath
    }
}

$videoMappings = @()
for ($index = 0; $index -lt $ReferenceVideos.Count; $index++) {
    $relativeVideo = Copy-ReferenceVideoFile -SourcePath $ReferenceVideos[$index] -Prefix ("video_{0:D2}" -f ($index + 1))
    $loadVideoId = [string](400 + $index)
    $componentsId = [string](410 + $index)
    Add-GraphNode -Graph $graph -NodeId $loadVideoId -ClassType "LoadVideo" -Inputs ([pscustomobject]@{ file = $relativeVideo }) -Title ("Reference Video {0}" -f ($index + 1))
    Add-GraphNode -Graph $graph -NodeId $componentsId -ClassType "GetVideoComponents" -Inputs ([pscustomobject]@{ video = @($loadVideoId, 0) }) -Title ("Reference Video {0} Components" -f ($index + 1))

    $inputName = "ref_videos.ref_video_$index"
    $referenceInputs | Add-Member -NotePropertyName $inputName -NotePropertyValue @($componentsId, 0)

    $audioTag = $null
    if ($ReferenceVideoAudios.Count -gt $index -and -not [string]::IsNullOrWhiteSpace($ReferenceVideoAudios[$index])) {
        $relativeAudio = Copy-ReferenceFile -SourcePath $ReferenceVideoAudios[$index] -Prefix ("video_audio_{0:D2}" -f ($index + 1))
        $audioNodeId = [string](420 + $index)
        Add-GraphNode -Graph $graph -NodeId $audioNodeId -ClassType "LoadAudio" -Inputs ([pscustomobject]@{ audio = $relativeAudio }) -Title ("Reference Video {0} Audio" -f ($index + 1))
        $audioInputName = "ref_video_audios.ref_video_audio_$index"
        $referenceInputs | Add-Member -NotePropertyName $audioInputName -NotePropertyValue @($audioNodeId, 0)
        $audioTag = "<Audio $($index + 1)>"
    } elseif (Test-VideoHasAudio -Path $ReferenceVideos[$index]) {
        $audioInputName = "ref_video_audios.ref_video_audio_$index"
        $referenceInputs | Add-Member -NotePropertyName $audioInputName -NotePropertyValue @($componentsId, 1)
        $audioTag = "<Audio $($index + 1)>"
    }

    $videoMappings += [pscustomobject]@{
        tag = "<Video $($index + 1)>"
        audio_tag = $audioTag
        source = (Resolve-Path -LiteralPath $ReferenceVideos[$index]).Path
        comfy_input = $relativeVideo
    }
}

$audioMappings = @()
for ($index = 0; $index -lt $ReferenceAudios.Count; $index++) {
    $relativePath = Copy-ReferenceFile -SourcePath $ReferenceAudios[$index] -Prefix ("audio_{0:D2}" -f ($index + 1))
    $nodeId = [string](300 + $index)
    Add-GraphNode -Graph $graph -NodeId $nodeId -ClassType "LoadAudio" -Inputs ([pscustomobject]@{ audio = $relativePath }) -Title ("Reference Audio {0}" -f ($index + 1))
    $inputName = "ref_audios.ref_audio_$index"
    $referenceInputs | Add-Member -NotePropertyName $inputName -NotePropertyValue @($nodeId, 0)
    $audioMappings += [pscustomobject]@{
        tag = "<Audio $($index + 1)>"
        source = (Resolve-Path -LiteralPath $ReferenceAudios[$index]).Path
        comfy_input = $relativePath
    }
}

$chainActive = $ChainSaveAs -gt 0
$chainInfo = [ordered]@{
    active = $chainActive
    chain_from = $ChainFrom
    chain_save_as = $ChainSaveAs
    folder = $ChainFolder
    context_length = $ContextLength
    audio_context_length = $AudioContextLength
    latent_path = $null
}

if ($ChainFrom -gt 0) {
    $objectInfo = Invoke-RestMethod -Uri "$ApiUrl/object_info" -TimeoutSec 60
    foreach ($classType in @("MiniMaxH3MotionContextLoadLatent", "MiniMaxH3MotionContext", "MiniMaxH3MotionContextTrim")) {
        if ($null -eq $objectInfo.$classType) {
            throw "$classType is not registered. Install ComfyUI-H3-Motion-Context into custom_nodes and restart ComfyUI before using chain mode."
        }
    }

    Add-GraphNode -Graph $graph -NodeId "500" -ClassType "MiniMaxH3MotionContextLoadLatent" -Inputs ([pscustomobject]@{
        latent_path = $ChainFolder
        clip_index = $ChainFrom
    }) -Title "H3 Motion Context Load Latent"

    Add-GraphNode -Graph $graph -NodeId "501" -ClassType "MiniMaxH3MotionContext" -Inputs ([pscustomobject]@{
        conditioning = @("136", 0)
        vae = @("119", 0)
        latent = @("136", 1)
        context_length = $ContextLength
        audio_context_length = $AudioContextLength
        context_latent = @("500", 0)
    }) -Title "H3 Motion Context"

    Add-GraphNode -Graph $graph -NodeId "502" -ClassType "MiniMaxH3MotionContextTrim" -Inputs ([pscustomobject]@{
        images = @("122", 0)
        audio = @("121", 0)
        trim_frames = @("501", 1)
        fps = 24.0
        match_tail = $true
    }) -Title "H3 Motion Context Trim"

    $graph.'126'.inputs.conditioning = @("501", 0)
    $graph.'130'.inputs.images = @("502", 0)
    $graph.'130'.inputs.audio = @("502", 1)
}

if ($chainActive) {
    Add-GraphNode -Graph $graph -NodeId "503" -ClassType "MiniMaxH3MotionContextSaveLatent" -Inputs ([pscustomobject]@{
        latent = @("125", 0)
        filename_prefix = "$ChainFolder/clip"
        clip_index = $ChainSaveAs
    }) -Title "H3 Motion Context Save Latent"

    $chainInfo.latent_path = Join-Path (Join-Path $ComfyRoot ("output\" + ($ChainFolder -replace "/", "\"))) ("clip_{0:D5}.safetensors" -f $ChainSaveAs)
}

$run = [ordered]@{
    run_id = $runId
    status = "prepared"
    requested_at_utc = [DateTime]::UtcNow.ToString("o")
    api_url = $ApiUrl
    megapixels = $Megapixels
    duration_seconds = $DurationSeconds
    steps = $Steps
    seed = $Seed
    reference_image_size = $ReferenceImageSize
    reference_audio_mode = $ReferenceAudioMode
    cache_preset = $CachePreset
    acceleration_enabled = -not $DisableAcceleration.IsPresent
    chain = $chainInfo
    prompt_text = $Prompt
    image_mappings = $imageMappings
    video_mappings = $videoMappings
    audio_mappings = $audioMappings
    prompt = $graph
}
$runPath = Join-Path $runDir "run.json"
$run | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $runPath -Encoding utf8
$Prompt | Set-Content -LiteralPath (Join-Path $runDir "prompt.txt") -Encoding utf8

$payload = [pscustomobject]@{
    prompt = $graph
    client_id = "h3-local-generator"
}
$payloadJson = $payload | ConvertTo-Json -Depth 100 -Compress
$payloadBytes = [Text.Encoding]::UTF8.GetBytes($payloadJson)
$started = [DateTime]::UtcNow
$submitted = Invoke-RestMethod -Method Post -Uri "$ApiUrl/prompt" -ContentType "application/json; charset=utf-8" -Body $payloadBytes -TimeoutSec 60
if ([string]::IsNullOrWhiteSpace($submitted.prompt_id)) {
    throw "ComfyUI did not return a prompt_id: $($submitted | ConvertTo-Json -Compress)"
}

$run.prompt_id = $submitted.prompt_id
$run.status = "running"
$run.started_at_utc = $started.ToString("o")
$run | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $runPath -Encoding utf8
Write-Host "Submitted H3 task: $($submitted.prompt_id)"
Write-Host "Run record: $runPath"
Write-Output "Run record: $runPath"

$deadline = $started.AddSeconds($TimeoutSeconds)
$entry = $null
do {
    $entry = Get-HistoryEntry -PromptId $submitted.prompt_id
    if ($null -ne $entry -and ($entry.status.completed -or $entry.status.status_str -eq "error")) {
        break
    }
    Start-Sleep -Seconds $PollSeconds
} while ([DateTime]::UtcNow -lt $deadline)

if ($null -eq $entry -or (-not $entry.status.completed -and $entry.status.status_str -ne "error")) {
    $run.status = "timeout"
    $run.finished_at_utc = [DateTime]::UtcNow.ToString("o")
    $run | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $runPath -Encoding utf8
    throw "H3 task timed out after $TimeoutSeconds seconds. The task may still be running in ComfyUI."
}

$finished = [DateTime]::UtcNow
$videos = @()
if ($entry.outputs.'92'.images) {
    foreach ($item in $entry.outputs.'92'.images) {
        $relative = if ([string]::IsNullOrWhiteSpace($item.subfolder)) { $item.filename } else { Join-Path $item.subfolder $item.filename }
        $path = Join-Path $ComfyRoot "output\$relative"
        $exists = Test-Path -LiteralPath $path
        $bytes = if ($exists) { (Get-Item -LiteralPath $path).Length } else { 0 }
        $videos += [pscustomobject]@{
            path = $path
            exists = $exists
            bytes = $bytes
            valid = ($exists -and $bytes -gt 1024)
        }
    }
}

$run.status = $entry.status.status_str
$run.finished_at_utc = $finished.ToString("o")
$run.elapsed_seconds = [Math]::Round(($finished - $started).TotalSeconds, 2)
$run.comfy_messages = $entry.status.messages
$run.videos = $videos
$run.resource_release = Release-H3Resources
$run | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $runPath -Encoding utf8

if ($entry.status.status_str -ne "success" -or -not ($videos | Where-Object { $_.valid })) {
    throw "H3 task failed or produced no valid video. See $runPath"
}

Write-Host "Completed in $($run.elapsed_seconds) seconds."
$videos | Format-Table -AutoSize

