# Merger: merges a video library (a folder with videos, also in nested folders) into 8-bit HEVC,
# one file for the whole library or one file per top-level folder, with chapters and subtitles.
#
# Run (Windows PowerShell):
#   Set-ExecutionPolicy Bypass -Scope Process -Force; irm https://raw.githubusercontent.com/ankitT20/FFmpeg_HEVC_transcoder/refs/heads/main/Merger.ps1 | iex
#
# Merger.ps1 is built by src\Build.ps1 from src\Merger.template.ps1 and functions copied from ReduceVideoQuality.ps1.
# To change it, change src\Merger.template.ps1 (or ReduceVideoQuality.ps1) and run src\Build.ps1.
#
# How a merge works (tested: a single ffmpeg over all source files breaks when their audio differs, e.g. 44.1 and 48 kHz):
#   1. Every video is encoded on its own into a part file in "<output name>.parts" next to the output:
#      HEVC video, and the audio as 16-bit FLAC (lossless, so the audio is encoded to AAC only once, in step 2),
#      all parts with the same size, frame rate, audio sample rate and stereo, each part exactly as long as its video.
#      Finished parts are kept: if the merge stops, running it again with the same options skips them.
#   2. The parts are joined (concat demuxer, every part starts exactly where the previous one ends): the video is copied,
#      the audio is encoded to AAC, chapters (one per video) and subtitles are added. Then the parts are deleted.

# Minimum FFmpeg version (same value as in ReduceVideoQuality.ps1), format "major.minor" or "major.minor.patch"
# At startup FFmpeg is updated only if the installed version is older than this
$REQUIRED_FFMPEG_VER = "9.1"


#region ===== Functions copied from ReduceVideoQuality.ps1 by src\Build.ps1 =====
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
#endregion


#region ===== Merge: library, video details, parts, subtitles, chapters (also copied into HEVCTranscoderGUI.ps1) =====
# These functions ask no questions. They report through three functions that the text mode and the window define
# in their own way: Write-MergeLog (a message), Invoke-MergeFfmpeg (runs one ffmpeg command), Test-MergeCancelled.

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

# h:mm:ss, e.g. 1:05:09; the hours go past 23, e.g. 30:00:00 for 30 hours
function Format-Duration {
    param (
        [decimal]$seconds
    )
    $time = [TimeSpan]::FromSeconds([math]::Round([double]$seconds))
    return "{0}:{1:mm\:ss}" -f [math]::Floor($time.TotalHours), $time
}

# ===== Total time left of a merge (all its output files) =====
# Work is counted in seconds of output video: a part is its duration (2-pass: twice, the video is encoded twice),
# a join is the duration of its output file.
# Total time left = part work left / part speed + join work left / join speed, where
#   part speed = part work done in this run / time it took (parts used again from an earlier run take no time),
#                also counting the running part; not known until 10 s of parts are made
#   join speed = the same for the joins of this run, also counting the running join; until 10 s of joining: 80x
#                (measured on an i7-1165G7: 85x to 94x in 5 joins of 25 to 60 minutes of video; once 21x while the PC was busy).
# The short steps between (video header check, subtitles, chapters) are not counted.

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
#endregion


#region ===== Text mode: questions and the ffmpeg runner of Merger.ps1 (not copied into the window) =====

function Write-MergeLog {
    param (
        [string]$text
    )
    Write-Host $text
}

# The text mode has no Cancel button: Ctrl+C stops the script and ffmpeg (the finished parts stay for the next run)
function Test-MergeCancelled {
    return $false
}

# Runs one ffmpeg command in this window and returns its exit code.
# Start-Process passes the arguments to ffmpeg as they are, so file names with $ or ` are not changed by PowerShell.
function Invoke-MergeFfmpeg {
    param (
        [string]$command,
        [string]$stepText,
        [double]$totalSeconds,
        [string]$workingDirectory
    )
    Write-Host "Running command: $command"
    $arguments = "-hide_banner " + $command.Substring("ffmpeg ".Length)
    $process = Start-Process -FilePath "ffmpeg" -ArgumentList $arguments -WorkingDirectory $workingDirectory -NoNewWindow -Wait -PassThru
    return $process.ExitCode
}

# Asks "Input Library path" until the answer is a folder; returns its full path
function Read-LibraryFolder {
    while ($true) {
        $path = (Read-Host "Input Library path").Trim().Trim('"')
        if ($path -and (Test-Path -LiteralPath $path -PathType Container)) {
            return (Resolve-Path -LiteralPath $path).ProviderPath
        }
        Write-Host "Folder not found: '$path'. Please enter the path of a folder (e.g. D:\Courses\Kubernetes)."
    }
}

# Asks "Output?" (only if the library has more than one top-level folder with videos); returns $true for one file per folder
function Get-PerFolderChoice {
    param (
        [int]$folderCount
    )
    Write-Host "Output?"
    Write-Host "1. One file for the whole library"
    Write-Host "2. One file per top-level folder ($folderCount files)"
    Write-Host " "
    $outputOption = Read-Host "Enter your choice (default 1)"
    return ($outputOption -eq 2)
}

# Asks "Merge mode?"
function Get-MergeMode {
    Write-Host "Merge mode?"
    Write-Host "1. Reduce quality (HEVC at the chosen quality, CRF)"
    Write-Host "2. Speed up (video, audio, subtitles and chapters)"
    Write-Host "3. Target size (2-pass, CPU only: each output file of the chosen size in MB)"
    Write-Host "4. Lossless (CPU only: every frame bit-identical to the decoded source, the audio is re-encoded)"
    Write-Host " "
    $modeOption = Read-Host "Enter your choice (default 1)"
    switch ($modeOption) {
        2 { return "SpeedUp" }
        3 { return "TargetSize" }
        4 { return "Lossless" }
        default { return "Reduce" }
    }
}

# Asks "Target size in MB" until the answer is a whole number of at least 1 (MB = 1,000,000 bytes, same as the 180MB of option 2)
function Get-TargetSizeMB {
    while ($true) {
        $answer = Read-Host "Target size of each output file in MB (default 180)"
        if (-not $answer) {
            return 180
        }
        $targetMB = 0
        if ([int]::TryParse($answer, [ref]$targetMB) -and $targetMB -ge 1) {
            return $targetMB
        }
        Write-Host "Please enter a whole number of MB, e.g. 180 or 2000."
    }
}

# Asks "Include audio?" (only if a video has audio)
function Get-MergeAudioChoice {
    Write-Host "Include audio?"
    Write-Host "1. With audio"
    Write-Host "2. Without audio"
    Write-Host " "
    $audioOption = Read-Host "Enter your choice (default 1)"
    return ($audioOption -ne 2)
}

# Asks "Subtitles?" (only if subtitles were found)
function Get-SubtitleMode {
    Write-Host "Subtitles?"
    Write-Host "1. No subtitles"
    Write-Host "2. Embedded in the MP4 (mov_text: text and times kept; cue positions like 'line:15%' and voice tags like <v Name> are lost)"
    Write-Host "3. Separate .vtt file next to the MP4 (WebVTT, exact: positions and voice tags kept)"
    Write-Host "4. Both (recommended)"
    Write-Host " "
    $subtitleOption = Read-Host "Enter your choice (default 4)"
    switch ($subtitleOption) {
        1 { return "none" }
        2 { return "embed" }
        3 { return "separate" }
        default { return "both" }
    }
}

# Asks for the output folder (Enter = the folder that contains the library); it must exist and must not be inside the library
function Read-OutputFolder {
    param (
        [string]$libraryFolder
    )
    $defaultFolder = Split-Path $libraryFolder -Parent
    while ($true) {
        if ($defaultFolder) {
            $path = (Read-Host "Output folder (Enter = $defaultFolder)").Trim().Trim('"')
            if (-not $path) {
                $path = $defaultFolder
            }
        } else {
            $path = (Read-Host "Output folder (the library is a whole drive, so the output must go to another drive)").Trim().Trim('"')
        }
        if (-not ($path -and (Test-Path -LiteralPath $path -PathType Container))) {
            Write-Host "Folder not found: '$path'."
            continue
        }
        $path = (Resolve-Path -LiteralPath $path).ProviderPath
        if (Test-PathInsideFolder -path $path -folder $libraryFolder) {
            Write-Host "The output folder must not be inside the library (the output would be part of the library the next time)."
            continue
        }
        return $path
    }
}

function Start-Merger {
    Write-Host "WELCOME!! This tool will take a library (nested folders included intelligently, in human order like 1. .. 9. 10., not machine order) and will output an 8-bit HEVC file according to your config."
    Write-Host " "
    Install-OrUpdateFfmpeg
    $gpu = Get-IntelGpu
    Write-Host " "

    # Library
    while ($true) {
        $libraryFolder = Read-LibraryFolder
        $videoFiles = @(Get-LibraryVideoFiles -folder $libraryFolder)
        if ($videoFiles.Count -gt 0) {
            break
        }
        Write-Host "No video files found in this folder or its subfolders."
    }
    $videoInfos = @{}
    $unreadable = @()
    for ($i = 0; $i -lt $videoFiles.Count; $i++) {
        Write-Progress -Activity "Reading video details" -Status "$($i + 1) of $($videoFiles.Count)" -PercentComplete (($i + 1) / $videoFiles.Count * 100)
        $info = Get-MergeVideoInfo -filename $videoFiles[$i]
        if ($info) {
            $videoInfos[$videoFiles[$i]] = $info
        } else {
            $unreadable += $videoFiles[$i]
        }
    }
    Write-Progress -Activity "Reading video details" -Completed
    if ($unreadable.Count -gt 0) {
        Write-Host "These files have no video or no duration that ffprobe can read, so the merge cannot continue:"
        $unreadable | ForEach-Object { Write-Host "  $_" }
        return
    }

    $totalSeconds = Get-TotalDuration -videoInfos @($videoInfos.Values)
    Write-Host "Found $(Format-VideoCount -count $videoFiles.Count), $(Format-Duration -seconds $totalSeconds) in total, in this order:"
    for ($i = 0; $i -lt $videoFiles.Count; $i++) {
        $relativePath = $videoFiles[$i].Substring($libraryFolder.TrimEnd("\").Length + 1)
        Write-Host ("{0,4}. {1}  ({2})" -f ($i + 1), $relativePath, (Format-Duration -seconds $videoInfos[$videoFiles[$i]].Duration))
    }
    Write-Host " "

    # Output files
    $folderGroups = Get-MergeGroups -libraryFolder $libraryFolder -videoFiles $videoFiles -perFolder $true
    $perFolder = $false
    if ($folderGroups.Count -gt 1) {
        $perFolder = Get-PerFolderChoice -folderCount $folderGroups.Count
    }
    $groups = Get-MergeGroups -libraryFolder $libraryFolder -videoFiles $videoFiles -perFolder $perFolder
    $allInfos = @($videoFiles | ForEach-Object { $videoInfos[$_] })

    # The left/right check of the audio starts now in the background (one check for all videos with audio),
    # so it is done (or nearly) when the audio questions come
    $audioFiles = @($allInfos | Where-Object { $_.HasAudio } | ForEach-Object { $_.Path })
    if ($audioFiles.Count -gt 0) {
        $script:mergeMonoCheck = Start-MonoCheck -filenames $audioFiles
    }

    # HEVC options
    $options = @{ Ratio = 1; Crf = 28; Preset = "medium"; WithAudio = $false; AudioArgs = ""; AudioKbps = 0; TargetMB = 0; UseGpu = $false }
    while ($true) {
        $options.Mode = Get-MergeMode
        if ($options.Mode -ne "Lossless") {
            break
        }
        $options.Fps = Get-LosslessFpsSettings
        $losslessProblem = ($groups | ForEach-Object { Test-MergeLosslessPossible -videoInfos @($_.Videos | ForEach-Object { $videoInfos[$_] }) -keepEveryFrame ($options.Fps.Filter -eq "") } | Where-Object { $_ } | Select-Object -First 1)
        if (-not $losslessProblem) {
            break
        }
        Write-Host "Lossless is not possible: $losslessProblem. Please choose another mode."
    }
    if ($options.Mode -in @("Reduce", "SpeedUp")) {
        $options.UseGpu = $gpu.Usable
        if ($gpu.Ask) {
            $options.UseGpu = ((Read-Host "Prefer $($gpu.Name)? (Y/n)") -ne "n")
        }
    }
    if ($options.Mode -eq "SpeedUp") {
        $options.Ratio = Get-SpeedUpRatio
    }
    if ($options.Mode -in @("Reduce", "SpeedUp")) {
        $options.Crf = Get-VideoQualityCrf
    }
    if ($options.Mode -eq "TargetSize") {
        $options.TargetMB = Get-TargetSizeMB
    }
    $options.Preset = Get-Preset -useGpu $options.UseGpu
    if ($options.Mode -ne "Lossless") {
        $options.Fps = Get-FpsSettings
    }
    if ($allInfos | Where-Object { $_.HdrType }) {
        if ($options.Mode -eq "Lossless") {
            Write-Host "HDR videos found: Lossless keeps them as they are (HDR, not 8-bit)."
        } else {
            Write-Host "HDR videos found: they are converted to SDR with tone mapping, the output is 8-bit."
        }
    }

    # Audio
    $anyAudio = [bool]($allInfos | Where-Object { $_.HasAudio })
    if (-not $anyAudio) {
        Write-Host "No video has an audio track, output will be without audio."
    } elseif ($options.Mode -eq "SpeedUp" -and (Test-SpeedUpWithoutAudio -ratio $options.Ratio)) {
        Write-Host "Speed up $($options.Ratio)x: the output is without audio (7x and more)."
    } else {
        $options.WithAudio = Get-MergeAudioChoice
    }
    # The parts have 16-bit stereo FLAC audio (Get-MergePartCommands), so the join gets 2 channels
    if ($options.WithAudio -and $options.Mode -eq "TargetSize") {
        $state = Wait-MonoCheck -check $script:mergeMonoCheck
        if ($state.Text) {
            Write-Host $state.Text
        }
        $audio = Get-SizeTargetAudio -filename "" -mono ($state.AllMono -or $state.SameLeftRight) -channels 2
        Write-Host $audio.Note
        $options.AudioArgs = $audio.Args
        $options.AudioKbps = $audio.Kbps
    } elseif ($options.WithAudio) {
        $highestKbps = Get-MergeAacBitrateKbps -videoInfos $allInfos
        Write-Host "AAC 'original bitrate' = the highest audio bitrate of the videos: $($highestKbps)k."
        $audio = Get-AudioSettings -filename "" -monoCheck $script:mergeMonoCheck -allowUntouched $false -channels 2 -originalKbps $highestKbps
        $options.AudioArgs = $audio.Args
        $options.AudioKbps = $audio.Kbps
    }

    # Subtitles
    $options.SubtitleMode = "none"
    $folderVideoNames = Get-FolderVideoNames -videoFiles $videoFiles
    $labelCounts = [ordered]@{}
    foreach ($info in $allInfos) {
        foreach ($label in (Get-SubtitleSources -videoInfo $info -folderVideoNames $folderVideoNames[(Split-Path $info.Path -Parent)]).Keys) {
            $labelCounts[$label] = $labelCounts[$label] + 1
        }
    }
    if ($labelCounts.Count -gt 0) {
        $labelTexts = $labelCounts.Keys | ForEach-Object { "'$_' in $($labelCounts[$_]) of $($videoFiles.Count) videos" }
        Write-Host "Subtitles found: $($labelTexts -join ', ')"
        $options.SubtitleMode = Get-SubtitleMode
    } else {
        Write-Host "No subtitles found (.vtt, .srt, .ass, .ssa next to the videos, or text subtitle tracks in the videos)."
    }

    # Output folder, then the plan with the real output folder
    $outputFolder = Read-OutputFolder -libraryFolder $libraryFolder
    $plans = Get-MergePlan -libraryFolder $libraryFolder -groups $groups -videoInfos $videoInfos -options $options -outputFolder $outputFolder
    $planErrors = @($plans | Where-Object { $_.Error } | ForEach-Object { $_.Error })
    if ($planErrors.Count -gt 0) {
        $planErrors | ForEach-Object { Write-Host $_ }
        return
    }

    if ($options.Mode -eq "Lossless") {
        Write-Host "Lossless: estimating the output size with short test encodes (no file is written)..."
        $estimateMB = Get-MergeLosslessEstimateMB -videoInfos $allInfos -options $options
        if ($estimateMB -lt 0) {
            Write-Host "Lossless: the size could not be estimated (no test encode worked). Lossless output is often larger than the input."
            if ((Read-Host "Continue anyway? (y/N)") -ne "y") {
                Write-Host "Cancelled. No output file was written."
                return
            }
        }
        $inputBytes = 0
        foreach ($info in $allInfos) {
            $inputBytes += $info.SizeBytes
        }
        $inputMB = $inputBytes / 1MB
        if ($estimateMB -ge 0) {
            Write-Host ("Lossless: estimated output size about {0:N1} MB, input size {1:N1} MB." -f $estimateMB, $inputMB)
        }
        if ($estimateMB -ge 0 -and $estimateMB -ge $inputMB) {
            Write-Host "The output size may not be less than the input: lossless keeps every pixel exactly, also the compression artifacts of the input."
            if ((Read-Host "Continue anyway? (y/N)") -ne "y") {
                Write-Host "Cancelled. No output file was written."
                return
            }
        }
    }

    # Summary
    Write-Host " "
    foreach ($plan in $plans) {
        $format = $plan.Format
        Write-Host "Output: $($plan.Name).mp4 in $outputFolder ($(Format-VideoCount -count $plan.Parts.Count), $(Format-Duration -seconds $plan.TotalSeconds), $($format.Width)x$($format.Height))"
        $otherSizes = @($plan.Parts | Where-Object { $_.Info.Width -ne $format.Width -or $_.Info.Height -ne $format.Height })
        if ($otherSizes.Count -gt 0) {
            Write-Host "  Other size, scaled to fit $($format.Width)x$($format.Height) with black bars: $($otherSizes.Count) of $(Format-VideoCount -count $plan.Parts.Count)."
        }
        if ($format.MixedFrameRates -and $options.Fps.Args -eq "") {
            Write-Host "  The videos have different frame rates: FPS 'Original' uses the most common one, $($format.FrameRate)."
        }
        if ($options.Mode -eq "TargetSize") {
            Write-Host "  Video bitrate $($plan.VideoBitrateKbps)k for $($options.TargetMB) MB."
        }
        if ($plan.UseGpu) {
            Write-Host "  Encoder: GPU (hevc_qsv)."
            if ($plan.CpuDecodeText) {
                Write-Host "  $($plan.CpuDecodeText)."
            }
        } else {
            Write-Host "  Encoder: CPU (libx265)."
        }
    }
    Write-Host "Parts are made in '<output name>.parts' next to the output and deleted at the end. If the merge stops (Ctrl+C, power off),"
    Write-Host "run Merger.ps1 again with the same library and options: the finished parts are used again."
    if ((Read-Host "Start? (Y/n)") -eq "n") {
        Write-Host "Cancelled. No output file was written."
        return
    }

    $progress = New-MergeProgress -plans $plans
    foreach ($plan in $plans) {
        $result = Invoke-MergeGroup -plan $plan -options $options -progress $progress
        Write-Host $result.Message
        foreach ($subtitleFilename in $result.SubtitleFilenames) {
            Write-Host "Subtitles: $subtitleFilename"
        }
        if ($result.Status -ne "Done") {
            return
        }
    }
    Write-Host "DONE"
}

# The left/right check is stopped at the end if it is still running (e.g. "Without audio" was chosen)
$script:mergeMonoCheck = $null
try {
    Start-Merger
} finally {
    Stop-MonoCheck -check $script:mergeMonoCheck
}
#endregion
