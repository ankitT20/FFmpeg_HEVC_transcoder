#!/usr/bin/env bash
# Tests for hevc-core.sh (run on a machine with ffmpeg >= 9.1, not on the coding server):
#   1. --dry-run: the ffmpeg command of each choice is compared with the command the Windows scripts build
#   2. real encodes: codec, MP4 tag, pixel format, audio, faststart, lossless frame check, cancel, failure
# Test videos are made in a new folder given as $1 (default ./core-test-work); nothing outside it is written.
#   bash linux/tests/core_test.sh [work folder]

set -u
CORE="$(realpath -- "$(dirname -- "$0")/../core/hevc-core.sh")"
WORK="$(realpath -m -- "${1:-./core-test-work}")"
FAILURES=0

pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; FAILURES=$((FAILURES + 1)); }
check() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1"; echo "   expected: $3"; echo "   got:      $2"; fi; }

# One value from the key=value output of the core
value_of() { grep -m 1 "^$1=" | cut -d= -f2-; }

make_test_videos() {
    mkdir -p "$WORK"
    cd "$WORK" || exit 1
    ffmpeg -v error -y -f lavfi -i testsrc2=s=640x360:r=30:d=4 -f lavfi -i sine=f=440:sample_rate=48000:d=4 -ac 2 -c:v libx264 -c:a aac -b:a 192k sdr.mp4
    ffmpeg -v error -y -f lavfi -i testsrc2=s=640x360:r=30:d=4 -c:v libx264 noaudio.mp4
    ffmpeg -v error -y -f lavfi -i testsrc2=s=640x360:r=30:d=4 -f lavfi -i sine=d=4 -c:v libx264 -c:a wmav2 wma.mkv
    ffmpeg -v error -y -f lavfi -i testsrc2=s=640x360:r=30:d=4 -f lavfi -i sine=d=4 -c:v libx264 -c:a libopus opus.mkv
    # Left 440 Hz, right 660 Hz: left and right are different (correlation near 0); 5.1 with the same sine on every channel
    ffmpeg -v error -y -f lavfi -i testsrc2=s=640x360:r=30:d=4 -f lavfi -i sine=f=440:d=4 -f lavfi -i sine=f=660:d=4 \
        -filter_complex "[1:a][2:a]join=inputs=2:channel_layout=stereo[a]" -map 0:v -map "[a]" -c:v libx264 -c:a aac stereo_diff.mp4
    ffmpeg -v error -y -f lavfi -i testsrc2=s=640x360:r=30:d=4 -f lavfi -i sine=d=4 -af "pan=5.1|c0=c0|c1=c0|c2=c0|c3=c0|c4=c0|c5=c0" \
        -c:v libx264 -c:a aac surround.mp4
    ffmpeg -v error -y -f lavfi -i testsrc2=s=640x360:r=30:d=3 -c:v libx265 -pix_fmt yuv420p10le \
        -x265-params log-level=error:colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc:hdr10=1:max-cll=1000,400 hdr10.mp4
    cp -- sdr.mp4 "-[x] \$y 'q' name.mp4"
    ffmpeg -v error -y -f lavfi -i testsrc2=s=1280x720:r=30:d=60 -c:v libx264 -preset ultrafast long.mp4
}

# ---- 1. dry-run commands ----
# expected <name> <video> "<core options>" <expected ffmpeg args between "-i <video>" and the output name>
dry_run_case() {
    local name="$1" video="$2" options="$3"
    shift 3
    local output
    local got
    got="$("$CORE" encode $options --dry-run "$WORK/$video")"
    output="$(value_of output <<<"$got")"
    local expected=(ffmpeg -hide_banner -nostdin -nostats -progress pipe:1 -n -i "$WORK/$video" "$@" -movflags +faststart "$output")
    check "dry-run: $name" "$(value_of command <<<"$got")" "$(printf '%q ' "${expected[@]}")"
}

# AAC kbit/s the core must choose for "AAC, original bitrate up to 320k": original (as ffprobe reads it), at most 320, 320 if unreadable
expected_aac_kbps() {
    local kbps
    kbps="$("$CORE" probe "$WORK/$1" | value_of audio_kbps)"
    if [ "${kbps:-0}" -eq 0 ] || [ "$kbps" -gt 320 ]; then echo 320; else echo "$kbps"; fi
}

dry_run_tests() {
    local SDR_AAC="$(expected_aac_kbps sdr.mp4)k" WMA_AAC="$(expected_aac_kbps wma.mkv)k"
    local TM="zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p,sidedata=mode=delete:type=MASTERING_DISPLAY_METADATA,sidedata=mode=delete:type=CONTENT_LIGHT_LEVEL"
    dry_run_case "defaults (Good, medium, original fps, Opus 96k)" sdr.mp4 "" \
        -vcodec libx265 -crf 28 -preset medium -pix_fmt yuv420p -c:a libopus -b:a 96k -tag:v hvc1
    dry_run_case "AAC up to 320k = $SDR_AAC" sdr.mp4 "--audio aac-up-to-320" \
        -vcodec libx265 -crf 28 -preset medium -pix_fmt yuv420p -c:a aac -b:a "$SDR_AAC" -tag:v hvc1
    dry_run_case "AAC up to 160k, mono" sdr.mp4 "--audio aac-up-to-160 --mono yes" \
        -vcodec libx265 -crf 28 -preset medium -pix_fmt yuv420p -c:a aac -b:a 160k -af aresample=ochl=mono:rematrix_maxval=1 -tag:v hvc1
    dry_run_case "Opus 32k mono (human voice)" sdr.mp4 "--audio opus-32 --mono yes" \
        -vcodec libx265 -crf 28 -preset medium -pix_fmt yuv420p -c:a libopus -b:a 32k -af aresample=ochl=mono:rematrix_maxval=1 -tag:v hvc1
    dry_run_case "5.1 is mixed down to stereo" surround.mp4 "--audio opus-96" \
        -vcodec libx265 -crf 28 -preset medium -pix_fmt yuv420p -c:a libopus -b:a 96k -af aresample=ochl=stereo:rematrix_maxval=1 -tag:v hvc1
    dry_run_case "5.1 untouched keeps 5.1" surround.mp4 "--audio untouched" \
        -vcodec libx265 -crf 28 -preset medium -pix_fmt yuv420p -c:a copy -tag:v hvc1
    dry_run_case "mono source: --mono yes adds no mix-down" opus.mkv "--audio opus-64 --mono yes" \
        -vcodec libx265 -crf 28 -preset medium -pix_fmt yuv420p -c:a libopus -b:a 64k -tag:v hvc1
    dry_run_case "Normal, slow, 60 fps, AAC 128k" sdr.mp4 "--quality normal --preset slow --fps 60 --audio aac128" \
        -vcodec libx265 -crf 32 -preset slow -pix_fmt yuv420p -fpsmax 60 -c:a aac -b:a 128k -tag:v hvc1
    dry_run_case "Low, 30 fps, untouched aac" sdr.mp4 "--quality low --fps 30 --audio untouched" \
        -vcodec libx265 -crf 35 -preset medium -pix_fmt yuv420p -r 30 -c:a copy -tag:v hvc1
    dry_run_case "custom CRF 40, 24 fps, no audio" sdr.mp4 "--quality 40 --fps 24 --audio none" \
        -vcodec libx265 -crf 40 -preset medium -pix_fmt yuv420p -r 24 -an -tag:v hvc1
    dry_run_case "VFR movie" sdr.mp4 "--fps vfr" \
        -vf mpdecimate=hi=0:lo=0:frac=0 -vcodec libx265 -crf 28 -preset medium -pix_fmt yuv420p -fps_mode vfr -c:a libopus -b:a 96k -tag:v hvc1
    dry_run_case "VFR cap 30 screen" sdr.mp4 "--fps vfr30 --vfr-type screen" \
        -vf fps=30,mpdecimate -vcodec libx265 -crf 28 -preset medium -pix_fmt yuv420p -fps_mode vfr -c:a libopus -b:a 96k -tag:v hvc1
    dry_run_case "no audio track" noaudio.mp4 "" \
        -vcodec libx265 -crf 28 -preset medium -pix_fmt yuv420p -an -tag:v hvc1
    dry_run_case "untouched wmav2 -> AAC at the original bitrate ($WMA_AAC)" wma.mkv "--audio untouched" \
        -vcodec libx265 -crf 28 -preset medium -pix_fmt yuv420p -c:a aac -b:a "$WMA_AAC" -tag:v hvc1
    dry_run_case "untouched opus is copied" opus.mkv "--audio untouched" \
        -vcodec libx265 -crf 28 -preset medium -pix_fmt yuv420p -c:a copy -tag:v hvc1
    dry_run_case "HDR keep = 10-bit" hdr10.mp4 "" \
        -vcodec libx265 -crf 28 -preset medium -pix_fmt yuv420p10le -an -tag:v hvc1
    dry_run_case "HDR tonemap + VFR cap 24" hdr10.mp4 "--hdr tonemap --fps vfr24" \
        -vf "$TM,fps=24,mpdecimate=hi=0:lo=0:frac=0" -vcodec libx265 -crf 28 -preset medium -pix_fmt yuv420p -fps_mode vfr -an -tag:v hvc1
    dry_run_case "lossless original fps" sdr.mp4 "--quality lossless" \
        -vcodec libx265 -x265-params lossless=1 -preset medium -fps_mode passthrough -c:a libopus -b:a 96k -tag:v hvc1
    dry_run_case "lossless max 30, HDR not tone mapped" hdr10.mp4 "--quality lossless --fps 30 --hdr tonemap" \
        -vf fps=30,mpdecimate=hi=0:lo=0:frac=0 -vcodec libx265 -x265-params lossless=1 -preset medium -fps_mode vfr -an -tag:v hvc1
    dry_run_case "AV1 Good" sdr.mp4 "--codec av1" \
        -c:v libsvtav1 -crf 35 -preset 6 -pix_fmt yuv420p -svtav1-params tune=0:keyint=5s -c:a libopus -b:a 96k
    dry_run_case "AV1 Low slow untouched" sdr.mp4 "--codec av1 --quality low --preset slow --audio untouched" \
        -c:v libsvtav1 -crf 55 -preset 4 -pix_fmt yuv420p -svtav1-params tune=0:keyint=5s -c:a copy
    dry_run_case "AV1 custom 63 HDR keep" hdr10.mp4 "--codec av1 --quality 63" \
        -c:v libsvtav1 -crf 63 -preset 6 -pix_fmt yuv420p10le -svtav1-params tune=0:keyint=5s -an
    dry_run_case "file name with - [ ] \$ ' and spaces" "-[x] \$y 'q' name.mp4" "" \
        -vcodec libx265 -crf 28 -preset medium -pix_fmt yuv420p -c:a libopus -b:a 96k -tag:v hvc1

    # Outputs left in the work folder by an earlier run would change the name, so they are removed first
    rm -f "$WORK/sdr_output.mp4" "$WORK/sdr_output(1).mp4"
    check "output name: <name>_output.mp4" "$("$CORE" encode --dry-run "$WORK/sdr.mp4" | value_of output)" "$WORK/sdr_output.mp4"
    touch "$WORK/sdr_output.mp4" "$WORK/sdr_output(1).mp4"
    check "output name: never overwrites, next free (2)" "$("$CORE" encode --dry-run "$WORK/sdr.mp4" | value_of output)" "$WORK/sdr_output(2).mp4"
    rm -f "$WORK/sdr_output.mp4" "$WORK/sdr_output(1).mp4"

    "$CORE" encode --codec av1 --quality lossless --dry-run "$WORK/sdr.mp4" >/dev/null 2>&1
    check "AV1 lossless is refused (exit 2)" "$?" "2"
    "$CORE" encode --quality 52 --dry-run "$WORK/sdr.mp4" >/dev/null 2>&1
    check "HEVC CRF 52 is refused (exit 2)" "$?" "2"
    "$CORE" encode --quality lossless --fps vfr --dry-run "$WORK/sdr.mp4" >/dev/null 2>&1
    check "lossless with VFR is refused (exit 2)" "$?" "2"
    "$CORE" encode --audio opus-48 --dry-run "$WORK/sdr.mp4" >/dev/null 2>&1
    check "unknown --audio choice is refused (exit 2)" "$?" "2"
}

# ---- left/right check ----
check_audio_tests() {
    local result
    result="$("$CORE" check-audio "$WORK/sdr.mp4" 2>/dev/null)"
    check "check-audio: same sine left and right" "$(value_of same_left_right <<<"$result"),$(value_of correlation <<<"$result")" "yes,1.0000"
    result="$("$CORE" check-audio "$WORK/stereo_diff.mp4" 2>/dev/null)"
    check "check-audio: 440 Hz left, 660 Hz right" "$(value_of same_left_right <<<"$result")" "no"
    result="$("$CORE" check-audio "$WORK/opus.mkv" 2>/dev/null)"
    check "check-audio: mono source" "$(value_of all_mono <<<"$result"),$(value_of channels <<<"$result")" "yes,1"
    result="$("$CORE" check-audio "$WORK/surround.mp4" 2>/dev/null)"
    check "check-audio: 5.1 checked on the stereo mix-down" "$(value_of channels <<<"$result"),$(value_of same_left_right <<<"$result")" "6,yes"
    "$CORE" check-audio "$WORK/noaudio.mp4" >/dev/null 2>&1
    check "check-audio: no audio track (exit 2)" "$?" "2"
}

# ---- 2. real encodes ----

# Top-level MP4 boxes in order, e.g. "ftyp moov free mdat" (faststart = moov before mdat)
top_level_boxes() {
    python3 -I - "$1" <<'PY'
import struct, sys
f = open(sys.argv[1], "rb"); names = []
while True:
    head = f.read(8)
    if len(head) < 8: break
    size, kind = struct.unpack(">I4s", head)
    if size == 1: size = struct.unpack(">Q", f.read(8))[0]; f.seek(size - 16, 1)
    else: f.seek(size - 8, 1)
    names.append(kind.decode("latin-1"))
print(" ".join(names))
PY
}

probe_stream() { ffprobe -v error -select_streams "$1" -show_entries "stream=$2" -of csv=p=0 "$3" | head -n 1; }

real_encode_tests() {
    local out result
    result="$("$CORE" encode "$WORK/sdr.mp4" 2>/dev/null)"
    out="$(value_of output <<<"$result")"
    check "encode HEVC: result" "$(value_of result <<<"$result")" "done"
    check "encode HEVC: codec/tag/pix_fmt" "$(probe_stream v:0 codec_name,codec_tag_string,pix_fmt "$out")" "hevc,hvc1,yuv420p"
    check "encode HEVC: audio opus 2ch (default Opus 96k)" "$(probe_stream a:0 codec_name,channels "$out")" "opus,2"
    check "encode HEVC: faststart (moov before mdat)" "$(top_level_boxes "$out" | grep -oE 'moov|mdat' | tr '\n' ' ')" "moov mdat "
    grep -q '^progress=end' <<<"$result" && pass "encode HEVC: progress lines on stdout" || fail "encode HEVC: progress lines on stdout"
    ffmpeg -v error -i "$out" -f null - && pass "encode HEVC: decodes without errors" || fail "encode HEVC: decodes without errors"
    rm -f -- "$out"

    result="$("$CORE" encode --codec av1 "$WORK/hdr10.mp4" 2>/dev/null)"
    out="$(value_of output <<<"$result")"
    check "encode AV1 HDR keep: codec/tag/pix_fmt/transfer" "$(probe_stream v:0 codec_name,codec_tag_string,pix_fmt,color_transfer "$out")" "av1,av01,yuv420p10le,smpte2084"
    rm -f -- "$out"

    result="$("$CORE" encode --hdr tonemap "$WORK/hdr10.mp4" 2>/dev/null)"
    out="$(value_of output <<<"$result")"
    check "encode HEVC HDR tonemap: pix_fmt/transfer" "$(probe_stream v:0 pix_fmt,color_transfer "$out")" "yuv420p,bt709"
    rm -f -- "$out"

    # Mono: 1 channel, and (L+R)/2 keeps the level of the same sine on both sides (no +3 dB, see set_audio_args)
    result="$("$CORE" encode --audio aac-96 --mono yes "$WORK/sdr.mp4" 2>/dev/null)"
    out="$(value_of output <<<"$result")"
    check "encode mono: aac 1ch" "$(probe_stream a:0 codec_name,channels "$out")" "aac,1"
    local sourcePeak outputPeak
    sourcePeak="$(ffmpeg -i "$WORK/sdr.mp4" -af astats=measure_overall=Peak_level:measure_perchannel=none -f null - 2>&1 | grep -oE 'Peak level dB: -?[0-9]+' | grep -oE -- '-?[0-9]+$')"
    outputPeak="$(ffmpeg -i "$out" -af astats=measure_overall=Peak_level:measure_perchannel=none -f null - 2>&1 | grep -oE 'Peak level dB: -?[0-9]+' | grep -oE -- '-?[0-9]+$')"
    check "encode mono: same peak level in whole dB" "$outputPeak" "$sourcePeak"
    rm -f -- "$out"

    # Lossless: every decoded frame of the output is bit-identical to the source (framemd5, in order)
    result="$("$CORE" encode --quality lossless --audio none "$WORK/sdr.mp4" 2>/dev/null)"
    out="$(value_of output <<<"$result")"
    local sourceFrames outputFrames
    sourceFrames="$(ffmpeg -v error -i "$WORK/sdr.mp4" -map 0:v:0 -f framemd5 - | grep -v '^#' | awk -F, '{ print $NF }')"
    outputFrames="$(ffmpeg -v error -i "$out" -map 0:v:0 -f framemd5 - | grep -v '^#' | awk -F, '{ print $NF }')"
    check "lossless: frames bit-identical ($(wc -l <<<"$sourceFrames") frames)" "$outputFrames" "$sourceFrames"
    rm -f -- "$out"

    result="$("$CORE" estimate-lossless --quality lossless "$WORK/sdr.mp4" 2>/dev/null)"
    [ -n "$(value_of output_mb <<<"$result")" ] && pass "estimate-lossless prints output_mb=$(value_of output_mb <<<"$result") input_mb=$(value_of input_mb <<<"$result")" || fail "estimate-lossless prints output_mb"

    # Cancel: SIGTERM to the core while ffmpeg runs -> result=cancelled, exit 130, the unfinished output is deleted
    # (SIGTERM, because bash starts background jobs of a script with SIGINT ignored, so a SIGINT would not arrive here)
    "$CORE" encode --preset slow "$WORK/long.mp4" > "$WORK/cancel.txt" 2>/dev/null &
    local corePid=$!
    for _ in $(seq 1 100); do grep -q '^out_time_us=[1-9]' "$WORK/cancel.txt" 2>/dev/null && break; sleep 0.1; done
    kill -TERM "$corePid"
    wait "$corePid"
    check "cancel: exit code 130" "$?" "130"
    check "cancel: result" "$(value_of result < "$WORK/cancel.txt")" "cancelled"
    [ ! -e "$(value_of output < "$WORK/cancel.txt")" ] && pass "cancel: unfinished output deleted" || fail "cancel: unfinished output deleted"
    pgrep -f "ffmpeg.*long.mp4" >/dev/null && fail "cancel: ffmpeg still running" || pass "cancel: ffmpeg stopped"

    # Failure: a file that is not a video -> ffmpeg fails, result=failed, exit 1, no output left
    printf 'not a video' > "$WORK/broken.mp4"
    "$CORE" encode "$WORK/broken.mp4" > "$WORK/broken.txt" 2>/dev/null
    check "not a video: exit code and result" "$?:$(value_of result < "$WORK/broken.txt")" "1:failed"
    [ ! -e "$(value_of output < "$WORK/broken.txt")" ] && pass "not a video: no output left" || fail "not a video: no output left"
}

make_test_videos
dry_run_tests
check_audio_tests
real_encode_tests
echo "failures: $FAILURES"
[ "$FAILURES" -eq 0 ]
