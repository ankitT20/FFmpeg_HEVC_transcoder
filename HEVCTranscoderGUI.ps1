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

# Installs Chocolatey and FFmpeg if needed, updates FFmpeg if it is older than $REQUIRED_FFMPEG_VER, unblocks the FFmpeg files
# (also used by HEVCTranscoderGUI.ps1 and Merger.ps1, copied there by src\Build.ps1)
function Install-OrUpdateFfmpeg {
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

# Number of channels of the first audio track (0 if there is none), e.g. 1 = mono, 2 = stereo, 6 = 5.1
function Get-AudioChannelCount {
    param (
        [string]$filename
    )
    $channels = ffprobe -v error -select_streams a:0 -show_entries stream=channels -of csv=p=0 "$filename" | Select-Object -First 1
    $count = 0
    [void][int]::TryParse([string]$channels, [ref]$count)
    return $count
}

# The "Audio" list: one fixed list, the same texts in the same order in every mode, in the window and in Merger.ps1,
# so every choice is always at the same place. Choices that do not fit the answers to "Use mono?" and "Type of audio?"
# are shown disabled (grey), never removed (Get-AudioChoiceRules).
#   Key     = the value the scripts pass around and the window saves in its settings
#   Codec   = "copy" (not re-encoded), "aac" or "libopus" (FFmpeg encoders)
#   Kbps    = the bitrate; 0 = the original bitrate, but at most MaxKbps
function Get-AudioChoiceList {
    return @(
        @{ Key = "untouched";     Text = "Untouched (original audio, not re-encoded)"; Codec = "copy";    Kbps = 0;   MaxKbps = 0 },
        @{ Key = "aac-up-to-320"; Text = "AAC, original bitrate up to 320k";           Codec = "aac";     Kbps = 0;   MaxKbps = 320 },
        @{ Key = "aac-up-to-160"; Text = "AAC, original bitrate up to 160k";           Codec = "aac";     Kbps = 0;   MaxKbps = 160 },
        @{ Key = "aac-128";       Text = "AAC 128k";                                   Codec = "aac";     Kbps = 128; MaxKbps = 0 },
        @{ Key = "aac-96";        Text = "AAC 96k";                                    Codec = "aac";     Kbps = 96;  MaxKbps = 0 },
        @{ Key = "aac-64";        Text = "AAC 64k";                                    Codec = "aac";     Kbps = 64;  MaxKbps = 0 },
        @{ Key = "opus-128";      Text = "Opus 128k";                                  Codec = "libopus"; Kbps = 128; MaxKbps = 0 },
        @{ Key = "opus-96";       Text = "Opus 96k";                                   Codec = "libopus"; Kbps = 96;  MaxKbps = 0 },
        @{ Key = "opus-64";       Text = "Opus 64k";                                   Codec = "libopus"; Kbps = 64;  MaxKbps = 0 },
        @{ Key = "opus-40";       Text = "Opus 40k";                                   Codec = "libopus"; Kbps = 40;  MaxKbps = 0 },
        @{ Key = "opus-32";       Text = "Opus 32k";                                   Codec = "libopus"; Kbps = 32;  MaxKbps = 0 },
        @{ Key = "opus-24";       Text = "Opus 24k";                                   Codec = "libopus"; Kbps = 24;  MaxKbps = 0 }
    )
}

# Texts of "Type of audio?" (index 0 = mixed or music, 1 = human voice) and of "Use mono?" (index 0 = yes, 1 = no)
function Get-AudioTypeTexts {
    return @("Mixed or music (movies, songs, most videos) (recommended)", "Human voice only (lectures, talks, podcasts, calls)")
}

function Get-MonoTexts {
    return @("Yes, mono (recommended)", "No, keep stereo")
}

# The choices of the Audio list that fit the answers, and the recommended one (the default)
#   Mixed or music, stereo: Untouched, AAC up to 320k, AAC 128k, Opus 128k, Opus 96k (recommended)
#   Mixed or music, mono:   AAC up to 160k, AAC 128k, Opus 128k, Opus 96k, Opus 64k (recommended)
#   Human voice, stereo:    Untouched, AAC up to 320k, AAC 128k, AAC 96k, Opus 40k (recommended), Opus 32k
#   Human voice, mono:      AAC 96k, AAC 64k, Opus 32k (recommended), Opus 24k
# The voice bitrates are generous on purpose: a lecture or talk is kept for its content, so every word must stay clear.
# Mono has one channel instead of two, so the mono lists need less bitrate for the same quality.
# allowUntouched = $false where the audio must be re-encoded anyway (speed-up, merge)
# Returns Enabled (the keys that can be chosen) and Recommended (a key)
function Get-AudioChoiceRules {
    param (
        [bool]$mono,
        [bool]$voice,
        [bool]$allowUntouched
    )
    if ($voice -and $mono) {
        $rules = @{ Enabled = @("aac-96", "aac-64", "opus-32", "opus-24"); Recommended = "opus-32" }
    } elseif ($voice) {
        $rules = @{ Enabled = @("untouched", "aac-up-to-320", "aac-128", "aac-96", "opus-40", "opus-32"); Recommended = "opus-40" }
    } elseif ($mono) {
        $rules = @{ Enabled = @("aac-up-to-160", "aac-128", "opus-128", "opus-96", "opus-64"); Recommended = "opus-64" }
    } else {
        $rules = @{ Enabled = @("untouched", "aac-up-to-320", "aac-128", "opus-128", "opus-96"); Recommended = "opus-96" }
    }
    if (-not $allowUntouched) {
        $rules.Enabled = @($rules.Enabled | Where-Object { $_ -ne "untouched" })
    }
    return $rules
}

# ffmpeg audio options for a choice of the Audio list (Get-AudioChoiceList)
#   mono         = $true: the audio is mixed down to 1 channel, (L+R)/2
#   channels     = channels of the source audio (0 = read them with ffprobe); more than 2 (5.1, 7.1) are mixed down to stereo
#                  when the audio is re-encoded, Untouched keeps them
#   originalKbps = the bitrate for "original bitrate up to ..." (Merger.ps1: the highest of the videos), -1 = read it from the file
#   Untouched only for audio that MP4 can hold and that plays on most devices in MP4 (aac, mp3, ac3, eac3, opus);
#   other audio (e.g. wmav2 cannot go into MP4, flac/pcm/vorbis do not play on many devices in MP4) gets AAC up to 320k
# The mix-down is "aresample=ochl=<layout>:rematrix_maxval=1" (FFmpeg resampler options). "-ac 1" or "-ac 2" alone keeps the
# full mix gain for encoders that take float samples, like aac: in tests stereo to mono came out 3 dB louder and 5.1 to stereo
# 7.7 dB louder, so loud parts would clip. rematrix_maxval=1 scales the mix so it cannot clip (stereo to mono = (L+R)/2).
# Returns Args (e.g. -c:a libopus -b:a 64k -af "aresample=ochl=mono:rematrix_maxval=1"), Note (text for the user, or "")
# and Kbps (the bitrate, 0 for Untouched)
function Get-AudioArgs {
    param (
        [string]$filename,
        [string]$choiceKey,
        [bool]$mono,
        [int]$channels = 0,
        [int]$originalKbps = -1
    )
    $choiceList = Get-AudioChoiceList
    $choice = $choiceList | Where-Object { $_.Key -eq $choiceKey } | Select-Object -First 1
    $untouchedNote = ""
    if ($choice.Codec -eq "copy") {
        $audioCodec = Get-AudioCodecName -filename $filename
        if ($audioCodec -in @("aac", "mp3", "ac3", "eac3", "opus")) {
            return @{ Args = "-c:a copy"; Note = ""; Kbps = 0 }
        }
        $untouchedNote = "Untouched audio is not possible: the original audio is $audioCodec, which cannot be copied into MP4 or does not play on many devices in MP4."
        $choice = $choiceList | Where-Object { $_.Key -eq "aac-up-to-320" }
    }
    $note = ""
    $kbps = $choice.Kbps
    if ($kbps -eq 0) {
        if ($originalKbps -lt 0) {
            $originalKbps = Get-AudioBitrateKbps -filename $filename
        }
        if ($originalKbps -eq 0) {
            $kbps = $choice.MaxKbps
            $note = "Original audio bitrate could not be read, using AAC ${kbps}k."
        } else {
            $kbps = [math]::Min($originalKbps, $choice.MaxKbps)
        }
    }
    if ($untouchedNote) {
        $note = "$untouchedNote Using AAC ${kbps}k instead."
    }
    $audioArgs = "-c:a $($choice.Codec) -b:a ${kbps}k"
    if ($channels -le 0) {
        $channels = Get-AudioChannelCount -filename $filename
    }
    if ($mono -and $channels -ne 1) {
        $audioArgs += " -af ""aresample=ochl=mono:rematrix_maxval=1"""
    } elseif ($channels -gt 2) {
        $audioArgs += " -af ""aresample=ochl=stereo:rematrix_maxval=1"""
    }
    return @{ Args = $audioArgs; Note = $note; Kbps = $kbps }
}

# Audio of the 2-pass encodes to a size (the 180MB of WhatsApp and All in one, Target size of Merger.ps1): not asked,
# Opus 64k mono if left and right are the same (or the audio is mono already), otherwise Opus 96k stereo.
# Opus keeps the same quality as AAC with fewer bits, so more of the size is left for the video.
# Returns Args, Note and Kbps (the size math subtracts Kbps from the total bitrate)
function Get-SizeTargetAudio {
    param (
        [string]$filename,
        [bool]$mono,
        [int]$channels = 0
    )
    if ($mono) {
        $audio = Get-AudioArgs -filename $filename -choiceKey "opus-64" -mono $true -channels $channels
        $audio.Note = "Audio: Opus 64k mono (left and right are the same), the size math subtracts 64 kbit/s."
    } else {
        $audio = Get-AudioArgs -filename $filename -choiceKey "opus-96" -mono $false -channels $channels
        $audio.Note = "Audio: Opus 96k stereo, the size math subtracts 96 kbit/s."
    }
    return $audio
}

# Can the audio alone bring a video of 180MB or more under 180MB (the WhatsApp limit)? Then the video is copied, not encoded.
# Returns 96 or 64 = the Opus bitrate (the highest that fits), 0 = it fits without audio (withAudio = $false), -1 = the video must be encoded
#   Only for video that phones play from MP4 as it is: 8-bit H.264, HEVC and AV1 (also 10-bit), all 4:2:0.
#   Size = the file without its audio + the new audio with 5% reserve (Opus bitrates are an average, and MP4 needs some bytes)
function Get-AudioOnlyKbps {
    param (
        [long]$sizeBytes,
        [double]$seconds,
        [string]$videoCodec,
        [string]$pixelFormat,
        [int]$audioKbps,
        [bool]$withAudio
    )
    $playable = "$videoCodec $pixelFormat" -in @("h264 yuv420p", "h264 yuvj420p", "hevc yuv420p", "hevc yuvj420p", "hevc yuv420p10le", "av1 yuv420p", "av1 yuv420p10le")
    if ($sizeBytes -lt 180MB -or -not $playable -or $audioKbps -le 0) {
        return -1
    }
    $restBytes = $sizeBytes - $audioKbps * 125 * $seconds
    $choices = @(0)
    if ($withAudio) {
        $choices = @(96, 64)
    }
    foreach ($kbps in $choices) {
        if ($restBytes + $kbps * 1.05 * 125 * $seconds -lt 180MB) {
            return $kbps
        }
    }
    return -1
}

# The message for a result of Get-AudioOnlyKbps
function Get-AudioOnlyText {
    param (
        [int]$kbps,
        [bool]$mono
    )
    if ($kbps -eq 0) {
        $way = "Leaving out the audio"
    } elseif ($mono) {
        $way = "Re-encoding only the audio (Opus 64k mono)"
    } else {
        $way = "Re-encoding only the audio (Opus $($kbps)k)"
    }
    return "$way gets this video under 180MB. No video transcode is needed: the video is copied and keeps its quality, so there are no video options."
}

# Copies the video, encodes only the audio
function Get-AudioOnlyCommand {
    param (
        [string]$filename,
        [string]$outputFilename,
        [string]$videoCodec,
        [string]$audioArgs
    )
    $tagArgs = ""
    if ($videoCodec -eq "hevc") {
        $tagArgs = "-tag:v hvc1 "
    }
    return "ffmpeg -i `"$filename`" -c:v copy $audioArgs $($tagArgs)-movflags +faststart `"$outputFilename`""
}

# The warning for WhatsApp Normal if the video is under 180MB already, "" if it is not
function Get-Under180Text {
    param (
        [long]$sizeBytes
    )
    if ($sizeBytes -ge 180MB) {
        return ""
    }
    return "Warning: The selected file is less than 180MB, try uploading it directly. Encoding it again is a waste of time, unless WhatsApp does not accept its format."
}

# Left/right check of one file: how alike the left and right channels are, as one number for the whole audio track.
#   correlation = (M^2 - S^2) / (M^2 + S^2), with M = mid = (L+R)/2 and S = side = (L-R)/2, from the RMS levels of the whole
#   track (pan makes mid and side, astats measures them). 1 = left and right are the same, 0 = not related, -1 = opposite.
#   Above 0.99 the side is more than 23 dB below the mid, so a mono mix keeps more than 99.5% of the sound energy.
#   More than 2 channels (5.1, 7.1) are checked on the same stereo mix-down the encode makes.
#   state = synchronized hashtable shared with the window or the text mode: FfmpegPath; Cancel (stop); ProcessId (to stop
#   ffmpeg); DoneSeconds and TotalSeconds (progress)
# Returns Channels (0 = no audio track) and Correlation ($null if not measured: no audio, 1 channel, cancelled or failed)
function Get-StereoCorrelation {
    param (
        [string]$filename,
        [hashtable]$state
    )
    $result = @{ Channels = 0; Correlation = $null }
    $duration = 0.0
    foreach ($line in (ffprobe -v error -select_streams a:0 -show_entries stream=channels:format=duration -of default=noprint_wrappers=1 "$filename")) {
        if ($line -match "^channels=(\d+)") {
            $result.Channels = [int]$matches[1]
        } elseif ($line -match "^duration=([\d.]+)") {
            $duration = [double]$matches[1]
        }
    }
    if ($result.Channels -lt 2 -or $state.Cancel) {
        return $result
    }
    $filter = "pan=stereo|c0=0.5*c0+0.5*c1|c1=0.5*c0-0.5*c1,astats=measure_perchannel=RMS_level:measure_overall=none"
    if ($result.Channels -gt 2) {
        $filter = "aresample=ochl=stereo:rematrix_maxval=1,$filter"
    }
    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $state.FfmpegPath
    $startInfo.Arguments = "-hide_banner -nostats -nostdin -progress pipe:1 -i ""$filename"" -map 0:a:0 -af ""$filter"" -f null -"
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $state.TotalSeconds = $duration
    $state.DoneSeconds = 0.0
    $process = [System.Diagnostics.Process]::Start($startInfo)
    $state.ProcessId = $process.Id
    # astats writes its result to standard error at the end, read in the background; the progress lines come on standard output
    $errorOutput = $process.StandardError.ReadToEndAsync()
    while ($null -ne ($line = $process.StandardOutput.ReadLine())) {
        if ($line -match "^out_time_us=(\d+)") {
            $state.DoneSeconds = [double]$matches[1] / 1000000
        }
    }
    $process.WaitForExit()
    $state.ProcessId = 0
    if ($state.Cancel -or $process.ExitCode -ne 0) {
        return $result
    }
    # Channel 1 = mid, channel 2 = side; "-inf" = silent
    $levels = @([regex]::Matches($errorOutput.Result, "RMS level dB: (\S+)") | ForEach-Object { $_.Groups[1].Value })
    if ($levels.Count -lt 2) {
        return $result
    }
    if ($levels[1] -eq "-inf") {
        $result.Correlation = 1.0
    } elseif ($levels[0] -eq "-inf") {
        $result.Correlation = -1.0
    } else {
        $sideToMid = [math]::Pow(10, ([double]$levels[1] - [double]$levels[0]) / 10)
        $result.Correlation = (1 - $sideToMid) / (1 + $sideToMid)
    }
    return $result
}

# Left/right check of one video, or of all videos of a merge (only videos with audio), with these rules:
#   1. If more than 1% of the videos have a correlation of 0.99 or less, keep stereo (1 video: if it has 0.99 or less).
#      The check stops at the video that breaks this rule, so no time is spent on the rest.
#   2. Otherwise the average correlation must be above 0.98.
#   A video with 1 channel counts as 1 (it is mono already). A video that could not be measured counts as 0.99 or less.
# The result goes into $state: SameLeftRight ($true: ask "Use mono?"), AllMono ($true: every video is mono already),
# Text (for the user), Channels (of the first video), and Done = $true at the end
function Invoke-MonoCheck {
    param (
        [string[]]$filenames,
        [hashtable]$state
    )
    try {
        $allowedBelow = [math]::Floor($filenames.Count * 0.01)
        $below = 0
        $monoCount = 0
        $sum = 0.0
        $measured = 0
        for ($i = 0; $i -lt $filenames.Count; $i++) {
            $state.FileNumber = $i + 1
            $check = Get-StereoCorrelation -filename $filenames[$i] -state $state
            if ($state.Cancel) {
                $state.Text = "Left/right check cancelled."
                return
            }
            if ($i -eq 0) {
                $state.Channels = $check.Channels
            }
            $correlation = $check.Correlation
            if ($check.Channels -eq 1) {
                $correlation = 1.0
                $monoCount++
            }
            if ($null -eq $correlation -or $correlation -le 0.99) {
                $below++
            }
            if ($null -ne $correlation) {
                $sum += $correlation
                $measured++
            }
            if ($below -gt $allowedBelow) {
                if ($filenames.Count -eq 1 -and $null -ne $correlation) {
                    $state.Text = "Left and right are different (correlation {0:N4}), the audio stays stereo." -f $correlation
                } elseif ($filenames.Count -eq 1) {
                    $state.Text = "The left/right check did not work, the audio stays stereo."
                } else {
                    $state.Text = "Left and right are different in $below of the first $($i + 1) videos (more than 1% of $($filenames.Count)), the audio stays stereo."
                }
                return
            }
        }
        if ($monoCount -eq $filenames.Count) {
            $state.AllMono = $true
            $state.Text = "The audio is mono already (1 channel), the mono choices are used."
            return
        }
        $average = $sum / [math]::Max(1, $measured)
        if ($filenames.Count -eq 1) {
            $state.SameLeftRight = $true
            $state.Text = "Left and right are the same (correlation {0:N4}): a mono mix keeps more than 99.5% of the sound." -f $average
        } elseif ($average -gt 0.98) {
            $state.SameLeftRight = $true
            $state.Text = "Left and right are the same in {0} videos (average correlation {1:N4})." -f $filenames.Count, $average
        } else {
            $state.Text = "The average left/right correlation of the videos is {0:N4} (0.98 or less), the audio stays stereo." -f $average
        }
    } catch {
        $state.Text = "The left/right check did not work ($($_.Exception.Message)), the audio stays stereo."
    } finally {
        $state.Done = $true
    }
}

# Starts the left/right check (Invoke-MonoCheck) in the background, in its own runspace, as soon as the input is chosen,
# so the other questions can be answered meanwhile. Returns the check: State (see Invoke-MonoCheck), PowerShell, Runspace, Handle
function Start-MonoCheck {
    param (
        [string[]]$filenames
    )
    $state = [hashtable]::Synchronized(@{
        Done = $false; Cancel = $false; ProcessId = 0; FfmpegPath = (Get-Command ffmpeg).Source
        FileNumber = 0; FileCount = $filenames.Count; DoneSeconds = 0.0; TotalSeconds = 0.0
        SameLeftRight = $false; AllMono = $false; Channels = 0; Text = ""
    })
    $sessionState = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    foreach ($functionName in @("Get-StereoCorrelation", "Invoke-MonoCheck")) {
        $definition = (Get-Item "function:\$functionName").Definition
        $sessionState.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry $functionName, $definition))
    }
    $runspace = [runspacefactory]::CreateRunspace($sessionState)
    $runspace.Open()
    $powershell = [powershell]::Create()
    $powershell.Runspace = $runspace
    [void]$powershell.AddScript('param($filenames, $state) Invoke-MonoCheck -filenames $filenames -state $state').AddArgument($filenames).AddArgument($state)
    return @{ State = $state; PowerShell = $powershell; Runspace = $runspace; Handle = $powershell.BeginInvoke() }
}

# Stops a running left/right check (with the ffmpeg it runs) and frees its runspace; nothing happens for $null
function Stop-MonoCheck {
    param (
        $check
    )
    if (-not $check -or -not $check.PowerShell) {
        return
    }
    $check.State.Cancel = $true
    if ($check.State.ProcessId) {
        # /T also stops the real ffmpeg.exe that Chocolatey's ffmpeg.exe launcher starts
        taskkill /PID $check.State.ProcessId /T /F 2>&1 | Out-Null
    }
    try { $check.PowerShell.Stop() } catch {}
    $check.PowerShell.Dispose()
    $check.Runspace.Dispose()
    $check.PowerShell = $null
}

# Progress of a running left/right check, e.g. "45%" or "video 3 of 120, 45%"
function Get-MonoCheckProgressText {
    param (
        [hashtable]$state
    )
    $percent = 0
    if ($state.TotalSeconds -gt 0) {
        $percent = [math]::Min(100, [math]::Floor($state.DoneSeconds / $state.TotalSeconds * 100))
    }
    if ($state.FileCount -gt 1) {
        return "video $($state.FileNumber) of $($state.FileCount), $percent%"
    }
    return "$percent%"
}

# Returns $true if the Intel GPU decodes this video codec (tested): full QSV transcode.
# For other video (e.g. MPEG-4/DivX/Xvid, WMV, ProRes) "-hwaccel qsv" wrote no frames or hung in tests, so the CPU decodes it
# (without -hwaccel) and the GPU encodes it
function Test-GpuDecodesCodec {
    param (
        [string]$videoCodec
    )
    return ($videoCodec -in @("h264", "hevc", "mpeg2video", "vp9", "av1"))
}

# Input options
#   GPU: -hwaccel qsv -hwaccel_output_format qsv = decode on the GPU and keep the frames in GPU memory (full QSV transcode)
#   CPU, or cpuDecode: decode on the CPU
function Get-InputArgs {
    param (
        [bool]$useGpu,
        [string]$filename,
        [bool]$cpuDecode = $false
    )
    if ($useGpu -and -not $cpuDecode) {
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
#   $scale = @{ Gpu = "W:H"; Cpu = "W:H" }: the new size of the picture for the GPU and the CPU filters, "" = the size stays
#   CPU: 8-bit / 10-bit is done by -pix_fmt in Get-VideoEncoderArgs
#        zscale + tonemap = tone mapping HDR to SDR (BT.709 colours), "hable" curve
#   GPU with cpuDecode: the CPU filters, then format=nv12/p010, the pixel format hevc_qsv takes from normal memory
#   Tone mapping also deletes the HDR metadata (mastering display, content light level), so the SDR file is not marked as HDR
function Get-VideoFilter {
    param (
        [bool]$useGpu,
        [string]$hdrMode,
        [string]$speedUpFilter,
        [string]$fpsFilter,
        [bool]$cpuDecode = $false,
        [hashtable]$scale
    )
    $gpuFilters = $useGpu -and -not $cpuDecode
    $filters = @()
    $gpuSize = ""
    if ($gpuFilters -and $scale.Gpu) {
        $gpuSize = "w=$($scale.Gpu.Replace(':', ':h=')):"
    } elseif (-not $gpuFilters -and $scale.Cpu) {
        $filters += "scale=$($scale.Cpu)"
    }
    if ($speedUpFilter) {
        $filters += $speedUpFilter
    }
    $gpuPixelFormat = "nv12"
    if ($hdrMode -eq "keep") {
        $gpuPixelFormat = "p010"
    }
    if ($gpuFilters) {
        if ($hdrMode -eq "tonemap") {
            $filters += "vpp_qsv=${gpuSize}tonemap=1:format=nv12:out_color_matrix=bt709:out_color_primaries=bt709:out_color_transfer=bt709"
        } else {
            $filters += "vpp_qsv=${gpuSize}format=$gpuPixelFormat"
        }
    } elseif ($hdrMode -eq "tonemap") {
        $filters += "zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p"
    }
    if ($hdrMode -eq "tonemap") {
        $filters += "sidedata=mode=delete:type=MASTERING_DISPLAY_METADATA,sidedata=mode=delete:type=CONTENT_LIGHT_LEVEL"
    }
    if ($fpsFilter) {
        if ($gpuFilters) {
            $filters += "hwdownload,format=$gpuPixelFormat"
        }
        $filters += $fpsFilter
    }
    if ($useGpu -and ($cpuDecode -or $fpsFilter)) {
        $filters += "format=$gpuPixelFormat"
    }
    return ($filters -join ",")
}

# The name of the video encoder for a codec ("av1", else HEVC), on the GPU or the CPU
function Get-VideoEncoderName {
    param (
        [bool]$useGpu,
        [string]$codec
    )
    if ($codec -eq "av1") {
        if ($useGpu) { return "av1_qsv" } else { return "libsvtav1" }
    }
    if ($useGpu) { return "hevc_qsv" } else { return "libx265" }
}

# The MP4 tag option: hvc1 for HEVC (Apple devices and WhatsApp need it); ffmpeg writes AV1 with its standard tag "av01"
function Get-VideoTagArgs {
    param (
        [string]$codec
    )
    if ($codec -eq "av1") {
        return ""
    }
    return "-tag:v hvc1"
}

# Settings of SVT-AV1 (libsvtav1, AV1 on the CPU) for a video of this size and frame rate ("N/D"):
#   Preset  = 0 (slowest, smallest file) to 13 (fastest); medium = 6, slow = 4 (SVT-AV1 documentation: 4 to 6 = balance of
#             file size and time); above 21012480 pixels (8K) SVT-AV1 stops with preset 4, so slow = 5 there
#   Params  = tune=0: tuned for visual quality (the default tune=1 is tuned for the PSNR measure)
#             keyint=5s: a keyframe every 5 seconds (without it one every 5 to 16 seconds, so seeking is slow)
#   FpsArgs = SVT-AV1 stops above 240 fps (slow motion; browser recordings, their uneven frame times count as 1000 fps):
#             quality (CRF): the encoder is told 240 fps in Params, every frame keeps its time
#             2-pass: -fpsmax 240, because a wrong frame rate would miss the target size (not possible with -fps_mode vfr)
function Get-SvtAv1Settings {
    param (
        [long]$width,
        [long]$height,
        [string]$frameRate,
        [string]$preset,
        [hashtable]$fps,
        [bool]$twoPass
    )
    $settings = @{ Preset = 6; Params = "tune=0:keyint=5s"; FpsArgs = "" }
    if ($preset -eq "slow") {
        $settings.Preset = 4
        if ($width * $height -gt 21012480) {
            $settings.Preset = 5
        }
    }
    # The other FPS choices already make 60 fps or less
    $sourceFrameRate = ($fps.Args -eq "") -or ($fps.Filter -like "mpdecimate*")
    if ($sourceFrameRate -and $frameRate -match "^(\d+)/(\d+)$" -and [long]$matches[1] -gt 240 * [long]$matches[2]) {
        if ($twoPass -and $fps.Args -eq "") {
            $settings.FpsArgs = "-fpsmax 240"
        } else {
            $settings.Params += ":fps-num=240:fps-denom=1"
        }
    }
    return $settings
}

# Video encoder options, same quality and preset on GPU and CPU
#   GPU: hevc_qsv, -global_quality = CRF + 1 (the two scales are not equal), at most 51
#   ":v" = for the video encoder only: without it libopus gets it too and stops ("Quality-based encoding not supported")
#        "slow" is sent as -preset veryslow: on Intel GPUs hevc_qsv runs "slow" exactly like "medium" (TargetUsage 4,
#        same output), "veryslow" (TargetUsage 1) is the slower level that really compresses better
#        -profile:v main10 when HDR is kept (10-bit)
#        -bf 0 (no B-frames) when the output is VFR: with B-frames hevc_qsv writes decode timestamps for a constant
#        frame rate, with uneven frame gaps they go backwards and ffmpeg moves frames to other times
#        ("Non-monotonic DTS"); without B-frames every frame keeps its exact timestamp
#   CPU: libx265, -pix_fmt from Get-CpuPixelFormat (8-bit, or 10-bit when HDR is kept)
#   codec "av1": av1_qsv with the same options (no profile, it follows the pixel format), or libsvtav1 with
#   svt = Get-SvtAv1Settings; CRF 0 to 63 on the CPU
function Get-VideoEncoderArgs {
    param (
        [bool]$useGpu,
        [string]$hdrMode,
        [int]$crf,
        [string]$preset,
        [bool]$vfr,
        [string]$codec = "hevc",
        [hashtable]$svt
    )
    $encoder = Get-VideoEncoderName -useGpu $useGpu -codec $codec
    if ($useGpu) {
        $globalQuality = [math]::Min($crf + 1, 51)
        if ($preset -eq "slow") {
            $gpuPreset = "veryslow"
        } else {
            $gpuPreset = $preset
        }
        $gpuArgs = "-vcodec $encoder -global_quality:v $globalQuality -preset $gpuPreset"
        if ($hdrMode -eq "keep" -and $codec -ne "av1") {
            $gpuArgs = "-vcodec $encoder -profile:v main10 -global_quality:v $globalQuality -preset $gpuPreset"
        }
        if ($vfr) {
            $gpuArgs += " -bf 0"
        }
        return $gpuArgs
    }
    $pixelFormat = Get-CpuPixelFormat -hdrMode $hdrMode
    if ($codec -eq "av1") {
        return "-vcodec $encoder -crf $crf -preset $($svt.Preset) -pix_fmt $pixelFormat -svtav1-params $($svt.Params)"
    }
    return "-vcodec $encoder -crf $crf -preset $preset -pix_fmt $pixelFormat"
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
        [string]$audioArgs,
        [bool]$cpuDecode = $false,
        [string]$codec = "hevc",
        [hashtable]$svt,
        [hashtable]$scale
    )
    $inputArgs = Get-InputArgs -useGpu $useGpu -filename $filename -cpuDecode $cpuDecode
    $videoFilter = Get-VideoFilter -useGpu $useGpu -hdrMode $hdrMode -speedUpFilter "" -fpsFilter $fps.Filter -cpuDecode $cpuDecode -scale $scale
    $encoderArgs = Get-VideoEncoderArgs -useGpu $useGpu -hdrMode $hdrMode -crf $crf -preset $preset -vfr ($fps.Args -eq "-fps_mode vfr") -codec $codec -svt $svt
    $tagArgs = Get-VideoTagArgs -codec $codec

    if ($videoFilter) {
        $filterArgs = "-vf `"$videoFilter`""
    } else {
        $filterArgs = ""
    }
    return "ffmpeg $inputArgs $filterArgs $encoderArgs $($fps.Args) $audioArgs $tagArgs -movflags +faststart `"$outputFilename`""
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
# aresample=first_pts=0: audio that starts later than the video gets silence in front, because atempo speeds up the silence
# but not a late start time (without it, sound that starts at 1 s would still start at 1 s in a 2x video, not at 0.5 s)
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
    return ((@("aresample=first_pts=0", "atempo=$remainingRatio") + $filters) -join ",")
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
        [string]$audioArgs,
        [bool]$cpuDecode = $false,
        [string]$codec = "hevc",
        [hashtable]$svt,
        [hashtable]$scale
    )
    # setpts=PTS/ratio = new timestamps of the faster video, exact for every ratio
    # (a rounded multiplier like setpts=0.333*PTS for 3x makes the video 0.1% shorter than the audio, 1.2 s for a 1-hour input)
    $speedUpFilter = "setpts=PTS/$ratio"
    $audioFilter = Get-AtempoFilter -ratio $ratio

    $inputArgs = Get-InputArgs -useGpu $useGpu -filename $filename -cpuDecode $cpuDecode
    # The "VFR cap to N" filter goes after setpts, so it caps the frame rate of the sped-up video
    $videoFilter = Get-VideoFilter -useGpu $useGpu -hdrMode $hdrMode -speedUpFilter $speedUpFilter -fpsFilter $fps.Filter -cpuDecode $cpuDecode -scale $scale
    $encoderArgs = Get-VideoEncoderArgs -useGpu $useGpu -hdrMode $hdrMode -crf $crf -preset $preset -vfr ($fps.Args -eq "-fps_mode vfr") -codec $codec -svt $svt
    $tagArgs = Get-VideoTagArgs -codec $codec

    if ($audioArgs -ne "-an") {
        # An output stream made by -filter_complex cannot also have -af, so the audio mix-down of $audioArgs goes after atempo
        if ($audioArgs -match ' -af "([^"]+)"') {
            $audioFilter += ",$($matches[1])"
            $audioArgs = $audioArgs.Replace($matches[0], "")
        }
        $command = "ffmpeg $inputArgs -filter_complex `"[0:v]$videoFilter[v];[0:a]$audioFilter[a]`" -map `"[v]`" -map `"[a]`" $encoderArgs $($fps.Args) $audioArgs $tagArgs -movflags +faststart `"$outputFilename`""
    } else {
        $command = "ffmpeg $inputArgs -filter:v `"$videoFilter`" $encoderArgs $($fps.Args) -an $tagArgs -movflags +faststart `"$outputFilename`""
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
# Sort key for human order: numbers are compared as numbers ("2. Intro" before "10. Outro"), letters without case.
# Every number in the name is padded with zeros to 20 digits, e.g. "10. Outro" -> "00000000000000000010. outro"
function Get-HumanSortKey {
    param (
        [string]$name
    )
    return [regex]::Replace($name.ToLowerInvariant(), "\d+", { param($number) $number.Value.PadLeft(20, "0") })
}

# Returns the video files of a folder and of all its subfolders, in human order (Get-HumanSortKey).
# Files and subfolders of a folder are sorted together by name, so "1. Intro.mp4", "2. Basics\", "3. Outro.mp4" stay in this order.
# Hidden files and folders are skipped (Get-ChildItem without -Force), folder links (junctions, symbolic links) are not followed.
function Get-LibraryVideoFiles {
    param (
        [string]$folder
    )
    $videoExtensions = @(".mp4", ".mkv", ".mov", ".m4v", ".webm", ".avi", ".wmv", ".flv", ".ts", ".m2ts", ".mts", ".mpg", ".mpeg")
    $videoFiles = @()
    $items = Get-ChildItem -LiteralPath $folder | Sort-Object { Get-HumanSortKey -name $_.Name }, Name
    foreach ($item in $items) {
        if ($item.PSIsContainer) {
            if (-not ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) {
                $videoFiles += Get-LibraryVideoFiles -folder $item.FullName
            }
        } elseif ($videoExtensions -contains $item.Extension.ToLowerInvariant()) {
            $videoFiles += $item.FullName
        }
    }
    return $videoFiles
}

# Reads what the merge needs to know about one video with one ffprobe call. Returns $null if ffprobe finds no video
# stream or no duration. The values:
#   Duration          = duration in seconds as [decimal] (exact: ffprobe gives it in microseconds)
#   VideoStreamIndex  = the first video stream that is not a cover picture (attached_pic), for -map 0:<index>
#   Width, Height     = the size shown: swapped for a video rotated by 90 or 270 degrees (ffmpeg turns it upright)
#   Rotated           = $true if the video has a rotation
#   PixelAspect       = sample_aspect_ratio, "1:1" = square pixels
#   FrameRate         = r_frame_rate, e.g. "30/1" or "30000/1001"
#   HdrType           = "HDR10 (PQ)", "HLG" or "" (same rule as Get-HdrType)
#   HasAudio, SampleRate, AudioBitrateKbps (0 if ffprobe cannot read it, e.g. some MKV/WebM files)
#   SubtitleTracks    = text subtitle tracks in the video: Number (for -map 0:s:<Number>), Codec, Language ("und" if not set)
#                       (picture subtitles like PGS or VobSub cannot be turned into text, they are not listed)
function Get-MergeVideoInfo {
    param (
        [string]$filename
    )
    $entries = "format=duration:stream=index,codec_type,codec_name,width,height,sample_aspect_ratio,r_frame_rate,pix_fmt,color_transfer,sample_rate,bit_rate:stream_disposition=attached_pic:stream_tags=language:stream_side_data=rotation"
    $json = ffprobe -v error -show_entries $entries -of json "$filename" | Out-String
    try {
        $probe = $json | ConvertFrom-Json
    } catch {
        return $null
    }
    $video = $probe.streams | Where-Object { $_.codec_type -eq "video" -and $_.disposition.attached_pic -ne 1 } | Select-Object -First 1
    $duration = [decimal]0
    $durationRead = [decimal]::TryParse([string]$probe.format.duration, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$duration)
    if ((-not $video) -or (-not $durationRead) -or $duration -le 0) {
        return $null
    }

    $rotation = 0
    foreach ($sideData in $video.side_data_list) {
        if ($null -ne $sideData.rotation) {
            $rotation = [int]$sideData.rotation
        }
    }
    $width = [int]$video.width
    $height = [int]$video.height
    if ([math]::Abs($rotation) % 180 -eq 90) {
        $width = [int]$video.height
        $height = [int]$video.width
    }

    $hdrType = ""
    if ($video.color_transfer -eq "smpte2084") {
        $hdrType = "HDR10 (PQ)"
    } elseif ($video.color_transfer -eq "arib-std-b67") {
        $hdrType = "HLG"
    }

    $audio = $probe.streams | Where-Object { $_.codec_type -eq "audio" } | Select-Object -First 1
    $audioBitrateKbps = 0
    $bitsPerSecond = 0
    if ($audio -and [int]::TryParse([string]$audio.bit_rate, [ref]$bitsPerSecond)) {
        $audioBitrateKbps = [math]::Floor($bitsPerSecond / 1000)
    }

    $subtitleTracks = @()
    $subtitleNumber = 0
    foreach ($stream in ($probe.streams | Where-Object { $_.codec_type -eq "subtitle" })) {
        if ($stream.codec_name -in @("subrip", "ass", "ssa", "mov_text", "webvtt", "text")) {
            $language = "und"
            if ($stream.tags.language) {
                $language = ([string]$stream.tags.language).ToLowerInvariant()
            }
            $subtitleTracks += @{ Number = $subtitleNumber; Codec = $stream.codec_name; Language = $language }
        }
        $subtitleNumber++
    }

    return @{
        Path             = $filename
        Duration         = $duration
        VideoStreamIndex = [int]$video.index
        VideoCodec       = $video.codec_name
        Width            = $width
        Height           = $height
        Rotated          = ($rotation -ne 0)
        PixelAspect      = [string]$video.sample_aspect_ratio
        PixelFormat      = $video.pix_fmt
        ColorTransfer    = [string]$video.color_transfer
        FrameRate        = $video.r_frame_rate
        HdrType          = $hdrType
        HasAudio         = [bool]$audio
        SampleRate       = [string]$audio.sample_rate
        AudioBitrateKbps = $audioBitrateKbps
        SubtitleTracks   = $subtitleTracks
        SizeBytes        = (Get-Item -LiteralPath $filename).Length
        LastWriteTicks   = (Get-Item -LiteralPath $filename).LastWriteTimeUtc.Ticks
    }
}

# Splits the videos into output files:
#   perFolder $false = one output file for the whole library, named after the library folder
#   perFolder $true  = one output file per top-level folder, named after the folder;
#                      videos directly in the library folder go together into one file named after the library folder
# Returns a list of @{ Name; Videos } (Videos in human order)
function Get-MergeGroups {
    param (
        [string]$libraryFolder,
        [string[]]$videoFiles,
        [bool]$perFolder
    )
    # "D:\" -> "D", so a library that is a whole drive still gives a file name
    $libraryName = (Split-Path $libraryFolder -Leaf).TrimEnd("\").Replace(":", "")
    if (-not $perFolder) {
        return ,@(@{ Name = $libraryName; Videos = $videoFiles })
    }
    $groups = [ordered]@{}
    foreach ($videoFile in $videoFiles) {
        $relativePath = $videoFile.Substring($libraryFolder.TrimEnd("\").Length + 1)
        $groupName = $libraryName
        if ($relativePath.Contains("\")) {
            $groupName = $relativePath.Split("\")[0]
        }
        if (-not $groups.Contains($groupName)) {
            $groups[$groupName] = @()
        }
        $groups[$groupName] += $videoFile
    }
    return ,@($groups.Keys | ForEach-Object { @{ Name = $_; Videos = $groups[$_] } })
}

# The most common value of a list (if several values are equally common, the one that comes first in the list)
function Get-MostCommonValue {
    param (
        [object[]]$values
    )
    $counts = [ordered]@{}
    foreach ($value in $values) {
        $counts["$value"] = $counts["$value"] + 1
    }
    $mostCommon = $null
    foreach ($key in $counts.Keys) {
        if ($null -eq $mostCommon -or $counts[$key] -gt $counts[$mostCommon]) {
            $mostCommon = $key
        }
    }
    return $mostCommon
}

# The size of a video at 1080p: the shorter side gets 1080 pixels, the other one keeps the shape (even number, the encoders need
# it). $null if the video is not above 1080p (the shorter side has 1080 pixels or less)
function Get-Size1080p {
    param (
        [int]$width,
        [int]$height
    )
    $short = [math]::Min($width, $height)
    if ($short -le 1080) {
        return $null
    }
    $long = [int]([math]::Floor(([math]::Max($width, $height) * 1080 + $short) / (2 * $short)) * 2)
    if ($width -ge $height) {
        return @{ Width = $long; Height = 1080 }
    }
    return @{ Width = 1080; Height = $long }
}

# The format every part of one output file gets, from its videos:
#   Width, Height   = the most common size (a video with another size is scaled to fit, with black bars); with $to1080p a size
#                     above 1080p is made smaller to 1080p (SourceWidth, SourceHeight = the size before)
#   FrameRate       = the most common frame rate; MixedFrameRates = $true if the videos have different frame rates
#   SampleRate      = the audio sample rate of the videos if they all have the same one, otherwise 48000
#   HasAudio        = $true if at least one video has audio
function Get-MergeVideoFormat {
    param (
        [object[]]$videoInfos,
        [bool]$to1080p = $false
    )
    $size = Get-MostCommonValue -values @($videoInfos | ForEach-Object { "$($_.Width)x$($_.Height)" })
    $frameRates = @($videoInfos | ForEach-Object { $_.FrameRate } | Select-Object -Unique)
    $sampleRates = @($videoInfos | Where-Object { $_.HasAudio } | ForEach-Object { $_.SampleRate } | Select-Object -Unique)
    $sampleRate = "48000"
    if ($sampleRates.Count -eq 1) {
        $sampleRate = $sampleRates[0]
    }
    $sourceSize = @{ Width = [int]$size.Split("x")[0]; Height = [int]$size.Split("x")[1] }
    $outputSize = $null
    if ($to1080p) {
        $outputSize = Get-Size1080p -width $sourceSize.Width -height $sourceSize.Height
    }
    if (-not $outputSize) {
        $outputSize = $sourceSize
    }
    return @{
        Width           = $outputSize.Width
        Height          = $outputSize.Height
        SourceWidth     = $sourceSize.Width       # the most common size, before it is made smaller to 1080p
        SourceHeight    = $sourceSize.Height
        FrameRate       = Get-MostCommonValue -values @($videoInfos | ForEach-Object { $_.FrameRate })
        MixedFrameRates = ($frameRates.Count -gt 1)
        SampleRate      = $sampleRate
        HasAudio        = [bool]($videoInfos | Where-Object { $_.HasAudio })
    }
}

# Lossless joins the videos without changing a pixel, so they must have the same size, pixel shape, pixel format and
# colour transfer (SDR / HDR), and for "Original (every frame kept)" also the same frame rate (no frame is added or dropped).
# Returns "" if lossless is possible, otherwise the reason, e.g. "the videos have different sizes: 1280x720 (147 videos), 1920x1080 (1 video)"
function Test-MergeLosslessPossible {
    param (
        [object[]]$videoInfos,
        [bool]$keepEveryFrame
    )
    $checks = [ordered]@{
        "sizes"               = @($videoInfos | ForEach-Object { "$($_.Width)x$($_.Height)" })
        "pixel shapes"        = @($videoInfos | ForEach-Object { $_.PixelAspect })
        "pixel formats"       = @($videoInfos | ForEach-Object { $_.PixelFormat })
        "colour transfers"    = @($videoInfos | ForEach-Object { $_.ColorTransfer })
    }
    if ($keepEveryFrame) {
        $checks["frame rates"] = @($videoInfos | ForEach-Object { $_.FrameRate })
    }
    foreach ($checkName in $checks.Keys) {
        $groups = @($checks[$checkName] | Group-Object)
        if ($groups.Count -gt 1) {
            $valueTexts = $groups | ForEach-Object {
                $valueText = $_.Name
                if (-not $valueText) { $valueText = "not stored" }
                if ($_.Count -eq 1) { "$valueText (1 video)" } else { "$valueText ($($_.Count) videos)" }
            }
            return "the videos have different $($checkName): $($valueTexts -join ', ')"
        }
    }
    return ""
}

# AAC bitrate for "AAC, highest original bitrate of the videos, up to 320k": the highest audio bitrate of the videos,
# at most 320k (same rule as Get-AacBitrateKbps; if the bitrate of a video cannot be read, 320k is used)
function Get-MergeAacBitrateKbps {
    param (
        [object[]]$videoInfos
    )
    $audioInfos = @($videoInfos | Where-Object { $_.HasAudio })
    if ($audioInfos | Where-Object { $_.AudioBitrateKbps -eq 0 }) {
        return 320
    }
    $highestKbps = 0
    foreach ($info in $audioInfos) {
        $highestKbps = [math]::Max($highestKbps, $info.AudioBitrateKbps)
    }
    return [math]::Min(320, $highestKbps)
}

# Seconds as text with 6 decimals (microseconds) and a "." whatever the Windows number format is, e.g. "658.610771"
function Format-DecimalSeconds {
    param (
        [decimal]$seconds
    )
    return $seconds.ToString("0.000000", [System.Globalization.CultureInfo]::InvariantCulture)
}

# $true if the file is valid UTF-8 (WebVTT files must be; older .srt files are often in the Windows code page, e.g. windows-1252)
function Test-Utf8File {
    param (
        [string]$path
    )
    try {
        $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
        [void]$strictUtf8.GetString([System.IO.File]::ReadAllBytes($path))
        return $true
    } catch {
        return $false
    }
}

# Names (without extension) of the videos in each folder: folder -> list of names (used by Get-SubtitleSources)
function Get-FolderVideoNames {
    param (
        [string[]]$videoFiles
    )
    $folderVideoNames = @{}
    foreach ($videoFile in $videoFiles) {
        $folder = Split-Path $videoFile -Parent
        if (-not $folderVideoNames.ContainsKey($folder)) {
            $folderVideoNames[$folder] = @()
        }
        $folderVideoNames[$folder] += [System.IO.Path]::GetFileNameWithoutExtension($videoFile)
    }
    return $folderVideoNames
}

# Finds the subtitles of one video, one per language label:
#   files next to the video: <video name>.vtt / .srt / .ass / .ssa,
#                            or with a language between the name and the extension, e.g. "1. Intro.en.vtt" (label "en")
#   text subtitle tracks inside the video (label = language of the track)
# Label = the language text in lower case, "und" if there is none. "en" and "eng" are different labels.
# A file "<name>.x.vtt" that belongs to another video "<name>.x.mp4" in the same folder is not used.
# If a video has more than one subtitle with the same label, the first of this order is used: .vtt, .srt, .ass, .ssa, track
# Returns an ordered hashtable: label -> @{ Kind ("vtt", "srt", "ass", "ssa", "track"); Path; TrackNumber }
function Get-SubtitleSources {
    param (
        [hashtable]$videoInfo,
        [string[]]$folderVideoNames
    )
    $kindOrder = @("vtt", "srt", "ass", "ssa", "track")
    $folder = Split-Path $videoInfo.Path -Parent
    $videoName = [System.IO.Path]::GetFileNameWithoutExtension($videoInfo.Path)
    $candidates = @()
    foreach ($file in (Get-ChildItem -LiteralPath $folder -File)) {
        $kind = $file.Extension.TrimStart(".").ToLowerInvariant()
        if ($kind -notin @("vtt", "srt", "ass", "ssa")) {
            continue
        }
        $fileName = [System.IO.Path]::GetFileNameWithoutExtension($file.Name)
        if ($fileName -eq $videoName) {
            $label = "und"
        } elseif ($fileName.StartsWith("$videoName.")) {
            $label = $fileName.Substring($videoName.Length + 1).ToLowerInvariant()
        } else {
            continue
        }
        # Belongs to another video with a longer name, e.g. "a.b.vtt" for "a.b.mp4" (not "a.mp4" with label "b")
        $otherVideo = $folderVideoNames | Where-Object { $_ -ne $videoName -and $_.Length -gt $videoName.Length -and ($fileName -eq $_ -or $fileName.StartsWith("$_.")) }
        if ($otherVideo) {
            continue
        }
        $candidates += @{ Label = $label; Kind = $kind; Path = $file.FullName; TrackNumber = -1 }
    }
    foreach ($track in $videoInfo.SubtitleTracks) {
        $candidates += @{ Label = $track.Language; Kind = "track"; Path = $videoInfo.Path; TrackNumber = $track.Number }
    }

    $sources = [ordered]@{}
    foreach ($candidate in ($candidates | Sort-Object { [array]::IndexOf($kindOrder, $_.Kind) })) {
        if (-not $sources.Contains($candidate.Label)) {
            $sources[$candidate.Label] = $candidate
        }
    }
    return $sources
}

# The subtitle labels of an output file, in the order they first appear in its parts
function Get-MergeSubtitleLabels {
    param (
        [object[]]$parts
    )
    $labels = @()
    foreach ($part in $parts) {
        foreach ($label in $part.Subtitles.Keys) {
            if ($labels -notcontains $label) {
                $labels += $label
            }
        }
    }
    return $labels
}

# WebVTT time "hh:mm:ss.ttt" or "mm:ss.ttt" -> milliseconds
function ConvertTo-VttMilliseconds {
    param (
        [string]$timestamp
    )
    $timeParts = $timestamp.Split(":")
    $hours = 0
    if ($timeParts.Count -eq 3) {
        $hours = [long]$timeParts[0]
    }
    $minutes = [long]$timeParts[$timeParts.Count - 2]
    $secondsParts = $timeParts[$timeParts.Count - 1].Split(".")
    return ($hours * 3600000) + ($minutes * 60000) + ([long]$secondsParts[0] * 1000) + [long]$secondsParts[1]
}

# Milliseconds -> WebVTT time "hh:mm:ss.ttt" (always with hours, more than 2 digits after 99 hours)
function Format-VttTime {
    param (
        [long]$milliseconds
    )
    $hours = [math]::Floor($milliseconds / 3600000)
    $minutes = [math]::Floor(($milliseconds % 3600000) / 60000)
    $seconds = [math]::Floor(($milliseconds % 60000) / 1000)
    return "{0:00}:{1:00}:{2:00}.{3:000}" -f $hours, $minutes, $seconds, ($milliseconds % 1000)
}

# Reads a WebVTT file (format: https://www.w3.org/TR/webvtt1/). Returns $null if it does not start with "WEBVTT".
#   HeaderBlocks = STYLE and REGION blocks (they are only allowed before the first cue)
#   Cues         = StartMs, EndMs, Settings (e.g. "line:15%", kept as they are), Lines (the cue text)
# Not kept: NOTE blocks (comments) and cue identifiers (the merged file numbers its cues 1, 2, 3 ...,
# because identifiers must be unique in a file). Line ends CRLF, LF and CR are all read; a BOM is removed.
function Read-VttFile {
    param (
        [string]$path
    )
    if (Test-Utf8File -path $path) {
        $encoding = New-Object System.Text.UTF8Encoding($false)
    } else {
        $encoding = [System.Text.Encoding]::Default
    }
    # BOM removed, all line ends made LF, empty lines at the end removed (else the last cue would get an empty text line)
    $text = ([System.IO.File]::ReadAllText($path, $encoding).TrimStart([char]0xFEFF) -replace "\r\n?", "`n") -replace "\n[ \t\n]*$", ""
    # Blocks are separated by one or more empty lines (lines with only spaces or tabs count as empty)
    $blocks = $text -split "\n(?:[ \t]*\n)+"
    if ($blocks[0] -notmatch "^WEBVTT(?:$|[ \t\n])") {
        return $null
    }
    $timestamp = "(?:\d+:)?\d{2}:\d{2}\.\d{3}"
    $timingPattern = "^[ \t]*($timestamp)[ \t]+-->[ \t]+($timestamp)(.*)$"
    $headerBlocks = @()
    $cues = New-Object System.Collections.Generic.List[object]
    for ($i = 1; $i -lt $blocks.Count; $i++) {
        $lines = $blocks[$i].Split("`n")
        if ($lines[0] -match "^NOTE(?:$|[ \t])") {
            continue
        }
        if ($cues.Count -eq 0 -and $lines[0] -match "^(?:STYLE|REGION)[ \t]*$") {
            $headerBlocks += $blocks[$i]
            continue
        }
        # The timing line is the first line, or the second line if the cue has an identifier
        $timingLineNumber = 0
        if (-not $lines[0].Contains("-->")) {
            $timingLineNumber = 1
        }
        if ($timingLineNumber -ge $lines.Count) {
            continue
        }
        $timing = [regex]::Match($lines[$timingLineNumber], $timingPattern)
        if (-not $timing.Success) {
            continue
        }
        $cueLines = @()
        if ($timingLineNumber + 1 -lt $lines.Count) {
            $cueLines = $lines[($timingLineNumber + 1)..($lines.Count - 1)]
        }
        $cues.Add(@{
            StartMs  = ConvertTo-VttMilliseconds -timestamp $timing.Groups[1].Value
            EndMs    = ConvertTo-VttMilliseconds -timestamp $timing.Groups[2].Value
            Settings = $timing.Groups[3].Value.Trim()
            Lines    = $cueLines
        })
    }
    return @{ HeaderBlocks = $headerBlocks; Cues = $cues }
}

# Writes a text file as UTF-8 without BOM (ffmpeg reads the first line of its list and chapters files literally)
function Write-MergeTextFile {
    param (
        [string]$path,
        [string]$text
    )
    [System.IO.File]::WriteAllText($path, $text, (New-Object System.Text.UTF8Encoding($false)))
}

# Writes the merged subtitles of one label from the WebVTT file of each part (parts without one have no subtitles there):
#   time in the output = start of the part in the output + time in the video / speed-up ratio, rounded to 1 ms
#   (WebVTT has milliseconds; each part start is an exact sum of the part durations, so the rounding does not add up)
#   The same is done for the timestamps inside a cue text, e.g. "<00:00:05.000>".
#   A cue that starts after the end of its part is left out, a cue that ends after it is shortened to it.
#   STYLE and REGION blocks of all files are put once at the top. Cues are numbered 1, 2, 3 ...
# Returns the number of cues written
function Write-MergedSubtitles {
    param (
        [object[]]$partSubtitles,
        [decimal]$ratio,
        [string]$path
    )
    $headerBlocks = @()
    $vttFiles = @()
    foreach ($partSubtitle in $partSubtitles) {
        $vtt = $null
        if ($partSubtitle.VttPath) {
            $vtt = Read-VttFile -path $partSubtitle.VttPath
            if (-not $vtt) {
                Write-MergeLog "Subtitle file is not WebVTT, it is left out: $($partSubtitle.VttPath)"
            }
        }
        $vttFiles += , $vtt
        if ($vtt) {
            foreach ($headerBlock in $vtt.HeaderBlocks) {
                if ($headerBlocks -notcontains $headerBlock) {
                    $headerBlocks += $headerBlock
                }
            }
        }
    }

    $builder = New-Object System.Text.StringBuilder
    [void]$builder.Append("WEBVTT`n")
    foreach ($headerBlock in $headerBlocks) {
        [void]$builder.Append("`n$headerBlock`n")
    }
    $cueNumber = 0
    for ($i = 0; $i -lt $partSubtitles.Count; $i++) {
        $vtt = $vttFiles[$i]
        if (-not $vtt) {
            continue
        }
        $offsetMs = $partSubtitles[$i].OffsetSeconds * 1000
        $partEndMs = [long][math]::Round($offsetMs + $partSubtitles[$i].DurationSeconds * 1000, 0, [MidpointRounding]::AwayFromZero)
        $toOutputMs = { param($ms) [long][math]::Round($offsetMs + [decimal]$ms / $ratio, 0, [MidpointRounding]::AwayFromZero) }
        foreach ($cue in $vtt.Cues) {
            $startMs = & $toOutputMs $cue.StartMs
            $endMs = [math]::Min((& $toOutputMs $cue.EndMs), $partEndMs)
            if ($startMs -ge $partEndMs -or $endMs -le $startMs) {
                continue
            }
            $cueText = ($cue.Lines -join "`n")
            $cueText = [regex]::Replace($cueText, "<((?:\d+:)?\d{2}:\d{2}\.\d{3})>", {
                param($inlineTime)
                "<" + (Format-VttTime -milliseconds (& $toOutputMs (ConvertTo-VttMilliseconds -timestamp $inlineTime.Groups[1].Value))) + ">"
            })
            $cueNumber++
            $settingsText = ""
            if ($cue.Settings) {
                $settingsText = " $($cue.Settings)"
            }
            [void]$builder.Append("`n$cueNumber`n$(Format-VttTime -milliseconds $startMs) --> $(Format-VttTime -milliseconds $endMs)$settingsText`n$cueText`n")
        }
    }
    Write-MergeTextFile -path $path -text $builder.ToString()
    return $cueNumber
}

# Writes the chapters file (FFmpeg metadata format): one chapter per part, title = folder + file name of the video
# (in a chapter title the characters = ; # \ must be written with a "\" in front of them)
function Write-MergeChapters {
    param (
        [object[]]$parts,
        [string]$path
    )
    $builder = New-Object System.Text.StringBuilder
    [void]$builder.Append(";FFMETADATA1`n")
    foreach ($part in $parts) {
        $startMs = [long][math]::Round($part.OffsetSeconds * 1000, 0, [MidpointRounding]::AwayFromZero)
        $endMs = [long][math]::Round(($part.OffsetSeconds + $part.DurationSeconds) * 1000, 0, [MidpointRounding]::AwayFromZero)
        $title = $part.Title -replace "([=;#\\])", "\`$1"
        [void]$builder.Append("[CHAPTER]`nTIMEBASE=1/1000`nSTART=$startMs`nEND=$endMs`ntitle=$title`n")
    }
    Write-MergeTextFile -path $path -text $builder.ToString()
}

# MP4 subtitle tracks need a 3-letter language code (ISO 639-2): "eng" stays "eng", "en" (or "en-US") becomes "eng",
# anything else is "und" (the label is also written as the track title)
function Get-Mp4LanguageCode {
    param (
        [string]$label
    )
    if ($label -match "^[a-z]{3}$") {
        return $label
    }
    if ($label -match "^([a-z]{2})(?:[-_].*)?$") {
        try {
            return [System.Globalization.CultureInfo]::GetCultureInfo($matches[1]).ThreeLetterISOLanguageName
        } catch {
            return "und"
        }
    }
    return "und"
}

# Output file name without extension in the output folder: "<name>", or "<name>(1)", "<name>(2)" ... if a file is in the way
# (the .mp4, and with separate subtitles also "<name>.vtt" / "<name>.<label>.vtt"), so no existing file is overwritten
function Get-FreeMergeOutputBase {
    param (
        [string]$outputFolder,
        [string]$name,
        [string[]]$subtitleFileEndings
    )
    $base = Join-Path $outputFolder $name
    $i = 1
    while ((Test-Path -LiteralPath "$base.mp4") -or ($subtitleFileEndings | Where-Object { Test-Path -LiteralPath "$base$_" })) {
        $base = Join-Path $outputFolder "$name($i)"
        $i++
    }
    return $base
}

# File name endings of the separate subtitle files: ".vtt" for label "und", ".<label>.vtt" for the others
function Get-SubtitleFileEnding {
    param (
        [string]$label
    )
    if ($label -eq "und") {
        return ".vtt"
    }
    return ".$label.vtt"
}

# Why the CPU must decode a video ("" if the GPU can do all of it): the full QSV transcode scales only a video of the most
# common size to 1080p, it does not turn or pad the picture, and does not decode every codec (Test-GpuDecodesCodec).
# The GPU encodes the video in both cases.
function Get-MergeCpuDecodeReason {
    param (
        [hashtable]$videoInfo,
        [hashtable]$format
    )
    if ("$($videoInfo.Width)x$($videoInfo.Height)" -notin @("$($format.Width)x$($format.Height)", "$($format.SourceWidth)x$($format.SourceHeight)")) {
        return "$($videoInfo.Width)x$($videoInfo.Height) is scaled to $($format.Width)x$($format.Height)"
    }
    if ($videoInfo.Rotated) {
        return "rotated video, turned upright"
    }
    if ($videoInfo.PixelAspect -notin @("1:1", "0:1", "")) {
        return "non-square pixels ($($videoInfo.PixelAspect)), made square"
    }
    if (-not (Test-GpuDecodesCodec -videoCodec $videoInfo.VideoCodec)) {
        return "video is $($videoInfo.VideoCodec)"
    }
    return ""
}

# $true if the video must be scaled to the output size: other size, rotated, or non-square pixels
function Test-MergeNeedsScaling {
    param (
        [hashtable]$videoInfo,
        [hashtable]$format
    )
    return ($videoInfo.Width -ne $format.Width -or $videoInfo.Height -ne $format.Height -or $videoInfo.Rotated -or $videoInfo.PixelAspect -notin @("1:1", "0:1", ""))
}

# $true if the video gets black bars or is turned: another size than the most common one and the output, rotated, or non-square pixels
function Test-MergeOtherSize {
    param (
        [hashtable]$videoInfo,
        [hashtable]$format
    )
    $sizes = @("$($format.Width)x$($format.Height)", "$($format.SourceWidth)x$($format.SourceHeight)")
    return ("$($videoInfo.Width)x$($videoInfo.Height)" -notin $sizes -or $videoInfo.Rotated -or $videoInfo.PixelAspect -notin @("1:1", "0:1", ""))
}

# Builds the ffmpeg commands of one part. Returns Kind ("Encode" with Command, or "TwoPass" with Pass1Command and Pass2Command).
#   Video: same filters and encoder options as ReduceVideoQuality.ps1 (Get-VideoFilter, Get-VideoEncoderArgs), always 8-bit:
#          HDR is tone mapped to SDR (except Lossless, which keeps every pixel as it is).
#          A video with another size than the output (or rotated, or with non-square pixels) is scaled to fit and gets
#          black bars. "Original" FPS with different frame rates in the output file: the most common frame rate (-r).
#          useGpu: all parts of one output file use the same encoder (see Invoke-MergeGroup, "Video headers").
#          cpuDecode: with useGpu, the CPU decodes and filters this video, the GPU encodes it (Get-MergeCpuDecodeReason).
#          tagBt709: the output file has a tone mapped HDR video, which is tagged BT.709 (the colours of HD SDR video);
#          the other parts get the same tags with setparams (only the tags, the pixels are not changed), so all parts
#          have the same video headers. SDR video without tags is shown as BT.709 by players anyway.
#   Audio: 16-bit FLAC, sample rate of the output, stereo, padded with silence (apad) up to the part duration;
#          a video without audio gets silence (anullsrc), so the following videos stay in sync.
#          first_pts=0: audio that starts later than its video gets silence in front; the join ignores a late start time.
#          -frame_size 4096: the same FLAC block size in every part. The join decodes all parts with the FLAC header of the
#          first part, which only allows blocks up to its own size (tested: without it, "blocksize 1237 > 1098" errors).
#   -t <part duration>: every part is exactly as long as its video (the longer of its video and audio).
function Get-MergePartCommands {
    param (
        [hashtable]$videoInfo,
        [hashtable]$format,
        [hashtable]$options,
        [bool]$useGpu,
        [bool]$tagBt709,
        [string]$partFilename,
        [string]$durationText,
        [string]$statsFilename,
        [int]$videoBitrateKbps,
        [bool]$cpuDecode
    )
    $mode = $options.Mode
    $audioInputArgs = ""
    $audioArgs = "-an"
    if ($options.WithAudio) {
        if ($videoInfo.HasAudio) {
            $audioFilters = @()
            if ($mode -eq "SpeedUp") {
                $audioFilters += Get-AtempoFilter -ratio $options.Ratio
            }
            $audioFilters += "aresample=$($format.SampleRate):first_pts=0"
            $audioFilters += "apad"
            $audioArgs = "-map 0:a:0 -af `"$($audioFilters -join ',')`" -ac 2 -sample_fmt s16 -frame_size 4096 -c:a flac"
        } else {
            $audioInputArgs = "-f lavfi -i anullsrc=channel_layout=stereo:sample_rate=$($format.SampleRate)"
            $audioArgs = "-map 1:a -sample_fmt s16 -frame_size 4096 -c:a flac"
        }
    }

    $hdrMode = ""
    if ($videoInfo.HdrType -and $mode -ne "Lossless") {
        $hdrMode = "tonemap"
    }
    $speedUpFilter = ""
    if ($mode -eq "SpeedUp") {
        $speedUpFilter = "setpts=PTS/$($options.Ratio)"
    }
    $fpsArgs = $options.Fps.Args
    $frameRate = $videoInfo.FrameRate
    if ($fpsArgs -eq "" -and $format.MixedFrameRates) {
        $frameRate = $format.FrameRate
        # SVT-AV1 stops above 240 fps, and -fpsmax (Get-SvtAv1Settings) cannot be used together with -r
        if ($options.Codec -eq "av1" -and $frameRate -match "^(\d+)/(\d+)$" -and [long]$matches[1] -gt 240 * [long]$matches[2]) {
            $frameRate = "240/1"
        }
        $fpsArgs = "-r $frameRate"
    }
    $svt = $null
    if ($options.Codec -eq "av1") {
        $svt = Get-SvtAv1Settings -width $format.Width -height $format.Height -frameRate $frameRate -preset $options.Preset -fps $options.Fps -twoPass ($mode -eq "TargetSize")
    }

    # Scale to the output size, keeping the shape of the picture, with black bars (pad) to fill the rest
    $width = $format.Width
    $height = $format.Height
    $scaleFilter = ""
    $squarePixelsFilter = ""
    $scale = $null
    $sourceTo1080p = $videoInfo.Width -eq $format.SourceWidth -and $videoInfo.Height -eq $format.SourceHeight -and `
        ($format.SourceWidth -ne $width -or $format.SourceHeight -ne $height) -and $videoInfo.PixelAspect -in @("1:1", "0:1", "")
    if ($sourceTo1080p) {
        # The most common size made smaller to 1080p: the same shape, no black bars; on the GPU if the GPU decodes the video
        $scale = @{ Gpu = "${width}:${height}"; Cpu = "${width}:${height}" }
        $squarePixelsFilter = "setsar=1"
    } elseif (Test-MergeNeedsScaling -videoInfo $videoInfo -format $format) {
        $scaleFilter = "scale=${width}:${height}:force_original_aspect_ratio=decrease:force_divisible_by=2,pad=${width}:${height}:(ow-iw)/2:(oh-ih)/2,setsar=1"
        if ($videoInfo.PixelAspect -notin @("1:1", "0:1", "")) {
            # Non-square pixels: first make them square (shown width = width x pixel aspect)
            $scaleFilter = "scale=trunc(iw*sar/2)*2:ih,setsar=1,$scaleFilter"
        }
    } elseif ($videoInfo.PixelAspect -ne "1:1") {
        # Pixel shape not stored in the video: players show square pixels. Written, so all parts have the same video headers
        $squarePixelsFilter = "setsar=1"
    }
    $tagFilter = ""
    if ($tagBt709) {
        $tagFilter = "setparams=color_primaries=bt709:color_trc=bt709:colorspace=bt709"
    }

    $mapArgs = "-map 0:$($videoInfo.VideoStreamIndex)"
    $endArgs = "-t $durationText -map_metadata -1 -map_chapters -1 $(Get-VideoTagArgs -codec $options.Codec) `"$partFilename`""
    # The join needs the same time base in every part, but ffmpeg picks it from the frame rate (30 fps: 15360, 25 fps: 12800),
    # and a part with another one plays at the wrong speed. 120000 is exact for 23.976, 24, 25, 29.97, 30, 50, 59.94 and 60 fps
    if ($format.MixedFrameRates -and $fpsArgs -notmatch "^-r ") {
        $endArgs = "-video_track_timescale 120000 $endArgs"
    }
    $vfr = ($options.Fps.Args -eq "-fps_mode vfr")

    if ($mode -eq "Lossless") {
        $filterArgs = ""
        if ($options.Fps.Filter) {
            $filterArgs = "-filter:v `"$($options.Fps.Filter)`""
        }
        $command = "ffmpeg -y -i `"$($videoInfo.Path)`" $audioInputArgs $mapArgs $filterArgs -vcodec libx265 -x265-params lossless=1 -preset $($options.Preset) $fpsArgs $audioArgs $endArgs"
        return @{ Kind = "Encode"; Command = $command }
    }

    $filters = @($scaleFilter, (Get-VideoFilter -useGpu $useGpu -hdrMode $hdrMode -speedUpFilter $speedUpFilter -fpsFilter $options.Fps.Filter -cpuDecode $cpuDecode -scale $scale), $squarePixelsFilter, $tagFilter) | Where-Object { $_ }
    $filterArgs = ""
    if ($filters) {
        $filterArgs = "-filter:v `"$($filters -join ',')`""
    }

    if ($mode -eq "TargetSize") {
        # Same as the 2-pass of ReduceVideoQuality.ps1, with the statistics file of this part (in the parts folder);
        # SVT-AV1 uses ffmpeg's -pass, which writes "<statistics file>-0.log"
        if ($options.Codec -eq "av1") {
            $encoderArgs = "-c:v libsvtav1 -b:v ${videoBitrateKbps}k -preset $($svt.Preset) -pix_fmt yuv420p -svtav1-params $($svt.Params) $($svt.FpsArgs)"
            $passArgs = "-passlogfile $statsFilename -pass {0}"
        } else {
            $encoderArgs = "-c:v libx265 -b:v ${videoBitrateKbps}k -preset $($options.Preset) -pix_fmt yuv420p"
            $passArgs = "-x265-params pass={0}:stats=$statsFilename"
        }
        $pass1Command = "ffmpeg -y -i `"$($videoInfo.Path)`" $mapArgs $filterArgs $encoderArgs $fpsArgs $($passArgs -f 1) -an -t $durationText -f null NUL"
        $pass2Command = "ffmpeg -y -i `"$($videoInfo.Path)`" $audioInputArgs $mapArgs $filterArgs $encoderArgs $fpsArgs $($passArgs -f 2) $audioArgs $endArgs"
        return @{ Kind = "TwoPass"; Pass1Command = $pass1Command; Pass2Command = $pass2Command }
    }

    $encoderArgs = Get-VideoEncoderArgs -useGpu $useGpu -hdrMode $hdrMode -crf $options.Crf -preset $options.Preset -vfr $vfr -codec $options.Codec -svt $svt
    $command = "ffmpeg -y $(Get-InputArgs -useGpu $useGpu -filename $videoInfo.Path -cpuDecode $cpuDecode) $audioInputArgs $mapArgs $filterArgs $encoderArgs $fpsArgs $audioArgs $endArgs"
    return @{ Kind = "Encode"; Command = $command }
}

# Sets the encoder of an output file (all its parts use the same one) and the commands of its parts.
# The key of a part (source file, size, date, commands) is saved next to the finished part: a part is used again
# only if its key is the same, so after a change of options or encoder the part is made again.
function Set-MergePartCommands {
    param (
        [hashtable]$plan,
        [hashtable]$options,
        [bool]$useGpu
    )
    $plan.UseGpu = $useGpu
    foreach ($part in $plan.Parts) {
        $commands = Get-MergePartCommands -videoInfo $part.Info -format $plan.Format -options $options -useGpu $useGpu `
            -tagBt709 $plan.TagBt709 -partFilename $part.TempPath -durationText $part.DurationText `
            -statsFilename $part.StatsFilename -videoBitrateKbps $plan.VideoBitrateKbps -cpuDecode $part.CpuDecode
        $part.Commands = $commands
        $part.Key = "$($part.Info.Path)|$($part.Info.SizeBytes)|$($part.Info.LastWriteTicks)`n$($commands.Command)`n$($commands.Pass1Command)`n$($commands.Pass2Command)"
    }
}

# Builds everything a merge needs before ffmpeg runs: for every output file its parts with times and commands.
#   options: Mode ("Reduce", "SpeedUp", "TargetSize", "Lossless"), Crf, Preset, Fps (@{ Args; Filter }), Ratio,
#            WithAudio, AudioArgs (ffmpeg audio options of the join), AudioKbps, TargetMB, SubtitleMode ("none", "embed", "separate", "both"),
#            UseGpu ($true if the Intel GPU may be used), Codec ("av1", else HEVC; Lossless is HEVC only)
#   Part duration = video duration / speed-up ratio, rounded down to microseconds; part start = sum of the durations before it.
#   Rounded down: a frame exactly at the end of a part belongs to the next part. Rounded up, -t would keep it (tested:
#   4.0 s at 1.5x = 2.6666... s, as 2.666667 the frame at 80/30 s was kept and had the same time as the next part's first frame).
#   Target size: video bitrate = target MB x 8000 / duration in seconds (kbit/s), minus AudioKbps for the audio
#                (Opus 64k mono or 96k stereo, Get-SizeTargetAudio; same math as the 180MB of ReduceVideoQuality.ps1:
#                180 x 8000 = 1440000), the same for every part
# Returns a list of output plans; a plan has Error (text) if the output cannot be made, e.g. target size too small
function Get-MergePlan {
    param (
        [string]$libraryFolder,
        [object[]]$groups,
        [hashtable]$videoInfos,
        [hashtable]$options,
        [string]$outputFolder
    )
    $ratio = [decimal]1
    if ($options.Mode -eq "SpeedUp") {
        $ratio = [decimal]$options.Ratio
    }
    $plans = @()
    foreach ($group in $groups) {
        $infos = @($group.Videos | ForEach-Object { $videoInfos[$_] })
        $format = Get-MergeVideoFormat -videoInfos $infos -to1080p ([bool]$options.To1080p)
        $partsFolder = Join-Path $outputFolder "$($group.Name).parts"
        $folderVideoNames = Get-FolderVideoNames -videoFiles $group.Videos
        $parts = @()
        $offset = [decimal]0
        foreach ($info in $infos) {
            $number = $parts.Count + 1
            $partName = "part_{0:D4}" -f $number
            $duration = [math]::Floor($info.Duration / $ratio * 1000000) / 1000000
            $relativePath = $info.Path.Substring($libraryFolder.TrimEnd("\").Length + 1)
            $parts += @{
                Number          = $number
                Info            = $info
                Title           = $relativePath.Substring(0, $relativePath.Length - [System.IO.Path]::GetExtension($relativePath).Length).Replace("\", " / ")
                OffsetSeconds   = $offset
                DurationSeconds = $duration
                DurationText    = Format-DecimalSeconds -seconds $duration
                PartPath        = Join-Path $partsFolder "$partName.mp4"
                TempPath        = Join-Path $partsFolder "$partName.tmp.mp4"
                KeyPath         = Join-Path $partsFolder "$partName.key.txt"
                StatsFilename   = "$partName.log"
                CpuDecode       = $false
                Subtitles       = Get-SubtitleSources -videoInfo $info -folderVideoNames $folderVideoNames[(Split-Path $info.Path -Parent)]
            }
            $offset += $duration
        }

        $plan = @{
            Name           = $group.Name
            Format         = $format
            PartsFolder    = $partsFolder
            Parts          = $parts
            TotalSeconds   = $offset
            SubtitleLabels = @(Get-MergeSubtitleLabels -parts $parts)
            VideoBitrateKbps = 0
            BitrateText    = ""
            UseGpu         = $false
            CpuDecodeText  = ""                   # the videos the CPU decodes and scales for the GPU, with the reasons
            TagBt709       = $false
            Error          = ""
        }
        if ($options.Mode -eq "TargetSize") {
            $plan.VideoBitrateKbps = [math]::Floor($options.TargetMB * 8000 / $offset)
            $audioKbps = 0
            if ($options.WithAudio) {
                # AAC 128k (not used: Opus keeps the same quality with fewer bits, so the video gets more of the size)
                # $plan.VideoBitrateKbps = $plan.VideoBitrateKbps - 128
                $audioKbps = $options.AudioKbps
                $plan.VideoBitrateKbps = $plan.VideoBitrateKbps - $audioKbps
            }
            if ($options.Codec -eq "av1" -and $plan.VideoBitrateKbps -gt 100000) {
                $plan.BitrateText = "SVT-AV1 takes at most 100000 kbit/s (the size math gives $($plan.VideoBitrateKbps)k), so the output is smaller than $($options.TargetMB) MB."
                $plan.VideoBitrateKbps = 100000
            }
            if ($plan.VideoBitrateKbps -le 0) {
                $minimumMB = [math]::Ceiling(($audioKbps + 1) * $offset / 8000)
                $plan.Error = "$($group.Name): $($options.TargetMB) MB is too small for $([TimeSpan]::FromSeconds([double]$offset).ToString('h\:mm\:ss')) of video (the audio alone needs $audioKbps kbit/s), at least $minimumMB MB."
            }
        }

        # Encoder: the GPU for every part of the file (see Invoke-MergeGroup, "Video headers"); the CPU decodes some videos for it
        $useGpu = $options.UseGpu -and ($options.Mode -in @("Reduce", "SpeedUp"))
        if ($useGpu) {
            $cpuDecodeTexts = @()
            foreach ($part in $parts) {
                $reason = Get-MergeCpuDecodeReason -videoInfo $part.Info -format $format
                $part.CpuDecode = [bool]$reason
                if ($reason) {
                    $cpuDecodeTexts += "$($part.Title): $reason"
                }
            }
            if ($cpuDecodeTexts.Count -gt 0) {
                $plan.CpuDecodeText = "Decoded and scaled on the CPU, encoded on the GPU: $($cpuDecodeTexts -join '; ')"
            }
        }
        $plan.TagBt709 = ($options.Mode -ne "Lossless") -and [bool]($infos | Where-Object { $_.HdrType })
        Set-MergePartCommands -plan $plan -options $options -useGpu $useGpu
        $plans += $plan
    }
    return ,$plans
}

# The video headers of an MP4 file as hex text. HEVC: the parameter sets VPS, SPS and PPS.
# They are in the hvcC box of the file, which ffprobe shows as "extradata" (a hex dump, "00000000: 0101 6000 ...").
# hvcC: 22 bytes of general values, byte 22 = number of arrays; each array: NAL type (low 6 bits), number of NAL units
# (2 bytes), then each NAL unit: length (2 bytes) and its bytes. Types 32, 33, 34 = VPS, SPS, PPS. Other NAL units
# in hvcC (SEI messages, e.g. the x265 version text) do not change how the video decodes, they are not compared.
# AV1 (the av1C box starts with byte 0x81, hvcC with 0x01): "av1" and the fields of the sequence header without the level,
# which may differ (it depends on the frame rate of the part): every keyframe has its own sequence header (AV1 specification
# 7.5), so a decoder reads the level of each part.
function Get-VideoHeaders {
    param (
        [string]$filename
    )
    $dump = ffprobe -v error -select_streams v:0 -show_entries stream=extradata -show_data -of default "$filename" | Out-String
    $hex = (([regex]::Matches($dump, "(?m)^[0-9a-f]{8}: ((?:[0-9a-f]{2,4} )+)") | ForEach-Object { $_.Groups[1].Value }) -join "").Replace(" ", "")
    if ($hex.StartsWith("81")) {
        $fields = Get-VideoHeaderFields -filename $filename
        return "av1 " + (($fields.Keys | Where-Object { $_ -notmatch "^(obu_size|trailing_.*)$" } | ForEach-Object { "$_=$($fields[$_])" }) -join " ")
    }
    if ($hex.Length -lt 46) {
        return ""
    }
    $byteAt = { param($index) [Convert]::ToInt32($hex.Substring($index * 2, 2), 16) }
    $parameterSets = @()
    $position = 23
    $arrayCount = & $byteAt 22
    for ($array = 0; $array -lt $arrayCount; $array++) {
        $nalType = (& $byteAt $position) -band 0x3F
        $nalCount = (& $byteAt ($position + 1)) * 256 + (& $byteAt ($position + 2))
        $position += 3
        for ($nal = 0; $nal -lt $nalCount; $nal++) {
            $length = (& $byteAt $position) * 256 + (& $byteAt ($position + 1))
            if ($nalType -in @(32, 33, 34)) {
                $parameterSets += $hex.Substring(($position + 2) * 2, $length * 2)
            }
            $position += 2 + $length
        }
    }
    return ($parameterSets -join " ")
}

# The command that joins the parts into the output file
#   -f concat with the list file: the parts one after the other, each starting exactly at the sum of the durations before it
#   input 1 = chapters file, inputs 2, 3 ... = merged subtitles (embedded as mov_text, the only text subtitle format of MP4)
#   -c:v copy (the parts are already HEVC or AV1), audio encoded once (options.AudioArgs: AAC or Opus, mono or stereo)
#   -map_metadata 1: file metadata from the chapters file, which has none (-map_metadata -1 would also drop the chapter titles)
#   -movie_timescale 1000: the chapter track of the MP4 uses the movie timescale. FFmpeg 9 chooses it from the other tracks,
#   e.g. 48,000,000 per second, and a chapter longer than 2^31 of these units (here 44 s) does not fit: the chapter track
#   was left out (tested with 44.1 and 48 kHz audio). 1000 (milliseconds, the old default) fits chapters of up to 24 days.
function Get-MergeJoinCommand {
    param (
        [hashtable]$plan,
        [hashtable]$options,
        [string]$listFilename,
        [string]$chaptersFilename,
        [object[]]$subtitleFiles,
        [string]$outputFilename
    )
    $inputArgs = "-f concat -safe 0 -i `"$listFilename`" -i `"$chaptersFilename`""
    $mapArgs = "-map 0:v"
    $codecArgs = "-c:v copy"
    if ($options.WithAudio) {
        $mapArgs += " -map 0:a"
        $codecArgs += " $($options.AudioArgs)"
    }
    $subtitleArgs = ""
    for ($i = 0; $i -lt $subtitleFiles.Count; $i++) {
        $inputArgs += " -i `"$($subtitleFiles[$i].Path)`""
        $mapArgs += " -map $($i + 2):s"
        $subtitleArgs += " -metadata:s:s:$i language=$(Get-Mp4LanguageCode -label $subtitleFiles[$i].Label)"
        if ($subtitleFiles[$i].Label -ne "und") {
            # The label as track name: "title" (MP4 "name" box) and "handler_name" (shown by many Windows players)
            $subtitleArgs += " -metadata:s:s:$i title=`"$($subtitleFiles[$i].Label)`" -metadata:s:s:$i handler_name=`"$($subtitleFiles[$i].Label)`""
        }
    }
    if ($subtitleFiles.Count -gt 0) {
        $subtitleArgs = "-c:s mov_text$subtitleArgs"
    }
    return "ffmpeg $inputArgs $mapArgs -map_metadata 1 -map_chapters 1 $codecArgs $subtitleArgs -metadata title=`"$($plan.Name)`" $(Get-VideoTagArgs -codec $options.Codec) -movie_timescale 1000 -movflags +faststart `"$outputFilename`""
}

# Deletes the files the merge made in the parts folder, then the folder if it is empty (other files are never deleted)
function Remove-MergeParts {
    param (
        [string]$partsFolder
    )
    if (-not (Test-Path -LiteralPath $partsFolder)) {
        return
    }
    $patterns = @("part_*.mp4", "part_*.key.txt", "part_*.log*", "sub_*.vtt", "subtitles_*.vtt", "parts.txt", "chapters.txt")
    foreach ($file in (Get-ChildItem -LiteralPath $partsFolder -File)) {
        if ($patterns | Where-Object { $file.Name -like $_ }) {
            Remove-Item -LiteralPath $file.FullName -Force
        }
    }
    if (-not (Get-ChildItem -LiteralPath $partsFolder -Force)) {
        Remove-Item -LiteralPath $partsFolder -Force
    }
}

# Sum of the durations of the videos in seconds
function Get-TotalDuration {
    param (
        [object[]]$videoInfos
    )
    $totalSeconds = [decimal]0
    foreach ($info in $videoInfos) {
        $totalSeconds += $info.Duration
    }
    return $totalSeconds
}

# Lossless size estimate for a merge, with Get-LosslessVideoEstimateMB of ReduceVideoQuality.ps1 (no file is written):
# the first, middle and last video are test-encoded (each: 3 parts of 5 s, or the whole video if it is 15 s or shorter),
# their estimated size per second of video is used for the whole duration; plus the audio. Returns the estimate in MB,
# or -1 if no video could be test-encoded.
# Videos with $ or ` in the path are not used as samples: Get-LosslessVideoEstimateMB runs ffmpeg with Invoke-Expression,
# where these characters change the file name.
function Get-MergeLosslessEstimateMB {
    param (
        [object[]]$videoInfos,
        [hashtable]$options
    )
    $usableInfos = @($videoInfos | Where-Object { -not ($_.Path.Contains('$') -or $_.Path.Contains('`')) })
    if ($usableInfos.Count -eq 0) {
        return -1
    }
    $sampleNumbers = @(0, [math]::Floor(($usableInfos.Count - 1) / 2), ($usableInfos.Count - 1)) | Select-Object -Unique
    $sampleInfos = @($sampleNumbers | ForEach-Object { $usableInfos[$_] })
    $filterArgs = ""
    if ($options.Fps.Filter) {
        $filterArgs = "-vf `"$($options.Fps.Filter)`""
    }
    $sampleMB = 0
    $sampleSeconds = 0
    foreach ($info in $sampleInfos) {
        $seconds = [int][math]::Floor($info.Duration)
        $sampleMB += Get-LosslessVideoEstimateMB -filename $info.Path -duration $seconds -filterArgs $filterArgs -fpsArgs $options.Fps.Args -preset $options.Preset
        $sampleSeconds += $seconds
    }
    $totalSeconds = Get-TotalDuration -videoInfos $videoInfos
    if ($sampleMB -le 0 -or $sampleSeconds -le 0) {
        return -1
    }
    $videoMB = $sampleMB / $sampleSeconds * $totalSeconds
    $audioMB = 0
    if ($options.WithAudio) {
        $audioMB = $options.AudioKbps * $totalSeconds / 8 / 1000
    }
    return ($videoMB + $audioMB)
}

# "1 video", "2 videos"
function Format-VideoCount {
    param (
        [int]$count
    )
    if ($count -eq 1) {
        return "1 video"
    }
    return "$count videos"
}

# $true if the path is the folder itself or inside it (e.g. an output folder inside the library), not case-sensitive
function Test-PathInsideFolder {
    param (
        [string]$path,
        [string]$folder
    )
    return (($path.TrimEnd("\") + "\").StartsWith($folder.TrimEnd("\") + "\", [System.StringComparison]::OrdinalIgnoreCase))
}

# h:mm:ss, e.g. 1:05:09; the hours go past 23, e.g. 30:00:00 for 30 hours
function Format-Duration {
    param (
        [decimal]$seconds
    )
    $time = [TimeSpan]::FromSeconds([math]::Round([double]$seconds))
    return "{0}:{1:mm\:ss}" -f [math]::Floor($time.TotalHours), $time
}

# $true if the part was made in an earlier run from the same source file with the same commands (it is used again)
function Test-MergePartDone {
    param (
        [hashtable]$part
    )
    return ((Test-Path -LiteralPath $part.PartPath) -and (Test-Path -LiteralPath $part.KeyPath) -and
            ([System.IO.File]::ReadAllText($part.KeyPath) -eq $part.Key))
}

# Part work of one part in seconds: its duration, 2-pass twice its duration
function Get-MergePartWorkSeconds {
    param (
        [hashtable]$part
    )
    if ($part.Commands.Kind -eq "TwoPass") {
        return 2 * [double]$part.DurationSeconds
    }
    return [double]$part.DurationSeconds
}

# Part work in seconds of the parts that still have to be made (not Test-MergePartDone)
function Get-MergePartWorkLeft {
    param (
        [object[]]$parts
    )
    $workLeft = 0.0
    foreach ($part in $parts) {
        if (-not (Test-MergePartDone -part $part)) {
            $workLeft += Get-MergePartWorkSeconds -part $part
        }
    }
    return $workLeft
}

# The counters of the time estimate for all output files of one merge, made before the first part.
# Synchronized: in the window the background work changes them and the window timer reads them.
function New-MergeProgress {
    param (
        [object[]]$plans
    )
    $partWorkLeft = 0.0
    $joinWorkLeft = 0.0
    foreach ($plan in $plans) {
        $partWorkLeft += Get-MergePartWorkLeft -parts $plan.Parts
        $joinWorkLeft += [double]$plan.TotalSeconds
    }
    return [hashtable]::Synchronized(@{
        PartWorkLeft  = $partWorkLeft
        PartWorkDone  = 0.0
        PartTime      = 0.0
        JoinWorkLeft  = $joinWorkLeft
        JoinWorkDone  = 0.0
        JoinTime      = 0.0
        RunningKind   = ""                    # "Part" or "Join" while one is made, otherwise ""
        RunningStart  = [datetime]::MinValue  # when the running part or join started
        RunningOffset = 0.0                   # part work of the running part already done (2-pass: pass 1 while pass 2 runs)
    })
}

# Marks a part or join ($kind "Part" or "Join") as started now
function Start-MergeWork {
    param (
        [hashtable]$progress,
        [string]$kind
    )
    $progress.RunningOffset = 0.0
    $progress.RunningStart = Get-Date
    $progress.RunningKind = $kind
}

# Counts the running part or join as done
function Complete-MergeWork {
    param (
        [hashtable]$progress,
        [double]$workSeconds
    )
    $seconds = ((Get-Date) - $progress.RunningStart).TotalSeconds
    if ($progress.RunningKind -eq "Part") {
        $progress.PartWorkLeft = [math]::Max(0, $progress.PartWorkLeft - $workSeconds)
        $progress.PartWorkDone += $workSeconds
        $progress.PartTime += $seconds
    } elseif ($progress.RunningKind -eq "Join") {
        $progress.JoinWorkLeft = [math]::Max(0, $progress.JoinWorkLeft - $workSeconds)
        $progress.JoinWorkDone += $workSeconds
        $progress.JoinTime += $seconds
    }
    $progress.RunningKind = ""
}

# Total seconds left, or -1 while the part speed is not known yet
#   runningDoneSeconds: how far the running ffmpeg is, in seconds of output video (0 if not known)
function Get-MergeSecondsLeft {
    param (
        [hashtable]$progress,
        [double]$runningDoneSeconds
    )
    $partWorkLeft = $progress.PartWorkLeft
    $partWorkDone = $progress.PartWorkDone
    $partTime = $progress.PartTime
    $joinWorkLeft = $progress.JoinWorkLeft
    $joinWorkDone = $progress.JoinWorkDone
    $joinTime = $progress.JoinTime
    if ($progress.RunningKind) {
        $runningWork = $progress.RunningOffset + $runningDoneSeconds
        $runningTime = ((Get-Date) - $progress.RunningStart).TotalSeconds
        if ($progress.RunningKind -eq "Part") {
            $partWorkLeft -= $runningWork
            $partWorkDone += $runningWork
            $partTime += $runningTime
        } else {
            $joinWorkLeft -= $runningWork
            $joinWorkDone += $runningWork
            $joinTime += $runningTime
        }
    }

    $secondsLeft = 0.0
    if ($partWorkLeft -gt 0) {
        if ($partTime -lt 10 -or $partWorkDone -le 0) {
            return -1
        }
        $secondsLeft += $partWorkLeft / ($partWorkDone / $partTime)
    }
    $joinSpeed = 80
    if ($joinTime -ge 10 -and $joinWorkDone -gt 0) {
        $joinSpeed = $joinWorkDone / $joinTime
    }
    if ($joinWorkLeft -gt 0) {
        $secondsLeft += $joinWorkLeft / $joinSpeed
    }
    return $secondsLeft
}

# Makes one output file from its plan (see Get-MergePlan): parts, subtitles, chapters, join, then deletes the parts.
# progress: the counters of the total time left (New-MergeProgress)
# headersRedone: set when this function calls itself after making parts of an earlier run again (step 2), so that
# happens only once
# Returns Status ("Done", "Failed", "Cancelled"), Message, OutputFilename, SubtitleFilenames
function Invoke-MergeGroup {
    param (
        [hashtable]$plan,
        [hashtable]$options,
        [hashtable]$progress,
        [switch]$headersRedone
    )
    $partsFolder = $plan.PartsFolder
    [void][System.IO.Directory]::CreateDirectory($partsFolder)
    $partCount = $plan.Parts.Count

    # 1. Parts
    $cpuEncoder = Get-VideoEncoderName -useGpu $false -codec $options.Codec
    $encoderText = "CPU ($cpuEncoder)"
    if ($plan.UseGpu) {
        $encoderText = "GPU ($(Get-VideoEncoderName -useGpu $true -codec $options.Codec))"
    }
    Write-MergeLog "$($plan.Name).mp4: $(Format-VideoCount -count $partCount), encoder $encoderText"
    if ($plan.CpuDecodeText) {
        Write-MergeLog "    $($plan.CpuDecodeText)"
    }
    if ($plan.BitrateText) {
        Write-MergeLog "    $($plan.BitrateText)"
    }
    $partIndex = 0
    while ($partIndex -lt $partCount) {
        $part = $plan.Parts[$partIndex]
        if (Test-MergeCancelled) {
            return @{ Status = "Cancelled"; Message = "Cancelled. The finished parts are kept in $partsFolder (run the same merge again to continue)." }
        }
        $stepText = "Part $($part.Number) of $($partCount): $($part.Title)"
        if (Test-MergePartDone -part $part) {
            if ($part.MadeInThisRun) {
                Write-MergeLog "$stepText - already made, used again."
            } else {
                Write-MergeLog "$stepText - already made in an earlier run, used again."
            }
            $partIndex++
            continue
        }
        foreach ($oldFile in @($part.PartPath, $part.KeyPath, $part.TempPath)) {
            if (Test-Path -LiteralPath $oldFile) {
                Remove-Item -LiteralPath $oldFile -Force
            }
        }
        $secondsLeft = Get-MergeSecondsLeft -progress $progress -runningDoneSeconds 0
        if ($secondsLeft -ge 0) {
            Write-MergeLog "$stepText (total: about $(Format-Duration -seconds $secondsLeft) left)"
        } else {
            Write-MergeLog $stepText
        }

        Start-MergeWork -progress $progress -kind "Part"
        $commands = $part.Commands
        if ($commands.Kind -eq "TwoPass") {
            $exitCode = Invoke-MergeFfmpeg -command $commands.Pass1Command -stepText "$stepText, pass 1 of 2, CPU ($cpuEncoder)" -totalSeconds $part.DurationSeconds -workingDirectory $partsFolder
            if ($exitCode -eq 0 -and -not (Test-MergeCancelled)) {
                $progress.RunningOffset = [double]$part.DurationSeconds
                $exitCode = Invoke-MergeFfmpeg -command $commands.Pass2Command -stepText "$stepText, pass 2 of 2, CPU ($cpuEncoder)" -totalSeconds $part.DurationSeconds -workingDirectory $partsFolder
            }
            foreach ($statsFile in (Get-ChildItem -LiteralPath $partsFolder -File -Filter "$($part.StatsFilename)*")) {
                Remove-Item -LiteralPath $statsFile.FullName -Force
            }
        } else {
            $exitCode = Invoke-MergeFfmpeg -command $commands.Command -stepText "$stepText, $encoderText" -totalSeconds $part.DurationSeconds -workingDirectory $partsFolder
        }

        # Full QSV transcode failed: this part again, the CPU decodes and the GPU encodes. If that fails too: all parts of one
        # file must come from the same encoder, so the whole file is made on the CPU (parts made on the GPU before have
        # another key now, so they are made again)
        if ($plan.UseGpu -and -not (Test-MergeCancelled)) {
            $gpuError = ""
            if ($exitCode -ne 0) {
                $gpuError = "GPU encode failed (ffmpeg exit code $exitCode)"
            } elseif (-not (Test-OutputHasVideo -outputFilename $part.TempPath)) {
                $gpuError = "GPU encode wrote no video frames"
            }
            if ($gpuError -and -not $part.CpuDecode) {
                Write-MergeLog "$gpuError, trying again: the CPU decodes, the GPU encodes."
                $part.CpuDecode = $true
                Set-MergePartCommands -plan $plan -options $options -useGpu $true
                $progress.RunningKind = ""
                continue
            }
            if ($gpuError) {
                Write-MergeLog "$gpuError, switching to full software transcode ($cpuEncoder) for all parts of this file (all parts of one file must come from the same encoder)."
                if (Test-Path -LiteralPath $part.TempPath) {
                    Remove-Item -LiteralPath $part.TempPath -Force
                }
                # Time estimate: count the part work of this file again (with the new commands no part of it is done,
                # except CPU parts of an earlier run), and measure the speed again (the GPU speed says nothing about the CPU)
                $partWorkBefore = Get-MergePartWorkLeft -parts $plan.Parts[$partIndex..($partCount - 1)]
                Set-MergePartCommands -plan $plan -options $options -useGpu $false
                $progress.PartWorkLeft += (Get-MergePartWorkLeft -parts $plan.Parts) - $partWorkBefore
                $progress.PartWorkDone = 0.0
                $progress.PartTime = 0.0
                $progress.RunningKind = ""
                $encoderText = "CPU ($cpuEncoder)"
                $partIndex = 0
                continue
            }
        }

        if ((Test-MergeCancelled) -or $exitCode -ne 0) {
            if (Test-Path -LiteralPath $part.TempPath) {
                Remove-Item -LiteralPath $part.TempPath -Force
            }
            if (Test-MergeCancelled) {
                return @{ Status = "Cancelled"; Message = "Cancelled. The finished parts are kept in $partsFolder (run the same merge again to continue)." }
            }
            return @{ Status = "Failed"; Message = "Failed: ffmpeg exit code $exitCode at part $($part.Number) ($($part.Info.Path)), see the log. The finished parts are kept in $partsFolder." }
        }
        Rename-Item -LiteralPath $part.TempPath -NewName (Split-Path $part.PartPath -Leaf)
        Write-MergeTextFile -path $part.KeyPath -text $part.Key
        $part.MadeInThisRun = $true
        Complete-MergeWork -progress $progress -workSeconds (Get-MergePartWorkSeconds -part $part)
        $partIndex++
    }

    # 2. Video headers: the join copies the video of the parts, and an MP4 file has one set of video headers (HEVC: VPS, SPS,
    #    PPS; AV1: the sequence header), the one of the first part. A part with other headers would not decode (tested: GPU and
    #    CPU parts mixed in one file give a broken picture from the first CPU part on). So all parts must have the headers of the first part.
    #    Repaired automatically: other colour fields (sources with and without colour tags) are rewritten without
    #    encoding again; parts of an earlier run with other headers (FFmpeg or GPU driver update) are made again once.
    $differentParts = @(Get-MergePartsWithOtherHeaders -parts $plan.Parts)
    if ($differentParts.Count -gt 0) {
        $differentCount = $differentParts.Count
        Write-MergeLog "Video headers: $(Format-VideoCount -count $differentCount) with other headers than part 1, writing the colour and frame rate fields of part 1 into them (no new encode)..."
        $differentParts = @(Repair-MergePartColourFields -parts $plan.Parts -differentParts $differentParts)
        if (Test-MergeCancelled) {
            return @{ Status = "Cancelled"; Message = "Cancelled. The finished parts are kept in $partsFolder (run the same merge again to continue)." }
        }
        if ($differentParts.Count -eq 0) {
            Write-MergeLog "Video headers: all $differentCount made equal to part 1 (only colour, frame rate or level fields differed)."
        } else {
            Write-MergeLog "Video headers: $($differentCount - $differentParts.Count) of $differentCount made equal to part 1; the other $($differentParts.Count) differ in other fields too."
        }
    }
    if ($differentParts.Count -gt 0 -and -not $headersRedone) {
        $staleParts = @(Get-MergeStaleParts -parts $plan.Parts)
        if ($staleParts.Count -gt 0) {
            Write-MergeLog "Video headers: parts made in an earlier run have other headers than the parts made now (FFmpeg or GPU driver changed), making them again: $(Format-VideoCount -count $staleParts.Count)."
            foreach ($part in $staleParts) {
                foreach ($oldFile in @($part.PartPath, $part.KeyPath)) {
                    if (Test-Path -LiteralPath $oldFile) {
                        Remove-Item -LiteralPath $oldFile -Force
                    }
                }
                $progress.PartWorkLeft += Get-MergePartWorkSeconds -part $part
            }
            return Invoke-MergeGroup -plan $plan -options $options -progress $progress -headersRedone
        }
    }
    if ($differentParts.Count -gt 0) {
        $part = $differentParts[0]
        return @{ Status = "Failed"; Message = "Failed: part $($part.Number) ($($part.Title)) has other video headers than part 1 that could not be made equal automatically, joining them would give a broken video. Delete the folder $partsFolder and run the merge again." }
    }

    # 3. Subtitles: each label becomes one merged WebVTT file; other formats are converted to WebVTT first (ffmpeg)
    $subtitleFiles = @()
    if ($options.SubtitleMode -ne "none") {
        $ratio = [decimal]1
        if ($options.Mode -eq "SpeedUp") {
            $ratio = [decimal]$options.Ratio
        }
        $labelNumber = 0
        foreach ($label in $plan.SubtitleLabels) {
            $labelNumber++
            $partSubtitles = @()
            foreach ($part in $plan.Parts) {
                $vttPath = ""
                $source = $part.Subtitles[$label]
                if ($source -and $source.Kind -eq "vtt") {
                    $vttPath = $source.Path
                } elseif ($source) {
                    $vttPath = Join-Path $partsFolder ("sub_{0:D4}_{1}.vtt" -f $part.Number, $labelNumber)
                    $charsetArgs = ""
                    if ($source.Kind -ne "track" -and -not (Test-Utf8File -path $source.Path)) {
                        $charsetArgs = "-sub_charenc $([System.Text.Encoding]::Default.WebName)"
                    }
                    $trackArgs = ""
                    if ($source.Kind -eq "track") {
                        $trackArgs = "-map 0:s:$($source.TrackNumber)"
                    }
                    $exitCode = Invoke-MergeFfmpeg -command "ffmpeg -y $charsetArgs -i `"$($source.Path)`" $trackArgs -c:s webvtt -f webvtt `"$vttPath`"" -stepText "Subtitles: converting to WebVTT" -totalSeconds 0 -workingDirectory $partsFolder
                    if ($exitCode -ne 0) {
                        Write-MergeLog "Subtitle could not be converted (ffmpeg exit code $exitCode), part $($part.Number) has no '$label' subtitles: $($source.Path)"
                        $vttPath = ""
                    }
                }
                $partSubtitles += @{ VttPath = $vttPath; OffsetSeconds = $part.OffsetSeconds; DurationSeconds = $part.DurationSeconds }
            }
            $mergedPath = Join-Path $partsFolder "subtitles_$labelNumber.vtt"
            $cueCount = Write-MergedSubtitles -partSubtitles $partSubtitles -ratio $ratio -path $mergedPath
            Write-MergeLog "Subtitles '$label': $cueCount cues."
            $subtitleFiles += @{ Label = $label; Path = $mergedPath }
        }
    }

    # 4. Chapters, list of parts, join
    $chaptersFilename = Join-Path $partsFolder "chapters.txt"
    Write-MergeChapters -parts $plan.Parts -path $chaptersFilename
    $listFilename = Join-Path $partsFolder "parts.txt"
    $listText = ($plan.Parts | ForEach-Object { "file '$(Split-Path $_.PartPath -Leaf)'`nduration $($_.DurationText)`n" }) -join ""
    Write-MergeTextFile -path $listFilename -text $listText

    $subtitleEndings = @()
    if ($options.SubtitleMode -in @("separate", "both")) {
        $subtitleEndings = @($subtitleFiles | ForEach-Object { Get-SubtitleFileEnding -label $_.Label })
    }
    $outputBase = Get-FreeMergeOutputBase -outputFolder (Split-Path $partsFolder -Parent) -name $plan.Name -subtitleFileEndings $subtitleEndings
    $outputFilename = "$outputBase.mp4"
    $embeddedSubtitles = @()
    if ($options.SubtitleMode -in @("embed", "both")) {
        $embeddedSubtitles = $subtitleFiles
    }
    $joinCommand = Get-MergeJoinCommand -plan $plan -options $options -listFilename $listFilename -chaptersFilename $chaptersFilename -subtitleFiles $embeddedSubtitles -outputFilename $outputFilename
    Start-MergeWork -progress $progress -kind "Join"
    $exitCode = Invoke-MergeFfmpeg -command $joinCommand -stepText "Joining $partCount parts" -totalSeconds $plan.TotalSeconds -workingDirectory $partsFolder
    if ((Test-MergeCancelled) -or $exitCode -ne 0) {
        if (Test-Path -LiteralPath $outputFilename) {
            Remove-Item -LiteralPath $outputFilename -Force
        }
        if (Test-MergeCancelled) {
            return @{ Status = "Cancelled"; Message = "Cancelled while joining. The finished parts are kept in $partsFolder (run the same merge again to continue)." }
        }
        return @{ Status = "Failed"; Message = "Failed: joining the parts, ffmpeg exit code $exitCode, see the log. The parts are kept in $partsFolder." }
    }
    Complete-MergeWork -progress $progress -workSeconds $plan.TotalSeconds

    # 5. Separate subtitle files next to the output, then delete the parts
    $subtitleFilenames = @()
    if ($options.SubtitleMode -in @("separate", "both")) {
        foreach ($subtitleFile in $subtitleFiles) {
            $subtitleFilename = $outputBase + (Get-SubtitleFileEnding -label $subtitleFile.Label)
            Copy-Item -LiteralPath $subtitleFile.Path -Destination $subtitleFilename
            $subtitleFilenames += $subtitleFilename
        }
    }
    Remove-MergeParts -partsFolder $partsFolder
    return @{ Status = "Done"; Message = "Done: $outputFilename"; OutputFilename = $outputFilename; SubtitleFilenames = $subtitleFilenames }
}

# The parts whose video headers (Get-VideoHeaders) differ from those of the first part.
function Get-MergePartsWithOtherHeaders {
    param (
        [object[]]$parts
    )
    $firstHeaders = Get-VideoHeaders -filename $parts[0].PartPath
    return @($parts | Where-Object { (Get-VideoHeaders -filename $_.PartPath) -ne $firstHeaders })
}

# The fields of the video headers of an MP4 file (HEVC: VPS, SPS, PPS; AV1: sequence header), as name = value.
# Read with the ffmpeg bitstream filter trace_headers (ffmpeg-bitstream-filters documentation), which prints every header
# field as "[trace_headers @ ...] <bit position> <name> <bits> = <value>"; the headers of the file come before the first
# "Packet:" line. Every name once, its first value; names with an index are left out, e.g. "seq_level_idx[0]" (the AV1 level).
# A field the headers do not have is not in the result (H.265 writes video_format and video_full_range_flag only with
# video_signal_type_present_flag, the three colours only with colour_description_present_flag). HEVC has the chroma position
# twice (top and bottom field, the same here), hevc_metadata sets both with one option, so it is one field here too.
function Get-VideoHeaderFields {
    param (
        [string]$filename
    )
    $fields = [ordered]@{}
    foreach ($line in (ffmpeg -hide_banner -v info -i "$filename" -map 0:v:0 -c copy -bsf:v trace_headers -frames:v 1 -f null - 2>&1)) {
        $text = "$line"
        if ($text -match '^\[trace_headers @ [^\]]+\] Packet:') {
            break
        }
        if ($text -match '^\[trace_headers @ [^\]]+\] +\d+ +(\w+) +[01]+ = (\d+)$') {
            $value = [long]$Matches[2]
            $name = $Matches[1] -replace "_top_field$", ""
            if (-not $fields.Contains($name)) {
                $fields[$name] = $value
            }
        }
    }
    return $fields
}

# Writes the part again with other colour fields in its video headers: stream copy with hevc_metadata or av1_metadata
# (ffmpeg-bitstream-filters documentation), so every frame and the audio stay exactly as they are, only the header fields change.
# The new file replaces the part only if ffmpeg succeeded and, when $mustMatch is given, its video headers are then equal to
# $mustMatch (Get-VideoHeaders text); otherwise the part stays as it was. Returns $true if the part was replaced.
function Set-MergePartColourFields {
    param (
        [hashtable]$part,
        [string]$bitstreamFilter,
        [string]$mustMatch
    )
    $tempPath = $part.PartPath -replace '\.mp4$', '.headers.mp4'
    $tagArgs = @()
    if ($bitstreamFilter.StartsWith("hevc")) {
        $tagArgs = @("-tag:v", "hvc1")
    }
    ffmpeg -hide_banner -v error -y -i "$($part.PartPath)" -map 0 -c copy -bsf:v $bitstreamFilter -map_metadata -1 $tagArgs "$tempPath"
    $replaced = ($LASTEXITCODE -eq 0) -and (Test-Path -LiteralPath $tempPath)
    if ($replaced -and $mustMatch) {
        $replaced = ((Get-VideoHeaders -filename $tempPath) -eq $mustMatch)
    }
    if ($replaced) {
        Move-Item -LiteralPath $tempPath -Destination $part.PartPath -Force
    } elseif (Test-Path -LiteralPath $tempPath) {
        Remove-Item -LiteralPath $tempPath -Force
    }
    return $replaced
}

# Makes the colour fields of the video headers of the parts equal to those of part 1, without encoding again
# (a few seconds a part). Returns the parts that still have other headers than part 1 afterwards.
# Why: libx265 and hevc_qsv copy the colour tags of the source into the headers. A source with tags (e.g. "tv, bt709")
# gives a part with a colour description, a source without tags gives a part without one, and the join needs the same
# headers in every part (Invoke-MergeGroup, step 2). Found on a real library: 186 videos had no colour tags
# (GPU, hevc_qsv); the only difference was colour_description_present_flag 0 instead of 1 with colours 1 (BT.709).
# The colour fields do not change how a picture decodes, and the joined file shows every part with the headers of part 1
# anyway, so the viewer sees the same video as with a successful join.
# The chroma position too: an encoder writes it only if the source has it (e.g. not for VP8 in WebM).
# A field part 1 does not have gets its default (H.265 section E.3.1: video_format 5, video_full_range_flag 0, colours
# 2 = unspecified, chroma position 0; AV1: colours 2, color_range 0, chroma_sample_position 0), which means the same as not
# having it. Then part 1 is written again with it, and all other parts too (the parts that had the same headers as part 1
# have no such field either).
# HEVC also has the frame rate and the level (it depends on the frame rate) in the headers. FPS "VFR" keeps the frame rate of
# every video, so they can differ: the frame rate of part 1 (players use the frame times of the MP4 file, not this value) and
# the highest level of all parts are written.
# differentParts: the parts with other headers than part 1 (Get-MergePartsWithOtherHeaders)
function Repair-MergePartColourFields {
    param (
        [object[]]$parts,
        [object[]]$differentParts
    )
    $filterName = "hevc_metadata"
    $defaults = [ordered]@{ video_format = 5; video_full_range_flag = 0; colour_primaries = 2; transfer_characteristics = 2; matrix_coefficients = 2; chroma_sample_loc_type = 0 }
    $isAv1 = (Get-VideoHeaders -filename $parts[0].PartPath).StartsWith("av1")
    if ($isAv1) {
        $filterName = "av1_metadata"
        $defaults = [ordered]@{ color_primaries = 2; transfer_characteristics = 2; matrix_coefficients = 2; color_range = 0; chroma_sample_position = 0 }
    }
    $firstFields = Get-VideoHeaderFields -filename $parts[0].PartPath
    $settings = @()
    foreach ($name in $defaults.Keys) {
        $value = $defaults[$name]
        if ($firstFields.Contains($name)) {
            $value = $firstFields[$name]
        }
        $settings += "$name=$value"
    }
    $rewriteAll = @($defaults.Keys | Where-Object { -not $firstFields.Contains($_) }).Count -gt 0
    if (-not $isAv1) {
        $rate = "$($firstFields["vui_time_scale"])/$($firstFields["vui_num_units_in_tick"])"
        $otherRate = $false
        $level = $firstFields["general_level_idc"]
        foreach ($part in $differentParts) {
            $partFields = Get-VideoHeaderFields -filename $part.PartPath
            $partLevel = $partFields["general_level_idc"]
            if ($partLevel -gt $level) {
                $level = $partLevel
                $rewriteAll = $true
            }
            if ("$($partFields["vui_time_scale"])/$($partFields["vui_num_units_in_tick"])" -ne $rate) {
                $otherRate = $true
            }
        }
        # tick_rate also writes the frame rate into the VPS, where libx265 has none, so part 1 needs it too
        if ($otherRate -and $rate -ne "/") {
            $settings += "tick_rate=$rate"
            $rewriteAll = $true
        }
        if ($level) {
            $settings += "level=$level"
        }
    }
    $bitstreamFilter = "$filterName=" + ($settings -join ":")

    $partsToWrite = $differentParts
    if ($rewriteAll) {
        if (-not (Set-MergePartColourFields -part $parts[0] -bitstreamFilter $bitstreamFilter -mustMatch "")) {
            return $differentParts
        }
        $partsToWrite = $parts[1..($parts.Count - 1)]
    }
    $firstHeaders = Get-VideoHeaders -filename $parts[0].PartPath
    $stillDifferent = @()
    foreach ($part in $partsToWrite) {
        if (Test-MergeCancelled) {
            break
        }
        if ((Get-VideoHeaders -filename $part.PartPath) -eq $firstHeaders) {
            continue
        }
        if (-not (Set-MergePartColourFields -part $part -bitstreamFilter $bitstreamFilter -mustMatch $firstHeaders)) {
            $stillDifferent += $part
        }
    }
    return $stillDifferent
}

# Parts made in an earlier run whose video headers differ from those of the first part made in this run.
# Why: an FFmpeg or GPU driver update between two runs can change the headers the encoder writes; a part made again in
# this run gets the headers of the current encoder. Empty if no part was made in this run (then nothing tells which
# headers are the current ones).
function Get-MergeStaleParts {
    param (
        [object[]]$parts
    )
    $newParts = @($parts | Where-Object { $_.MadeInThisRun })
    if ($newParts.Count -eq 0) {
        return @()
    }
    $currentHeaders = Get-VideoHeaders -filename $newParts[0].PartPath
    return @($parts | Where-Object { (-not $_.MadeInThisRun) -and ((Get-VideoHeaders -filename $_.PartPath) -ne $currentHeaders) })
}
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
<Window
        xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStartupLocation="Manual"
        UseLayoutRounding="True"
        WindowStyle="SingleBorderWindow"
        Width="1100" Height="800"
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
                            <!-- A choice that does not fit the other answers (e.g. the Audio list): grey, cannot be picked -->
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="ItemBorder" Property="Opacity" Value="0.4"/>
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
                    <StackPanel VerticalAlignment="Center">
                        <TextBlock Text="HEVC Transcoder" FontSize="16" FontWeight="SemiBold"/>
                        <TextBlock Text="Output is always .mp4" FontSize="11" Opacity="0.7"/>
                    </StackPanel>
                </StackPanel>

                <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
                    <ToggleButton Name="ModeReduceTab"   Style="{StaticResource TabToggleButton}" Content="Reduce File Size"/>
                    <ToggleButton Name="ModeSpeedUpTab"  Style="{StaticResource TabToggleButton}" Content="Reduce with Speed Up"/>
                    <ToggleButton Name="ModeWhatsAppTab" Style="{StaticResource TabToggleButton}" Content="WhatsApp 180MB"/>
                    <ToggleButton Name="ModeMergeTab"    Style="{StaticResource TabToggleButton}" Content="Merge Library"/>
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
                                <MenuItem Name="EncoderCpuMenuItem"  Header="CPU only" IsCheckable="True"/>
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
        <!-- The tabs with one input video: the first 4 and "AV1 CPU (Beta)" -->
        <ScrollViewer Name="SingleVideoPanel" Grid.Row="1" VerticalScrollBarVisibility="Auto" Padding="18,4,6,0">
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
                        <TextBlock Name="Under180Text" Style="{StaticResource MutedText}" Foreground="{DynamicResource ProgressBarErrorColor}" FontWeight="SemiBold" Margin="2,0,0,8" Visibility="Collapsed"/>
                        <TextBlock Name="ModeDescriptionText" Style="{StaticResource MutedText}" Margin="2,0,0,12"/>
                        <WrapPanel Name="OptionsPanel">
                            <StackPanel Name="WhatsAppModeField" Style="{StaticResource Field}">
                                <TextBlock Text="Mode" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="WhatsAppModeCombo"/>
                            </StackPanel>
                            <StackPanel Name="TargetField" Style="{StaticResource Field}">
                                <TextBlock Text="Target size of the output file in MB (1 MB = 1,000,000 bytes)" Style="{StaticResource FieldLabel}"/>
                                <TextBox Name="TargetBox" Text="180"/>
                            </StackPanel>
                            <StackPanel Name="CodecField" Style="{StaticResource Field}">
                                <TextBlock Text="Codec" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="CodecCombo"/>
                            </StackPanel>
                            <StackPanel Name="RatioField" Style="{StaticResource Field}">
                                <TextBlock Text="Speed up ratio" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="RatioCombo"/>
                            </StackPanel>
                            <StackPanel Name="QualityField" Style="{StaticResource Field}">
                                <TextBlock Text="Video quality" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="QualityCombo"/>
                            </StackPanel>
                            <StackPanel Name="CustomCrfField" Style="{StaticResource Field}">
                                <TextBlock Name="CustomCrfLabel" Text="CRF value (1 to 51, higher value means more compression)" Style="{StaticResource FieldLabel}"/>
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
                            <StackPanel Name="ResolutionField" Style="{StaticResource Field}">
                                <TextBlock Text="Resolution" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="ResolutionCombo"/>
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
                            <StackPanel Name="MonoField" Style="{StaticResource Field}">
                                <TextBlock Text="Left and right are the same. Use mono?" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="MonoCombo"/>
                            </StackPanel>
                            <StackPanel Name="AudioTypeField" Style="{StaticResource Field}">
                                <TextBlock Text="Type of audio" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="AudioTypeCombo"/>
                            </StackPanel>
                            <StackPanel Name="AudioCodecField" Style="{StaticResource Field}">
                                <TextBlock Text="Audio" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="AudioCodecCombo"/>
                            </StackPanel>
                        </WrapPanel>
                        <TextBlock Name="AudioCheckText" Style="{StaticResource MutedText}" Margin="2,0,0,4" Visibility="Collapsed"/>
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

        <!-- The "Merge Library" tab: a folder of videos (same as Merger.ps1) -->
        <ScrollViewer Name="MergePanel" Grid.Row="1" VerticalScrollBarVisibility="Auto" Padding="18,4,6,0" Visibility="Collapsed">
            <StackPanel Margin="0,0,10,2">

                <!-- Library -->
                <Border Style="{StaticResource Card}">
                    <StackPanel>
                        <TextBlock Text="INPUT LIBRARY" Style="{StaticResource SectionTitle}"/>
                        <TextBlock Style="{StaticResource MutedText}" Margin="2,0,0,10"
                                   Text="All videos of a folder and its subfolders, in human order (1. 2. ... 9. 10., not machine order), merged into 8-bit HEVC or AV1: one file, or one file per top-level folder, with a chapter for every video and the subtitles."/>
                        <Grid>
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="Auto"/>
                            </Grid.ColumnDefinitions>
                            <TextBox Name="MergeLibraryBox" Grid.Column="0" ToolTip="Type or paste the path of the library folder and press Enter"/>
                            <TextBlock Name="MergeLibraryPlaceholderText" Grid.Column="0" IsHitTestVisible="False" Margin="10,0,0,0" VerticalAlignment="Center"
                                       Style="{StaticResource MutedText}"
                                       Text="Type or paste a folder path and press Enter, click Browse, or drag a folder onto this window"
                                       Visibility="{Binding Text.IsEmpty, ElementName=MergeLibraryBox, Converter={StaticResource BoolToVisibility}}"/>
                            <Button Name="MergeBrowseButton" Grid.Column="1" Margin="8,0,0,0">
                                <StackPanel Orientation="Horizontal">
                                    <TextBlock FontFamily="Segoe MDL2 Assets" Text="&#xE838;" VerticalAlignment="Center" Margin="0,0,8,0" Foreground="{DynamicResource ButtonForegroundColor}"/>
                                    <TextBlock Text="Browse..." VerticalAlignment="Center" Foreground="{DynamicResource ButtonForegroundColor}"/>
                                </StackPanel>
                            </Button>
                        </Grid>
                        <TextBlock Name="MergeInfoText" Style="{StaticResource MutedText}" Margin="2,8,0,0" Text="No library selected."/>
                        <!-- The videos in merge order -->
                        <TextBox Name="MergeListBox" Height="150" Margin="0,8,0,0" IsReadOnly="True" TextWrapping="NoWrap"
                                 VerticalContentAlignment="Top" Padding="8,6" FontFamily="Consolas" FontSize="12"
                                 VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto" Visibility="Collapsed"/>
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
                                    <Run Name="MergeOutputFolderRun" Text="(the folder that contains the library)"/>
                                </TextBlock>
                                <TextBlock TextWrapping="Wrap" Margin="0,4,0,0">
                                    <Run Text="File names: " Foreground="{DynamicResource MutedForegroundColor}"/>
                                    <Run Name="MergeOutputFilesRun" Text="-"/>
                                </TextBlock>
                                <Button Name="MergeDefaultOutputButton" Style="{StaticResource LinkButton}" Content="Use the folder that contains the library" HorizontalAlignment="Left" Margin="0,6,0,0" Visibility="Collapsed"/>
                            </StackPanel>
                            <Button Name="MergeChangeOutputButton" Grid.Column="1" Margin="8,0,0,0" VerticalAlignment="Top">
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
                        <WrapPanel Name="MergeOptionsPanel">
                            <StackPanel Name="MergeModeField" Style="{StaticResource Field}">
                                <TextBlock Text="Merge mode" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="MergeModeCombo"/>
                            </StackPanel>
                            <StackPanel Name="MergeCodecField" Style="{StaticResource Field}">
                                <TextBlock Text="Codec" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="MergeCodecCombo"/>
                            </StackPanel>
                            <StackPanel Name="MergeOutputField" Style="{StaticResource Field}">
                                <TextBlock Text="Output" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="MergeOutputCombo"/>
                            </StackPanel>
                            <StackPanel Name="MergeSubtitleField" Style="{StaticResource Field}">
                                <TextBlock Text="Subtitles" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="MergeSubtitleCombo"/>
                            </StackPanel>
                            <StackPanel Name="MergeRatioField" Style="{StaticResource Field}">
                                <TextBlock Text="Speed up ratio" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="MergeRatioCombo"/>
                            </StackPanel>
                            <StackPanel Name="MergeQualityField" Style="{StaticResource Field}">
                                <TextBlock Text="Video quality" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="MergeQualityCombo"/>
                            </StackPanel>
                            <StackPanel Name="MergeTargetField" Style="{StaticResource Field}">
                                <TextBlock Text="Target size of each output file in MB (1 MB = 1,000,000 bytes)" Style="{StaticResource FieldLabel}"/>
                                <TextBox Name="MergeTargetBox" Text="180"/>
                            </StackPanel>
                            <StackPanel Name="MergePresetField" Style="{StaticResource Field}">
                                <TextBlock Text="Preset" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="MergePresetCombo"/>
                            </StackPanel>
                            <StackPanel Name="MergeResolutionField" Style="{StaticResource Field}">
                                <TextBlock Text="Resolution (the most common size of the videos)" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="MergeResolutionCombo"/>
                            </StackPanel>
                            <StackPanel Name="MergeFpsField" Style="{StaticResource Field}">
                                <TextBlock Name="MergeFpsLabel" Text="FPS" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="MergeFpsCombo"/>
                            </StackPanel>
                            <StackPanel Name="MergeVfrTypeField" Style="{StaticResource Field}">
                                <TextBlock Text="VFR type" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="MergeVfrTypeCombo"/>
                            </StackPanel>
                            <StackPanel Name="MergeAudioIncludeField" Style="{StaticResource Field}">
                                <TextBlock Text="Include audio" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="MergeAudioIncludeCombo"/>
                            </StackPanel>
                            <StackPanel Name="MergeMonoField" Style="{StaticResource Field}">
                                <TextBlock Text="Left and right are the same. Use mono?" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="MergeMonoCombo"/>
                            </StackPanel>
                            <StackPanel Name="MergeAudioTypeField" Style="{StaticResource Field}">
                                <TextBlock Text="Type of audio" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="MergeAudioTypeCombo"/>
                            </StackPanel>
                            <StackPanel Name="MergeAudioCodecField" Style="{StaticResource Field}">
                                <TextBlock Text="Audio" Style="{StaticResource FieldLabel}"/>
                                <ComboBox Name="MergeAudioCodecCombo"/>
                            </StackPanel>
                        </WrapPanel>
                        <TextBlock Name="MergeAudioCheckText" Style="{StaticResource MutedText}" Margin="2,0,0,4" Visibility="Collapsed"/>
                        <TextBlock Name="MergeNoteText" Style="{StaticResource MutedText}" Margin="2,0,0,4"/>

                        <!-- Encoder that will be used -->
                        <Border Background="{DynamicResource MainBackgroundColor}" CornerRadius="6" Padding="10,8" Margin="0,8,0,0">
                            <StackPanel Orientation="Horizontal">
                                <TextBlock FontFamily="Segoe MDL2 Assets" Text="&#xE950;" VerticalAlignment="Center" Margin="0,0,10,0" Foreground="{DynamicResource ToggleButtonOnColor}"/>
                                <TextBlock Name="MergeEncoderText" VerticalAlignment="Center" TextWrapping="Wrap"/>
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
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>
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
                    <StackPanel Grid.Row="1" Grid.Column="0" Orientation="Horizontal" Margin="0,6,0,0">
                        <ToggleButton Name="LogToggle" Style="{StaticResource ExpanderToggle}" Content="Log (ffmpeg commands and output)"/>
                        <ToggleButton Name="GraphToggle" Style="{StaticResource ExpanderToggle}" Content="Graphs (fps, CPU, GPU)" Margin="20,0,0,0"/>
                    </StackPanel>
                    <!-- Merge: total time left, below the Cancel button -->
                    <TextBlock Name="TotalEtaText" Grid.Row="1" Grid.Column="1" Style="{StaticResource MutedText}" HorizontalAlignment="Left" VerticalAlignment="Center" Margin="0,6,0,0" Visibility="Collapsed"/>
                </Grid>
                <TextBox Name="LogBox" Height="120" Margin="0,8,0,0" IsReadOnly="True" TextWrapping="NoWrap"
                         VerticalContentAlignment="Top" Padding="8,6" FontFamily="Consolas" FontSize="12"
                         VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"
                         Visibility="{Binding IsChecked, ElementName=LogToggle, Converter={StaticResource BoolToVisibility}}"/>
                <!-- Graphs of the last encode or merge, from its start (left) to now or its end (right): frames per second,
                     CPU usage (blue) and GPU usage (purple). Drawn by Update-Graphs. -->
                <Border Margin="0,8,0,0" Padding="10,8,10,6" CornerRadius="6" BorderThickness="1" BorderBrush="{DynamicResource BorderColor}"
                        Visibility="{Binding IsChecked, ElementName=GraphToggle, Converter={StaticResource BoolToVisibility}}">
                    <StackPanel>
                        <TextBlock Name="FpsGraphText" Style="{StaticResource MutedText}" Text="Encoding speed (frames per second)"/>
                        <Border BorderThickness="1" BorderBrush="{DynamicResource BorderColor}" Margin="0,4,0,8">
                            <Canvas Name="FpsCanvas" Height="70" ClipToBounds="True">
                                <Polyline Name="FpsLine" Stroke="#22C55E" StrokeThickness="1.5" StrokeLineJoin="Round"/>
                            </Canvas>
                        </Border>
                        <TextBlock Style="{StaticResource MutedText}">
                            <Run Name="CpuGraphRun" Foreground="#3B82F6" Text="CPU"/><Run Text="   "/><Run Name="GpuGraphRun" Foreground="#A855F7" Text="GPU"/><Run Text="   usage in % (top line = 100%)"/>
                        </TextBlock>
                        <Border BorderThickness="1" BorderBrush="{DynamicResource BorderColor}" Margin="0,4,0,4">
                            <Canvas Name="UsageCanvas" Height="70" ClipToBounds="True">
                                <Polyline Name="CpuLine" Stroke="#3B82F6" StrokeThickness="1.5" StrokeLineJoin="Round"/>
                                <Polyline Name="GpuLine" Stroke="#A855F7" StrokeThickness="1.5" StrokeLineJoin="Round"/>
                            </Canvas>
                        </Border>
                        <TextBlock Name="GraphTimeText" Style="{StaticResource MutedText}" FontSize="11" Text="The graphs show the last encode or merge, from its start to its end."/>
                    </StackPanel>
                </Border>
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
