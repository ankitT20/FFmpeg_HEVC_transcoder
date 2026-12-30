# HEVC Transcoder (GUI)
# Window version of ReduceVideoQuality.ps1 and Merger.ps1: same options, same ffmpeg commands, output is tuned 8-bit HEVC.
# AV1 (the Codec option of every tab) is only in this window: av1_qsv on the Intel GPU if it encodes AV1, else SVT-AV1 on the CPU.
#
# HEVCTranscoderGUI.ps1 is built by src\Build.ps1 from src\HEVCTranscoderGUI.template.ps1, src\HEVCTranscoderGUI.xaml
# and functions copied from ReduceVideoQuality.ps1 and src\Merger.template.ps1. To change it, change those files and run src\Build.ps1.
#
# Run (Windows PowerShell):
#   Set-ExecutionPolicy Bypass -Scope Process -Force; irm https://raw.githubusercontent.com/ankitT20/FFmpeg_HEVC_transcoder/refs/heads/main/HEVCTranscoderGUI.ps1 | iex
#
# The window (theme system, styles, top bar, popups) is based on winutil by Chris Titus Tech:
#   https://github.com/ChrisTitusTech/winutil
#   MIT License, Copyright (c) 2022 CT Tech Group LLC
#   Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated
#   documentation files (the "Software"), to deal in the Software without restriction, including without limitation
#   the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to
#   permit persons to whom the Software is furnished to do so, subject to the following conditions:
#   The above copyright notice and this permission notice shall be included in all copies or substantial portions of
#   the Software.
#   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE
#   WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
#   COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
#   OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

# Minimum FFmpeg version for this script, format "major.minor" or "major.minor.patch" (update this every few months)
# At startup FFmpeg is updated only if the installed version is older than this
$REQUIRED_FFMPEG_VER = "9.1"

$APP_VERSION = "1.1.0"
$GITHUB_URL = "https://github.com/ankitT20/FFmpeg_HEVC_transcoder"
$GUI_SCRIPT_URL = "https://raw.githubusercontent.com/ankitT20/FFmpeg_HEVC_transcoder/refs/heads/main/HEVCTranscoderGUI.ps1"
$SETTINGS_FILE = Join-Path $env:APPDATA "HEVCTranscoder\settings.json"


#region ===== Shared encoding functions =====
# Copied unchanged from ReduceVideoQuality.ps1, so both scripts build exactly the same ffmpeg commands.
# When one of these functions is changed in ReduceVideoQuality.ps1, copy it here too.
#{SHARED_FUNCTIONS}
#endregion


#region ===== Choices (the questions of ReduceVideoQuality.ps1, as lists for the window) =====
# Each list keeps the text and order of the matching question in ReduceVideoQuality.ps1,
# and the values are the same values the text mode returns for each answer

# Video quality (Get-VideoQualityCrf): Crf 0 = Lossless, Crf -1 = Custom CRF (typed in the CRF box)
$QUALITY_CHOICES = @(
    @{ Text = "Good (Recommended, CRF 28)"; Crf = 28 },
    @{ Text = "Normal (CRF 32)";            Crf = 32 },
    @{ Text = "Low (CRF 35)";               Crf = 35 },
    @{ Text = "Lossless";                   Crf = 0 },
    @{ Text = "Custom CRF";                 Crf = -1 }
)

# FPS (Get-FpsSettings): the VFR choices (Vfr = $true) get their filter from Get-VfrFilter with FpsCap and the VFR type
$FPS_CHOICES = @(
    @{ Text = "Original";                                       Args = "";              Vfr = $false; FpsCap = 0 },
    @{ Text = "60 (if original has less, original is kept)";    Args = "-fpsmax 60";    Vfr = $false; FpsCap = 0 },
    @{ Text = "30";                                             Args = "-r 30";         Vfr = $false; FpsCap = 0 },
    @{ Text = "24";                                             Args = "-r 24";         Vfr = $false; FpsCap = 0 },
    @{ Text = "VFR (not recommended)";                          Args = "-fps_mode vfr"; Vfr = $true;  FpsCap = 0 },
    @{ Text = "VFR cap to 60";                                  Args = "-fps_mode vfr"; Vfr = $true;  FpsCap = 60 },
    @{ Text = "VFR cap to 30";                                  Args = "-fps_mode vfr"; Vfr = $true;  FpsCap = 30 },
    @{ Text = "VFR cap to 24";                                  Args = "-fps_mode vfr"; Vfr = $true;  FpsCap = 24 }
)

# VFR type (Get-VfrType), only shown for the VFR choices of FPS
$VFR_TYPE_CHOICES = @(
    @{ Text = "Movie";            Type = "movie";  Note = "VFR type Movie: removes only frames that are exactly the same as the previous one." },
    @{ Text = "Screen recording"; Type = "screen"; Note = "VFR type Screen recording: also removes frames that are nearly the same as the previous one, e.g. a still screen." }
)

# FPS for Lossless (Get-LosslessFpsSettings): frames are only dropped, never duplicated
$LOSSLESS_FPS_CHOICES = @(
    @{ Text = "Original (every frame kept)"; Args = "-fps_mode passthrough"; Filter = "" },
    @{ Text = "Max 60";                      Args = "-fps_mode vfr";         Filter = "fps=60,mpdecimate=hi=0:lo=0:frac=0" },
    @{ Text = "Max 30";                      Args = "-fps_mode vfr";         Filter = "fps=30,mpdecimate=hi=0:lo=0:frac=0" },
    @{ Text = "Max 24";                      Args = "-fps_mode vfr";         Filter = "fps=24,mpdecimate=hi=0:lo=0:frac=0" }
)

# HDR (Get-HdrMode), only shown if the video is HDR
$HDR_CHOICES = @(
    @{ Text = "Keep HDR, output 10-bit HEVC";                         Mode = "keep" },
    @{ Text = "Convert to SDR with tone mapping, output 8-bit HEVC";  Mode = "tonemap" }
)

# Include audio (Get-AudioChoice)
$AUDIO_INCLUDE_CHOICES = @("With audio", "Without audio")

# "Use mono?", "Type of audio?" and the Audio list come from the shared functions Get-MonoTexts, Get-AudioTypeTexts,
# Get-AudioChoiceList and Get-AudioChoiceRules (the same texts and rules as the text mode)

# Codec: HEVC, or AV1 (Get-VideoEncoderArgs)
$CODEC_CHOICES = @(
    @{ Text = "HEVC (H.265)";                                       Codec = "hevc" },
    @{ Text = "AV1 (newer: older phones and TVs may not play it)";  Codec = "av1" }
)

# Mode of the WhatsApp 180MB tab: Normal = 2-pass to 180MB; Detailed = speed up first, 2-pass only if it is over 180MB
# Input File Size = 2-pass to the size in the Target size box
$WHATSAPP_MODE_CHOICES = @("Normal (2-pass to 180MB)", "Detailed (choose speed up, quality and audio, then 180MB)", "Input File Size (type the target size in MB, 2-pass)")

# Video quality for AV1: CRF 0 to 63 for SVT-AV1 (higher CRF = smaller file, lower quality), Good = 35 = the default CRF of
# SVT-AV1; Crf -1 = Custom CRF (typed in the CRF box); no Lossless (only HEVC lossless is proven)
$AV1_QUALITY_CHOICES = @(
    @{ Text = "Good (Recommended, CRF 35)"; Crf = 35 },
    @{ Text = "Normal (CRF 45)";            Crf = 45 },
    @{ Text = "Low (CRF 55)";               Crf = 55 },
    @{ Text = "Custom CRF";                 Crf = -1 }
)
# Preset texts of AV1 on the CPU (Get-SvtAv1Settings)
$AV1_PRESET_TEXTS = @("Medium (default, recommended, SVT-AV1 preset 6)", "Slow (SVT-AV1 preset 4, takes longer)")
# HDR: same order and modes as $HDR_CHOICES, with "AV1" in the text
$AV1_HDR_CHOICES = @(
    @{ Text = "Keep HDR, output 10-bit AV1";                         Mode = "keep" },
    @{ Text = "Convert to SDR with tone mapping, output 8-bit AV1";  Mode = "tonemap" }
)

# Modes = the tabs. The WhatsApp tab has 2 modes (Get-SelectedMode): "WhatsApp" = 2-pass (normal, or Input File Size:
# Test-TargetSizeSelected), "WhatsAppDetailed"
$MODES = @{
    Reduce   = @{ Tab = "ModeReduceTab" }
    SpeedUp  = @{ Tab = "ModeSpeedUpTab" }
    WhatsApp = @{ Tab = "ModeWhatsAppTab" }
    Merge    = @{ Tab = "ModeMergeTab" }
}
$MODE_DESCRIPTIONS = @{
    Reduce           = "HEVC or AV1 at the chosen quality (CRF), or lossless (HEVC)."
    SpeedUp          = "Speeds up video and audio by the ratio."
    WhatsApp         = "WhatsApp highest quality video, 180MB limit, without sending as document: 2-pass encode to exactly 180MB. Runs on the CPU only, because only 2-pass hits the size exactly. This takes longer than a normal encode."
    WhatsAppDetailed = "Speeds up video and audio, then makes a 2-pass encode to exactly 180MB if the sped-up video is over 180MB."
    WhatsAppSize     = "2-pass encode to exactly the size you type in (1 MB = 1,000,000 bytes). The app calculates the video bitrate from the size, the duration and the audio. Runs on the CPU only, because only 2-pass hits the size exactly."
}

# Merge Library tab: the questions of Merger.ps1 as lists (same order; the long explanations are in the notes under the options)
# Lossless is the last one: the list for AV1 is without it
$MERGE_MODE_CHOICES = @(
    @{ Text = "Reduce quality (at the chosen quality, CRF)";           Mode = "Reduce" },
    @{ Text = "Speed up (video, audio, subtitles and chapters)";       Mode = "SpeedUp" },
    @{ Text = "Target size (2-pass, CPU only)";                         Mode = "TargetSize" },
    @{ Text = "Lossless (CPU only, HEVC)";                              Mode = "Lossless" }
)
$MERGE_SUBTITLE_CHOICES = @(
    @{ Text = "No subtitles";                                           Mode = "none" },
    @{ Text = "Embedded in the MP4 (positions and voice tags are lost)"; Mode = "embed" },
    @{ Text = "Separate .vtt file next to the MP4 (exact)";             Mode = "separate" },
    @{ Text = "Both (recommended)";                                     Mode = "both" }
)
#endregion


#region ===== Merge Library: functions copied from src\Merger.template.ps1 by src\Build.ps1 =====
# They report through Write-MergeLog, Invoke-MergeFfmpeg and Test-MergeCancelled, which this window defines below
# (in "Background work"), so they write into the log box, show the progress and stop on Cancel.
#{MERGE_FUNCTIONS}
#endregion


#region ===== 2-pass to 180MB =====

# The two commands of a 2-pass encode on the CPU: HEVC (libx265) or AV1 (SVT-AV1, svt = Get-SvtAv1Settings with -twoPass)
#   Pass 1 writes no video file, only the statistics (into the working directory)
#   Note: "" or a text for the log. SVT-AV1 takes at most 100000 kbit/s, more than a video of 15 s or longer gets here
function Get-TwoPassCommands {
    param (
        [string]$filename,
        [string]$outputFilename,
        [string]$codec,
        [hashtable]$svt,
        [long]$videoBitrate,
        [string]$sizeText = "180MB",
        [string]$preset,
        [string]$pixelFormat,
        [string]$filterAndFpsArgs,
        [string]$audioArgs
    )
    $note = ""
    if ($codec -eq "av1") {
        if ($videoBitrate -gt 100000) {
            $note = "SVT-AV1 takes at most 100000 kbit/s (the $sizeText math gives ${videoBitrate}k), so the output is smaller than $sizeText."
            $videoBitrate = 100000
        }
        $encoderArgs = "-c:v libsvtav1 -b:v ${videoBitrate}k -preset $($svt.Preset) -pix_fmt $pixelFormat -svtav1-params $($svt.Params) $($svt.FpsArgs) $filterAndFpsArgs"
        $passArgs = "-pass {0}"
    } else {
        $encoderArgs = "-c:v libx265 -b:v ${videoBitrate}k -preset $preset -pix_fmt $pixelFormat $filterAndFpsArgs"
        $passArgs = "-x265-params pass={0}"
    }
    return @{
        Pass1 = "ffmpeg -y -i `"$filename`" $encoderArgs $($passArgs -f 1) -an -f null NUL"
        Pass2 = "ffmpeg -i `"$filename`" $encoderArgs $($passArgs -f 2) $audioArgs $(Get-VideoTagArgs -codec $codec) -movflags +faststart `"$outputFilename`""
        Note  = $note
    }
}
#endregion


#region ===== Audio options and input video details =====

# Reads the details of the input video with ffprobe, for the info line and the options
# Returns $null if ffprobe cannot read a video stream
function Get-InputVideoDetails {
    param (
        [string]$filename
    )
    $json = ffprobe -v error -show_entries "format=duration,size:stream=codec_type,codec_name,width,height,avg_frame_rate,r_frame_rate,pix_fmt,color_transfer,bit_rate,channels:stream_side_data=rotation" -of json "$filename" | Out-String
    try {
        $probe = $json | ConvertFrom-Json
    } catch {
        return $null
    }
    $video = $probe.streams | Where-Object { $_.codec_type -eq "video" } | Select-Object -First 1
    if (-not $video) {
        return $null
    }
    $audio = $probe.streams | Where-Object { $_.codec_type -eq "audio" } | Select-Object -First 1

    # Frame rate, e.g. "30000/1001" -> 29.97
    $fps = 0
    if ($video.avg_frame_rate -match "^(\d+)/(\d+)$" -and [double]$matches[2] -gt 0) {
        $fps = [math]::Round([double]$matches[1] / [double]$matches[2], 2)
    }
    # A phone video can be stored sideways with a rotation; ffmpeg turns it upright when the CPU decodes it
    $rotation = ($video.side_data_list | Where-Object { $null -ne $_.rotation } | Select-Object -First 1).rotation
    $durationSeconds = 0
    [double]::TryParse([string]$probe.format.duration, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$durationSeconds) | Out-Null

    return @{
        DurationSeconds = $durationSeconds
        SizeBytes       = (Get-Item -LiteralPath $filename).Length
        VideoCodec      = $video.codec_name
        Width           = $video.width
        Height          = $video.height
        Sideways        = ([math]::Abs([int]$rotation) % 180 -eq 90)
        Fps             = $fps
        FrameRate       = $video.r_frame_rate
        PixelFormat     = $video.pix_fmt
        HdrType         = Get-HdrType -filename $filename
        HasAudio        = [bool]$audio
        AudioCodec      = $audio.codec_name
        AudioKbps       = Get-AudioBitrateKbps -filename $filename
    }
}

# One line of input details, e.g. "1280x720 . 30 fps . h264 . yuv420p . 0:03:29 . 8.2 MB . audio: aac 128k . SDR"
# (the separator is a middle dot, [char]0x00B7, written as a code so this file stays plain ASCII)
function Format-InputVideoDetails {
    param (
        [hashtable]$details
    )
    $parts = @(
        "$($details.Width)x$($details.Height)",
        "$($details.Fps) fps",
        $details.VideoCodec,
        $details.PixelFormat,
        [TimeSpan]::FromSeconds([math]::Round($details.DurationSeconds)).ToString("g"),
        ("{0:N1} MB" -f ($details.SizeBytes / 1MB))
    )
    if ($details.HasAudio) {
        if ($details.AudioKbps -gt 0) {
            $parts += "audio: $($details.AudioCodec) $($details.AudioKbps)k"
        } else {
            $parts += "audio: $($details.AudioCodec)"
        }
    } else {
        $parts += "no audio track"
    }
    if ($details.HdrType) {
        $parts += "HDR: $($details.HdrType)"
    } else {
        $parts += "SDR"
    }
    return ($parts -join "  $([char]0x00B7)  ")
}

# Returns a free output file path in the folder: <name>.mp4, or <name>(1).mp4, <name>(2).mp4, ... if it exists
# (same naming as Get-UniqueOutputFilename, with -LiteralPath so names with [ ] work)
function Get-FreeOutputPath {
    param (
        [string]$folder,
        [string]$baseName
    )
    $path = Join-Path $folder "$baseName.mp4"
    $i = 1
    while (Test-Path -LiteralPath $path) {
        $path = Join-Path $folder "$baseName($i).mp4"
        $i++
    }
    return $path
}

# Same check as Get-VideoDuration, without stopping the script: $true if ffmpeg shows "Duration: HH:MM:SS"
# (Get-VideoDuration calls "exit" when it cannot read the duration, so it is only called after this check)
function Test-VideoDurationReadable {
    param (
        [string]$filename
    )
    $durationOutput = ffmpeg -i "$filename" 2>&1 | Select-String "Duration: " -CaseSensitive | Select-Object -First 1
    return ([bool]($durationOutput -match "Duration: (\d{2}):(\d{2}):(\d{2})"))
}
#endregion


#region ===== Background work: ffmpeg runs outside the window thread, so the window never freezes =====
# The window and the background work share $sync (a synchronized hashtable):
#   LogQueue                   = log lines from the background work, shown in the log box by the window timer
#   StepText                   = what is running now, e.g. "Pass 1 of 2"
#   DoneSeconds / TotalSeconds = progress of the running ffmpeg, from "-progress pipe:1"
#   Speed                      = ffmpeg speed, e.g. "5.1" (times real time)
#   CancelRequested            = set by the Cancel button
#   Result                     = set when the work is finished: Status ("Done", "Failed", "Cancelled"), Message, and more

function Write-JobLog {
    param (
        [string]$text
    )
    $sync.LogQueue.Enqueue($text)
}

# Runs one ffmpeg command and waits for it; returns the ffmpeg exit code
#   command = "ffmpeg <arguments>", as built by the shared functions
# Added in front of the arguments:
#   -hide_banner -nostats  = less text in the log
#   -nostdin               = ffmpeg never waits for keyboard input (there is none in the window)
#   -progress pipe:1       = ffmpeg writes "out_time_us=..." and "speed=..." lines, used for the progress bar
function Invoke-FfmpegProcess {
    param (
        [string]$command,
        [string]$stepText,
        [double]$totalSeconds,
        [string]$workingDirectory
    )
    Write-JobLog "Running command: $command"
    $sync.StepText = $stepText
    $sync.TotalSeconds = $totalSeconds
    $sync.DoneSeconds = 0
    $sync.Speed = ""
    $sync.Fps = 0.0

    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $sync.FfmpegPath
    $startInfo.Arguments = "-hide_banner -nostats -nostdin -progress pipe:1 " + $command.Substring("ffmpeg ".Length)
    $startInfo.WorkingDirectory = $workingDirectory
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true

    $process = [System.Diagnostics.Process]::Start($startInfo)
    # ffmpeg's messages (standard error) are read in the background, the progress lines (standard output) here
    $errorOutput = $process.StandardError.ReadToEndAsync()
    while ($null -ne ($line = $process.StandardOutput.ReadLine())) {
        if ($line -match "^out_time_us=(\d+)") {
            $sync.DoneSeconds = [double]$matches[1] / 1000000
        } elseif ($line -match "^speed=\s*([\d.]+)x") {
            $sync.Speed = $matches[1]
        } elseif ($line -match "^fps=([\d.]+)") {
            $sync.Fps = [double]$matches[1]
        }
    }
    $process.WaitForExit()
    foreach ($errorLine in ($errorOutput.Result -split "`r?`n")) {
        if ($errorLine.Trim()) {
            Write-JobLog "    $errorLine"
        }
    }
    return $process.ExitCode
}

# Deletes a file made by this script (an unfinished output or the temporary file), never the input
function Remove-ScriptOutputFile {
    param (
        [string]$path
    )
    if ($path -and (Test-Path -LiteralPath $path)) {
        Remove-Item -LiteralPath $path -Force
    }
}

# Same as Invoke-EncodeWithFallback in ReduceVideoQuality.ps1, the first way that works: full QSV transcode (gpuCommand, ""
# if the GPU does not decode the video), the CPU decodes and the GPU encodes (gpuEncodeCommand), full software transcode.
# If ffmpeg fails or the output has no video frames, the unfinished output file is deleted before the next way.
function Invoke-EncodeWithFallbackJob {
    param (
        [bool]$useGpu,
        [string]$gpuCommand,
        [string]$gpuEncodeCommand,
        [string]$cpuCommand,
        [string]$outputFilename,
        [string]$stepText,
        [double]$totalSeconds,
        [string]$workingDirectory
    )
    $ways = @()
    if ($useGpu -and $gpuCommand) {
        $ways += @{ Command = $gpuCommand; Text = "video on the GPU, full QSV transcode"; Next = "trying again: the CPU decodes, the GPU encodes" }
    }
    if ($useGpu) {
        $ways += @{ Command = $gpuEncodeCommand; Text = "the CPU decodes, the GPU encodes"; Next = "switching to full software transcode" }
    }
    foreach ($way in $ways) {
        $exitCode = Invoke-FfmpegProcess -command $way.Command -stepText "$stepText ($($way.Text))" -totalSeconds $totalSeconds -workingDirectory $workingDirectory
        if ($sync.CancelRequested) {
            return $exitCode
        }
        if ($exitCode -ne 0) {
            Write-JobLog "GPU encode failed (ffmpeg exit code $exitCode), $($way.Next)."
        } elseif (-not (Test-OutputHasVideo -outputFilename $outputFilename)) {
            Write-JobLog "GPU encode wrote no video frames, $($way.Next)."
        } else {
            return 0
        }
        Remove-ScriptOutputFile -path $outputFilename
    }
    $cpuText = "video on the CPU, full software transcode"
    if ($useGpu) {
        $cpuText += ", the GPU encode failed (see the Log)"
    }
    return (Invoke-FfmpegProcess -command $cpuCommand -stepText "$stepText ($cpuText)" -totalSeconds $totalSeconds -workingDirectory $workingDirectory)
}

# Runs a 2-pass encode (pass 2 only if pass 1 worked)
# x265 writes its pass 1 statistics into the working directory (the output folder): x265_2pass.log and x265_2pass.log.cutree,
# while pass 1 runs they are named x265_2pass.log.temp and x265_2pass.log.cutree.temp (left behind if pass 1 is cancelled);
# (SVT-AV1: ffmpeg2pass-0.log); they are deleted afterwards, unless files with these names were already there before
function Invoke-TwoPassJob {
    param (
        [string]$pass1Command,
        [string]$pass2Command,
        [string]$stepText,
        [double]$totalSeconds,
        [string]$workingDirectory
    )
    $statsFiles = @("x265_2pass.log", "x265_2pass.log.cutree", "x265_2pass.log.temp", "x265_2pass.log.cutree.temp", "ffmpeg2pass-0.log") | ForEach-Object { Join-Path $workingDirectory $_ }
    $statsFilesBefore = @($statsFiles | Where-Object { Test-Path -LiteralPath $_ })

    $exitCode = Invoke-FfmpegProcess -command $pass1Command -stepText "$stepText, pass 1 of 2 (CPU)" -totalSeconds $totalSeconds -workingDirectory $workingDirectory
    if ($exitCode -eq 0 -and -not $sync.CancelRequested) {
        $exitCode = Invoke-FfmpegProcess -command $pass2Command -stepText "$stepText, pass 2 of 2 (CPU)" -totalSeconds $totalSeconds -workingDirectory $workingDirectory
    }

    foreach ($statsFile in $statsFiles) {
        if ($statsFilesBefore -notcontains $statsFile) {
            Remove-ScriptOutputFile -path $statsFile
        }
    }
    return $exitCode
}

# The background work for Start: runs the commands in $request (built by the window, see Get-TranscodeRequest)
#   Kind "Encode"  = one encode, GPU with CPU fallback (or CPU only)
#   Kind "TwoPass" = WhatsApp normal, 2-pass to 180MB; with AudioOnlyCommand the video is copied first with a smaller audio, the
#                    2-pass runs only if that fails or stays at 180MB or more (TwoPassNotes: its notes; TwoPassError: it is not possible)
#   Kind "SpeedUpThenTwoPass" = WhatsApp detailed, speed-up, then 2-pass to 180MB if the sped-up video is over 180MB
#   Codec, CpuEncoder (its name, for the log)
function Invoke-TranscodeJob {
    param (
        [hashtable]$request
    )
    $outputFilename = $request.OutputFilename
    $workingDirectory = Split-Path $outputFilename -Parent
    try {
        foreach ($note in $request.Notes) {
            Write-JobLog $note
        }

        if ($request.Kind -eq "Encode") {
            $exitCode = Invoke-EncodeWithFallbackJob -useGpu $request.UseGpu -gpuCommand $request.GpuCommand -gpuEncodeCommand $request.GpuEncodeCommand -cpuCommand $request.CpuCommand `
                -outputFilename $outputFilename -stepText $request.StepText -totalSeconds $request.TotalSeconds -workingDirectory $workingDirectory
        }

        $audioOnlyDone = $false
        if ($request.AudioOnlyCommand) {
            $exitCode = Invoke-FfmpegProcess -command $request.AudioOnlyCommand -stepText "Audio only, the video is copied" -totalSeconds $request.TotalSeconds -workingDirectory $workingDirectory
            $audioOnlyDone = $sync.CancelRequested -or ($exitCode -eq 0 -and (Test-OutputHasVideo -outputFilename $outputFilename) -and (Get-Item -LiteralPath $outputFilename).Length -lt 180MB)
            if (-not $audioOnlyDone) {
                Remove-ScriptOutputFile -path $outputFilename
                Write-JobLog "The audio alone was not enough (ffmpeg exit code $exitCode, or still not under 180MB): the video is encoded now."
                if ($request.TwoPassError) {
                    throw $request.TwoPassError
                }
                foreach ($note in $request.TwoPassNotes) {
                    Write-JobLog $note
                }
            }
        }

        if ($request.Kind -eq "TwoPass" -and -not $audioOnlyDone) {
            Write-JobLog "2-pass encoding on CPU only ($($request.CpuEncoder)): only 2-pass hits the $($request.SizeText) target exactly. This takes longer than a normal encode."
            $exitCode = Invoke-TwoPassJob -pass1Command $request.Pass1Command -pass2Command $request.Pass2Command `
                -stepText "2-pass to $($request.SizeText)" -totalSeconds $request.TotalSeconds -workingDirectory $workingDirectory
        }

        if ($request.Kind -eq "SpeedUpThenTwoPass") {
            $tempFilename = $request.TempFilename
            $exitCode = Invoke-EncodeWithFallbackJob -useGpu $request.UseGpu -gpuCommand $request.GpuCommand -gpuEncodeCommand $request.GpuEncodeCommand -cpuCommand $request.CpuCommand `
                -outputFilename $tempFilename -stepText "Step 1 of 2: speed up" -totalSeconds $request.TotalSeconds -workingDirectory $workingDirectory
            if ($exitCode -eq 0 -and -not $sync.CancelRequested) {
                Write-JobLog "DONE: Speed-up video"
                $fileSizeBytes = (Get-Item -LiteralPath $tempFilename).Length
                $maxSizeBytes = 180MB
                if ($fileSizeBytes -lt $maxSizeBytes) {
                    Write-JobLog "The Speed-up video is already under 180MB. No need to process."
                    Rename-Item -LiteralPath $tempFilename -NewName (Split-Path $outputFilename -Leaf)
                } else {
                    # Same math as AllInOne in ReduceVideoQuality.ps1
                    $duration = Get-VideoDuration -filename $tempFilename
                    $bitrate = [math]::Floor(1440000 / $duration)
                    if ($request.WithAudio) {
                        # AAC 128k (not used: Opus keeps the same quality with fewer bits, so the video gets more of the 180MB)
                        # $videoBitrate = [math]::Floor($bitrate - 128)
                        # $audioArgs = "-c:a aac -b:a 128k"
                        # Mono if mono was chosen for the speed-up (the sped-up audio is mono then)
                        $audio = Get-SizeTargetAudio -filename $tempFilename -mono $request.Mono
                        Write-JobLog $audio.Note
                        $videoBitrate = [math]::Floor($bitrate - $audio.Kbps)
                        $audioArgs = $audio.Args
                    } else {
                        $videoBitrate = $bitrate
                        $audioArgs = "-an"
                    }
                    $svt = $null
                    if ($request.Codec -eq "av1") {
                        $frameRate = ffprobe -v error -select_streams v:0 -show_entries stream=r_frame_rate -of csv=p=0 "$tempFilename" | Select-Object -First 1
                        $svt = Get-SvtAv1Settings -width $request.Width -height $request.Height -frameRate $frameRate -preset $request.Preset -fps @{ Args = $request.FpsArgs; Filter = $request.FpsFilter } -twoPass $true
                    }
                    $commands = Get-TwoPassCommands -filename $tempFilename -outputFilename $outputFilename -codec $request.Codec -svt $svt -videoBitrate $videoBitrate `
                        -preset $request.Preset -pixelFormat $request.PixelFormat -filterAndFpsArgs $request.FpsArgs -audioArgs $audioArgs

                    Write-JobLog "The Speed-up video is over 180MB."
                    Write-JobLog "2-pass encoding on CPU only ($($request.CpuEncoder)): only 2-pass hits the 180MB target exactly. This takes longer than a normal encode."
                    if ($commands.Note) {
                        Write-JobLog $commands.Note
                    }
                    $exitCode = Invoke-TwoPassJob -pass1Command $commands.Pass1 -pass2Command $commands.Pass2 `
                        -stepText "Step 2 of 2: 2-pass to 180MB" -totalSeconds $request.TotalSeconds -workingDirectory $workingDirectory
                }
            }
            Remove-ScriptOutputFile -path $tempFilename
        }

        # The message says if an unfinished output file was there (e.g. not yet in pass 1 of a 2-pass encode)
        $outputFileNote = "No output file was written."
        if (($sync.CancelRequested -or $exitCode -ne 0) -and (Test-Path -LiteralPath $outputFilename)) {
            Remove-ScriptOutputFile -path $outputFilename
            $outputFileNote = "The unfinished output file was deleted."
        }
        if ($sync.CancelRequested) {
            $sync.Result = @{ Status = "Cancelled"; Message = "Cancelled. $outputFileNote" }
        } elseif ($exitCode -ne 0) {
            $sync.Result = @{ Status = "Failed"; Message = "Failed: ffmpeg exit code $exitCode, see the log. $outputFileNote" }
        } else {
            $sizeMB = (Get-Item -LiteralPath $outputFilename).Length / 1MB
            Write-JobLog "DONE: output file name is $outputFilename"
            $sync.Result = @{ Status = "Done"; Message = ("Done: {0} ({1:N1} MB)" -f (Split-Path $outputFilename -Leaf), $sizeMB); OutputFilename = $outputFilename }
        }
    } catch {
        Write-JobLog "Error: $($_.Exception.Message)"
        $sync.Result = @{ Status = "Failed"; Message = "Failed: $($_.Exception.Message)" }
    }
}

# The background work before a lossless encode: estimates the output size (Get-LosslessVideoEstimateMB, Get-AudioEstimateMB)
function Invoke-LosslessEstimateJob {
    param (
        [hashtable]$request
    )
    try {
        $sync.StepText = "Lossless: estimating the output size with a short test encode (no file is written)..."
        $videoEstimateMB = Get-LosslessVideoEstimateMB -filename $request.InputFilename -duration $request.Duration -filterArgs $request.FilterArgs -fpsArgs $request.FpsArgs -preset $request.Preset
        $audioEstimateMB = Get-AudioEstimateMB -filename $request.InputFilename -duration $request.Duration -audioArgs $request.AudioArgs
        $sync.Result = @{ Status = "Done"; EstimateMB = ($videoEstimateMB + $audioEstimateMB) }
    } catch {
        Write-JobLog "Error: $($_.Exception.Message)"
        $sync.Result = @{ Status = "Failed"; Message = "Failed: $($_.Exception.Message)" }
    }
}

# The background work for "Update FFmpeg now"
function Invoke-FfmpegUpdateJob {
    param (
        [hashtable]$request
    )
    $sync.StepText = "Updating FFmpeg (choco upgrade ffmpeg-full -y)..."
    Write-JobLog "Running command: choco upgrade ffmpeg-full -y"
    choco upgrade ffmpeg-full -y 2>&1 | ForEach-Object { Write-JobLog "    $_" }
    $versionText = Get-FfmpegVersionText
    $sync.Result = @{ Status = "Done"; Message = "FFmpeg version is now $versionText." ; VersionText = $versionText }
}

# --- Merge Library ---

# The merge functions (Invoke-MergeGroup ...) report through these three; Merger.ps1 has its own for the text mode
function Write-MergeLog {
    param (
        [string]$text
    )
    Write-JobLog $text
}

function Test-MergeCancelled {
    return [bool]$sync.CancelRequested
}

# Runs one ffmpeg command of the merge (log, progress bar, Cancel); MergeFileText is e.g. "File 2 of 5: " or ""
function Invoke-MergeFfmpeg {
    param (
        [string]$command,
        [string]$stepText,
        [double]$totalSeconds,
        [string]$workingDirectory
    )
    return (Invoke-FfmpegProcess -command $command -stepText "$($sync.MergeFileText)$stepText" -totalSeconds $totalSeconds -workingDirectory $workingDirectory)
}

# The background work when a library is selected: finds the videos in human order, reads their details (one ffprobe
# per video, the progress bar counts the videos) and counts the subtitles per label
function Invoke-MergeScanJob {
    param (
        [hashtable]$request
    )
    try {
        $sync.StepText = "Finding the videos..."
        $videoFiles = @(Get-LibraryVideoFiles -folder $request.LibraryFolder)
        $videoInfos = @{}
        $unreadable = @()
        $sync.TotalSeconds = $videoFiles.Count
        for ($i = 0; $i -lt $videoFiles.Count; $i++) {
            if ($sync.CancelRequested) {
                $sync.Result = @{ Status = "Cancelled"; Message = "Cancelled. Select the library again to read it." }
                return
            }
            $sync.StepText = "Reading video details: $($i + 1) of $($videoFiles.Count)"
            $info = Get-MergeVideoInfo -filename $videoFiles[$i]
            if ($info) {
                $videoInfos[$videoFiles[$i]] = $info
            } else {
                $unreadable += $videoFiles[$i]
            }
            $sync.DoneSeconds = $i + 1
        }
        $sync.StepText = "Finding the subtitles..."
        $folderVideoNames = Get-FolderVideoNames -videoFiles $videoFiles
        $labelCounts = [ordered]@{}
        foreach ($info in @($videoFiles | Where-Object { $videoInfos.Contains($_) } | ForEach-Object { $videoInfos[$_] })) {
            foreach ($label in (Get-SubtitleSources -videoInfo $info -folderVideoNames $folderVideoNames[(Split-Path $info.Path -Parent)]).Keys) {
                $labelCounts[$label] = $labelCounts[$label] + 1
            }
        }
        $sync.Result = @{
            Status        = "Done"
            LibraryFolder = $request.LibraryFolder
            VideoFiles    = $videoFiles
            VideoInfos    = $videoInfos
            Unreadable    = $unreadable
            LabelCounts   = $labelCounts
        }
    } catch {
        Write-JobLog "Error: $($_.Exception.Message)"
        $sync.Result = @{ Status = "Failed"; Message = "Failed: $($_.Exception.Message)" }
    }
}

# The background work before a lossless merge: estimates the output size (Get-MergeLosslessEstimateMB)
function Invoke-MergeLosslessEstimateJob {
    param (
        [hashtable]$request
    )
    try {
        $sync.StepText = "Lossless: estimating the output size with short test encodes (no file is written)..."
        $estimateMB = Get-MergeLosslessEstimateMB -videoInfos $request.VideoInfos -options $request.Options
        $sync.Result = @{ Status = "Done"; EstimateMB = $estimateMB }
    } catch {
        Write-JobLog "Error: $($_.Exception.Message)"
        $sync.Result = @{ Status = "Failed"; Message = "Failed: $($_.Exception.Message)" }
    }
}

# The background work for Start in the Merge Library tab: makes the output files one after the other (Invoke-MergeGroup)
function Invoke-MergeJob {
    param (
        [hashtable]$request
    )
    try {
        $plans = $request.Plans
        $outputFilenames = @()
        # The window timer shows the total time left from these counters (below the Cancel button)
        $sync.MergeProgress = New-MergeProgress -plans $plans
        for ($i = 0; $i -lt $plans.Count; $i++) {
            $sync.MergeFileText = ""
            if ($plans.Count -gt 1) {
                $sync.MergeFileText = "File $($i + 1) of $($plans.Count): "
            }
            $result = Invoke-MergeGroup -plan $plans[$i] -options $request.Options -progress $sync.MergeProgress
            Write-JobLog $result.Message
            if ($result.Status -ne "Done") {
                $sync.Result = $result
                return
            }
            foreach ($subtitleFilename in $result.SubtitleFilenames) {
                Write-JobLog "Subtitles: $subtitleFilename"
            }
            $outputFilenames += $result.OutputFilename
        }
        $totalBytes = 0
        foreach ($outputFilename in $outputFilenames) {
            $totalBytes += (Get-Item -LiteralPath $outputFilename).Length
        }
        if ($outputFilenames.Count -eq 1) {
            $message = "Done: {0} ({1:N1} MB)" -f (Split-Path $outputFilenames[0] -Leaf), ($totalBytes / 1MB)
        } else {
            $message = "Done: {0} files ({1:N1} MB)" -f $outputFilenames.Count, ($totalBytes / 1MB)
        }
        Write-JobLog "DONE"
        $sync.Result = @{ Status = "Done"; Message = $message; OutputFilename = $outputFilenames[$outputFilenames.Count - 1] }
    } catch {
        Write-JobLog "Error: $($_.Exception.Message)"
        $sync.Result = @{ Status = "Failed"; Message = "Failed: $($_.Exception.Message)" }
    }
}

# Functions the background work needs (they are copied into its runspace)
$JOB_FUNCTIONS = @(
    "Get-VideoDuration", "Get-FfmpegVersionText", "ConvertTo-FullVersion", "Test-OutputHasVideo",
    "Get-LosslessVideoEstimateMB", "Get-AudioEstimateMB", "Get-AudioBitrateKbps",
    "Get-SizeTargetAudio", "Get-AudioArgs", "Get-AudioChoiceList", "Get-AudioChannelCount", "Get-AudioCodecName",
    "Write-JobLog", "Invoke-FfmpegProcess", "Remove-ScriptOutputFile", "Invoke-EncodeWithFallbackJob",
    "Invoke-TwoPassJob", "Invoke-TranscodeJob", "Invoke-LosslessEstimateJob", "Invoke-FfmpegUpdateJob",
    # Merge Library
    "Write-MergeLog", "Test-MergeCancelled", "Invoke-MergeFfmpeg", "Invoke-MergeScanJob", "Invoke-MergeLosslessEstimateJob",
    "Invoke-MergeJob", "Get-HumanSortKey", "Get-LibraryVideoFiles", "Get-MergeVideoInfo", "Get-FolderVideoNames",
    "Get-SubtitleSources", "Get-TotalDuration", "Get-MergeLosslessEstimateMB", "Invoke-MergeGroup", "Set-MergePartCommands",
    "Get-MergePartCommands", "Test-MergeNeedsScaling", "Get-VideoFilter", "Get-VideoEncoderArgs", "Get-CpuPixelFormat",
    "Get-VideoEncoderName", "Get-VideoTagArgs", "Get-SvtAv1Settings", "Get-TwoPassCommands",
    "Get-InputArgs", "Get-AtempoFilter", "Get-VideoHeaders", "Test-Utf8File", "Write-MergedSubtitles", "Read-VttFile",
    "ConvertTo-VttMilliseconds", "Format-VttTime", "Write-MergeTextFile", "Write-MergeChapters", "Get-MergeJoinCommand",
    "Get-Mp4LanguageCode", "Get-FreeMergeOutputBase", "Get-SubtitleFileEnding", "Remove-MergeParts", "Format-VideoCount",
    "Format-Duration", "Test-MergePartDone", "Get-MergePartWorkSeconds", "Get-MergePartWorkLeft", "New-MergeProgress",
    "Start-MergeWork", "Complete-MergeWork", "Get-MergeSecondsLeft",
    "Get-MergePartsWithOtherHeaders", "Get-VideoHeaderFields", "Set-MergePartColourFields", "Repair-MergePartColourFields", "Get-MergeStaleParts"
)

# Starts background work: runs $jobFunction -request $request in a new runspace
# When it is finished, the window timer calls $onFinished with $sync.Result
function Start-BackgroundJob {
    param (
        [string]$jobFunction,
        [hashtable]$request,
        [scriptblock]$onFinished,
        [bool]$recordGraph = $false  # $true for an encode or merge: the graphs show it (Add-GraphSample)
    )
    $sessionState = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    foreach ($functionName in $JOB_FUNCTIONS) {
        $definition = (Get-Item "function:\$functionName").Definition
        $sessionState.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry $functionName, $definition))
    }
    # $Host: Write-Host in the background work (e.g. from the shared functions) is shown in the terminal
    $runspace = [runspacefactory]::CreateRunspace($Host, $sessionState)
    $runspace.Open()
    $runspace.SessionStateProxy.SetVariable("sync", $sync)

    $sync.Result = $null
    $sync.CancelRequested = $false
    $sync.StepText = ""
    $sync.MergeFileText = ""
    $sync.MergeProgress = $null
    $sync.DoneSeconds = 0
    $sync.TotalSeconds = 0
    $sync.Speed = ""
    $sync.Fps = 0.0
    if ($recordGraph) {
        Reset-Graphs
    }

    $powershell = [powershell]::Create()
    $powershell.Runspace = $runspace
    [void]$powershell.AddScript("param(`$request) $jobFunction -request `$request").AddArgument($request)
    $app.Job = @{
        PowerShell = $powershell
        Runspace   = $runspace
        Handle     = $powershell.BeginInvoke()
        OnFinished  = $onFinished
        StartTime   = Get-Date
        RecordGraph = $recordGraph
    }
}
#endregion


#region ===== Theme (based on winutil: config/themes.json and Invoke-WinutilThemeChange) =====
# Colours copied from winutil's themes.json (Light, Dark).
# MutedForegroundColor (secondary text) and AccentForegroundColor (text on the Start button) are added for this window.
# Dark ScrollBarBackgroundColor / ScrollBarHoverColor are lighter than in winutil (#2B3342 / #3A4559),
# which were almost the colour of the dark background, so the scrollbar was hard to see.
$THEMES = @{
    Light = @{
        MainBackgroundColor            = "#EFEBE4"
        MainForegroundColor            = "#2E2A25"
        MainGradientTopColor           = "#F5F2EC"
        MainGradientBottomColor        = "#E9E3D9"
        SurfaceBackgroundColor         = "#FBF9F5"
        ButtonBackgroundColor          = "#FBF9F5"
        ButtonForegroundColor          = "#2E2A25"
        ButtonBackgroundMouseoverColor = "#EFEAE1"
        ButtonBackgroundPressedColor   = "#2F7D78"
        ButtonBackgroundSelectedColor  = "#E3EDEA"
        BorderColor                    = "#B8AE9F"
        BorderOpacity                  = "0.35"
        ProgressBarForegroundColor     = "#2F7D78"
        ProgressBarErrorColor          = "#C93C3C"
        ToggleButtonOnColor            = "#2F7D78"
        LinkForegroundColor            = "#2F6A66"
        LinkHoverForegroundColor       = "#1B5F5A"
        ComboBoxForegroundColor        = "#2E2A25"
        ComboBoxBackgroundColor        = "#FBF9F5"
        ToolTipBackgroundColor         = "#FBF9F5"
        ScrollBarBackgroundColor       = "#B5ADA1"
        ScrollBarHoverColor            = "#9C9387"
        ScrollBarDraggingColor         = "#857C70"
        LabelboxForegroundColor        = "#2E2A25"
        MutedForegroundColor           = "#6E665C"
        AccentForegroundColor          = "#FFFFFF"
    }
    Dark = @{
        MainBackgroundColor            = "#1B2029"
        MainForegroundColor            = "#E4E8F0"
        MainGradientTopColor           = "#263145"
        MainGradientBottomColor        = "#151A23"
        SurfaceBackgroundColor         = "#212835"
        ButtonBackgroundColor          = "#263244"
        ButtonForegroundColor          = "#E4E8F0"
        ButtonBackgroundMouseoverColor = "#34445E"
        ButtonBackgroundPressedColor   = "#4C8DFF"
        ButtonBackgroundSelectedColor  = "#3D5E99"
        BorderColor                    = "#3A4660"
        BorderOpacity                  = "0.2"
        ProgressBarForegroundColor     = "#4ADE80"
        ProgressBarErrorColor          = "#FF6B6B"
        ToggleButtonOnColor            = "#4C8DFF"
        LinkForegroundColor            = "#8EC5FF"
        LinkHoverForegroundColor       = "#E4E8F0"
        ComboBoxForegroundColor        = "#E4E8F0"
        ComboBoxBackgroundColor        = "#263244"
        ToolTipBackgroundColor         = "#2B3547"
        ScrollBarBackgroundColor       = "#4A5873"
        ScrollBarHoverColor            = "#5F7090"
        ScrollBarDraggingColor         = "#5B84C4"
        LabelboxForegroundColor        = "#7FB2FF"
        MutedForegroundColor           = "#98A2B3"
        AccentForegroundColor          = "#FFFFFF"
    }
}

# Theme button icons (Segoe MDL2 Assets), same as winutil
$THEME_ICONS = @{ Auto = [string][char]0xF08C; Dark = [string][char]0xE708; Light = [string][char]0xE706 }

# $true if Windows apps use the dark theme (Settings > Personalization > Colors)
function Test-WindowsDarkMode {
    $appsUseLightTheme = Get-ItemPropertyValue -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize" -Name "AppsUseLightTheme" -ErrorAction SilentlyContinue
    return ($appsUseLightTheme -eq 0)
}

# Applies a theme: "Auto" (follow Windows), "Dark" or "Light"
# Every colour in the window is a DynamicResource, so replacing the resources repaints the whole window
function Set-AppTheme {
    param (
        [string]$theme
    )
    $app.Settings.Theme = $theme
    $themeColors = $theme
    if ($theme -eq "Auto") {
        if (Test-WindowsDarkMode) {
            $themeColors = "Dark"
        } else {
            $themeColors = "Light"
        }
    }
    foreach ($entry in $THEMES[$themeColors].GetEnumerator()) {
        if ($entry.Key -eq "BorderOpacity") {
            $app.Window.Resources[$entry.Key] = [double]$entry.Value
            continue
        }
        $color = [System.Windows.Media.Color][System.Windows.Media.ColorConverter]::ConvertFromString($entry.Value)
        $app.Window.Resources[$entry.Key] = [System.Windows.Media.SolidColorBrush]::new($color)
        # Effects and gradients need a Color, not a brush: same value under "C" + name (as winutil does)
        $app.Window.Resources["C$($entry.Key)"] = $color
    }
    $app.Ui.ThemeButton.Content = $THEME_ICONS[$theme]
    $app.Ui.ThemeButton.ToolTip = "Theme: $theme"
}
#endregion


#region ===== Settings (Remember my choices) =====
# Saved in %AppData%\HEVCTranscoder\settings.json:
#   Theme, EncoderMode ("Auto" or "Cpu"), RememberChoices, and (only if RememberChoices) Choices = the last used options

function Get-DefaultSettings {
    return @{ Theme = "Auto"; EncoderMode = "Auto"; RememberChoices = $true; Choices = $null }
}

function Read-AppSettings {
    $settings = Get-DefaultSettings
    if (-not (Test-Path -LiteralPath $SETTINGS_FILE)) {
        return $settings
    }
    try {
        $saved = Get-Content -LiteralPath $SETTINGS_FILE -Raw | ConvertFrom-Json
        if ($saved.Theme -in @("Auto", "Dark", "Light")) { $settings.Theme = $saved.Theme }
        if ($saved.EncoderMode -in @("Auto", "Cpu"))     { $settings.EncoderMode = $saved.EncoderMode }
        if ($null -ne $saved.RememberChoices)            { $settings.RememberChoices = [bool]$saved.RememberChoices }
        if ($settings.RememberChoices -and $saved.Choices) { $settings.Choices = $saved.Choices }
    } catch {
        Write-Host "Settings file could not be read, using the default settings: $SETTINGS_FILE"
    }
    return $settings
}

function Save-AppSettings {
    $settings = @{
        Theme           = $app.Settings.Theme
        EncoderMode     = $app.Settings.EncoderMode
        RememberChoices = $app.Settings.RememberChoices
        Choices         = $null
    }
    if ($app.Settings.RememberChoices) {
        $ui = $app.Ui
        $settings.Choices = @{
            Mode              = $app.Mode
            CodecIndex        = $ui.CodecCombo.SelectedIndex
            WhatsAppModeIndex = $ui.WhatsAppModeCombo.SelectedIndex
            QualityIndex      = $app.QualityIndex
            Av1QualityIndex   = $app.Av1QualityIndex
            CustomCrf         = $ui.CustomCrfBox.Text
            HdrIndex          = $ui.HdrCombo.SelectedIndex
            PresetIndex       = $ui.PresetCombo.SelectedIndex
            ResolutionIndex   = $ui.ResolutionCombo.SelectedIndex
            TargetMB          = $ui.TargetBox.Text
            FpsIndex          = $app.FpsIndex
            LosslessFpsIndex  = $app.LosslessFpsIndex
            AudioIncludeIndex = $ui.AudioIncludeCombo.SelectedIndex
            MonoIndex         = $app.MonoIndex
            AudioTypeIndex    = $app.AudioTypeIndex
            AudioCodec        = $app.AudioCodec
            RatioIndex        = $ui.RatioCombo.SelectedIndex
            VfrTypeIndex      = $ui.VfrTypeCombo.SelectedIndex
            OutputFolder      = $app.CustomOutputFolder
            Merge             = @{
                ModeIndex         = $ui.MergeModeCombo.SelectedIndex
                CodecIndex        = $ui.MergeCodecCombo.SelectedIndex
                OutputIndex       = $app.MergeOutputIndex
                SubtitleIndex     = $ui.MergeSubtitleCombo.SelectedIndex
                RatioIndex        = $ui.MergeRatioCombo.SelectedIndex
                QualityIndex      = $ui.MergeQualityCombo.SelectedIndex
                TargetMB          = $ui.MergeTargetBox.Text
                PresetIndex       = $ui.MergePresetCombo.SelectedIndex
                ResolutionIndex   = $ui.MergeResolutionCombo.SelectedIndex
                FpsIndex          = $app.MergeFpsIndex
                LosslessFpsIndex  = $app.MergeLosslessFpsIndex
                VfrTypeIndex      = $ui.MergeVfrTypeCombo.SelectedIndex
                AudioIncludeIndex = $app.MergeAudioIncludeIndex
                MonoIndex         = $app.MergeMonoIndex
                AudioTypeIndex    = $app.MergeAudioTypeIndex
                AudioCodec        = $app.MergeAudioCodec
                OutputFolder      = $app.MergeOutputFolder
            }
        }
    }
    try {
        $folder = Split-Path $SETTINGS_FILE -Parent
        if (-not (Test-Path -LiteralPath $folder)) {
            New-Item -ItemType Directory -Path $folder | Out-Null
        }
        $settings | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $SETTINGS_FILE -Encoding UTF8
    } catch {
        Write-Host "Settings could not be saved: $($_.Exception.Message)"
    }
}
#endregion


#region ===== Folder picker (the modern Windows "Select folder" dialog) =====
# WPF on .NET Framework has no folder picker, and the WinForms one is the old tree dialog.
# This uses the Windows file dialog (IFileOpenDialog) in "pick folders" mode, compiled once on first use.
$FOLDER_PICKER_CODE = @'
using System;
using System.Runtime.InteropServices;

public static class HevcFolderPicker
{
    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")]
    private class FileOpenDialogCoClass { }

    // IFileOpenDialog methods in vtable order; only the ones with parameters are called
    [ComImport, Guid("d57c7288-d4ad-4768-be02-9d969532d960"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IFileOpenDialog
    {
        [PreserveSig] int Show(IntPtr parent);
        void SetFileTypes();
        void SetFileTypeIndex();
        void GetFileTypeIndex();
        void Advise();
        void Unadvise();
        void SetOptions(uint options);
        void GetOptions();
        void SetDefaultFolder();
        void SetFolder(IShellItem folder);
        void GetFolder();
        void GetCurrentSelection();
        void SetFileName();
        void GetFileName();
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string title);
        void SetOkButtonLabel();
        void SetFileNameLabel();
        void GetResult(out IShellItem item);
    }

    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IShellItem
    {
        void BindToHandler();
        void GetParent();
        void GetDisplayName(uint sigdnName, [MarshalAs(UnmanagedType.LPWStr)] out string name);
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
    private static extern void SHCreateItemFromParsingName(string path, IntPtr bindContext, [MarshalAs(UnmanagedType.LPStruct)] Guid riid, out IShellItem item);

    private const uint FOS_PICKFOLDERS = 0x20;
    private const uint FOS_FORCEFILESYSTEM = 0x40;
    private const uint SIGDN_FILESYSPATH = 0x80058000;

    // Returns the selected folder, or null if the dialog was cancelled
    public static string Show(IntPtr owner, string title, string startFolder)
    {
        IFileOpenDialog dialog = (IFileOpenDialog)new FileOpenDialogCoClass();
        dialog.SetOptions(FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM);
        dialog.SetTitle(title);
        if (!string.IsNullOrEmpty(startFolder) && System.IO.Directory.Exists(startFolder))
        {
            IShellItem folder;
            SHCreateItemFromParsingName(startFolder, IntPtr.Zero, typeof(IShellItem).GUID, out folder);
            dialog.SetFolder(folder);
        }
        if (dialog.Show(owner) != 0)
        {
            return null;
        }
        IShellItem result;
        dialog.GetResult(out result);
        string path;
        result.GetDisplayName(SIGDN_FILESYSPATH, out path);
        return path;
    }
}
'@

function Select-Folder {
    param (
        [string]$title,
        [string]$startFolder
    )
    if (-not ("HevcFolderPicker" -as [type])) {
        Add-Type -TypeDefinition $FOLDER_PICKER_CODE -Language CSharp
    }
    $owner = (New-Object System.Windows.Interop.WindowInteropHelper $app.Window).Handle
    return [HevcFolderPicker]::Show($owner, $title, $startFolder)
}
#endregion


#region ===== Window: options, encoder, input, output =====

# Fills a ComboBox with texts and selects an index (0 if the index is not valid)
function Set-ComboItems {
    param (
        [System.Windows.Controls.ComboBox]$combo,
        [string[]]$texts,
        [int]$selectedIndex
    )
    $combo.Items.Clear()
    foreach ($text in $texts) {
        [void]$combo.Items.Add($text)
    }
    if ($selectedIndex -lt 0 -or $selectedIndex -ge $texts.Count) {
        $selectedIndex = 0
    }
    $combo.SelectedIndex = $selectedIndex
}

function Set-Visible {
    param (
        $element,
        [bool]$visible
    )
    if ($visible) {
        $element.Visibility = "Visible"
    } else {
        $element.Visibility = "Collapsed"
    }
}

# Fills an Audio list with the fixed list of Get-AudioChoiceList: the choices that do not fit the answers are disabled (grey),
# the recommended one gets " (recommended)". Selects selectedKey if it can be chosen, otherwise the recommended one.
# Returns the key of the selected choice
function Set-AudioComboItems {
    param (
        [System.Windows.Controls.ComboBox]$combo,
        [hashtable]$rules,
        [string]$selectedKey
    )
    if ($rules.Enabled -notcontains $selectedKey) {
        $selectedKey = $rules.Recommended
    }
    $combo.Items.Clear()
    $selectedIndex = 0
    $choiceList = Get-AudioChoiceList
    for ($i = 0; $i -lt $choiceList.Count; $i++) {
        $item = New-Object System.Windows.Controls.ComboBoxItem
        $item.Content = $choiceList[$i].Text
        if ($choiceList[$i].Key -eq $rules.Recommended) {
            $item.Content += " (recommended)"
        }
        $item.IsEnabled = ($rules.Enabled -contains $choiceList[$i].Key)
        if ($choiceList[$i].Key -eq $selectedKey) {
            $selectedIndex = $i
        }
        [void]$combo.Items.Add($item)
    }
    $combo.SelectedIndex = $selectedIndex
    return $selectedKey
}

# The answers that decide the audio of a tab, from its left/right check ($null = not started, e.g. no audio):
#   Ready      = $false while the check runs (Start waits for it); Text = progress or result of the check, for the window
#   AskMono    = show "Use mono?" (left and right are the same)
#   Mono       = mono already, or "Use mono?" answered yes (monoIndex 0)
#   SameOrMono = left and right the same, or mono already (the 2-pass to a size then uses Opus 64k mono)
#   Voice      = "Type of audio?" is human voice (audioTypeIndex 1); Channels = of the first video (0 = not known)
function Get-AudioAnswers {
    param (
        $check,
        [int]$monoIndex,
        [int]$audioTypeIndex
    )
    $answers = @{ Ready = $true; AskMono = $false; Mono = $false; SameOrMono = $false; Voice = ($audioTypeIndex -eq 1); Channels = 0; Text = "" }
    if (-not $check) {
        return $answers
    }
    $state = $check.State
    if (-not $state.Done) {
        $answers.Ready = $false
        $answers.Text = "Checking if left and right are the same (whole audio track): $(Get-MonoCheckProgressText -state $state). Start is possible when it is done."
        return $answers
    }
    $answers.AskMono = [bool]$state.SameLeftRight
    $answers.SameOrMono = $state.SameLeftRight -or $state.AllMono
    $answers.Mono = $state.AllMono -or ($state.SameLeftRight -and $monoIndex -eq 0)
    $answers.Channels = $state.Channels
    $answers.Text = $state.Text
    return $answers
}

# Fills the audio fields of a tab: prefix "" = the tabs with one input video, "Merge" = the Merge Library tab
#   "Use mono?" only if the left/right check found left and right the same; "Type of audio?"; the Audio list
#   withAudio = "With audio" is selected; sizeTarget = 2-pass to a size, the audio is not asked (Get-SizeTargetAudio)
#   allowUntouched = $false where the audio is re-encoded anyway (speed-up, merge)
# Returns $true while the left/right check still runs (Start waits for it)
function Update-AudioFields {
    param (
        [string]$prefix,
        [bool]$withAudio,
        [bool]$sizeTarget,
        [bool]$allowUntouched
    )
    $ui = $app.Ui
    $answers = Get-AudioAnswers -check $app["$($prefix)MonoCheck"] -monoIndex $app["$($prefix)MonoIndex"] -audioTypeIndex $app["$($prefix)AudioTypeIndex"]
    Set-ComboItems -combo $ui["$($prefix)MonoCombo"] -texts (Get-MonoTexts) -selectedIndex $app["$($prefix)MonoIndex"]
    Set-Visible $ui["$($prefix)MonoField"] ($withAudio -and -not $sizeTarget -and $answers.AskMono)
    Set-ComboItems -combo $ui["$($prefix)AudioTypeCombo"] -texts (Get-AudioTypeTexts) -selectedIndex $app["$($prefix)AudioTypeIndex"]
    Set-Visible $ui["$($prefix)AudioTypeField"] ($withAudio -and -not $sizeTarget)
    $rules = Get-AudioChoiceRules -mono $answers.Mono -voice $answers.Voice -allowUntouched $allowUntouched
    # AudioCodec = the user's own choice ("" = recommended), kept as it is (also when it does not fit these answers);
    # AudioKey = the choice shown and used now
    $app["$($prefix)AudioKey"] = Set-AudioComboItems -combo $ui["$($prefix)AudioCodecCombo"] -rules $rules -selectedKey $app["$($prefix)AudioCodec"]
    Set-Visible $ui["$($prefix)AudioCodecField"] ($withAudio -and -not $sizeTarget)
    $ui["$($prefix)AudioCheckText"].Text = $answers.Text
    Set-Visible $ui["$($prefix)AudioCheckText"] ($withAudio -and [bool]$answers.Text)
    return ($withAudio -and -not $answers.Ready)
}

# Window timer: shows the progress of the left/right checks; when one is done, frees its runspace and updates the options
# (the Audio choice of the user is kept; with no choice it is the recommended one of the new answers)
function Update-MonoCheckUi {
    foreach ($prefix in @("", "Merge")) {
        $check = $app["$($prefix)MonoCheck"]
        if (-not $check -or -not $check.PowerShell) {
            continue
        }
        if (-not $check.State.Done) {
            $app.Ui["$($prefix)AudioCheckText"].Text = (Get-AudioAnswers -check $check -monoIndex 0 -audioTypeIndex 0).Text
            continue
        }
        try { $check.PowerShell.EndInvoke($check.Handle) | Out-Null } catch {}
        $check.PowerShell.Dispose()
        $check.Runspace.Dispose()
        $check.PowerShell = $null
        Update-OptionsUi
        # Only the "Checking the audio" line is replaced, not a message of an encode or an error
        if (-not $app.Job -and $app.Ui.StatusText.Text -like "Checking the audio*") {
            $app.Ui.StatusText.Text = Get-IdleStatusText
        }
    }
}

# $true if "Lossless" is selected (only possible in Reduce quality)
function Test-LosslessSelected {
    if ($app.Mode -ne "Reduce" -or $app.Ui.QualityCombo.SelectedIndex -lt 0) {
        return $false
    }
    return ((Get-QualityChoiceList -codec (Get-SelectedCodec))[$app.Ui.QualityCombo.SelectedIndex].Crf -eq 0)
}

# The mode of the selected tab: "Reduce", "SpeedUp", "WhatsApp" (normal), "WhatsAppDetailed" or "Merge"
function Get-SelectedMode {
    if ($app.Mode -eq "WhatsApp" -and $app.Ui.WhatsAppModeCombo.SelectedIndex -eq 1) {
        return "WhatsAppDetailed"
    }
    return $app.Mode
}

# $true if Input File Size is selected in the WhatsApp 180MB tab
function Test-TargetSizeSelected {
    return ($app.Mode -eq "WhatsApp" -and $app.Ui.WhatsAppModeCombo.SelectedIndex -eq 2)
}

# Get-AudioOnlyKbps for the chosen video and "Include audio": -1 = the video must be encoded (always, except in WhatsApp Normal)
function Get-SelectedAudioOnlyKbps {
    if (-not $app.Input -or (Get-SelectedMode) -ne "WhatsApp" -or (Test-TargetSizeSelected)) {
        return -1
    }
    return (Get-AudioOnlyKbps -sizeBytes $app.Input.SizeBytes -seconds $app.Input.DurationSeconds -videoCodec $app.Input.VideoCodec `
        -pixelFormat $app.Input.PixelFormat -audioKbps $app.Input.AudioKbps -withAudio ($app.AudioIncludeIndex -eq 0))
}

# The size in the Target size box, 0 if it is not a whole number of MB (at most 9 digits, so the size math stays exact)
function Get-TargetMB {
    $text = $app.Ui.TargetBox.Text.Trim()
    if ($text -match "^[1-9]\d{0,8}$") {
        return [int]$text
    }
    return 0
}

# "50MB" (Input File Size) or "180MB", the size of the 2-pass in the texts
function Get-SizeTargetText {
    if (-not (Test-TargetSizeSelected)) {
        return "180MB"
    }
    $targetMB = Get-TargetMB
    if ($targetMB -eq 0) {
        return "target size"
    }
    return "${targetMB}MB"
}

# The size math of the 2-pass as a text, or the smallest possible size if no bitrate is left for the video
function Get-SizeMathText {
    param (
        [int]$targetMB,
        [double]$seconds,
        [int]$audioKbps
    )
    # Whole seconds, as Get-VideoDuration reads them from ffmpeg (rounded to 1/100 s)
    $seconds = [math]::Floor($seconds + 0.005)
    if ($seconds -le 0) {
        return ""
    }
    $videoKbps = [math]::Floor($targetMB * 8000 / $seconds) - $audioKbps
    if ($videoKbps -le 0) {
        return "$targetMB MB is too small for $seconds s of video (the audio alone needs $audioKbps kbit/s), at least $([math]::Ceiling(($audioKbps + 1) * $seconds / 8000)) MB."
    }
    return "Video bitrate: $targetMB MB x 8000 / $seconds s - $audioKbps (audio) = $videoKbps kbit/s."
}

# The Resolution list, asked only for a video above 1080p (index 1 = 1080p is the default)
function Get-ResolutionTexts {
    param (
        [string]$size
    )
    return @("Keep original (no change)", "$size to 1080p (default)")
}

# The size of the output for the Resolution choice: Width and Height as stored in the file, Scale = "W:H" for the filters
# ("" = no scaling). The CPU gets sideways videos turned upright, so its sides are swapped; GPU frames are not turned.
function Get-OutputSize {
    $output = @{ Width = $app.Input.Width; Height = $app.Input.Height; Scale = @{ Gpu = ""; Cpu = "" } }
    $size = Get-Size1080p -width $app.Input.Width -height $app.Input.Height
    if ($size -and $app.Ui.ResolutionCombo.SelectedIndex -eq 1 -and -not (Test-LosslessSelected)) {
        $output.Width = $size.Width
        $output.Height = $size.Height
        $output.Scale.Gpu = "$($size.Width):$($size.Height)"
        $output.Scale.Cpu = $output.Scale.Gpu
        if ($app.Input.Sideways) {
            $output.Scale.Cpu = "$($size.Height):$($size.Width)"
        }
    }
    return $output
}

# The selected codec: "hevc" or "av1" (the Merge Library tab has its own list)
function Get-SelectedCodec {
    $combo = $app.Ui.CodecCombo
    if ($app.Mode -eq "Merge") {
        $combo = $app.Ui.MergeCodecCombo
    }
    return $CODEC_CHOICES[[math]::Max($combo.SelectedIndex, 0)].Codec
}

# The Video quality list of a codec (the first 3 are Good, Normal and Low in both)
function Get-QualityChoiceList {
    param (
        [string]$codec
    )
    if ($codec -eq "av1") {
        return $AV1_QUALITY_CHOICES
    }
    return $QUALITY_CHOICES
}

# GPU or CPU for the selected codec, for every encode that can run on the GPU:
# CPU if "CPU only" is selected in settings or the Intel GPU does not encode this codec
# Returns UseGpu, and Text = why the CPU is used
function Get-GpuDecision {
    param (
        [string]$codec
    )
    $cpuText = "CPU ($(Get-VideoEncoderName -useGpu $false -codec $codec))"
    if ($app.Settings.EncoderMode -eq "Cpu") {
        return @{ UseGpu = $false; Text = "$($cpuText): 'CPU only' is selected in settings." }
    }
    $usable = $app.Gpu.Usable
    if ($codec -eq "av1") {
        $usable = $app.Gpu.Av1Usable
    }
    if (-not $usable) {
        return @{ UseGpu = $false; Text = "$($cpuText): no usable Intel GPU for $($codec.ToUpper()) ($(Get-VideoEncoderName -useGpu $true -codec $codec) test encode did not work)." }
    }
    return @{ UseGpu = $true; Text = "" }
}

# Preset texts: the "Slow" time depends on the encoder (measured for HEVC: CPU +70-120%, GPU +30-50%)
function Get-PresetTexts {
    param (
        [string]$codec,
        [bool]$useGpu
    )
    if ($codec -eq "av1" -and -not $useGpu) {
        return $AV1_PRESET_TEXTS
    }
    $slowText = "Slow (about 70-120% more time)"
    if ($useGpu) {
        $slowText = "Slow (about 30-50% more time)"
    }
    if ($codec -eq "av1") {
        $slowText = "Slow (takes longer)"
    }
    return @("Medium (default, recommended)", $slowText)
}

# Decides where the (main) encode runs, same rules as the text mode:
#   CPU only for: WhatsApp normal (2-pass), Lossless, "CPU only" in settings, no usable Intel GPU for the codec
#   Video the Intel GPU does not decode (Test-GpuDecodesCodec): the CPU decodes it, the GPU encodes it
# Returns UseGpu and Text (shown in the window)
function Get-EncoderDecision {
    $mode = Get-SelectedMode
    $codec = Get-SelectedCodec
    $cpuText = "CPU ($(Get-VideoEncoderName -useGpu $false -codec $codec))"
    if ((Get-SelectedAudioOnlyKbps) -ge 0) {
        return @{ UseGpu = $false; Text = "copied, not encoded again." }
    }
    if ($mode -eq "WhatsApp") {
        return @{ UseGpu = $false; Text = "$($cpuText): 2-pass encoding runs on the CPU only (only 2-pass hits the $(Get-SizeTargetText) target exactly)." }
    }
    if (Test-LosslessSelected) {
        return @{ UseGpu = $false; Text = "$($cpuText): Lossless runs on the CPU only (hevc_qsv has no lossless mode)." }
    }
    $decision = Get-GpuDecision -codec $codec
    if (-not $decision.UseGpu) {
        return $decision
    }
    $gpuText = "$($app.Gpu.Name) ($(Get-VideoEncoderName -useGpu $true -codec $codec)"
    if ($mode -eq "WhatsAppDetailed") {
        return @{ UseGpu = $true; Text = "Speed-up: $gpuText), with fallback to $cpuText. 2-pass to 180MB (if needed): $cpuText." }
    }
    $wayText = "full QSV transcode"
    if ($app.Input -and -not (Test-GpuDecodesCodec -videoCodec $app.Input.VideoCodec)) {
        $wayText = "the CPU decodes the $($app.Input.VideoCodec) video"
    }
    return @{ UseGpu = $true; Text = "GPU: $gpuText, $wayText), with fallback to $cpuText." }
}

# Shows the fields of the selected mode and fills the lists that depend on mode / lossless / encoder
# $app.Updating: filling a list raises its "selection changed" event, which must not start another update
function Update-OptionsUi {
    if ($app.Updating) {
        return
    }
    $app.Updating = $true
    try {
        # Mode tabs, and the panel of the tab (one input video, or the Merge Library tab)
        foreach ($modeName in $MODES.Keys) {
            $app.Ui[$MODES[$modeName].Tab].IsChecked = ($modeName -eq $app.Mode)
        }
        Set-Visible $app.Ui.SingleVideoPanel ($app.Mode -ne "Merge")
        Set-Visible $app.Ui.MergePanel ($app.Mode -eq "Merge")
        if ($app.Mode -eq "Merge") {
            Update-MergeOptionFields
        } else {
            Update-OptionFields
        }
    } finally {
        $app.Updating = $false
    }
    Update-OutputUi
}

function Update-OptionFields {
    $ui = $app.Ui
    $mode = Get-SelectedMode
    $codec = Get-SelectedCodec
    $isSpeedUp = ($mode -eq "SpeedUp" -or $mode -eq "WhatsAppDetailed")

    $targetSizeSelected = Test-TargetSizeSelected
    if ($targetSizeSelected) {
        $ui.ModeDescriptionText.Text = $MODE_DESCRIPTIONS["WhatsAppSize"]
    } else {
        $ui.ModeDescriptionText.Text = $MODE_DESCRIPTIONS[$mode]
    }
    $ui.Under180Text.Text = ""
    if ($app.Input -and $mode -eq "WhatsApp" -and -not $targetSizeSelected) {
        $ui.Under180Text.Text = Get-Under180Text -sizeBytes $app.Input.SizeBytes
    }
    Set-Visible $ui.Under180Text ([bool]$ui.Under180Text.Text)
    $audioOnlyKbps = Get-SelectedAudioOnlyKbps
    $audioOnly = $audioOnlyKbps -ge 0
    if ($audioOnly) {
        $sameOrMono = (Get-AudioAnswers -check $app.MonoCheck -monoIndex 0 -audioTypeIndex 0).SameOrMono
        $ui.ModeDescriptionText.Text = (Get-AudioOnlyText -kbps $audioOnlyKbps -mono $sameOrMono) + " To encode it anyway, choose the mode Input File Size."
    }
    # The video is copied: no video options
    foreach ($field in @($ui.CodecField, $ui.PresetField, $ui.FpsField)) {
        Set-Visible $field (-not $audioOnly)
    }
    Set-Visible $ui.TargetField $targetSizeSelected
    Set-Visible $ui.WhatsAppModeField ($app.Mode -eq "WhatsApp")

    # Video quality: the whole list in Reduce File Size, Good / Normal / Low with a speed-up, none in WhatsApp normal
    # (HEVC and AV1 each keep their own choice: $app.QualityIndex, $app.Av1QualityIndex)
    $qualityChoices = Get-QualityChoiceList -codec $codec
    $qualityIndex = $app.QualityIndex
    if ($codec -eq "av1") {
        $qualityIndex = $app.Av1QualityIndex
    }
    if ($isSpeedUp) {
        $qualityChoices = $qualityChoices[0..2]
    }
    Set-ComboItems -combo $ui.QualityCombo -texts ($qualityChoices | ForEach-Object { $_.Text }) -selectedIndex $qualityIndex
    Set-Visible $ui.QualityField ($mode -ne "WhatsApp")
    Set-Visible $ui.RatioField $isSpeedUp
    $ratio = (Get-SpeedUpRatioList)[$ui.RatioCombo.SelectedIndex]
    $noAudioBySpeedUp = $isSpeedUp -and (Test-SpeedUpWithoutAudio -ratio $ratio)
    $lossless = Test-LosslessSelected
    Set-Visible $ui.CustomCrfField ($mode -eq "Reduce" -and $qualityChoices[$ui.QualityCombo.SelectedIndex].Crf -eq -1)
    if ($codec -eq "av1") {
        $ui.CustomCrfLabel.Text = "CRF value (1 to 63, higher value means more compression)"
    } else {
        $ui.CustomCrfLabel.Text = "CRF value (1 to 51, higher value means more compression)"
    }

    # HDR: only if the video is HDR, not for Lossless (Lossless keeps the source as it is)
    Set-Visible $ui.HdrField ([bool]($app.Input -and $app.Input.HdrType) -and -not $lossless -and -not $audioOnly)
    if ($app.Input -and $app.Input.HdrType) {
        $ui.HdrLabel.Text = "The video is detected as HDR ($($app.Input.HdrType))"
    }
    $hdrChoices = $HDR_CHOICES
    if ($codec -eq "av1") {
        $hdrChoices = $AV1_HDR_CHOICES
    }
    Set-ComboItems -combo $ui.HdrCombo -texts ($hdrChoices | ForEach-Object { $_.Text }) -selectedIndex $ui.HdrCombo.SelectedIndex

    $encoder = Get-EncoderDecision
    Set-ComboItems -combo $ui.PresetCombo -texts (Get-PresetTexts -codec $codec -useGpu $encoder.UseGpu) -selectedIndex $ui.PresetCombo.SelectedIndex

    # Resolution: only for a video above 1080p, not for Lossless
    $above1080p = [bool]($app.Input -and -not $lossless -and (Get-Size1080p -width $app.Input.Width -height $app.Input.Height))
    Set-Visible $ui.ResolutionField ($above1080p -and -not $audioOnly)
    if ($above1080p) {
        Set-ComboItems -combo $ui.ResolutionCombo -texts (Get-ResolutionTexts -size "$($app.Input.Width)x$($app.Input.Height)") -selectedIndex $ui.ResolutionCombo.SelectedIndex
    }

    # FPS: Lossless has its own list (frames are only dropped, never duplicated)
    if ($lossless) {
        $ui.FpsLabel.Text = "FPS (lossless: frames are only dropped, never duplicated)"
        Set-ComboItems -combo $ui.FpsCombo -texts ($LOSSLESS_FPS_CHOICES | ForEach-Object { $_.Text }) -selectedIndex $app.LosslessFpsIndex
    } else {
        $ui.FpsLabel.Text = "FPS"
        Set-ComboItems -combo $ui.FpsCombo -texts ($FPS_CHOICES | ForEach-Object { $_.Text }) -selectedIndex $app.FpsIndex
    }
    # VFR type: only for the VFR choices (not for Lossless, its "Max N" removes only exact repeats)
    $showVfrType = (-not $lossless) -and (-not $audioOnly) -and $FPS_CHOICES[$ui.FpsCombo.SelectedIndex].Vfr
    Set-Visible $ui.VfrTypeField $showVfrType

    # Audio
    $hasAudio = (-not $app.Input) -or $app.Input.HasAudio
    if ($hasAudio) {
        Set-ComboItems -combo $ui.AudioIncludeCombo -texts $AUDIO_INCLUDE_CHOICES -selectedIndex $app.AudioIncludeIndex
        $ui.AudioIncludeCombo.IsEnabled = $true
    } else {
        Set-ComboItems -combo $ui.AudioIncludeCombo -texts @("Without audio (the video has no audio track)") -selectedIndex 0
        $ui.AudioIncludeCombo.IsEnabled = $false
    }
    if ($hasAudio -and $noAudioBySpeedUp) {
        Set-ComboItems -combo $ui.AudioIncludeCombo -texts @("Without audio (speed up 7x and more is without audio)") -selectedIndex 0
        $ui.AudioIncludeCombo.IsEnabled = $false
    }
    $withAudio = $hasAudio -and (-not $noAudioBySpeedUp) -and $ui.AudioIncludeCombo.SelectedIndex -eq 0
    # Untouched only where the video is not sped up (Reduce File Size); WhatsApp normal does not ask the audio
    $app.WaitingForMonoCheck = Update-AudioFields -prefix "" -withAudio $withAudio -sizeTarget ($mode -eq "WhatsApp") -allowUntouched ($mode -eq "Reduce")

    # Notes under the options
    $notes = @()
    if ($showVfrType) {
        $notes += $VFR_TYPE_CHOICES[$ui.VfrTypeCombo.SelectedIndex].Note
    }
    if ($mode -eq "WhatsApp" -and $withAudio -and -not $audioOnly) {
        $notes += "Audio: Opus 64k mono if left and right are the same, otherwise Opus 96k stereo (the $(Get-SizeTargetText) math subtracts the audio bitrate)."
    }
    if ($targetSizeSelected -and $app.Input -and (Get-TargetMB) -gt 0 -and -not $app.WaitingForMonoCheck) {
        $audioKbps = 0
        if ($withAudio) {
            $audioKbps = 96
            if ((Get-AudioAnswers -check $app.MonoCheck -monoIndex 0 -audioTypeIndex 0).SameOrMono) {
                $audioKbps = 64
            }
        }
        $notes += Get-SizeMathText -targetMB (Get-TargetMB) -seconds $app.Input.DurationSeconds -audioKbps $audioKbps
        if ((Get-TargetMB) * 1000000 -ge $app.Input.SizeBytes) {
            $notes += "The target is not smaller than the input file: the quality does not get better than the input."
        }
    }
    if ($mode -eq "WhatsAppDetailed" -and $withAudio) {
        $notes += "If the 2-pass to 180MB is needed, its audio is Opus 64k mono if mono was chosen, otherwise Opus 96k stereo (the 180MB math subtracts the audio bitrate)."
    }
    if ($lossless) {
        $notes += "Lossless keeps every pixel exactly, also the compression artifacts of the input, so the output is often larger than the input. The size is estimated before encoding."
    }
    if ($lossless -and $app.Input -and $app.Input.PixelFormat -notin @("yuv420p", "yuvj420p")) {
        $notes += "Lossless: the source is $($app.Input.PixelFormat), it is kept as is (not converted to 8-bit), because the conversion would not be lossless."
    }
    $ui.OptionsNoteText.Text = ($notes -join "`n")
    Set-Visible $ui.OptionsNoteText ($notes.Count -gt 0)

    # The encoder line is about the video: the audio is always encoded on the CPU (light work)
    $ui.EncoderText.Text = "Video: $($encoder.Text) Audio: CPU."
}

# Output folder and file name preview
function Update-OutputUi {
    if ($app.Mode -eq "Merge") {
        Update-MergeOutputUi
        return
    }
    $ui = $app.Ui
    $folder = Get-OutputFolder
    if ($folder) {
        $ui.OutputFolderRun.Text = $folder
    } else {
        $ui.OutputFolderRun.Text = "(same folder as the input video)"
    }
    if ($folder -and $app.InputFilename) {
        $baseName = [System.IO.Path]::GetFileNameWithoutExtension($app.InputFilename)
        $ui.OutputFileRun.Text = Split-Path (Get-FreeOutputPath -folder $folder -baseName "${baseName}_output") -Leaf
    } else {
        $ui.OutputFileRun.Text = "-"
    }
    Set-Visible $ui.UseInputFolderButton ([bool]$app.CustomOutputFolder)
    $ui.StartButton.IsEnabled = ([bool]$app.InputFilename -and -not $app.Job -and -not $app.WaitingForMonoCheck)
}

# Output folder: the folder chosen with "Change...", otherwise the folder of the input video
function Get-OutputFolder {
    if ($app.CustomOutputFolder) {
        return $app.CustomOutputFolder
    }
    if ($app.InputFilename) {
        return (Split-Path $app.InputFilename -Parent)
    }
    return ""
}

# Selects the input video (from the text box, Browse or drag and drop)
function Set-InputVideo {
    param (
        [string]$path
    )
    $ui = $app.Ui
    $path = $path.Trim().Trim('"')
    $app.InputFilename = ""
    $app.Input = $null
    Stop-MonoCheck -check $app.MonoCheck
    $app.MonoCheck = $null
    if (-not $path) {
        $ui.InputInfoText.Text = "No video selected."
        Update-OptionsUi
        return
    }
    # Same rule as the text mode: if there is no extension, .mp4 is assumed
    if (-not ($path -match "\.\w+$")) {
        $path += ".mp4"
    }
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        $ui.InputInfoText.Text = "File not found: $path"
        $ui.StatusText.Text = "File not found. Please check the path."
        Update-OptionsUi
        return
    }
    $path = (Resolve-Path -LiteralPath $path).ProviderPath
    $ui.InputPathBox.Text = $path
    $details = Get-InputVideoDetails -filename $path
    if (-not $details) {
        $ui.InputInfoText.Text = "This file has no video stream that ffprobe can read."
        $ui.StatusText.Text = "Please select a video file."
        Update-OptionsUi
        return
    }
    # Same as the text mode: the duration (from ffmpeg) is needed for 180MB and the lossless estimate
    if (-not (Test-VideoDurationReadable -filename $path)) {
        $ui.InputInfoText.Text = "Could not retrieve video duration."
        $ui.StatusText.Text = "Please select another video file."
        Update-OptionsUi
        return
    }
    $app.InputFilename = $path
    $app.Input = $details
    # The left/right check of the audio runs in the background while the options are chosen
    if ($details.HasAudio) {
        $app.MonoCheck = Start-MonoCheck -filenames @($path)
    }
    $ui.InputInfoText.Text = Format-InputVideoDetails -details $details
    $ui.ProgressBar.Value = 0
    $ui.ProgressDetailText.Text = " "
    Set-Visible $ui.OpenFolderButton $false
    Update-OptionsUi
    $ui.StatusText.Text = Get-IdleStatusText
}
#endregion


#region ===== Start: builds the commands from the options (HEVC: same as the 4 options of the text mode) =====

# Returns the options as values: Crf, HdrMode, Preset, Codec, Fps (Args, Filter), WithAudio, AudioArgs, AudioNote,
# AudioKbps, Mono, Ratio
# Returns Error (text) if an entry is not valid
function Get-SelectedOptions {
    $ui = $app.Ui
    $mode = Get-SelectedMode
    $options = @{ Error = ""; Codec = Get-SelectedCodec; TargetMB = 180 }
    if (Test-TargetSizeSelected) {
        $options.TargetMB = Get-TargetMB
        if ($options.TargetMB -eq 0) {
            $options.Error = "Invalid target size: enter a whole number of MB, e.g. 180 or 2000."
            return $options
        }
    }

    $options.Crf = 28
    $maxCrf = 51
    if ($options.Codec -eq "av1") {
        $maxCrf = 63
    }
    if ($mode -ne "WhatsApp") {
        $options.Crf = (Get-QualityChoiceList -codec $options.Codec)[$ui.QualityCombo.SelectedIndex].Crf
    }
    if ($options.Crf -eq -1) {
        $parsedCrf = 0
        if ([int]::TryParse($ui.CustomCrfBox.Text, [ref]$parsedCrf) -and $parsedCrf -ge 1 -and $parsedCrf -le $maxCrf) {
            $options.Crf = $parsedCrf
        } else {
            $options.Error = "Invalid CRF value: enter a whole number from 1 to $maxCrf."
            return $options
        }
    }

    $isSpeedUp = ($mode -eq "SpeedUp" -or $mode -eq "WhatsAppDetailed")
    $options.Ratio = 0
    if ($isSpeedUp) {
        $options.Ratio = [double](Get-SpeedUpRatioList)[$ui.RatioCombo.SelectedIndex]
    }

    $options.HdrMode = "sdr"
    if ($app.Input.HdrType -and $options.Crf -ne 0) {
        $options.HdrMode = $HDR_CHOICES[$ui.HdrCombo.SelectedIndex].Mode
    }

    $options.Preset = "medium"
    if ($ui.PresetCombo.SelectedIndex -eq 1) {
        $options.Preset = "slow"
    }

    if ($options.Crf -eq 0) {
        $options.Fps = $LOSSLESS_FPS_CHOICES[$ui.FpsCombo.SelectedIndex]
    } else {
        $fpsChoice = $FPS_CHOICES[$ui.FpsCombo.SelectedIndex]
        $fpsFilter = ""
        if ($fpsChoice.Vfr) {
            $fpsFilter = Get-VfrFilter -fpsCap $fpsChoice.FpsCap -vfrType $VFR_TYPE_CHOICES[$ui.VfrTypeCombo.SelectedIndex].Type
        }
        $options.Fps = @{ Args = $fpsChoice.Args; Filter = $fpsFilter }
    }

    $options.WithAudio = $app.Input.HasAudio -and $ui.AudioIncludeCombo.SelectedIndex -eq 0
    if ($isSpeedUp -and (Test-SpeedUpWithoutAudio -ratio $options.Ratio)) {
        $options.WithAudio = $false
    }
    $options.AudioArgs = "-an"
    $options.AudioNote = ""
    $options.AudioKbps = 0
    $options.Mono = $false
    if ($options.WithAudio) {
        $answers = Get-AudioAnswers -check $app.MonoCheck -monoIndex $app.MonoIndex -audioTypeIndex $app.AudioTypeIndex
        if ($mode -eq "WhatsApp") {
            $audio = Get-SizeTargetAudio -filename $app.InputFilename -mono $answers.SameOrMono -channels $answers.Channels
        } else {
            $audio = Get-AudioArgs -filename $app.InputFilename -choiceKey $app.AudioKey -mono $answers.Mono -channels $answers.Channels
            $options.Mono = $answers.Mono
        }
        $options.AudioArgs = $audio.Args
        $options.AudioNote = (@($answers.Text, $audio.Note) | Where-Object { $_ }) -join " "
        $options.AudioKbps = $audio.Kbps
    }
    return $options
}

# Builds the background work request for the selected mode
function Get-TranscodeRequest {
    param (
        [hashtable]$options
    )
    $filename = $app.InputFilename
    $folder = Get-OutputFolder
    $baseName = [System.IO.Path]::GetFileNameWithoutExtension($filename)
    $outputFilename = Get-FreeOutputPath -folder $folder -baseName "${baseName}_output"
    $encoder = Get-EncoderDecision
    $fps = @{ Args = $options.Fps.Args; Filter = $options.Fps.Filter }
    $notes = @()
    if ($options.AudioNote) {
        $notes += $options.AudioNote
    }
    $codec = $options.Codec
    $mode = Get-SelectedMode
    $request = @{
        OutputFilename = $outputFilename
        Notes          = $notes
        TotalSeconds   = $app.Input.DurationSeconds
        Codec          = $codec
        CpuEncoder     = Get-VideoEncoderName -useGpu $false -codec $codec
        SizeText       = "$($options.TargetMB)MB"
        Error          = ""
    }
    $outputSize = Get-OutputSize
    if ($outputSize.Scale.Gpu) {
        $request.Notes += "Resolution: $($app.Input.Width)x$($app.Input.Height) to $($outputSize.Width)x$($outputSize.Height)."
    }
    $svt = $null
    if ($codec -eq "av1") {
        $svt = Get-SvtAv1Settings -width $outputSize.Width -height $outputSize.Height -frameRate $app.Input.FrameRate -preset $options.Preset -fps $fps -twoPass ($mode -eq "WhatsApp")
    }

    switch ($mode) {
        "Reduce" {
            if ($options.Crf -eq 0) {
                # Lossless: same command as Reduce-VideoQuality in ReduceVideoQuality.ps1
                $request.Notes += "Lossless: using libx265 (CPU), hevc_qsv has no lossless mode."
                if ($app.Input.PixelFormat -ne "yuv420p" -and $app.Input.PixelFormat -ne "yuvj420p") {
                    $request.Notes += "Lossless: the source is $($app.Input.PixelFormat), it is kept as is (not converted to 8-bit), because the conversion would not be lossless."
                }
                if ($fps.Filter) {
                    $filterArgs = "-vf `"$($fps.Filter)`""
                } else {
                    $filterArgs = ""
                }
                $request.Kind = "Encode"
                $request.UseGpu = $false
                $request.CpuCommand = "ffmpeg -i `"$filename`" $filterArgs -vcodec libx265 -x265-params lossless=1 -preset $($options.Preset) $($fps.Args) $($options.AudioArgs) -tag:v hvc1 -movflags +faststart `"$outputFilename`""
                $request.StepText = "Lossless encode"
                $request.FilterArgs = $filterArgs
            } else {
                $request.Kind = "Encode"
                $request.UseGpu = $encoder.UseGpu
                $encode = @{ filename = $filename; outputFilename = $outputFilename; hdrMode = $options.HdrMode; crf = $options.Crf; preset = $options.Preset; fps = $fps; audioArgs = $options.AudioArgs; codec = $codec; svt = $svt; scale = $outputSize.Scale }
                if (Test-GpuDecodesCodec -videoCodec $app.Input.VideoCodec) {
                    $request.GpuCommand = Get-ReduceQualityCommand @encode -useGpu $true
                }
                $request.GpuEncodeCommand = Get-ReduceQualityCommand @encode -useGpu $true -cpuDecode $true
                $request.CpuCommand = Get-ReduceQualityCommand @encode -useGpu $false
                $request.StepText = "Encoding"
            }
        }
        "WhatsApp" {
            $audioOnlyKbps = Get-SelectedAudioOnlyKbps
            if ($audioOnlyKbps -ge 0) {
                $audioOnlyArgs = "-an"
                $sameOrMono = $false
                if ($audioOnlyKbps -gt 0) {
                    $answers = Get-AudioAnswers -check $app.MonoCheck -monoIndex 0 -audioTypeIndex 0
                    $sameOrMono = $answers.SameOrMono
                    $choiceKey = "opus-$audioOnlyKbps"
                    if ($sameOrMono) {
                        $choiceKey = "opus-64"
                    }
                    $audioOnlyArgs = (Get-AudioArgs -filename $filename -choiceKey $choiceKey -mono $sameOrMono -channels $answers.Channels).Args
                }
                $request.AudioOnlyCommand = Get-AudioOnlyCommand -filename $filename -outputFilename $outputFilename -videoCodec $app.Input.VideoCodec -audioArgs $audioOnlyArgs
                # The notes so far are about the 2-pass
                $request.TwoPassNotes = $request.Notes
                $request.Notes = @(Get-AudioOnlyText -kbps $audioOnlyKbps -mono $sameOrMono)
            }
            # Same math as WhatsApp-VideoQuality in ReduceVideoQuality.ps1 (180 x 8000 = 1440000)
            $duration = Get-VideoDuration -filename $filename
            if ($duration -le 0) {
                $request.Error = "The video is shorter than 1 second; the size math needs its duration in whole seconds."
                return $request
            }
            $videoFilter = Get-VideoFilter -useGpu $false -hdrMode $options.HdrMode -speedUpFilter "" -fpsFilter $fps.Filter -scale $outputSize.Scale
            $filterAndFpsArgs = $fps.Args
            if ($videoFilter) {
                $filterAndFpsArgs = "-vf `"$videoFilter`" $filterAndFpsArgs"
            }
            $pixelFormat = Get-CpuPixelFormat -hdrMode $options.HdrMode
            $bitrate = [math]::Floor($options.TargetMB * 8000 / $duration)
            if ($options.WithAudio) {
                # AAC 128k (not used: Opus keeps the same quality with fewer bits, so the video gets more of the 180MB)
                # $videoBitrate = [math]::Floor($bitrate - 128)
                # $audioArgs = "-c:a aac -b:a 128k"
                $videoBitrate = [math]::Floor($bitrate - $options.AudioKbps)
                $audioArgs = $options.AudioArgs
            } else {
                $videoBitrate = $bitrate
                $audioArgs = "-an"
            }
            $sizeMathText = Get-SizeMathText -targetMB $options.TargetMB -seconds $duration -audioKbps ($bitrate - $videoBitrate)
            if ($videoBitrate -le 0) {
                if ($request.AudioOnlyCommand) {
                    $request.Kind = "TwoPass"
                    $request.TwoPassError = $sizeMathText
                } else {
                    $request.Error = $sizeMathText
                }
                return $request
            }
            $twoPassNotes = @($sizeMathText)
            $commands = Get-TwoPassCommands -filename $filename -outputFilename $outputFilename -codec $codec -svt $svt -videoBitrate $videoBitrate -sizeText $request.SizeText `
                -preset $options.Preset -pixelFormat $pixelFormat -filterAndFpsArgs $filterAndFpsArgs -audioArgs $audioArgs
            $request.Kind = "TwoPass"
            $request.Pass1Command = $commands.Pass1
            $request.Pass2Command = $commands.Pass2
            if ($commands.Note) {
                $twoPassNotes += $commands.Note
            }
            if ($request.AudioOnlyCommand) {
                $request.TwoPassNotes += $twoPassNotes
            } else {
                $request.Notes += $twoPassNotes
            }
        }
        "SpeedUp" {
            $request.Kind = "Encode"
            $request.UseGpu = $encoder.UseGpu
            $encode = @{ filename = $filename; outputFilename = $outputFilename; hdrMode = $options.HdrMode; ratio = $options.Ratio; crf = $options.Crf; preset = $options.Preset; fps = $fps; audioArgs = $options.AudioArgs; codec = $codec; svt = $svt; scale = $outputSize.Scale }
            if (Test-GpuDecodesCodec -videoCodec $app.Input.VideoCodec) {
                $request.GpuCommand = Get-SpeedUpCommand @encode -useGpu $true
            }
            $request.GpuEncodeCommand = Get-SpeedUpCommand @encode -useGpu $true -cpuDecode $true
            $request.CpuCommand = Get-SpeedUpCommand @encode -useGpu $false
            $request.StepText = "Speeding up"
            $request.TotalSeconds = $app.Input.DurationSeconds / $options.Ratio
        }
        "WhatsAppDetailed" {
            # Temporary file in the output folder (never in the system temp folder), deleted at the end
            $tempFilename = Get-FreeOutputPath -folder $folder -baseName "temp"
            $request.Kind = "SpeedUpThenTwoPass"
            $request.UseGpu = $encoder.UseGpu
            $request.TempFilename = $tempFilename
            $encode = @{ filename = $filename; outputFilename = $tempFilename; hdrMode = $options.HdrMode; ratio = $options.Ratio; crf = $options.Crf; preset = $options.Preset; fps = $fps; audioArgs = $options.AudioArgs; codec = $codec; svt = $svt; scale = $outputSize.Scale }
            if (Test-GpuDecodesCodec -videoCodec $app.Input.VideoCodec) {
                $request.GpuCommand = Get-SpeedUpCommand @encode -useGpu $true
            }
            $request.GpuEncodeCommand = Get-SpeedUpCommand @encode -useGpu $true -cpuDecode $true
            $request.CpuCommand = Get-SpeedUpCommand @encode -useGpu $false
            $request.WithAudio = $options.WithAudio
            $request.Mono = $options.Mono
            $request.FpsArgs = $fps.Args
            $request.FpsFilter = $fps.Filter
            $request.Width = $outputSize.Width
            $request.Height = $outputSize.Height
            $request.PixelFormat = Get-CpuPixelFormat -hdrMode $options.HdrMode
            $request.Preset = $options.Preset
            $request.TotalSeconds = $app.Input.DurationSeconds / $options.Ratio
        }
    }
    return $request
}

# Start button
function Start-Transcode {
    $ui = $app.Ui
    if (-not $app.InputFilename -or $app.WaitingForMonoCheck) {
        return
    }
    $options = Get-SelectedOptions
    if ($options.Error) {
        [System.Windows.MessageBox]::Show($app.Window, $options.Error, "HEVC Transcoder", "OK", "Warning") | Out-Null
        return
    }
    $request = Get-TranscodeRequest -options $options
    if ($request.Error) {
        [System.Windows.MessageBox]::Show($app.Window, $request.Error, "HEVC Transcoder", "OK", "Warning") | Out-Null
        return
    }
    Save-AppSettings

    Set-RunningUi -running $true
    $ui.LogBox.Clear()
    Add-LogLine "Input: $($app.InputFilename)"
    Add-LogLine "Output: $($request.OutputFilename)"

    if ($app.Mode -eq "Reduce" -and $options.Crf -eq 0) {
        # Lossless: estimate the size first, then ask if the output may not be smaller than the input
        $estimateRequest = @{
            InputFilename = $app.InputFilename
            Duration      = Get-VideoDuration -filename $app.InputFilename
            FilterArgs    = $request.FilterArgs
            FpsArgs       = $options.Fps.Args
            Preset        = $options.Preset
            AudioArgs     = $options.AudioArgs
        }
        $app.PendingRequest = $request
        Start-BackgroundJob -jobFunction "Invoke-LosslessEstimateJob" -request $estimateRequest -onFinished {
            param($result)
            Complete-LosslessEstimate -result $result
        }
        return
    }
    Start-BackgroundJob -jobFunction "Invoke-TranscodeJob" -request $request -recordGraph $true -onFinished {
        param($result)
        Complete-Transcode -result $result
    }
}

# After the lossless size estimate: asks "Continue anyway?" if needed, then starts the encode
function Complete-LosslessEstimate {
    param (
        [hashtable]$result
    )
    if ($sync.CancelRequested -or $result.Status -ne "Done") {
        Complete-Transcode -result @{ Status = "Cancelled"; Message = "Cancelled. No output file was written." }
        return
    }
    $inputMB = $app.Input.SizeBytes / 1MB
    $estimateText = "Lossless: estimated output size about {0:N1} MB, input size {1:N1} MB." -f $result.EstimateMB, $inputMB
    Add-LogLine $estimateText
    $app.Ui.StatusText.Text = $estimateText
    if ($result.EstimateMB -ge $inputMB) {
        $question = "$estimateText`n`nThe output size may not be less than the input: lossless keeps every pixel exactly, also the compression artifacts of the input.`n`nContinue anyway?"
        $answer = [System.Windows.MessageBox]::Show($app.Window, $question, "HEVC Transcoder", "YesNo", "Warning", "No")
        if ($answer -ne "Yes") {
            Complete-Transcode -result @{ Status = "Cancelled"; Message = "Cancelled. No output file was written." }
            return
        }
    }
    Start-BackgroundJob -jobFunction "Invoke-TranscodeJob" -request $app.PendingRequest -recordGraph $true -onFinished {
        param($result)
        Complete-Transcode -result $result
    }
}

# When the background work is finished
function Complete-Transcode {
    param (
        [hashtable]$result
    )
    $ui = $app.Ui
    Set-RunningUi -running $false
    $ui.StatusText.Text = $result.Message
    $ui.ProgressDetailText.Text = " "
    if ($result.Status -eq "Done") {
        $ui.ProgressBar.Value = 100
        $ui.ProgressBar.Foreground = $app.Window.Resources["ProgressBarForegroundColor"]
        $app.LastOutputFilename = $result.OutputFilename
        Set-Visible $ui.OpenFolderButton $true
    } else {
        $ui.ProgressBar.Foreground = $app.Window.Resources["ProgressBarErrorColor"]
        if ($result.Status -eq "Failed") {
            $ui.LogToggle.IsChecked = $true
        }
    }
    Update-OutputUi
}

# Enables / disables the controls while an encode runs
function Set-RunningUi {
    param (
        [bool]$running
    )
    $ui = $app.Ui
    $names = @("ModeReduceTab", "ModeSpeedUpTab", "ModeWhatsAppTab", "InputPathBox", "BrowseButton", "ChangeOutputButton", "UseInputFolderButton", "OptionsPanel", "UpdateFfmpegMenuItem",
               "ModeMergeTab", "MergeLibraryBox", "MergeBrowseButton", "MergeChangeOutputButton", "MergeDefaultOutputButton", "MergeOptionsPanel")
    foreach ($name in $names) {
        $ui[$name].IsEnabled = -not $running
    }
    $ui.StartButton.IsEnabled = -not $running
    $ui.CancelButton.IsEnabled = $running
    $app.Window.AllowDrop = -not $running
    if ($running) {
        Set-Visible $ui.OpenFolderButton $false
        $ui.ProgressBar.Value = 0
        $ui.ProgressBar.ClearValue([System.Windows.Controls.Control]::ForegroundProperty)
        $ui.StatusText.Text = "Starting..."
    }
}

function Add-LogLine {
    param (
        [string]$text
    )
    $app.Ui.LogBox.AppendText("$text`r`n")
    $app.Ui.LogBox.ScrollToEnd()
}

# Window timer (4 times a second): log lines, progress, and the end of the background work
function Update-JobProgress {
    $ui = $app.Ui
    $line = $null
    while ($sync.LogQueue.TryDequeue([ref]$line)) {
        Add-LogLine $line
    }
    Update-MonoCheckUi
    if (-not $app.Job) {
        return
    }
    if ($sync.CancelRequested) {
        Stop-FfmpegProcesses
    }

    if ($sync.StepText -and -not $sync.CancelRequested) {
        $ui.StatusText.Text = $sync.StepText
    }
    $elapsed = (Get-Date) - $app.Job.StartTime
    $detail = "elapsed {0:hh\:mm\:ss}" -f $elapsed
    if ($sync.TotalSeconds -gt 0 -and $sync.DoneSeconds -gt 0) {
        $percent = [math]::Min(100, $sync.DoneSeconds / $sync.TotalSeconds * 100)
        $ui.ProgressBar.Value = $percent
        $detail = ("{0:N0}%   " -f $percent) + $detail
        # Read once: the background work empties it when the next step starts, and 0 would divide by zero
        $speed = $sync.Speed
        if ($speed -and [double]$speed -gt 0) {
            $left = [TimeSpan]::FromSeconds(($sync.TotalSeconds - $sync.DoneSeconds) / [double]$speed)
            $detail += ("   this step: about {0:hh\:mm\:ss} left   speed {1}x" -f $left, $speed)
        }
    }
    $ui.ProgressDetailText.Text = $detail

    if ($app.Job.RecordGraph) {
        Add-GraphSample
    }

    # Merge: total time left of all output files, below the Cancel button
    if ($sync.MergeProgress -and -not $sync.CancelRequested) {
        $secondsLeft = Get-MergeSecondsLeft -progress $sync.MergeProgress -runningDoneSeconds $sync.DoneSeconds
        if ($secondsLeft -ge 0) {
            $ui.TotalEtaText.Text = "Total: about $(Format-Duration -seconds $secondsLeft) left"
        } else {
            $ui.TotalEtaText.Text = "Total: measuring the speed..."
        }
        $ui.TotalEtaText.Visibility = "Visible"
    } else {
        $ui.TotalEtaText.Visibility = "Collapsed"
    }

    if ($app.Job.Handle.IsCompleted) {
        $job = $app.Job
        $app.Job = $null
        $ui.TotalEtaText.Visibility = "Collapsed"
        try {
            $job.PowerShell.EndInvoke($job.Handle) | Out-Null
        } catch {
            Add-LogLine "Error: $($_.Exception.Message)"
        }
        foreach ($errorRecord in $job.PowerShell.Streams.Error) {
            Add-LogLine "Error: $errorRecord"
        }
        $job.PowerShell.Dispose()
        $job.Runspace.Dispose()
        while ($sync.LogQueue.TryDequeue([ref]$line)) {
            Add-LogLine $line
        }
        $result = $sync.Result
        if (-not $result) {
            $result = @{ Status = "Failed"; Message = "Failed: the background work stopped without a result, see the log." }
        }
        & $job.OnFinished $result
    }
}

# Stops every ffmpeg started by this PowerShell (the encodes and the lossless test encodes), with their child processes
# (Chocolatey's ffmpeg.exe is a launcher that starts the real ffmpeg.exe)
function Stop-FfmpegProcesses {
    $children = Get-CimInstance Win32_Process -Filter "ParentProcessId = $PID AND Name LIKE 'ffmpeg%'" -ErrorAction SilentlyContinue
    foreach ($child in $children) {
        taskkill /PID $child.ProcessId /T /F 2>&1 | Out-Null
    }
}

# Cancel button
# The window timer keeps stopping ffmpeg until the background work has ended
# (the lossless estimate runs up to 3 test encodes one after the other)
function Stop-Transcode {
    $sync.CancelRequested = $true
    $app.Ui.StatusText.Text = "Cancelling..."
    $app.Ui.CancelButton.IsEnabled = $false
    Stop-FfmpegProcesses
}
#endregion


#region ===== Window: Merge Library tab (same questions and rules as Merger.ps1) =====

# Status line when nothing runs: what to do next in the selected tab
# (the waiting flags are set by Update-OptionsUi, so call this after it)
function Get-IdleStatusText {
    $checkText = "Checking the audio (left and right the same?). Start is possible when it is done."
    if ($app.Mode -eq "Merge") {
        if ($app.Merge -and $app.MergeWaitingForMonoCheck) {
            return $checkText
        }
        if ($app.Merge) {
            return "Ready. Check the options and click Start."
        }
        return "Select a library folder to start."
    }
    if ($app.InputFilename -and $app.WaitingForMonoCheck) {
        return $checkText
    }
    if ($app.InputFilename) {
        return "Ready. Check the options and click Start."
    }
    return "Select a video to start."
}

# A remembered list index, or the default if it was not saved
function Get-SavedIndex {
    param (
        $value,
        [int]$default
    )
    if ($null -eq $value) {
        return $default
    }
    return [int]$value
}

# The selected merge mode: "Reduce", "SpeedUp", "TargetSize" or "Lossless"
function Get-SelectedMergeMode {
    return $MERGE_MODE_CHOICES[[math]::Max($app.Ui.MergeModeCombo.SelectedIndex, 0)].Mode
}

# $true if "One file per top-level folder" is selected (only offered if the library has more than one)
function Test-MergePerFolderSelected {
    return ([bool]$app.Merge -and $app.Merge.FolderGroupCount -gt 1 -and $app.Ui.MergeOutputCombo.SelectedIndex -eq 1)
}

# The output files of the selected output choice: list of @{ Name; Videos } (Get-MergeGroups)
function Get-SelectedMergeGroups {
    return (Get-MergeGroups -libraryFolder $app.Merge.LibraryFolder -videoFiles $app.Merge.VideoFiles -perFolder (Test-MergePerFolderSelected))
}

# Output folder: the folder chosen with "Change...", otherwise the folder that contains the library ("" for a whole drive)
function Get-MergeOutputFolder {
    if ($app.MergeOutputFolder) {
        return $app.MergeOutputFolder
    }
    if ($app.Merge) {
        return (Split-Path $app.Merge.LibraryFolder -Parent)
    }
    return ""
}

# $true if output files above 1080p are made 1080p (never for Lossless)
function Test-MergeTo1080p {
    return ($app.Ui.MergeResolutionCombo.SelectedIndex -eq 1 -and (Get-SelectedMergeMode) -ne "Lossless")
}

# Which encoder the merge uses, as text for the window (Get-MergePlan decides which videos the CPU decodes)
function Get-MergeEncoderText {
    param (
        [string]$mode,
        [string]$codec
    )
    $cpuText = "CPU ($(Get-VideoEncoderName -useGpu $false -codec $codec))"
    if ($mode -eq "TargetSize") {
        return "$($cpuText): 2-pass encoding runs on the CPU only (only 2-pass hits the target size exactly)."
    }
    if ($mode -eq "Lossless") {
        return "$($cpuText): Lossless runs on the CPU only (hevc_qsv has no lossless mode)."
    }
    $decision = Get-GpuDecision -codec $codec
    if (-not $decision.UseGpu) {
        return $decision.Text
    }
    $text = "GPU: $($app.Gpu.Name) ($(Get-VideoEncoderName -useGpu $true -codec $codec), full QSV transcode), with fallback to $cpuText."
    if ($app.Merge) {
        $cpuDecodeCount = 0
        foreach ($group in (Get-SelectedMergeGroups)) {
            $infos = @($group.Videos | ForEach-Object { $app.Merge.VideoInfos[$_] })
            $format = Get-MergeVideoFormat -videoInfos $infos -to1080p (Test-MergeTo1080p)
            $cpuDecodeCount += @($infos | Where-Object { Get-MergeCpuDecodeReason -videoInfo $_ -format $format }).Count
        }
        if ($cpuDecodeCount -gt 0) {
            $text += " Decoded and scaled on the CPU, encoded on the GPU: $(Format-VideoCount -count $cpuDecodeCount) (another size, rotated, non-square pixels or a codec the GPU does not decode; the Log shows which)."
        }
    }
    return $text
}

# Shows the fields of the selected merge mode and fills the lists that depend on it (same rules as Start-Merger)
function Update-MergeOptionFields {
    $ui = $app.Ui
    $merge = $app.Merge
    $codec = Get-SelectedCodec
    # AV1 has no Lossless (only HEVC lossless is proven)
    $modeChoices = $MERGE_MODE_CHOICES
    if ($codec -eq "av1") {
        $modeChoices = $MERGE_MODE_CHOICES[0..2]
    }
    Set-ComboItems -combo $ui.MergeModeCombo -texts ($modeChoices | ForEach-Object { $_.Text }) -selectedIndex $ui.MergeModeCombo.SelectedIndex
    Set-ComboItems -combo $ui.MergeQualityCombo -texts ((Get-QualityChoiceList -codec $codec)[0..2] | ForEach-Object { $_.Text }) -selectedIndex $ui.MergeQualityCombo.SelectedIndex
    $mode = Get-SelectedMergeMode
    $lossless = ($mode -eq "Lossless")

    Set-Visible $ui.MergeOutputField ([bool]$merge -and $merge.FolderGroupCount -gt 1)
    Set-Visible $ui.MergeSubtitleField ([bool]$merge -and $merge.LabelCounts.Count -gt 0)
    Set-Visible $ui.MergeRatioField ($mode -eq "SpeedUp")
    Set-Visible $ui.MergeQualityField ($mode -in @("Reduce", "SpeedUp"))
    Set-Visible $ui.MergeTargetField ($mode -eq "TargetSize")

    # Resolution: only if the most common size of an output file is above 1080p, not for Lossless
    $sizeAbove1080p = ""
    if ($merge -and -not $lossless) {
        foreach ($group in (Get-SelectedMergeGroups)) {
            $groupFormat = Get-MergeVideoFormat -videoInfos @($group.Videos | ForEach-Object { $merge.VideoInfos[$_] })
            if (-not $sizeAbove1080p -and (Get-Size1080p -width $groupFormat.Width -height $groupFormat.Height)) {
                $sizeAbove1080p = "$($groupFormat.Width)x$($groupFormat.Height)"
            }
        }
    }
    Set-Visible $ui.MergeResolutionField ([bool]$sizeAbove1080p)
    if ($sizeAbove1080p) {
        Set-ComboItems -combo $ui.MergeResolutionCombo -texts (Get-ResolutionTexts -size $sizeAbove1080p) -selectedIndex $ui.MergeResolutionCombo.SelectedIndex
    }

    $encoderText = Get-MergeEncoderText -mode $mode -codec $codec
    Set-ComboItems -combo $ui.MergePresetCombo -texts (Get-PresetTexts -codec $codec -useGpu $encoderText.StartsWith("GPU")) -selectedIndex $ui.MergePresetCombo.SelectedIndex

    # FPS: Lossless has its own list (frames are only dropped, never duplicated)
    if ($lossless) {
        $ui.MergeFpsLabel.Text = "FPS (lossless: frames are only dropped, never duplicated)"
        Set-ComboItems -combo $ui.MergeFpsCombo -texts ($LOSSLESS_FPS_CHOICES | ForEach-Object { $_.Text }) -selectedIndex $app.MergeLosslessFpsIndex
    } else {
        $ui.MergeFpsLabel.Text = "FPS"
        Set-ComboItems -combo $ui.MergeFpsCombo -texts ($FPS_CHOICES | ForEach-Object { $_.Text }) -selectedIndex $app.MergeFpsIndex
    }
    $showVfrType = (-not $lossless) -and $FPS_CHOICES[$ui.MergeFpsCombo.SelectedIndex].Vfr
    Set-Visible $ui.MergeVfrTypeField $showVfrType

    # Audio
    $anyAudio = (-not $merge) -or [bool]($merge.AllInfos | Where-Object { $_.HasAudio })
    $ratio = (Get-SpeedUpRatioList)[$ui.MergeRatioCombo.SelectedIndex]
    $noAudioBySpeedUp = ($mode -eq "SpeedUp") -and (Test-SpeedUpWithoutAudio -ratio $ratio)
    if (-not $anyAudio) {
        Set-ComboItems -combo $ui.MergeAudioIncludeCombo -texts @("Without audio (no video has an audio track)") -selectedIndex 0
        $ui.MergeAudioIncludeCombo.IsEnabled = $false
    } elseif ($noAudioBySpeedUp) {
        Set-ComboItems -combo $ui.MergeAudioIncludeCombo -texts @("Without audio (speed up 7x and more is without audio)") -selectedIndex 0
        $ui.MergeAudioIncludeCombo.IsEnabled = $false
    } else {
        Set-ComboItems -combo $ui.MergeAudioIncludeCombo -texts $AUDIO_INCLUDE_CHOICES -selectedIndex $app.MergeAudioIncludeIndex
        $ui.MergeAudioIncludeCombo.IsEnabled = $true
    }
    $withAudio = $anyAudio -and (-not $noAudioBySpeedUp) -and $ui.MergeAudioIncludeCombo.SelectedIndex -eq 0
    # No Untouched (the merge re-encodes the audio); Target size does not ask the audio
    $app.MergeWaitingForMonoCheck = Update-AudioFields -prefix "Merge" -withAudio $withAudio -sizeTarget ($mode -eq "TargetSize") -allowUntouched $false

    # Notes under the options
    $notes = @()
    if ($showVfrType) {
        $notes += $VFR_TYPE_CHOICES[$ui.MergeVfrTypeCombo.SelectedIndex].Note
    }
    if ($mode -eq "TargetSize") {
        $notes += "2-pass: each output file gets the chosen size; the video bitrate is the size in MB x 8000 / duration in seconds (kbit/s)."
        if ($withAudio) {
            $notes += "Audio: Opus 64k mono if left and right are the same, otherwise Opus 96k stereo (the target size math subtracts the audio bitrate)."
        }
    }
    if ($merge -and $withAudio -and $mode -ne "TargetSize") {
        $notes += "AAC 'original bitrate' is the highest audio bitrate of the videos: $($merge.HighestAacKbps)k."
    }
    if ($lossless) {
        $notes += "Lossless: the video is lossless (every frame bit-identical to the decoded source), the audio is re-encoded (Audio). Lossless output is often larger than the input; the size is estimated before encoding."
    }
    if ($merge) {
        $subtitleMode = $MERGE_SUBTITLE_CHOICES[$ui.MergeSubtitleCombo.SelectedIndex].Mode
        if ($merge.LabelCounts.Count -gt 0 -and $subtitleMode -in @("embed", "both")) {
            $notes += "Embedded subtitles (mov_text): text and times are kept; cue positions like 'line:15%' and voice tags like <v Name> are lost. The separate .vtt file keeps them."
        }
        if ($lossless) {
            $losslessProblem = ""
            foreach ($group in (Get-SelectedMergeGroups)) {
                $groupInfos = @($group.Videos | ForEach-Object { $merge.VideoInfos[$_] })
                $problem = Test-MergeLosslessPossible -videoInfos $groupInfos -keepEveryFrame ($LOSSLESS_FPS_CHOICES[$ui.MergeFpsCombo.SelectedIndex].Filter -eq "")
                if ($problem -and -not $losslessProblem) {
                    $losslessProblem = $problem
                }
            }
            if ($losslessProblem) {
                $notes += "Lossless is not possible: $losslessProblem. Please choose another mode."
            }
        }
        if ($merge.AllInfos | Where-Object { $_.HdrType }) {
            if ($lossless) {
                $notes += "HDR videos found: Lossless keeps them as they are (HDR, not 8-bit)."
            } else {
                $notes += "HDR videos found: they are converted to SDR with tone mapping, the output is 8-bit."
            }
        }
        $format = Get-MergeVideoFormat -videoInfos $merge.AllInfos -to1080p (Test-MergeTo1080p)
        $otherSizes = @($merge.AllInfos | Where-Object { Test-MergeOtherSize -videoInfo $_ -format $format })
        if ($otherSizes.Count -gt 0 -and -not $lossless) {
            $notes += "Other size than $($format.SourceWidth)x$($format.SourceHeight), or rotated: $($otherSizes.Count) of $(Format-VideoCount -count $merge.AllInfos.Count), scaled to fit with black bars (on the CPU)."
        }
        if ($format.MixedFrameRates -and -not $lossless -and $FPS_CHOICES[$ui.MergeFpsCombo.SelectedIndex].Args -eq "") {
            $notes += "The videos have different frame rates: FPS 'Original' uses the most common one of each output file."
        }
    }
    $notes += "Parts are made in '<output name>.parts' in the output folder and deleted at the end. Cancel keeps the finished parts: Start the same merge again to continue."
    $ui.MergeNoteText.Text = ($notes -join "`n")

    $ui.MergeEncoderText.Text = "Video: $encoderText Audio: CPU."
}

# Output folder and file names preview of the Merge Library tab
function Update-MergeOutputUi {
    $ui = $app.Ui
    $folder = Get-MergeOutputFolder
    if ($folder) {
        $ui.MergeOutputFolderRun.Text = $folder
    } elseif ($app.Merge) {
        $ui.MergeOutputFolderRun.Text = "(the library is a whole drive: click Change... to select an output folder)"
    } else {
        $ui.MergeOutputFolderRun.Text = "(the folder that contains the library)"
    }
    $ui.MergeOutputFilesRun.Text = "-"
    if ($app.Merge -and $folder) {
        $names = @(Get-SelectedMergeGroups | ForEach-Object { (Split-Path (Get-FreeMergeOutputBase -outputFolder $folder -name $_.Name -subtitleFileEndings @()) -Leaf) + ".mp4" })
        if ($names.Count -le 3) {
            $ui.MergeOutputFilesRun.Text = $names -join ", "
        } else {
            $ui.MergeOutputFilesRun.Text = "$($names[0..2] -join ', ') ... ($($names.Count) files)"
        }
    }
    Set-Visible $ui.MergeDefaultOutputButton ([bool]$app.MergeOutputFolder)
    $ui.StartButton.IsEnabled = ([bool]$app.Merge -and -not $app.Job -and -not $app.MergeWaitingForMonoCheck)
}

# Selects the library folder (from the text box, Browse or drag and drop) and reads it in the background
function Set-MergeLibrary {
    param (
        [string]$path
    )
    if ($app.Job) {
        return
    }
    $ui = $app.Ui
    $path = $path.Trim().Trim('"')
    $app.Merge = $null
    Stop-MonoCheck -check $app.MergeMonoCheck
    $app.MergeMonoCheck = $null
    $app.MergeLibraryText = $path
    $ui.MergeListBox.Clear()
    Set-Visible $ui.MergeListBox $false
    if (-not $path) {
        $ui.MergeInfoText.Text = "No library selected."
        Update-OptionsUi
        return
    }
    if (-not (Test-Path -LiteralPath $path -PathType Container)) {
        $ui.MergeInfoText.Text = "Folder not found: $path"
        $ui.StatusText.Text = "Folder not found. Please check the path."
        Update-OptionsUi
        return
    }
    $path = (Resolve-Path -LiteralPath $path).ProviderPath
    $app.MergeLibraryText = $path
    $ui.MergeLibraryBox.Text = $path
    $ui.MergeInfoText.Text = "Reading the library..."
    Update-OptionsUi
    Set-RunningUi -running $true
    Start-BackgroundJob -jobFunction "Invoke-MergeScanJob" -request @{ LibraryFolder = $path } -onFinished {
        param($result)
        Complete-MergeScan -result $result
    }
}

# When the library is read: shows the videos in merge order and the subtitles, fills the output list
function Complete-MergeScan {
    param (
        [hashtable]$result
    )
    $ui = $app.Ui
    Set-RunningUi -running $false
    $ui.ProgressBar.Value = 0
    $ui.ProgressDetailText.Text = " "
    $ui.StatusText.Text = Get-IdleStatusText
    if ($result.Status -ne "Done") {
        $ui.MergeInfoText.Text = $result.Message
        $ui.StatusText.Text = $result.Message
        Update-OptionsUi
        return
    }
    if ($result.VideoFiles.Count -eq 0) {
        $ui.MergeInfoText.Text = "No video files found in this folder or its subfolders."
        $ui.StatusText.Text = "Please select another folder."
        Update-OptionsUi
        return
    }
    if ($result.Unreadable.Count -gt 0) {
        $ui.MergeInfoText.Text = "These files have no video or no duration that ffprobe can read, so the library cannot be merged:`n" + ($result.Unreadable -join "`n")
        $ui.StatusText.Text = "Please remove or fix these files, then select the library again."
        Update-OptionsUi
        return
    }

    $libraryFolder = $result.LibraryFolder
    $allInfos = @($result.VideoFiles | ForEach-Object { $result.VideoInfos[$_] })
    # (Get-MergeGroups returns its list as one object, so it is assigned first, not wrapped in @())
    $folderGroups = Get-MergeGroups -libraryFolder $libraryFolder -videoFiles $result.VideoFiles -perFolder $true
    $app.Merge = @{
        LibraryFolder    = $libraryFolder
        VideoFiles       = $result.VideoFiles
        VideoInfos       = $result.VideoInfos
        AllInfos         = $allInfos
        LabelCounts      = $result.LabelCounts
        FolderGroupCount = $folderGroups.Count
        HighestAacKbps   = Get-MergeAacBitrateKbps -videoInfos $allInfos
    }
    # The left/right check of the audio (one check for all videos with audio) runs in the background while the options are chosen
    $audioFiles = @($allInfos | Where-Object { $_.HasAudio } | ForEach-Object { $_.Path })
    if ($audioFiles.Count -gt 0) {
        $app.MergeMonoCheck = Start-MonoCheck -filenames $audioFiles
    }

    $lines = @()
    for ($i = 0; $i -lt $allInfos.Count; $i++) {
        $relativePath = $allInfos[$i].Path.Substring($libraryFolder.TrimEnd("\").Length + 1)
        $lines += "{0,4}. {1}  ({2})" -f ($i + 1), $relativePath, [TimeSpan]::FromSeconds([math]::Round([double]$allInfos[$i].Duration)).ToString("g")
    }
    $ui.MergeListBox.Text = $lines -join "`r`n"
    Set-Visible $ui.MergeListBox $true

    $totalText = Format-Duration -seconds (Get-TotalDuration -videoInfos $allInfos)
    $info = "$(Format-VideoCount -count $allInfos.Count), $totalText in total, in this order (human order, folders and files sorted together by name)."
    if ($result.LabelCounts.Count -gt 0) {
        $labelTexts = $result.LabelCounts.Keys | ForEach-Object { "'$_' in $($result.LabelCounts[$_]) of $($allInfos.Count) videos" }
        $info += "`nSubtitles found: $($labelTexts -join ', ')"
    } else {
        $info += "`nNo subtitles found (.vtt, .srt, .ass, .ssa next to the videos, or text subtitle tracks in the videos)."
    }
    $ui.MergeInfoText.Text = $info
    if ($app.Merge.FolderGroupCount -gt 1) {
        Set-ComboItems -combo $ui.MergeOutputCombo -texts @("One file for the whole library", "One file per top-level folder ($($app.Merge.FolderGroupCount) files)") -selectedIndex $app.MergeOutputIndex
    }
    Update-OptionsUi
    $ui.StatusText.Text = Get-IdleStatusText
}

# The merge options from the window, in the form Get-MergePlan and Invoke-MergeGroup take (same as Start-Merger builds them)
# Returns Error (text) if an entry is not valid
function Get-MergeSelectedOptions {
    $ui = $app.Ui
    $merge = $app.Merge
    $mode = Get-SelectedMergeMode
    $codec = Get-SelectedCodec
    $options = @{ Mode = $mode; Codec = $codec; Ratio = 1; Crf = 28; Preset = "medium"; WithAudio = $false; AudioArgs = ""; AudioKbps = 0; TargetMB = 0; UseGpu = $false; SubtitleMode = "none"; To1080p = Test-MergeTo1080p; Error = "" }

    if ($mode -in @("Reduce", "SpeedUp")) {
        $options.UseGpu = (Get-GpuDecision -codec $codec).UseGpu
        $options.Crf = (Get-QualityChoiceList -codec $codec)[$ui.MergeQualityCombo.SelectedIndex].Crf
    }
    if ($mode -eq "SpeedUp") {
        $options.Ratio = (Get-SpeedUpRatioList)[$ui.MergeRatioCombo.SelectedIndex]
    }
    if ($mode -eq "TargetSize") {
        $targetMB = 0
        if (-not ([int]::TryParse($ui.MergeTargetBox.Text.Trim(), [ref]$targetMB) -and $targetMB -ge 1)) {
            $options.Error = "Invalid target size: enter a whole number of MB, e.g. 180 or 2000."
            return $options
        }
        $options.TargetMB = $targetMB
    }
    if ($ui.MergePresetCombo.SelectedIndex -eq 1) {
        $options.Preset = "slow"
    }

    if ($mode -eq "Lossless") {
        $fpsChoice = $LOSSLESS_FPS_CHOICES[$ui.MergeFpsCombo.SelectedIndex]
        $options.Fps = @{ Args = $fpsChoice.Args; Filter = $fpsChoice.Filter }
    } else {
        $fpsChoice = $FPS_CHOICES[$ui.MergeFpsCombo.SelectedIndex]
        $fpsFilter = ""
        if ($fpsChoice.Vfr) {
            $fpsFilter = Get-VfrFilter -fpsCap $fpsChoice.FpsCap -vfrType $VFR_TYPE_CHOICES[$ui.MergeVfrTypeCombo.SelectedIndex].Type
        }
        $options.Fps = @{ Args = $fpsChoice.Args; Filter = $fpsFilter }
    }

    # MergeAudioIncludeCombo shows only "Without audio" if no video has audio or the speed up is 7x or more
    $options.WithAudio = $ui.MergeAudioIncludeCombo.IsEnabled -and $ui.MergeAudioIncludeCombo.SelectedIndex -eq 0
    # The parts have 16-bit stereo FLAC audio (Get-MergePartCommands), so the join gets 2 channels
    if ($options.WithAudio) {
        $answers = Get-AudioAnswers -check $app.MergeMonoCheck -monoIndex $app.MergeMonoIndex -audioTypeIndex $app.MergeAudioTypeIndex
        if ($mode -eq "TargetSize") {
            $audio = Get-SizeTargetAudio -filename "" -mono $answers.SameOrMono -channels 2
        } else {
            $audio = Get-AudioArgs -filename "" -choiceKey $app.MergeAudioKey -mono $answers.Mono -channels 2 -originalKbps $merge.HighestAacKbps
        }
        $options.AudioArgs = $audio.Args
        $options.AudioKbps = $audio.Kbps
    }
    if ($merge.LabelCounts.Count -gt 0) {
        $options.SubtitleMode = $MERGE_SUBTITLE_CHOICES[$ui.MergeSubtitleCombo.SelectedIndex].Mode
    }
    return $options
}

# Start button in the Merge Library tab: checks the options, builds the plan (Get-MergePlan), then starts the merge
# (Lossless: first the size estimate)
function Start-Merge {
    $ui = $app.Ui
    $merge = $app.Merge
    if (-not $merge -or $app.MergeWaitingForMonoCheck) {
        return
    }
    $showWarning = { param($text) [System.Windows.MessageBox]::Show($app.Window, $text, "HEVC Transcoder", "OK", "Warning") | Out-Null }
    $options = Get-MergeSelectedOptions
    if ($options.Error) {
        & $showWarning $options.Error
        return
    }
    $outputFolder = Get-MergeOutputFolder
    if (-not $outputFolder) {
        & $showWarning "The library is a whole drive: click Change... and select an output folder on another drive."
        return
    }
    if (-not (Test-Path -LiteralPath $outputFolder -PathType Container)) {
        & $showWarning "Output folder not found: $outputFolder"
        return
    }
    if (Test-PathInsideFolder -path $outputFolder -folder $merge.LibraryFolder) {
        & $showWarning "The output folder must not be inside the library (the output would be part of the library the next time)."
        return
    }
    $groups = Get-SelectedMergeGroups
    if ($options.Mode -eq "Lossless") {
        foreach ($group in $groups) {
            $groupInfos = @($group.Videos | ForEach-Object { $merge.VideoInfos[$_] })
            $problem = Test-MergeLosslessPossible -videoInfos $groupInfos -keepEveryFrame ($options.Fps.Filter -eq "")
            if ($problem) {
                & $showWarning "Lossless is not possible: $problem. Please choose another mode."
                return
            }
        }
    }
    $plans = Get-MergePlan -libraryFolder $merge.LibraryFolder -groups $groups -videoInfos $merge.VideoInfos -options $options -outputFolder $outputFolder
    $planErrors = @($plans | Where-Object { $_.Error } | ForEach-Object { $_.Error })
    if ($planErrors.Count -gt 0) {
        & $showWarning ($planErrors -join "`n")
        return
    }
    Save-AppSettings

    Set-RunningUi -running $true
    $ui.LogBox.Clear()
    Add-LogLine "Library: $($merge.LibraryFolder)"
    foreach ($plan in $plans) {
        $durationText = Format-Duration -seconds $plan.TotalSeconds
        Add-LogLine "Output: $(Join-Path $outputFolder $plan.Name).mp4 ($(Format-VideoCount -count $plan.Parts.Count), $durationText, $($plan.Format.Width)x$($plan.Format.Height))"
        if ($plan.Format.SourceHeight -ne $plan.Format.Height -or $plan.Format.SourceWidth -ne $plan.Format.Width) {
            Add-LogLine "  Resolution: $($plan.Format.SourceWidth)x$($plan.Format.SourceHeight) to $($plan.Format.Width)x$($plan.Format.Height)."
        }
    }
    $app.PendingRequest = @{ Plans = $plans; Options = $options }

    if ($options.Mode -eq "Lossless") {
        Start-BackgroundJob -jobFunction "Invoke-MergeLosslessEstimateJob" -request @{ VideoInfos = $merge.AllInfos; Options = $options } -onFinished {
            param($result)
            Complete-MergeLosslessEstimate -result $result
        }
        return
    }
    Start-BackgroundJob -jobFunction "Invoke-MergeJob" -request $app.PendingRequest -recordGraph $true -onFinished {
        param($result)
        Complete-Transcode -result $result
    }
}

# After the lossless size estimate of a merge: asks "Continue anyway?" if needed, then starts the merge
function Complete-MergeLosslessEstimate {
    param (
        [hashtable]$result
    )
    if ($sync.CancelRequested -or $result.Status -ne "Done") {
        Complete-Transcode -result @{ Status = "Cancelled"; Message = "Cancelled. No output file was written." }
        return
    }
    $inputBytes = 0
    foreach ($info in $app.Merge.AllInfos) {
        $inputBytes += $info.SizeBytes
    }
    $inputMB = $inputBytes / 1MB
    $question = ""
    if ($result.EstimateMB -lt 0) {
        $question = "Lossless: the size could not be estimated (no test encode worked). Lossless output is often larger than the input.`n`nContinue anyway?"
    } else {
        $estimateText = "Lossless: estimated output size about {0:N1} MB, input size {1:N1} MB." -f $result.EstimateMB, $inputMB
        Add-LogLine $estimateText
        $app.Ui.StatusText.Text = $estimateText
        if ($result.EstimateMB -ge $inputMB) {
            $question = "$estimateText`n`nThe output size may not be less than the input: lossless keeps every pixel exactly, also the compression artifacts of the input.`n`nContinue anyway?"
        }
    }
    if ($question) {
        $answer = [System.Windows.MessageBox]::Show($app.Window, $question, "HEVC Transcoder", "YesNo", "Warning", "No")
        if ($answer -ne "Yes") {
            Complete-Transcode -result @{ Status = "Cancelled"; Message = "Cancelled. No output file was written." }
            return
        }
    }
    Start-BackgroundJob -jobFunction "Invoke-MergeJob" -request $app.PendingRequest -recordGraph $true -onFinished {
        param($result)
        Complete-Transcode -result $result
    }
}
#endregion


#region ===== Graphs: frames per second, CPU and GPU usage (button "Graphs" beside "Log") =====
# Samples: one a second while an encode or merge runs (Add-GraphSample, from the window timer), kept until the next one starts.
# At 1200 samples every second sample is removed and the time between samples doubles, so a merge of many hours is
# drawn as fast as a short encode. The graphs always go from the start (left) to the last sample (right).
$GRAPH_MAX_SAMPLES = 1200

# Background thread: reads the CPU and GPU usage once a second into $sync.CpuPercent / $sync.GpuPercent (-1 = cannot be read).
# Runs outside the window thread, because reading the counters can take long (the first CPU counter: about 5 s).
#   CPU: "% Processor Utility", the counter Task Manager shows (can be over 100 with turbo boost, so at most 100 is used)
#   GPU: Get-GpuUsagePercent from two readings of the "GPU Engine" counters
# The English counter names work on every Windows language (.NET reads them with their English names).
function Invoke-UsageSampler {
    $cpuCounter = $null
    try {
        $cpuCounter = New-Object System.Diagnostics.PerformanceCounter("Processor Information", "% Processor Utility", "_Total")
        [void]$cpuCounter.NextValue()
    } catch {
        $cpuCounter = $null
    }
    $gpuCategory = $null
    $gpuReading = $null
    try {
        $gpuCategory = New-Object System.Diagnostics.PerformanceCounterCategory("GPU Engine")
        $gpuReading = $gpuCategory.ReadCategory()["utilization percentage"]
    } catch {
        $gpuCategory = $null
    }
    while (-not $sync.StopUsageSampler) {
        Start-Sleep -Milliseconds 1000
        $sync.CpuPercent = -1
        if ($cpuCounter) {
            try {
                $sync.CpuPercent = [math]::Min(100, [double]$cpuCounter.NextValue())
            } catch {}
        }
        $sync.GpuPercent = -1
        if ($gpuCategory -and $gpuReading) {
            try {
                $newReading = $gpuCategory.ReadCategory()["utilization percentage"]
                $sync.GpuPercent = Get-GpuUsagePercent -previous $gpuReading -current $newReading
                $gpuReading = $newReading
            } catch {}
        }
    }
}

# GPU usage like Task Manager: for every GPU and engine type (3D, VideoDecode, VideoProcessing, Copy ...) the sum over all
# processes, the busiest one is the GPU usage. A counter instance is one engine of one process, e.g.
# "pid_1234_luid_0x00000000_0x0000c28a_phys_0_eng_0_engtype_3d". The usage is the difference of two readings.
function Get-GpuUsagePercent {
    param (
        [System.Diagnostics.InstanceDataCollection]$previous,
        [System.Diagnostics.InstanceDataCollection]$current
    )
    $busyByEngine = @{}
    foreach ($instanceName in $current.Keys) {
        if ($previous.Contains($instanceName) -and $instanceName -match "_luid_(\w+?)_phys_.*_engtype_(\w*)$") {
            $engine = "$($matches[1]) $($matches[2])"
            $busyByEngine[$engine] += [System.Diagnostics.CounterSample]::Calculate($previous[$instanceName].Sample, $current[$instanceName].Sample)
        }
    }
    $busiest = 0.0
    foreach ($busy in $busyByEngine.Values) {
        $busiest = [math]::Max($busiest, $busy)
    }
    return [math]::Min(100, $busiest)
}

# Starts Invoke-UsageSampler in its own runspace (once, when the window opens; stopped with $sync.StopUsageSampler)
function Start-UsageSampler {
    $sync.CpuPercent = -1
    $sync.GpuPercent = -1
    $sync.StopUsageSampler = $false
    $sessionState = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    foreach ($functionName in @("Invoke-UsageSampler", "Get-GpuUsagePercent")) {
        $definition = (Get-Item "function:\$functionName").Definition
        $sessionState.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry $functionName, $definition))
    }
    $runspace = [runspacefactory]::CreateRunspace($sessionState)
    $runspace.Open()
    $runspace.SessionStateProxy.SetVariable("sync", $sync)
    $powershell = [powershell]::Create()
    $powershell.Runspace = $runspace
    [void]$powershell.AddScript("Invoke-UsageSampler")
    [void]$powershell.BeginInvoke()
}

# Empties the graphs (a new encode or merge starts)
function Reset-Graphs {
    $app.Graph = @{
        Samples         = New-Object System.Collections.ArrayList
        SampleSeconds   = 1                     # time between two samples
        NextSampleTime  = [datetime]::MinValue
    }
    Update-Graphs
}

# Window timer: adds a sample (seconds since the start, fps of the running ffmpeg, CPU and GPU usage) when it is time
function Add-GraphSample {
    $graph = $app.Graph
    $now = Get-Date
    if ($now -lt $graph.NextSampleTime) {
        return
    }
    $graph.NextSampleTime = $now.AddSeconds($graph.SampleSeconds)
    [void]$graph.Samples.Add(@{
        Seconds = ($now - $app.Job.StartTime).TotalSeconds
        Fps     = [double]$sync.Fps
        Cpu     = [double]$sync.CpuPercent
        Gpu     = [double]$sync.GpuPercent
    })
    if ($graph.Samples.Count -ge $GRAPH_MAX_SAMPLES) {
        for ($i = $graph.Samples.Count - 2; $i -ge 0; $i -= 2) {
            $graph.Samples.RemoveAt($i)
        }
        $graph.SampleSeconds *= 2
    }
    if ($app.Ui.GraphToggle.IsChecked) {
        Update-Graphs
    }
}

# Top line of the fps graph: the highest value rounded up to 1, 2 or 5 x 10^n, at least 10 (e.g. 237 -> 500, 1000 -> 1000)
function Get-GraphTop {
    param (
        [double]$highest
    )
    if ($highest -le 10) {
        return 10
    }
    $power = [math]::Pow(10, [math]::Floor([math]::Log10($highest)))
    foreach ($step in @(1, 2, 5, 10)) {
        if ($step * $power -ge $highest) {
            return $step * $power
        }
    }
}

# Draws one value of the samples (Fps, Cpu or Gpu) as a line over the whole width of its canvas, 0 at the bottom and $top at
# the top (3 pixels from the edges, so a line at 0 or 100% is not hidden by the frame). Samples are spread by their time; samples that fall on the same pixel column are averaged; -1 (not known) is left out.
function Set-GraphLine {
    param (
        [System.Windows.Shapes.Polyline]$line,
        [System.Windows.Controls.Canvas]$canvas,
        [string]$valueName,
        [double]$top
    )
    $samples = $app.Graph.Samples
    $points = New-Object System.Windows.Media.PointCollection
    $width = $canvas.ActualWidth
    $height = $canvas.ActualHeight
    $lastSeconds = 0
    if ($samples.Count -gt 0) {
        $lastSeconds = $samples[$samples.Count - 1].Seconds
    }
    if ($width -gt 1 -and $samples.Count -ge 2 -and $lastSeconds -gt 0) {
        $column = -1
        $sum = 0.0
        $count = 0
        foreach ($sample in $samples) {
            $value = $sample[$valueName]
            if ($value -lt 0) {
                continue
            }
            $x = [math]::Floor($sample.Seconds / $lastSeconds * ($width - 1))
            if ($x -ne $column -and $count -gt 0) {
                $points.Add((New-Object System.Windows.Point $column, ($height - 3 - ($sum / $count) / $top * ($height - 6))))
                $sum = 0.0
                $count = 0
            }
            $column = $x
            $sum += [math]::Min($value, $top)
            $count++
        }
        if ($count -gt 0) {
            $points.Add((New-Object System.Windows.Point $column, ($height - 3 - ($sum / $count) / $top * ($height - 6))))
        }
    }
    $line.Points = $points
}

# Draws the graphs and their texts (when the panel is opened, its size changes, or a sample is added while it is open)
function Update-Graphs {
    $ui = $app.Ui
    $samples = @()
    if ($app.Graph) {
        $samples = $app.Graph.Samples
    }
    if ($samples.Count -lt 2) {
        $ui.FpsLine.Points = $null
        $ui.CpuLine.Points = $null
        $ui.GpuLine.Points = $null
        $ui.FpsGraphText.Text = "Encoding speed (frames per second)"
        $ui.CpuGraphRun.Text = "CPU"
        $ui.GpuGraphRun.Text = "GPU"
        $ui.GraphTimeText.Text = "The graphs show the last encode or merge, from its start to its end."
        return
    }
    $highestFps = 0.0
    foreach ($sample in $samples) {
        $highestFps = [math]::Max($highestFps, $sample.Fps)
    }
    $fpsTop = Get-GraphTop -highest $highestFps
    Set-GraphLine -line $ui.FpsLine -canvas $ui.FpsCanvas -valueName "Fps" -top $fpsTop
    Set-GraphLine -line $ui.CpuLine -canvas $ui.UsageCanvas -valueName "Cpu" -top 100
    Set-GraphLine -line $ui.GpuLine -canvas $ui.UsageCanvas -valueName "Gpu" -top 100

    $last = $samples[$samples.Count - 1]
    $ui.FpsGraphText.Text = "Encoding speed: {0:N0} frames per second (top line = {1} fps, highest {2:N0})" -f $last.Fps, $fpsTop, $highestFps
    $ui.CpuGraphRun.Text = "CPU not readable"
    if ($last.Cpu -ge 0) {
        $ui.CpuGraphRun.Text = "CPU {0:N0}%" -f $last.Cpu
    }
    $ui.GpuGraphRun.Text = "GPU not readable"
    if ($last.Gpu -ge 0) {
        $ui.GpuGraphRun.Text = "GPU {0:N0}%" -f $last.Gpu
    }
    $ui.GraphTimeText.Text = "From the start (left) to {0} (right), a point every {1} s." -f (Format-Duration -seconds $last.Seconds), $app.Graph.SampleSeconds
}
#endregion


#region ===== Window: create, connect events, show =====
$WINDOW_XAML = @'
#{XAML}
'@

# FFmpeg line in the settings menu
# A menu text shows "_" only when it is written "__" (a single "_" marks the keyboard shortcut letter)
function Set-FfmpegVersionText {
    param (
        [string]$versionText
    )
    $app.Ui.FfmpegVersionMenuItem.Header = "FFmpeg $versionText (required: $REQUIRED_FFMPEG_VER or newer)".Replace("_", "__")
}

function Show-TranscoderWindow {
    param (
        [hashtable]$gpu
    )
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

    [xml]$xaml = $WINDOW_XAML
    $window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))

    # Fit the window into the work area of the screen (the screen without the taskbar) and center it there,
    # so the top bar is never off the screen on small or scaled screens (e.g. 1920x1080 at 150% = 1280x720)
    # The middle part (input, output, options) scrolls when it does not fit
    $workArea = [System.Windows.SystemParameters]::WorkArea
    $window.Width = [math]::Min($window.Width, $workArea.Width - 16)
    $window.Height = [math]::Min($window.Height, $workArea.Height - 16)
    $window.MinWidth = [math]::Min($window.MinWidth, $window.Width)
    $window.MinHeight = [math]::Min($window.MinHeight, $window.Height)
    $window.Left = $workArea.Left + ($workArea.Width - $window.Width) / 2
    $window.Top = $workArea.Top + ($workArea.Height - $window.Height) / 2

    # All state of the window in one hashtable ($app), the controls in $app.Ui by their XAML Name
    $settings = Read-AppSettings
    $script:app = @{
        Window             = $window
        Ui                 = @{}
        Gpu                = $gpu
        Settings           = $settings
        Mode               = "Reduce"
        InputFilename      = ""
        Input              = $null
        CustomOutputFolder = ""
        QualityIndex       = 0
        Av1QualityIndex    = 0
        FpsIndex           = 0
        LosslessFpsIndex   = 0
        AudioIncludeIndex  = 0
        # Audio: MonoCheck = the left/right check of the input video (Start-MonoCheck), MonoIndex = "Use mono?" (0 = yes),
        # AudioTypeIndex = "Type of audio?" (0 = mixed or music), AudioCodec = key of the Audio list ("" = the recommended one)
        MonoCheck          = $null
        WaitingForMonoCheck = $false
        MonoIndex          = 0
        AudioTypeIndex     = 0
        AudioCodec         = ""
        AudioKey           = ""
        Job                = $null
        PendingRequest     = $null
        LastOutputFilename = ""
        Updating           = $false
        # Merge Library tab: Merge = the library that was read (Complete-MergeScan), $null if none;
        # the indexes keep a choice while its list is filled again with other texts
        Merge                  = $null
        MergeLibraryText       = ""
        MergeOutputFolder      = ""
        MergeOutputIndex       = 0
        MergeFpsIndex          = 0
        MergeLosslessFpsIndex  = 0
        MergeAudioIncludeIndex = 0
        MergeMonoCheck         = $null
        MergeWaitingForMonoCheck = $false
        MergeMonoIndex         = 0
        MergeAudioTypeIndex    = 0
        MergeAudioCodec        = ""
        MergeAudioKey          = ""
        # Graphs of the last encode or merge (Reset-Graphs), $null before the first one
        Graph                  = $null
    }
    $script:sync = [hashtable]::Synchronized(@{
        LogQueue        = New-Object System.Collections.Concurrent.ConcurrentQueue[string]
        FfmpegPath      = (Get-Command ffmpeg).Source
        CancelRequested = $false
        Result          = $null
    })
    Start-UsageSampler
    foreach ($match in [regex]::Matches($WINDOW_XAML, '\sName="(\w+)"')) {
        $name = $match.Groups[1].Value
        $app.Ui[$name] = $window.FindName($name)
    }
    $ui = $app.Ui

    # Speed up ratio list (Get-SpeedUpRatioList, same as the text mode), default 2x; and VFR type, default Movie
    $ratioIndex = [array]::IndexOf((Get-SpeedUpRatioList), 2)
    $vfrTypeIndex = 0
    if ($settings.Choices -and $null -ne $settings.Choices.RatioIndex) { $ratioIndex = [int]$settings.Choices.RatioIndex }
    if ($settings.Choices -and $null -ne $settings.Choices.VfrTypeIndex) { $vfrTypeIndex = [int]$settings.Choices.VfrTypeIndex }
    $ratioTexts = foreach ($ratio in Get-SpeedUpRatioList) {
        if (Test-SpeedUpWithoutAudio -ratio $ratio) { "${ratio}x (no audio)" } else { "${ratio}x" }
    }
    Set-ComboItems -combo $ui.RatioCombo -texts $ratioTexts -selectedIndex $ratioIndex
    Set-ComboItems -combo $ui.CodecCombo -texts ($CODEC_CHOICES | ForEach-Object { $_.Text }) -selectedIndex (Get-SavedIndex -value $settings.Choices.CodecIndex -default 0)
    Set-ComboItems -combo $ui.WhatsAppModeCombo -texts $WHATSAPP_MODE_CHOICES -selectedIndex (Get-SavedIndex -value $settings.Choices.WhatsAppModeIndex -default 0)
    Set-ComboItems -combo $ui.VfrTypeCombo -texts ($VFR_TYPE_CHOICES | ForEach-Object { $_.Text }) -selectedIndex $vfrTypeIndex
    Set-ComboItems -combo $ui.ResolutionCombo -texts (Get-ResolutionTexts) -selectedIndex (Get-SavedIndex -value $settings.Choices.ResolutionIndex -default 1)

    # Merge Library tab: lists with fixed texts, remembered choices (defaults: Reduce quality, subtitles Both, 2x, Good, Movie)
    $mergeChoices = $null
    if ($settings.Choices) {
        $mergeChoices = $settings.Choices.Merge
    }
    if ($mergeChoices) {
        $app.MergeOutputIndex = Get-SavedIndex -value $mergeChoices.OutputIndex -default 0
        $app.MergeFpsIndex = Get-SavedIndex -value $mergeChoices.FpsIndex -default 0
        $app.MergeLosslessFpsIndex = Get-SavedIndex -value $mergeChoices.LosslessFpsIndex -default 0
        $app.MergeAudioIncludeIndex = Get-SavedIndex -value $mergeChoices.AudioIncludeIndex -default 0
        $app.MergeMonoIndex = Get-SavedIndex -value $mergeChoices.MonoIndex -default 0
        $app.MergeAudioTypeIndex = Get-SavedIndex -value $mergeChoices.AudioTypeIndex -default 0
        if ($mergeChoices.AudioCodec) { $app.MergeAudioCodec = [string]$mergeChoices.AudioCodec }
        if ($mergeChoices.TargetMB) { $ui.MergeTargetBox.Text = [string]$mergeChoices.TargetMB }
        if ($mergeChoices.OutputFolder -and (Test-Path -LiteralPath $mergeChoices.OutputFolder -PathType Container)) { $app.MergeOutputFolder = [string]$mergeChoices.OutputFolder }
    }
    Set-ComboItems -combo $ui.MergeModeCombo -texts ($MERGE_MODE_CHOICES | ForEach-Object { $_.Text }) -selectedIndex (Get-SavedIndex -value $mergeChoices.ModeIndex -default 0)
    Set-ComboItems -combo $ui.MergeCodecCombo -texts ($CODEC_CHOICES | ForEach-Object { $_.Text }) -selectedIndex (Get-SavedIndex -value $mergeChoices.CodecIndex -default 0)
    Set-ComboItems -combo $ui.MergeSubtitleCombo -texts ($MERGE_SUBTITLE_CHOICES | ForEach-Object { $_.Text }) -selectedIndex (Get-SavedIndex -value $mergeChoices.SubtitleIndex -default 3)
    Set-ComboItems -combo $ui.MergeRatioCombo -texts $ratioTexts -selectedIndex (Get-SavedIndex -value $mergeChoices.RatioIndex -default ([array]::IndexOf((Get-SpeedUpRatioList), 2)))
    Set-ComboItems -combo $ui.MergeQualityCombo -texts ($QUALITY_CHOICES[0..2] | ForEach-Object { $_.Text }) -selectedIndex (Get-SavedIndex -value $mergeChoices.QualityIndex -default 0)
    Set-ComboItems -combo $ui.MergePresetCombo -texts @("Medium", "Slow") -selectedIndex (Get-SavedIndex -value $mergeChoices.PresetIndex -default 0)
    Set-ComboItems -combo $ui.MergeResolutionCombo -texts (Get-ResolutionTexts) -selectedIndex (Get-SavedIndex -value $mergeChoices.ResolutionIndex -default 1)
    Set-ComboItems -combo $ui.MergeVfrTypeCombo -texts ($VFR_TYPE_CHOICES | ForEach-Object { $_.Text }) -selectedIndex (Get-SavedIndex -value $mergeChoices.VfrTypeIndex -default 0)

    # Restore the remembered choices
    $choices = $settings.Choices
    if ($choices) {
        if ($choices.Mode -in $MODES.Keys) { $app.Mode = $choices.Mode }
        if ($choices.FpsIndex -ge 0) { $app.FpsIndex = [int]$choices.FpsIndex }
        if ($choices.LosslessFpsIndex -ge 0) { $app.LosslessFpsIndex = [int]$choices.LosslessFpsIndex }
        if ($choices.AudioIncludeIndex -ge 0) { $app.AudioIncludeIndex = [int]$choices.AudioIncludeIndex }
        if ($choices.AudioCodec) { $app.AudioCodec = [string]$choices.AudioCodec }
        $app.MonoIndex = Get-SavedIndex -value $choices.MonoIndex -default 0
        $app.AudioTypeIndex = Get-SavedIndex -value $choices.AudioTypeIndex -default 0
        if ($choices.CustomCrf) { $ui.CustomCrfBox.Text = [string]$choices.CustomCrf }
        if ($choices.TargetMB) { $ui.TargetBox.Text = [string]$choices.TargetMB }
        if ($choices.OutputFolder -and (Test-Path -LiteralPath $choices.OutputFolder -PathType Container)) { $app.CustomOutputFolder = [string]$choices.OutputFolder }
        $app.QualityIndex = Get-SavedIndex -value $choices.QualityIndex -default 0
        $app.Av1QualityIndex = Get-SavedIndex -value $choices.Av1QualityIndex -default 0
        Set-ComboItems -combo $ui.PresetCombo -texts @("Medium", "Slow") -selectedIndex ([int]$choices.PresetIndex)
        Set-ComboItems -combo $ui.HdrCombo -texts ($HDR_CHOICES | ForEach-Object { $_.Text }) -selectedIndex ([int]$choices.HdrIndex)
    } else {
        Set-ComboItems -combo $ui.HdrCombo -texts ($HDR_CHOICES | ForEach-Object { $_.Text }) -selectedIndex 0
    }

    Set-AppTheme -theme $settings.Theme
    # Windows blocks drag and drop from Explorer into a program that runs as administrator
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if ($isAdmin) {
        $ui.InputPlaceholderText.Text = "Type or paste a video path and press Enter, or click Browse (drag and drop does not work while PowerShell runs as administrator)"
    }
    $ui.EncoderAutoMenuItem.IsChecked = ($settings.EncoderMode -eq "Auto")
    $ui.EncoderCpuMenuItem.IsChecked = ($settings.EncoderMode -eq "Cpu")
    $ui.RememberMenuItem.IsChecked = $settings.RememberChoices
    Set-FfmpegVersionText -versionText (Get-FfmpegVersionText)
    Update-OptionsUi
    $ui.StatusText.Text = Get-IdleStatusText

    # --- Top bar: drag the window, theme, settings, minimize / maximize / close ---
    $ui.TopBar.Add_MouseLeftButtonDown({
        param($sender, $e)
        if ($e.ClickCount -eq 2) {
            if ($app.Window.WindowState -eq "Maximized") { $app.Window.WindowState = "Normal" } else { $app.Window.WindowState = "Maximized" }
        } else {
            $app.Window.DragMove()
        }
    })
    $ui.MinimizeButton.Add_Click({ $app.Window.WindowState = "Minimized" })
    $ui.MaximizeButton.Add_Click({
        if ($app.Window.WindowState -eq "Maximized") { $app.Window.WindowState = "Normal" } else { $app.Window.WindowState = "Maximized" }
    })
    # A maximized window without the Windows title bar is a few pixels larger than the screen on each side,
    # the margin keeps the edges of the window content on the screen
    $window.Add_StateChanged({
        if ($app.Window.WindowState -eq "Maximized") {
            $app.Ui.MaximizeButton.Content = [string][char]0xE923
            $app.Ui.MaximizeButton.ToolTip = "Restore"
            $app.Window.Content.Margin = New-Object System.Windows.Thickness 7
        } else {
            $app.Ui.MaximizeButton.Content = [string][char]0xE922
            $app.Ui.MaximizeButton.ToolTip = "Maximize"
            $app.Window.Content.Margin = New-Object System.Windows.Thickness 0
        }
    })
    $ui.CloseButton.Add_Click({ $app.Window.Close() })

    $ui.ThemeButton.Add_Click({ $app.Ui.ThemePopup.IsOpen = $true })
    $ui.AutoThemeMenuItem.Add_Click({ Set-AppTheme -theme "Auto"; $app.Ui.ThemePopup.IsOpen = $false; Save-AppSettings })
    $ui.DarkThemeMenuItem.Add_Click({ Set-AppTheme -theme "Dark"; $app.Ui.ThemePopup.IsOpen = $false; Save-AppSettings })
    $ui.LightThemeMenuItem.Add_Click({ Set-AppTheme -theme "Light"; $app.Ui.ThemePopup.IsOpen = $false; Save-AppSettings })

    $ui.SettingsButton.Add_Click({ $app.Ui.SettingsPopup.IsOpen = $true })
    $ui.EncoderAutoMenuItem.Add_Click({
        $app.Settings.EncoderMode = "Auto"
        $app.Ui.EncoderAutoMenuItem.IsChecked = $true
        $app.Ui.EncoderCpuMenuItem.IsChecked = $false
        Update-OptionsUi
        Save-AppSettings
    })
    $ui.EncoderCpuMenuItem.Add_Click({
        $app.Settings.EncoderMode = "Cpu"
        $app.Ui.EncoderAutoMenuItem.IsChecked = $false
        $app.Ui.EncoderCpuMenuItem.IsChecked = $true
        Update-OptionsUi
        Save-AppSettings
    })
    $ui.RememberMenuItem.Add_Click({
        $app.Settings.RememberChoices = $app.Ui.RememberMenuItem.IsChecked
        Save-AppSettings
    })
    $ui.UpdateFfmpegMenuItem.Add_Click({
        $app.Ui.SettingsPopup.IsOpen = $false
        $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        if (-not $isAdmin) {
            [System.Windows.MessageBox]::Show($app.Window, "Updating FFmpeg (choco upgrade ffmpeg-full) needs administrator rights.`n`nClose this window and start it again from an administrative PowerShell.", "HEVC Transcoder", "OK", "Information") | Out-Null
            return
        }
        Set-RunningUi -running $true
        # Cancel only stops ffmpeg, not Chocolatey
        $app.Ui.CancelButton.IsEnabled = $false
        $app.Ui.LogToggle.IsChecked = $true
        Start-BackgroundJob -jobFunction "Invoke-FfmpegUpdateJob" -request @{} -onFinished {
            param($result)
            Set-FfmpegVersionText -versionText $result.VersionText
            Complete-Transcode -result @{ Status = "Cancelled"; Message = $result.Message }
            $app.Ui.ProgressBar.ClearValue([System.Windows.Controls.Control]::ForegroundProperty)
        }
    })
    $ui.AboutMenuItem.Add_Click({
        $app.Ui.SettingsPopup.IsOpen = $false
        $about = "HEVC Transcoder $APP_VERSION`n`n" +
                 "Output is tuned 8-bit HEVC or AV1 (10-bit only when an HDR video is kept as HDR, or for Lossless of a 10-bit video).`n" +
                 "AV1: on the Intel GPU (av1_qsv) if it encodes AV1, else SVT-AV1 (libsvtav1) on the CPU.`n" +
                 "HEVC: same options and ffmpeg commands as ReduceVideoQuality.ps1.`n`n" +
                 "FFmpeg: $(Get-FfmpegVersionText)`n" +
                 "GPU: $($app.Gpu.Name)`n`n" +
                 "$GITHUB_URL`n`n" +
                 "Window design based on winutil by Chris Titus Tech (MIT License, Copyright (c) 2022 CT Tech Group LLC)."
        [System.Windows.MessageBox]::Show($app.Window, $about, "About HEVC Transcoder", "OK", "Information") | Out-Null
    })
    $ui.GitHubMenuItem.Add_Click({
        $app.Ui.SettingsPopup.IsOpen = $false
        Start-Process $GITHUB_URL
    })

    # --- Mode tabs ---
    foreach ($modeName in $MODES.Keys) {
        $tab = $ui[$MODES[$modeName].Tab]
        $tab.Tag = $modeName
        $tab.Add_Click({
            param($sender, $e)
            $app.Mode = $sender.Tag
            Update-OptionsUi
            $app.Ui.StatusText.Text = Get-IdleStatusText
        })
    }

    # --- Input: text box (Enter or leaving the box), Browse, drag and drop ---
    $ui.InputPathBox.Add_KeyDown({
        param($sender, $e)
        if ($e.Key -eq "Return") {
            Set-InputVideo -path $app.Ui.InputPathBox.Text
        }
    })
    $ui.InputPathBox.Add_LostKeyboardFocus({
        if ($app.Ui.InputPathBox.Text.Trim().Trim('"') -ne $app.InputFilename) {
            Set-InputVideo -path $app.Ui.InputPathBox.Text
        }
    })
    $ui.BrowseButton.Add_Click({
        $dialog = New-Object Microsoft.Win32.OpenFileDialog
        $dialog.Title = "Select a video"
        $dialog.Filter = "Videos|*.mp4;*.mkv;*.mov;*.avi;*.wmv;*.webm;*.m4v;*.ts;*.mts;*.m2ts;*.flv;*.3gp;*.mpg;*.mpeg;*.ogv|All files|*.*"
        if ($app.InputFilename) {
            $dialog.InitialDirectory = Split-Path $app.InputFilename -Parent
        }
        if ($dialog.ShowDialog($app.Window)) {
            Set-InputVideo -path $dialog.FileName
        }
    })
    $window.Add_PreviewDragOver({
        param($sender, $e)
        if ($e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) {
            $e.Effects = [System.Windows.DragDropEffects]::Copy
        } else {
            $e.Effects = [System.Windows.DragDropEffects]::None
        }
        $e.Handled = $true
    })
    # Preview: the window gets the drop first, also when the video is dropped on the path text box
    # A folder opens the Merge Library tab, a file the video tabs (Reduce File Size if the Merge Library tab is open)
    $window.Add_PreviewDrop({
        param($sender, $e)
        $files = $e.Data.GetData([System.Windows.DataFormats]::FileDrop)
        if ($files) {
            $e.Handled = $true
            if (Test-Path -LiteralPath $files[0] -PathType Container) {
                $app.Mode = "Merge"
                Set-MergeLibrary -path $files[0]
            } else {
                if ($app.Mode -eq "Merge") {
                    $app.Mode = "Reduce"
                }
                Set-InputVideo -path $files[0]
            }
        }
    })

    # --- Merge Library tab: library folder (text box, Browse), output folder, options ---
    $ui.MergeLibraryBox.Add_KeyDown({
        param($sender, $e)
        if ($e.Key -eq "Return") {
            Set-MergeLibrary -path $app.Ui.MergeLibraryBox.Text
        }
    })
    $ui.MergeLibraryBox.Add_LostKeyboardFocus({
        if ($app.Ui.MergeLibraryBox.Text.Trim().Trim('"') -ne $app.MergeLibraryText) {
            Set-MergeLibrary -path $app.Ui.MergeLibraryBox.Text
        }
    })
    $ui.MergeBrowseButton.Add_Click({
        $startFolder = ""
        if ($app.Merge) {
            $startFolder = $app.Merge.LibraryFolder
        }
        $folder = Select-Folder -title "Select the library folder" -startFolder $startFolder
        if ($folder) {
            Set-MergeLibrary -path $folder
        }
    })
    $ui.MergeChangeOutputButton.Add_Click({
        $folder = Select-Folder -title "Select the output folder" -startFolder (Get-MergeOutputFolder)
        if ($folder) {
            $app.MergeOutputFolder = $folder
            Update-OptionsUi
            Save-AppSettings
        }
    })
    $ui.MergeDefaultOutputButton.Add_Click({
        $app.MergeOutputFolder = ""
        Update-OptionsUi
        Save-AppSettings
    })
    foreach ($combo in @($ui.MergeModeCombo, $ui.MergeSubtitleCombo, $ui.MergeRatioCombo, $ui.MergeQualityCombo, $ui.MergePresetCombo, $ui.MergeResolutionCombo, $ui.MergeVfrTypeCombo)) {
        $combo.Add_SelectionChanged({ Update-OptionsUi })
    }
    $ui.MergeOutputCombo.Add_SelectionChanged({
        if (-not $app.Updating -and $app.Ui.MergeOutputCombo.SelectedIndex -ge 0) {
            $app.MergeOutputIndex = $app.Ui.MergeOutputCombo.SelectedIndex
            Update-OptionsUi
        }
    })
    $ui.MergeFpsCombo.Add_SelectionChanged({
        if (-not $app.Updating -and $app.Ui.MergeFpsCombo.SelectedIndex -ge 0) {
            if ((Get-SelectedMergeMode) -eq "Lossless") { $app.MergeLosslessFpsIndex = $app.Ui.MergeFpsCombo.SelectedIndex } else { $app.MergeFpsIndex = $app.Ui.MergeFpsCombo.SelectedIndex }
            Update-OptionsUi
        }
    })
    $ui.MergeAudioIncludeCombo.Add_SelectionChanged({
        if (-not $app.Updating -and $app.Ui.MergeAudioIncludeCombo.IsEnabled -and $app.Ui.MergeAudioIncludeCombo.SelectedIndex -ge 0) {
            $app.MergeAudioIncludeIndex = $app.Ui.MergeAudioIncludeCombo.SelectedIndex
            Update-OptionsUi
        }
    })
    $ui.MergeAudioCodecCombo.Add_SelectionChanged({
        if (-not $app.Updating -and $app.Ui.MergeAudioCodecCombo.SelectedIndex -ge 0) {
            $app.MergeAudioCodec = (Get-AudioChoiceList)[$app.Ui.MergeAudioCodecCombo.SelectedIndex].Key
        }
    })
    # A new answer to "Use mono?" or "Type of audio?" selects the recommended Audio choice of the new answers
    $ui.MergeMonoCombo.Add_SelectionChanged({
        if (-not $app.Updating -and $app.Ui.MergeMonoCombo.SelectedIndex -ge 0) {
            $app.MergeMonoIndex = $app.Ui.MergeMonoCombo.SelectedIndex
            $app.MergeAudioCodec = ""
            Update-OptionsUi
        }
    })
    $ui.MergeAudioTypeCombo.Add_SelectionChanged({
        if (-not $app.Updating -and $app.Ui.MergeAudioTypeCombo.SelectedIndex -ge 0) {
            $app.MergeAudioTypeIndex = $app.Ui.MergeAudioTypeCombo.SelectedIndex
            $app.MergeAudioCodec = ""
            Update-OptionsUi
        }
    })

    # --- Output folder ---
    $ui.ChangeOutputButton.Add_Click({
        $folder = Select-Folder -title "Select the output folder" -startFolder (Get-OutputFolder)
        if ($folder) {
            $app.CustomOutputFolder = $folder
            Update-OutputUi
            Save-AppSettings
        }
    })
    $ui.UseInputFolderButton.Add_Click({
        $app.CustomOutputFolder = ""
        Update-OutputUi
        Save-AppSettings
    })

    # --- Options: lists that change other fields ---
    $ui.CodecCombo.Add_SelectionChanged({ Update-OptionsUi })
    $ui.WhatsAppModeCombo.Add_SelectionChanged({ Update-OptionsUi })
    # The calculated video bitrate follows the typed size
    $ui.TargetBox.Add_TextChanged({ Update-OptionsUi })
    $ui.MergeCodecCombo.Add_SelectionChanged({ Update-OptionsUi })
    $ui.QualityCombo.Add_SelectionChanged({
        if (-not $app.Updating -and $app.Ui.QualityCombo.SelectedIndex -ge 0) {
            if ((Get-SelectedCodec) -eq "av1") { $app.Av1QualityIndex = $app.Ui.QualityCombo.SelectedIndex } else { $app.QualityIndex = $app.Ui.QualityCombo.SelectedIndex }
            Update-OptionsUi
        }
    })
    $ui.AudioIncludeCombo.Add_SelectionChanged({
        if (-not $app.Updating -and $app.Ui.AudioIncludeCombo.IsEnabled) {
            $app.AudioIncludeIndex = $app.Ui.AudioIncludeCombo.SelectedIndex
            Update-OptionsUi
        }
    })
    $ui.FpsCombo.Add_SelectionChanged({
        if (-not $app.Updating) {
            if (Test-LosslessSelected) { $app.LosslessFpsIndex = $app.Ui.FpsCombo.SelectedIndex } else { $app.FpsIndex = $app.Ui.FpsCombo.SelectedIndex }
            Update-OptionsUi
        }
    })
    $ui.RatioCombo.Add_SelectionChanged({ Update-OptionsUi })
    $ui.VfrTypeCombo.Add_SelectionChanged({ Update-OptionsUi })
    $ui.AudioCodecCombo.Add_SelectionChanged({
        if (-not $app.Updating -and $app.Ui.AudioCodecCombo.SelectedIndex -ge 0) {
            $app.AudioCodec = (Get-AudioChoiceList)[$app.Ui.AudioCodecCombo.SelectedIndex].Key
        }
    })
    # A new answer to "Use mono?" or "Type of audio?" selects the recommended Audio choice of the new answers
    $ui.MonoCombo.Add_SelectionChanged({
        if (-not $app.Updating -and $app.Ui.MonoCombo.SelectedIndex -ge 0) {
            $app.MonoIndex = $app.Ui.MonoCombo.SelectedIndex
            $app.AudioCodec = ""
            Update-OptionsUi
        }
    })
    $ui.AudioTypeCombo.Add_SelectionChanged({
        if (-not $app.Updating -and $app.Ui.AudioTypeCombo.SelectedIndex -ge 0) {
            $app.AudioTypeIndex = $app.Ui.AudioTypeCombo.SelectedIndex
            $app.AudioCodec = ""
            Update-OptionsUi
        }
    })

    # --- Start, Cancel, Show output ---
    $ui.StartButton.Add_Click({
        if ($app.Mode -eq "Merge") { Start-Merge } else { Start-Transcode }
    })
    $ui.CancelButton.Add_Click({ Stop-Transcode })
    $ui.OpenFolderButton.Add_Click({
        if ($app.LastOutputFilename -and (Test-Path -LiteralPath $app.LastOutputFilename)) {
            Start-Process explorer.exe -ArgumentList "/select,`"$($app.LastOutputFilename)`""
        }
    })

    # --- Graphs: drawn when the panel is opened or its width changes ---
    $ui.GraphToggle.Add_Checked({ Update-Graphs })
    $ui.FpsCanvas.Add_SizeChanged({ if ($app.Ui.GraphToggle.IsChecked) { Update-Graphs } })

    # --- Timer: log, progress, end of the background work ---
    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(250)
    $timer.Add_Tick({ Update-JobProgress })
    $timer.Start()

    # --- Follow the Windows theme while "Auto" is selected (Windows sends WM_SETTINGCHANGE = 0x001A) ---
    $window.Add_SourceInitialized({
        $handle = (New-Object System.Windows.Interop.WindowInteropHelper $app.Window).Handle
        [System.Windows.Interop.HwndSource]::FromHwnd($handle).AddHook({
            param([System.IntPtr]$hwnd, [int]$message, [System.IntPtr]$wParam, [System.IntPtr]$lParam, [ref]$handled)
            if ($message -eq 0x001A -and $app.Settings.Theme -eq "Auto") {
                Set-AppTheme -theme "Auto"
            }
            return [System.IntPtr]::Zero
        })
    })

    # --- Closing while an encode runs: ask first, then stop ffmpeg ---
    $window.Add_Closing({
        param($sender, $e)
        if ($app.Job) {
            $answer = [System.Windows.MessageBox]::Show($app.Window, "An encode is running. Stop it and close?", "HEVC Transcoder", "YesNo", "Warning", "No")
            if ($answer -ne "Yes") {
                $e.Cancel = $true
                return
            }
            Stop-Transcode
        }
        $timer.Stop()
        $sync.StopUsageSampler = $true
        Stop-MonoCheck -check $app.MonoCheck
        Stop-MonoCheck -check $app.MergeMonoCheck
        Save-AppSettings
    })

    [void]$window.ShowDialog()
}
#endregion


#region ===== Start: terminal checks (same as ReduceVideoQuality.ps1), then the window =====
function Start-HevcTranscoderApp {
    Write-Host "WELCOME TO HEVC Transcoder output is tuned 8-bit HEVC or AV1."
    Write-Host " "

    # The window (WPF) needs an STA thread: Windows PowerShell (powershell.exe) has one, PowerShell 7 (pwsh) does not
    if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne "STA") {
        Write-Host "The window needs Windows PowerShell (powershell.exe), starting it..."
        if ($PSCommandPath) {
            Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$PSCommandPath`""
        } else {
            Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -Command `"irm $GUI_SCRIPT_URL | iex`""
        }
        return
    }

    Install-OrUpdateFfmpeg

    if (-not (Get-Command ffmpeg -ErrorAction SilentlyContinue)) {
        Write-Host "FFmpeg could not be found. Please close this window, open a new PowerShell and run the script again."
        return
    }

    # Detect the Intel GPU once at startup
    $gpu = Get-IntelGpu
    # AV1 needs a newer Intel GPU (Arc, Core Ultra): the same test encode as for HEVC
    ffmpeg -hide_banner -loglevel quiet -f lavfi -i color=black:s=1280x720:d=0.1 -c:v av1_qsv -f null -
    $gpu.Av1Usable = ($LASTEXITCODE -eq 0)

    Write-Host "Opening the window... (this terminal shows messages while the window is open)"
    Show-TranscoderWindow -gpu $gpu
    Write-Host "Bye!"
}

Start-HevcTranscoderApp
#endregion
