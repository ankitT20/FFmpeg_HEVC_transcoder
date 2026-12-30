#!/usr/bin/env bash
# hevc-core.sh: the backend of the HEVC Transcoder for Linux.
# It builds and runs every ffmpeg command. It never asks questions: the TUI (or a script, or cron) gives all
# choices as options. The rules are the same as ReduceVideoQuality.ps1 / HEVCTranscoderGUI.ps1 on Windows.
#
# Commands:
#   hevc-core.sh version
#   hevc-core.sh probe <video>
#   hevc-core.sh check-audio <video>...        (several videos: the left/right check of a merge)
#   hevc-core.sh estimate-lossless [options] <video>
#   hevc-core.sh encode [options] [--dry-run] <video>
#   hevc-core.sh merge-scan <library folder>
#   hevc-core.sh merge [merge options] [--dry-run] <library folder>
#   hevc-core.sh gpu-detect
#   hevc-core.sh ffmpeg-use 8.1|9.1           (8.1: for NVENC with an NVIDIA driver older than 610)
#
# Options (encode, estimate-lossless):
#   --mode reduce|speedup|whatsapp             default reduce (the first 3 tabs of the app):
#                                              reduce   = Reduce File Size: re-encode at the chosen quality (CRF)
#                                              speedup  = Reduce with Speed Up: faster video and audio at the chosen quality
#                                              whatsapp = WhatsApp 180MB, see --whatsapp-mode
#   --whatsapp-mode normal|detailed|size       default normal:
#                                              normal   = 2-pass to exactly 180 MB (the quality option is not used); if a
#                                                         smaller audio alone gets the video under 180 MB, the video is copied
#                                                         and its options are not used (size always encodes the video)
#                                              detailed = speed-up at the chosen quality, then a 2-pass to 180 MB if the
#                                                         sped-up video is 180 MB or more
#                                              size     = 2-pass to exactly --target-mb MB
#   --target-mb <N>                            whatsapp size: the size of the output in MB (1 MB = 1000000 bytes), a whole number
#   --resolution original|1080p                default 1080p: a video above 1080p (the shorter side has more than 1080 pixels) is
#                                              made smaller to 1080p, smaller videos keep their size; not for lossless
#   --ratio <N>                                speedup / whatsapp detailed: 1.25 1.5 1.75 2 2.25 2.5 2.75 3 3.5 4 4.5 5 5.5 6 6.5 7 8 9 10 15 20,
#                                              default 2; from 7 the output is without audio
#   --codec hevc|av1                          default hevc
#   --quality good|normal|low|lossless|<CRF>   default good; CRF 1-51 (HEVC) or 1-63 (AV1); lossless is HEVC only
#   --preset medium|slow                       default medium
#   --fps original|60|30|24|vfr|vfr60|vfr30|vfr24
#                                              default original; lossless: original|60|30|24 (= at most N, frames only dropped)
#   --vfr-type movie|screen                    default movie (only for the vfr choices)
#   --hdr keep|tonemap                         default keep (only for HDR videos, not for lossless)
#   --audio <choice>                           default opus-96. The Audio list, same order as on Windows:
#                                              untouched, aac-up-to-320, aac-up-to-160, aac-128, aac-96, aac-64,
#                                              opus-128, opus-96, opus-64, opus-40, opus-32, opus-24, none
#                                              (aac and aac128 are the older names of aac-up-to-320 and aac-128)
#   --mono yes|no                              default no; yes = the audio is mixed down to 1 channel, (L+R)/2.
#                                              The TUI offers it only if check-audio finds left and right the same.
#                                              whatsapp: the audio of the 2-pass is Opus 64k mono with --mono yes
#                                              (or a mono source), else Opus 96k stereo; --audio none = without audio.
#                                              More than 2 channels (5.1, 7.1) are always mixed down to stereo when re-encoded.
#   --output-dir <folder>                      default: the folder of the video
#   --gpu none|nvenc|qsv|vaapi                 default none (CPU); the GPU of gpu-detect: video decoded, filtered and encoded
#                                              on the GPU; what the GPU cannot decode is decoded on the CPU; all on the CPU if
#                                              that fails too. Not for lossless and 2-pass (CPU only)
#   --dry-run                                  encode: print the ffmpeg command and stop
#
# Merge options (merge; Merge Library, same rules as Merger.ps1 on Windows):
#   --mode reduce|speedup|target-size|lossless default reduce; target-size = 2-pass, each output file of --target-mb MB
#                                              (video kbit/s = floor(MB x 8000 / seconds) - audio kbit/s); lossless: HEVC only
#   --ratio, --codec, --quality (good|normal|low|<CRF>), --preset, --resolution, --fps, --vfr-type: as for encode; HDR is
#                                              always tone mapped to 8-bit SDR (lossless keeps it). The resolution is about
#                                              the most common size of the videos, the size of the output
#   --target-mb <N>                            default 180
#   --audio <choice>                           as for encode, without untouched; "original bitrate" = the highest of the videos.
#                                              target-size: Opus 64k mono with --mono yes, else Opus 96k stereo
#   --mono yes|no                              default no (the TUI asks it when check-audio of all videos says left = right)
#   --per-folder yes|no                        default no = one file for the library; yes = one file per top-level folder
#   --subtitles none|embed|separate|both       default both (embed = mov_text in the MP4, separate = .vtt next to it)
#   --output-dir <folder>                      default: the folder that contains the library (never inside the library)
#   --estimate-lossless                        lossless: only print the size estimate (output_mb, input_mb, larger_than_input)
#   --gpu none|nvenc|qsv|vaapi                 as for encode, only for --mode reduce and speedup; videos of another size, rotated
#                                              videos and codecs the GPU does not decode are decoded on the CPU
#
# Output (stdout): one "key=value" per line, read by the TUI. ffmpeg's own messages go to stderr.
#   gpu-detect:         gpu_kind (nvenc|qsv|vaapi, empty = no GPU encoder works), gpu_name, gpu_hevc, gpu_av1 (yes|no),
#                       gpu_second_kind, gpu_second_name (only when another GPU encodes the codec the first one cannot),
#                       gpu_note (only when the NVIDIA driver is too old for this FFmpeg), ffmpeg_use=8.1 (only after
#                       ffmpeg-use 8.1)
#   ffmpeg-use:         note, or error
#   probe:              duration_s, video_codec, width, height, pix_fmt, hdr, audio (yes|no), audio_codec, audio_kbps,
#                       audio_only_kbps (96|64 = Opus of this bitrate gets the video under 180 MB without a video encode, "" = no),
#                       audio_only_none (yes|no, the same without audio)
#   check-audio:        channels, duration_us, ffmpeg's -progress lines, then correlation, all_mono (yes|no),
#                       same_left_right (yes|no), text
#   estimate-lossless:  note, video_mb, audio_mb, output_mb, input_mb, larger_than_input (yes|no)
#   encode:             note, output, then for every ffmpeg run: step, command, duration_us and ffmpeg's -progress lines
#                       (out_time_us, fps, speed, progress=continue|end); at the end result (done|failed|cancelled),
#                       exit_code, size_bytes. --dry-run prints the commands it can know before encoding (whatsapp detailed: only
#                       the speed-up; its 2-pass depends on the size of the sped-up video).
#   merge-scan:         probe_count, probe_number, [unreadable], library, video_count, video=<us>|<audio yes|no>|<path in the
#                       library> per video, total_us, folder_groups, any_audio, any_hdr, highest_audio_kbps,
#                       above_1080p_one, above_1080p_folder (<W>x<H> of an output file above 1080p, "" if there is none),
#                       subtitles=<count>|<label>, lossless_one_every, lossless_one_max, lossless_folder_every,
#                       lossless_folder_max ("" = lossless possible, else the reason), default_output_dir
#   merge:              probe lines, notes, merge_files, then per part and join: merge_left_s (total seconds left, -1 = not
#                       known yet), step, command, duration_us, progress lines; merge_output, subtitle_file; result, exit_code.
#                       Cancel keeps the finished parts in "<name>.parts" (the same merge again continues there).
# Exit codes: 0 done, 1 ffmpeg failed, 2 wrong options or video not found, 130 cancelled.
# Cancel: send SIGTERM (or SIGINT, e.g. Ctrl+C in a terminal) to this script; it stops ffmpeg and deletes the unfinished output,
# the temporary file of whatsapp detailed and the 2-pass statistics files it made.

set -u

CORE_VERSION="1.0.0"

# FFmpeg installed by install.sh (static BtbN build) is used first, else the ffmpeg in PATH.
# The folder ffmpeg-8.1 is there only if the user chose FFmpeg 8.1 (ffmpeg-use 8.1); then it goes before the others.
DATA_DIR="$HOME/.local/share/hevc-transcoder"
FFMPEG_81_DIR="$DATA_DIR/ffmpeg-8.1"
FFMPEG_DIR="${HEVC_FFMPEG_DIR:-$DATA_DIR/ffmpeg/bin}"
FFMPEG_USE=""
if [ -z "${HEVC_FFMPEG_DIR:-}" ] && [ -x "$FFMPEG_81_DIR/bin/ffmpeg" ]; then
    FFMPEG_DIR="$FFMPEG_81_DIR/bin"
    FFMPEG_USE="8.1"
fi
if [ -x "$FFMPEG_DIR/ffmpeg" ]; then
    PATH="$FFMPEG_DIR:$PATH"
fi

# Audio codecs that can be copied into MP4 and play on most devices in MP4 (same list as Windows)
COPYABLE_AUDIO_CODECS=" aac mp3 ac3 eac3 opus "

# CPU tone mapping HDR -> SDR (BT.709), "hable" curve, then the HDR metadata is removed so the SDR file is not marked as HDR
TONEMAP_FILTER="zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p"
REMOVE_HDR_METADATA_FILTER="sidedata=mode=delete:type=MASTERING_DISPLAY_METADATA,sidedata=mode=delete:type=CONTENT_LIGHT_LEVEL"

# Speed-up ratios (same list as Get-SpeedUpRatioList on Windows); from 7x the output is without audio
SPEED_UP_RATIOS=" 1.25 1.5 1.75 2 2.25 2.5 2.75 3 3.5 4 4.5 5 5.5 6 6.5 7 8 9 10 15 20 "

# The 180 MB target of WhatsApp: the size math uses 180 x 8000 = 1440000 kbit (the user's math, as on Windows);
# "under 180 MB" (detailed mode) compares bytes with 180 x 1024 x 1024 (PowerShell's 180MB)
SIZE_TARGET_MB=180
SIZE_TARGET_KBIT=$((SIZE_TARGET_MB * 8000))
SIZE_TARGET_BYTES=$((180 * 1024 * 1024))

# SVT-AV1 refuses a target bitrate above 100000 kbit/s ("The target bit rate must be between [0, 100000] kbps", SVT-AV1 4.3).
# The 180 MB math gives more for videos of 14 s or less; then the 2-pass uses 100000k and the output stays under 180 MB.
SVT_AV1_MAX_KBPS=100000

# Files this run made that must not stay after a cancel or a failure: the unfinished output, the temporary file of
# whatsapp detailed, the 2-pass statistics files
CLEANUP_FILES=()

# ===== Small helpers =====

# Prints an error for the TUI (error=...) and the user (stderr), exits with 2
die() {
    echo "error=$1"
    echo "hevc-core: $1" >&2
    exit 2
}

# One value of the first stream of a type, e.g. stream_value v:0 codec_name "/path/video.mp4"
stream_value() {
    ffprobe -v error -select_streams "$1" -show_entries "stream=$2" -of csv=p=0 -i "$3" | head -n 1
}

# Duration of the video in seconds with decimals, "" if ffprobe cannot read it
duration_seconds() {
    ffprobe -v error -show_entries format=duration -of csv=p=0 -i "$1" | head -n 1
}

# Duration in whole seconds, as Get-VideoDuration on Windows reads it from ffmpeg's "Duration: hh:mm:ss.xx" line.
# ffmpeg rounds that line to 1/100 s (it adds 5000 microseconds), so 59.996 s is shown as 00:01:00.00 = 60 s
whole_seconds() {
    awk -v s="$(duration_seconds "$1")" 'BEGIN { us = int(s * 1000000 + 0.5); printf "%d", int((us + 5000) / 1000000) }'
}

# Microseconds of a duration in seconds (with decimals), for the duration_us line the TUI uses for the progress bar
to_microseconds() {
    awk -v s="$1" 'BEGIN { printf "%d", s * 1000000 }'
}

# HDR type from the colour transfer: smpte2084 = HDR10 (PQ), arib-std-b67 = HLG, "" = not HDR
hdr_type() {
    case "$(stream_value v:0 color_transfer "$1")" in
        smpte2084) echo "HDR10 (PQ)" ;;
        arib-std-b67) echo "HLG" ;;
        *) echo "" ;;
    esac
}

# Bitrate of the first audio track in kbit/s, 0 if it cannot be read (e.g. some MKV/WebM files)
audio_kbps() {
    local bitsPerSecond
    bitsPerSecond="$(stream_value a:0 bit_rate "$1")"
    if [[ "$bitsPerSecond" =~ ^[0-9]+$ ]]; then
        echo $((bitsPerSecond / 1000))
    else
        echo 0
    fi
}

# Free output name in a folder: <name>_output.mp4, else <name>_output(1).mp4, (2) ... (an existing file is never overwritten)
unique_output_path() {
    local folder="$1" baseName="$2"
    local path="$folder/${baseName}_output.mp4"
    local number=1
    while [ -e "$path" ]; do
        path="$folder/${baseName}_output($number).mp4"
        number=$((number + 1))
    done
    echo "$path"
}

# ===== probe =====

# Prints what the TUI needs to know about a video (which questions to ask, the info line)
probe_video() {
    local input="$1"
    local codec
    codec="$(stream_value v:0 codec_name "$input")"
    [ -n "$codec" ] || die "no video stream found in $input"
    echo "duration_s=$(duration_seconds "$input")"
    echo "video_codec=$codec"
    echo "width=$(stream_value v:0 width "$input")"
    echo "height=$(stream_value v:0 height "$input")"
    echo "pix_fmt=$(stream_value v:0 pix_fmt "$input")"
    echo "hdr=$(hdr_type "$input")"
    local audioCodec
    audioCodec="$(stream_value a:0 codec_name "$input")"
    if [ -n "$audioCodec" ]; then
        echo "audio=yes"
        echo "audio_codec=$audioCodec"
        echo "audio_kbps=$(audio_kbps "$input")"
    else
        echo "audio=no"
    fi
    set_audio_only "$input"
    echo "audio_only_kbps=$AUDIO_ONLY_KBPS"
    echo "audio_only_none=$AUDIO_ONLY_NONE"
}

# Can the audio alone bring a video of 180 MB or more under 180 MB? Same rules as Get-AudioOnlyKbps on Windows.
#   AUDIO_ONLY_KBPS = 96 or 64 (Opus, the highest that fits), "" = the video must be encoded; AUDIO_ONLY_NONE = yes if it fits without audio
#   Only for video that phones play from MP4 as it is: 8-bit H.264, HEVC and AV1 (also 10-bit), all 4:2:0.
#   Size = the file without its audio + the new audio with 5% reserve (Opus bitrates are an average, and MP4 needs some bytes)
set_audio_only() {
    local input="$1" size kbps
    AUDIO_ONLY_KBPS=""; AUDIO_ONLY_NONE="no"
    size="$(stat -L -c %s -- "$input")"
    [ "$size" -ge "$SIZE_TARGET_BYTES" ] || return 0
    case "$(stream_value v:0 codec_name "$input") $(stream_value v:0 pix_fmt "$input")" in
        "h264 yuv420p" | "h264 yuvj420p" | "hevc yuv420p" | "hevc yuvj420p" | "hevc yuv420p10le" | "av1 yuv420p" | "av1 yuv420p10le") ;;
        *) return 0 ;;
    esac
    kbps="$(audio_kbps "$input")"
    [ "$kbps" -gt 0 ] || return 0
    read -r AUDIO_ONLY_NONE AUDIO_ONLY_KBPS <<<"$(awk -v size="$size" -v old="$kbps" -v s="$(duration_seconds "$input")" -v limit="$SIZE_TARGET_BYTES" 'BEGIN {
        rest = size - old * 125 * s
        printf "%s ", (rest < limit ? "yes" : "no")
        if (rest + 96 * 1.05 * 125 * s < limit) print 96; else if (rest + 64 * 1.05 * 125 * s < limit) print 64
    }')"
}

# ===== Options =====

# Reads the options into the OPT_* variables and the video path into INPUT
parse_options() {
    OPT_MODE="reduce"
    OPT_WHATSAPP="normal"
    OPT_TARGET_MB=""
    OPT_RESOLUTION="1080p"
    OPT_RATIO="2"
    OPT_CODEC="hevc"
    OPT_QUALITY="good"
    OPT_PRESET="medium"
    OPT_FPS="original"
    OPT_VFR_TYPE="movie"
    OPT_HDR="keep"
    OPT_AUDIO="opus-96"
    OPT_MONO="no"
    OPT_OUTPUT_DIR=""
    OPT_DRY_RUN="no"
    OPT_GPU="none"
    INPUT=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --dry-run | --estimate-lossless | --) ;;
            --*) [ $# -ge 2 ] || die "$1 needs a value" ;;
        esac
        case "$1" in
            --mode) OPT_MODE="${2:-}"; shift 2 ;;
            --whatsapp-mode) OPT_WHATSAPP="${2:-}"; shift 2 ;;
            --target-mb) OPT_TARGET_MB="${2:-}"; shift 2 ;;
            --resolution) OPT_RESOLUTION="${2:-}"; shift 2 ;;
            --ratio) OPT_RATIO="${2:-}"; shift 2 ;;
            --codec) OPT_CODEC="${2:-}"; shift 2 ;;
            --quality) OPT_QUALITY="${2:-}"; shift 2 ;;
            --preset) OPT_PRESET="${2:-}"; shift 2 ;;
            --fps) OPT_FPS="${2:-}"; shift 2 ;;
            --vfr-type) OPT_VFR_TYPE="${2:-}"; shift 2 ;;
            --hdr) OPT_HDR="${2:-}"; shift 2 ;;
            --audio) OPT_AUDIO="${2:-}"; shift 2 ;;
            --mono) OPT_MONO="${2:-}"; shift 2 ;;
            --output-dir) OPT_OUTPUT_DIR="${2:-}"; shift 2 ;;
            --gpu) OPT_GPU="${2:-}"; shift 2 ;;
            --dry-run) OPT_DRY_RUN="yes"; shift ;;
            --) INPUT="${2:-}"; shift $# ;;
            -*) die "unknown option $1" ;;
            *) INPUT="$1"; shift ;;
        esac
    done
    [ -n "$INPUT" ] || die "no video given"
    [ -f "$INPUT" ] || die "video not found: $INPUT"
    # Absolute path: a name starting with "-" can then never be read as an ffmpeg option
    INPUT="$(realpath -- "$INPUT")"
    validate_options
}

# Checks the option values; sets CRF (0 for lossless) from --quality and --codec
validate_options() {
    case "$OPT_MODE" in reduce|speedup|whatsapp) ;; *) die "--mode must be reduce, speedup or whatsapp" ;; esac
    case "$OPT_WHATSAPP" in normal|detailed|size) ;; *) die "--whatsapp-mode must be normal, detailed or size" ;; esac
    if is_whatsapp_size; then
        check_target_mb
    fi
    case "$OPT_RESOLUTION" in original|1080p) ;; *) die "--resolution must be original or 1080p" ;; esac
    [[ "$SPEED_UP_RATIOS" == *" $OPT_RATIO "* ]] || die "--ratio must be one of$SPEED_UP_RATIOS"
    case "$OPT_CODEC" in hevc|av1) ;; *) die "--codec must be hevc or av1" ;; esac
    case "$OPT_PRESET" in medium|slow) ;; *) die "--preset must be medium or slow" ;; esac
    case "$OPT_VFR_TYPE" in movie|screen) ;; *) die "--vfr-type must be movie or screen" ;; esac
    case "$OPT_HDR" in keep|tonemap) ;; *) die "--hdr must be keep or tonemap" ;; esac
    [ -n "$(audio_choice "$OPT_AUDIO")" ] || die "--audio must be one of untouched, aac-up-to-320, aac-up-to-160, aac-128, aac-96, aac-64, opus-128, opus-96, opus-64, opus-40, opus-32, opus-24, none"
    case "$OPT_MONO" in yes|no) ;; *) die "--mono must be yes or no" ;; esac
    case "$OPT_GPU" in none|nvenc|qsv|vaapi) ;; *) die "--gpu must be none, nvenc, qsv or vaapi" ;; esac
    if is_speed_up && [ "$OPT_AUDIO" = "untouched" ]; then
        die "untouched audio is not possible with a speed-up: the audio must be re-encoded (atempo)"
    fi

    local maxCrf=51
    if [ "$OPT_CODEC" = "av1" ]; then
        maxCrf=63
    fi
    # Good / Normal / Low: HEVC CRF 28 / 32 / 35 (x265); AV1 CRF 35 / 45 / 55 (SVT-AV1, 35 is its default)
    case "$OPT_QUALITY" in
        good) CRF=28; [ "$OPT_CODEC" = "av1" ] && CRF=35 ;;
        normal) CRF=32; [ "$OPT_CODEC" = "av1" ] && CRF=45 ;;
        low) CRF=35; [ "$OPT_CODEC" = "av1" ] && CRF=55 ;;
        lossless)
            [ "$OPT_CODEC" = "hevc" ] || die "lossless is only offered for HEVC"
            [ "$OPT_MODE" = "reduce" ] || die "lossless is only offered in reduce mode"
            CRF=0 ;;
        *)
            [[ "$OPT_QUALITY" =~ ^[0-9]+$ ]] && [ "$OPT_QUALITY" -ge 1 ] && [ "$OPT_QUALITY" -le "$maxCrf" ] ||
                die "--quality must be good, normal, low, lossless or a CRF from 1 to $maxCrf"
            CRF="$OPT_QUALITY" ;;
    esac

    if [ "$CRF" -eq 0 ]; then
        case "$OPT_FPS" in original|60|30|24) ;; *) die "lossless --fps must be original, 60, 30 or 24 (at most N)" ;; esac
    else
        case "$OPT_FPS" in original|60|30|24|vfr|vfr60|vfr30|vfr24) ;; *) die "--fps must be original, 60, 30, 24, vfr, vfr60, vfr30 or vfr24" ;; esac
    fi

    if [ -z "$OPT_OUTPUT_DIR" ]; then
        OPT_OUTPUT_DIR="$(dirname -- "$INPUT")"
    fi
    [ -d "$OPT_OUTPUT_DIR" ] || die "output folder not found: $OPT_OUTPUT_DIR"
    OPT_OUTPUT_DIR="$(realpath -- "$OPT_OUTPUT_DIR")"
}

is_whatsapp_detailed() {
    [ "$OPT_MODE" = "whatsapp" ] && [ "$OPT_WHATSAPP" = "detailed" ]
}

is_whatsapp_size() {
    [ "$OPT_MODE" = "whatsapp" ] && [ "$OPT_WHATSAPP" = "size" ]
}

# At most 9 digits, so the size math stays inside 64-bit numbers
check_target_mb() {
    [[ "$OPT_TARGET_MB" =~ ^[1-9][0-9]{0,8}$ ]] || die "--target-mb must be a whole number of MB, at least 1"
}

# true for the modes that speed the video up
is_speed_up() {
    [ "$OPT_MODE" = "speedup" ] || is_whatsapp_detailed
}

# true if the sped-up video is made without audio: from 7x the audio is not useful anymore (as Test-SpeedUpWithoutAudio)
speed_up_without_audio() {
    is_speed_up && awk -v r="$OPT_RATIO" 'BEGIN { exit !(r >= 7) }'
}

# Audio filter for the speed-up: atempo, chained so that no atempo is above 2, same as Get-AtempoFilter on Windows
# (FFmpeg documentation: "tempo greater than 2 will skip some samples rather than blend them in", the fix is to
# daisy-chain several atempo filters), e.g. 2 = atempo=2, 3 = atempo=1.5,atempo=2, 6.5 = atempo=1.625,atempo=2,atempo=2
# aresample=first_pts=0: audio that starts later than the video gets silence in front, because atempo speeds up the silence
# but not a late start time (without it, sound that starts at 1 s would still start at 1 s in a 2x video, not at 0.5 s)
atempo_filter() {
    awk -v r="$1" 'BEGIN {
        chain = ""
        while (r > 2) { chain = chain ",atempo=2"; r = r / 2 }
        printf "aresample=first_pts=0,atempo=%s%s", sprintf("%.15g", r), chain
    }'
}

# ===== Parts of the ffmpeg command (arrays, so file names and filters stay one argument each) =====

# HDR mode used for the command: sdr (not HDR), keep (10-bit), tonemap (8-bit SDR); lossless keeps the source as it is
set_hdr_mode() {
    HDR_TYPE="$(hdr_type "$INPUT")"
    if [ "$CRF" -eq 0 ] || [ -z "$HDR_TYPE" ]; then
        HDR_MODE="sdr"
    else
        HDR_MODE="$OPT_HDR"
    fi
}

# VFR filter: mpdecimate removes repeated frames
#   movie  = mpdecimate=hi=0:lo=0:frac=0, only frames exactly the same as the previous one
#   screen = mpdecimate with FFmpeg's default thresholds, also nearly the same frames (still screen, blinking cursor)
#   fps=N before it = at most N frames per second ("VFR cap to N")
vfr_filter() {
    local cap="$1" decimate="mpdecimate"
    if [ "$OPT_VFR_TYPE" = "movie" ]; then
        decimate="mpdecimate=hi=0:lo=0:frac=0"
    fi
    if [ "$cap" -gt 0 ]; then
        echo "fps=$cap,$decimate"
    else
        echo "$decimate"
    fi
}

# The size "W H" of a $1x$2 video at 1080p: the shorter side gets 1080 pixels, the other one keeps the shape (even number, the
# encoders need it). Prints nothing if the video is not above 1080p
size_1080p() {
    local w="$1" h="$2"
    if [ "$w" -ge "$h" ]; then
        [ "$h" -gt 1080 ] && echo "$(((w * 1080 + h) / (2 * h) * 2)) 1080"
    else
        [ "$w" -gt 1080 ] && echo "1080 $(((h * 1080 + w) / (2 * w) * 2))"
    fi
}

# The resolution choice: OUT_W, OUT_H = the size of the output (as stored in the file, before a rotation);
# SCALE_CPU / SCALE_GPU = "W:H" for the scale filters, "" if the size stays. ffmpeg turns a rotated video (phone) upright when
# the CPU decodes it, so its sides are swapped there; GPU frames are not turned.
set_resolution() {
    local size rotation
    OUT_W="$(stream_value v:0 width "$INPUT")"; OUT_H="$(stream_value v:0 height "$INPUT")"
    SCALE_CPU=""; SCALE_GPU=""
    [ "$OPT_RESOLUTION" = "1080p" ] && [ "$CRF" -ne 0 ] || return 0
    size="$(size_1080p "$OUT_W" "$OUT_H")"
    [ -n "$size" ] || return 0
    echo "note=Resolution: ${OUT_W}x${OUT_H} to ${size/ /x}."
    OUT_W="${size% *}"; OUT_H="${size#* }"
    SCALE_GPU="$OUT_W:$OUT_H"; SCALE_CPU="$SCALE_GPU"
    rotation="$(ffprobe -v error -select_streams v:0 -show_entries stream_side_data=rotation -of default=nokey=1:noprint_wrappers=1 "$INPUT" | head -n 1)"
    case "${rotation#-}" in 90|270) SCALE_CPU="$OUT_H:$OUT_W" ;; esac
}

# FPS_ARGS (output options) and FPS_FILTER (video filter) for the FPS choice
#   original = nothing; 60 = -fpsmax 60 (keeps a lower original); 30 / 24 = -r N (exactly N)
#   vfr / vfrN = -fps_mode vfr + the VFR filter (ffmpeg does not allow -r or -fpsmax together with -fps_mode vfr)
#   lossless: original = -fps_mode passthrough (every frame with its own timestamp);
#             N = at most N frames per second, frames are only dropped (fps=N + exact repeats removed), never duplicated
set_fps() {
    FPS_ARGS=()
    FPS_FILTER=""
    if [ "$CRF" -eq 0 ]; then
        if [ "$OPT_FPS" = "original" ]; then
            FPS_ARGS=(-fps_mode passthrough)
        else
            FPS_ARGS=(-fps_mode vfr)
            FPS_FILTER="fps=$OPT_FPS,mpdecimate=hi=0:lo=0:frac=0"
        fi
        return
    fi
    case "$OPT_FPS" in
        60) FPS_ARGS=(-fpsmax 60) ;;
        30) FPS_ARGS=(-r 30) ;;
        24) FPS_ARGS=(-r 24) ;;
        vfr) FPS_ARGS=(-fps_mode vfr); FPS_FILTER="$(vfr_filter 0)" ;;
        vfr60) FPS_ARGS=(-fps_mode vfr); FPS_FILTER="$(vfr_filter 60)" ;;
        vfr30) FPS_ARGS=(-fps_mode vfr); FPS_FILTER="$(vfr_filter 30)" ;;
        vfr24) FPS_ARGS=(-fps_mode vfr); FPS_FILTER="$(vfr_filter 24)" ;;
    esac
}

# VIDEO_FILTER: resolution, speed-up, tone mapping (HDR -> SDR) and the FPS filter, "" if no filter is needed
#   setpts=PTS/ratio = the new timestamps of the faster video, exact for every ratio (a rounded multiplier like
#   setpts=0.333*PTS for 3x made the video 0.1% shorter than the audio on Windows); the "VFR cap" goes after it,
#   so it caps the frame rate of the sped-up video
set_video_filter() {
    local filters=()
    if [ -n "$SCALE_CPU" ]; then
        filters+=("scale=$SCALE_CPU")
    fi
    if is_speed_up; then
        filters+=("setpts=PTS/$OPT_RATIO")
    fi
    if [ "$HDR_MODE" = "tonemap" ]; then
        filters+=("$TONEMAP_FILTER" "$REMOVE_HDR_METADATA_FILTER")
    fi
    if [ -n "$FPS_FILTER" ]; then
        filters+=("$FPS_FILTER")
    fi
    VIDEO_FILTER="$(IFS=,; echo "${filters[*]}")"
}

# Limits of SVT-AV1 for a video of $1 frames per second ("N/D"), $2 x $3 pixels, $4 = crf | 2pass (tested with 4.3):
#   SVT_PRESET    medium = 6, slow = 4 (SVT-AV1 docs: 4-6 = balance of speed and efficiency); above 21012480 pixels (8K)
#                 SVT-AV1 stops with preset 4, so slow = 5 there
#   SVT_PARAMS    tune=0 = visual quality, keyint=5s = a keyframe every 5 s (without it one every 5-16 s, uneven frame times
#                 make the gap longer, so seeking is slow)
#   SVT_FPS_ARGS  SVT-AV1 stops above 240 fps (slow motion; browser recordings, their uneven frame times count as 1000 fps):
#                 crf: the encoder is told 240 fps, every frame keeps its time
#                 2pass: at most 240 fps, because a wrong frame rate would miss the target size
set_svt_limits() {
    local rate="${1:-0/1}" numerator denominator
    SVT_PRESET=6
    SVT_PARAMS="tune=0:keyint=5s"
    SVT_FPS_ARGS=()
    if [ "$OPT_PRESET" = "slow" ]; then
        SVT_PRESET=4
        [ $((${2:-0} * ${3:-0})) -gt 21012480 ] && SVT_PRESET=5
    fi
    # The other FPS choices already make 60 fps or less
    case "$OPT_FPS" in original|vfr) ;; *) return ;; esac
    numerator="${rate%/*}"; denominator="${rate#*/}"
    [ "$numerator" -gt $((240 * denominator)) ] || return 0
    # ffmpeg does not allow -fpsmax together with -fps_mode vfr
    if [ "$4" = "2pass" ] && [ "$OPT_FPS" = "original" ]; then
        SVT_FPS_ARGS=(-fpsmax 240)
    else
        SVT_PARAMS+=":fps-num=240:fps-denom=1"
    fi
}

# ENCODER_ARGS for the codec and quality
#   HEVC lossless: libx265 lossless=1 (-crf 0 is NOT lossless in x265), the source pixel format is kept
#   HEVC: libx265 -crf N -preset medium|slow, 8-bit (yuv420p), 10-bit (yuv420p10le) when HDR is kept
#   AV1:  libsvtav1 -crf N, preset and parameters from set_svt_limits
set_encoder_args() {
    local pixelFormat="yuv420p"
    if [ "$HDR_MODE" = "keep" ]; then
        pixelFormat="yuv420p10le"
    fi
    if [ "$OPT_CODEC" = "av1" ]; then
        set_svt_limits "$(stream_value v:0 r_frame_rate "$INPUT")" "$OUT_W" "$OUT_H" crf
        ENCODER_ARGS=(-c:v libsvtav1 -crf "$CRF" -preset "$SVT_PRESET" -pix_fmt "$pixelFormat" -svtav1-params "$SVT_PARAMS")
    elif [ "$CRF" -eq 0 ]; then
        ENCODER_ARGS=(-vcodec libx265 -x265-params lossless=1 -preset "$OPT_PRESET")
    else
        ENCODER_ARGS=(-vcodec libx265 -crf "$CRF" -preset "$OPT_PRESET" -pix_fmt "$pixelFormat")
    fi
}

# The Audio list: the same keys, order and bitrates as Get-AudioChoiceList on Windows.
# Prints "<encoder> <kbit/s> <max kbit/s>": kbit/s 0 = the original bitrate, but at most <max>; "" for an unknown key.
# aac and aac128 are the older names of aac-up-to-320 and aac-128.
audio_choice() {
    case "$1" in
        untouched) echo "copy 0 0" ;;
        aac-up-to-320 | aac) echo "aac 0 320" ;;
        aac-up-to-160) echo "aac 0 160" ;;
        aac-128 | aac128) echo "aac 128 0" ;;
        aac-96) echo "aac 96 0" ;;
        aac-64) echo "aac 64 0" ;;
        opus-128) echo "libopus 128 0" ;;
        opus-96) echo "libopus 96 0" ;;
        opus-64) echo "libopus 64 0" ;;
        opus-40) echo "libopus 40 0" ;;
        opus-32) echo "libopus 32 0" ;;
        opus-24) echo "libopus 24 0" ;;
        none) echo "none 0 0" ;;
        *) echo "" ;;
    esac
}

# AUDIO_ARGS and AUDIO_KBPS (for the size math) for an audio choice, same rules as Get-AudioArgs on Windows.
# Arguments: the video, the choice (a key of audio_choice), mono (yes|no)
#   untouched = -c:a copy, only for aac, mp3, ac3, eac3, opus (others cannot go into MP4 or do not play on many devices)
#               and get AAC up to 320k; none (or no audio track) = -an
#   --mono yes: mixed down to 1 channel, (L+R)/2; more than 2 channels (5.1, 7.1) are mixed down to stereo when re-encoded
#   The mix-down is "aresample=ochl=<layout>:rematrix_maxval=1": "-ac" alone keeps the full mix gain for encoders that take
#   float samples (aac), so stereo to mono came out 3 dB louder and 5.1 to stereo 7.7 dB louder in tests (loud parts clip).
set_audio_args() {
    local source="$1" choice="$2" mono="$3"
    local audioCodec encoder kbps maxKbps originalKbps channels untouchedNote=""
    audioCodec="$(stream_value a:0 codec_name "$source")"
    AUDIO_KBPS=0
    if [ -z "$audioCodec" ]; then
        echo "note=No audio track found in the video, output will be without audio."
        AUDIO_ARGS=(-an)
        return
    fi
    read -r encoder kbps maxKbps <<<"$(audio_choice "$choice")"
    if [ "$encoder" = "none" ]; then
        AUDIO_ARGS=(-an)
        return
    fi
    if [ "$encoder" = "copy" ]; then
        if [[ "$COPYABLE_AUDIO_CODECS" == *" $audioCodec "* ]]; then
            AUDIO_ARGS=(-c:a copy)
            AUDIO_KBPS="$(audio_kbps "$source")"
            return
        fi
        untouchedNote="Untouched audio is not possible: the original audio is $audioCodec, which cannot be copied into MP4 or does not play on many devices in MP4."
        read -r encoder kbps maxKbps <<<"$(audio_choice aac-up-to-320)"
    fi
    if [ "$kbps" -eq 0 ]; then
        originalKbps="$(audio_kbps "$source")"
        if [ "$originalKbps" -eq 0 ]; then
            kbps="$maxKbps"
            echo "note=Original audio bitrate could not be read, using AAC ${kbps}k."
        elif [ "$originalKbps" -lt "$maxKbps" ]; then
            kbps="$originalKbps"
        else
            kbps="$maxKbps"
        fi
    fi
    if [ -n "$untouchedNote" ]; then
        echo "note=$untouchedNote Using AAC ${kbps}k instead."
    fi
    AUDIO_KBPS="$kbps"
    AUDIO_ARGS=(-c:a "$encoder" -b:a "${kbps}k")
    channels="$(stream_value a:0 channels "$source")"
    if [ "$mono" = "yes" ] && [ "${channels:-0}" -ne 1 ]; then
        AUDIO_ARGS+=(-af "aresample=ochl=mono:rematrix_maxval=1")
    elif [ "${channels:-0}" -gt 2 ]; then
        AUDIO_ARGS+=(-af "aresample=ochl=stereo:rematrix_maxval=1")
    fi
}

# Audio of a 2-pass to 180 MB (WhatsApp), same as Get-SizeTargetAudio on Windows: Opus 64k mono when mono is
# chosen or the source is mono (left and right the same), else Opus 96k stereo; the size math subtracts its bitrate.
# (AAC 128k is not used: Opus keeps the same quality with fewer bits, so the video gets more of the 180 MB.)
# Arguments: the video (or the sped-up temporary file), mono (yes|no). Sets AUDIO_ARGS and AUDIO_KBPS.
set_size_target_audio() {
    local source="$1" mono="$2" channels
    channels="$(stream_value a:0 channels "$source")"
    if [ "$OPT_AUDIO" = "none" ] || [ -z "$channels" ] || speed_up_without_audio; then
        AUDIO_ARGS=(-an)
        AUDIO_KBPS=0
        return
    fi
    if [ "$mono" = "yes" ] || [ "$channels" -eq 1 ]; then
        set_audio_args "$source" opus-64 yes
        echo "note=Audio: Opus 64k mono (left and right are the same), the size math subtracts 64 kbit/s."
    else
        set_audio_args "$source" opus-96 no
        echo "note=Audio: Opus 96k stereo, the size math subtracts 96 kbit/s."
    fi
}

# The output name in the output folder: <video name>_output.mp4, else _output(1).mp4 ... (never an existing file)
set_output_path() {
    local baseName
    baseName="$(basename -- "$INPUT")"
    baseName="${baseName%.*}"
    OUTPUT="$(unique_output_path "$OPT_OUTPUT_DIR" "$baseName")"
}

# Free name for the temporary file of WhatsApp detailed in the output folder: temp.mp4, else temp(1).mp4 ... (as Get-TempFilename)
unique_temp_path() {
    local path="$1/temp.mp4" number=1
    while [ -e "$path" ]; do
        path="$1/temp($number).mp4"
        number=$((number + 1))
    done
    echo "$path"
}

# The encode command of Reduce File Size into CMD (same order of options as on Windows), output file = $1
# -nostdin: ffmpeg must not read keys from the terminal; -n: never overwrite a file;
# -progress pipe:1: progress as key=value lines on stdout for the TUI; -nostats: no progress line on stderr
build_encode_command() {
    CMD=(ffmpeg -hide_banner -nostdin -nostats -progress pipe:1 -n "${INPUT_ARGS[@]}")
    if [ -n "$VIDEO_FILTER" ]; then
        CMD+=(-vf "$VIDEO_FILTER")
    fi
    CMD+=("${ENCODER_ARGS[@]}" "${FPS_ARGS[@]}" "${AUDIO_ARGS[@]}" "${TAG_ARGS[@]}" -movflags +faststart "$1")
}

# The speed-up command into CMD (Get-SpeedUpCommand on Windows), output file = $1
#   with audio: -filter_complex "[0:v]<video filter>[v];[0:a]<atempo>[a]"; an output stream made by -filter_complex cannot
#   also have -af, so the audio mix-down of AUDIO_ARGS (-af ...) goes after atempo
#   without audio: -filter:v "<video filter>" ... -an
build_speed_up_command() {
    local target="$1" audioFilter index
    local audioArgs=()
    CMD=(ffmpeg -hide_banner -nostdin -nostats -progress pipe:1 -n "${INPUT_ARGS[@]}")
    if [ "${AUDIO_ARGS[0]}" = "-an" ]; then
        CMD+=(-filter:v "$VIDEO_FILTER" "${ENCODER_ARGS[@]}" "${FPS_ARGS[@]}" -an)
    else
        audioFilter="$(atempo_filter "$OPT_RATIO")"
        for ((index = 0; index < ${#AUDIO_ARGS[@]}; index++)); do
            if [ "${AUDIO_ARGS[index]}" = "-af" ]; then
                audioFilter+=",${AUDIO_ARGS[index + 1]}"
                index=$((index + 1))
            else
                audioArgs+=("${AUDIO_ARGS[index]}")
            fi
        done
        CMD+=(-filter_complex "[0:v]$VIDEO_FILTER[v];[0:a]$audioFilter[a]" -map "[v]" -map "[a]"
            "${ENCODER_ARGS[@]}" "${FPS_ARGS[@]}" "${audioArgs[@]}")
    fi
    CMD+=("${TAG_ARGS[@]}" -movflags +faststart "$target")
}

# Audio of Reduce with Speed Up and step 1 of WhatsApp detailed: the chosen audio, or none from 7x
set_speed_up_audio() {
    if speed_up_without_audio; then
        echo "note=Speed up ${OPT_RATIO}x: the output is without audio (7x and more)."
        AUDIO_ARGS=(-an)
        AUDIO_KBPS=0
    else
        set_audio_args "$INPUT" "$OPT_AUDIO" "$OPT_MONO"
    fi
}

# Duration of the sped-up video in microseconds (for the progress bar)
speed_up_duration_us() {
    awk -v s="$(duration_seconds "$INPUT")" -v r="$OPT_RATIO" 'BEGIN { printf "%d", s / r * 1000000 }'
}

# ===== GPU (video on the GPU, audio always on the CPU) =====
# Same rules as the Intel GPU path on Windows (ReduceVideoQuality.ps1, Merger.ps1), for NVIDIA (NVENC), Intel (QSV) and
# AMD or Intel (VAAPI):
#   full GPU transcode: decode, filters and encode on the GPU, the frames stay in GPU memory
#   CPU only: Lossless, every 2-pass (WhatsApp normal and size, step 2 of WhatsApp detailed, Target size merge)
#   video the GPU does not decode (gpu_decodes): the CPU decodes and filters it, the GPU encodes it
#   fallback: full GPU transcode -> CPU decodes, GPU encodes -> all on the CPU
# shortcut: VAAPI uses the first render node; a PC with 2 GPUs may need another one (a --gpu-device option would add it)
VAAPI_DEVICE="/dev/dri/renderD128"

gpu_kind_text() {
    case "$1" in nvenc) echo "NVENC" ;; qsv) echo "QSV" ;; vaapi) echo "VAAPI" ;; esac
}

gpu_encoder_name() { echo "${OPT_CODEC}_$OPT_GPU"; }

# Test encode on the GPU ($1 nvenc|qsv|vaapi, $2 hevc|av1): 0.1 s of black video made in memory, the output is thrown
# away (no file is read or written), as on Windows. GPU_TEST_ERROR = ffmpeg's error lines. timeout: a broken driver can hang.
gpu_test_encode() {
    local before=() after=()
    if [ "$1" = "vaapi" ]; then
        before=(-vaapi_device "$VAAPI_DEVICE")
        after=(-vf format=nv12,hwupload)
    fi
    GPU_TEST_ERROR="$(timeout 30 ffmpeg -hide_banner -loglevel error -nostdin "${before[@]}" -f lavfi -i color=black:s=1280x720:d=0.1 \
        "${after[@]}" -c:v "$2_$1" -f null - 2>&1 </dev/null)"
}

# Name of the GPU for the messages: nvidia-smi or lspci, else e.g. "NVENC GPU"
gpu_name() {
    local name="" pattern="nvidia"
    [ "$1" = "qsv" ] && pattern="intel"
    [ "$1" = "vaapi" ] && pattern="amd|ati|intel"
    if [ "$1" = "nvenc" ] && command -v nvidia-smi >/dev/null 2>&1; then
        name="$(nvidia-smi --query-gpu=name --format=csv,noheader 2>/dev/null | head -n 1)"
    elif command -v lspci >/dev/null 2>&1; then
        name="$(lspci 2>/dev/null | grep -Ei 'vga|display|3d' | grep -Ei "$pattern" | head -n 1 | sed 's/^[^:]*: //')"
    fi
    echo "${name:-$(gpu_kind_text "$1") GPU}"
}

# gpu-detect: the first GPU whose test encode works, in the order NVENC, QSV (Intel), VAAPI (AMD, also Intel).
# Prints gpu_kind (nvenc|qsv|vaapi, "" = none), gpu_name, gpu_hevc and gpu_av1 (yes|no: the test encode of that codec worked).
# If it encodes only one of the codecs, the next GPUs are tried for the other one (gpu_second_kind, gpu_second_name), so a codec
# runs on the CPU only if no GPU of the PC encodes it. Also prints gpu_note when an NVIDIA GPU is there but its driver is
# older than this FFmpeg needs (FFmpeg 9.1 = NVENC API 13.1 = driver 610 or newer, tested: driver 580 fails, FFmpeg 8.1
# works with it)
gpu_detect() {
    local kind hevc av1 driverLine missing="" advice="Update the NVIDIA driver, or choose FFmpeg 8.1 in the settings of the app, to use NVENC."
    if [ -n "$FFMPEG_USE" ]; then
        echo "ffmpeg_use=$FFMPEG_USE"
        advice="Update the NVIDIA driver to use NVENC."
    fi
    for kind in nvenc qsv vaapi; do
        if [ "$kind" = "vaapi" ] && [ ! -e "$VAAPI_DEVICE" ]; then
            continue
        fi
        if [ -n "$missing" ]; then
            if gpu_test_encode "$kind" "$missing"; then
                echo "gpu_second_kind=$kind"
                echo "gpu_second_name=$(gpu_name "$kind")"
                return 0
            fi
            continue
        fi
        hevc="no"; av1="no"
        gpu_test_encode "$kind" hevc && hevc="yes"
        if [ "$kind" = "nvenc" ] && [ "$hevc" = "no" ]; then
            driverLine="$(grep -m 1 -e 'required nvenc API version' -e 'minimum required Nvidia driver' <<<"$GPU_TEST_ERROR" | sed 's/^\[[^]]*\] //')"
            [ -n "$driverLine" ] && echo "gpu_note=NVIDIA GPU found, but its driver is too old for this FFmpeg: $driverLine $advice"
        fi
        gpu_test_encode "$kind" av1 && av1="yes"
        if [ "$hevc" = "yes" ] || [ "$av1" = "yes" ]; then
            echo "gpu_kind=$kind"
            echo "gpu_name=$(gpu_name "$kind")"
            echo "gpu_hevc=$hevc"
            echo "gpu_av1=$av1"
            [ "$hevc" = "yes" ] || missing="hevc"
            [ "$av1" = "yes" ] || missing="av1"
            [ -n "$missing" ] || return 0
        fi
    done
    [ -z "$missing" ] || return 0
    echo "gpu_kind="
    echo "gpu_hevc=no"
    echo "gpu_av1=no"
}

# yes if the GPU decodes video codec $1. Every other codec: the CPU decodes, the GPU encodes.
#   All GPUs: H.264, HEVC, MPEG-2, VP9, AV1. NVIDIA also MPEG-4, VC-1 and VP8 (same picture as the CPU decoder on a Tesla T4).
#   Not MPEG-1 and WMV3: NVIDIA decodes them, but some test files had a different picture without any error.
#   Intel stays with the first list: with -hwaccel qsv and a codec it cannot decode, ffmpeg wrote no frames or hung (Windows).
#   A video the GPU cannot decode after all (e.g. 10-bit H.264) fails at once and goes the CPU decode way too.
#   shortcut: VAAPI has the first list too, AMD and Intel drivers differ for the old codecs; extend it after a test on one
gpu_decodes() {
    case "$1" in
        h264|hevc|mpeg2video|vp9|av1) echo "yes" ;;
        mpeg4|vc1|vp8) if [ "$OPT_GPU" = "nvenc" ]; then echo "yes"; else echo "no"; fi ;;
        *) echo "no" ;;
    esac
}

# GPU_INPUT_ARGS for file $1: $2 = yes: decode on the GPU and keep the frames in GPU memory; no: decode on the CPU
set_gpu_input_args() {
    GPU_INPUT_ARGS=(-i "$1")
    [ "$OPT_GPU" = "vaapi" ] && GPU_INPUT_ARGS=(-init_hw_device "vaapi=va:$VAAPI_DEVICE" -filter_hw_device va -i "$1")
    [ "$2" = "yes" ] || return 0
    case "$OPT_GPU" in
        nvenc) GPU_INPUT_ARGS=(-hwaccel cuda -hwaccel_output_format cuda -i "$1") ;;
        qsv) GPU_INPUT_ARGS=(-hwaccel qsv -hwaccel_output_format qsv -i "$1") ;;
        vaapi) GPU_INPUT_ARGS=(-init_hw_device "vaapi=va:$VAAPI_DEVICE" -filter_hw_device va -hwaccel vaapi -hwaccel_device va
            -hwaccel_output_format vaapi -i "$1") ;;
    esac
}

# The video filter when the CPU decodes and the GPU encodes: the filter of the CPU path ($1, or ""), then the pixel format of
# the GPU encoders ($2 hdr mode: keep = 10-bit). NVENC and QSV take frames from normal memory, VAAPI needs hwupload.
gpu_upload_filter() {
    local format="nv12"
    [ "$2" = "keep" ] && format="p010"
    [ "$OPT_GPU" = "vaapi" ] && format+=",hwupload"
    echo "${1:+$1,}format=$format"
}

# The video filter of the GPU path ($1 speed-up filter or "", $2 hdr mode sdr|keep|tonemap, $3 FPS filter or "", $4 new size
# "W:H" or ""):
#   8-bit: scale_cuda / vpp_qsv / scale_vaapi with format=nv12; HDR kept: format=p010 (10-bit)
#   tone mapping HDR -> SDR (BT.709) on the GPU: vpp_qsv tonemap=1 (as Windows), tonemap_vaapi (HDR10 input only).
#   NVENC: FFmpeg has no CUDA tone mapping, so the frames are copied to normal memory (hwdownload), tone mapped on the CPU
#   (same filter as the CPU path) and encoded on the GPU.
#   shortcut: CPU tone mapping is the slow step for NVIDIA; libplacebo (Vulkan) could do it on the GPU, untested.
#   "VFR cap" (fps + mpdecimate) cannot run on GPU frames: hwdownload, the filter on the CPU, then the encoder takes the
#   frames from normal memory (NVENC, QSV) or hwupload puts them back on the GPU (VAAPI)
gpu_video_filter() {
    local speedFilter="$1" hdrMode="$2" fpsFilter="$3" size="${4:+$4:}" filters=() format="nv12" onGpu="yes" vppSize=""
    [ -n "$size" ] && vppSize="w=${4%:*}:h=${4#*:}:"
    [ -n "$speedFilter" ] && filters+=("$speedFilter")
    [ "$hdrMode" = "keep" ] && format="p010"
    case "$OPT_GPU" in
        nvenc)
            if [ "$hdrMode" = "tonemap" ]; then
                filters+=("scale_cuda=${size}format=p010" "hwdownload" "format=p010" "$TONEMAP_FILTER")
                format="yuv420p"
                onGpu="no"
            else
                filters+=("scale_cuda=${size}format=$format")
            fi ;;
        qsv)
            if [ "$hdrMode" = "tonemap" ]; then
                filters+=("vpp_qsv=${vppSize}tonemap=1:format=nv12:out_color_matrix=bt709:out_color_primaries=bt709:out_color_transfer=bt709")
            else
                filters+=("vpp_qsv=${vppSize}format=$format")
            fi ;;
        vaapi)
            if [ "$hdrMode" = "tonemap" ]; then
                [ -n "$size" ] && filters+=("scale_vaapi=${size}format=p010")
                filters+=("tonemap_vaapi=format=nv12:matrix=bt709:primaries=bt709:transfer=bt709")
            else
                filters+=("scale_vaapi=${size}format=$format")
            fi ;;
    esac
    [ "$hdrMode" = "tonemap" ] && filters+=("$REMOVE_HDR_METADATA_FILTER")
    if [ -n "$fpsFilter" ] && [ "$onGpu" = "yes" ]; then
        filters+=("hwdownload" "format=$format" "$fpsFilter" "format=$format")
        [ "$OPT_GPU" = "vaapi" ] && filters+=("hwupload")
    elif [ -n "$fpsFilter" ]; then
        filters+=("$fpsFilter")
    fi
    (IFS=,; echo "${filters[*]}")
}

# GPU_ENCODER_ARGS ($1 hdr mode, $2 yes if the output is VFR). Quality: the user's rule from Windows, GPU quality = CRF + 1,
# at most the top of the encoder's scale.
#   NVENC: -rc vbr -cq N (constant quality; NVENC then ignores the average bitrate, nvenc.c), preset p4 (medium, the
#          default) or p7 (slow, the best quality)
#   QSV:   -global_quality N (ICQ, 1-51 also for AV1, qsvenc.c), preset medium or veryslow (Windows: "slow" runs like medium
#          on Intel GPUs)
#   VAAPI: HEVC -global_quality N, the driver picks ICQ or CQP (rc_mode auto); AV1 uses CQP, whose scale is the AV1 quantizer
#          index 0-255, about 4 x the CRF scale (SVT-AV1 maps CRF 0-63 to qindex 0-255), so N = 4 x (CRF + 1).
#          VAAPI has no preset, "slow" encodes like "medium".
#   shortcut: the AV1 GPU quality numbers are not calibrated against SVT-AV1 (no AV1 GPU to test); compare sizes on one first
#   -profile:v main10 for HEVC when HDR is kept; -bf 0 for VFR output (Windows: B-frames gave "Non-monotonic DTS" with
#   hevc_qsv, every frame now keeps its exact time); ":v" = video only (libopus stops on -global_quality, Windows fix)
set_gpu_encoder_args() {
    local hdrMode="$1" vfr="$2" quality=$((CRF + 1)) max=51 preset="$OPT_PRESET"
    case "$OPT_GPU" in
        nvenc)
            [ "$OPT_CODEC" = "av1" ] && max=63
            [ "$quality" -gt "$max" ] && quality="$max"
            preset="p4"
            [ "$OPT_PRESET" = "slow" ] && preset="p7"
            GPU_ENCODER_ARGS=(-c:v "$(gpu_encoder_name)" -preset:v "$preset" -rc:v vbr -cq:v "$quality") ;;
        qsv)
            [ "$quality" -gt "$max" ] && quality="$max"
            [ "$OPT_PRESET" = "slow" ] && preset="veryslow"
            GPU_ENCODER_ARGS=(-c:v "$(gpu_encoder_name)" -global_quality:v "$quality" -preset:v "$preset") ;;
        vaapi)
            if [ "$OPT_CODEC" = "av1" ]; then
                quality=$((4 * (CRF + 1)))
                [ "$quality" -gt 255 ] && quality=255
                GPU_ENCODER_ARGS=(-c:v av1_vaapi -rc_mode:v CQP -global_quality:v "$quality")
            else
                [ "$quality" -gt "$max" ] && quality="$max"
                GPU_ENCODER_ARGS=(-c:v hevc_vaapi -global_quality:v "$quality")
            fi ;;
    esac
    if [ "$hdrMode" = "keep" ] && [ "$OPT_CODEC" = "hevc" ]; then
        GPU_ENCODER_ARGS+=(-profile:v main10)
    fi
    if [ "$vfr" = "yes" ]; then
        GPU_ENCODER_ARGS+=(-bf:v 0)
    fi
}

# The lowest HEVC level (from 3.1) for the picture size $1x$2 and the frame rate $3 ("N/D").
# H.265 table A.9, level:most pixels of a picture:most pixels per second
hevc_level() {
    awk -v w="$1" -v h="$2" -v rate="$3" 'BEGIN {
        split(rate, r, "/")
        picture = int((w + 15) / 16) * 16 * int((h + 15) / 16) * 16
        perSecond = picture * r[1] / (r[2] ? r[2] : 1)
        count = split("3.1:983040:33177600 4:2228224:66846720 4.1:2228224:133693440 5:8912896:267386880 5.1:8912896:534773760 5.2:8912896:1069547520 6.1:35651584:2139095040", levels, " ")
        for (n = 1; n <= count; n++) {
            split(levels[n], l, ":")
            if (picture <= l[2] && perSecond <= l[3]) { print l[1]; exit }
        }
        print "6.2"
    }'
}

# yes if FPS_ARGS make a VFR output
fps_is_vfr() {
    if [[ " ${FPS_ARGS[*]} " == *" -fps_mode vfr "* ]]; then echo "yes"; else echo "no"; fi
}

# USE_GPU: yes if the GPU encodes this video (--gpu), else no, with a note why
# GPU_DECODES: yes if the GPU also decodes it (full GPU transcode)
set_use_gpu() {
    local codec
    USE_GPU="no"
    if [ "$OPT_GPU" = "none" ] || { [ "$OPT_MODE" = "whatsapp" ] && ! is_whatsapp_detailed; }; then
        return
    fi
    if [ "$CRF" -eq 0 ]; then
        echo "note=Lossless runs on the CPU only (libx265, every frame bit-identical)."
        return
    fi
    USE_GPU="yes"
    codec="$(stream_value v:0 codec_name "$INPUT")"
    GPU_DECODES="$(gpu_decodes "$codec")"
    if [ "$GPU_DECODES" = "no" ]; then
        echo "note=The GPU does not decode $codec video: the CPU decodes it, the GPU encodes it ($(gpu_encoder_name))."
    fi
}

# The commands of a GPU encode, from the command builder $1 (build_encode_command or build_speed_up_command), output file $2:
#   GPU_CMD = decode, filter and encode on the GPU (only if GPU_DECODES=yes)
#   GPU_ENCODE_CMD = decode and filter on the CPU, encode on the GPU
#   CMD = made again for the CPU
build_gpu_command() {
    local builder="$1" target="$2" speedFilter=""
    local cpuInput=("${INPUT_ARGS[@]}") cpuFilter="$VIDEO_FILTER" cpuEncoder=("${ENCODER_ARGS[@]}")
    is_speed_up && speedFilter="setpts=PTS/$OPT_RATIO"
    set_gpu_encoder_args "$HDR_MODE" "$(fps_is_vfr)"
    ENCODER_ARGS=("${GPU_ENCODER_ARGS[@]}")
    if [ "$GPU_DECODES" = "yes" ]; then
        set_gpu_input_args "$INPUT" yes
        INPUT_ARGS=("${GPU_INPUT_ARGS[@]}")
        VIDEO_FILTER="$(gpu_video_filter "$speedFilter" "$HDR_MODE" "$FPS_FILTER" "$SCALE_GPU")"
        "$builder" "$target"
        GPU_CMD=("${CMD[@]}")
    fi
    set_gpu_input_args "$INPUT" no
    INPUT_ARGS=("${GPU_INPUT_ARGS[@]}")
    VIDEO_FILTER="$(gpu_upload_filter "$cpuFilter" "$HDR_MODE")"
    "$builder" "$target"
    GPU_ENCODE_CMD=("${CMD[@]}")
    INPUT_ARGS=("${cpuInput[@]}")
    VIDEO_FILTER="$cpuFilter"
    ENCODER_ARGS=("${cpuEncoder[@]}")
    "$builder" "$target"
}

# Number of video frames of file $1 (from the MP4 header, instant also for big files), "" if it cannot be read.
# cut: with side data (e.g. HDR light level) csv adds an empty field, "120,"
video_frame_count() {
    ffprobe -v error -select_streams v:0 -show_entries stream=nb_frames -of csv=p=0 "$1" 2>/dev/null | head -n 1 | cut -d, -f1
}

# Why a GPU encode did not work ($1 exit code, $2 output file), "" if it worked. No video frames counts as failed too:
# Windows tests had 0 frames with exit code 0 for video the GPU cannot decode.
gpu_encode_problem() {
    local frames
    if [ "$1" -ne 0 ]; then
        echo "GPU encode failed (ffmpeg exit code $1)"
        return
    fi
    frames="$(video_frame_count "$2")"
    [[ "$frames" =~ ^[0-9]+$ ]] && [ "$frames" -gt 0 ] || echo "GPU encode wrote no video frames"
}

# Runs the encode: full GPU transcode (GPU_CMD), if that fails or cannot be used the CPU decodes and the GPU encodes
# (GPU_ENCODE_CMD), if that fails all on the CPU (CMD). $1 step text, $2 duration in microseconds, $3 output file (deleted
# before the next try). --dry-run prints every command.
run_with_fallback() {
    local stepText="$1" durationUs="$2" target="$3" exitCode problem way wayText next cpuText="video on the CPU" command=()
    if [ "$USE_GPU" = "yes" ]; then
        for way in full encode; do
            if [ "$way" = "full" ]; then
                [ "$GPU_DECODES" = "yes" ] || continue
                command=("${GPU_CMD[@]}")
                wayText="video on the GPU, full $(gpu_kind_text "$OPT_GPU") transcode"
                next="trying again: the CPU decodes, the GPU encodes"
            else
                command=("${GPU_ENCODE_CMD[@]}")
                wayText="the CPU decodes, the GPU encodes"
                next="switching to full software transcode ($(cpu_encoder_name))"
            fi
            run_ffmpeg "$stepText ($wayText)" "$durationUs" "${command[@]}"
            exitCode=$?
            [ "$OPT_DRY_RUN" = "yes" ] && continue
            problem="$(gpu_encode_problem "$exitCode" "$target")"
            [ -n "$problem" ] || return 0
            echo "note=$problem, $next."
            rm -f -- "$target"
        done
        cpuText="video on the CPU, the GPU encode failed"
        [ "$OPT_DRY_RUN" = "yes" ] && cpuText="video on the CPU, only if the GPU encode fails"
    fi
    run_ffmpeg "$stepText ($cpuText)" "$durationUs" "${CMD[@]}"
}

# ===== encode =====

# Runs one ffmpeg command (the arguments after the first two) in the background, so a cancel (SIGTERM) can stop it.
# Prints step, command and duration_us for the TUI first. --dry-run: only prints. Returns the exit code of ffmpeg.
run_ffmpeg() {
    local stepText="$1" durationUs="$2"
    shift 2
    echo "step=$stepText"
    echo "command=$(printf '%q ' "$@")"
    if [ "$OPT_DRY_RUN" = "yes" ]; then
        return 0
    fi
    echo "duration_us=$durationUs"
    "$@" &
    FFMPEG_PID=$!
    wait "$FFMPEG_PID"
    local exitCode=$?
    FFMPEG_PID=""
    return "$exitCode"
}

# Name of the CPU encoder (also the one of every 2-pass), for the messages
cpu_encoder_name() {
    if [ "$OPT_CODEC" = "av1" ]; then echo "libsvtav1"; else echo "libx265"; fi
}

# 2-pass encode of a file ($1: the video, or the sped-up temporary file) into OUTPUT at a video bitrate ($2, kbit/s), CPU only:
#   HEVC: libx265 with -x265-params pass=1 / pass=2 (as on Windows)
#   AV1:  libsvtav1 with ffmpeg's -pass 1 / -pass 2 (tested with FFmpeg 9.1 / SVT-AV1 4.3: 400k target gave 403k, 1-pass 425k)
#   Pass 1 writes no video file (only the statistics), so the audio, the MP4 tag and faststart go in pass 2.
#   Uses VIDEO_FILTER (if any), FPS_ARGS, AUDIO_ARGS, TAG_ARGS, HDR_MODE (10-bit when HDR is kept).
#   The statistics files are written into the output folder (ffmpeg runs there, as on Windows) and deleted afterwards;
#   files with these names that were there before are left alone.
#   shortcut: two 2-pass encodes in the same output folder at the same time would share the statistics files; a unique
#   -passlogfile / x265 stats= name would fix it (x265's stats= cannot take a path with ":").
run_two_pass() {
    local source="$1" videoKbps="$2" stepText="$3" durationUs="$4"
    local pixelFormat="yuv420p" name exitCode
    local encoderArgs=() filterArgs=() pass1Args=() pass2Args=() statsFiles=()
    if [ "$HDR_MODE" = "keep" ]; then
        pixelFormat="yuv420p10le"
    fi
    if [ "$OPT_CODEC" = "av1" ] && [ "$videoKbps" -gt "$SVT_AV1_MAX_KBPS" ]; then
        echo "note=SVT-AV1 takes at most $SVT_AV1_MAX_KBPS kbit/s (the ${SIZE_TARGET_MB}MB math gives ${videoKbps}k), so the output is smaller than ${SIZE_TARGET_MB}MB."
        videoKbps="$SVT_AV1_MAX_KBPS"
    fi
    if [ "$OPT_CODEC" = "av1" ]; then
        set_svt_limits "$(stream_value v:0 r_frame_rate "$source")" "$OUT_W" "$OUT_H" 2pass
        encoderArgs=(-c:v libsvtav1 -b:v "${videoKbps}k" -preset "$SVT_PRESET" -pix_fmt "$pixelFormat" -svtav1-params "$SVT_PARAMS" "${SVT_FPS_ARGS[@]}")
        pass1Args=(-pass 1)
        pass2Args=(-pass 2)
    else
        encoderArgs=(-c:v libx265 -b:v "${videoKbps}k" -preset "$OPT_PRESET" -pix_fmt "$pixelFormat")
        pass1Args=(-x265-params pass=1)
        pass2Args=(-x265-params pass=2)
    fi
    if [ -n "$VIDEO_FILTER" ]; then
        filterArgs=(-vf "$VIDEO_FILTER")
    fi
    cd -- "$OPT_OUTPUT_DIR" || die "cannot open the output folder: $OPT_OUTPUT_DIR"
    for name in x265_2pass.log x265_2pass.log.cutree x265_2pass.log.temp x265_2pass.log.cutree.temp ffmpeg2pass-0.log; do
        if [ ! -e "$name" ]; then
            statsFiles+=("$OPT_OUTPUT_DIR/$name")
        fi
    done
    CLEANUP_FILES+=("${statsFiles[@]}")

    run_ffmpeg "$stepText, pass 1 of 2 (CPU)" "$durationUs" ffmpeg -hide_banner -nostdin -nostats -progress pipe:1 -y -i "$source" \
        "${encoderArgs[@]}" "${filterArgs[@]}" "${FPS_ARGS[@]}" "${pass1Args[@]}" -an -f null /dev/null
    exitCode=$?
    if [ "$exitCode" -eq 0 ]; then
        run_ffmpeg "$stepText, pass 2 of 2 (CPU)" "$durationUs" ffmpeg -hide_banner -nostdin -nostats -progress pipe:1 -n -i "$source" \
            "${encoderArgs[@]}" "${filterArgs[@]}" "${FPS_ARGS[@]}" "${pass2Args[@]}" "${AUDIO_ARGS[@]}" "${TAG_ARGS[@]}" -movflags +faststart "$OUTPUT"
        exitCode=$?
    fi
    if [ "$OPT_DRY_RUN" = "no" ] && [ ${#statsFiles[@]} -gt 0 ]; then
        rm -f -- "${statsFiles[@]}"
    fi
    return "$exitCode"
}

# Stops ffmpeg (SIGTERM: ffmpeg stops cleanly), deletes the files this run made (CLEANUP_FILES: the unfinished output, the
# temporary file, the 2-pass statistics), exits 130. ffmpeg runs in the background of this script, where bash ignores
# SIGINT for it, so SIGTERM is used.
cancel_encode() {
    trap - INT TERM
    if [ -n "${FFMPEG_PID:-}" ]; then
        kill -TERM "$FFMPEG_PID" 2>/dev/null
        wait "$FFMPEG_PID" 2>/dev/null
    fi
    if [ ${#CLEANUP_FILES[@]} -gt 0 ]; then
        rm -f -- "${CLEANUP_FILES[@]}"
    fi
    if [ -n "${CANCEL_NOTE:-}" ]; then
        echo "note=$CANCEL_NOTE"
    fi
    echo "result=cancelled"
    echo "exit_code=130"
    exit 130
}

# The last lines for the TUI. On failure the files this run made are deleted and the script exits 1.
finish_encode() {
    local exitCode="$1"
    trap - INT TERM
    if [ "$OPT_DRY_RUN" = "yes" ]; then
        exit 0
    fi
    if [ "$exitCode" -ne 0 ]; then
        if [ ${#CLEANUP_FILES[@]} -gt 0 ]; then
            rm -f -- "${CLEANUP_FILES[@]}"
        fi
        echo "result=failed"
        echo "exit_code=$exitCode"
        exit 1
    fi
    echo "result=done"
    echo "exit_code=0"
    echo "size_bytes=$(stat -c %s -- "$OUTPUT")"
    exit 0
}

# Reduce File Size: one encode at the chosen quality
encode_reduce() {
    set_audio_args "$INPUT" "$OPT_AUDIO" "$OPT_MONO"
    if [ "$CRF" -eq 0 ]; then
        local pixelFormat
        pixelFormat="$(stream_value v:0 pix_fmt "$INPUT")"
        if [ "$pixelFormat" != "yuv420p" ] && [ "$pixelFormat" != "yuvj420p" ]; then
            echo "note=Lossless: the source is $pixelFormat, it is kept as is (not converted to 8-bit), because the conversion would not be lossless."
        fi
    fi
    build_encode_command "$OUTPUT"
    [ "$USE_GPU" = "yes" ] && build_gpu_command build_encode_command "$OUTPUT"
    CLEANUP_FILES+=("$OUTPUT")
    run_with_fallback "Reduce File Size" "$(to_microseconds "$(duration_seconds "$INPUT")")" "$OUTPUT"
    finish_encode $?
}

# WhatsApp 180MB, normal, for a video just above 180 MB: copies the video and encodes only the audio, if set_audio_only says
# that this is enough. Returns 1 if it is not possible, failed, or the file is still not under 180 MB (then the 2-pass runs).
encode_audio_only() {
    local audioText="Opus" tagArgs=() exitCode
    set_audio_only "$INPUT"
    if [ "$OPT_AUDIO" = "none" ]; then
        [ "$AUDIO_ONLY_NONE" = "yes" ] || return 1
        AUDIO_ARGS=(-an)
        echo "note=Without its audio the video is under 180 MB: the video is copied, no video transcode is needed."
    else
        [ -n "$AUDIO_ONLY_KBPS" ] || return 1
        if [ "$OPT_MONO" = "yes" ] || [ "$(stream_value a:0 channels "$INPUT")" = "1" ]; then
            set_audio_args "$INPUT" opus-64 yes
            audioText="Opus 64k mono"
        else
            set_audio_args "$INPUT" "opus-$AUDIO_ONLY_KBPS" no
            audioText="Opus ${AUDIO_ONLY_KBPS}k stereo"
        fi
        echo "note=Only the audio is re-encoded ($audioText), this gets the file under 180 MB: the video is copied, no video transcode is needed."
    fi
    [ "$(stream_value v:0 codec_name "$INPUT")" = "hevc" ] && tagArgs=(-tag:v hvc1)
    CLEANUP_FILES+=("$OUTPUT")
    run_ffmpeg "Audio only, the video is copied" "$(to_microseconds "$(duration_seconds "$INPUT")")" ffmpeg -hide_banner -nostdin -nostats -progress pipe:1 -n -i "$INPUT" \
        -c:v copy "${AUDIO_ARGS[@]}" "${tagArgs[@]}" -movflags +faststart "$OUTPUT"
    exitCode=$?
    [ "$OPT_DRY_RUN" = "yes" ] && return 0
    if [ "$exitCode" -eq 0 ] && [ "$(stat -c %s -- "$OUTPUT")" -lt "$SIZE_TARGET_BYTES" ]; then
        return 0
    fi
    rm -f -- "$OUTPUT"
    echo "note=The audio alone was not enough (ffmpeg exit code $exitCode, or still not under 180 MB): the video is encoded now."
    return 1
}

# WhatsApp 180MB, normal (WhatsApp-VideoQuality on Windows): 2-pass to exactly 180 MB, CPU only; size: to exactly --target-mb MB.
# Video kbit/s = floor(MB x 8000 / duration in whole seconds) - audio kbit/s (180 MB = 1440000 kbit). The quality option is not
# used.
encode_whatsapp() {
    local duration videoKbps
    duration="$(whole_seconds "$INPUT")"
    [ "$duration" -gt 0 ] || die "the video is shorter than 1 second; the size math needs its duration in whole seconds"
    set_size_target_audio "$INPUT" "$OPT_MONO"
    if is_whatsapp_size; then
        SIZE_TARGET_MB="$OPT_TARGET_MB"
        SIZE_TARGET_KBIT=$((SIZE_TARGET_MB * 8000))
    fi
    videoKbps=$((SIZE_TARGET_KBIT / duration - AUDIO_KBPS))
    [ "$videoKbps" -gt 0 ] || die "$SIZE_TARGET_MB MB is too small for $duration s of video (the audio alone needs $AUDIO_KBPS kbit/s), at least $((((AUDIO_KBPS + 1) * duration + 7999) / 8000)) MB"
    echo "note=Video bitrate: $SIZE_TARGET_MB MB x 8000 / $duration s - $AUDIO_KBPS (audio) = $videoKbps kbit/s."
    echo "note=2-pass encoding on CPU only ($(cpu_encoder_name)): only 2-pass hits the ${SIZE_TARGET_MB}MB target exactly. This takes longer than a normal encode."
    CLEANUP_FILES+=("$OUTPUT")
    run_two_pass "$INPUT" "$videoKbps" "2-pass to ${SIZE_TARGET_MB}MB" "$(to_microseconds "$(duration_seconds "$INPUT")")"
    finish_encode $?
}

# Reduce with Speed Up (SpeedUp-Video on Windows): faster video and audio at the chosen quality
encode_speed_up() {
    set_speed_up_audio
    build_speed_up_command "$OUTPUT"
    [ "$USE_GPU" = "yes" ] && build_gpu_command build_speed_up_command "$OUTPUT"
    CLEANUP_FILES+=("$OUTPUT")
    run_with_fallback "Speed up ${OPT_RATIO}x" "$(speed_up_duration_us)" "$OUTPUT"
    finish_encode $?
}

# WhatsApp 180MB, detailed (AllInOne in ReduceVideoQuality.ps1): the speed-up goes into a temporary file in the output
# folder; under 180 MB it becomes the output, otherwise a 2-pass to 180 MB is made from it. The temporary file is deleted at
# the end (also on cancel or failure).
#   The FPS filter and the tone mapping were done in step 1; step 2 repeats only the FPS output options (VFR needs them,
#   otherwise ffmpeg makes the video constant frame rate again) and keeps 8-bit or 10-bit (HDR kept).
encode_whatsapp_detailed() {
    local temp exitCode duration videoKbps
    temp="$(unique_temp_path "$OPT_OUTPUT_DIR")"
    set_speed_up_audio
    build_speed_up_command "$temp"
    [ "$USE_GPU" = "yes" ] && build_gpu_command build_speed_up_command "$temp"
    CLEANUP_FILES+=("$temp" "$OUTPUT")
    run_with_fallback "Step 1 of 2: speed up ${OPT_RATIO}x" "$(speed_up_duration_us)" "$temp"
    exitCode=$?
    if [ "$OPT_DRY_RUN" = "yes" ]; then
        echo "note=Step 2 (2-pass to 180MB) runs only if the sped-up video is 180 MB or more; its command depends on that file."
        exit 0
    fi
    if [ "$exitCode" -ne 0 ]; then
        finish_encode "$exitCode"
    fi
    echo "note=DONE: Speed-up video"
    if [ "$(stat -c %s -- "$temp")" -lt "$SIZE_TARGET_BYTES" ]; then
        echo "note=The Speed-up video is already under 180MB. No need to process."
        mv -n -- "$temp" "$OUTPUT"
        if [ -e "$temp" ]; then
            # mv -n did not overwrite: a file with the output name appeared meanwhile; it is not ours, so it is kept
            rm -f -- "$temp"
            CLEANUP_FILES=()
            echo "note=The output name $OUTPUT is used by another file now; the sped-up video was not kept."
            finish_encode 1
        fi
        finish_encode 0
    fi
    duration="$(whole_seconds "$temp")"
    set_size_target_audio "$temp" "$OPT_MONO"
    videoKbps=$((SIZE_TARGET_KBIT / duration - AUDIO_KBPS))
    [ "$videoKbps" -gt 0 ] || { rm -f -- "$temp"; die "the sped-up video is too long for 180 MB: $duration s leaves no bitrate for the video"; }
    echo "note=The Speed-up video is over 180MB."
    echo "note=2-pass encoding on CPU only ($(cpu_encoder_name)): only 2-pass hits the 180MB target exactly. This takes longer than a normal encode."
    VIDEO_FILTER=""
    run_two_pass "$temp" "$videoKbps" "Step 2 of 2: 2-pass to 180MB" "$(to_microseconds "$(duration_seconds "$temp")")"
    exitCode=$?
    rm -f -- "$temp"
    finish_encode "$exitCode"
}

encode_video() {
    parse_options "$@"
    set_output_path
    echo "output=$OUTPUT"
    trap cancel_encode INT TERM
    if [ "$OPT_MODE" = "whatsapp" ] && [ "$OPT_WHATSAPP" = "normal" ] && encode_audio_only; then
        finish_encode 0
    fi
    set_hdr_mode
    set_fps
    set_resolution
    set_video_filter
    set_encoder_args
    TAG_ARGS=()
    if [ "$OPT_CODEC" = "hevc" ]; then
        # hvc1 = the HEVC tag Apple devices and WhatsApp need (ffmpeg's default hev1 does not play there); AV1 gets av01 by itself
        TAG_ARGS=(-tag:v hvc1)
    fi
    INPUT_ARGS=(-i "$INPUT")
    set_use_gpu
    case "$OPT_MODE" in
        reduce) encode_reduce ;;
        speedup) encode_speed_up ;;
        whatsapp) if is_whatsapp_detailed; then encode_whatsapp_detailed; else encode_whatsapp; fi ;;
    esac
}

# ===== check-audio =====

# Left/right check, same as Get-StereoCorrelation on Windows: how alike the left and right channels are, as one number
# for the whole audio track. correlation = (M^2 - S^2) / (M^2 + S^2), with mid M = (L+R)/2 and side S = (L-R)/2, from
# the RMS levels of the whole track (pan makes mid and side, astats measures them). Above 0.99 the side is more than
# 23 dB below the mid, so a mono mix keeps more than 99.5% of the sound energy: then the TUI asks "Use mono?".
# More than 2 channels are checked on the same stereo mix-down the encode makes. Cancel: SIGTERM, as for encode.
# Correlation of one file into CHECK_CHANNELS and CHECK_CORRELATION ("" if it could not be measured, or 1 channel).
# Prints channels, duration_us and ffmpeg's -progress lines (the TUI shows the progress).
stereo_correlation() {
    local input="$1" filter exitCode correlation
    CHECK_CORRELATION=""
    CHECK_CHANNELS="$(stream_value a:0 channels "$input")"
    echo "channels=${CHECK_CHANNELS:-0}"
    if [ -z "$CHECK_CHANNELS" ] || [ "$CHECK_CHANNELS" -eq 1 ]; then
        return 0
    fi
    filter="pan=stereo|c0=0.5*c0+0.5*c1|c1=0.5*c0-0.5*c1,astats=measure_perchannel=RMS_level:measure_overall=none"
    if [ "$CHECK_CHANNELS" -gt 2 ]; then
        filter="aresample=ochl=stereo:rematrix_maxval=1,$filter"
    fi
    echo "duration_us=$(to_microseconds "$(duration_seconds "$input")")"
    # astats writes its result to stderr at the end; it goes to a temporary file, deleted when the check ends
    CHECK_REPORT="$(mktemp)"
    OUTPUT=""
    trap 'rm -f -- "$CHECK_REPORT"; cancel_encode' INT TERM
    ffmpeg -hide_banner -nostdin -nostats -progress pipe:1 -i "$input" -map 0:a:0 -af "$filter" -f null - 2>"$CHECK_REPORT" &
    FFMPEG_PID=$!
    wait "$FFMPEG_PID"
    exitCode=$?
    FFMPEG_PID=""
    trap - INT TERM
    # Channel 1 = mid, channel 2 = side; "-inf" = silent (no side: left and right are the same)
    correlation="$(grep -oE 'RMS level dB: [^ ]+' "$CHECK_REPORT" | awk '{ print $4 }' | awk '
        NR == 1 { mid = $1 } NR == 2 { side = $1 }
        END {
            if (NR < 2) exit
            if (side == "-inf") r = 1; else if (mid == "-inf") r = -1
            else { k = 10 ^ ((side - mid) / 10); r = (1 - k) / (1 + k) }
            printf "%.4f", r
        }')"
    rm -f -- "$CHECK_REPORT"
    if [ "$exitCode" -eq 0 ] && [ -n "$correlation" ]; then
        CHECK_CORRELATION="$correlation"
        echo "correlation=$correlation"
    fi
}

# Left/right check of one video, or of all videos of a merge (the TUI gives only videos with audio), same rules as
# Invoke-MonoCheck on Windows:
#   1. If more than 1% of the videos have a correlation of 0.99 or less, keep stereo (1 video: if it has 0.99 or less).
#      The check stops at the video that breaks this rule, so no time is spent on the rest.
#   2. Otherwise the average correlation must be above 0.98.
#   A video with 1 channel counts as 1 (it is mono already). A video that could not be measured counts as 0.99 or less.
# Several videos: file_number and file_count before each video. Exit 1 if the check of a single video did not work.
check_audio() {
    local count=$# allowed below=0 monoCount=0 sum=0 measured=0 number=0 input correlation
    allowed=$((count / 100))
    for input in "$@"; do
        number=$((number + 1))
        if [ "$count" -gt 1 ]; then
            echo "file_number=$number"
            echo "file_count=$count"
        fi
        stereo_correlation "$input"
        [ -n "$CHECK_CHANNELS" ] || [ "$count" -gt 1 ] || die "no audio track in $input"
        correlation="$CHECK_CORRELATION"
        if [ "$CHECK_CHANNELS" = "1" ]; then
            correlation=1
            monoCount=$((monoCount + 1))
        fi
        if [ -z "$correlation" ] || awk -v r="$correlation" 'BEGIN { exit !(r <= 0.99) }'; then
            below=$((below + 1))
        fi
        if [ -n "$correlation" ]; then
            sum="$(awk -v a="$sum" -v b="$correlation" 'BEGIN { printf "%.10f", a + b }')"
            measured=$((measured + 1))
        fi
        if [ "$below" -gt "$allowed" ]; then
            echo "all_mono=no"
            echo "same_left_right=no"
            if [ "$count" -eq 1 ] && [ -n "$correlation" ]; then
                echo "text=Left and right are different (correlation $correlation), the audio stays stereo."
            elif [ "$count" -eq 1 ]; then
                echo "text=The left/right check did not work, the audio stays stereo."
                return 1
            else
                echo "text=Left and right are different in $below of the first $number videos (more than 1% of $count), the audio stays stereo."
            fi
            return 0
        fi
    done
    if [ "$monoCount" -eq "$count" ]; then
        echo "all_mono=yes"
        echo "same_left_right=no"
        echo "text=The audio is mono already (1 channel), the mono choices are used."
        return 0
    fi
    local average
    average="$(awk -v s="$sum" -v n="$measured" 'BEGIN { if (n < 1) n = 1; printf "%.4f", s / n }')"
    echo "all_mono=no"
    if [ "$count" -eq 1 ]; then
        echo "same_left_right=yes"
        echo "text=Left and right are the same (correlation $average): a mono mix keeps more than 99.5% of the sound."
    elif awk -v r="$average" 'BEGIN { exit !(r > 0.98) }'; then
        echo "same_left_right=yes"
        echo "text=Left and right are the same in $count videos (average correlation $average)."
    else
        echo "same_left_right=no"
        echo "text=The average left/right correlation of the videos is $average (0.98 or less), the audio stays stereo."
    fi
}

# ===== estimate-lossless =====

# Size in MB of the video of a lossless encode of file $1 (duration $2 whole seconds) without writing a file (-f null), same
# rules as Get-LosslessVideoEstimateMB on Windows: longer than 15 s: 3 parts of 5 s (at 20%, 50%, 80%) encoded losslessly,
# their size scaled to the whole duration; 15 s or less: the whole video is encoded (the estimate is the real size).
# More arguments: video filter options (e.g. -vf <fps filter>). Uses FPS_ARGS and OPT_PRESET. MB = 1024 x 1024 bytes.
lossless_video_mb() {
    local input="$1" duration="$2"
    shift 2
    local starts=("") encodedKiB=0 start report kib partArgs=()
    if [ "$duration" -gt 15 ]; then
        starts=($((duration * 20 / 100)) $((duration * 50 / 100)) $((duration * 80 / 100)))
    fi
    for start in "${starts[@]}"; do
        partArgs=()
        if [ -n "$start" ]; then
            partArgs=(-ss "$start" -t 5)
        fi
        # ffmpeg prints the encoded size at the end, e.g. "video:417KiB audio:0KiB ..."
        report="$(ffmpeg -hide_banner -nostats -nostdin "${partArgs[@]}" -i "$input" -map 0:v:0 "$@" \
            -vcodec libx265 -x265-params lossless=1:log-level=error -preset "$OPT_PRESET" "${FPS_ARGS[@]}" -f null - 2>&1)"
        kib="$(grep -oE 'video:[0-9]+(KiB|kB)' <<<"$report" | tail -n 1 | grep -oE '[0-9]+')"
        encodedKiB=$((encodedKiB + ${kib:-0}))
    done
    awk -v kib="$encodedKiB" -v d="$duration" 'BEGIN { video = kib / 1024; if (d > 15) video = video / 15 * d; printf "%.6f", video }'
}

# Estimates the output size of a lossless encode (lossless_video_mb plus the audio). The duration is in whole seconds
# (as on Windows). MB = 1024 x 1024 bytes (as PowerShell's 1MB).
estimate_lossless() {
    parse_options "$@"
    [ "$CRF" -eq 0 ] || die "estimate-lossless needs --quality lossless"
    set_hdr_mode
    set_fps
    set_resolution
    set_video_filter
    set_audio_args "$INPUT" "$OPT_AUDIO" "$OPT_MONO"
    local duration filterArgs=() video
    duration="$(whole_seconds "$INPUT")"
    if [ -n "$VIDEO_FILTER" ]; then
        filterArgs=(-vf "$VIDEO_FILTER")
    fi
    video="$(lossless_video_mb "$INPUT" "$duration" "${filterArgs[@]}")"
    awk -v video="$video" -v d="$duration" -v akbps="$AUDIO_KBPS" -v inBytes="$(stat -c %s -- "$INPUT")" 'BEGIN {
        audio = akbps * 1000 / 8 * d / 1048576
        out = video + audio
        input = inBytes / 1048576
        printf "video_mb=%.1f\naudio_mb=%.1f\noutput_mb=%.1f\ninput_mb=%.1f\nlarger_than_input=%s\n", video, audio, out, input, (out >= input ? "yes" : "no")
    }'
}

# ===== merge-scan, merge: Merge Library (same rules as Merger.ps1 and the Merge Library tab on Windows) =====
#
# How a merge works (tested on Windows: a single ffmpeg over all source files breaks when their audio differs, e.g. 44.1 and 48 kHz):
#   1. Every video is encoded on its own into a part file in "<output name>.parts" next to the output: the video (HEVC or AV1)
#      and the audio as 16-bit FLAC (lossless, so the audio is encoded only once, in step 2), all parts with the same size,
#      frame rate, audio sample rate and stereo, each part exactly as long as its video. Finished parts are kept: if the
#      merge stops, running it again with the same options uses them again.
#   2. The parts are joined (concat demuxer, every part starts exactly where the previous one ends): the video is copied,
#      the audio is encoded once, chapters (one per video) and subtitles are added. Then the parts are deleted.

MERGE_VIDEO_EXTENSIONS=" mp4 mkv mov m4v webm avi wmv flv ts m2ts mts mpg mpeg "
# Text subtitle tracks inside a video (picture subtitles like PGS or VobSub cannot become text)
MERGE_TEXT_SUBTITLE_CODECS=" subrip ass ssa mov_text webvtt text "
# ISO 639-1 -> ISO 639-2/T, for the language of the MP4 subtitle tracks (from iso_639-2.json of the iso-codes package)
ISO_639_1_TO_2=" aa:aar ab:abk ae:ave af:afr ak:aka am:amh an:arg ar:ara as:asm av:ava ay:aym az:aze ba:bak be:bel bg:bul bh:bih bi:bis bm:bam bn:ben bo:bod br:bre bs:bos ca:cat ce:che ch:cha co:cos cr:cre cs:ces cu:chu cv:chv cy:cym da:dan de:deu dv:div dz:dzo ee:ewe el:ell en:eng eo:epo es:spa et:est eu:eus fa:fas ff:ful fi:fin fj:fij fo:fao fr:fra fy:fry ga:gle gd:gla gl:glg gn:grn gu:guj gv:glv ha:hau he:heb hi:hin ho:hmo hr:hrv ht:hat hu:hun hy:hye hz:her ia:ina id:ind ie:ile ig:ibo ii:iii ik:ipk io:ido is:isl it:ita iu:iku ja:jpn jv:jav ka:kat kg:kon ki:kik kj:kua kk:kaz kl:kal km:khm kn:kan ko:kor kr:kau ks:kas ku:kur kv:kom kw:cor ky:kir la:lat lb:ltz lg:lug li:lim ln:lin lo:lao lt:lit lu:lub lv:lav mg:mlg mh:mah mi:mri mk:mkd ml:mal mn:mon mr:mar ms:msa mt:mlt my:mya na:nau nb:nob nd:nde ne:nep ng:ndo nl:nld nn:nno no:nor nr:nbl nv:nav ny:nya oc:oci oj:oji om:orm or:ori os:oss pa:pan pi:pli pl:pol ps:pus pt:por qu:que rm:roh rn:run ro:ron ru:rus rw:kin sa:san sc:srd sd:snd se:sme sg:sag si:sin sk:slk sl:slv sm:smo sn:sna so:som sq:sqi sr:srp ss:ssw st:sot su:sun sv:swe sw:swa ta:tam te:tel tg:tgk th:tha ti:tir tk:tuk tl:tgl tn:tsn to:ton tr:tur ts:tso tt:tat tw:twi ty:tah ug:uig uk:ukr ur:urd uz:uzb ve:ven vi:vie vo:vol wa:wln wo:wol xh:xho yi:yid yo:yor za:zha zh:zho zu:zul "

# Sort key for human order: numbers are compared as numbers ("2. Intro" before "10. Outro"), letters without case.
# Every number in the name is padded with zeros to 20 digits, e.g. "10. Outro" -> "00000000000000000010. outro"
human_sort_key() {
    local rest="${1,,}" key="" number
    while [[ "$rest" =~ ^([^0-9]*)([0-9]+)(.*)$ ]]; do
        number="${BASH_REMATCH[2]}"
        if [ ${#number} -lt 20 ]; then
            number="00000000000000000000$number"
            number="${number: -20}"
        fi
        key+="${BASH_REMATCH[1]}$number"
        rest="${BASH_REMATCH[3]}"
    done
    printf '%s' "$key$rest"
}

# Adds the video files of a folder and of all its subfolders to LIB_FILES, in human order (human_sort_key).
# Files and subfolders of a folder are sorted together by name, so "1. Intro.mp4", "2. Basics/", "3. Outro.mp4" stay in this order.
# Hidden files and folders (name starts with ".") are skipped, folder links are not followed.
# shortcut: names with a tab or a line break are skipped (the lists here are one name per line)
list_library_videos() {
    local folder="$1" entry name extension sortLines=()
    for entry in "$folder"/*; do
        [ -e "$entry" ] || continue
        name="${entry##*/}"
        if [[ "$name" == *$'\n'* || "$name" == *$'\t'* ]]; then
            echo "note=Skipped (a tab or a line break in the name): $entry"
            continue
        fi
        sortLines+=("$(human_sort_key "$name")"$'\t'"$name")
    done
    [ ${#sortLines[@]} -gt 0 ] || return 0
    while IFS=$'\t' read -r _ name; do
        entry="$folder/$name"
        if [ -d "$entry" ]; then
            [ -L "$entry" ] || list_library_videos "$entry"
        elif [ -f "$entry" ] && [[ "$name" == *.* ]]; then
            extension="${name##*.}"
            if [[ "$MERGE_VIDEO_EXTENSIONS" == *" ${extension,,} "* ]]; then
                LIB_FILES+=("$entry")
            fi
        fi
    done < <(printf '%s\n' "${sortLines[@]}" | LC_ALL=C sort -t $'\t' -k1,1 -k2,2)
}

# Reads what the merge needs to know about one video with one ffprobe call, into the M_* arrays at index $1.
# Returns 1 if ffprobe finds no video stream (cover pictures do not count) or no duration.
#   M_DUR_US = duration in microseconds (exact: ffprobe gives 6 decimals); M_W, M_H = the size shown (swapped for a
#   video rotated by 90 or 270 degrees, ffmpeg turns it upright); M_SAR = pixel aspect ("1:1" = square pixels);
#   M_SUBS = text subtitle tracks "number:codec:language" (number for -map 0:s:<number>, language "und" if not set)
merge_probe_video() {
    local i="$1" path="$2" line
    line="$(ffprobe -v error -show_entries "format=duration:stream=index,codec_type,codec_name,width,height,sample_aspect_ratio,r_frame_rate,pix_fmt,color_transfer,sample_rate,bit_rate:stream_disposition=attached_pic:stream_tags=language:stream_side_data=rotation" \
        -of flat -i "$path" 2>/dev/null | LC_ALL=C awk -v textCodecs="$MERGE_TEXT_SUBTITLE_CODECS" '
        function value(text) { sub(/^[^=]*=/, "", text); gsub(/^"|"$/, "", text); return text }
        # "-" for an empty value: bash read with IFS=tab would merge two tabs in a row and shift the fields
        function f(text) { return (text == "") ? "-" : text }
        /^format\.duration=/ { duration = value($0) }
        /^streams\.stream\.[0-9]+\./ {
            split($0, keyParts, ".")
            n = keyParts[3] + 0
            if (n + 1 > count) count = n + 1
            key = $0
            sub(/^streams\.stream\.[0-9]+\./, "", key)
            sub(/=.*/, "", key)
            if (key ~ /^side_data_list\.side_data\.[0-9]+\.rotation$/) key = "rotation"
            field[n, key] = value($0)
        }
        END {
            video = -1; audio = -1; subtitleNumber = 0; subs = ""
            for (n = 0; n < count; n++) {
                type = field[n, "codec_type"]
                if (type == "video" && video < 0 && field[n, "disposition.attached_pic"] != "1") video = n
                if (type == "audio" && audio < 0) audio = n
                if (type == "subtitle") {
                    if (index(textCodecs, " " field[n, "codec_name"] " ") > 0) {
                        language = tolower(field[n, "tags.language"])
                        if (language == "") language = "und"
                        subs = subs (subs == "" ? "" : ",") subtitleNumber ":" field[n, "codec_name"] ":" language
                    }
                    subtitleNumber++
                }
            }
            if (video < 0 || duration == "" || duration == "N/A") exit
            split(duration, d, ".")
            us = d[1] * 1000000 + substr(d[2] "000000", 1, 6)
            if (us <= 0) exit
            width = field[video, "width"]; height = field[video, "height"]
            rotation = field[video, "rotation"] + 0
            if (rotation < 0) rotation = -rotation
            if (rotation % 180 == 90) { t = width; width = height; height = t }
            kbps = 0
            if (audio >= 0 && field[audio, "bit_rate"] ~ /^[0-9]+$/) kbps = int(field[audio, "bit_rate"] / 1000)
            printf "%.0f\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n", us, f(field[video, "index"]), f(field[video, "codec_name"]),
                f(width), f(height), (rotation != 0 ? "yes" : "no"), f(field[video, "sample_aspect_ratio"]), f(field[video, "pix_fmt"]),
                f(field[video, "color_transfer"]), f(field[video, "r_frame_rate"]), (audio >= 0 ? "yes" : "no"),
                (audio >= 0 ? f(field[audio, "sample_rate"]) : "-"), kbps, f(subs)
        }')"
    [ -n "$line" ] || return 1
    M_PATH[i]="$path"
    IFS=$'\t' read -r M_DUR_US[i] M_VIDX[i] M_VCODEC[i] M_W[i] M_H[i] M_ROT[i] M_SAR[i] M_PIXFMT[i] M_TRC[i] M_FPS[i] \
        M_AUDIO[i] M_SR[i] M_KBPS[i] M_SUBS[i] <<<"$line"
    local name
    for name in M_SAR M_PIXFMT M_TRC M_FPS M_SR M_SUBS M_VCODEC; do
        declare -n field="$name"
        [ "${field[i]}" = "-" ] && field[i]=""
        unset -n field
    done
    M_HDR[i]="no"
    case "${M_TRC[i]}" in smpte2084|arib-std-b67) M_HDR[i]="yes" ;; esac
    read -r M_SIZE[i] M_MTIME[i] < <(stat -c '%s %Y' -- "$path")
    M_REL[i]="${path:${#LIBRARY}+1}"
    return 0
}

# Finds and reads all videos of the library (LIBRARY): LIB_FILES and the M_* arrays (same index).
# Unreadable videos are listed (unreadable=...) and stop the merge, as on Windows.
merge_read_library() {
    LIB_FILES=()
    M_PATH=(); M_DUR_US=(); M_VIDX=(); M_VCODEC=(); M_W=(); M_H=(); M_ROT=(); M_SAR=(); M_PIXFMT=(); M_TRC=(); M_FPS=()
    M_AUDIO=(); M_SR=(); M_KBPS=(); M_SUBS=(); M_HDR=(); M_SIZE=(); M_MTIME=(); M_REL=()
    list_library_videos "$LIBRARY"
    [ ${#LIB_FILES[@]} -gt 0 ] || die "No video files found in this folder or its subfolders: $LIBRARY"
    local i unreadable=0
    echo "probe_count=${#LIB_FILES[@]}"
    for i in "${!LIB_FILES[@]}"; do
        echo "probe_number=$((i + 1))"
        if ! merge_probe_video "$i" "${LIB_FILES[i]}"; then
            echo "unreadable=${LIB_FILES[i]}"
            unreadable=$((unreadable + 1))
        fi
    done
    if [ "$unreadable" -gt 0 ]; then
        die "$unreadable file(s) have no video or no duration that ffprobe can read (unreadable=... above), so the merge cannot continue."
    fi
}

# Microseconds as seconds with 6 decimals, e.g. 658610771 -> 658.610771
format_us() {
    printf '%d.%06d' $(($1 / 1000000)) $(($1 % 1000000))
}

# h:mm:ss (hours go past 23), from seconds (with decimals)
format_hms() {
    awk -v s="$1" 'BEGIN { t = int(s + 0.5); printf "%d:%02d:%02d", int(t / 3600), int(t / 60) % 60, t % 60 }'
}

# "1 video", "2 videos"
video_count_text() {
    if [ "$1" -eq 1 ]; then echo "1 video"; else echo "$1 videos"; fi
}

# The output files: one for the whole library (G_NAME[0] = name of the library folder), or with --per-folder yes one per
# top-level folder (videos directly in the library folder go together into one file named after the library folder).
# G_NAME[g] = file name without .mp4, G_VIDEOS[g] = indexes of its videos (space separated, human order)
merge_groups() {
    local perFolder="$1" i groupName g found
    G_NAME=(); G_VIDEOS=()
    for i in "${!LIB_FILES[@]}"; do
        groupName="$LIBRARY_NAME"
        if [ "$perFolder" = "yes" ] && [[ "${M_REL[i]}" == */* ]]; then
            groupName="${M_REL[i]%%/*}"
        fi
        found=-1
        for g in "${!G_NAME[@]}"; do
            if [ "${G_NAME[g]}" = "$groupName" ]; then found="$g"; break; fi
        done
        if [ "$found" -lt 0 ]; then
            found=${#G_NAME[@]}
            G_NAME[found]="$groupName"
            G_VIDEOS[found]=""
        fi
        G_VIDEOS[found]+="$i "
    done
}

# The most common of the arguments (if several are equally common, the one that comes first)
most_common() {
    printf '%s\n' "$@" | awk '{ if (!($0 in count)) order[n++] = $0; count[$0]++ }
        END { best = order[0]; for (i = 1; i < n; i++) if (count[order[i]] > count[best]) best = order[i]; print best }'
}

# The most common size of the first output file above 1080p ("<W>x<H>", "" if there is none); $1 = yes: one file per folder
merge_above_1080p() {
    local g i size sizes videos
    merge_groups "$1"
    for g in "${!G_NAME[@]}"; do
        sizes=()
        read -r -a videos <<<"${G_VIDEOS[g]}"
        for i in "${videos[@]}"; do sizes+=("${M_W[i]}x${M_H[i]}"); done
        size="$(most_common "${sizes[@]}")"
        if [ -n "$(size_1080p "${size%x*}" "${size#*x}")" ]; then echo "$size"; return; fi
    done
}

# "" if lossless is possible for the videos (indexes), else the reason, e.g.
# "the videos have different sizes: 1280x720 (147 videos), 1920x1080 (1 video)". Lossless keeps every pixel, so the videos
# must have the same size, pixel shape, pixel format and colour transfer; with $1 = yes (every frame kept) also the same frame rate.
merge_lossless_problem() {
    local keepEveryFrame="$1" i
    shift
    local sizes=() shapes=() formats=() transfers=() rates=()
    for i in "$@"; do
        sizes+=("${M_W[i]}x${M_H[i]}"); shapes+=("${M_SAR[i]}"); formats+=("${M_PIXFMT[i]}"); transfers+=("${M_TRC[i]}"); rates+=("${M_FPS[i]}")
    done
    local check
    for check in sizes "pixel shapes" "pixel formats" "colour transfers" "frame rates"; do
        local values=()
        case "$check" in
            sizes) values=("${sizes[@]}") ;;
            "pixel shapes") values=("${shapes[@]}") ;;
            "pixel formats") values=("${formats[@]}") ;;
            "colour transfers") values=("${transfers[@]}") ;;
            "frame rates") [ "$keepEveryFrame" = "yes" ] || continue; values=("${rates[@]}") ;;
        esac
        local text
        text="$(printf '%s\n' "${values[@]}" | awk -v name="$check" '{ if (!($0 in count)) order[n++] = $0; count[$0]++ }
            END {
                if (n < 2) exit
                text = "the videos have different " name ": "
                for (i = 0; i < n; i++) text = text (i ? ", " : "") order[i] " (" count[order[i]] (count[order[i]] == 1 ? " video)" : " videos)")
                print text
            }')"
        if [ -n "$text" ]; then
            echo "$text"
            return
        fi
    done
}

# The first lossless problem of the output files of a grouping (yes = one file per top-level folder)
merge_lossless_problem_of() {
    local perFolder="$1" keepEveryFrame="$2" g problem
    merge_groups "$perFolder"
    for g in "${!G_NAME[@]}"; do
        # shellcheck disable=SC2086 # G_VIDEOS is a list of numbers
        problem="$(merge_lossless_problem "$keepEveryFrame" ${G_VIDEOS[g]})"
        if [ -n "$problem" ]; then
            echo "$problem"
            return
        fi
    done
}

# AAC "original bitrate" of a merge: the highest audio bitrate of the videos (320 if one cannot be read)
merge_highest_audio_kbps() {
    local i highest=0
    for i in "${!LIB_FILES[@]}"; do
        [ "${M_AUDIO[i]}" = "yes" ] || continue
        if [ "${M_KBPS[i]}" -eq 0 ]; then
            echo 320
            return
        fi
        [ "${M_KBPS[i]}" -gt "$highest" ] && highest="${M_KBPS[i]}"
    done
    echo "$highest"
}

# The subtitles of video $1, one per language label, into SUB_LABELS (in order) and SUB_SOURCE[label] = "kind<TAB>path<TAB>track":
#   files next to the video: <video name>.vtt / .srt / .ass / .ssa (label "und"), or with a language between the name and
#   the extension, e.g. "1. Intro.en.vtt" (label "en"); text subtitle tracks inside the video (label = their language).
#   Labels are lower case; "en" and "eng" are different labels. A file "<name>.x.vtt" that belongs to another video
#   "<name>.x.mp4" in the same folder is not used. Same label more than once: the first of .vtt, .srt, .ass, .ssa, track.
merge_subtitle_sources() {
    local i="$1" folder videoName file fileName extension kind label other skip track number codec language
    folder="$(dirname -- "${M_PATH[i]}")"
    videoName="$(basename -- "${M_PATH[i]}")"
    videoName="${videoName%.*}"
    SUB_LABELS=()
    declare -gA SUB_SOURCE=()
    for kind in vtt srt ass ssa; do
        for file in "$folder"/*; do
            [ -f "$file" ] || continue
            fileName="${file##*/}"
            [[ "$fileName" == *.* ]] || continue
            extension="${fileName##*.}"
            [ "${extension,,}" = "$kind" ] || continue
            fileName="${fileName%.*}"
            if [ "$fileName" = "$videoName" ]; then
                label="und"
            elif [[ "$fileName" == "$videoName."* ]]; then
                label="${fileName:${#videoName}+1}"
                label="${label,,}"
            else
                continue
            fi
            skip="no"
            while IFS= read -r other; do
                if [ -n "$other" ] && [ "$other" != "$videoName" ] && [ ${#other} -gt ${#videoName} ] &&
                    { [ "$fileName" = "$other" ] || [[ "$fileName" == "$other."* ]]; }; then
                    skip="yes"
                fi
            done <<<"${FOLDER_VIDEO_NAMES[$folder]:-}"
            [ "$skip" = "no" ] || continue
            if [ -z "${SUB_SOURCE[$label]+set}" ]; then
                SUB_LABELS+=("$label")
                SUB_SOURCE[$label]="$kind"$'\t'"$file"$'\t'"-1"
            fi
        done
    done
    local tracks=()
    IFS=, read -r -a tracks <<<"${M_SUBS[i]}"
    for track in "${tracks[@]}"; do
        IFS=: read -r number codec language <<<"$track"
        if [ -z "${SUB_SOURCE[$language]+set}" ]; then
            SUB_LABELS+=("$language")
            SUB_SOURCE[$language]="track"$'\t'"${M_PATH[i]}"$'\t'"$number"
        fi
    done
}

# FOLDER_VIDEO_NAMES[folder] = names (without extension) of the videos in that folder, one per line (for merge_subtitle_sources)
merge_folder_video_names() {
    local i name
    declare -gA FOLDER_VIDEO_NAMES=()
    for i in "${!LIB_FILES[@]}"; do
        name="$(basename -- "${M_PATH[i]}")"
        FOLDER_VIDEO_NAMES[$(dirname -- "${M_PATH[i]}")]+="${name%.*}"$'\n'
    done
}

# merge-scan <library>: everything the Merge Library tab shows before the options (key=value lines, see the help)
merge_scan() {
    [ -d "${1:-}" ] || die "folder not found: ${1:-}"
    LIBRARY="$(realpath -- "$1")"
    [ "$LIBRARY" != "/" ] || die "the library cannot be / (choose a folder)"
    LIBRARY_NAME="${LIBRARY##*/}"
    merge_read_library
    local i totalUs=0 anyAudio="no" anyHdr="no" label
    echo "library=$LIBRARY"
    echo "video_count=${#LIB_FILES[@]}"
    for i in "${!LIB_FILES[@]}"; do
        echo "video=${M_DUR_US[i]}|${M_AUDIO[i]}|${M_REL[i]}"
        totalUs=$((totalUs + M_DUR_US[i]))
        [ "${M_AUDIO[i]}" = "yes" ] && anyAudio="yes"
        [ "${M_HDR[i]}" = "yes" ] && anyHdr="yes"
    done
    echo "total_us=$totalUs"
    merge_groups yes
    echo "folder_groups=${#G_NAME[@]}"
    echo "any_audio=$anyAudio"
    echo "any_hdr=$anyHdr"
    echo "highest_audio_kbps=$(merge_highest_audio_kbps)"
    merge_folder_video_names
    local -A labelCount=()
    local labelOrder=()
    for i in "${!LIB_FILES[@]}"; do
        merge_subtitle_sources "$i"
        for label in "${SUB_LABELS[@]}"; do
            if [ -z "${labelCount[$label]+set}" ]; then
                labelOrder+=("$label")
                labelCount[$label]=0
            fi
            labelCount[$label]=$((labelCount[$label] + 1))
        done
    done
    for label in "${labelOrder[@]}"; do
        echo "subtitles=${labelCount[$label]}|$label"
    done
    echo "above_1080p_one=$(merge_above_1080p no)"
    echo "above_1080p_folder=$(merge_above_1080p yes)"
    echo "lossless_one_every=$(merge_lossless_problem_of no yes)"
    echo "lossless_one_max=$(merge_lossless_problem_of no no)"
    echo "lossless_folder_every=$(merge_lossless_problem_of yes yes)"
    echo "lossless_folder_max=$(merge_lossless_problem_of yes no)"
    echo "default_output_dir=$(dirname -- "$LIBRARY")"
}

# Reads the options of merge into the OPT_* variables and the library folder into LIBRARY
parse_merge_options() {
    OPT_MODE="reduce"; OPT_WHATSAPP="normal"; OPT_RATIO="2"; OPT_CODEC="hevc"; OPT_QUALITY="good"; OPT_PRESET="medium"; OPT_FPS="original"
    OPT_VFR_TYPE="movie"; OPT_AUDIO="opus-96"; OPT_MONO="no"; OPT_OUTPUT_DIR=""; OPT_DRY_RUN="no"; OPT_HDR="tonemap"
    OPT_TARGET_MB="180"; OPT_PER_FOLDER="no"; OPT_SUBTITLES="both"; OPT_ESTIMATE="no"; OPT_GPU="none"; OPT_RESOLUTION="1080p"
    LIBRARY=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --dry-run | --estimate-lossless | --) ;;
            --*) [ $# -ge 2 ] || die "$1 needs a value" ;;
        esac
        case "$1" in
            --mode) OPT_MODE="${2:-}"; shift 2 ;;
            --ratio) OPT_RATIO="${2:-}"; shift 2 ;;
            --codec) OPT_CODEC="${2:-}"; shift 2 ;;
            --quality) OPT_QUALITY="${2:-}"; shift 2 ;;
            --preset) OPT_PRESET="${2:-}"; shift 2 ;;
            --fps) OPT_FPS="${2:-}"; shift 2 ;;
            --vfr-type) OPT_VFR_TYPE="${2:-}"; shift 2 ;;
            --audio) OPT_AUDIO="${2:-}"; shift 2 ;;
            --mono) OPT_MONO="${2:-}"; shift 2 ;;
            --target-mb) OPT_TARGET_MB="${2:-}"; shift 2 ;;
            --resolution) OPT_RESOLUTION="${2:-}"; shift 2 ;;
            --per-folder) OPT_PER_FOLDER="${2:-}"; shift 2 ;;
            --subtitles) OPT_SUBTITLES="${2:-}"; shift 2 ;;
            --output-dir) OPT_OUTPUT_DIR="${2:-}"; shift 2 ;;
            --estimate-lossless) OPT_ESTIMATE="yes"; shift ;;
            --gpu) OPT_GPU="${2:-}"; shift 2 ;;
            --dry-run) OPT_DRY_RUN="yes"; shift ;;
            --) LIBRARY="${2:-}"; shift $# ;;
            -*) die "unknown option $1" ;;
            *) LIBRARY="$1"; shift ;;
        esac
    done
    [ -n "$LIBRARY" ] || die "no library folder given"
    [ -d "$LIBRARY" ] || die "folder not found: $LIBRARY"
    LIBRARY="$(realpath -- "$LIBRARY")"
    [ "$LIBRARY" != "/" ] || die "the library cannot be / (choose a folder)"
    LIBRARY_NAME="${LIBRARY##*/}"

    case "$OPT_MODE" in reduce|speedup|target-size|lossless) ;; *) die "merge --mode must be reduce, speedup, target-size or lossless" ;; esac
    [[ "$SPEED_UP_RATIOS" == *" $OPT_RATIO "* ]] || die "--ratio must be one of$SPEED_UP_RATIOS"
    case "$OPT_CODEC" in hevc|av1) ;; *) die "--codec must be hevc or av1" ;; esac
    case "$OPT_PRESET" in medium|slow) ;; *) die "--preset must be medium or slow" ;; esac
    case "$OPT_VFR_TYPE" in movie|screen) ;; *) die "--vfr-type must be movie or screen" ;; esac
    case "$OPT_MONO" in yes|no) ;; *) die "--mono must be yes or no" ;; esac
    case "$OPT_RESOLUTION" in original|1080p) ;; *) die "--resolution must be original or 1080p" ;; esac
    case "$OPT_PER_FOLDER" in yes|no) ;; *) die "--per-folder must be yes or no" ;; esac
    case "$OPT_SUBTITLES" in none|embed|separate|both) ;; *) die "--subtitles must be none, embed, separate or both" ;; esac
    case "$OPT_GPU" in none|nvenc|qsv|vaapi) ;; *) die "--gpu must be none, nvenc, qsv or vaapi" ;; esac
    [ -n "$(audio_choice "$OPT_AUDIO")" ] || die "--audio must be one of aac-up-to-320, aac-up-to-160, aac-128, aac-96, aac-64, opus-128, opus-96, opus-64, opus-40, opus-32, opus-24, none"
    [ "$OPT_AUDIO" != "untouched" ] || die "untouched audio is not possible in a merge: the parts have FLAC audio, the join encodes it once"
    if [ "$OPT_MODE" = "target-size" ]; then
        check_target_mb
    fi
    if [ "$OPT_MODE" = "lossless" ]; then
        [ "$OPT_CODEC" = "hevc" ] || die "lossless is only offered for HEVC"
        case "$OPT_FPS" in original|60|30|24) ;; *) die "lossless --fps must be original, 60, 30 or 24 (at most N)" ;; esac
        CRF=0
    else
        case "$OPT_FPS" in original|60|30|24|vfr|vfr60|vfr30|vfr24) ;; *) die "--fps must be original, 60, 30, 24, vfr, vfr60, vfr30 or vfr24" ;; esac
        local maxCrf=51
        [ "$OPT_CODEC" = "av1" ] && maxCrf=63
        case "$OPT_QUALITY" in
            good) CRF=28; [ "$OPT_CODEC" = "av1" ] && CRF=35 ;;
            normal) CRF=32; [ "$OPT_CODEC" = "av1" ] && CRF=45 ;;
            low) CRF=35; [ "$OPT_CODEC" = "av1" ] && CRF=55 ;;
            *)
                [[ "$OPT_QUALITY" =~ ^[0-9]+$ ]] && [ "$OPT_QUALITY" -ge 1 ] && [ "$OPT_QUALITY" -le "$maxCrf" ] ||
                    die "--quality must be good, normal, low or a CRF from 1 to $maxCrf"
                CRF="$OPT_QUALITY" ;;
        esac
    fi

    if [ -z "$OPT_OUTPUT_DIR" ]; then
        OPT_OUTPUT_DIR="$(dirname -- "$LIBRARY")"
    fi
    [ -d "$OPT_OUTPUT_DIR" ] || die "output folder not found: $OPT_OUTPUT_DIR"
    OPT_OUTPUT_DIR="$(realpath -- "$OPT_OUTPUT_DIR")"
    if [ "$OPT_OUTPUT_DIR" = "$LIBRARY" ] || [[ "$OPT_OUTPUT_DIR" == "$LIBRARY/"* ]]; then
        die "The output folder must not be inside the library (the output would be part of the library the next time)."
    fi
}

# MERGE_AUDIO_ARGS (audio options of the join) and MERGE_AUDIO_KBPS, MERGE_WITH_AUDIO (yes|no)
#   Target size: Opus 64k mono (--mono yes) or Opus 96k stereo, as WhatsApp 180 MB. Other modes: the Audio choice;
#   "original bitrate" = the highest audio bitrate of the videos. The parts have stereo audio, so mono is a mix-down here.
merge_set_audio() {
    local i anyAudio="no" encoder kbps maxKbps highest
    MERGE_AUDIO_ARGS=(); MERGE_AUDIO_KBPS=0; MERGE_WITH_AUDIO="no"
    for i in "${!LIB_FILES[@]}"; do
        [ "${M_AUDIO[i]}" = "yes" ] && anyAudio="yes"
    done
    if [ "$anyAudio" = "no" ]; then
        echo "note=No video has an audio track, output will be without audio."
        return
    fi
    if [ "$OPT_MODE" = "speedup" ] && speed_up_without_audio; then
        echo "note=Speed up ${OPT_RATIO}x: the output is without audio (7x and more)."
        return
    fi
    [ "$OPT_AUDIO" != "none" ] || return
    MERGE_WITH_AUDIO="yes"
    if [ "$OPT_MODE" = "target-size" ]; then
        if [ "$OPT_MONO" = "yes" ]; then
            MERGE_AUDIO_ARGS=(-c:a libopus -b:a 64k -af "aresample=ochl=mono:rematrix_maxval=1")
            MERGE_AUDIO_KBPS=64
            echo "note=Audio: Opus 64k mono (left and right are the same), the size math subtracts 64 kbit/s."
        else
            MERGE_AUDIO_ARGS=(-c:a libopus -b:a 96k)
            MERGE_AUDIO_KBPS=96
            echo "note=Audio: Opus 96k stereo, the size math subtracts 96 kbit/s."
        fi
        return
    fi
    read -r encoder kbps maxKbps <<<"$(audio_choice "$OPT_AUDIO")"
    if [ "$kbps" -eq 0 ]; then
        highest="$(merge_highest_audio_kbps)"
        echo "note=AAC 'original bitrate' = the highest audio bitrate of the videos: ${highest}k."
        kbps="$maxKbps"
        [ "$highest" -lt "$maxKbps" ] && kbps="$highest"
    fi
    MERGE_AUDIO_KBPS="$kbps"
    MERGE_AUDIO_ARGS=(-c:a "$encoder" -b:a "${kbps}k")
    if [ "$OPT_MONO" = "yes" ]; then
        MERGE_AUDIO_ARGS+=(-af "aresample=ochl=mono:rematrix_maxval=1")
    fi
}

# The plan of output file $1 (G_* arrays): format, parts with times, bitrate. Sets the P_* values of this file:
#   P_SOURCE_W, P_SOURCE_H = the most common size; P_W, P_H = the size of the output: the same, or 1080p of it (--resolution).
#   A video with another size is scaled to fit, with black bars; P_FPS = the most common
#   frame rate, P_MIXED_FPS = yes if the videos have different ones; P_SR = the audio sample rate if all videos with audio
#   have the same, else 48000; P_PARTS = video indexes; P_DUR_US[k], P_OFFSET_US[k] of part k; P_TOTAL_US
#   Part duration = video duration / speed-up ratio, rounded down to microseconds (rounded down: a frame exactly at the end of
#   a part belongs to the next part; tested on Windows, 4.0 s at 1.5x as 2.666667 kept a frame twice); start = sum before it.
#   Target size: video bitrate = floor(MB x 8000 / duration in seconds) - audio kbit/s (same math as 180 MB: 180 x 8000 = 1440000).
merge_plan() {
    local g="$1" i k sizes=() rates=() rates_unique sampleRates="" offset=0 ratio100
    read -r -a P_PARTS <<<"${G_VIDEOS[g]}"
    P_NAME="${G_NAME[g]}"
    P_GROUP="$g"
    for i in "${P_PARTS[@]}"; do
        sizes+=("${M_W[i]}x${M_H[i]}")
        rates+=("${M_FPS[i]}")
        if [ "${M_AUDIO[i]}" = "yes" ] && [[ " $sampleRates " != *" ${M_SR[i]} "* ]]; then
            sampleRates+=" ${M_SR[i]}"
        fi
    done
    local size
    size="$(most_common "${sizes[@]}")"
    P_SOURCE_W="${size%x*}"; P_SOURCE_H="${size#*x}"
    P_W="$P_SOURCE_W"; P_H="$P_SOURCE_H"
    if [ "$OPT_RESOLUTION" = "1080p" ] && [ "$OPT_MODE" != "lossless" ]; then
        size="$(size_1080p "$P_W" "$P_H")"
        if [ -n "$size" ]; then P_W="${size% *}"; P_H="${size#* }"; fi
    fi
    P_FPS="$(most_common "${rates[@]}")"
    P_MAX_FPS="$(printf '%s\n' "${rates[@]}" | awk -F/ '{ v = $1 / ($2 ? $2 : 1) } v > max { max = v; rate = $0 } END { print rate }')"
    rates_unique="$(printf '%s\n' "${rates[@]}" | sort -u | wc -l)"
    P_MIXED_FPS="no"
    [ "$rates_unique" -gt 1 ] && P_MIXED_FPS="yes"
    read -r -a sampleRates <<<"$sampleRates"
    P_SR=48000
    [ ${#sampleRates[@]} -eq 1 ] && P_SR="${sampleRates[0]}"
    ratio100=100
    if [ "$OPT_MODE" = "speedup" ]; then
        ratio100="$(awk -v r="$OPT_RATIO" 'BEGIN { printf "%d", r * 100 + 0.5 }')"
    fi
    P_RATIO100="$ratio100"
    P_DUR_US=(); P_OFFSET_US=()
    P_TAG_BT709="no"
    for k in "${!P_PARTS[@]}"; do
        i="${P_PARTS[k]}"
        P_DUR_US[k]=$((M_DUR_US[i] * 100 / ratio100))
        P_OFFSET_US[k]="$offset"
        offset=$((offset + P_DUR_US[k]))
        [ "${M_HDR[i]}" = "yes" ] && [ "$OPT_MODE" != "lossless" ] && P_TAG_BT709="yes"
    done
    P_TOTAL_US="$offset"
    P_FOLDER="$OPT_OUTPUT_DIR/$P_NAME.parts"
    P_VIDEO_KBPS=0
    P_ERROR=""
    if [ "$OPT_MODE" = "target-size" ]; then
        P_VIDEO_KBPS=$((OPT_TARGET_MB * 8000 * 1000000 / P_TOTAL_US - MERGE_AUDIO_KBPS))
        if [ "$P_VIDEO_KBPS" -le 0 ]; then
            P_ERROR="$P_NAME: $OPT_TARGET_MB MB is too small for $(format_hms "$(format_us "$P_TOTAL_US")") of video (the audio alone needs $MERGE_AUDIO_KBPS kbit/s), at least $(( ((MERGE_AUDIO_KBPS + 1) * P_TOTAL_US + 8000 * 1000000 - 1) / (8000 * 1000000) )) MB."
        elif [ "$OPT_CODEC" = "av1" ] && [ "$P_VIDEO_KBPS" -gt "$SVT_AV1_MAX_KBPS" ]; then
            echo "note=$P_NAME: SVT-AV1 takes at most $SVT_AV1_MAX_KBPS kbit/s (the size math gives ${P_VIDEO_KBPS}k), so the output is smaller than $OPT_TARGET_MB MB."
            P_VIDEO_KBPS="$SVT_AV1_MAX_KBPS"
        fi
    fi
    merge_set_gpu
}

# The pixel shapes (M_SAR) that are square: 1:1, and not stored in the video (0:1, N/A or "", which matches the two spaces at
# the end), which players show as square
MERGE_SQUARE_PIXELS=" 1:1 0:1 N/A  "

# Why the CPU must decode video i of the current plan ("" if the GPU can do all of it): the full GPU transcode scales only a
# video of the most common size to 1080p, it does not turn or pad the picture, and does not decode every codec. The GPU
# encodes the video in both cases.
#   shortcut: scaling with black bars could run on the GPU (scale_cuda + pad_cuda), worth it for libraries of mixed sizes
merge_cpu_decode_reason() {
    local i="$1"
    if [ -n "${MERGE_CPU_DECODE[i]:-}" ]; then
        echo "the full GPU transcode failed"
    elif [ "${M_W[i]}x${M_H[i]}" != "${P_W}x${P_H}" ] && [ "${M_W[i]}x${M_H[i]}" != "${P_SOURCE_W}x${P_SOURCE_H}" ]; then
        echo "${M_W[i]}x${M_H[i]} is scaled to ${P_W}x${P_H}"
    elif [ "${M_ROT[i]}" = "yes" ]; then
        echo "rotated video, turned upright"
    elif [[ "$MERGE_SQUARE_PIXELS" != *" ${M_SAR[i]} "* ]]; then
        echo "non-square pixels (${M_SAR[i]}), made square"
    elif [ "$(gpu_decodes "${M_VCODEC[i]}")" = "no" ]; then
        echo "video is ${M_VCODEC[i]}"
    fi
}

# P_USE_GPU (yes|no) and P_ENCODER_NOTE of the current plan: the GPU encodes Reduce quality and Speed up, every part of the
# file (all parts of one file must come from the same encoder, see "Headers of the parts"), but not after a GPU failure in
# this file (MERGE_GPU_FAILED). P_ENCODER_NOTE = why the CPU encodes, or which videos the CPU decodes for the GPU.
merge_set_gpu() {
    local k reason reasons=()
    P_USE_GPU="no"
    P_ENCODER_NOTE=""
    [ "$OPT_GPU" != "none" ] || return
    case "$OPT_MODE" in
        lossless) P_ENCODER_NOTE="Lossless runs on the CPU only (libx265, every frame bit-identical)."; return ;;
        target-size) P_ENCODER_NOTE="2-pass encoding runs on the CPU only (only 2-pass hits the target size exactly)."; return ;;
    esac
    if [ "${MERGE_GPU_FAILED[$P_GROUP]:-no}" = "yes" ]; then
        P_ENCODER_NOTE="The GPU encode failed, so every part of this file is made on the CPU."
        return
    fi
    P_USE_GPU="yes"
    for k in "${!P_PARTS[@]}"; do
        reason="$(merge_cpu_decode_reason "${P_PARTS[k]}")"
        [ -z "$reason" ] || reasons+=("$(merge_part_title "$k"): $reason")
    done
    if [ ${#reasons[@]} -gt 0 ]; then
        P_ENCODER_NOTE="Decoded and scaled on the CPU, encoded on the GPU: $(IFS=';'; echo "${reasons[*]}" | sed 's/;/; /g')"
    fi
}

# Chapter title of part k: the path in the library without extension, folders shown as " / " (e.g. "2. Basics / 10. Tenth")
merge_part_title() {
    local rel="${M_REL[${P_PARTS[$1]}]}"
    rel="${rel%.*}"
    echo "${rel//\// / }"
}

# The ffmpeg commands of part k of the current plan into PART_CMD (one encode) or PART_PASS1 + PART_PASS2 (2-pass), and
# PART_KEY (source file, size, date, commands; a finished part is used again only if its key is the same).
#   Video: the filters and encoder of the single-video tabs, always 8-bit: HDR is tone mapped to SDR (except Lossless, which
#   keeps every pixel). Another size than the output (or rotated, or non-square pixels): scaled to fit with black bars.
#   "Original" FPS with different frame rates in the output file: the most common frame rate (-r).
#   P_TAG_BT709: the file has a tone mapped HDR video (tagged BT.709); the other parts get the same tags with setparams (only
#   the tags change, not the pixels), so all parts have the same headers. SDR video without tags is shown as BT.709 anyway.
#   Audio: 16-bit FLAC, sample rate of the output, stereo, padded with silence (apad) up to the part duration; a video without
#   audio gets silence (anullsrc), so the following videos stay in sync. first_pts=0: audio that starts later than its video
#   gets silence in front; the join ignores a late start time. -frame_size 4096: the same FLAC block size in every part (the join decodes all parts with the FLAC header of the first part; without it, "blocksize 1237 > 1098" errors).
#   -t <part duration>: every part is exactly as long as its video.
merge_part_commands() {
    local k="$1" i duration partName tempPath statsName
    i="${P_PARTS[k]}"
    duration="$(format_us "${P_DUR_US[k]}")"
    partName="$(printf 'part_%04d' $((k + 1)))"
    tempPath="$partName.tmp.mp4"
    statsName="$partName.log"
    local audioInput=() audioArgs=(-an) filters=() filterArgs=() fpsArgs=() tagArgs=() encoderArgs=() mapArgs=(-map "0:${M_VIDX[i]}") rate="${M_FPS[i]}"
    if [ "$MERGE_WITH_AUDIO" = "yes" ]; then
        if [ "${M_AUDIO[i]}" = "yes" ]; then
            local audioFilter="aresample=$P_SR:first_pts=0,apad"
            if [ "$OPT_MODE" = "speedup" ]; then
                audioFilter="$(atempo_filter "$OPT_RATIO"),$audioFilter"
            fi
            audioArgs=(-map 0:a:0 -af "$audioFilter" -ac 2 -sample_fmt s16 -frame_size 4096 -c:a flac)
        else
            audioInput=(-f lavfi -i "anullsrc=channel_layout=stereo:sample_rate=$P_SR")
            audioArgs=(-map 1:a -sample_fmt s16 -frame_size 4096 -c:a flac)
        fi
    fi
    if [ "$OPT_CODEC" = "hevc" ]; then
        tagArgs=(-tag:v hvc1)
    fi
    local endArgs=(-t "$duration" -map_metadata -1 -map_chapters -1 "${tagArgs[@]}" "$tempPath")
    local start=(ffmpeg -hide_banner -nostdin -nostats -progress pipe:1 -y)
    fpsArgs=("${FPS_ARGS[@]}")
    if [ ${#fpsArgs[@]} -eq 0 ] && [ "$P_MIXED_FPS" = "yes" ]; then
        rate="$P_FPS"
        # SVT-AV1 stops above 240 fps, and -fpsmax (set_svt_limits) cannot be used together with -r
        if [ "$OPT_CODEC" = "av1" ] && [ "${rate%/*}" -gt $((240 * ${rate#*/})) ]; then
            rate="240/1"
        fi
        fpsArgs=(-r "$rate")
    fi
    if [ "$OPT_CODEC" = "av1" ] && [ "$OPT_MODE" != "lossless" ]; then
        local limitFor="crf"
        [ "$OPT_MODE" = "target-size" ] && limitFor="2pass"
        set_svt_limits "$rate" "$P_W" "$P_H" "$limitFor"
    fi
    # The join needs the same time base in every part, but ffmpeg picks it from the frame rate (30 fps: 15360, 25 fps: 12800), and
    # a part with another one plays at the wrong speed. 120000 is exact for 23.976, 24, 25, 29.97, 30, 50, 59.94 and 60 fps
    if [ "$P_MIXED_FPS" = "yes" ] && [[ " ${fpsArgs[*]} " != *" -r "* ]]; then
        endArgs=(-video_track_timescale 120000 "${endArgs[@]}")
    fi
    PART_CMD=(); PART_PASS1=(); PART_PASS2=()

    if [ "$OPT_MODE" = "lossless" ]; then
        [ -n "$FPS_FILTER" ] && filterArgs=(-filter:v "$FPS_FILTER")
        PART_CMD=("${start[@]}" -i "${M_PATH[i]}" "${audioInput[@]}" "${mapArgs[@]}" "${filterArgs[@]}" -vcodec libx265 -x265-params lossless=1 \
            -preset "$OPT_PRESET" "${fpsArgs[@]}" "${audioArgs[@]}" "${endArgs[@]}")
    else
        local squarePixels="no" storeSquarePixels="no"
        [[ "$MERGE_SQUARE_PIXELS" == *" ${M_SAR[i]} "* ]] && squarePixels="yes"
        if [ "${M_W[i]}" != "$P_W" ] || [ "${M_H[i]}" != "$P_H" ] || [ "${M_ROT[i]}" = "yes" ] || [ "$squarePixels" = "no" ]; then
            if [ "$squarePixels" = "no" ]; then
                # Non-square pixels: first make them square (shown width = width x pixel aspect)
                filters+=("scale=trunc(iw*sar/2)*2:ih,setsar=1")
            fi
            if [ "$squarePixels" = "yes" ] && [ "${P_W}x${P_H}" != "${P_SOURCE_W}x${P_SOURCE_H}" ] && [ "${M_W[i]}x${M_H[i]}" = "${P_SOURCE_W}x${P_SOURCE_H}" ]; then
                # The most common size made smaller to 1080p: the same shape, no black bars
                filters+=("scale=$P_W:$P_H,setsar=1")
            else
                filters+=("scale=$P_W:$P_H:force_original_aspect_ratio=decrease:force_divisible_by=2,pad=$P_W:$P_H:(ow-iw)/2:(oh-ih)/2,setsar=1")
            fi
        elif [ "${M_SAR[i]}" != "1:1" ]; then
            # Pixel shape not stored in the video: written, so all parts have the same video headers
            storeSquarePixels="yes"
            filters+=("setsar=1")
        fi
        [ "$OPT_MODE" = "speedup" ] && filters+=("setpts=PTS/$OPT_RATIO")
        [ "${M_HDR[i]}" = "yes" ] && filters+=("$TONEMAP_FILTER" "$REMOVE_HDR_METADATA_FILTER")
        [ -n "$FPS_FILTER" ] && filters+=("$FPS_FILTER")
        [ "$P_TAG_BT709" = "yes" ] && filters+=("setparams=color_primaries=bt709:color_trc=bt709:colorspace=bt709")
        if [ ${#filters[@]} -gt 0 ]; then
            filterArgs=(-filter:v "$(IFS=,; echo "${filters[*]}")")
        fi
        if [ "$OPT_MODE" = "target-size" ]; then
            local pass1=() pass2=()
            if [ "$OPT_CODEC" = "av1" ]; then
                encoderArgs=(-c:v libsvtav1 -b:v "${P_VIDEO_KBPS}k" -preset "$SVT_PRESET" -pix_fmt yuv420p -svtav1-params "$SVT_PARAMS" "${SVT_FPS_ARGS[@]}")
                pass1=(-pass 1 -passlogfile "$partName")
                pass2=(-pass 2 -passlogfile "$partName")
            else
                encoderArgs=(-c:v libx265 -b:v "${P_VIDEO_KBPS}k" -preset "$OPT_PRESET" -pix_fmt yuv420p)
                pass1=(-x265-params "pass=1:stats=$statsName")
                pass2=(-x265-params "pass=2:stats=$statsName")
            fi
            PART_PASS1=("${start[@]}" -i "${M_PATH[i]}" "${mapArgs[@]}" "${filterArgs[@]}" "${encoderArgs[@]}" "${fpsArgs[@]}" "${pass1[@]}" \
                -an -t "$duration" -f null /dev/null)
            PART_PASS2=("${start[@]}" -i "${M_PATH[i]}" "${audioInput[@]}" "${mapArgs[@]}" "${filterArgs[@]}" "${encoderArgs[@]}" "${fpsArgs[@]}" \
                "${pass2[@]}" "${audioArgs[@]}" "${endArgs[@]}")
        elif [ "$P_USE_GPU" = "yes" ]; then
            # GPU part: HDR tone mapped, then the same tags as the other parts. PART_GPU_DECODES=no: the filters of the CPU path
            local hdrMode="sdr" speedFilter="" gpuFilter gpuSize=""
            PART_GPU_DECODES="yes"
            [ -z "$(merge_cpu_decode_reason "$i")" ] || PART_GPU_DECODES="no"
            [ "${M_HDR[i]}" = "yes" ] && hdrMode="tonemap"
            [ "$OPT_MODE" = "speedup" ] && speedFilter="setpts=PTS/$OPT_RATIO"
            if [ "$PART_GPU_DECODES" = "yes" ]; then
                [ "${M_W[i]}x${M_H[i]}" = "${P_W}x${P_H}" ] || gpuSize="$P_W:$P_H"
                gpuFilter="$(gpu_video_filter "$speedFilter" "$hdrMode" "$FPS_FILTER" "$gpuSize")"
                # The CPU path sets square pixels too when it scales: all parts need the same headers
                if [ -n "$gpuSize" ] || [ "$storeSquarePixels" = "yes" ]; then gpuFilter+=",setsar=1"; fi
                [ "$P_TAG_BT709" = "yes" ] && gpuFilter+=",setparams=color_primaries=bt709:color_trc=bt709:colorspace=bt709"
            else
                gpuFilter="$(gpu_upload_filter "$(IFS=,; echo "${filters[*]}")" "$hdrMode")"
            fi
            set_gpu_input_args "${M_PATH[i]}" "$PART_GPU_DECODES"
            set_gpu_encoder_args "$hdrMode" "$(fps_is_vfr)"
            # NVENC writes the bit rate limits of the level into the headers, and picks the level from the frame rate: with
            # different frame rates (FPS 60 or VFR) every part gets the level of the fastest video
            if [ "$OPT_GPU" = "nvenc" ] && [ "$OPT_CODEC" = "hevc" ] && [ "$P_MIXED_FPS" = "yes" ]; then
                GPU_ENCODER_ARGS+=(-level:v "$(hevc_level "$P_W" "$P_H" "$P_MAX_FPS")")
            fi
            PART_CMD=("${start[@]}" "${GPU_INPUT_ARGS[@]}" "${audioInput[@]}" "${mapArgs[@]}" -filter:v "$gpuFilter" "${GPU_ENCODER_ARGS[@]}" \
                "${fpsArgs[@]}" "${audioArgs[@]}" "${endArgs[@]}")
        else
            if [ "$OPT_CODEC" = "av1" ]; then
                encoderArgs=(-c:v libsvtav1 -crf "$CRF" -preset "$SVT_PRESET" -pix_fmt yuv420p -svtav1-params "$SVT_PARAMS")
            else
                encoderArgs=(-vcodec libx265 -crf "$CRF" -preset "$OPT_PRESET" -pix_fmt yuv420p)
            fi
            PART_CMD=("${start[@]}" -i "${M_PATH[i]}" "${audioInput[@]}" "${mapArgs[@]}" "${filterArgs[@]}" "${encoderArgs[@]}" "${fpsArgs[@]}" \
                "${audioArgs[@]}" "${endArgs[@]}")
        fi
    fi
    PART_KEY="${M_PATH[i]}|${M_SIZE[i]}|${M_MTIME[i]}"$'\n'"$(printf '%q ' "${PART_CMD[@]}")"$'\n'"$(printf '%q ' "${PART_PASS1[@]}")"$'\n'"$(printf '%q ' "${PART_PASS2[@]}")"
}

# The encoder of the current plan, for the messages
merge_encoder_text() {
    if [ "$P_USE_GPU" = "yes" ]; then
        echo "GPU ($(gpu_kind_text "$OPT_GPU"), $(gpu_encoder_name))"
    else
        echo "CPU ($(cpu_encoder_name))"
    fi
}

# yes if part k was made in an earlier run from the same source file with the same commands (it is used again)
merge_part_done() {
    local partName
    partName="$(printf 'part_%04d' $(($1 + 1)))"
    [ -f "$P_FOLDER/$partName.mp4" ] && [ -f "$P_FOLDER/$partName.key.txt" ] && [ "$(cat -- "$P_FOLDER/$partName.key.txt")" = "$PART_KEY" ]
}

# Deletes the files of a merge in the parts folder by their names (never by a pattern), then the folder if it is empty
merge_remove_parts() {
    local k partName label=1 name
    [ -d "$P_FOLDER" ] || return 0
    for k in "${!P_PARTS[@]}"; do
        partName="$(printf 'part_%04d' $((k + 1)))"
        for name in .mp4 .tmp.mp4 .headers.mp4 .key.txt .log .log.cutree .log.temp .log.cutree.temp -0.log; do
            rm -f -- "$P_FOLDER/$partName$name"
        done
        for label in $(seq 1 "${#P_LABELS[@]}"); do
            rm -f -- "$P_FOLDER/$(printf 'sub_%04d_%d.vtt' $((k + 1)) "$label")"
        done
    done
    for label in $(seq 1 "${#P_LABELS[@]}"); do
        rm -f -- "$P_FOLDER/subtitles_$label.vtt"
    done
    rm -f -- "$P_FOLDER/parts.txt" "$P_FOLDER/chapters.txt"
    rmdir -- "$P_FOLDER" 2>/dev/null || echo "note=The parts folder has other files, it is kept: $P_FOLDER"
}

# ===== HEVC / AV1 headers of the parts =====
# The join copies the video of the parts, and an MP4 file has one set of headers, the one of the first part (HEVC: VPS, SPS,
# PPS in the hvcC box; AV1: the sequence header in the av1C box). A part with other headers would not decode (tested on
# Windows: GPU and CPU parts mixed in one file give a broken picture from the first different part on).

# The headers of the video of an MP4 file as hex text (ffprobe shows the hvcC / av1C box as "extradata", a hex dump).
# HEVC: only the parameter sets VPS, SPS, PPS (NAL types 32, 33, 34) are compared: hvcC = 22 bytes of general values, byte 22 =
# number of arrays; each array: NAL type (low 6 bits), number of NAL units (2 bytes), each unit: length (2 bytes) and its bytes.
# Other NAL units in hvcC (SEI, e.g. the x265 version text) do not change how the video decodes.
# AV1: the fields of the sequence header without the level, which may differ (it depends on the frame rate of the part): every
# keyframe has its own sequence header (AV1 spec 7.5), so a decoder reads the level of each part.
merge_parameter_sets() {
    if [ "$OPT_CODEC" = "av1" ]; then
        merge_header_fields "$1" | awk '!/^(obu_size|trailing_[a-z_]*)=/'
        return
    fi
    ffprobe -v error -select_streams v:0 -show_entries stream=extradata -show_data -of default -i "$1" | LC_ALL=C awk '
        function byte(n) { return hexValue[substr(hex, n * 2 + 1, 1)] * 16 + hexValue[substr(hex, n * 2 + 2, 1)] }
        BEGIN { for (n = 0; n < 16; n++) hexValue[substr("0123456789abcdef", n + 1, 1)] = n }
        /^[0-9a-f]{8}: / || /^[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]: / {
            line = substr($0, 11)
            cut = index(line, "  ")
            if (cut > 0) line = substr(line, 1, cut - 1)
            gsub(/ /, "", line)
            hex = hex line
        }
        END {
            if (length(hex) < 46) exit
            position = 23; text = ""
            arrays = byte(22)
            for (a = 0; a < arrays; a++) {
                type = byte(position) % 64
                units = byte(position + 1) * 256 + byte(position + 2)
                position += 3
                for (u = 0; u < units; u++) {
                    len = byte(position) * 256 + byte(position + 1)
                    if (type == 32 || type == 33 || type == 34) text = text (text == "" ? "" : " ") substr(hex, (position + 2) * 2 + 1, len * 2)
                    position += 2 + len
                }
            }
            print text
        }'
}

# The fields of the headers of an MP4 file as "name=value" lines, read with the bitstream filter trace_headers
# (ffmpeg-bitstream-filters documentation: prints every header field as "<bit position> <name> <bits> = <value>"; the headers
# of the file come before the first "Packet:" line). Every name once, its first value; names with an index are left out, e.g.
# "seq_level_idx[0]" (the AV1 level). HEVC has the chroma position twice (top and bottom field, the same here), hevc_metadata
# sets both with one option, so it is one field here too.
merge_header_fields() {
    ffmpeg -hide_banner -nostdin -v info -i "$1" -map 0:v:0 -c copy -bsf:v trace_headers -frames:v 1 -f null - 2>&1 | awk '
        /^\[trace_headers @ [^]]+\] Packet:/ { exit }
        /^\[trace_headers @ [^]]+\] +[0-9]+ +[A-Za-z_0-9]+ +[01]+ = [0-9]+$/ {
            name = $(NF - 3); value = $NF
            sub(/_top_field$/, "", name)
            if (!(name in seen)) { seen[name] = 1; print name "=" value }
        }'
}

# The value of field $1 in the "name=value" lines of merge_header_fields ($2); empty if the headers do not have it
merge_field_value() {
    awk -F= -v n="$1" '$1 == n { print $2 }' <<<"$2"
}

# Writes part file $1 again with other colour fields (stream copy with the bitstream filter $2, hevc_metadata or av1_metadata:
# every frame and the audio stay as they are, only header fields change). The new file replaces the part only if ffmpeg worked
# and, when $3 is given, its headers are then equal to $3. Returns 0 if the part was replaced.
merge_set_part_colour_fields() {
    local part="$1" bitstreamFilter="$2" mustMatch="$3" temp tagArgs=()
    temp="${part%.mp4}.headers.mp4"
    [ "$OPT_CODEC" = "hevc" ] && tagArgs=(-tag:v hvc1)
    if ffmpeg -hide_banner -nostdin -v error -y -i "$part" -map 0 -c copy -bsf:v "$bitstreamFilter" -map_metadata -1 "${tagArgs[@]}" "$temp" &&
        { [ -z "$mustMatch" ] || [ "$(merge_parameter_sets "$temp")" = "$mustMatch" ]; }; then
        mv -f -- "$temp" "$part"
        return 0
    fi
    rm -f -- "$temp"
    return 1
}

# Makes the colour fields of the parts (part files given as arguments; the first is part 1) equal to those of part 1 without
# encoding again. Why: the encoders copy the colour tags of the source into the headers; a source with tags gives a part with
# a colour description, a source without tags a part without one (found on a real library on Windows). The chroma position too:
# FFmpeg 8.1 drops it when it scales a video, 9.1 keeps it. The colour fields do not change how a picture decodes. A field
# part 1 does not have gets its default (HEVC E.3.1: video_format 5, full range 0, colours 2 = unspecified, chroma position 0;
# AV1: colours 2, color_range 0, chroma position 0), which means the same; then part 1 is written again with it too.
# HEVC also has the frame rate and the level (it depends on the frame rate) in the headers. FPS "VFR" keeps the frame rate of
# every video, so they can differ: the frame rate of part 1 (players use the frame times of the MP4 file, not this value) and
# the highest level of all parts are written.
# Prints the part files that still differ afterwards.
merge_repair_colour_fields() {
    local first="$1" defaults name value settings=() firstFields bitstreamFilter firstHeaders part rewriteAll="no" found
    local rate partFields otherRate="no"
    shift
    if [ "$OPT_CODEC" = "av1" ]; then
        defaults="color_primaries=2 transfer_characteristics=2 matrix_coefficients=2 color_range=0 chroma_sample_position=0"
    else
        defaults="video_format=5 video_full_range_flag=0 colour_primaries=2 transfer_characteristics=2 matrix_coefficients=2 chroma_sample_loc_type=0"
    fi
    firstFields="$(merge_header_fields "$first")"
    for name in $defaults; do
        value="${name#*=}"
        name="${name%%=*}"
        found="$(merge_field_value "$name" "$firstFields")"
        if [ -n "$found" ]; then value="$found"; else rewriteAll="yes"; fi
        settings+=("$name=$value")
    done
    if [ "$OPT_CODEC" = "hevc" ]; then
        rate="$(merge_field_value vui_time_scale "$firstFields")/$(merge_field_value vui_num_units_in_tick "$firstFields")"
        value="$(merge_field_value general_level_idc "$firstFields")"
        for part in "$@"; do
            partFields="$(merge_header_fields "$part")"
            found="$(merge_field_value general_level_idc "$partFields")"
            if [ "${found:-0}" -gt "${value:-0}" ]; then value="$found"; rewriteAll="yes"; fi
            [ "$(merge_field_value vui_time_scale "$partFields")/$(merge_field_value vui_num_units_in_tick "$partFields")" = "$rate" ] || otherRate="yes"
        done
        # tick_rate also writes the frame rate into the VPS, where libx265 has none, so part 1 needs it too
        if [ "$otherRate" = "yes" ] && [ "$rate" != "/" ]; then settings+=("tick_rate=$rate"); rewriteAll="yes"; fi
        [ -n "$value" ] && settings+=("level=$value")
    fi
    bitstreamFilter="$( [ "$OPT_CODEC" = "av1" ] && echo av1_metadata || echo hevc_metadata )=$(IFS=:; echo "${settings[*]}")"
    if [ "$rewriteAll" = "yes" ]; then
        if ! merge_set_part_colour_fields "$first" "$bitstreamFilter" ""; then
            printf '%s\n' "$@"
            return
        fi
    fi
    firstHeaders="$(merge_parameter_sets "$first")"
    for part in "$@"; do
        [ "$(merge_parameter_sets "$part")" = "$firstHeaders" ] && continue
        merge_set_part_colour_fields "$part" "$bitstreamFilter" "$firstHeaders" || printf '%s\n' "$part"
    done
}

# ===== Subtitles and chapters =====

# SUB_CHARSET = charset of a text file that is not UTF-8: uchardet if it is installed, else windows-1252 (the most common
# for old .srt files); the log says which
subtitle_charset() {
    SUB_CHARSET=""
    if command -v uchardet >/dev/null 2>&1; then
        SUB_CHARSET="$(uchardet "$1" 2>/dev/null)"
        case "$SUB_CHARSET" in ""|unknown|UTF-8|ASCII) SUB_CHARSET="" ;; esac
    fi
    if [ -n "$SUB_CHARSET" ]; then
        echo "note=Subtitle is not UTF-8, read as $SUB_CHARSET (found by uchardet): $1"
    else
        SUB_CHARSET="WINDOWS-1252"
        echo "note=Subtitle is not UTF-8, read as windows-1252 (install uchardet to find other charsets): $1"
    fi
}

# Writes the merged WebVTT file $1 of one label from the WebVTT files of the parts. stdin: one line per part,
# "<vtt file or empty><TAB><part start in us><TAB><part duration in us>"; $2 = speed-up ratio x 100. Prints note= lines for
# files that are not WebVTT, then cues=<number of cues written>.
#   time in the output = part start + time in the video / ratio, rounded half away from zero to 1 ms (WebVTT has milliseconds;
#   every part start is an exact sum of the part durations, so the rounding does not add up). The same for the timestamps
#   inside a cue text, e.g. "<00:00:05.000>". A cue that starts after the end of its part is left out, one that ends after
#   it is shortened to it. STYLE and REGION blocks of all files are put once at the top (only allowed before the first cue).
#   Not kept: NOTE blocks and cue identifiers (the cues are numbered 1, 2, 3 ..., identifiers must be unique in a file).
#   Line ends CRLF, LF and CR are read; a BOM is removed; empty lines at the end are removed. Format: w3.org/TR/webvtt1
# Exact integer math in awk doubles: the largest number is about 2 x (part start in us x 2000), fine up to thousands of hours.
write_merged_subtitles() {
    LC_ALL=C awk -F '\t' -v out="$1" -v ratio100="$2" '
        function floor(x) { return x - x % 1 }
        function ms_of(ts,    parts, n, hours, secs) {
            n = split(ts, parts, ":")
            hours = (n == 3) ? parts[1] : 0
            split(parts[n], secs, ".")
            return hours * 3600000 + parts[n - 1] * 60000 + secs[1] * 1000 + secs[2]
        }
        function vtt_time(ms,    h) {
            h = floor(ms / 3600000)
            return sprintf("%02.0f:%02.0f:%02.0f.%03.0f", h, floor((ms % 3600000) / 60000), floor((ms % 60000) / 1000), ms % 1000)
        }
        # round half away from zero of (offset_us / 1000 + ms / ratio)
        function to_output(ms,    n, d) {
            n = offset * ratio100 + ms * 100000
            d = ratio100 * 1000
            return floor((2 * n + d) / (2 * d))
        }
        function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
        function shift_inline(text,    result, ts) {
            result = ""
            while (match(text, /<([0-9]+:)?[0-9][0-9]:[0-9][0-9]\.[0-9][0-9][0-9]>/)) {
                ts = substr(text, RSTART + 1, RLENGTH - 2)
                result = result substr(text, 1, RSTART - 1) "<" vtt_time(to_output(ms_of(ts))) ">"
                text = substr(text, RSTART + RLENGTH)
            }
            return result text
        }
        # one block of the current file (lines blockLine[1..blockCount])
        function do_block(    first, timing, t1, t2, rest, settings, startMs, endMs, text, k, firstText) {
            if (blockCount == 0) return
            if (!headerSeen) {
                headerSeen = 1
                validFile = (blockLine[1] ~ /^WEBVTT($|[ \t])/)
                return
            }
            if (!validFile) return
            if (blockLine[1] ~ /^NOTE($|[ \t])/) return
            if (fileCues == 0 && blockLine[1] ~ /^(STYLE|REGION)[ \t]*$/) {
                text = blockLine[1]
                for (k = 2; k <= blockCount; k++) text = text "\n" blockLine[k]
                if (!(text in headerSeenText)) { headerSeenText[text] = 1; headers[headerCount++] = text }
                return
            }
            first = (index(blockLine[1], "-->") > 0) ? 1 : 2
            if (first > blockCount) return
            rest = blockLine[first]
            sub(/^[ \t]+/, "", rest)
            if (!match(rest, /^([0-9]+:)?[0-9][0-9]:[0-9][0-9]\.[0-9][0-9][0-9]/)) return
            t1 = substr(rest, 1, RLENGTH); rest = substr(rest, RLENGTH + 1)
            if (!match(rest, /^[ \t]+-->[ \t]+/)) return
            rest = substr(rest, RLENGTH + 1)
            if (!match(rest, /^([0-9]+:)?[0-9][0-9]:[0-9][0-9]\.[0-9][0-9][0-9]/)) return
            t2 = substr(rest, 1, RLENGTH); settings = trim(substr(rest, RLENGTH + 1))
            fileCues++
            startMs = to_output(ms_of(t1))
            endMs = to_output(ms_of(t2))
            if (endMs > partEnd) endMs = partEnd
            if (startMs >= partEnd || endMs <= startMs) return
            text = ""
            for (k = first + 1; k <= blockCount; k++) text = text (k > first + 1 ? "\n" : "") blockLine[k]
            cueNumber++
            cues = cues "\n" cueNumber "\n" vtt_time(startMs) " --> " vtt_time(endMs) (settings != "" ? " " settings : "") "\n" shift_inline(text) "\n"
        }
        {
            path = $1; offset = $2; duration = $3
            if (path == "") next
            partEnd = floor((2 * (offset + duration) + 1000) / 2000)
            lineCount = 0
            while ((getline line < path) > 0) {
                if (lineCount == 0) sub(/^\357\273\277/, "", line)
                sub(/\r$/, "", line)
                # a lone CR (old Mac line end) is a line end too
                n = split(line, pieces, "\r")
                # split gives 0 pieces for an empty line, which still ends a block
                if (n == 0) fileLine[++lineCount] = ""
                for (p = 1; p <= n; p++) fileLine[++lineCount] = pieces[p]
            }
            close(path)
            while (lineCount > 0 && fileLine[lineCount] ~ /^[ \t]*$/) lineCount--
            headerSeen = 0; validFile = 0; fileCues = 0; blockCount = 0
            for (l = 1; l <= lineCount; l++) {
                if (fileLine[l] ~ /^[ \t]*$/) { do_block(); blockCount = 0 }
                else blockLine[++blockCount] = fileLine[l]
            }
            do_block()
            if (!validFile) print "note=Subtitle file is not WebVTT, it is left out: " path
        }
        END {
            printf "WEBVTT\n" > out
            for (h = 0; h < headerCount; h++) printf "\n%s\n", headers[h] > out
            printf "%s", cues > out
            close(out)
            print "cues=" (cueNumber + 0)
        }'
}

# The chapters file (FFmpeg metadata format) of the current plan: one chapter per part (in a title = ; # \ need a "\")
write_merge_chapters() {
    local k title
    {
        printf ';FFMETADATA1\n'
        for k in "${!P_PARTS[@]}"; do
            title="$(merge_part_title "$k" | sed 's/[=;#\\]/\\&/g')"
            printf '[CHAPTER]\nTIMEBASE=1/1000\nSTART=%s\nEND=%s\ntitle=%s\n' \
                $(( (2 * P_OFFSET_US[k] + 1000) / 2000 )) $(( (2 * (P_OFFSET_US[k] + P_DUR_US[k]) + 1000) / 2000 )) "$title"
        done
    } > "$1"
}

# MP4 subtitle tracks need a 3-letter language code (ISO 639-2): "eng" stays, "en" (or "en-US") becomes "eng", else "und"
mp4_language_code() {
    local label="$1" code
    if [[ "$label" =~ ^[a-z]{3}$ ]]; then
        echo "$label"
    elif [[ "$label" =~ ^([a-z]{2})([-_].*)?$ ]] && [[ "$ISO_639_1_TO_2" =~ \ ${BASH_REMATCH[1]}:([a-z]{3})\  ]]; then
        echo "${BASH_REMATCH[1]}"
    else
        echo "und"
    fi
}

# File name ending of a separate subtitle file: ".vtt" for label "und", ".<label>.vtt" for the others
subtitle_file_ending() {
    if [ "$1" = "und" ]; then echo ".vtt"; else echo ".$1.vtt"; fi
}

# ===== Total time left =====
# Work is counted in seconds of output video: a part is its duration (2-pass: twice), a join is the duration of its file.
# Time left = part work left / part speed + join work left / join speed. Part speed = part work done in this run / time it
# took (parts used again take no time), not known until 10 s of parts are made. Join speed: measured in this run after 10 s of
# joining, 80x until then (measured on Windows, i7-1165G7: 85x to 94x). Printed as merge_left_s (-1 = not known yet).
merge_now_ns() { date +%s%N; }
merge_print_time_left() {
    awk -v pl="$MW_PART_LEFT" -v pd="$MW_PART_DONE" -v pt="$MW_PART_NS" -v jl="$MW_JOIN_LEFT" -v jd="$MW_JOIN_DONE" -v jt="$MW_JOIN_NS" 'BEGIN {
        pt /= 1e9; jt /= 1e9; left = 0
        if (pl > 0) { if (pt < 10 || pd <= 0) { print -1; exit } left += pl / (pd / pt) }
        speed = (jt >= 10 && jd > 0) ? jd / jt : 80
        if (jl > 0) left += jl / speed
        printf "%.0f\n", left
    }'
}

# ===== merge =====

# Makes output file $1 of the plan (G_*): parts, header check, subtitles, chapters, join, then deletes the parts.
# $2 = yes when this runs again after making parts of an earlier run again (header check), so that happens only once.
# $3 = text before the step texts, e.g. "File 2 of 3: ". Returns 0 done, 1 failed (cancel: cancel_encode exits).
merge_group() {
    local g="$1" headersRedone="$2" fileText="$3" k partCount encoderText partName stepText exitCode startNs work
    merge_plan "$g"
    partCount=${#P_PARTS[@]}
    encoderText="$(merge_encoder_text)"
    [ "$OPT_DRY_RUN" = "yes" ] || mkdir -p -- "$P_FOLDER" || die "cannot make the parts folder: $P_FOLDER"
    echo "note=$fileText$P_NAME.mp4: $(video_count_text "$partCount"), encoder $encoderText"
    CANCEL_NOTE="Cancelled. The finished parts are kept in $P_FOLDER (run the same merge again to continue)."
    local madeNow=()
    # A part is made again (k back by one) after its full GPU transcode failed
    for ((k = 0; k < partCount; k++)); do
        merge_part_commands "$k"
        partName="$(printf 'part_%04d' $((k + 1)))"
        stepText="${fileText}Part $((k + 1)) of $partCount: $(merge_part_title "$k")"
        if merge_part_done "$k"; then
            echo "note=$stepText - already made in an earlier run, used again."
            continue
        fi
        if [ "$OPT_DRY_RUN" = "no" ]; then
            rm -f -- "$P_FOLDER/$partName.mp4" "$P_FOLDER/$partName.key.txt" "$P_FOLDER/$partName.tmp.mp4"
            echo "merge_left_s=$(merge_print_time_left)"
        fi
        cd -- "$P_FOLDER" 2>/dev/null || [ "$OPT_DRY_RUN" = "yes" ] || die "cannot open the parts folder: $P_FOLDER"
        CLEANUP_FILES=("$P_FOLDER/$partName.tmp.mp4" "$P_FOLDER/$partName.log" "$P_FOLDER/$partName.log.cutree" "$P_FOLDER/$partName-0.log")
        startNs="$(merge_now_ns)"
        work="${P_DUR_US[k]}"
        if [ ${#PART_PASS1[@]} -gt 0 ]; then
            work=$((2 * work))
            run_ffmpeg "$stepText, pass 1 of 2, $encoderText" "${P_DUR_US[k]}" "${PART_PASS1[@]}"
            exitCode=$?
            if [ "$exitCode" -eq 0 ]; then
                run_ffmpeg "$stepText, pass 2 of 2, $encoderText" "${P_DUR_US[k]}" "${PART_PASS2[@]}"
                exitCode=$?
            fi
            [ "$OPT_DRY_RUN" = "yes" ] || rm -f -- "$P_FOLDER/$partName.log" "$P_FOLDER/$partName.log.cutree" "$P_FOLDER/$partName.log.temp" \
                "$P_FOLDER/$partName.log.cutree.temp" "$P_FOLDER/$partName-0.log"
        else
            run_ffmpeg "$stepText, $encoderText" "${P_DUR_US[k]}" "${PART_CMD[@]}"
            exitCode=$?
        fi
        [ "$OPT_DRY_RUN" = "yes" ] && continue
        if [ "$P_USE_GPU" = "yes" ]; then
            local gpuError before=0 after=0 j
            gpuError="$(gpu_encode_problem "$exitCode" "$P_FOLDER/$partName.tmp.mp4")"
            if [ -n "$gpuError" ] && [ "$PART_GPU_DECODES" = "yes" ]; then
                echo "note=$gpuError at part $((k + 1)), trying again: the CPU decodes, the GPU encodes."
                MERGE_CPU_DECODE[P_PARTS[k]]="yes"
                k=$((k - 1))
                continue
            fi
            if [ -n "$gpuError" ]; then
                echo "note=$gpuError at part $((k + 1)), switching to full software transcode ($(cpu_encoder_name)) for all parts of this file (all parts of one file must come from the same encoder)."
                rm -f -- "$P_FOLDER/$partName.tmp.mp4"
                # Time left: the part work of this file is counted again (with the CPU commands no GPU part is done), and
                # the part speed is measured again (the GPU speed says nothing about the CPU)
                for ((j = k; j < partCount; j++)); do before=$((before + P_DUR_US[j])); done
                MERGE_GPU_FAILED[g]="yes"
                merge_plan "$g"
                for j in "${!P_PARTS[@]}"; do
                    merge_part_commands "$j"
                    merge_part_done "$j" || after=$((after + P_DUR_US[j]))
                done
                MW_PART_LEFT=$((MW_PART_LEFT + after - before)); [ "$MW_PART_LEFT" -lt 0 ] && MW_PART_LEFT=0
                MW_PART_DONE=0; MW_PART_NS=0
                merge_group "$g" "$headersRedone" "$fileText"
                return
            fi
        fi
        if [ "$exitCode" -ne 0 ]; then
            rm -f -- "$P_FOLDER/$partName.tmp.mp4"
            echo "note=Failed: ffmpeg exit code $exitCode at part $((k + 1)) (${M_PATH[${P_PARTS[k]}]}), see the log. The finished parts are kept in $P_FOLDER."
            return 1
        fi
        mv -f -- "$P_FOLDER/$partName.tmp.mp4" "$P_FOLDER/$partName.mp4"
        printf '%s' "$PART_KEY" > "$P_FOLDER/$partName.key.txt"
        madeNow+=("$k")
        MW_PART_LEFT=$((MW_PART_LEFT - work)); [ "$MW_PART_LEFT" -lt 0 ] && MW_PART_LEFT=0
        MW_PART_DONE=$((MW_PART_DONE + work))
        MW_PART_NS=$((MW_PART_NS + $(merge_now_ns) - startNs))
    done
    CLEANUP_FILES=()

    # Header check (see "HEVC / AV1 headers of the parts"): colour fields are repaired without encoding again; parts of an
    # earlier run with other headers (FFmpeg updated between the runs) are made again, once
    local parts=() different=()
    for k in "${!P_PARTS[@]}"; do
        parts+=("$P_FOLDER/$(printf 'part_%04d' $((k + 1))).mp4")
    done
    if [ "$OPT_DRY_RUN" = "no" ]; then
        local firstHeaders part
        firstHeaders="$(merge_parameter_sets "${parts[0]}")"
        for part in "${parts[@]:1}"; do
            [ "$(merge_parameter_sets "$part")" = "$firstHeaders" ] || different+=("$part")
        done
        if [ ${#different[@]} -gt 0 ]; then
            local count=${#different[@]}
            echo "note=Headers: $(video_count_text "$count") with other headers than part 1, writing the colour and frame rate fields of part 1 into them (no new encode)..."
            mapfile -t different < <(merge_repair_colour_fields "${parts[@]}")
            if [ ${#different[@]} -eq 0 ]; then
                echo "note=Headers: all $count made equal to part 1 (only colour, frame rate or level fields differed)."
            else
                echo "note=Headers: $((count - ${#different[@]})) of $count made equal to part 1; the other ${#different[@]} differ in other fields too."
            fi
        fi
        if [ ${#different[@]} -gt 0 ] && [ "$headersRedone" = "no" ] && [ ${#madeNow[@]} -gt 0 ]; then
            local currentHeaders stale=()
            currentHeaders="$(merge_parameter_sets "${parts[${madeNow[0]}]}")"
            for k in "${!parts[@]}"; do
                [[ " ${madeNow[*]} " == *" $k "* ]] && continue
                [ "$(merge_parameter_sets "${parts[k]}")" = "$currentHeaders" ] || stale+=("$k")
            done
            if [ ${#stale[@]} -gt 0 ]; then
                echo "note=Headers: parts made in an earlier run have other headers than the parts made now (FFmpeg changed), making them again: $(video_count_text ${#stale[@]})."
                for k in "${stale[@]}"; do
                    rm -f -- "${parts[k]}" "${parts[k]%.mp4}.key.txt"
                done
                merge_group "$g" yes "$fileText"
                return
            fi
        fi
        if [ ${#different[@]} -gt 0 ]; then
            echo "note=Failed: ${different[0]##*/} has other video headers than part 1 that could not be made equal automatically, joining them would give a broken video. Delete the folder $P_FOLDER and run the merge again."
            return 1
        fi
    fi

    # Subtitles: one merged WebVTT file per label; other formats are converted to WebVTT first (ffmpeg)
    merge_folder_video_names
    declare -A partLabelSources=()
    local labels=() label
    for k in "${!P_PARTS[@]}"; do
        merge_subtitle_sources "${P_PARTS[k]}"
        for label in "${SUB_LABELS[@]}"; do
            # key "x|<label>": the label is already in the list
            [ -n "${partLabelSources[x|$label]+set}" ] || { labels+=("$label"); partLabelSources[x|$label]=1; }
            partLabelSources[$k|$label]="${SUB_SOURCE[$label]}"
        done
    done
    P_LABELS=("${labels[@]}")
    local subtitleFiles=() subtitleLabels=() labelNumber=0
    if [ "$OPT_SUBTITLES" != "none" ]; then
        for label in "${labels[@]}"; do
            labelNumber=$((labelNumber + 1))
            local manifest="" kind source track vtt charsetArgs=() trackArgs=()
            for k in "${!P_PARTS[@]}"; do
                vtt=""
                if [ -n "${partLabelSources[$k|$label]+set}" ]; then
                    IFS=$'\t' read -r kind source track <<<"${partLabelSources[$k|$label]}"
                    vtt="$P_FOLDER/$(printf 'sub_%04d_%d.vtt' $((k + 1)) "$labelNumber")"
                    if [ "$OPT_DRY_RUN" = "yes" ]; then
                        :
                    elif [ "$kind" = "vtt" ] && iconv -f UTF-8 -t UTF-8 -- "$source" >/dev/null 2>&1; then
                        vtt="$source"
                    elif [ "$kind" = "vtt" ]; then
                        subtitle_charset "$source"
                        iconv -f "$SUB_CHARSET" -t UTF-8 -- "$source" > "$vtt" || vtt=""
                    else
                        charsetArgs=(); trackArgs=()
                        if [ "$kind" = "track" ]; then
                            trackArgs=(-map "0:s:$track")
                        elif ! iconv -f UTF-8 -t UTF-8 -- "$source" >/dev/null 2>&1; then
                            subtitle_charset "$source"
                            charsetArgs=(-sub_charenc "$SUB_CHARSET")
                        fi
                        if ! run_ffmpeg "Subtitles: converting to WebVTT" 0 ffmpeg -hide_banner -nostdin -nostats -progress pipe:1 -y \
                            "${charsetArgs[@]}" -i "$source" "${trackArgs[@]}" -c:s webvtt -f webvtt "$vtt"; then
                            echo "note=Subtitle could not be converted, part $((k + 1)) has no '$label' subtitles: $source"
                            vtt=""
                        fi
                    fi
                fi
                manifest+="$vtt"$'\t'"${P_OFFSET_US[k]}"$'\t'"${P_DUR_US[k]}"$'\n'
            done
            local merged="$P_FOLDER/subtitles_$labelNumber.vtt" report
            if [ "$OPT_DRY_RUN" = "no" ]; then
                report="$(printf '%s' "$manifest" | write_merged_subtitles "$merged" "$P_RATIO100")"
                grep '^note=' <<<"$report"
                echo "note=Subtitles '$label': $(sed -n 's/^cues=//p' <<<"$report") cues."
            fi
            subtitleFiles+=("$merged")
            subtitleLabels+=("$label")
        done
    fi

    # Chapters, list of parts, join
    local chapters="$P_FOLDER/chapters.txt" list="$P_FOLDER/parts.txt"
    if [ "$OPT_DRY_RUN" = "no" ]; then
        write_merge_chapters "$chapters"
        : > "$list"
        for k in "${!P_PARTS[@]}"; do
            printf "file '%s'\nduration %s\n" "$(printf 'part_%04d.mp4' $((k + 1)))" "$(format_us "${P_DUR_US[k]}")" >> "$list"
        done
    fi
    # Output name: "<name>.mp4", or "<name>(1).mp4" ... if a file is in the way (also the separate subtitle files)
    local base="$OPT_OUTPUT_DIR/$P_NAME" number=1 taken
    while :; do
        taken="no"
        [ -e "$base.mp4" ] && taken="yes"
        if [ "$OPT_SUBTITLES" = "separate" ] || [ "$OPT_SUBTITLES" = "both" ]; then
            for label in "${subtitleLabels[@]}"; do
                [ -e "$base$(subtitle_file_ending "$label")" ] && taken="yes"
            done
        fi
        [ "$taken" = "no" ] && break
        base="$OPT_OUTPUT_DIR/$P_NAME($number)"
        number=$((number + 1))
    done
    local output="$base.mp4" inputArgs=(-f concat -safe 0 -i "$list" -i "$chapters") mapArgs=(-map 0:v) codecArgs=(-c:v copy) subtitleArgs=() n=0
    if [ "$MERGE_WITH_AUDIO" = "yes" ]; then
        mapArgs+=(-map 0:a)
        codecArgs+=("${MERGE_AUDIO_ARGS[@]}")
    fi
    if [ "$OPT_SUBTITLES" = "embed" ] || [ "$OPT_SUBTITLES" = "both" ]; then
        for n in "${!subtitleFiles[@]}"; do
            inputArgs+=(-i "${subtitleFiles[n]}")
            mapArgs+=(-map "$((n + 2)):s")
            subtitleArgs+=("-metadata:s:s:$n" "language=$(mp4_language_code "${subtitleLabels[n]}")")
            if [ "${subtitleLabels[n]}" != "und" ]; then
                # The label as track name: "title" (the MP4 "name" box) and "handler_name" (shown by many players)
                subtitleArgs+=("-metadata:s:s:$n" "title=${subtitleLabels[n]}" "-metadata:s:s:$n" "handler_name=${subtitleLabels[n]}")
            fi
        done
        [ ${#subtitleFiles[@]} -gt 0 ] && subtitleArgs=(-c:s mov_text "${subtitleArgs[@]}")
    fi
    local tagArgs=()
    [ "$OPT_CODEC" = "hevc" ] && tagArgs=(-tag:v hvc1)
    # -map_metadata 1: file metadata from the chapters file (-map_metadata -1 would also drop the chapter titles).
    # -movie_timescale 1000: the chapter track uses the movie timescale; FFmpeg 9 picks it from the tracks (e.g. 48,000,000 per
    # second) and a chapter longer than 2^31 of these units (about 44 s) does not fit, so the chapter track was left out.
    CLEANUP_FILES=("$output")
    CANCEL_NOTE="Cancelled while joining. The finished parts are kept in $P_FOLDER (run the same merge again to continue)."
    [ "$OPT_DRY_RUN" = "yes" ] || echo "merge_left_s=$(merge_print_time_left)"
    startNs="$(merge_now_ns)"
    run_ffmpeg "${fileText}Joining $partCount parts" "$P_TOTAL_US" ffmpeg -hide_banner -nostdin -nostats -progress pipe:1 -n "${inputArgs[@]}" \
        "${mapArgs[@]}" -map_metadata 1 -map_chapters 1 "${codecArgs[@]}" "${subtitleArgs[@]}" -metadata "title=$P_NAME" "${tagArgs[@]}" \
        -movie_timescale 1000 -movflags +faststart "$output"
    exitCode=$?
    CLEANUP_FILES=()
    [ "$OPT_DRY_RUN" = "yes" ] && return 0
    if [ "$exitCode" -ne 0 ]; then
        rm -f -- "$output"
        echo "note=Failed: joining the parts, ffmpeg exit code $exitCode, see the log. The parts are kept in $P_FOLDER."
        return 1
    fi
    MW_JOIN_LEFT=$((MW_JOIN_LEFT - P_TOTAL_US)); [ "$MW_JOIN_LEFT" -lt 0 ] && MW_JOIN_LEFT=0
    MW_JOIN_DONE=$((MW_JOIN_DONE + P_TOTAL_US))
    MW_JOIN_NS=$((MW_JOIN_NS + $(merge_now_ns) - startNs))

    # Separate subtitle files next to the output, then delete the parts
    echo "merge_output=$output"
    if [ "$OPT_SUBTITLES" = "separate" ] || [ "$OPT_SUBTITLES" = "both" ]; then
        for n in "${!subtitleFiles[@]}"; do
            cp -- "${subtitleFiles[n]}" "$base$(subtitle_file_ending "${subtitleLabels[n]}")"
            echo "subtitle_file=$base$(subtitle_file_ending "${subtitleLabels[n]}")"
        done
    fi
    cd -- "$OPT_OUTPUT_DIR" || true
    merge_remove_parts
    echo "note=Done: $output"
    return 0
}

# Lossless size estimate of a merge (no file is written): the first, middle and last video are test-encoded (as
# estimate-lossless: 3 parts of 5 s, or the whole video if it is 15 s or shorter), their size per second is used for the
# whole duration; plus the audio (kbit/s x seconds / 8 / 1000). Prints output_mb, input_mb, larger_than_input.
merge_estimate_lossless() {
    local count=${#LIB_FILES[@]} samples i seconds sampleMb=0 sampleSeconds=0 totalUs=0 inputBytes=0 mb
    samples="$(printf '%s\n' 0 $(((count - 1) / 2)) $((count - 1)) | awk '!seen[$0]++')"
    local filterArgs=()
    [ -n "$FPS_FILTER" ] && filterArgs=(-vf "$FPS_FILTER")
    for i in $samples; do
        seconds=$((M_DUR_US[i] / 1000000))
        mb="$(lossless_video_mb "${M_PATH[i]}" "$seconds" "${filterArgs[@]}")"
        sampleMb="$(awk -v a="$sampleMb" -v b="$mb" 'BEGIN { print a + b }')"
        sampleSeconds=$((sampleSeconds + seconds))
    done
    for i in "${!LIB_FILES[@]}"; do
        totalUs=$((totalUs + M_DUR_US[i]))
        inputBytes=$((inputBytes + M_SIZE[i]))
    done
    awk -v mb="$sampleMb" -v s="$sampleSeconds" -v total="$totalUs" -v akbps="$MERGE_AUDIO_KBPS" -v inBytes="$inputBytes" 'BEGIN {
        input = inBytes / 1048576
        if (mb <= 0 || s <= 0) { printf "output_mb=-1\ninput_mb=%.1f\nlarger_than_input=unknown\n", input; exit }
        total /= 1000000
        out = mb / s * total + akbps * total / 8 / 1000
        printf "output_mb=%.1f\ninput_mb=%.1f\nlarger_than_input=%s\n", out, input, (out >= input ? "yes" : "no")
    }'
}

merge_library() {
    MERGE_GPU_FAILED=(); MERGE_CPU_DECODE=()
    parse_merge_options "$@"
    merge_read_library
    set_fps
    merge_groups "$OPT_PER_FOLDER"
    merge_set_audio
    if [ "$OPT_MODE" = "lossless" ]; then
        local g problem keepEvery="no"
        [ "$OPT_FPS" = "original" ] && keepEvery="yes"
        for g in "${!G_NAME[@]}"; do
            # shellcheck disable=SC2086 # G_VIDEOS is a list of numbers
            problem="$(merge_lossless_problem "$keepEvery" ${G_VIDEOS[g]})"
            [ -z "$problem" ] || die "Lossless is not possible: $problem. Please choose another mode."
        done
        if [ "$OPT_ESTIMATE" = "yes" ]; then
            merge_estimate_lossless
            exit 0
        fi
    fi
    # The plan of every file first: a file that cannot be made (target size too small) stops the merge before any work
    local g k partWork=0 joinWork=0 i
    for g in "${!G_NAME[@]}"; do
        merge_plan "$g"
        [ -z "$P_ERROR" ] || die "$P_ERROR"
        echo "note=Output: $P_NAME.mp4 in $OPT_OUTPUT_DIR ($(video_count_text ${#P_PARTS[@]}), $(format_hms "$(format_us "$P_TOTAL_US")"), ${P_W}x${P_H})"
        local other=0
        for i in "${P_PARTS[@]}"; do
            [[ " ${P_SOURCE_W}x${P_SOURCE_H} ${P_W}x${P_H} " == *" ${M_W[i]}x${M_H[i]} "* ]] || other=$((other + 1))
        done
        [ "${P_W}x${P_H}" != "${P_SOURCE_W}x${P_SOURCE_H}" ] && echo "note=  Resolution: ${P_SOURCE_W}x${P_SOURCE_H} to ${P_W}x${P_H}."
        [ "$other" -gt 0 ] && echo "note=  Other size, scaled to fit ${P_W}x${P_H} with black bars: $other of $(video_count_text ${#P_PARTS[@]})."
        [ "$P_MIXED_FPS" = "yes" ] && [ ${#FPS_ARGS[@]} -eq 0 ] && echo "note=  The videos have different frame rates: FPS 'Original' uses the most common one, $P_FPS."
        [ "$OPT_MODE" = "target-size" ] && echo "note=  Video bitrate ${P_VIDEO_KBPS}k for $OPT_TARGET_MB MB."
        echo "note=  Encoder: $(merge_encoder_text)."
        [ -n "$P_ENCODER_NOTE" ] && echo "note=  $P_ENCODER_NOTE"
        for k in "${!P_PARTS[@]}"; do
            merge_part_commands "$k"
            merge_part_done "$k" && continue
            if [ ${#PART_PASS1[@]} -gt 0 ]; then partWork=$((partWork + 2 * P_DUR_US[k])); else partWork=$((partWork + P_DUR_US[k])); fi
        done
        joinWork=$((joinWork + P_TOTAL_US))
    done
    for i in "${!LIB_FILES[@]}"; do
        if [ "${M_HDR[i]}" = "yes" ]; then
            if [ "$OPT_MODE" = "lossless" ]; then
                echo "note=HDR videos found: Lossless keeps them as they are (HDR, not 8-bit)."
            else
                echo "note=HDR videos found: they are converted to SDR with tone mapping, the output is 8-bit."
            fi
            break
        fi
    done
    MW_PART_LEFT="$partWork"; MW_PART_DONE=0; MW_PART_NS=0; MW_JOIN_LEFT="$joinWork"; MW_JOIN_DONE=0; MW_JOIN_NS=0
    echo "merge_files=${#G_NAME[@]}"
    trap cancel_encode INT TERM
    local fileText=""
    for g in "${!G_NAME[@]}"; do
        [ ${#G_NAME[@]} -gt 1 ] && fileText="File $((g + 1)) of ${#G_NAME[@]}: "
        if ! merge_group "$g" no "$fileText"; then
            trap - INT TERM
            echo "result=failed"
            echo "exit_code=1"
            exit 1
        fi
    done
    trap - INT TERM
    [ "$OPT_DRY_RUN" = "yes" ] && exit 0
    echo "result=done"
    echo "exit_code=0"
}

# ===== FFmpeg 8.1 for older NVIDIA drivers =====

# ffmpeg-use 8.1: downloads the static FFmpeg 8.1 build of BtbN into $FFMPEG_81_DIR (checksum checked); from then on it is used.
# ffmpeg-use 9.1: deletes that folder, so the FFmpeg of install.sh (or of PATH) is used again.
# shortcut: BtbN's "latest" release, when it no longer has 8.1 use one of its month-end builds (kept for two years)
use_ffmpeg() {
    local url="https://github.com/BtbN/FFmpeg-Builds/releases/download/latest" arch archive line tool
    [ -z "${HEVC_FFMPEG_DIR:-}" ] || die "HEVC_FFMPEG_DIR is set, so it decides which FFmpeg is used; unset it first"
    case "${1:-}" in
        9.1)
            rm -rf -- "$FFMPEG_81_DIR"
            echo "note=FFmpeg 8.1 was deleted, FFmpeg 9.1 is used again."
            return ;;
        8.1) ;;
        *) die "usage: hevc-core.sh ffmpeg-use 8.1|9.1" ;;
    esac
    if [ -n "$FFMPEG_USE" ]; then
        echo "note=FFmpeg 8.1 is used already."
        return
    fi
    case "$(uname -m)" in
        x86_64 | amd64) arch="linux64" ;;
        aarch64 | arm64) arch="linuxarm64" ;;
        *) die "there is no FFmpeg 8.1 build for the CPU type $(uname -m)" ;;
    esac
    for tool in curl tar xz sha256sum; do
        command -v "$tool" >/dev/null 2>&1 || die "'$tool' is needed to download FFmpeg 8.1; install it with your package manager"
    done
    archive="ffmpeg-n8.1-latest-$arch-gpl-8.1.tar.xz"
    mkdir -p "$DATA_DIR"
    # Global (not local): the EXIT trap runs after this function has returned
    work="$(mktemp -d "$DATA_DIR/download.XXXXXX")" || die "cannot write in $DATA_DIR"
    trap 'rm -rf -- "$work"' EXIT
    echo "note=Downloading FFmpeg 8.1 (about 60 MB)..."
    curl -fsSL --retry 3 --connect-timeout 30 --speed-limit 1000 --speed-time 60 \
        -o "$work/$archive" "$url/$archive" -o "$work/checksums.sha256" "$url/checksums.sha256" \
        || die "FFmpeg 8.1 could not be downloaded; nothing was changed"
    line="$(awk -v name="$archive" '$2 == name' "$work/checksums.sha256")"
    { [ -n "$line" ] && (cd "$work" && sha256sum -c --quiet - <<<"$line" >&2); } \
        || die "the FFmpeg 8.1 download is damaged (checksum does not match); nothing was changed"
    mkdir "$work/ffmpeg"
    tar -xJf "$work/$archive" -C "$work/ffmpeg" --strip-components=1 && "$work/ffmpeg/bin/ffmpeg" -version >/dev/null 2>&1 \
        || die "the downloaded FFmpeg 8.1 does not run on this computer; nothing was changed"
    rm -rf -- "$FFMPEG_81_DIR"
    mv -- "$work/ffmpeg" "$FFMPEG_81_DIR" || die "FFmpeg 8.1 could not be moved to $FFMPEG_81_DIR"
    echo "note=FFmpeg 8.1 is installed in $FFMPEG_81_DIR and used from now on."
}

# ===== main =====

main() {
    local command="${1:-}"
    shift || true
    case "$command" in
        version)
            echo "core_version=$CORE_VERSION"
            echo "ffmpeg_version=$(ffmpeg -version 2>/dev/null | head -n 1 | awk '{ print $3 }')" ;;
        probe)
            [ -f "${1:-}" ] || die "video not found: ${1:-}"
            probe_video "$(realpath -- "$1")" ;;
        check-audio)
            # "--" before the videos: a name that starts with "-" is then never read as an option
            [ "${1:-}" = "--" ] && shift
            [ $# -gt 0 ] || die "no video given"
            local files=() file
            for file in "$@"; do
                [ -f "$file" ] || die "video not found: $file"
                files+=("$(realpath -- "$file")")
            done
            check_audio "${files[@]}" ;;
        estimate-lossless) estimate_lossless "$@" ;;
        encode) encode_video "$@" ;;
        merge-scan)
            [ "${1:-}" = "--" ] && shift
            merge_scan "$@" ;;
        merge) merge_library "$@" ;;
        gpu-detect) gpu_detect ;;
        ffmpeg-use) use_ffmpeg "$@" ;;
        # The help is the comment block at the top of this file (up to "set -u")
        help | --help | -h) sed -n '2,/^set -u/p' "$0" | sed '$d; s/^# \{0,1\}//' ;;
        *) die "usage: hevc-core.sh version | probe <video> | check-audio <video>... | estimate-lossless [options] <video> | encode [options] [--dry-run] <video> | merge-scan <folder> | merge [options] [--dry-run] <folder> | gpu-detect | ffmpeg-use 8.1|9.1" ;;
    esac
}

main "$@"
