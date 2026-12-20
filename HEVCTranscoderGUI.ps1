# HEVC Transcoder (GUI)
# Window version of ReduceVideoQuality.ps1: same options, same ffmpeg commands, output is tuned 8-bit HEVC.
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

$APP_VERSION = "1.0"
$GITHUB_URL = "https://github.com/ankitT20/FFmpeg_HEVC_transcoder"
$GUI_SCRIPT_URL = "https://raw.githubusercontent.com/ankitT20/FFmpeg_HEVC_transcoder/refs/heads/main/HEVCTranscoderGUI.ps1"
$SETTINGS_FILE = Join-Path $env:APPDATA "HEVCTranscoder\settings.json"


#region ===== Shared encoding functions =====
# Copied unchanged from ReduceVideoQuality.ps1, so both scripts build exactly the same ffmpeg commands.
# When one of these functions is changed in ReduceVideoQuality.ps1, copy it here too.
function Get-VideoDuration {
    param (
        [string]$filename
    )
    # -CaseSensitive and "Duration: " so that only ffmpeg's "Duration: 00:00:00" line matches, not the "DURATION :" tags
    # that MKV files have for every stream (with more than one match $durationOutput would be a list and -match would not fill $matches)
    $durationOutput = ffmpeg -i "$filename" 2>&1 | Select-String "Duration: " -CaseSensitive | Select-Object -First 1
    if ($durationOutput -match "Duration: (\d{2}):(\d{2}):(\d{2})") {
        $hours = [int]$matches[1]
        $minutes = [int]$matches[2]
        $seconds = [int]$matches[3]
        return ($hours * 3600) + ($minutes * 60) + $seconds
    } else {
        Write-Host "Could not retrieve video duration."
        exit
    }
}

# Returns the version text of the installed FFmpeg, e.g. "9.1-full_build-www.gyan.dev" from "ffmpeg version 9.1-full_build-www.gyan.dev Copyright ..."
# Returns "" if ffmpeg cannot be run (e.g. not installed, or just installed and not in PATH of this window yet)
function Get-FfmpegVersionText {
    if (-not (Get-Command ffmpeg -ErrorAction SilentlyContinue)) {
        return ""
    }
    $versionLine = ffmpeg -version | Select-Object -First 1
    if ($versionLine -match "^ffmpeg version (\S+)") {
        return $matches[1]
    }
    return ""
}

# Turns a version text into a version with 3 parts, so that "9.1" and "9.1.0" are equal when compared
#   "9.1" -> 9.1.0, "7.1.1-full_build" -> 7.1.1
# Returns $null if the text does not start with a number like 9.1 (e.g. a git build "N-121000-g1234abcd")
function ConvertTo-FullVersion {
    param (
        [string]$versionText
    )
    if ($versionText -match "^(\d+)\.(\d+)(\.(\d+))?") {
        $patch = 0
        if ($matches[4]) {
            $patch = [int]$matches[4]
        }
        return New-Object System.Version ([int]$matches[1]), ([int]$matches[2]), $patch
    }
    return $null
}

# Returns the HDR type of the video, read from its transfer characteristic, or "" if the video is not HDR
#   smpte2084    = PQ, used by HDR10 and HDR10+
#   arib-std-b67 = HLG
function Get-HdrType {
    param (
        [string]$filename
    )
    $transfer = ffprobe -v error -select_streams v:0 -show_entries stream=color_transfer -of csv=p=0 "$filename" | Select-Object -First 1
    if ($transfer -eq "smpte2084") {
        return "HDR10 (PQ)"
    }
    if ($transfer -eq "arib-std-b67") {
        return "HLG"
    }
    return ""
}

# Pixel format for libx265 (CPU): yuv420p10le = 10-bit when HDR is kept, otherwise yuv420p = 8-bit
function Get-CpuPixelFormat {
    param (
        [string]$hdrMode
    )
    if ($hdrMode -eq "keep") {
        return "yuv420p10le"
    }
    return "yuv420p"
}

# Finds the Intel GPU and checks that ffmpeg can encode HEVC on it (hevc_qsv)
# Returns:
#   Name   = name to show, e.g. "Intel(R) Iris(R) Xe Graphics"
#   Usable = $true if the test encode on the GPU worked
#   Ask    = $true in edge cases, then "Prefer {Name}? (Y/n)" is asked after the user selects an option
function Get-IntelGpu {
    $allGpuNames = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
    $intelGpuNames = @($allGpuNames | Where-Object { $_ -match "Intel" })

    # Test encode: a 0.1 second black video made in memory, encoded on the GPU, output thrown away (no file is read or written)
    ffmpeg -hide_banner -loglevel quiet -f lavfi -i color=black:s=1280x720:d=0.1 -c:v hevc_qsv -f null -
    $testEncodeWorked = ($LASTEXITCODE -eq 0)

    if ($intelGpuNames.Count -gt 0) {
        $name = $intelGpuNames[0]
    } else {
        $name = "Intel Quick Sync (hevc_qsv)"
    }

    # Normal case: exactly one GPU, it is Intel, and the test encode worked
    if ($allGpuNames.Count -eq 1 -and $intelGpuNames.Count -eq 1 -and $testEncodeWorked) {
        Write-Host "Using $name with hevc_qsv codec, with fallback to libx265"
        return @{ Name = $name; Usable = $true; Ask = $false }
    }

    # No Intel GPU and the test encode failed
    if ($intelGpuNames.Count -eq 0 -and -not $testEncodeWorked) {
        Write-Host "No Intel GPU found, using libx265 (CPU)"
        return @{ Name = $name; Usable = $false; Ask = $false }
    }

    # Edge cases: no Intel GPU name but the test encode worked, Intel GPU found but the test encode failed, or more than one GPU
    if ($testEncodeWorked) {
        $testResult = "worked"
    } else {
        $testResult = "failed"
    }
    Write-Host "GPU detection is not certain. GPUs found: $($allGpuNames -join ', '). hevc_qsv test encode: $testResult."
    return @{ Name = $name; Usable = $testEncodeWorked; Ask = $true }
}

# Returns the bitrate of the first audio track in kbit/s, or 0 if ffprobe cannot read it (e.g. some MKV/WebM files)
function Get-AudioBitrateKbps {
    param (
        [string]$filename
    )
    $bitRate = ffprobe -v error -select_streams a:0 -show_entries stream=bit_rate -of csv=p=0 "$filename" | Select-Object -First 1
    $bitsPerSecond = 0
    if ([int]::TryParse($bitRate, [ref]$bitsPerSecond)) {
        return [math]::Floor($bitsPerSecond / 1000)
    }
    return 0
}

# Returns the codec name of the first audio track, e.g. "aac", "mp3", "wmav2"
function Get-AudioCodecName {
    param (
        [string]$filename
    )
    $codecName = ffprobe -v error -select_streams a:0 -show_entries stream=codec_name -of csv=p=0 "$filename" | Select-Object -First 1
    return $codecName
}

# Returns the AAC bitrate for "AAC, original bitrate up to 320k": the original bitrate, but at most 320k
# (if the original bitrate cannot be read, 320k is used)
function Get-AacBitrateKbps {
    param (
        [string]$filename
    )
    $originalKbps = Get-AudioBitrateKbps -filename $filename
    if ($originalKbps -eq 0) {
        Write-Host "Original audio bitrate could not be read, using AAC 320k."
        return 320
    }
    if ($originalKbps -lt 320) {
        return $originalKbps
    }
    return 320
}

# Input options
#   GPU: -hwaccel qsv -hwaccel_output_format qsv = decode on the GPU and keep the frames in GPU memory (full QSV transcode)
#   CPU: decode on the CPU (full software transcode)
function Get-InputArgs {
    param (
        [bool]$useGpu,
        [string]$filename
    )
    if ($useGpu) {
        return "-hwaccel qsv -hwaccel_output_format qsv -i `"$filename`""
    }
    return "-i `"$filename`""
}

# Video filter text for -vf or -filter_complex ("" if no filter is needed)
#   GPU: vpp_qsv=format=nv12 = convert to 8-bit on the GPU
#        vpp_qsv=format=p010 = 10-bit on the GPU (HDR kept)
#        vpp_qsv=tonemap=1:...  = tone mapping HDR to SDR (BT.709 colours) on the GPU, output 8-bit
#        "VFR cap" (fps + mpdecimate) cannot run on GPU frames, so hwdownload first copies the frames to normal memory,
#        and format=nv12/p010 after it gives the encoder the pixel format it needs
#   CPU: 8-bit / 10-bit is done by -pix_fmt in Get-VideoEncoderArgs
#        zscale + tonemap = tone mapping HDR to SDR (BT.709 colours), "hable" curve
#   Tone mapping also deletes the HDR metadata (mastering display, content light level), so the SDR file is not marked as HDR
function Get-VideoFilter {
    param (
        [bool]$useGpu,
        [string]$hdrMode,
        [string]$speedUpFilter,
        [string]$fpsFilter
    )
    $filters = @()
    if ($speedUpFilter) {
        $filters += $speedUpFilter
    }
    if ($useGpu) {
        if ($hdrMode -eq "keep") {
            $gpuPixelFormat = "p010"
            $filters += "vpp_qsv=format=p010"
        } elseif ($hdrMode -eq "tonemap") {
            $gpuPixelFormat = "nv12"
            $filters += "vpp_qsv=tonemap=1:format=nv12:out_color_matrix=bt709:out_color_primaries=bt709:out_color_transfer=bt709"
        } else {
            $gpuPixelFormat = "nv12"
            $filters += "vpp_qsv=format=nv12"
        }
    } elseif ($hdrMode -eq "tonemap") {
        $filters += "zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p"
    }
    if ($hdrMode -eq "tonemap") {
        $filters += "sidedata=mode=delete:type=MASTERING_DISPLAY_METADATA,sidedata=mode=delete:type=CONTENT_LIGHT_LEVEL"
    }
    if ($fpsFilter) {
        if ($useGpu) {
            $filters += "hwdownload,format=$gpuPixelFormat"
            $filters += $fpsFilter
            $filters += "format=$gpuPixelFormat"
        } else {
            $filters += $fpsFilter
        }
    }
    return ($filters -join ",")
}

# Video encoder options, same quality and preset on GPU and CPU
#   GPU: hevc_qsv, -global_quality = CRF + 1 (the two scales are not equal), at most 51
#        "slow" is sent as -preset veryslow: on Intel GPUs hevc_qsv runs "slow" exactly like "medium" (TargetUsage 4,
#        same output), "veryslow" (TargetUsage 1) is the slower level that really compresses better
#        -profile:v main10 when HDR is kept (10-bit)
#        -bf 0 (no B-frames) when the output is VFR: with B-frames hevc_qsv writes decode timestamps for a constant
#        frame rate, with uneven frame gaps they go backwards and ffmpeg moves frames to other times
#        ("Non-monotonic DTS"); without B-frames every frame keeps its exact timestamp
#   CPU: libx265, -pix_fmt from Get-CpuPixelFormat (8-bit, or 10-bit when HDR is kept)
function Get-VideoEncoderArgs {
    param (
        [bool]$useGpu,
        [string]$hdrMode,
        [int]$crf,
        [string]$preset,
        [bool]$vfr
    )
    if ($useGpu) {
        $globalQuality = [math]::Min($crf + 1, 51)
        if ($preset -eq "slow") {
            $gpuPreset = "veryslow"
        } else {
            $gpuPreset = $preset
        }
        $gpuArgs = "-vcodec hevc_qsv -global_quality $globalQuality -preset $gpuPreset"
        if ($hdrMode -eq "keep") {
            $gpuArgs = "-vcodec hevc_qsv -profile:v main10 -global_quality $globalQuality -preset $gpuPreset"
        }
        if ($vfr) {
            $gpuArgs += " -bf 0"
        }
        return $gpuArgs
    }
    $pixelFormat = Get-CpuPixelFormat -hdrMode $hdrMode
    return "-vcodec libx265 -crf $crf -preset $preset -pix_fmt $pixelFormat"
}

# Returns $true if the output file exists and has video frames
# (nb_frames is read from the MP4 header, so this is instant also for very large files)
function Test-OutputHasVideo {
    param (
        [string]$outputFilename
    )
    if (-not (Test-Path -LiteralPath $outputFilename)) {
        return $false
    }
    $frameCount = ffprobe -v error -select_streams v:0 -show_entries stream=nb_frames -of csv=p=0 "$outputFilename" | Select-Object -First 1
    $parsedFrameCount = 0
    if ([int]::TryParse($frameCount, [ref]$parsedFrameCount)) {
        return ($parsedFrameCount -gt 0)
    }
    return $false
}

# Builds the option 1 command (GPU or CPU, not used for lossless)
function Get-ReduceQualityCommand {
    param (
        [string]$filename,
        [string]$outputFilename,
        [bool]$useGpu,
        [string]$hdrMode,
        [int]$crf,
        [string]$preset,
        [hashtable]$fps,
        [string]$audioArgs
    )
    $inputArgs = Get-InputArgs -useGpu $useGpu -filename $filename
    $videoFilter = Get-VideoFilter -useGpu $useGpu -hdrMode $hdrMode -speedUpFilter "" -fpsFilter $fps.Filter
    $encoderArgs = Get-VideoEncoderArgs -useGpu $useGpu -hdrMode $hdrMode -crf $crf -preset $preset -vfr ($fps.Args -eq "-fps_mode vfr")

    if ($videoFilter) {
        $filterArgs = "-vf `"$videoFilter`""
    } else {
        $filterArgs = ""
    }
    return "ffmpeg $inputArgs $filterArgs $encoderArgs $($fps.Args) $audioArgs -tag:v hvc1 -movflags +faststart `"$outputFilename`""
}

# Estimates the size of the lossless video stream in MB, without writing any file (-f null):
#   videos longer than 15 s: 3 parts of 5 s (at 20%, 50% and 80% of the video) are encoded losslessly,
#                            and the size of these 15 s is scaled up to the whole duration
#   videos of 15 s or less:  the whole video is encoded, so the "estimate" is the real size
# Same filter, FPS option and preset as the real lossless command, so the parts are encoded the same way
function Get-LosslessVideoEstimateMB {
    param (
        [string]$filename,
        [int]$duration,
        [string]$filterArgs,
        [string]$fpsArgs,
        [string]$preset
    )
    if ($duration -le 15) {
        $partArgs = @("")
    } else {
        $partArgs = @(
            "-ss $([math]::Floor($duration * 0.2)) -t 5",
            "-ss $([math]::Floor($duration * 0.5)) -t 5",
            "-ss $([math]::Floor($duration * 0.8)) -t 5"
        )
    }

    $encodedKiB = 0
    foreach ($part in $partArgs) {
        # ffmpeg prints the encoded size at the end, e.g. "video:417KiB audio:0KiB ..."
        $ffmpegOutput = Invoke-Expression "ffmpeg -hide_banner -nostats $part -i `"$filename`" -map 0:v:0 $filterArgs -vcodec libx265 -x265-params lossless=1:log-level=error -preset $preset $fpsArgs -f null - 2>&1" | Out-String
        if ($ffmpegOutput -match "video:(\d+)(KiB|kB)") {
            $encodedKiB += [int]$matches[1]
        }
    }

    if ($duration -le 15) {
        return $encodedKiB / 1024
    }
    return ($encodedKiB / 1024) / 15 * $duration
}

# Estimates the size of the output audio in MB from the audio options
#   -an       = 0
#   -c:a copy = bitrate of the original audio (0 if it cannot be read)
#   -b:a Nk   = N kbit/s
function Get-AudioEstimateMB {
    param (
        [string]$filename,
        [int]$duration,
        [string]$audioArgs
    )
    if ($audioArgs -eq "-an") {
        return 0
    }
    if ($audioArgs -eq "-c:a copy") {
        $audioKbps = Get-AudioBitrateKbps -filename $filename
    } elseif ($audioArgs -match "-b:a (\d+)k") {
        $audioKbps = [int]$matches[1]
    } else {
        $audioKbps = 0
    }
    return $audioKbps * 1000 / 8 * $duration / 1MB
}

# Video filter for the VFR choices of the FPS question (see Get-FpsSettings)
#   fpsCap  = N for "VFR cap to N": fps=N gives at most N frames per second (it also repeats frames where the video has less than N,
#             mpdecimate then removes these repeated frames again); 0 for "VFR" without a cap (no fps filter)
#   vfrType = "screen" (screen recording): mpdecimate with FFmpeg's default thresholds (hi=64*12, lo=64*5, frac=0.33):
#                 a frame is removed if no 8x8 block differs from the previous frame by more than hi, and at most 33% of the blocks
#                 differ by more than lo (64 = 1 unit of difference for each pixel of the block), so also frames that are only
#                 nearly the same are removed, e.g. a still screen with a blinking cursor or slight noise
#             "movie": mpdecimate=hi=0:lo=0:frac=0 removes only frames that are exactly the same as the previous one,
#                 real motion is never removed
#   (FFmpeg scales hi and lo for 10-bit video, so the same values work when HDR is kept)
function Get-VfrFilter {
    param (
        [int]$fpsCap,
        [string]$vfrType
    )
    if ($vfrType -eq "movie") {
        $decimateFilter = "mpdecimate=hi=0:lo=0:frac=0"
    } else {
        $decimateFilter = "mpdecimate"
    }
    if ($fpsCap -gt 0) {
        return "fps=$fpsCap,$decimateFilter"
    }
    return $decimateFilter
}

# Speed-up ratios of the "Speed up ratio?" question (option 3 and 4)
function Get-SpeedUpRatioList {
    return @(1.25, 1.5, 1.75, 2, 2.25, 2.5, 2.75, 3, 3.5, 4, 4.5, 5, 5.5, 6, 6.5, 7, 8, 9, 10, 15, 20)
}

# $true if the sped-up video is made without audio: from 7x the audio is not useful anymore
function Test-SpeedUpWithoutAudio {
    param (
        [double]$ratio
    )
    return ($ratio -ge 7)
}

# Audio filter for the speed-up: atempo, chained so that no atempo is above 2
# (FFmpeg documentation: "tempo greater than 2 will skip some samples rather than blend them in",
# the fix is to daisy-chain several atempo filters), e.g. 2 = atempo=2, 3 = atempo=1.5,atempo=2, 6.5 = atempo=1.625,atempo=2,atempo=2
function Get-AtempoFilter {
    param (
        [double]$ratio
    )
    $filters = @()
    $remainingRatio = $ratio
    while ($remainingRatio -gt 2) {
        $filters += "atempo=2"
        $remainingRatio = $remainingRatio / 2
    }
    return ((@("atempo=$remainingRatio") + $filters) -join ",")
}

# Builds the speed-up command (used by option 3 and option 4), GPU or CPU
function Get-SpeedUpCommand {
    param (
        [string]$filename,
        [string]$outputFilename,
        [bool]$useGpu,
        [string]$hdrMode,
        [double]$ratio,
        [int]$crf,
        [string]$preset,
        [hashtable]$fps,
        [string]$audioArgs
    )
    # setpts=PTS/ratio = new timestamps of the faster video, exact for every ratio
    # (a rounded multiplier like setpts=0.333*PTS for 3x makes the video 0.1% shorter than the audio, 1.2 s for a 1-hour input)
    $speedUpFilter = "setpts=PTS/$ratio"
    $audioFilter = Get-AtempoFilter -ratio $ratio

    $inputArgs = Get-InputArgs -useGpu $useGpu -filename $filename
    # The "VFR cap to N" filter goes after setpts, so it caps the frame rate of the sped-up video
    $videoFilter = Get-VideoFilter -useGpu $useGpu -hdrMode $hdrMode -speedUpFilter $speedUpFilter -fpsFilter $fps.Filter
    $encoderArgs = Get-VideoEncoderArgs -useGpu $useGpu -hdrMode $hdrMode -crf $crf -preset $preset -vfr ($fps.Args -eq "-fps_mode vfr")

    if ($audioArgs -ne "-an") {
        $command = "ffmpeg $inputArgs -filter_complex `"[0:v]$videoFilter[v];[0:a]$audioFilter[a]`" -map `"[v]`" -map `"[a]`" $encoderArgs $($fps.Args) $audioArgs -tag:v hvc1 -movflags +faststart `"$outputFilename`""
    } else {
        $command = "ffmpeg $inputArgs -filter:v `"$videoFilter`" $encoderArgs $($fps.Args) -an -tag:v hvc1 -movflags +faststart `"$outputFilename`""
    }
    return $command
}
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

# Audio (Get-AudioCodecArgs): option 1 allows Untouched, speed-up (options 3 and 4) does not
$AUDIO_CODEC_CHOICES_WITH_UNTOUCHED = @(
    @{ Text = "Untouched (original audio, not re-encoded)";       Codec = "untouched" },
    @{ Text = "AAC, original bitrate up to 320k (recommended)";   Codec = "aac-up-to-320" },
    @{ Text = "AAC 128k";                                         Codec = "aac-128" }
)
$AUDIO_CODEC_CHOICES = @(
    @{ Text = "AAC, original bitrate up to 320k (recommended)";   Codec = "aac-up-to-320" },
    @{ Text = "AAC 128k";                                         Codec = "aac-128" }
)

# Modes = the 4 options of the text mode menu
$MODES = @{
    Reduce   = @{ Tab = "ModeReduceTab";   Description = "HEVC at the chosen quality (CRF), or lossless." }
    WhatsApp = @{ Tab = "ModeWhatsAppTab"; Description = "WhatsApp highest quality video, 180MB limit, without sending as document: 2-pass encode to exactly 180MB. Runs on the CPU only, because only 2-pass hits the size exactly. This takes longer than a normal encode." }
    SpeedUp  = @{ Tab = "ModeSpeedUpTab";  Description = "Speeds up video and audio by the ratio." }
    AllInOne = @{ Tab = "ModeAllInOneTab"; Description = "Speeds up video and audio, then makes a 2-pass encode to exactly 180MB if the sped-up video is over 180MB." }
}
#endregion


#region ===== Audio options and input video details =====

# Returns the ffmpeg audio options for an "Audio" choice, same rules as Get-AudioCodecArgs in ReduceVideoQuality.ps1
#   untouched      = -c:a copy, only for audio that MP4 can hold and that plays on most devices in MP4
#                    (aac, mp3, ac3, eac3, opus), other audio gets "AAC, original bitrate up to 320k"
#   aac-up-to-320  = -c:a aac -b:a <original bitrate, at most 320>k
#   aac-128        = -c:a aac -b:a 128k
# Returns Args and Note (a message for the log, "" if none)
function Get-GuiAudioCodecArgs {
    param (
        [string]$filename,
        [string]$codecChoice
    )
    if ($codecChoice -eq "aac-128") {
        return @{ Args = "-c:a aac -b:a 128k"; Note = "" }
    }
    if ($codecChoice -eq "untouched") {
        $audioCodec = Get-AudioCodecName -filename $filename
        if ($audioCodec -in @("aac", "mp3", "ac3", "eac3", "opus")) {
            return @{ Args = "-c:a copy"; Note = "" }
        }
    }
    $note = ""
    if ((Get-AudioBitrateKbps -filename $filename) -eq 0) {
        $note = "Original audio bitrate could not be read, using AAC 320k."
    }
    $aacBitrate = Get-AacBitrateKbps -filename $filename
    if ($codecChoice -eq "untouched") {
        $note = "Untouched audio is not possible: the original audio is $audioCodec, which cannot be copied into MP4 or does not play on many devices in MP4. Using AAC ${aacBitrate}k instead."
    }
    return @{ Args = "-c:a aac -b:a ${aacBitrate}k"; Note = $note }
}

# Reads the details of the input video with ffprobe, for the info line and the options
# Returns $null if ffprobe cannot read a video stream
function Get-InputVideoDetails {
    param (
        [string]$filename
    )
    $json = ffprobe -v error -show_entries "format=duration,size:stream=codec_type,codec_name,width,height,avg_frame_rate,pix_fmt,color_transfer,bit_rate,channels" -of json "$filename" | Out-String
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
    $durationSeconds = 0
    [double]::TryParse([string]$probe.format.duration, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$durationSeconds) | Out-Null

    return @{
        DurationSeconds = $durationSeconds
        SizeBytes       = (Get-Item -LiteralPath $filename).Length
        VideoCodec      = $video.codec_name
        Width           = $video.width
        Height          = $video.height
        Fps             = $fps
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

# Same as Invoke-EncodeWithFallback in ReduceVideoQuality.ps1: runs the encode on the GPU (full QSV transcode);
# if ffmpeg fails or the output has no video frames, deletes the unfinished output file and runs the encode on the CPU
function Invoke-EncodeWithFallbackJob {
    param (
        [bool]$useGpu,
        [string]$gpuCommand,
        [string]$cpuCommand,
        [string]$outputFilename,
        [string]$stepText,
        [double]$totalSeconds,
        [string]$workingDirectory
    )
    if ($useGpu) {
        $exitCode = Invoke-FfmpegProcess -command $gpuCommand -stepText "$stepText (GPU, full QSV transcode)" -totalSeconds $totalSeconds -workingDirectory $workingDirectory
        if ($sync.CancelRequested) {
            return $exitCode
        }
        if ($exitCode -ne 0) {
            Write-JobLog "GPU encode failed (ffmpeg exit code $exitCode), switching to full software transcode (libx265)."
        } elseif (-not (Test-OutputHasVideo -outputFilename $outputFilename)) {
            Write-JobLog "GPU encode wrote no video frames, switching to full software transcode (libx265)."
        } else {
            return 0
        }
        Remove-ScriptOutputFile -path $outputFilename
    }
    return (Invoke-FfmpegProcess -command $cpuCommand -stepText "$stepText (CPU, full software transcode)" -totalSeconds $totalSeconds -workingDirectory $workingDirectory)
}

# Runs a 2-pass encode (pass 2 only if pass 1 worked)
# x265 writes its pass 1 statistics into the working directory (the output folder): x265_2pass.log and x265_2pass.log.cutree,
# while pass 1 runs they are named x265_2pass.log.temp and x265_2pass.log.cutree.temp (left behind if pass 1 is cancelled);
# they are deleted afterwards, unless files with these names were already there before
function Invoke-TwoPassJob {
    param (
        [string]$pass1Command,
        [string]$pass2Command,
        [string]$stepText,
        [double]$totalSeconds,
        [string]$workingDirectory
    )
    $statsFiles = @("x265_2pass.log", "x265_2pass.log.cutree", "x265_2pass.log.temp", "x265_2pass.log.cutree.temp") | ForEach-Object { Join-Path $workingDirectory $_ }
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
#   Kind "TwoPass" = option 2, 2-pass to 180MB
#   Kind "AllInOne"= option 4, speed-up, then 2-pass to 180MB if the sped-up video is over 180MB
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
            $exitCode = Invoke-EncodeWithFallbackJob -useGpu $request.UseGpu -gpuCommand $request.GpuCommand -cpuCommand $request.CpuCommand `
                -outputFilename $outputFilename -stepText $request.StepText -totalSeconds $request.TotalSeconds -workingDirectory $workingDirectory
        }

        if ($request.Kind -eq "TwoPass") {
            Write-JobLog "2-pass encoding on CPU only (libx265): only 2-pass hits the 180MB target exactly. This takes longer than a normal encode."
            $exitCode = Invoke-TwoPassJob -pass1Command $request.Pass1Command -pass2Command $request.Pass2Command `
                -stepText "2-pass to 180MB" -totalSeconds $request.TotalSeconds -workingDirectory $workingDirectory
        }

        if ($request.Kind -eq "AllInOne") {
            $tempFilename = $request.TempFilename
            $exitCode = Invoke-EncodeWithFallbackJob -useGpu $request.UseGpu -gpuCommand $request.GpuCommand -cpuCommand $request.CpuCommand `
                -outputFilename $tempFilename -stepText "Step 1 of 2: speed up" -totalSeconds $request.TotalSeconds -workingDirectory $workingDirectory
            if ($exitCode -eq 0 -and -not $sync.CancelRequested) {
                Write-JobLog "DONE: Speed-up video"
                $fileSizeBytes = (Get-Item -LiteralPath $tempFilename).Length
                $maxSizeBytes = 180MB
                if ($fileSizeBytes -lt $maxSizeBytes) {
                    Write-JobLog "The Speed-up video is already under 180MB. No need to process."
                    Rename-Item -LiteralPath $tempFilename -NewName (Split-Path $outputFilename -Leaf)
                } else {
                    # Same math and commands as AllInOne in ReduceVideoQuality.ps1
                    $duration = Get-VideoDuration -filename $tempFilename
                    $bitrate = [math]::Floor(1440000 / $duration)
                    if ($request.WithAudio) {
                        $videoBitrate = [math]::Floor($bitrate - 128)
                        $audioArgs = "-c:a aac -b:a 128k"
                    } else {
                        $videoBitrate = $bitrate
                        $audioArgs = "-an"
                    }
                    $fpsArgs = $request.FpsArgs
                    $pixelFormat = $request.PixelFormat
                    $preset = $request.Preset

                    Write-JobLog "The Speed-up video is over 180MB."
                    Write-JobLog "2-pass encoding on CPU only (libx265): only 2-pass hits the 180MB target exactly. This takes longer than a normal encode."
                    $command1 = "ffmpeg -y -i `"$tempFilename`" -c:v libx265 -b:v ${videoBitrate}k -preset $preset -pix_fmt $pixelFormat $fpsArgs -x265-params pass=1 -an -f null NUL"
                    $command2 = "ffmpeg -i `"$tempFilename`" -c:v libx265 -b:v ${videoBitrate}k -preset $preset -pix_fmt $pixelFormat $fpsArgs -x265-params pass=2 $audioArgs -tag:v hvc1 -movflags +faststart `"$outputFilename`""
                    $exitCode = Invoke-TwoPassJob -pass1Command $command1 -pass2Command $command2 `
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

# Functions the background work needs (they are copied into its runspace)
$JOB_FUNCTIONS = @(
    "Get-VideoDuration", "Get-FfmpegVersionText", "ConvertTo-FullVersion", "Test-OutputHasVideo",
    "Get-LosslessVideoEstimateMB", "Get-AudioEstimateMB", "Get-AudioBitrateKbps",
    "Write-JobLog", "Invoke-FfmpegProcess", "Remove-ScriptOutputFile", "Invoke-EncodeWithFallbackJob",
    "Invoke-TwoPassJob", "Invoke-TranscodeJob", "Invoke-LosslessEstimateJob", "Invoke-FfmpegUpdateJob"
)

# Starts background work: runs $jobFunction -request $request in a new runspace
# When it is finished, the window timer calls $onFinished with $sync.Result
function Start-BackgroundJob {
    param (
        [string]$jobFunction,
        [hashtable]$request,
        [scriptblock]$onFinished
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
    $sync.DoneSeconds = 0
    $sync.TotalSeconds = 0
    $sync.Speed = ""

    $powershell = [powershell]::Create()
    $powershell.Runspace = $runspace
    [void]$powershell.AddScript("param(`$request) $jobFunction -request `$request").AddArgument($request)
    $app.Job = @{
        PowerShell = $powershell
        Runspace   = $runspace
        Handle     = $powershell.BeginInvoke()
        OnFinished = $onFinished
        StartTime  = Get-Date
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
            QualityIndex      = $ui.QualityCombo.SelectedIndex
            CustomCrf         = $ui.CustomCrfBox.Text
            HdrIndex          = $ui.HdrCombo.SelectedIndex
            PresetIndex       = $ui.PresetCombo.SelectedIndex
            FpsIndex          = $app.FpsIndex
            LosslessFpsIndex  = $app.LosslessFpsIndex
            AudioIncludeIndex = $ui.AudioIncludeCombo.SelectedIndex
            AudioCodec        = $app.AudioCodec
            RatioIndex        = $ui.RatioCombo.SelectedIndex
            VfrTypeIndex      = $ui.VfrTypeCombo.SelectedIndex
            OutputFolder      = $app.CustomOutputFolder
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

# $true if "Lossless" is selected (only possible in Reduce quality)
function Test-LosslessSelected {
    return ($app.Mode -eq "Reduce" -and $app.Ui.QualityCombo.SelectedIndex -ge 0 -and $QUALITY_CHOICES[$app.Ui.QualityCombo.SelectedIndex].Crf -eq 0)
}

# Decides where the (main) encode runs, same rules as the text mode:
#   CPU only for: option 2 (2-pass), Lossless, "CPU only" in settings, no usable Intel GPU,
#   and video the Intel GPU does not decode (Get-UseGpu: only h264, hevc, mpeg2video, vp9, av1)
# Returns UseGpu and Text (shown in the window)
function Get-EncoderDecision {
    $gpu = $app.Gpu
    $cpuText = "CPU (libx265)"
    if ($app.Mode -eq "WhatsApp") {
        return @{ UseGpu = $false; Text = "$($cpuText): 2-pass encoding runs on the CPU only (only 2-pass hits the 180MB target exactly)." }
    }
    if (Test-LosslessSelected) {
        return @{ UseGpu = $false; Text = "$($cpuText): Lossless runs on the CPU only (hevc_qsv has no lossless mode)." }
    }
    if ($app.Settings.EncoderMode -eq "Cpu") {
        return @{ UseGpu = $false; Text = "$($cpuText): 'CPU only' is selected in settings." }
    }
    if (-not $gpu.Usable) {
        return @{ UseGpu = $false; Text = "$($cpuText): no usable Intel GPU (hevc_qsv test encode did not work)." }
    }
    if ($app.Input -and ($app.Input.VideoCodec -notin @("h264", "hevc", "mpeg2video", "vp9", "av1"))) {
        return @{ UseGpu = $false; Text = "$($cpuText): GPU decoding is only used for H.264, HEVC, MPEG-2, VP9 and AV1 video. This video is $($app.Input.VideoCodec)." }
    }
    $text = "GPU: $($gpu.Name) (hevc_qsv, full QSV transcode), with fallback to $cpuText."
    if ($app.Mode -eq "AllInOne") {
        $text = "Speed-up: $($gpu.Name) (hevc_qsv), with fallback to $cpuText. 2-pass to 180MB (if needed): $cpuText."
    }
    return @{ UseGpu = $true; Text = $text }
}

# Shows the fields of the selected mode and fills the lists that depend on mode / lossless / encoder
# $app.Updating: filling a list raises its "selection changed" event, which must not start another update
function Update-OptionsUi {
    if ($app.Updating) {
        return
    }
    $app.Updating = $true
    try {
        Update-OptionFields
    } finally {
        $app.Updating = $false
    }
    Update-OutputUi
}

function Update-OptionFields {
    $ui = $app.Ui
    $mode = $app.Mode
    $isSpeedUp = ($mode -eq "SpeedUp" -or $mode -eq "AllInOne")

    # Mode tabs
    foreach ($modeName in $MODES.Keys) {
        $ui[$MODES[$modeName].Tab].IsChecked = ($modeName -eq $mode)
    }
    $ui.ModeDescriptionText.Text = $MODES[$mode].Description

    # Video quality: 5 choices in Reduce quality, 3 in speed-up, none in WhatsApp
    $qualityIndex = [math]::Max($ui.QualityCombo.SelectedIndex, 0)
    if ($mode -eq "Reduce") {
        Set-ComboItems -combo $ui.QualityCombo -texts ($QUALITY_CHOICES | ForEach-Object { $_.Text }) -selectedIndex $qualityIndex
    } elseif ($isSpeedUp) {
        Set-ComboItems -combo $ui.QualityCombo -texts ($QUALITY_CHOICES[0..2] | ForEach-Object { $_.Text }) -selectedIndex $qualityIndex
    }
    Set-Visible $ui.QualityField ($mode -ne "WhatsApp")
    Set-Visible $ui.RatioField $isSpeedUp
    $ratio = (Get-SpeedUpRatioList)[$ui.RatioCombo.SelectedIndex]
    $noAudioBySpeedUp = $isSpeedUp -and (Test-SpeedUpWithoutAudio -ratio $ratio)
    $lossless = Test-LosslessSelected
    Set-Visible $ui.CustomCrfField ($mode -eq "Reduce" -and $QUALITY_CHOICES[$ui.QualityCombo.SelectedIndex].Crf -eq -1)

    # HDR: only if the video is HDR, not for Lossless (Lossless keeps the source as it is)
    Set-Visible $ui.HdrField ([bool]($app.Input -and $app.Input.HdrType) -and -not $lossless)
    if ($app.Input -and $app.Input.HdrType) {
        $ui.HdrLabel.Text = "The video is detected as HDR ($($app.Input.HdrType))"
    }

    # Preset: the "Slow" time depends on the encoder (measured: CPU +70-120%, GPU +30-50%)
    $encoder = Get-EncoderDecision
    $slowText = "Slow (about 70-120% more time)"
    if ($encoder.UseGpu) {
        $slowText = "Slow (about 30-50% more time)"
    }
    Set-ComboItems -combo $ui.PresetCombo -texts @("Medium (default, recommended)", $slowText) -selectedIndex $ui.PresetCombo.SelectedIndex

    # FPS: Lossless has its own list (frames are only dropped, never duplicated)
    if ($lossless) {
        $ui.FpsLabel.Text = "FPS (lossless: frames are only dropped, never duplicated)"
        Set-ComboItems -combo $ui.FpsCombo -texts ($LOSSLESS_FPS_CHOICES | ForEach-Object { $_.Text }) -selectedIndex $app.LosslessFpsIndex
    } else {
        $ui.FpsLabel.Text = "FPS"
        Set-ComboItems -combo $ui.FpsCombo -texts ($FPS_CHOICES | ForEach-Object { $_.Text }) -selectedIndex $app.FpsIndex
    }
    # VFR type: only for the VFR choices (not for Lossless, its "Max N" removes only exact repeats)
    $showVfrType = (-not $lossless) -and $FPS_CHOICES[$ui.FpsCombo.SelectedIndex].Vfr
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
    $codecChoices = $AUDIO_CODEC_CHOICES
    if ($mode -eq "Reduce") {
        $codecChoices = $AUDIO_CODEC_CHOICES_WITH_UNTOUCHED
    }
    $codecIndex = [array]::IndexOf(@($codecChoices | ForEach-Object { $_.Codec }), $app.AudioCodec)
    if ($codecIndex -lt 0) {
        $codecIndex = [array]::IndexOf(@($codecChoices | ForEach-Object { $_.Codec }), "aac-up-to-320")
    }
    Set-ComboItems -combo $ui.AudioCodecCombo -texts ($codecChoices | ForEach-Object { $_.Text }) -selectedIndex $codecIndex
    Set-Visible $ui.AudioCodecField ($withAudio -and $mode -ne "WhatsApp")

    # Notes under the options
    $notes = @()
    if ($showVfrType) {
        $notes += $VFR_TYPE_CHOICES[$ui.VfrTypeCombo.SelectedIndex].Note
    }
    if ($mode -eq "WhatsApp" -and $withAudio) {
        $notes += "Audio is always AAC 128k in the 180MB encode (the 180MB math subtracts 128 kbit/s)."
    }
    if ($mode -eq "AllInOne" -and $withAudio) {
        $notes += "If the 2-pass to 180MB is needed, its audio is always AAC 128k (the 180MB math subtracts 128 kbit/s)."
    }
    if ($lossless) {
        $notes += "Lossless keeps every pixel exactly, also the compression artifacts of the input, so the output is often larger than the input. The size is estimated before encoding."
    }
    if ($lossless -and $app.Input -and $app.Input.PixelFormat -notin @("yuv420p", "yuvj420p")) {
        $notes += "Lossless: the source is $($app.Input.PixelFormat), it is kept as is (not converted to 8-bit), because the conversion would not be lossless."
    }
    $ui.OptionsNoteText.Text = ($notes -join "`n")
    Set-Visible $ui.OptionsNoteText ($notes.Count -gt 0)

    $ui.EncoderText.Text = $encoder.Text
}

# Output folder and file name preview
function Update-OutputUi {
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
    $ui.StartButton.IsEnabled = ([bool]$app.InputFilename -and -not $app.Job)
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
    $ui.InputInfoText.Text = Format-InputVideoDetails -details $details
    $ui.StatusText.Text = "Ready. Check the options and click Start."
    $ui.ProgressBar.Value = 0
    $ui.ProgressDetailText.Text = " "
    Set-Visible $ui.OpenFolderButton $false
    Update-OptionsUi
}
#endregion


#region ===== Start: builds the commands from the options (same as the 4 options of the text mode) =====

# Returns the options as values: Crf, HdrMode, Preset, Fps (Args, Filter), WithAudio, AudioArgs, AudioNote, Ratio
# Returns Error (text) if an entry is not valid
function Get-SelectedOptions {
    $ui = $app.Ui
    $mode = $app.Mode
    $options = @{ Error = "" }

    $options.Crf = 28
    if ($mode -ne "WhatsApp") {
        $options.Crf = $QUALITY_CHOICES[$ui.QualityCombo.SelectedIndex].Crf
    }
    if ($options.Crf -eq -1) {
        $parsedCrf = 0
        if ([int]::TryParse($ui.CustomCrfBox.Text, [ref]$parsedCrf) -and $parsedCrf -ge 1 -and $parsedCrf -le 51) {
            $options.Crf = $parsedCrf
        } else {
            $options.Error = "Invalid CRF value: enter a whole number from 1 to 51."
            return $options
        }
    }

    $isSpeedUp = ($mode -eq "SpeedUp" -or $mode -eq "AllInOne")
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
    if ($options.WithAudio -and $mode -ne "WhatsApp") {
        $audio = Get-GuiAudioCodecArgs -filename $app.InputFilename -codecChoice $app.AudioCodec
        $options.AudioArgs = $audio.Args
        $options.AudioNote = $audio.Note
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
    $request = @{ OutputFilename = $outputFilename; Notes = $notes; TotalSeconds = $app.Input.DurationSeconds }

    switch ($app.Mode) {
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
                $request.GpuCommand = Get-ReduceQualityCommand -filename $filename -outputFilename $outputFilename -useGpu $true -hdrMode $options.HdrMode -crf $options.Crf -preset $options.Preset -fps $fps -audioArgs $options.AudioArgs
                $request.CpuCommand = Get-ReduceQualityCommand -filename $filename -outputFilename $outputFilename -useGpu $false -hdrMode $options.HdrMode -crf $options.Crf -preset $options.Preset -fps $fps -audioArgs $options.AudioArgs
                $request.StepText = "Encoding"
            }
        }
        "WhatsApp" {
            # Same math and commands as WhatsApp-VideoQuality in ReduceVideoQuality.ps1
            $duration = Get-VideoDuration -filename $filename
            $videoFilter = Get-VideoFilter -useGpu $false -hdrMode $options.HdrMode -speedUpFilter "" -fpsFilter $fps.Filter
            $filterAndFpsArgs = $fps.Args
            if ($videoFilter) {
                $filterAndFpsArgs = "-vf `"$videoFilter`" $filterAndFpsArgs"
            }
            $pixelFormat = Get-CpuPixelFormat -hdrMode $options.HdrMode
            $bitrate = [math]::Floor(1440000 / $duration)
            if ($options.WithAudio) {
                $videoBitrate = [math]::Floor($bitrate - 128)
                $audioArgs = "-c:a aac -b:a 128k"
            } else {
                $videoBitrate = $bitrate
                $audioArgs = "-an"
            }
            $preset = $options.Preset
            $request.Kind = "TwoPass"
            $request.Pass1Command = "ffmpeg -y -i `"$filename`" -c:v libx265 -b:v ${videoBitrate}k -preset $preset -pix_fmt $pixelFormat $filterAndFpsArgs -x265-params pass=1 -an -f null NUL"
            $request.Pass2Command = "ffmpeg -i `"$filename`" -c:v libx265 -b:v ${videoBitrate}k -preset $preset -pix_fmt $pixelFormat $filterAndFpsArgs -x265-params pass=2 $audioArgs -tag:v hvc1 -movflags +faststart `"$outputFilename`""
        }
        "SpeedUp" {
            $request.Kind = "Encode"
            $request.UseGpu = $encoder.UseGpu
            $request.GpuCommand = Get-SpeedUpCommand -filename $filename -outputFilename $outputFilename -useGpu $true -hdrMode $options.HdrMode -ratio $options.Ratio -crf $options.Crf -preset $options.Preset -fps $fps -audioArgs $options.AudioArgs
            $request.CpuCommand = Get-SpeedUpCommand -filename $filename -outputFilename $outputFilename -useGpu $false -hdrMode $options.HdrMode -ratio $options.Ratio -crf $options.Crf -preset $options.Preset -fps $fps -audioArgs $options.AudioArgs
            $request.StepText = "Speeding up"
            $request.TotalSeconds = $app.Input.DurationSeconds / $options.Ratio
        }
        "AllInOne" {
            # Temporary file in the output folder (never in the system temp folder), deleted at the end
            $tempFilename = Get-FreeOutputPath -folder $folder -baseName "temp"
            $request.Kind = "AllInOne"
            $request.UseGpu = $encoder.UseGpu
            $request.TempFilename = $tempFilename
            $request.GpuCommand = Get-SpeedUpCommand -filename $filename -outputFilename $tempFilename -useGpu $true -hdrMode $options.HdrMode -ratio $options.Ratio -crf $options.Crf -preset $options.Preset -fps $fps -audioArgs $options.AudioArgs
            $request.CpuCommand = Get-SpeedUpCommand -filename $filename -outputFilename $tempFilename -useGpu $false -hdrMode $options.HdrMode -ratio $options.Ratio -crf $options.Crf -preset $options.Preset -fps $fps -audioArgs $options.AudioArgs
            $request.WithAudio = $options.WithAudio
            $request.FpsArgs = $fps.Args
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
    if (-not $app.InputFilename) {
        return
    }
    $options = Get-SelectedOptions
    if ($options.Error) {
        [System.Windows.MessageBox]::Show($app.Window, $options.Error, "HEVC Transcoder", "OK", "Warning") | Out-Null
        return
    }
    $request = Get-TranscodeRequest -options $options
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
    Start-BackgroundJob -jobFunction "Invoke-TranscodeJob" -request $request -onFinished {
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
    Start-BackgroundJob -jobFunction "Invoke-TranscodeJob" -request $app.PendingRequest -onFinished {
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
    foreach ($name in @("ModeReduceTab", "ModeWhatsAppTab", "ModeSpeedUpTab", "ModeAllInOneTab", "InputPathBox", "BrowseButton", "ChangeOutputButton", "UseInputFolderButton", "OptionsPanel", "UpdateFfmpegMenuItem")) {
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
        if ($sync.Speed -and [double]$sync.Speed -gt 0) {
            $left = [TimeSpan]::FromSeconds(($sync.TotalSeconds - $sync.DoneSeconds) / [double]$sync.Speed)
            $detail += ("   this step: about {0:hh\:mm\:ss} left   speed {1}x" -f $left, $sync.Speed)
        }
    }
    $ui.ProgressDetailText.Text = $detail

    if ($app.Job.Handle.IsCompleted) {
        $job = $app.Job
        $app.Job = $null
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


#region ===== Window: create, connect events, show =====
$WINDOW_XAML = @'
<Window
        xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStartupLocation="Manual"
        UseLayoutRounding="True"
        WindowStyle="SingleBorderWindow"
        Width="1000" Height="800"
        MinWidth="760" MinHeight="480"
        AllowDrop="True"
        FontFamily="Segoe UI"
        FontSize="13"
        Title="HEVC Transcoder">
    <!-- No Windows title bar: the top bar below is drawn by the app (same as winutil) -->
    <WindowChrome.WindowChrome>
        <WindowChrome CaptionHeight="0" CornerRadius="10" ResizeBorderThickness="6" UseAeroCaptionButtons="False"/>
    </WindowChrome.WindowChrome>
    <Window.Background>
        <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
            <GradientStop Color="{DynamicResource CMainGradientTopColor}" Offset="0"/>
            <GradientStop Color="{DynamicResource CMainGradientBottomColor}" Offset="1"/>
        </LinearGradientBrush>
    </Window.Background>

    <Window.Resources>
        <!-- Colours are set from PowerShell (Set-AppTheme), every colour below is a DynamicResource -->
        <BooleanToVisibilityConverter x:Key="BoolToVisibility"/>

        <!-- Styles copied from winutil (MIT, CT Tech Group LLC), sizes written in directly -->
        <Style TargetType="ToolTip">
            <Setter Property="Background" Value="{DynamicResource ToolTipBackgroundColor}"/>
            <Setter Property="Foreground" Value="{DynamicResource MainForegroundColor}"/>
            <Setter Property="BorderBrush" Value="{DynamicResource BorderColor}"/>
            <Setter Property="MaxWidth" Value="320"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="6,4"/>
        </Style>

        <Style TargetType="{x:Type MenuItem}">
            <Setter Property="Background" Value="{DynamicResource MainBackgroundColor}"/>
            <Setter Property="Foreground" Value="{DynamicResource MainForegroundColor}"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="Padding" Value="6,4,6,4"/>
            <Setter Property="BorderThickness" Value="0"/>
        </Style>

        <Style TargetType="TextBlock">
            <Setter Property="Foreground" Value="{DynamicResource MainForegroundColor}"/>
        </Style>

        <!-- Section titles ("INPUT", "OUTPUT", ...) -->
        <Style x:Key="SectionTitle" TargetType="TextBlock">
            <Setter Property="Foreground" Value="{DynamicResource LabelboxForegroundColor}"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Margin" Value="0,0,0,8"/>
        </Style>

        <!-- Small label above a field -->
        <Style x:Key="FieldLabel" TargetType="TextBlock">
            <Setter Property="Foreground" Value="{DynamicResource MutedForegroundColor}"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="Margin" Value="2,0,0,4"/>
        </Style>

        <!-- Secondary text (file details, notes) -->
        <Style x:Key="MutedText" TargetType="TextBlock">
            <Setter Property="Foreground" Value="{DynamicResource MutedForegroundColor}"/>
            <Setter Property="TextWrapping" Value="Wrap"/>
        </Style>

        <!-- A field = label + control, fields flow in a WrapPanel -->
        <Style x:Key="Field" TargetType="StackPanel">
            <Setter Property="Width" Value="440"/>
            <Setter Property="Margin" Value="0,0,16,10"/>
        </Style>

        <!-- Card (winutil "BorderStyle") -->
        <Style x:Key="Card" TargetType="Border">
            <Setter Property="Background" Value="{DynamicResource SurfaceBackgroundColor}"/>
            <Setter Property="BorderBrush" Value="{DynamicResource BorderColor}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="CornerRadius" Value="8"/>
            <Setter Property="Padding" Value="16,12"/>
            <Setter Property="Margin" Value="0,0,0,10"/>
            <Setter Property="Effect">
                <Setter.Value>
                    <DropShadowEffect ShadowDepth="2" BlurRadius="10" Opacity="{DynamicResource BorderOpacity}" Color="{DynamicResource CBorderColor}"/>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Icon button in the top bar (winutil "HoverButtonStyle") -->
        <Style TargetType="Button" x:Key="IconButton">
            <Setter Property="Foreground" Value="{DynamicResource MainForegroundColor}"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="FontFamily" Value="Segoe MDL2 Assets"/>
            <Setter Property="FontSize" Value="15"/>
            <Setter Property="Width" Value="38"/>
            <Setter Property="Height" Value="34"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border Name="IconBorder" Background="{TemplateBinding Background}" CornerRadius="6">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="IconBorder" Property="Background" Value="{DynamicResource ButtonBackgroundMouseoverColor}"/>
                                <Setter Property="Cursor" Value="Hand"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Normal button (winutil "Button") -->
        <Style TargetType="Button">
            <Setter Property="Foreground" Value="{DynamicResource ButtonForegroundColor}"/>
            <Setter Property="Background" Value="{DynamicResource ButtonBackgroundColor}"/>
            <Setter Property="BorderBrush" Value="{DynamicResource BorderColor}"/>
            <Setter Property="Height" Value="32"/>
            <Setter Property="MinWidth" Value="96"/>
            <Setter Property="Padding" Value="12,0"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border Name="BackgroundBorder"
                                Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="1"
                                CornerRadius="6">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" Margin="{TemplateBinding Padding}"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="BackgroundBorder" Property="Background" Value="{DynamicResource ButtonBackgroundMouseoverColor}"/>
                                <Setter Property="Cursor" Value="Hand"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="BackgroundBorder" Property="Background" Value="{DynamicResource ButtonBackgroundPressedColor}"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="BackgroundBorder" Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Main action button (Start) -->
        <Style x:Key="AccentButton" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
            <Setter Property="Foreground" Value="{DynamicResource AccentForegroundColor}"/>
            <Setter Property="Background" Value="{DynamicResource ToggleButtonOnColor}"/>
            <Setter Property="BorderBrush" Value="{DynamicResource ToggleButtonOnColor}"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Height" Value="36"/>
            <Setter Property="MinWidth" Value="140"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border Name="BackgroundBorder" Background="{TemplateBinding Background}" CornerRadius="6">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" Margin="{TemplateBinding Padding}"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="BackgroundBorder" Property="Opacity" Value="0.88"/>
                                <Setter Property="Cursor" Value="Hand"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="BackgroundBorder" Property="Opacity" Value="0.75"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="BackgroundBorder" Property="Opacity" Value="0.4"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Text-only button that looks like a link -->
        <Style x:Key="LinkButton" TargetType="Button">
            <Setter Property="Foreground" Value="{DynamicResource LinkForegroundColor}"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <TextBlock Name="LinkText" Text="{TemplateBinding Content}" Foreground="{TemplateBinding Foreground}" TextDecorations="Underline"/>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="LinkText" Property="Foreground" Value="{DynamicResource LinkHoverForegroundColor}"/>
                                <Setter Property="Cursor" Value="Hand"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Mode tabs in the top bar (winutil "TabToggleButton") -->
        <Style x:Key="TabToggleButton" TargetType="ToggleButton">
            <Setter Property="Foreground" Value="{DynamicResource MainForegroundColor}"/>
            <Setter Property="Background" Value="{DynamicResource ButtonBackgroundColor}"/>
            <Setter Property="Height" Value="30"/>
            <Setter Property="Margin" Value="0,0,6,0"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ToggleButton">
                        <Border Name="ButtonGlow" Background="{TemplateBinding Background}" BorderBrush="{DynamicResource BorderColor}" BorderThickness="1" CornerRadius="6">
                            <Border Name="BackgroundBorder" Background="{TemplateBinding Background}" CornerRadius="6">
                                <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" Margin="12,0"/>
                            </Border>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="BackgroundBorder" Property="Background" Value="{DynamicResource ButtonBackgroundMouseoverColor}"/>
                                <Setter Property="Cursor" Value="Hand"/>
                            </Trigger>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="ButtonGlow" Property="BorderBrush" Value="{DynamicResource ToggleButtonOnColor}"/>
                                <Setter TargetName="ButtonGlow" Property="BorderThickness" Value="2"/>
                                <Setter TargetName="BackgroundBorder" Property="Background" Value="{DynamicResource ButtonBackgroundSelectedColor}"/>
                                <Setter Property="FontWeight" Value="SemiBold"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="ButtonGlow" Property="Opacity" Value="0.5"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Show / hide log toggle -->
        <Style x:Key="ExpanderToggle" TargetType="ToggleButton">
            <Setter Property="Foreground" Value="{DynamicResource LinkForegroundColor}"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ToggleButton">
                        <StackPanel Orientation="Horizontal" Background="Transparent">
                            <TextBlock Name="Arrow" FontFamily="Segoe MDL2 Assets" FontSize="10" Text="&#xE76C;" VerticalAlignment="Center" Margin="0,0,6,0" Foreground="{TemplateBinding Foreground}"/>
                            <ContentPresenter VerticalAlignment="Center"/>
                        </StackPanel>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="Arrow" Property="Text" Value="&#xE70D;"/>
                            </Trigger>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter Property="Cursor" Value="Hand"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- ComboBox (winutil) -->
        <Style x:Key="ComboBoxToggleButtonStyle" TargetType="ToggleButton">
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ToggleButton">
                        <Border Background="{TemplateBinding Background}" BorderThickness="0">
                            <ContentPresenter/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style TargetType="ComboBox">
            <Setter Property="Foreground" Value="{DynamicResource ComboBoxForegroundColor}"/>
            <Setter Property="Background" Value="{DynamicResource ComboBoxBackgroundColor}"/>
            <Setter Property="Height" Value="32"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ComboBox">
                        <Grid>
                            <Border Name="OuterBorder" BorderBrush="{DynamicResource BorderColor}" BorderThickness="1" CornerRadius="6" Background="{TemplateBinding Background}">
                                <ToggleButton Name="ToggleButton"
                                              Style="{StaticResource ComboBoxToggleButtonStyle}"
                                              Background="Transparent"
                                              IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"
                                              ClickMode="Press">
                                    <Grid>
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="Auto"/>
                                        </Grid.ColumnDefinitions>
                                        <TextBlock Grid.Column="0" Text="{TemplateBinding SelectionBoxItem}" Foreground="{TemplateBinding Foreground}"
                                                   TextTrimming="CharacterEllipsis" HorizontalAlignment="Left" VerticalAlignment="Center" Margin="10,0,4,0"/>
                                        <Path Grid.Column="1" Data="M 0,0 L 8,0 L 4,5 Z" Fill="{TemplateBinding Foreground}"
                                              Width="8" Height="5" VerticalAlignment="Center" Stretch="Uniform" Margin="4,0,10,0"/>
                                    </Grid>
                                </ToggleButton>
                            </Border>
                            <Popup Name="Popup" IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" Focusable="False" AllowsTransparency="True" PopupAnimation="Slide">
                                <Border MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}"
                                        Background="{TemplateBinding Background}" BorderBrush="{DynamicResource BorderColor}" BorderThickness="1" CornerRadius="6" Margin="0,2,0,0">
                                    <ScrollViewer MaxHeight="320">
                                        <ItemsPresenter HorizontalAlignment="Stretch" Margin="4"/>
                                    </ScrollViewer>
                                </Border>
                            </Popup>
                        </Grid>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="OuterBorder" Property="BorderBrush" Value="{DynamicResource ToggleButtonOnColor}"/>
                                <Setter Property="Cursor" Value="Hand"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="OuterBorder" Property="Opacity" Value="0.5"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style TargetType="ComboBoxItem">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="{DynamicResource ComboBoxForegroundColor}"/>
            <Setter Property="Padding" Value="8,5"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ComboBoxItem">
                        <Border Name="ItemBorder" Background="{TemplateBinding Background}" CornerRadius="4" Padding="{TemplateBinding Padding}">
                            <ContentPresenter/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsHighlighted" Value="True">
                                <Setter TargetName="ItemBorder" Property="Background" Value="{DynamicResource ButtonBackgroundMouseoverColor}"/>
                            </Trigger>
                            <Trigger Property="IsSelected" Value="True">
                                <Setter TargetName="ItemBorder" Property="Background" Value="{DynamicResource ButtonBackgroundSelectedColor}"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- TextBox (winutil) -->
        <Style TargetType="TextBox">
            <Setter Property="Background" Value="{DynamicResource ComboBoxBackgroundColor}"/>
            <Setter Property="BorderBrush" Value="{DynamicResource BorderColor}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Foreground" Value="{DynamicResource MainForegroundColor}"/>
            <Setter Property="CaretBrush" Value="{DynamicResource MainForegroundColor}"/>
            <Setter Property="Padding" Value="8,0"/>
            <Setter Property="Height" Value="32"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="TextBox">
                        <Border Name="TextBorder" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="6">
                            <ScrollViewer Name="PART_ContentHost" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsKeyboardFocused" Value="True">
                                <Setter TargetName="TextBorder" Property="BorderBrush" Value="{DynamicResource ToggleButtonOnColor}"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Scrollbar (winutil): own templates for vertical and horizontal, the thumb is a rounded bar -->
        <Style x:Key="ScrollThumbs" TargetType="{x:Type Thumb}">
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type Thumb}">
                        <Border CornerRadius="4" Background="{TemplateBinding Background}"/>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <ControlTemplate x:Key="VerticalScrollBarTemplate" TargetType="{x:Type ScrollBar}">
            <Grid Background="{TemplateBinding Background}">
                <Track Name="PART_Track" Orientation="Vertical" IsDirectionReversed="True" Focusable="False">
                    <Track.Thumb>
                        <Thumb Name="Thumb" Background="{TemplateBinding Foreground}" Style="{StaticResource ScrollThumbs}" Margin="1,0"/>
                    </Track.Thumb>
                    <Track.IncreaseRepeatButton>
                        <RepeatButton Command="ScrollBar.PageDownCommand" Opacity="0" Focusable="False"/>
                    </Track.IncreaseRepeatButton>
                    <Track.DecreaseRepeatButton>
                        <RepeatButton Command="ScrollBar.PageUpCommand" Opacity="0" Focusable="False"/>
                    </Track.DecreaseRepeatButton>
                </Track>
            </Grid>
            <ControlTemplate.Triggers>
                <Trigger SourceName="Thumb" Property="IsMouseOver" Value="True">
                    <Setter TargetName="Thumb" Property="Background" Value="{DynamicResource ScrollBarHoverColor}"/>
                </Trigger>
                <Trigger SourceName="Thumb" Property="IsDragging" Value="True">
                    <Setter TargetName="Thumb" Property="Background" Value="{DynamicResource ScrollBarDraggingColor}"/>
                </Trigger>
            </ControlTemplate.Triggers>
        </ControlTemplate>
        <ControlTemplate x:Key="HorizontalScrollBarTemplate" TargetType="{x:Type ScrollBar}">
            <Grid Background="{TemplateBinding Background}">
                <Track Name="PART_Track" Orientation="Horizontal" IsDirectionReversed="False" Focusable="False">
                    <Track.Thumb>
                        <Thumb Name="Thumb" Background="{TemplateBinding Foreground}" Style="{StaticResource ScrollThumbs}" Margin="0,1"/>
                    </Track.Thumb>
                    <Track.IncreaseRepeatButton>
                        <RepeatButton Command="ScrollBar.PageRightCommand" Opacity="0" Focusable="False"/>
                    </Track.IncreaseRepeatButton>
                    <Track.DecreaseRepeatButton>
                        <RepeatButton Command="ScrollBar.PageLeftCommand" Opacity="0" Focusable="False"/>
                    </Track.DecreaseRepeatButton>
                </Track>
            </Grid>
            <ControlTemplate.Triggers>
                <Trigger SourceName="Thumb" Property="IsMouseOver" Value="True">
                    <Setter TargetName="Thumb" Property="Background" Value="{DynamicResource ScrollBarHoverColor}"/>
                </Trigger>
                <Trigger SourceName="Thumb" Property="IsDragging" Value="True">
                    <Setter TargetName="Thumb" Property="Background" Value="{DynamicResource ScrollBarDraggingColor}"/>
                </Trigger>
            </ControlTemplate.Triggers>
        </ControlTemplate>
        <Style TargetType="{x:Type ScrollBar}">
            <Setter Property="Foreground" Value="{DynamicResource ScrollBarBackgroundColor}"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Width" Value="10"/>
            <Setter Property="MinWidth" Value="10"/>
            <Setter Property="Height" Value="Auto"/>
            <Setter Property="Template" Value="{StaticResource VerticalScrollBarTemplate}"/>
            <Style.Triggers>
                <Trigger Property="Orientation" Value="Horizontal">
                    <Setter Property="Width" Value="Auto"/>
                    <Setter Property="MinWidth" Value="0"/>
                    <Setter Property="Height" Value="10"/>
                    <Setter Property="MinHeight" Value="10"/>
                    <Setter Property="Template" Value="{StaticResource HorizontalScrollBarTemplate}"/>
                </Trigger>
            </Style.Triggers>
        </Style>
        <!-- The square where a vertical and a horizontal scrollbar meet (e.g. in the log) uses this Windows colour, transparent here -->
        <SolidColorBrush x:Key="{x:Static SystemColors.ControlBrushKey}" Color="Transparent"/>

        <!-- ProgressBar (winutil "RoundedProgressBarStyle") -->
        <Style x:Key="RoundedProgressBar" TargetType="ProgressBar">
            <Setter Property="Foreground" Value="{DynamicResource ProgressBarForegroundColor}"/>
            <Setter Property="Height" Value="12"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ProgressBar">
                        <Border CornerRadius="6" Background="{DynamicResource MainBackgroundColor}" BorderBrush="{DynamicResource BorderColor}" BorderThickness="1">
                            <Grid ClipToBounds="True">
                                <Border Name="PART_Track" CornerRadius="6" Background="Transparent"/>
                                <Border Name="PART_Indicator" CornerRadius="6" Background="{TemplateBinding Foreground}" HorizontalAlignment="Left"/>
                            </Grid>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>

    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>  <!-- top bar -->
            <RowDefinition Height="*"/>     <!-- input, output, options -->
            <RowDefinition Height="Auto"/>  <!-- start, progress, log -->
        </Grid.RowDefinitions>

        <!-- ===================== Top bar: title, mode tabs, theme / settings / window buttons ===================== -->
        <Border Name="TopBar" Grid.Row="0" Background="Transparent" Padding="14,10,8,10">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>

                <StackPanel Grid.Column="0" Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,18,0">
                    <TextBlock FontFamily="Segoe MDL2 Assets" FontSize="20" Text="&#xE714;" Foreground="{DynamicResource ToggleButtonOnColor}" VerticalAlignment="Center" Margin="0,0,8,0"/>
                    <TextBlock Text="HEVC Transcoder" FontSize="16" FontWeight="SemiBold" VerticalAlignment="Center"/>
                </StackPanel>

                <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
                    <ToggleButton Name="ModeReduceTab"   Style="{StaticResource TabToggleButton}" Content="Reduce quality"/>
                    <ToggleButton Name="ModeWhatsAppTab" Style="{StaticResource TabToggleButton}" Content="WhatsApp 180MB"/>
                    <ToggleButton Name="ModeSpeedUpTab"  Style="{StaticResource TabToggleButton}" Content="Speed up"/>
                    <ToggleButton Name="ModeAllInOneTab" Style="{StaticResource TabToggleButton}" Content="All in one"/>
                </StackPanel>

                <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center">
                    <Button Name="ThemeButton" Style="{StaticResource IconButton}" Content="&#xF08C;" ToolTip="Theme"/>
                    <Popup Name="ThemePopup" StaysOpen="False" PlacementTarget="{Binding ElementName=ThemeButton}" Placement="Bottom" AllowsTransparency="True">
                        <Border Background="{DynamicResource MainBackgroundColor}" BorderBrush="{DynamicResource BorderColor}" BorderThickness="1" CornerRadius="6" Padding="4">
                            <StackPanel>
                                <MenuItem Name="AutoThemeMenuItem"  Header="Auto (follow Windows)"/>
                                <MenuItem Name="DarkThemeMenuItem"  Header="Dark"/>
                                <MenuItem Name="LightThemeMenuItem" Header="Light"/>
                            </StackPanel>
                        </Border>
                    </Popup>

                    <Button Name="SettingsButton" Style="{StaticResource IconButton}" Content="&#xE713;" ToolTip="Settings"/>
                    <Popup Name="SettingsPopup" StaysOpen="False" PlacementTarget="{Binding ElementName=SettingsButton}" Placement="Bottom" AllowsTransparency="True">
                        <Border Background="{DynamicResource MainBackgroundColor}" BorderBrush="{DynamicResource BorderColor}" BorderThickness="1" CornerRadius="6" Padding="4" MinWidth="300">
                            <StackPanel>
                                <TextBlock Text="Encoder" Style="{StaticResource FieldLabel}" Margin="8,4,0,2"/>
                                <MenuItem Name="EncoderAutoMenuItem" Header="Auto: Intel GPU, with CPU fallback" IsCheckable="True"/>
                                <MenuItem Name="EncoderCpuMenuItem"  Header="CPU only (libx265)" IsCheckable="True"/>
                                <Separator/>
                                <MenuItem Name="RememberMenuItem" Header="Remember my choices" IsCheckable="True"
                                          ToolTip="Saves the output folder and the last used options in %AppData%\HEVCTranscoder\settings.json. Theme, encoder and this setting are always saved there."/>
                                <Separator/>
                                <MenuItem Name="FfmpegVersionMenuItem" Header="FFmpeg" IsEnabled="False"/>
                                <MenuItem Name="UpdateFfmpegMenuItem" Header="Update FFmpeg now (needs administrator)"/>
                                <Separator/>
                                <MenuItem Name="AboutMenuItem"  Header="About"/>
                                <MenuItem Name="GitHubMenuItem" Header="Open GitHub page"/>
                            </StackPanel>
                        </Border>
                    </Popup>

                    <Button Name="MinimizeButton" Style="{StaticResource IconButton}" FontSize="11" Content="&#xE921;" ToolTip="Minimize"/>
                    <Button Name="MaximizeButton" Style="{StaticResource IconButton}" FontSize="11" Content="&#xE922;" ToolTip="Maximize"/>
                    <Button Name="CloseButton"    Style="{StaticResource IconButton}" FontSize="11" Content="&#xE8BB;" ToolTip="Close"/>
                </StackPanel>
            </Grid>
        </Border>

        <!-- ===================== Input, output, options ===================== -->
        <!-- Only this middle part scrolls; the top bar and the Start / progress part always stay visible -->
        <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" Padding="18,4,6,0">
            <StackPanel Margin="0,0,10,2">

                <!-- Input -->
                <Border Style="{StaticResource Card}">
                    <StackPanel>
                        <TextBlock Text="INPUT VIDEO" Style="{StaticResource SectionTitle}"/>
                        <Grid>
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="Auto"/>
                            </Grid.ColumnDefinitions>
                            <TextBox Name="InputPathBox" Grid.Column="0" ToolTip="Type or paste the path of the video and press Enter"/>
                            <!-- Placeholder text, only visible while the box is empty -->
                            <TextBlock Name="InputPlaceholderText" Grid.Column="0" IsHitTestVisible="False" Margin="10,0,0,0" VerticalAlignment="Center"
                                       Style="{StaticResource MutedText}"
                                       Text="Type or paste a video path and press Enter, click Browse, or drag a video onto this window"
                                       Visibility="{Binding Text.IsEmpty, ElementName=InputPathBox, Converter={StaticResource BoolToVisibility}}"/>
                            <Button Name="BrowseButton" Grid.Column="1" Margin="8,0,0,0">
                                <StackPanel Orientation="Horizontal">
                                    <TextBlock FontFamily="Segoe MDL2 Assets" Text="&#xE838;" VerticalAlignment="Center" Margin="0,0,8,0" Foreground="{DynamicResource ButtonForegroundColor}"/>
                                    <TextBlock Text="Browse..." VerticalAlignment="Center" Foreground="{DynamicResource ButtonForegroundColor}"/>
                                </StackPanel>
                            </Button>
                        </Grid>
                        <TextBlock Name="InputInfoText" Style="{StaticResource MutedText}" Margin="2,8,0,0" Text="No video selected."/>
                    </StackPanel>
                </Border>

                <!-- Output -->
                <Border Style="{StaticResource Card}">
                    <StackPanel>
                        <TextBlock Text="OUTPUT" Style="{StaticResource SectionTitle}"/>
                        <Grid>
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="Auto"/>
                            </Grid.ColumnDefinitions>
                            <StackPanel Grid.Column="0" VerticalAlignment="Center">
                                <TextBlock TextWrapping="Wrap">
                                    <Run Text="Output folder will be: " Foreground="{DynamicResource MutedForegroundColor}"/>
                                    <Run Name="OutputFolderRun" Text="(same folder as the input video)"/>
                                </TextBlock>
                                <TextBlock TextWrapping="Wrap" Margin="0,4,0,0">
                                    <Run Text="File name: " Foreground="{DynamicResource MutedForegroundColor}"/>
                                    <Run Name="OutputFileRun" Text="-"/>
                                </TextBlock>
                                <Button Name="UseInputFolderButton" Style="{StaticResource LinkButton}" Content="Use the input video's folder" HorizontalAlignment="Left" Margin="0,6,0,0" Visibility="Collapsed"/>
                            </StackPanel>
                            <Button Name="ChangeOutputButton" Grid.Column="1" Margin="8,0,0,0" VerticalAlignment="Top">
                                <StackPanel Orientation="Horizontal">
                                    <TextBlock FontFamily="Segoe MDL2 Assets" Text="&#xED25;" VerticalAlignment="Center" Margin="0,0,8,0" Foreground="{DynamicResource ButtonForegroundColor}"/>
                                    <TextBlock Text="Change..." VerticalAlignment="Center" Foreground="{DynamicResource ButtonForegroundColor}"/>
                                </StackPanel>
                            </Button>
                        </Grid>
                    </StackPanel>
                </Border>

                <!-- Options -->
                <Border Style="{StaticResource Card}">
                    <StackPanel>
                        <TextBlock Text="OPTIONS" Style="{StaticResource SectionTitle}"/>
                        <TextBlock Name="ModeDescriptionText" Style="{StaticResource MutedText}" Margin="2,0,0,12"/>
                        <WrapPanel Name="OptionsPanel">
                            <StackPanel Name="RatioField" Style="{StaticResource Field}">
                                <TextBlock Text="Speed up ratio" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="RatioCombo"/>
                            </StackPanel>
                            <StackPanel Name="QualityField" Style="{StaticResource Field}">
                                <TextBlock Text="Video quality" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="QualityCombo"/>
                            </StackPanel>
                            <StackPanel Name="CustomCrfField" Style="{StaticResource Field}">
                                <TextBlock Text="CRF value (1 to 51, higher value means more compression)" Style="{StaticResource FieldLabel}"/>
                                <TextBox Name="CustomCrfBox" Text="28"/>
                            </StackPanel>
                            <StackPanel Name="HdrField" Style="{StaticResource Field}">
                                <TextBlock Name="HdrLabel" Text="The video is detected as HDR" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="HdrCombo"/>
                            </StackPanel>
                            <StackPanel Name="PresetField" Style="{StaticResource Field}">
                                <TextBlock Text="Preset" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="PresetCombo"/>
                            </StackPanel>
                            <StackPanel Name="FpsField" Style="{StaticResource Field}">
                                <TextBlock Name="FpsLabel" Text="FPS" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="FpsCombo"/>
                            </StackPanel>
                            <StackPanel Name="VfrTypeField" Style="{StaticResource Field}">
                                <TextBlock Text="VFR type" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="VfrTypeCombo"/>
                            </StackPanel>
                            <StackPanel Name="AudioIncludeField" Style="{StaticResource Field}">
                                <TextBlock Text="Include audio" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="AudioIncludeCombo"/>
                            </StackPanel>
                            <StackPanel Name="AudioCodecField" Style="{StaticResource Field}">
                                <TextBlock Text="Audio" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="AudioCodecCombo"/>
                            </StackPanel>
                        </WrapPanel>
                        <TextBlock Name="OptionsNoteText" Style="{StaticResource MutedText}" Margin="2,0,0,4"/>

                        <!-- Encoder that will be used -->
                        <Border Background="{DynamicResource MainBackgroundColor}" CornerRadius="6" Padding="10,8" Margin="0,8,0,0">
                            <StackPanel Orientation="Horizontal">
                                <TextBlock FontFamily="Segoe MDL2 Assets" Text="&#xE950;" VerticalAlignment="Center" Margin="0,0,10,0" Foreground="{DynamicResource ToggleButtonOnColor}"/>
                                <TextBlock Name="EncoderText" VerticalAlignment="Center" TextWrapping="Wrap"/>
                            </StackPanel>
                        </Border>
                    </StackPanel>
                </Border>
            </StackPanel>
        </ScrollViewer>

        <!-- ===================== Start, progress, log ===================== -->
        <Border Grid.Row="2" Background="{DynamicResource SurfaceBackgroundColor}" BorderBrush="{DynamicResource BorderColor}" BorderThickness="0,1,0,0" Padding="18,10,18,10">
            <StackPanel>
                <Grid>
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>
                    <!-- Status (left) and progress details (right) on one line, the progress bar under them -->
                    <Grid Grid.Column="0" VerticalAlignment="Center" Margin="0,0,16,0">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="Auto"/>
                        </Grid.ColumnDefinitions>
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="Auto"/>
                        </Grid.RowDefinitions>
                        <TextBlock Name="StatusText" Grid.Row="0" Grid.Column="0" Text="Select a video to start." FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                        <TextBlock Name="ProgressDetailText" Grid.Row="0" Grid.Column="1" Style="{StaticResource MutedText}" TextWrapping="NoWrap" Margin="12,0,0,0" Text=" "/>
                        <ProgressBar Name="ProgressBar" Grid.Row="1" Grid.ColumnSpan="2" Style="{StaticResource RoundedProgressBar}" Minimum="0" Maximum="100" Value="0" Margin="0,8,0,0"/>
                    </Grid>
                    <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
                        <Button Name="OpenFolderButton" Margin="0,0,8,0" Visibility="Collapsed">
                            <StackPanel Orientation="Horizontal">
                                <TextBlock FontFamily="Segoe MDL2 Assets" Text="&#xE8DA;" VerticalAlignment="Center" Margin="0,0,8,0" Foreground="{DynamicResource ButtonForegroundColor}"/>
                                <TextBlock Text="Show output" VerticalAlignment="Center" Foreground="{DynamicResource ButtonForegroundColor}"/>
                            </StackPanel>
                        </Button>
                        <Button Name="CancelButton" Margin="0,0,8,0" IsEnabled="False" Height="36">
                            <StackPanel Orientation="Horizontal">
                                <TextBlock FontFamily="Segoe MDL2 Assets" Text="&#xE711;" VerticalAlignment="Center" Margin="0,0,8,0" Foreground="{DynamicResource ButtonForegroundColor}"/>
                                <TextBlock Text="Cancel" VerticalAlignment="Center" Foreground="{DynamicResource ButtonForegroundColor}"/>
                            </StackPanel>
                        </Button>
                        <Button Name="StartButton" Style="{StaticResource AccentButton}" IsEnabled="False">
                            <StackPanel Orientation="Horizontal">
                                <TextBlock FontFamily="Segoe MDL2 Assets" Text="&#xE768;" VerticalAlignment="Center" Margin="0,0,8,0" Foreground="{DynamicResource AccentForegroundColor}"/>
                                <TextBlock Text="Start" VerticalAlignment="Center" Foreground="{DynamicResource AccentForegroundColor}"/>
                            </StackPanel>
                        </Button>
                    </StackPanel>
                </Grid>
                <ToggleButton Name="LogToggle" Style="{StaticResource ExpanderToggle}" Content="Log (ffmpeg commands and output)" HorizontalAlignment="Left" Margin="0,6,0,0"/>
                <TextBox Name="LogBox" Height="120" Margin="0,8,0,0" IsReadOnly="True" TextWrapping="NoWrap"
                         VerticalContentAlignment="Top" Padding="8,6" FontFamily="Consolas" FontSize="12"
                         VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"
                         Visibility="{Binding IsChecked, ElementName=LogToggle, Converter={StaticResource BoolToVisibility}}"/>
            </StackPanel>
        </Border>
    </Grid>
</Window>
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
        FpsIndex           = 0
        LosslessFpsIndex   = 0
        AudioIncludeIndex  = 0
        AudioCodec         = "aac-up-to-320"
        Job                = $null
        PendingRequest     = $null
        LastOutputFilename = ""
        Updating           = $false
    }
    $script:sync = [hashtable]::Synchronized(@{
        LogQueue        = New-Object System.Collections.Concurrent.ConcurrentQueue[string]
        FfmpegPath      = (Get-Command ffmpeg).Source
        CancelRequested = $false
        Result          = $null
    })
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
    Set-ComboItems -combo $ui.VfrTypeCombo -texts ($VFR_TYPE_CHOICES | ForEach-Object { $_.Text }) -selectedIndex $vfrTypeIndex

    # Restore the remembered choices
    $choices = $settings.Choices
    if ($choices) {
        if ($choices.Mode -in $MODES.Keys) { $app.Mode = $choices.Mode }
        if ($choices.FpsIndex -ge 0) { $app.FpsIndex = [int]$choices.FpsIndex }
        if ($choices.LosslessFpsIndex -ge 0) { $app.LosslessFpsIndex = [int]$choices.LosslessFpsIndex }
        if ($choices.AudioIncludeIndex -ge 0) { $app.AudioIncludeIndex = [int]$choices.AudioIncludeIndex }
        if ($choices.AudioCodec) { $app.AudioCodec = [string]$choices.AudioCodec }
        if ($choices.CustomCrf) { $ui.CustomCrfBox.Text = [string]$choices.CustomCrf }
        if ($choices.OutputFolder -and (Test-Path -LiteralPath $choices.OutputFolder -PathType Container)) { $app.CustomOutputFolder = [string]$choices.OutputFolder }
        Set-ComboItems -combo $ui.QualityCombo -texts ($QUALITY_CHOICES | ForEach-Object { $_.Text }) -selectedIndex ([int]$choices.QualityIndex)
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
                 "Output is tuned 8-bit HEVC (10-bit only when an HDR video is kept as HDR, or for Lossless of a 10-bit video).`n" +
                 "Same options and ffmpeg commands as ReduceVideoQuality.ps1.`n`n" +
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
    $window.Add_PreviewDrop({
        param($sender, $e)
        $files = $e.Data.GetData([System.Windows.DataFormats]::FileDrop)
        if ($files) {
            $e.Handled = $true
            Set-InputVideo -path $files[0]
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
    $ui.QualityCombo.Add_SelectionChanged({ Update-OptionsUi })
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
            $choices = $AUDIO_CODEC_CHOICES
            if ($app.Mode -eq "Reduce") { $choices = $AUDIO_CODEC_CHOICES_WITH_UNTOUCHED }
            $app.AudioCodec = $choices[$app.Ui.AudioCodecCombo.SelectedIndex].Codec
        }
    })

    # --- Start, Cancel, Show output ---
    $ui.StartButton.Add_Click({ Start-Transcode })
    $ui.CancelButton.Add_Click({ Stop-Transcode })
    $ui.OpenFolderButton.Add_Click({
        if ($app.LastOutputFilename -and (Test-Path -LiteralPath $app.LastOutputFilename)) {
            Start-Process explorer.exe -ArgumentList "/select,`"$($app.LastOutputFilename)`""
        }
    })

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
        Save-AppSettings
    })

    [void]$window.ShowDialog()
}
#endregion


#region ===== Start: terminal checks (same as ReduceVideoQuality.ps1), then the window =====
function Start-HevcTranscoderApp {
    Write-Host "WELCOME TO HEVC Transcoder output is tuned 8-bit HEVC."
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

    # Ensure TLS 1.2
    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor 3072

    # Install Chocolatey if not already installed
    if (-not (Get-Command choco -ErrorAction SilentlyContinue)) {
        Write-Host "Installing Chocolatey..."
        iex ((New-Object System.Net.WebClient).DownloadString('https://community.chocolatey.org/install.ps1'))
    }

    # Install ffmpeg-full if not already installed
    if (-not (Get-Command ffmpeg -ErrorAction SilentlyContinue)) {
        Write-Host "Installing FFmpeg..."
        choco install ffmpeg-full -y
        # Read PATH again, so the just installed ffmpeg is found in this window
        $env:Path = [Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [Environment]::GetEnvironmentVariable("Path", "User")
    }

    # Update FFmpeg only if it is older than $REQUIRED_FFMPEG_VER (choco errors silenced, e.g. when not running as administrator)
    $requiredVersion = ConvertTo-FullVersion -versionText $REQUIRED_FFMPEG_VER
    $installedVersionText = Get-FfmpegVersionText
    $installedVersion = ConvertTo-FullVersion -versionText $installedVersionText
    if (-not $installedVersionText) {
        # ffmpeg cannot be run in this window (e.g. just installed above), so there is nothing to compare
    } elseif (-not $installedVersion) {
        Write-Host "FFmpeg version `"$installedVersionText`" cannot be compared with $REQUIRED_FFMPEG_VER, FFmpeg is not updated."
    } elseif ($installedVersion -lt $requiredVersion) {
        Write-Host "FFmpeg $installedVersionText is older than $REQUIRED_FFMPEG_VER, updating FFmpeg..."
        try { choco upgrade ffmpeg-full -y *> $null } catch {}
        $installedVersionText = Get-FfmpegVersionText
        $installedVersion = ConvertTo-FullVersion -versionText $installedVersionText
        if ((-not $installedVersion) -or ($installedVersion -lt $requiredVersion)) {
            Write-Host "FFmpeg is still $installedVersionText, the update did not work (it may need administrator rights, or Chocolatey does not have FFmpeg $REQUIRED_FFMPEG_VER yet)."
        }
    }

    # Unblock the FFmpeg binaries (errors silenced)
    try { Get-ChildItem "C:\ProgramData\chocolatey\lib\ffmpeg-full\tools\ffmpeg\bin" -ErrorAction SilentlyContinue | Unblock-File -ErrorAction SilentlyContinue } catch {}

    if (-not (Get-Command ffmpeg -ErrorAction SilentlyContinue)) {
        Write-Host "FFmpeg could not be found. Please close this window, open a new PowerShell and run the script again."
        return
    }

    # Detect the Intel GPU once at startup
    $gpu = Get-IntelGpu

    Write-Host "Opening the window... (this terminal shows messages while the window is open)"
    Show-TranscoderWindow -gpu $gpu
    Write-Host "Bye!"
}

Start-HevcTranscoderApp
#endregion
