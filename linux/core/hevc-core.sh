#!/usr/bin/env bash
# hevc-core.sh: the backend of the HEVC Transcoder for Linux.
# It builds and runs every ffmpeg command. It never asks questions: the TUI (or a script, or cron) gives all
# choices as options. The rules are the same as ReduceVideoQuality.ps1 / HEVCTranscoderGUI.ps1 on Windows.
#
# Commands:
#   hevc-core.sh version
#   hevc-core.sh probe <video>
#   hevc-core.sh estimate-lossless [options] <video>
#   hevc-core.sh encode [options] [--dry-run] <video>
#
# Options (encode, estimate-lossless):
#   --codec hevc|av1                          default hevc
#   --quality good|normal|low|lossless|<CRF>   default good; CRF 1-51 (HEVC) or 1-63 (AV1); lossless is HEVC only
#   --preset medium|slow                       default medium
#   --fps original|60|30|24|vfr|vfr60|vfr30|vfr24
#                                              default original; lossless: original|60|30|24 (= at most N, frames only dropped)
#   --vfr-type movie|screen                    default movie (only for the vfr choices)
#   --hdr keep|tonemap                         default keep (only for HDR videos, not for lossless)
#   --audio untouched|aac|aac128|none          default aac (AAC, original bitrate up to 320k)
#   --output-dir <folder>                      default: the folder of the video
#   --dry-run                                  encode: print the ffmpeg command and stop
#
# Output (stdout): one "key=value" per line, read by the TUI. ffmpeg's own messages go to stderr.
#   probe:              duration_s, video_codec, width, height, pix_fmt, hdr, audio (yes|no), audio_codec, audio_kbps
#   estimate-lossless:  note, video_mb, audio_mb, output_mb, input_mb, larger_than_input (yes|no)
#   encode:             note, output, command, duration_us, then ffmpeg's -progress lines (out_time_us, fps, speed,
#                       progress=continue|end), then result (done|failed|cancelled), exit_code, size_bytes
# Exit codes: 0 done, 1 ffmpeg failed, 2 wrong options or video not found, 130 cancelled.
# Cancel: send SIGTERM (or SIGINT, e.g. Ctrl+C in a terminal) to this script; it stops ffmpeg and deletes the unfinished output.

set -u

CORE_VERSION="0.1.0"

# FFmpeg installed by install.sh (static BtbN build) is used first, else the ffmpeg in PATH
FFMPEG_DIR="${HEVC_FFMPEG_DIR:-$HOME/.local/share/hevc-transcoder/ffmpeg/bin}"
if [ -x "$FFMPEG_DIR/ffmpeg" ]; then
    PATH="$FFMPEG_DIR:$PATH"
fi

# Audio codecs that can be copied into MP4 and play on most devices in MP4 (same list as Windows)
COPYABLE_AUDIO_CODECS=" aac mp3 ac3 eac3 opus "

# CPU tone mapping HDR -> SDR (BT.709), "hable" curve, then the HDR metadata is removed so the SDR file is not marked as HDR
TONEMAP_FILTER="zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p"
REMOVE_HDR_METADATA_FILTER="sidedata=mode=delete:type=MASTERING_DISPLAY_METADATA,sidedata=mode=delete:type=CONTENT_LIGHT_LEVEL"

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
}

# ===== Options =====

# Reads the options into the OPT_* variables and the video path into INPUT
parse_options() {
    OPT_CODEC="hevc"
    OPT_QUALITY="good"
    OPT_PRESET="medium"
    OPT_FPS="original"
    OPT_VFR_TYPE="movie"
    OPT_HDR="keep"
    OPT_AUDIO="aac"
    OPT_OUTPUT_DIR=""
    OPT_DRY_RUN="no"
    INPUT=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --codec) OPT_CODEC="${2:-}"; shift 2 ;;
            --quality) OPT_QUALITY="${2:-}"; shift 2 ;;
            --preset) OPT_PRESET="${2:-}"; shift 2 ;;
            --fps) OPT_FPS="${2:-}"; shift 2 ;;
            --vfr-type) OPT_VFR_TYPE="${2:-}"; shift 2 ;;
            --hdr) OPT_HDR="${2:-}"; shift 2 ;;
            --audio) OPT_AUDIO="${2:-}"; shift 2 ;;
            --output-dir) OPT_OUTPUT_DIR="${2:-}"; shift 2 ;;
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
    case "$OPT_CODEC" in hevc|av1) ;; *) die "--codec must be hevc or av1" ;; esac
    case "$OPT_PRESET" in medium|slow) ;; *) die "--preset must be medium or slow" ;; esac
    case "$OPT_VFR_TYPE" in movie|screen) ;; *) die "--vfr-type must be movie or screen" ;; esac
    case "$OPT_HDR" in keep|tonemap) ;; *) die "--hdr must be keep or tonemap" ;; esac
    case "$OPT_AUDIO" in untouched|aac|aac128|none) ;; *) die "--audio must be untouched, aac, aac128 or none" ;; esac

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

# VIDEO_FILTER: tone mapping (HDR -> SDR) and the FPS filter, "" if no filter is needed
set_video_filter() {
    local filters=()
    if [ "$HDR_MODE" = "tonemap" ]; then
        filters+=("$TONEMAP_FILTER" "$REMOVE_HDR_METADATA_FILTER")
    fi
    if [ -n "$FPS_FILTER" ]; then
        filters+=("$FPS_FILTER")
    fi
    VIDEO_FILTER="$(IFS=,; echo "${filters[*]}")"
}

# ENCODER_ARGS for the codec and quality
#   HEVC lossless: libx265 lossless=1 (-crf 0 is NOT lossless in x265), the source pixel format is kept
#   HEVC: libx265 -crf N -preset medium|slow, 8-bit (yuv420p), 10-bit (yuv420p10le) when HDR is kept
#   AV1:  libsvtav1 -crf N, preset 6 (medium) or 4 (slow) (SVT-AV1 docs: 4-6 = balance of speed and efficiency),
#         tune=0 = visual quality, keyint=5s = a keyframe every 5 s (default 2-3 s is "quite short", ffmpeg AV1 wiki)
set_encoder_args() {
    local pixelFormat="yuv420p"
    if [ "$HDR_MODE" = "keep" ]; then
        pixelFormat="yuv420p10le"
    fi
    if [ "$OPT_CODEC" = "av1" ]; then
        local svtPreset=6
        if [ "$OPT_PRESET" = "slow" ]; then
            svtPreset=4
        fi
        ENCODER_ARGS=(-c:v libsvtav1 -crf "$CRF" -preset "$svtPreset" -pix_fmt "$pixelFormat" -svtav1-params tune=0:keyint=5s)
    elif [ "$CRF" -eq 0 ]; then
        ENCODER_ARGS=(-vcodec libx265 -x265-params lossless=1 -preset "$OPT_PRESET")
    else
        ENCODER_ARGS=(-vcodec libx265 -crf "$CRF" -preset "$OPT_PRESET" -pix_fmt "$pixelFormat")
    fi
}

# AAC_KBPS for "AAC, original bitrate up to 320k": the original kbit/s, at most 320 (320 if it cannot be read, with a note)
set_aac_kbps() {
    local originalKbps
    originalKbps="$(audio_kbps "$INPUT")"
    if [ "$originalKbps" -eq 0 ]; then
        echo "note=Original audio bitrate could not be read, using AAC 320k."
        AAC_KBPS=320
    elif [ "$originalKbps" -lt 320 ]; then
        AAC_KBPS="$originalKbps"
    else
        AAC_KBPS=320
    fi
}

# AUDIO_ARGS for the audio choice
#   untouched = -c:a copy, only for aac, mp3, ac3, eac3, opus (others cannot go into MP4 or do not play on many devices)
#   aac = -c:a aac -b:a <original, at most 320>k; aac128 = -c:a aac -b:a 128k; none (or no audio track) = -an
set_audio_args() {
    local audioCodec
    audioCodec="$(stream_value a:0 codec_name "$INPUT")"
    if [ -z "$audioCodec" ]; then
        echo "note=No audio track found in the video, output will be without audio."
        AUDIO_ARGS=(-an)
        return
    fi
    case "$OPT_AUDIO" in
        none) AUDIO_ARGS=(-an) ;;
        aac128) AUDIO_ARGS=(-c:a aac -b:a 128k) ;;
        untouched)
            if [[ "$COPYABLE_AUDIO_CODECS" == *" $audioCodec "* ]]; then
                AUDIO_ARGS=(-c:a copy)
            else
                set_aac_kbps
                echo "note=Untouched audio is not possible: the original audio is $audioCodec, which cannot be copied into MP4 or does not play on many devices in MP4. Using AAC ${AAC_KBPS}k instead."
                AUDIO_ARGS=(-c:a aac -b:a "${AAC_KBPS}k")
            fi ;;
        *)
            set_aac_kbps
            AUDIO_ARGS=(-c:a aac -b:a "${AAC_KBPS}k") ;;
    esac
}

# Builds the whole encode command into CMD (same order of options as on Windows)
# -nostdin: ffmpeg must not read keys from the terminal; -n: never overwrite a file;
# -progress pipe:1: progress as key=value lines on stdout for the TUI; -nostats: no progress line on stderr
build_encode_command() {
    set_hdr_mode
    set_fps
    set_video_filter
    set_encoder_args
    set_audio_args
    local baseName
    baseName="$(basename -- "$INPUT")"
    baseName="${baseName%.*}"
    OUTPUT="$(unique_output_path "$OPT_OUTPUT_DIR" "$baseName")"

    CMD=(ffmpeg -hide_banner -nostdin -nostats -progress pipe:1 -n -i "$INPUT")
    if [ -n "$VIDEO_FILTER" ]; then
        CMD+=(-vf "$VIDEO_FILTER")
    fi
    CMD+=("${ENCODER_ARGS[@]}" "${FPS_ARGS[@]}" "${AUDIO_ARGS[@]}")
    if [ "$OPT_CODEC" = "hevc" ]; then
        # hvc1 = the HEVC tag Apple devices and WhatsApp need (ffmpeg's default hev1 does not play there); AV1 gets av01 by itself
        CMD+=(-tag:v hvc1)
    fi
    CMD+=(-movflags +faststart "$OUTPUT")
}

# ===== encode =====

# Stops ffmpeg (SIGTERM: ffmpeg stops cleanly), deletes the unfinished output (only the file this run made), exits 130.
# ffmpeg runs in the background of this script, where bash ignores SIGINT for it, so SIGTERM is used.
cancel_encode() {
    trap - INT TERM
    if [ -n "${FFMPEG_PID:-}" ]; then
        kill -TERM "$FFMPEG_PID" 2>/dev/null
        wait "$FFMPEG_PID" 2>/dev/null
    fi
    rm -f -- "$OUTPUT"
    echo "result=cancelled"
    echo "exit_code=130"
    exit 130
}

encode_video() {
    parse_options "$@"
    build_encode_command
    if [ "$CRF" -eq 0 ]; then
        local pixelFormat
        pixelFormat="$(stream_value v:0 pix_fmt "$INPUT")"
        if [ "$pixelFormat" != "yuv420p" ] && [ "$pixelFormat" != "yuvj420p" ]; then
            echo "note=Lossless: the source is $pixelFormat, it is kept as is (not converted to 8-bit), because the conversion would not be lossless."
        fi
    fi
    echo "output=$OUTPUT"
    echo "command=$(printf '%q ' "${CMD[@]}")"
    if [ "$OPT_DRY_RUN" = "yes" ]; then
        return 0
    fi
    echo "duration_us=$(awk -v s="$(duration_seconds "$INPUT")" 'BEGIN { printf "%d", s * 1000000 }')"

    trap cancel_encode INT TERM
    "${CMD[@]}" &
    FFMPEG_PID=$!
    wait "$FFMPEG_PID"
    local exitCode=$?
    trap - INT TERM
    if [ "$exitCode" -ne 0 ]; then
        rm -f -- "$OUTPUT"
        echo "result=failed"
        echo "exit_code=$exitCode"
        return 1
    fi
    echo "result=done"
    echo "exit_code=0"
    echo "size_bytes=$(stat -c %s -- "$OUTPUT")"
}

# ===== estimate-lossless =====

# Estimates the output size of a lossless encode without writing a file (-f null), same rules as Windows:
#   longer than 15 s: 3 parts of 5 s (at 20%, 50%, 80%) encoded losslessly, their size scaled to the whole duration
#   15 s or less: the whole video is encoded (the estimate is the real size)
# The duration is in whole seconds (as on Windows). MB = 1024 x 1024 bytes (as PowerShell's 1MB).
estimate_lossless() {
    parse_options "$@"
    [ "$CRF" -eq 0 ] || die "estimate-lossless needs --quality lossless"
    set_hdr_mode
    set_fps
    set_video_filter
    set_audio_args
    local duration
    duration="$(awk -v s="$(duration_seconds "$INPUT")" 'BEGIN { printf "%d", s }')"
    local starts=("")
    if [ "$duration" -gt 15 ]; then
        starts=($((duration * 20 / 100)) $((duration * 50 / 100)) $((duration * 80 / 100)))
    fi
    local encodedKiB=0 start report kib
    local partArgs=() filterArgs=()
    if [ -n "$VIDEO_FILTER" ]; then
        filterArgs=(-vf "$VIDEO_FILTER")
    fi
    for start in "${starts[@]}"; do
        partArgs=()
        if [ -n "$start" ]; then
            partArgs=(-ss "$start" -t 5)
        fi
        # ffmpeg prints the encoded size at the end, e.g. "video:417KiB audio:0KiB ..."
        report="$(ffmpeg -hide_banner -nostats -nostdin "${partArgs[@]}" -i "$INPUT" -map 0:v:0 "${filterArgs[@]}" \
            -vcodec libx265 -x265-params lossless=1:log-level=error -preset "$OPT_PRESET" "${FPS_ARGS[@]}" -f null - 2>&1)"
        kib="$(grep -oE 'video:[0-9]+(KiB|kB)' <<<"$report" | tail -n 1 | grep -oE '[0-9]+')"
        encodedKiB=$((encodedKiB + ${kib:-0}))
    done
    local audioKbps=0
    case "${AUDIO_ARGS[0]}" in
        -an) audioKbps=0 ;;
        *)
            if [ "${AUDIO_ARGS[1]}" = "copy" ]; then
                audioKbps="$(audio_kbps "$INPUT")"
            else
                audioKbps="${AUDIO_ARGS[3]%k}"
            fi ;;
    esac
    awk -v kib="$encodedKiB" -v d="$duration" -v akbps="$audioKbps" -v inBytes="$(stat -c %s -- "$INPUT")" 'BEGIN {
        video = kib / 1024
        if (d > 15) video = video / 15 * d
        audio = akbps * 1000 / 8 * d / 1048576
        out = video + audio
        input = inBytes / 1048576
        printf "video_mb=%.1f\naudio_mb=%.1f\noutput_mb=%.1f\ninput_mb=%.1f\nlarger_than_input=%s\n", video, audio, out, input, (out >= input ? "yes" : "no")
    }'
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
        estimate-lossless) estimate_lossless "$@" ;;
        encode) encode_video "$@" ;;
        # The help is the comment block at the top of this file (up to "set -u")
        help | --help | -h) sed -n '2,/^set -u/p' "$0" | sed '$d; s/^# \{0,1\}//' ;;
        *) die "usage: hevc-core.sh version | probe <video> | estimate-lossless [options] <video> | encode [options] [--dry-run] <video>" ;;
    esac
}

main "$@"
