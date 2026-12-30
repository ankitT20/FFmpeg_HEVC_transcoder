# Builds the generated scripts of this repo (run it after changing ReduceVideoQuality.ps1 or a file in src):
#   Merger.ps1            = src\Merger.template.ps1
#                           + functions copied from ReduceVideoQuality.ps1
#   HEVCTranscoderGUI.ps1 = src\HEVCTranscoderGUI.template.ps1 + src\HEVCTranscoderGUI.xaml
#                           + functions copied from ReduceVideoQuality.ps1 and src\Merger.template.ps1
# The generated scripts must work alone (each one is started with "irm ... | iex"), so the functions are copied, not loaded.
#
# Run (from any folder):
#   powershell -NoProfile -ExecutionPolicy Bypass -File src\Build.ps1

$ErrorActionPreference = "Stop"
$repoFolder = Split-Path $PSScriptRoot -Parent

# Functions copied from ReduceVideoQuality.ps1 into Merger.ps1
$MERGER_SHARED_FUNCTIONS = @(
    "Get-FfmpegVersionText", "ConvertTo-FullVersion", "Install-OrUpdateFfmpeg", "Get-IntelGpu",
    "Get-CpuPixelFormat", "Test-GpuDecodesCodec", "Get-InputArgs", "Get-VideoFilter", "Get-VideoEncoderName", "Get-VideoTagArgs",
    "Get-SvtAv1Settings", "Get-VideoEncoderArgs", "Test-OutputHasVideo",
    "Get-LosslessVideoEstimateMB", "Get-VideoQualityCrf", "Get-Preset", "Get-FpsSettings", "Get-LosslessFpsSettings", "Get-VfrFilter", "Get-VfrType",
    "Get-SpeedUpRatioList", "Test-SpeedUpWithoutAudio", "Get-SpeedUpRatio", "Get-AtempoFilter",
    "Get-AudioBitrateKbps", "Get-AudioCodecName", "Get-AudioChannelCount", "Get-AudioChoiceList", "Get-AudioTypeTexts", "Get-MonoTexts",
    "Get-AudioChoiceRules", "Get-AudioArgs", "Get-SizeTargetAudio", "Get-StereoCorrelation", "Invoke-MonoCheck", "Start-MonoCheck",
    "Stop-MonoCheck", "Get-MonoCheckProgressText", "Wait-MonoCheck", "Read-ListChoice", "Get-AudioSettings"
)

# Functions copied from ReduceVideoQuality.ps1 into HEVCTranscoderGUI.ps1
$GUI_SHARED_FUNCTIONS = @(
    "Get-VideoDuration", "Get-FfmpegVersionText", "ConvertTo-FullVersion", "Install-OrUpdateFfmpeg", "Get-HdrType",
    "Get-CpuPixelFormat", "Get-IntelGpu", "Get-AudioBitrateKbps", "Get-AudioCodecName",
    "Get-AudioChannelCount", "Get-AudioChoiceList", "Get-AudioTypeTexts", "Get-MonoTexts", "Get-AudioChoiceRules", "Get-AudioArgs",
    "Get-SizeTargetAudio", "Get-AudioOnlyKbps", "Get-AudioOnlyText", "Get-AudioOnlyCommand", "Get-Under180Text",
    "Get-StereoCorrelation", "Invoke-MonoCheck", "Start-MonoCheck", "Stop-MonoCheck", "Get-MonoCheckProgressText",
    "Test-GpuDecodesCodec", "Get-InputArgs", "Get-VideoFilter", "Get-VideoEncoderName", "Get-VideoTagArgs", "Get-SvtAv1Settings",
    "Get-VideoEncoderArgs", "Test-OutputHasVideo", "Get-ReduceQualityCommand",
    "Get-LosslessVideoEstimateMB", "Get-AudioEstimateMB", "Get-VfrFilter", "Get-SpeedUpRatioList",
    "Test-SpeedUpWithoutAudio", "Get-AtempoFilter", "Get-SpeedUpCommand"
)

# Functions copied from src\Merger.template.ps1 into HEVCTranscoderGUI.ps1 (the merge work, without the questions)
$GUI_MERGE_FUNCTIONS = @(
    "Get-HumanSortKey", "Get-LibraryVideoFiles", "Get-MergeVideoInfo", "Get-MergeGroups", "Get-MostCommonValue",
    "Get-Size1080p", "Get-MergeVideoFormat", "Test-MergeLosslessPossible", "Get-MergeAacBitrateKbps", "Format-DecimalSeconds",
    "Test-Utf8File", "Get-FolderVideoNames", "Get-SubtitleSources", "Get-MergeSubtitleLabels", "ConvertTo-VttMilliseconds",
    "Format-VttTime", "Read-VttFile", "Write-MergeTextFile", "Write-MergedSubtitles", "Write-MergeChapters",
    "Get-Mp4LanguageCode", "Get-FreeMergeOutputBase", "Get-SubtitleFileEnding", "Get-MergeCpuDecodeReason", "Test-MergeNeedsScaling", "Test-MergeOtherSize",
    "Get-MergePartCommands", "Set-MergePartCommands", "Get-MergePlan", "Get-VideoHeaders",
    "Get-MergeJoinCommand", "Remove-MergeParts", "Get-TotalDuration", "Get-MergeLosslessEstimateMB", "Format-VideoCount", "Test-PathInsideFolder",
    "Format-Duration", "Test-MergePartDone", "Get-MergePartWorkSeconds", "Get-MergePartWorkLeft", "New-MergeProgress",
    "Start-MergeWork", "Complete-MergeWork", "Get-MergeSecondsLeft", "Invoke-MergeGroup",
    "Get-MergePartsWithOtherHeaders", "Get-VideoHeaderFields", "Set-MergePartColourFields", "Repair-MergePartColourFields", "Get-MergeStaleParts"
)

# Returns the text of one function: the comment lines right above it, and the function up to its closing "}"
# (every function in these files starts with "function Name {" at the start of a line and ends with "}" at the start of a line)
function Get-FunctionText {
    param (
        [string[]]$lines,
        [string]$functionName,
        [string]$fileName
    )
    $start = [array]::IndexOf($lines, "function $functionName {")
    if ($start -lt 0) {
        throw "Function $functionName not found in $fileName"
    }
    $first = $start
    while ($first -gt 0 -and $lines[$first - 1].StartsWith("#")) {
        $first--
    }
    $end = $start
    while ($lines[$end] -ne "}") {
        $end++
    }
    return ($lines[$first..$end] -join "`n")
}

function Read-SourceLines {
    param (
        [string]$path
    )
    return ([System.IO.File]::ReadAllText($path) -replace "`r`n", "`n").Split("`n")
}

# Writes the generated script: CRLF line ends, plain ASCII without BOM
# ("irm ... | iex" would run a BOM as part of the first command)
function Write-GeneratedScript {
    param (
        [string]$path,
        [string]$text
    )
    if ($text -match "[^\x00-\x7F]") {
        throw "$path would contain a character that is not ASCII: '$($matches[0])'"
    }
    [System.IO.File]::WriteAllText($path, ($text -replace "`n", "`r`n"), (New-Object System.Text.ASCIIEncoding))
    Write-Host "written $path ($($text.Split("`n").Count) lines)"
}

function Get-FunctionsText {
    param (
        [string[]]$lines,
        [string[]]$functionNames,
        [string]$fileName
    )
    return (($functionNames | ForEach-Object { Get-FunctionText -lines $lines -functionName $_ -fileName $fileName }) -join "`n`n")
}

$cliLines = Read-SourceLines -path (Join-Path $repoFolder "ReduceVideoQuality.ps1")
$mergerTemplatePath = Join-Path $PSScriptRoot "Merger.template.ps1"
$mergerLines = Read-SourceLines -path $mergerTemplatePath

# Merger.ps1
$mergerText = ($mergerLines -join "`n").Replace("#{SHARED_FUNCTIONS}", (Get-FunctionsText -lines $cliLines -functionNames $MERGER_SHARED_FUNCTIONS -fileName "ReduceVideoQuality.ps1"))
Write-GeneratedScript -path (Join-Path $repoFolder "Merger.ps1") -text $mergerText

# HEVCTranscoderGUI.ps1
$guiText = ((Read-SourceLines -path (Join-Path $PSScriptRoot "HEVCTranscoderGUI.template.ps1")) -join "`n")
$xamlText = ((Read-SourceLines -path (Join-Path $PSScriptRoot "HEVCTranscoderGUI.xaml")) -join "`n").TrimEnd("`n")
$guiText = $guiText.Replace("#{SHARED_FUNCTIONS}", (Get-FunctionsText -lines $cliLines -functionNames $GUI_SHARED_FUNCTIONS -fileName "ReduceVideoQuality.ps1"))
$guiText = $guiText.Replace("#{MERGE_FUNCTIONS}", (Get-FunctionsText -lines $mergerLines -functionNames $GUI_MERGE_FUNCTIONS -fileName "Merger.template.ps1"))
$guiText = $guiText.Replace("#{XAML}", $xamlText)
Write-GeneratedScript -path (Join-Path $repoFolder "HEVCTranscoderGUI.ps1") -text $guiText
