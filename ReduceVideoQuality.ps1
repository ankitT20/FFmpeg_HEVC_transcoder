# Simple FFmpeg Script for Video Processing
# Get-ExecutionPolicy -List  
# Set-ExecutionPolicy -ExecutionPolicy RemoteSigned  
# After work complete  
# Set-ExecutionPolicy -ExecutionPolicy Undefined  

# Minimum FFmpeg version for this script, format "major.minor" or "major.minor.patch" (update this every few months)
# At startup FFmpeg is updated only if the installed version is older than this
$REQUIRED_FFMPEG_VER = "9.1"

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

# -LiteralPath everywhere in this script: file names can contain [ ], which -Path reads as wildcards
function Get-UniqueOutputFilename {
    param (
        [string]$baseFilename
    )
    $outputFilename = "$baseFilename.mp4"
    $i = 1
    while (Test-Path -LiteralPath $outputFilename) {
        $outputFilename = "$baseFilename($i).mp4"
        $i++
    }
    return $outputFilename
}

function Get-TempFilename {
    param (
        [string]$baseFilename
    )
    $tempFilename = "$baseFilename.mp4"
    $i = 1
    while (Test-Path -LiteralPath $tempFilename) {
        $tempFilename = "$baseFilename($i).mp4"
        $i++
    }
    return $tempFilename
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

# Returns the pixel format of the video, e.g. "yuv420p" (8-bit) or "yuv420p10le" (10-bit)
function Get-PixelFormat {
    param (
        [string]$filename
    )
    $pixelFormat = ffprobe -v error -select_streams v:0 -show_entries stream=pix_fmt -of csv=p=0 "$filename" | Select-Object -First 1
    return $pixelFormat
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

# Asks what to do with an HDR video (only if the video is HDR) and returns the HDR mode,
# used by Get-VideoFilter, Get-VideoEncoderArgs and Get-CpuPixelFormat:
#   "sdr"     = the video is not HDR, nothing is asked, output 8-bit
#   "keep"    = keep HDR, output 10-bit HEVC
#   "tonemap" = convert to SDR (BT.709) with tone mapping, output 8-bit HEVC
function Get-HdrMode {
    param (
        [string]$filename
    )
    $hdrType = Get-HdrType -filename $filename
    if (-not $hdrType) {
        return "sdr"
    }
    Write-Host "The video is detected as HDR ($hdrType):"
    Write-Host "1. Keep HDR, output 10-bit HEVC"
    Write-Host "2. Convert to SDR with tone mapping, output 8-bit HEVC"
    Write-Host " "
    $hdrOption = Read-Host "Enter your choice (default 1)"
    if ($hdrOption -eq 2) {
        return "tonemap"
    }
    return "keep"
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

# Returns the codec name of the video, e.g. "h264", "hevc", "mpeg4"
function Get-VideoCodecName {
    param (
        [string]$filename
    )
    $codecName = ffprobe -v error -select_streams v:0 -show_entries stream=codec_name -of csv=p=0 "$filename" | Select-Object -First 1
    return $codecName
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

# Decides if the GPU is used, asks "Prefer {Name}? (Y/n)" only in the edge cases of Get-IntelGpu
function Get-UseGpu {
    param (
        [hashtable]$gpu,
        [string]$filename
    )
    if ((-not $gpu.Usable) -and (-not $gpu.Ask)) {
        return $false
    }
    $videoCodec = Get-VideoCodecName -filename $filename
    if (-not (Test-GpuDecodesCodec -videoCodec $videoCodec)) {
        Write-Host "The GPU does not decode $videoCodec video: the CPU decodes it, the GPU encodes it (hevc_qsv)."
    }
    if (-not $gpu.Ask) {
        return $true
    }
    $answer = Read-Host "Prefer $($gpu.Name)? (Y/n)"
    if ($answer -eq "n") {
        return $false
    }
    return $true
}

# Asks "Include audio?" and returns $true (with audio) or $false (without audio)
# If the video has no audio track, it does not ask and returns $false
function Get-AudioChoice {
    param (
        [string]$filename
    )
    $audioStream = ffmpeg -i "$filename" 2>&1 | Select-String "Stream #.*Audio:"
    if (-not $audioStream) {
        Write-Host "No audio track found in the video, output will be without audio."
        return $false
    }

    Write-Host "Include audio?"
    Write-Host "1. With audio"
    Write-Host "2. Without audio"
    Write-Host " "
    $audioOption = Read-Host "Enter your choice (default 1)"
    if ($audioOption -eq 2) {
        return $false
    } else {
        return $true
    }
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

# Text mode: waits for the left/right check (shows its progress) and returns its State; $null check = no audio to check
function Wait-MonoCheck {
    param (
        $check
    )
    if (-not $check) {
        return @{ Done = $true; SameLeftRight = $false; AllMono = $false; Channels = 0; Text = "" }
    }
    if ($check.PowerShell) {
        while (-not $check.State.Done) {
            Write-Progress -Activity "Checking if left and right are the same (whole audio track)" -Status (Get-MonoCheckProgressText -state $check.State)
            Start-Sleep -Milliseconds 250
        }
        Write-Progress -Activity "Checking if left and right are the same (whole audio track)" -Completed
        try { $check.PowerShell.EndInvoke($check.Handle) | Out-Null } catch {}
        $check.PowerShell.Dispose()
        $check.Runspace.Dispose()
        $check.PowerShell = $null
    }
    return $check.State
}

# Text mode: asks one question of a fixed list and returns the index of the answer (0-based)
#   enabled = $false for the choices that cannot be picked: shown in dark grey, the numbers stay the same
#   default = index of the default (Enter)
function Read-ListChoice {
    param (
        [string]$question,
        [string[]]$texts,
        [bool[]]$enabled,
        [int]$default
    )
    Write-Host $question
    for ($i = 0; $i -lt $texts.Count; $i++) {
        if ($enabled[$i]) {
            Write-Host "$($i + 1). $($texts[$i])"
        } else {
            Write-Host "$($i + 1). $($texts[$i])" -ForegroundColor DarkGray
        }
    }
    Write-Host " "
    while ($true) {
        $answer = Read-Host "Enter your choice (default $($default + 1))"
        if (-not $answer) {
            return $default
        }
        $number = 0
        if ([int]::TryParse($answer, [ref]$number) -and $number -ge 1 -and $number -le $texts.Count) {
            if ($enabled[$number - 1]) {
                return ($number - 1)
            }
            Write-Host "Choice $number is not available for these answers (shown in grey)."
        } else {
            Write-Host "Please enter a number from 1 to $($texts.Count)."
        }
    }
}

# Text mode: the audio questions after "Include audio? With audio":
#   "Left and right are the same. Use mono?" (only if the left/right check found them the same),
#   "Type of audio?" and "Audio?" (the fixed list, the choices that do not fit in grey)
#   allowUntouched = $false for speed-up and merge; channels and originalKbps as for Get-AudioArgs
# Returns Args (ffmpeg audio options), Mono and Kbps (the bitrate, for size estimates; 0 for Untouched)
function Get-AudioSettings {
    param (
        [string]$filename,
        $monoCheck,
        [bool]$allowUntouched,
        [int]$channels = 0,
        [int]$originalKbps = -1
    )
    $state = Wait-MonoCheck -check $monoCheck
    if ($state.Text) {
        Write-Host $state.Text
    }
    $mono = $state.AllMono
    if ($state.SameLeftRight) {
        $mono = (Read-ListChoice -question "Left and right are the same. Use mono?" -texts (Get-MonoTexts) -enabled @($true, $true) -default 0) -eq 0
    }
    $voice = (Read-ListChoice -question "Type of audio?" -texts (Get-AudioTypeTexts) -enabled @($true, $true) -default 0) -eq 1

    $choiceList = Get-AudioChoiceList
    $rules = Get-AudioChoiceRules -mono $mono -voice $voice -allowUntouched $allowUntouched
    $texts = @()
    $enabled = @()
    $default = 0
    for ($i = 0; $i -lt $choiceList.Count; $i++) {
        $text = $choiceList[$i].Text
        if ($choiceList[$i].Key -eq $rules.Recommended) {
            $text += " (recommended)"
            $default = $i
        }
        $texts += $text
        $enabled += ($rules.Enabled -contains $choiceList[$i].Key)
    }
    $index = Read-ListChoice -question "Audio?" -texts $texts -enabled $enabled -default $default
    $audio = Get-AudioArgs -filename $filename -choiceKey $choiceList[$index].Key -mono $mono -channels $channels -originalKbps $originalKbps
    if ($audio.Note) {
        Write-Host $audio.Note
    }
    return @{ Args = $audio.Args; Mono = $mono; Kbps = $audio.Kbps }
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

# Asks "VFR type?" (after a VFR choice of the FPS question) and returns "movie" (default) or "screen" for Get-VfrFilter
function Get-VfrType {
    Write-Host "VFR type?"
    Write-Host "1. Movie (removes only frames that are exactly the same as the previous one)"
    Write-Host "2. Screen recording (also removes frames that are nearly the same as the previous one, e.g. a still screen)"
    Write-Host " "
    $vfrOption = Read-Host "Enter your choice (default 1)"
    if ($vfrOption -eq 2) {
        return "screen"
    }
    return "movie"
}

# Asks "FPS?" (and "VFR type?" for the VFR choices) and returns two settings for the ffmpeg command:
#   Args   = output option
#              ""             = original frame rate (default)
#              -fpsmax 60     = 60 FPS, but keeps the original if it is lower than 60
#              -r 30 / -r 24  = exactly 30 / 24 FPS
#              -fps_mode vfr  = variable frame rate
#   Filter = video filter, only for the VFR choices, from Get-VfrFilter
#            (ffmpeg does not allow -r or -fpsmax together with -fps_mode vfr, so the cap is the fps filter)
function Get-FpsSettings {
    Write-Host "FPS?"
    Write-Host "1. Original"
    Write-Host "2. 60 (if original has less, original is kept)"
    Write-Host "3. 30"
    Write-Host "4. 24"
    Write-Host "5. VFR (not recommended)"
    Write-Host "6. VFR cap to 60"
    Write-Host "7. VFR cap to 30"
    Write-Host "8. VFR cap to 24"
    Write-Host " "
    $fpsOption = Read-Host "Enter your choice (default 1)"
    switch ($fpsOption) {
        2 { return @{ Args = "-fpsmax 60";    Filter = "" } }
        3 { return @{ Args = "-r 30";         Filter = "" } }
        4 { return @{ Args = "-r 24";         Filter = "" } }
        5 { return @{ Args = "-fps_mode vfr"; Filter = (Get-VfrFilter -fpsCap 0 -vfrType (Get-VfrType)) } }
        6 { return @{ Args = "-fps_mode vfr"; Filter = (Get-VfrFilter -fpsCap 60 -vfrType (Get-VfrType)) } }
        7 { return @{ Args = "-fps_mode vfr"; Filter = (Get-VfrFilter -fpsCap 30 -vfrType (Get-VfrType)) } }
        8 { return @{ Args = "-fps_mode vfr"; Filter = (Get-VfrFilter -fpsCap 24 -vfrType (Get-VfrType)) } }
        default { return @{ Args = ""; Filter = "" } }
    }
}

# Lossless version of the FPS question: the frame rate is kept or lowered, frames are never duplicated
#   Original = -fps_mode passthrough, every frame is kept with its original timestamp
#   Max N    = fps=N + mpdecimate=hi=0:lo=0:frac=0 (only exact repeats, see Get-VfrFilter "movie"), frames are only dropped, the output is VFR
function Get-LosslessFpsSettings {
    Write-Host "FPS? (lossless: frames are only dropped, never duplicated)"
    Write-Host "1. Original (every frame kept)"
    Write-Host "2. Max 60"
    Write-Host "3. Max 30"
    Write-Host "4. Max 24"
    Write-Host " "
    $fpsOption = Read-Host "Enter your choice (default 1)"
    switch ($fpsOption) {
        2 { return @{ Args = "-fps_mode vfr"; Filter = "fps=60,mpdecimate=hi=0:lo=0:frac=0" } }
        3 { return @{ Args = "-fps_mode vfr"; Filter = "fps=30,mpdecimate=hi=0:lo=0:frac=0" } }
        4 { return @{ Args = "-fps_mode vfr"; Filter = "fps=24,mpdecimate=hi=0:lo=0:frac=0" } }
        default { return @{ Args = "-fps_mode passthrough"; Filter = "" } }
    }
}

# Asks "Video quality?" and returns the CRF value for libx265 (higher CRF = smaller file, lower quality)
#   Good = 28 (default), Normal = 32, Low = 35
# With -withLosslessAndCustom $true (option 1) it also offers:
#   Lossless   = returns 0 (option 1 then uses -x265-params lossless=1, because -crf 0 is not lossless in x265)
#   Custom CRF = returns the value the user types (1 to 51)
function Get-VideoQualityCrf {
    param (
        [bool]$withLosslessAndCustom = $false
    )
    Write-Host "Video quality?"
    Write-Host "1. Good (Recommended, CRF 28)"
    Write-Host "2. Normal (CRF 32)"
    Write-Host "3. Low (CRF 35)"
    if ($withLosslessAndCustom) {
        Write-Host "4. Lossless"
        Write-Host "5. Custom CRF"
    }
    Write-Host " "
    $qualityOption = Read-Host "Enter your choice (default 1)"

    if ($qualityOption -eq 2) {
        return 32
    }
    if ($qualityOption -eq 3) {
        return 35
    }
    if ($withLosslessAndCustom -and $qualityOption -eq 4) {
        return 0
    }
    if ($withLosslessAndCustom -and $qualityOption -eq 5) {
        $customCrf = Read-Host "Enter CRF value (1 to 51, higher value means more compression)"
        $parsedCrf = 0
        if ([int]::TryParse($customCrf, [ref]$parsedCrf) -and $parsedCrf -ge 1 -and $parsedCrf -le 51) {
            return $parsedCrf
        }
        Write-Host "Invalid CRF value, using Good (CRF 28)."
        return 28
    }
    return 28
}

# Asks "Preset?" and returns "medium" or "slow" (see Get-VideoEncoderArgs for what "slow" means on the GPU)
# The extra time shown was measured on an i7-1165G7 (Iris Xe): GPU +29% to +47%, CPU +69% to +119%
function Get-Preset {
    param (
        [bool]$useGpu
    )
    Write-Host "Preset?"
    Write-Host "1. Medium (default, recommended)"
    if ($useGpu) {
        Write-Host "2. Slow (about 30-50% more time)"
    } else {
        Write-Host "2. Slow (about 70-120% more time)"
    }
    Write-Host " "
    $presetOption = Read-Host "Enter your choice (default 1)"
    if ($presetOption -eq 2) {
        return "slow"
    }
    return "medium"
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

# Runs the encode, the first way that works:
#   1. gpuCommand: full QSV transcode ("" if the GPU does not decode the video)
#   2. gpuEncodeCommand: the CPU decodes, the GPU encodes
#   3. cpuCommand: full software transcode
# "Does not work" = ffmpeg exit code is not 0, or the output has no video frames (in tests, video the Intel GPU cannot
# decode gave 0 video frames with exit code 0). The unfinished output file is deleted before the next way.
function Invoke-EncodeWithFallback {
    param (
        [bool]$useGpu,
        [string]$gpuCommand,
        [string]$gpuEncodeCommand,
        [string]$cpuCommand,
        [string]$outputFilename
    )
    $ways = @()
    if ($useGpu -and $gpuCommand) {
        $ways += @{ Command = $gpuCommand; Text = "video on the GPU, full QSV transcode"; Next = "trying again: the CPU decodes, the GPU encodes" }
    }
    if ($useGpu) {
        $ways += @{ Command = $gpuEncodeCommand; Text = "the CPU decodes, the GPU encodes"; Next = "switching to full software transcode (libx265)" }
    }
    foreach ($way in $ways) {
        Write-Host "Running command ($($way.Text); audio is always on the CPU): $($way.Command)"
        Invoke-Expression $way.Command
        $exitCode = $LASTEXITCODE
        if ($exitCode -ne 0) {
            Write-Host "GPU encode failed (ffmpeg exit code $exitCode), $($way.Next)."
        } elseif (-not (Test-OutputHasVideo -outputFilename $outputFilename)) {
            Write-Host "GPU encode wrote no video frames, $($way.Next)."
        } else {
            return
        }
        # Delete the unfinished output file (the script's own output file, never the input)
        if (Test-Path -LiteralPath $outputFilename) {
            Remove-Item -LiteralPath $outputFilename -Force
        }
    }
    Write-Host "Running command (video on the CPU, full software transcode): $cpuCommand"
    Invoke-Expression $cpuCommand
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

function Reduce-VideoQuality {
    param (
        [string]$filename,
        [int]$duration,
        [string]$outputFilename,
        [bool]$useGpu,
        $monoCheck
    )
    $crf = Get-VideoQualityCrf -withLosslessAndCustom $true
    if ($crf -eq 0) {
        # Lossless is CPU only (hevc_qsv has no lossless mode)
        # and keeps the source as it is, so HDR stays HDR (the HDR question is not asked, tone mapping is not lossless)
        $useGpu = $false
    } else {
        $hdrMode = Get-HdrMode -filename $filename
    }
    $preset = Get-Preset -useGpu $useGpu
    if ($crf -eq 0) {
        $fps = Get-LosslessFpsSettings
    } else {
        $fps = Get-FpsSettings
    }
    $withAudio = Get-AudioChoice -filename $filename
    if ($withAudio) {
        $audioArgs = (Get-AudioSettings -filename $filename -monoCheck $monoCheck -allowUntouched $true).Args
    } else {
        $audioArgs = "-an"
    }

    if ($crf -eq 0) {
        # Lossless: CPU only, and the source pixel format is kept (a conversion to 8-bit would not be lossless)
        Write-Host "Lossless: using libx265 (CPU), hevc_qsv has no lossless mode."
        $pixelFormat = Get-PixelFormat -filename $filename
        if ($pixelFormat -ne "yuv420p" -and $pixelFormat -ne "yuvj420p") {
            Write-Host "Lossless: the source is $pixelFormat, it is kept as is (not converted to 8-bit), because the conversion would not be lossless."
        }
        if ($fps.Filter) {
            $filterArgs = "-vf `"$($fps.Filter)`""
        } else {
            $filterArgs = ""
        }

        # Lossless keeps every pixel of the decoded video exactly, also the compression artifacts of a lossy input
        # (H.264, HEVC, ... from phones, cameras, screen recorders), so the output is often larger than the input
        Write-Host "Lossless: estimating the output size with a short test encode (no file is written)..."
        $videoEstimateMB = Get-LosslessVideoEstimateMB -filename $filename -duration $duration -filterArgs $filterArgs -fpsArgs $fps.Args -preset $preset
        $audioEstimateMB = Get-AudioEstimateMB -filename $filename -duration $duration -audioArgs $audioArgs
        $outputEstimateMB = $videoEstimateMB + $audioEstimateMB
        $inputMB = (Get-Item -LiteralPath $filename).Length / 1MB
        Write-Host ("Lossless: estimated output size about {0:N1} MB, input size {1:N1} MB." -f $outputEstimateMB, $inputMB)
        if ($outputEstimateMB -ge $inputMB) {
            Write-Host "The output size may not be less than the input: lossless keeps every pixel exactly, also the compression artifacts of the input."
            $answer = Read-Host "Continue anyway? (y/N)"
            if ($answer -ne "y") {
                Write-Host "Cancelled, no output file was written."
                return
            }
        }

        $command = "ffmpeg -i `"$filename`" $filterArgs -vcodec libx265 -x265-params lossless=1 -preset $preset $($fps.Args) $audioArgs -tag:v hvc1 -movflags +faststart `"$outputFilename`""
        Write-Host "Running command: $command"
        Invoke-Expression $command
    } else {
        $encode = @{ filename = $filename; outputFilename = $outputFilename; hdrMode = $hdrMode; crf = $crf; preset = $preset; fps = $fps; audioArgs = $audioArgs }
        $gpuCommand = ""
        if (Test-GpuDecodesCodec -videoCodec (Get-VideoCodecName -filename $filename)) {
            $gpuCommand = Get-ReduceQualityCommand @encode -useGpu $true
        }
        $gpuEncodeCommand = Get-ReduceQualityCommand @encode -useGpu $true -cpuDecode $true
        $cpuCommand = Get-ReduceQualityCommand @encode -useGpu $false
        Invoke-EncodeWithFallback -useGpu $useGpu -gpuCommand $gpuCommand -gpuEncodeCommand $gpuEncodeCommand -cpuCommand $cpuCommand -outputFilename $outputFilename
    }
    Write-Host "DONE: output file name is " $outputFilename
}

# Option 2 for a video just above 180MB: if a smaller audio is enough, asks only "Include audio?" and copies the video.
# Returns $true if the output is made, $false if the video must be encoded (also if this encode fails or stays at 180MB or more)
function Invoke-AudioOnlyEncode {
    param (
        [string]$filename,
        [string]$outputFilename,
        $monoCheck
    )
    $seconds = 0.0
    $durationText = ffprobe -v error -show_entries format=duration -of csv=p=0 "$filename" | Select-Object -First 1
    [void][double]::TryParse([string]$durationText, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$seconds)
    $videoCodec = Get-VideoCodecName -filename $filename
    $kbps = Get-AudioOnlyKbps -sizeBytes (Get-Item -LiteralPath $filename).Length -seconds $seconds -videoCodec $videoCodec `
        -pixelFormat (Get-PixelFormat -filename $filename) -audioKbps (Get-AudioBitrateKbps -filename $filename) -withAudio $true
    if ($kbps -lt 0) {
        return $false
    }
    Write-Host (Get-AudioOnlyText -kbps $kbps -mono $false)
    $audioArgs = "-an"
    if (Get-AudioChoice -filename $filename) {
        $state = Wait-MonoCheck -check $monoCheck
        if ($state.Text) {
            Write-Host $state.Text
        }
        $mono = $state.AllMono -or $state.SameLeftRight
        $choiceKey = "opus-$kbps"
        if ($mono) {
            $choiceKey = "opus-64"
            Write-Host "Audio: Opus 64k mono (left and right are the same)."
        }
        $audioArgs = (Get-AudioArgs -filename $filename -choiceKey $choiceKey -mono $mono -channels $state.Channels).Args
    }
    $command = Get-AudioOnlyCommand -filename $filename -outputFilename $outputFilename -videoCodec $videoCodec -audioArgs $audioArgs
    Write-Host "Running command (the video is copied): $command"
    # Out-Host: the output of ffmpeg must not become the return value
    Invoke-Expression $command | Out-Host
    if ($LASTEXITCODE -eq 0 -and (Test-OutputHasVideo -outputFilename $outputFilename) -and (Get-Item -LiteralPath $outputFilename).Length -lt 180MB) {
        Write-Host "DONE: output file name is " $outputFilename
        return $true
    }
    # Delete the output of this try (the script's own output file, never the input)
    if (Test-Path -LiteralPath $outputFilename) {
        Remove-Item -LiteralPath $outputFilename -Force
    }
    Write-Host "The audio alone was not enough, the video must be encoded."
    return $false
}

function WhatsApp-VideoQuality {
    param (
        [string]$filename,
        [int]$duration,
        [string]$outputFilename,
        $monoCheck
    )
    $warning = Get-Under180Text -sizeBytes (Get-Item -LiteralPath $filename).Length
    if ($warning) {
        Write-Host $warning -ForegroundColor Yellow
    }
    if (Invoke-AudioOnlyEncode -filename $filename -outputFilename $outputFilename -monoCheck $monoCheck) {
        return
    }
    $hdrMode = Get-HdrMode -filename $filename
    $preset = Get-Preset -useGpu $false
    $fps = Get-FpsSettings
    $withAudio = Get-AudioChoice -filename $filename

    # Filter (tone mapping and/or "VFR cap") and FPS option, the same in both passes
    $videoFilter = Get-VideoFilter -useGpu $false -hdrMode $hdrMode -speedUpFilter "" -fpsFilter $fps.Filter
    $filterAndFpsArgs = $fps.Args
    if ($videoFilter) {
        $filterAndFpsArgs = "-vf `"$videoFilter`" $filterAndFpsArgs"
    }
    $pixelFormat = Get-CpuPixelFormat -hdrMode $hdrMode

    $bitrate = [math]::Floor(1440000 / $duration)

    if ($withAudio) {
        # AAC 128k (not used: Opus keeps the same quality with fewer bits, so the video gets more of the 180MB)
        # $videoBitrate = [math]::Floor($bitrate - 128)
        # $audioArgs = "-c:a aac -b:a 128k"
        $state = Wait-MonoCheck -check $monoCheck
        if ($state.Text) {
            Write-Host $state.Text
        }
        $audio = Get-SizeTargetAudio -filename $filename -mono ($state.AllMono -or $state.SameLeftRight) -channels $state.Channels
        Write-Host $audio.Note
        $videoBitrate = [math]::Floor($bitrate - $audio.Kbps)
        $audioArgs = $audio.Args
    } else {
        $videoBitrate = $bitrate
        $audioArgs = "-an"
    }

    Write-Host "2-pass encoding on CPU only (libx265): only 2-pass hits the 180MB target exactly. This takes longer than a normal encode."

    # Pass 1 writes no video file (only the x265 stats log), so -tag:v hvc1 and -movflags +faststart go in pass 2
    $command1 = "ffmpeg -y -i `"$filename`" -c:v libx265 -b:v ${videoBitrate}k -preset $preset -pix_fmt $pixelFormat $filterAndFpsArgs -x265-params pass=1 -an -f null NUL"
    $command2 = "ffmpeg -i `"$filename`" -c:v libx265 -b:v ${videoBitrate}k -preset $preset -pix_fmt $pixelFormat $filterAndFpsArgs -x265-params pass=2 $audioArgs -tag:v hvc1 -movflags +faststart `"$outputFilename`""

    $finalCommand = "($command1) ; ($command2)"
    Write-Host "Running commands: $finalCommand"
    Invoke-Expression $finalCommand
    Write-Host "DONE: output file name is " $outputFilename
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

# Asks "Speed up ratio?" and returns the ratio (default 2)
function Get-SpeedUpRatio {
    $ratios = Get-SpeedUpRatioList
    Write-Host "Speed up ratio?"
    for ($i = 0; $i -lt $ratios.Count; $i++) {
        $text = "$($i + 1). $($ratios[$i])x"
        if ($ratios[$i] -eq 2) {
            $text += " (default)"
        }
        if (Test-SpeedUpWithoutAudio -ratio $ratios[$i]) {
            $text += " (no audio)"
        }
        Write-Host $text
    }
    Write-Host " "
    $ratioOption = Read-Host "Enter your choice (default 4)"
    $index = 0
    if ([int]::TryParse($ratioOption, [ref]$index) -and $index -ge 1 -and $index -le $ratios.Count) {
        return [double]$ratios[$index - 1]
    }
    return 2.0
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

function SpeedUp-Video {
    param (
        [string]$filename,
        [string]$outputFilename,
        [bool]$useGpu,
        $monoCheck
    )

    $ratio = Get-SpeedUpRatio
    $crf = Get-VideoQualityCrf
    $hdrMode = Get-HdrMode -filename $filename
    $preset = Get-Preset -useGpu $useGpu
    $fps = Get-FpsSettings
    if (Test-SpeedUpWithoutAudio -ratio $ratio) {
        Write-Host "Speed up ${ratio}x: the output is without audio (7x and more)."
        $withAudio = $false
    } else {
        $withAudio = Get-AudioChoice -filename $filename
    }
    if ($withAudio) {
        $audioArgs = (Get-AudioSettings -filename $filename -monoCheck $monoCheck -allowUntouched $false).Args
    } else {
        $audioArgs = "-an"
    }

    $encode = @{ filename = $filename; outputFilename = $outputFilename; hdrMode = $hdrMode; ratio = $ratio; crf = $crf; preset = $preset; fps = $fps; audioArgs = $audioArgs }
    $gpuCommand = ""
    if (Test-GpuDecodesCodec -videoCodec (Get-VideoCodecName -filename $filename)) {
        $gpuCommand = Get-SpeedUpCommand @encode -useGpu $true
    }
    $gpuEncodeCommand = Get-SpeedUpCommand @encode -useGpu $true -cpuDecode $true
    $cpuCommand = Get-SpeedUpCommand @encode -useGpu $false
    Invoke-EncodeWithFallback -useGpu $useGpu -gpuCommand $gpuCommand -gpuEncodeCommand $gpuEncodeCommand -cpuCommand $cpuCommand -outputFilename $outputFilename
    Write-Host "DONE: Sped-up video saved to $outputFilename"
}

function AllInOne {
    param (
        [string]$filename,
        [string]$outputFilename,
        [string]$tempFilename,
        [bool]$useGpu,
        $monoCheck
    )
    $ratio = Get-SpeedUpRatio
    $crf = Get-VideoQualityCrf
    $hdrMode = Get-HdrMode -filename $filename
    $preset = Get-Preset -useGpu $useGpu
    $fps = Get-FpsSettings
    if (Test-SpeedUpWithoutAudio -ratio $ratio) {
        Write-Host "Speed up ${ratio}x: the output is without audio (7x and more)."
        $withAudio = $false
    } else {
        $withAudio = Get-AudioChoice -filename $filename
    }
    $mono = $false
    if ($withAudio) {
        $audio = Get-AudioSettings -filename $filename -monoCheck $monoCheck -allowUntouched $false
        $audioArgs = $audio.Args
        $mono = $audio.Mono
    } else {
        $audioArgs = "-an"
    }

    $encode = @{ filename = $filename; outputFilename = $tempFilename; hdrMode = $hdrMode; ratio = $ratio; crf = $crf; preset = $preset; fps = $fps; audioArgs = $audioArgs }
    $gpuCommand = ""
    if (Test-GpuDecodesCodec -videoCodec (Get-VideoCodecName -filename $filename)) {
        $gpuCommand = Get-SpeedUpCommand @encode -useGpu $true
    }
    $gpuEncodeCommand = Get-SpeedUpCommand @encode -useGpu $true -cpuDecode $true
    $cpuCommand = Get-SpeedUpCommand @encode -useGpu $false
    Invoke-EncodeWithFallback -useGpu $useGpu -gpuCommand $gpuCommand -gpuEncodeCommand $gpuEncodeCommand -cpuCommand $cpuCommand -outputFilename $tempFilename
    Write-Host "DONE: Speed-up video"
    
    $fileSizeBytes = (Get-Item -LiteralPath $tempFilename).Length
    $maxSizeBytes = 180MB
    if ($fileSizeBytes -lt $maxSizeBytes) {
        Write-Host "The Speed-up video is already under 180MB. No need to process."
        Rename-Item -LiteralPath $tempFilename -NewName $outputFilename
        Write-Host "DONE: output file name is " $outputFilename
        exit
    }
    
    $duration = Get-VideoDuration -filename $tempFilename
    $bitrate = [math]::Floor(1440000 / $duration)
    if ($withAudio) {
        # AAC 128k (not used: Opus keeps the same quality with fewer bits, so the video gets more of the 180MB)
        # $videoBitrate = [math]::Floor($bitrate - 128)
        # $audioArgs = "-c:a aac -b:a 128k"
        # Mono if mono was chosen for the speed-up (the sped-up audio is mono then)
        $audio = Get-SizeTargetAudio -filename $tempFilename -mono $mono
        Write-Host $audio.Note
        $videoBitrate = [math]::Floor($bitrate - $audio.Kbps)
        $audioArgs = $audio.Args
    } else {
        $videoBitrate = $bitrate
        $audioArgs = "-an"
    }
    # The FPS filter was already applied in the speed-up step, only the output option is repeated here
    # (it is needed for VFR, otherwise ffmpeg converts the video back to a constant frame rate)
    $fpsArgs = $fps.Args
    # The speed-up step already did the tone mapping (if chosen), so only 8-bit or 10-bit (HDR kept) is left to choose
    $pixelFormat = Get-CpuPixelFormat -hdrMode $hdrMode

    Write-Host "The Speed-up video is over 180MB."
    Write-Host "2-pass encoding on CPU only (libx265): only 2-pass hits the 180MB target exactly. This takes longer than a normal encode."

    # Pass 1 writes no video file (only the x265 stats log), so -tag:v hvc1 and -movflags +faststart go in pass 2
    $command1 = "ffmpeg -y -i `"$tempFilename`" -c:v libx265 -b:v ${videoBitrate}k -preset $preset -pix_fmt $pixelFormat $fpsArgs -x265-params pass=1 -an -f null NUL"
    $command2 = "ffmpeg -i `"$tempFilename`" -c:v libx265 -b:v ${videoBitrate}k -preset $preset -pix_fmt $pixelFormat $fpsArgs -x265-params pass=2 $audioArgs -tag:v hvc1 -movflags +faststart `"$outputFilename`""
    $finalCommand = "($command1) ; ($command2)"
    Write-Host "Running commands: $finalCommand"
    Invoke-Expression $finalCommand
    Write-Host "DONE: output file name is " $outputFilename
    Remove-Item -LiteralPath $tempFilename -Force
}

function Show-Menu {
    param (
        [string]$filename,
        [int]$duration,
        [string]$outputFilename,
        [string]$tempFilename,
        [hashtable]$gpu,
        $monoCheck
    )

    Write-Host "Select an option:"
    Write-Host "1. For Reducing video quality"
    Write-Host "2. For WHATSAPP highest quality video 180MB limit, without sending as document (2-pass, CPU only)"
    Write-Host "3) Speed up Video+Audio"
    Write-Host "4) ALL IN ONE (Speed up both Video+Audio & convert to WhatsApp 180MB)"
    Write-Host " "
    $choice = Read-Host "Enter your choice"

    # Option 2 is CPU only, so the GPU question (Get-UseGpu) is only for options 1, 3 and 4
    # The left/right check is stopped at the end if it is still running (e.g. "Without audio" was chosen)
    try {
        switch ($choice) {
            1 {
                $useGpu = Get-UseGpu -gpu $gpu -filename $filename
                Reduce-VideoQuality -filename $filename -duration $duration -outputFilename $outputFilename -useGpu $useGpu -monoCheck $monoCheck
            }
            2 { WhatsApp-VideoQuality -filename $filename -duration $duration -outputFilename $outputFilename -monoCheck $monoCheck }
            3 {
                $useGpu = Get-UseGpu -gpu $gpu -filename $filename
                SpeedUp-Video -filename $filename -outputFilename $outputFilename -useGpu $useGpu -monoCheck $monoCheck
            }
            4 {
                $useGpu = Get-UseGpu -gpu $gpu -filename $filename
                AllInOne -filename $filename -outputFilename $outputFilename -tempFilename $tempFilename -useGpu $useGpu -monoCheck $monoCheck
            }
            default { Write-Host "Invalid choice, please select a number (1 or 2 or...)" }
        }
    } finally {
        Stop-MonoCheck -check $monoCheck
    }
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

Write-Host "WELCOME TO HEVC Transcoder output is tuned 8-bit HEVC."
Write-Host " "

Install-OrUpdateFfmpeg

# Detect the Intel GPU once at startup
$gpu = Get-IntelGpu

Write-Host "Ensure input video file are in current directory/folder as seen beside. If not then change directory to the folder where the video file is located using cd. OR give full path of the video file."
Write-Host " "

# Main script
$filename = Read-Host "Enter the filename of the video"
# If user didn't include an extension, assume .mp4
if (-not ($filename -match "\.\w+$")) {
    $filename += ".mp4"
}
if (-not (Test-Path -LiteralPath $filename)) {
    Write-Host "File not found. Please make sure the file exists and try again."
    exit
}

$duration = Get-VideoDuration -filename $filename
# Write-Host "Duration of Video in seconds:" $duration
$baseName = [System.IO.Path]::GetFileNameWithoutExtension($filename)
$outputFilename = Get-UniqueOutputFilename -baseFilename "${baseName}_output"
# $outputFilename = Get-UniqueOutputFilename -baseFilename "output"
$tempFilename = Get-TempFilename -baseFilename "temp"

# The left/right check of the audio starts now in the background, so it is done (or nearly) when the audio questions come
$monoCheck = $null
if ((Get-AudioChannelCount -filename $filename) -gt 0) {
    $monoCheck = Start-MonoCheck -filenames @($filename)
}

Show-Menu -filename $filename -duration $duration -outputFilename $outputFilename -tempFilename $tempFilename -gpu $gpu -monoCheck $monoCheck

