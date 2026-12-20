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

# Decides if the GPU is used, asks "Prefer {Name}? (Y/n)" only in the edge cases of Get-IntelGpu
# The GPU is only used for video the Intel GPU decodes: h264, hevc, mpeg2video, vp9, av1 (tested).
# For other video (e.g. MPEG-4/DivX/Xvid, WMV, ProRes) ffmpeg decodes on the CPU and sends the frames to the GPU,
# which in tests dropped every frame or hung, so these use the full software transcode
function Get-UseGpu {
    param (
        [hashtable]$gpu,
        [string]$filename
    )
    if ((-not $gpu.Usable) -and (-not $gpu.Ask)) {
        return $false
    }
    $videoCodec = Get-VideoCodecName -filename $filename
    if ($videoCodec -notin @("h264", "hevc", "mpeg2video", "vp9", "av1")) {
        Write-Host "GPU decoding is only used for H.264, HEVC, MPEG-2, VP9 and AV1 video. This video is $videoCodec, using full software transcode (libx265)."
        return $false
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

# Asks "Audio?" and returns the ffmpeg audio options
#   Untouched                        = -c:a copy, the original audio is copied, not re-encoded
#                                      (not offered for speed-up, because changing the audio speed needs a re-encode)
#                                      Only for audio codecs that MP4 can hold and that play on most devices in MP4:
#                                      aac, mp3, ac3, eac3, opus. Other codecs (e.g. wmav2 cannot be put in MP4 at all,
#                                      flac/pcm/vorbis do not play on many devices in MP4) get "AAC, original bitrate up to 320k"
#   AAC, original bitrate up to 320k = -c:a aac -b:a <original bitrate, at most 320>k (default)
#   AAC 128k                         = -c:a aac -b:a 128k
function Get-AudioCodecArgs {
    param (
        [string]$filename,
        [bool]$allowUntouched
    )
    if ($allowUntouched) {
        Write-Host "Audio?"
        Write-Host "1. Untouched (original audio, not re-encoded)"
        Write-Host "2. AAC, original bitrate up to 320k (recommended)"
        Write-Host "3. AAC 128k"
        Write-Host " "
        $codecOption = Read-Host "Enter your choice (default 2)"
        if ($codecOption -eq 1) {
            $audioCodec = Get-AudioCodecName -filename $filename
            if ($audioCodec -in @("aac", "mp3", "ac3", "eac3", "opus")) {
                return "-c:a copy"
            }
            $aacBitrate = Get-AacBitrateKbps -filename $filename
            Write-Host "Untouched audio is not possible: the original audio is $audioCodec, which cannot be copied into MP4 or does not play on many devices in MP4. Using AAC ${aacBitrate}k instead."
            return "-c:a aac -b:a ${aacBitrate}k"
        }
        if ($codecOption -eq 3) {
            return "-c:a aac -b:a 128k"
        }
    } else {
        Write-Host "Audio?"
        Write-Host "1. AAC, original bitrate up to 320k (recommended)"
        Write-Host "2. AAC 128k"
        Write-Host " "
        $codecOption = Read-Host "Enter your choice (default 1)"
        if ($codecOption -eq 2) {
            return "-c:a aac -b:a 128k"
        }
    }

    $aacBitrate = Get-AacBitrateKbps -filename $filename
    return "-c:a aac -b:a ${aacBitrate}k"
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

# Runs the encode on the GPU (full QSV transcode); if it fails, deletes the unfinished output file
# and runs the encode on the CPU (full software transcode)
# "Fails" = ffmpeg exit code is not 0, or the output has no video frames
# (safety net: in tests, video the Intel GPU cannot decode, e.g. MPEG-4/DivX/Xvid, WMV2, ProRes, gave 0 video frames
# with exit code 0; Get-UseGpu already sends these to the CPU)
function Invoke-EncodeWithFallback {
    param (
        [bool]$useGpu,
        [string]$gpuCommand,
        [string]$cpuCommand,
        [string]$outputFilename
    )
    if ($useGpu) {
        Write-Host "Running command (GPU, full QSV transcode): $gpuCommand"
        Invoke-Expression $gpuCommand
        $exitCode = $LASTEXITCODE
        if ($exitCode -ne 0) {
            Write-Host "GPU encode failed (ffmpeg exit code $exitCode), switching to full software transcode (libx265)."
        } elseif (-not (Test-OutputHasVideo -outputFilename $outputFilename)) {
            Write-Host "GPU encode wrote no video frames, switching to full software transcode (libx265)."
        } else {
            return
        }
        # Delete the unfinished output file (the script's own output file, never the input)
        if (Test-Path -LiteralPath $outputFilename) {
            Remove-Item -LiteralPath $outputFilename -Force
        }
    }
    Write-Host "Running command (CPU, full software transcode): $cpuCommand"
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

function Reduce-VideoQuality {
    param (
        [string]$filename,
        [int]$duration,
        [string]$outputFilename,
        [bool]$useGpu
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
        $audioArgs = Get-AudioCodecArgs -filename $filename -allowUntouched $true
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
        $gpuCommand = Get-ReduceQualityCommand -filename $filename -outputFilename $outputFilename -useGpu $true -hdrMode $hdrMode -crf $crf -preset $preset -fps $fps -audioArgs $audioArgs
        $cpuCommand = Get-ReduceQualityCommand -filename $filename -outputFilename $outputFilename -useGpu $false -hdrMode $hdrMode -crf $crf -preset $preset -fps $fps -audioArgs $audioArgs
        Invoke-EncodeWithFallback -useGpu $useGpu -gpuCommand $gpuCommand -cpuCommand $cpuCommand -outputFilename $outputFilename
    }
    Write-Host "DONE: output file name is " $outputFilename
}

function WhatsApp-VideoQuality {
    param (
        [string]$filename,
        [int]$duration,
        [string]$outputFilename
    )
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
        $videoBitrate = [math]::Floor($bitrate - 128)
        $audioArgs = "-c:a aac -b:a 128k"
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

function SpeedUp-Video {
    param (
        [string]$filename,
        [string]$outputFilename,
        [bool]$useGpu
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
        $audioArgs = Get-AudioCodecArgs -filename $filename -allowUntouched $false
    } else {
        $audioArgs = "-an"
    }

    $gpuCommand = Get-SpeedUpCommand -filename $filename -outputFilename $outputFilename -useGpu $true -hdrMode $hdrMode -ratio $ratio -crf $crf -preset $preset -fps $fps -audioArgs $audioArgs
    $cpuCommand = Get-SpeedUpCommand -filename $filename -outputFilename $outputFilename -useGpu $false -hdrMode $hdrMode -ratio $ratio -crf $crf -preset $preset -fps $fps -audioArgs $audioArgs
    Invoke-EncodeWithFallback -useGpu $useGpu -gpuCommand $gpuCommand -cpuCommand $cpuCommand -outputFilename $outputFilename
    Write-Host "DONE: Sped-up video saved to $outputFilename"
}

function AllInOne {
    param (
        [string]$filename,
        [string]$outputFilename,
        [string]$tempFilename,
        [bool]$useGpu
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
        $audioArgs = Get-AudioCodecArgs -filename $filename -allowUntouched $false
    } else {
        $audioArgs = "-an"
    }

    $gpuCommand = Get-SpeedUpCommand -filename $filename -outputFilename $tempFilename -useGpu $true -hdrMode $hdrMode -ratio $ratio -crf $crf -preset $preset -fps $fps -audioArgs $audioArgs
    $cpuCommand = Get-SpeedUpCommand -filename $filename -outputFilename $tempFilename -useGpu $false -hdrMode $hdrMode -ratio $ratio -crf $crf -preset $preset -fps $fps -audioArgs $audioArgs
    Invoke-EncodeWithFallback -useGpu $useGpu -gpuCommand $gpuCommand -cpuCommand $cpuCommand -outputFilename $tempFilename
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
        $videoBitrate = [math]::Floor($bitrate - 128)
        $audioArgs = "-c:a aac -b:a 128k"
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
        [hashtable]$gpu
    )

    Write-Host "Select an option:"
    Write-Host "1. For Reducing video quality"
    Write-Host "2. For WHATSAPP highest quality video 180MB limit, without sending as document (2-pass, CPU only)"
    Write-Host "3) Speed up Video+Audio"
    Write-Host "4) ALL IN ONE (Speed up both Video+Audio & convert to WhatsApp 180MB)"
    Write-Host " "
    $choice = Read-Host "Enter your choice"

    # Option 2 is CPU only, so the GPU question (Get-UseGpu) is only for options 1, 3 and 4
    switch ($choice) {
        1 {
            $useGpu = Get-UseGpu -gpu $gpu -filename $filename
            Reduce-VideoQuality -filename $filename -duration $duration -outputFilename $outputFilename -useGpu $useGpu
        }
        2 { WhatsApp-VideoQuality -filename $filename -duration $duration -outputFilename $outputFilename }
        3 {
            $useGpu = Get-UseGpu -gpu $gpu -filename $filename
            SpeedUp-Video -filename $filename -outputFilename $outputFilename -useGpu $useGpu
        }
        4 {
            $useGpu = Get-UseGpu -gpu $gpu -filename $filename
            AllInOne -filename $filename -outputFilename $outputFilename -tempFilename $tempFilename -useGpu $useGpu
        }
        default { Write-Host "Invalid choice, please select a number (1 or 2 or...)" }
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

Show-Menu -filename $filename -duration $duration -outputFilename $outputFilename -tempFilename $tempFilename -gpu $gpu

