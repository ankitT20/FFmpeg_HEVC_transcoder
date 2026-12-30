#!/usr/bin/env bash
# Tests for hevc-core.sh (run on a machine with ffmpeg >= 9.1, not on the coding server):
#   1. --dry-run: the ffmpeg command of each choice is compared with the command the Windows scripts build
#   2. real encodes: codec, MP4 tag, pixel format, audio, faststart, lossless frame check, cancel, failure
#   3. ffmpeg-use: the real FFmpeg 8.1 download (60 MB, needs the internet) into a HOME inside the work folder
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

# ---- 1b. dry-run commands of the other modes (Reduce with Speed Up, WhatsApp normal and detailed), compared with the Windows commands ----

# All "command=" lines of a dry run (one line per ffmpeg run)
dry_run_commands() { "$CORE" encode "$@" --dry-run 2>/dev/null | grep '^command=' | cut -d= -f2-; }

# A command as the core prints it: every argument quoted with printf %q
quoted() { printf '%q ' "$@"; }

mode_dry_run_tests() {
    local IN="$WORK/sdr.mp4" HDR="$WORK/hdr10.mp4" OUT HDR_OUT
    local START=(ffmpeg -hide_banner -nostdin -nostats -progress pipe:1)
    local TM="zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p,sidedata=mode=delete:type=MASTERING_DISPLAY_METADATA,sidedata=mode=delete:type=CONTENT_LIGHT_LEVEL"
    local MONO="aresample=ochl=mono:rematrix_maxval=1"
    rm -f "$WORK/sdr_output.mp4" "$WORK/hdr10_output.mp4" "$WORK/temp.mp4"
    OUT="$WORK/sdr_output.mp4"
    HDR_OUT="$WORK/hdr10_output.mp4"

    # sdr.mp4 is 4 s: 1440000 / 4 = 360000 kbit/s, minus the audio: 96 (Opus 96k stereo) or 64 (Opus 64k mono)
    check "whatsapp: 2 passes, Opus 96k stereo" "$(dry_run_commands --mode whatsapp "$IN")" \
        "$(quoted "${START[@]}" -y -i "$IN" -c:v libx265 -b:v 359904k -preset medium -pix_fmt yuv420p -x265-params pass=1 -an -f null /dev/null)
$(quoted "${START[@]}" -n -i "$IN" -c:v libx265 -b:v 359904k -preset medium -pix_fmt yuv420p -x265-params pass=2 -c:a libopus -b:a 96k -tag:v hvc1 -movflags +faststart "$OUT")"
    check "whatsapp: --mono yes = Opus 64k mono, slow" "$(dry_run_commands --mode whatsapp --mono yes --preset slow "$IN")" \
        "$(quoted "${START[@]}" -y -i "$IN" -c:v libx265 -b:v 359936k -preset slow -pix_fmt yuv420p -x265-params pass=1 -an -f null /dev/null)
$(quoted "${START[@]}" -n -i "$IN" -c:v libx265 -b:v 359936k -preset slow -pix_fmt yuv420p -x265-params pass=2 -c:a libopus -b:a 64k -af "$MONO" -tag:v hvc1 -movflags +faststart "$OUT")"
    check "whatsapp: without audio, the quality option is not used" "$(dry_run_commands --mode whatsapp --audio none --quality low "$IN")" \
        "$(quoted "${START[@]}" -y -i "$IN" -c:v libx265 -b:v 360000k -preset medium -pix_fmt yuv420p -x265-params pass=1 -an -f null /dev/null)
$(quoted "${START[@]}" -n -i "$IN" -c:v libx265 -b:v 360000k -preset medium -pix_fmt yuv420p -x265-params pass=2 -an -tag:v hvc1 -movflags +faststart "$OUT")"
    # SVT-AV1 takes at most 100000 kbit/s, so the 4 s video gets 100000k instead of 359904k
    check "whatsapp: AV1 2-pass (-pass 1 / -pass 2, no hvc1 tag)" "$(dry_run_commands --mode whatsapp --codec av1 "$IN")" \
        "$(quoted "${START[@]}" -y -i "$IN" -c:v libsvtav1 -b:v 100000k -preset 6 -pix_fmt yuv420p -svtav1-params tune=0:keyint=5s -pass 1 -an -f null /dev/null)
$(quoted "${START[@]}" -n -i "$IN" -c:v libsvtav1 -b:v 100000k -preset 6 -pix_fmt yuv420p -svtav1-params tune=0:keyint=5s -pass 2 -c:a libopus -b:a 96k -movflags +faststart "$OUT")"
    # hdr10.mp4 is 3 s, no audio: 1440000 / 3 = 480000
    check "whatsapp: HDR tonemap + VFR cap 30" "$(dry_run_commands --mode whatsapp --hdr tonemap --fps vfr30 "$HDR")" \
        "$(quoted "${START[@]}" -y -i "$HDR" -c:v libx265 -b:v 480000k -preset medium -pix_fmt yuv420p -vf "$TM,fps=30,mpdecimate=hi=0:lo=0:frac=0" -fps_mode vfr -x265-params pass=1 -an -f null /dev/null)
$(quoted "${START[@]}" -n -i "$HDR" -c:v libx265 -b:v 480000k -preset medium -pix_fmt yuv420p -vf "$TM,fps=30,mpdecimate=hi=0:lo=0:frac=0" -fps_mode vfr -x265-params pass=2 -an -tag:v hvc1 -movflags +faststart "$HDR_OUT")"
    check "whatsapp: HDR keep = 10-bit" "$(dry_run_commands --mode whatsapp "$HDR" | head -n 1)" \
        "$(quoted "${START[@]}" -y -i "$HDR" -c:v libx265 -b:v 480000k -preset medium -pix_fmt yuv420p10le -x265-params pass=1 -an -f null /dev/null)"

    check "speedup 3x: setpts + atempo=1.5,atempo=2" "$(dry_run_commands --mode speedup --ratio 3 "$IN")" \
        "$(quoted "${START[@]}" -n -i "$IN" -filter_complex "[0:v]setpts=PTS/3[v];[0:a]aresample=first_pts=0,atempo=1.5,atempo=2[a]" -map "[v]" -map "[a]" -vcodec libx265 -crf 28 -preset medium -pix_fmt yuv420p -c:a libopus -b:a 96k -tag:v hvc1 -movflags +faststart "$OUT")"
    check "speedup 6.5x mono: the mix-down goes after atempo" "$(dry_run_commands --mode speedup --ratio 6.5 --audio opus-32 --mono yes --quality low "$IN")" \
        "$(quoted "${START[@]}" -n -i "$IN" -filter_complex "[0:v]setpts=PTS/6.5[v];[0:a]aresample=first_pts=0,atempo=1.625,atempo=2,atempo=2,$MONO[a]" -map "[v]" -map "[a]" -vcodec libx265 -crf 35 -preset medium -pix_fmt yuv420p -c:a libopus -b:a 32k -tag:v hvc1 -movflags +faststart "$OUT")"
    check "speedup 7x: without audio" "$(dry_run_commands --mode speedup --ratio 7 "$IN")" \
        "$(quoted "${START[@]}" -n -i "$IN" -filter:v setpts=PTS/7 -vcodec libx265 -crf 28 -preset medium -pix_fmt yuv420p -an -tag:v hvc1 -movflags +faststart "$OUT")"
    check "speedup 1.25x of 5.1: stereo mix-down after atempo" "$(dry_run_commands --mode speedup --ratio 1.25 "$WORK/surround.mp4")" \
        "$(quoted "${START[@]}" -n -i "$WORK/surround.mp4" -filter_complex "[0:v]setpts=PTS/1.25[v];[0:a]aresample=first_pts=0,atempo=1.25,aresample=ochl=stereo:rematrix_maxval=1[a]" -map "[v]" -map "[a]" -vcodec libx265 -crf 28 -preset medium -pix_fmt yuv420p -c:a libopus -b:a 96k -tag:v hvc1 -movflags +faststart "$WORK/surround_output.mp4")"
    check "speedup 2x AV1 HDR tonemap + VFR cap 30" "$(dry_run_commands --mode speedup --codec av1 --hdr tonemap --fps vfr30 "$HDR")" \
        "$(quoted "${START[@]}" -n -i "$HDR" -filter:v "setpts=PTS/2,$TM,fps=30,mpdecimate=hi=0:lo=0:frac=0" -c:v libsvtav1 -crf 35 -preset 6 -pix_fmt yuv420p -svtav1-params tune=0:keyint=5s -fps_mode vfr -an -movflags +faststart "$HDR_OUT")"
    check "whatsapp detailed: step 1 = speed-up into temp.mp4 in the output folder" "$(dry_run_commands --mode whatsapp --whatsapp-mode detailed --ratio 2.5 "$IN")" \
        "$(quoted "${START[@]}" -n -i "$IN" -filter_complex "[0:v]setpts=PTS/2.5[v];[0:a]aresample=first_pts=0,atempo=1.25,atempo=2[a]" -map "[v]" -map "[a]" -vcodec libx265 -crf 28 -preset medium -pix_fmt yuv420p -c:a libopus -b:a 96k -tag:v hvc1 -movflags +faststart "$WORK/temp.mp4")"

    "$CORE" encode --mode speedup --audio untouched --dry-run "$IN" >/dev/null 2>&1
    check "speedup with untouched audio is refused (exit 2)" "$?" "2"
    "$CORE" encode --mode whatsapp --whatsapp-mode detailed --quality lossless --dry-run "$IN" >/dev/null 2>&1
    check "lossless outside reduce is refused (exit 2)" "$?" "2"
    "$CORE" encode --mode speedup --ratio 2.1 --dry-run "$IN" >/dev/null 2>&1
    check "a ratio not in the list is refused (exit 2)" "$?" "2"
    "$CORE" encode --mode whatsapp --whatsapp-mode detailed --audio untouched --dry-run "$IN" >/dev/null 2>&1
    check "whatsapp detailed with untouched audio is refused (exit 2)" "$?" "2"
    "$CORE" encode --mode whatsapp --whatsapp-mode full --dry-run "$IN" >/dev/null 2>&1
    check "an unknown whatsapp mode is refused (exit 2)" "$?" "2"
    "$CORE" encode --mode turbo --dry-run "$IN" >/dev/null 2>&1
    check "an unknown mode is refused (exit 2)" "$?" "2"
}

# 2-pass statistics files the core must delete after a 2-pass (it runs ffmpeg in the output folder)
stats_files_left() { find "$1" -maxdepth 1 \( -name 'x265_2pass.log*' -o -name 'ffmpeg2pass-*' \) -printf '%f ' ; }

mode_encode_tests() {
    local out result
    result="$("$CORE" encode --mode whatsapp "$WORK/sdr.mp4" 2>/dev/null)"
    out="$(value_of output <<<"$result")"
    check "whatsapp: result" "$(value_of result <<<"$result")" "done"
    check "whatsapp: hevc hvc1 + opus 2ch" "$(probe_stream v:0 codec_name,codec_tag_string "$out"),$(probe_stream a:0 codec_name,channels "$out")" "hevc,hvc1,opus,2"
    check "whatsapp: 2 steps (pass 1, pass 2)" "$(grep -c '^step=2-pass to 180MB, pass [12] of 2 (CPU)$' <<<"$result")" "2"
    check "whatsapp: statistics files deleted" "$(stats_files_left "$WORK")" ""
    rm -f -- "$out"

    result="$("$CORE" encode --mode whatsapp --codec av1 --mono yes "$WORK/sdr.mp4" 2>/dev/null)"
    out="$(value_of output <<<"$result")"
    check "whatsapp AV1: av1 + opus 1ch" "$(probe_stream v:0 codec_name "$out"),$(probe_stream a:0 codec_name,channels "$out")" "av1,opus,1"
    check "whatsapp AV1: statistics file deleted" "$(stats_files_left "$WORK")" ""
    rm -f -- "$out"

    result="$("$CORE" encode --mode speedup --ratio 2 "$WORK/sdr.mp4" 2>/dev/null)"
    out="$(value_of output <<<"$result")"
    # 120 frames at 30 fps sped up 2x and written at 30 fps: about 61 frames, the last ends at about 2.07 s
    check "speedup 2x: video stream 4 s -> about 2 s (+-0.1)" "$(probe_stream v:0 duration "$out" | awk '{ print ($1 > 1.9 && $1 < 2.1) ? "yes" : $1 }')" "yes"
    check "speedup 2x: hevc + opus" "$(probe_stream v:0 codec_name "$out"),$(probe_stream a:0 codec_name "$out")" "hevc,opus"
    rm -f -- "$out"

    result="$("$CORE" encode --mode speedup --ratio 10 "$WORK/sdr.mp4" 2>/dev/null)"
    out="$(value_of output <<<"$result")"
    check "speedup 10x: no audio stream" "$(probe_stream a:0 codec_name "$out")" ""
    rm -f -- "$out"

    result="$("$CORE" encode --mode whatsapp --whatsapp-mode detailed --ratio 2 "$WORK/sdr.mp4" 2>/dev/null)"
    out="$(value_of output <<<"$result")"
    check "whatsapp detailed (small): result" "$(value_of result <<<"$result")" "done"
    grep -q '^note=The Speed-up video is already under 180MB' <<<"$result" && pass "whatsapp detailed (small): the speed-up is the output" || fail "whatsapp detailed (small): the speed-up is the output"
    [ -s "$out" ] && [ ! -e "$WORK/temp.mp4" ] && pass "whatsapp detailed (small): output there, temp.mp4 gone" || fail "whatsapp detailed (small): output there, temp.mp4 gone"
    rm -f -- "$out"

    # Cancel in pass 1 of a 2-pass: exit 130, no output, statistics files deleted
    "$CORE" encode --mode whatsapp --preset slow "$WORK/long.mp4" > "$WORK/cancel2.txt" 2>/dev/null &
    local corePid=$!
    for _ in $(seq 1 100); do grep -q '^out_time_us=[1-9]' "$WORK/cancel2.txt" 2>/dev/null && break; sleep 0.1; done
    kill -TERM "$corePid"
    wait "$corePid"
    check "whatsapp cancel: exit code 130" "$?" "130"
    [ ! -e "$(value_of output < "$WORK/cancel2.txt")" ] && pass "whatsapp cancel: no output" || fail "whatsapp cancel: no output"
    check "whatsapp cancel: statistics files deleted" "$(stats_files_left "$WORK")" ""
}

# ---- GPU paths: the commands (any machine) and the fallback to the CPU (a machine without NVENC) ----
gpu_tests() {
    local IN="$WORK/sdr.mp4" HDR="$WORK/hdr10.mp4" OUT="$WORK/sdr_output.mp4" HDR_OUT="$WORK/hdr10_output.mp4" result out
    local START=(ffmpeg -hide_banner -nostdin -nostats -progress pipe:1)
    local CUDA=(-hwaccel cuda -hwaccel_output_format cuda -i)
    local TM="zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p,sidedata=mode=delete:type=MASTERING_DISPLAY_METADATA,sidedata=mode=delete:type=CONTENT_LIGHT_LEVEL"
    rm -f "$OUT" "$HDR_OUT" "$WORK/temp.mp4"
    check "gpu nvenc: full GPU command, CPU decode + GPU encode, then the CPU command" "$(dry_run_commands --gpu nvenc "$IN")" \
        "$(quoted "${START[@]}" -n "${CUDA[@]}" "$IN" -vf scale_cuda=format=nv12 -c:v hevc_nvenc -preset:v p4 -rc:v vbr -cq:v 29 -c:a libopus -b:a 96k -tag:v hvc1 -movflags +faststart "$OUT")
$(quoted "${START[@]}" -n -i "$IN" -vf format=nv12 -c:v hevc_nvenc -preset:v p4 -rc:v vbr -cq:v 29 -c:a libopus -b:a 96k -tag:v hvc1 -movflags +faststart "$OUT")
$(quoted "${START[@]}" -n -i "$IN" -vcodec libx265 -crf 28 -preset medium -pix_fmt yuv420p -c:a libopus -b:a 96k -tag:v hvc1 -movflags +faststart "$OUT")"
    check "gpu qsv: CRF 51 + 1 is kept at 51, slow = veryslow" "$(dry_run_commands --gpu qsv --quality 51 --preset slow --audio none "$IN" | head -n 1)" \
        "$(quoted "${START[@]}" -n -hwaccel qsv -hwaccel_output_format qsv -i "$IN" -vf vpp_qsv=format=nv12 -c:v hevc_qsv -global_quality:v 51 -preset:v veryslow -an -tag:v hvc1 -movflags +faststart "$OUT")"
    check "gpu vaapi AV1: CQP, quantizer index 4 x (35 + 1)" "$(dry_run_commands --gpu vaapi --codec av1 --audio none "$IN" | head -n 1)" \
        "$(quoted "${START[@]}" -n -init_hw_device vaapi=va:/dev/dri/renderD128 -filter_hw_device va -hwaccel vaapi -hwaccel_device va -hwaccel_output_format vaapi -i "$IN" -vf scale_vaapi=format=nv12 -c:v av1_vaapi -rc_mode:v CQP -global_quality:v 144 -an -movflags +faststart "$OUT")"
    check "gpu nvenc AV1 slow: cq 36, p7" "$(dry_run_commands --gpu nvenc --codec av1 --preset slow --audio none "$IN" | head -n 1)" \
        "$(quoted "${START[@]}" -n "${CUDA[@]}" "$IN" -vf scale_cuda=format=nv12 -c:v av1_nvenc -preset:v p7 -rc:v vbr -cq:v 36 -an -movflags +faststart "$OUT")"
    check "gpu nvenc HDR tonemap + VFR cap 30: CPU tone mapping, no B-frames" "$(dry_run_commands --gpu nvenc --hdr tonemap --fps vfr30 "$HDR" | head -n 1)" \
        "$(quoted "${START[@]}" -n "${CUDA[@]}" "$HDR" -vf "scale_cuda=format=p010,hwdownload,format=p010,$TM,fps=30,mpdecimate=hi=0:lo=0:frac=0" -c:v hevc_nvenc -preset:v p4 -rc:v vbr -cq:v 29 -bf:v 0 -fps_mode vfr -an -tag:v hvc1 -movflags +faststart "$HDR_OUT")"
    check "gpu qsv HDR keep + VFR: 10-bit, VFR filter on the CPU" "$(dry_run_commands --gpu qsv --fps vfr "$HDR" | head -n 1)" \
        "$(quoted "${START[@]}" -n -hwaccel qsv -hwaccel_output_format qsv -i "$HDR" -vf "vpp_qsv=format=p010,hwdownload,format=p010,mpdecimate=hi=0:lo=0:frac=0,format=p010" -c:v hevc_qsv -global_quality:v 29 -preset:v medium -profile:v main10 -bf:v 0 -fps_mode vfr -an -tag:v hvc1 -movflags +faststart "$HDR_OUT")"
    check "gpu vaapi HDR tonemap on the GPU" "$(dry_run_commands --gpu vaapi --hdr tonemap "$HDR" | head -n 1 | grep -o 'tonemap_vaapi=[^ ]*')" \
        "tonemap_vaapi=format=nv12:matrix=bt709:primaries=bt709:transfer=bt709\\,sidedata=mode=delete:type=MASTERING_DISPLAY_METADATA\\,sidedata=mode=delete:type=CONTENT_LIGHT_LEVEL"
    check "gpu nvenc speedup 2x: setpts on the GPU frames" "$(dry_run_commands --gpu nvenc --mode speedup "$IN" | head -n 1)" \
        "$(quoted "${START[@]}" -n "${CUDA[@]}" "$IN" -filter_complex "[0:v]setpts=PTS/2,scale_cuda=format=nv12[v];[0:a]aresample=first_pts=0,atempo=2[a]" -map "[v]" -map "[a]" -c:v hevc_nvenc -preset:v p4 -rc:v vbr -cq:v 29 -c:a libopus -b:a 96k -tag:v hvc1 -movflags +faststart "$OUT")"
    check "gpu nvenc whatsapp detailed: step 1 on the GPU into temp.mp4" "$(dry_run_commands --gpu nvenc --mode whatsapp --whatsapp-mode detailed --ratio 7 "$IN" | head -n 1)" \
        "$(quoted "${START[@]}" -n "${CUDA[@]}" "$IN" -filter:v setpts=PTS/7,scale_cuda=format=nv12 -c:v hevc_nvenc -preset:v p4 -rc:v vbr -cq:v 29 -an -tag:v hvc1 -movflags +faststart "$WORK/temp.mp4")"
    check "gpu + whatsapp normal: CPU only (2 commands, libx265)" "$(dry_run_commands --gpu nvenc --mode whatsapp "$IN" | grep -c libx265)" "2"
    result="$("$CORE" encode --gpu nvenc --quality lossless --dry-run "$IN" 2>/dev/null)"
    check "gpu + lossless: CPU only, with a note" "$(grep -c '^command=' <<<"$result"),$(value_of note <<<"$result")" "1,Lossless runs on the CPU only (libx265, every frame bit-identical)."
    # Video the GPU does not decode: the CPU decodes and filters it, the GPU encodes it
    ffmpeg -v error -y -f lavfi -i testsrc2=s=320x240:r=30:d=2 -c:v mpeg4 "$WORK/mpeg4.avi"
    result="$("$CORE" encode --gpu qsv --dry-run "$WORK/mpeg4.avi" 2>/dev/null)"
    check "gpu qsv + MPEG-4: CPU decode, GPU encode, with a note" "$(grep -c '^command=' <<<"$result"),$(value_of note <<<"$result")" \
        "2,The GPU does not decode mpeg4 video: the CPU decodes it, the GPU encodes it (hevc_qsv)."
    check "gpu qsv + MPEG-4: no GPU decode in the command" "$(dry_run_commands --gpu qsv "$WORK/mpeg4.avi" | head -n 1)" \
        "$(quoted "${START[@]}" -n -i "$WORK/mpeg4.avi" -vf format=nv12 -c:v hevc_qsv -global_quality:v 29 -preset:v medium -an -tag:v hvc1 -movflags +faststart "$WORK/mpeg4_output.mp4")"
    check "gpu nvenc + MPEG-4: NVIDIA decodes it too" "$(dry_run_commands --gpu nvenc "$WORK/mpeg4.avi" | grep -c -- '-hwaccel cuda')" "1"
    check "gpu vaapi: CPU decode + HDR tonemap, frames uploaded" "$(dry_run_commands --gpu vaapi --hdr tonemap "$HDR" | sed -n 2p)" \
        "$(quoted "${START[@]}" -n -init_hw_device vaapi=va:/dev/dri/renderD128 -filter_hw_device va -i "$HDR" -vf "$TM,format=nv12,hwupload" -c:v hevc_vaapi -global_quality:v 29 -an -tag:v hvc1 -movflags +faststart "$HDR_OUT")"
    check "gpu nvenc: CPU decode keeps HDR in 10-bit" "$(dry_run_commands --gpu nvenc --hdr keep "$HDR" | sed -n 2p | grep -o -- '-vf [^ ]*')" "-vf format=p010"
    "$CORE" encode --gpu cuda --dry-run "$IN" >/dev/null 2>&1
    check "an unknown --gpu is refused (exit 2)" "$?" "2"

    # Real encode: on a machine without NVENC the GPU encode fails and the same encode runs on the CPU
    result="$("$CORE" encode --gpu nvenc "$IN" 2>/dev/null)"
    out="$(value_of output <<<"$result")"
    check "gpu nvenc encode: result" "$(value_of result <<<"$result")" "done"
    check "gpu nvenc encode: hevc hvc1" "$(probe_stream v:0 codec_name,codec_tag_string "$out")" "hevc,hvc1"
    if [ -z "$("$CORE" gpu-detect | value_of gpu_kind)" ]; then
        check "no GPU: two fallback notes and the CPU step" "$(grep -c -e '^note=GPU encode failed (ffmpeg exit code' -e '^step=Reduce File Size (video on the CPU, the GPU encode failed)$' <<<"$result")" "3"
    else
        check "GPU: no fallback" "$(grep -c '^note=GPU encode' <<<"$result")" "0"
    fi
    rm -f -- "$out" "$WORK/mpeg4.avi"
}

# ---- limits of SVT-AV1: 240 fps, preset 4 up to 21012480 pixels ----
av1_limit_tests() {
    local commands result out
    # packets, because WebM has no frame count in its header
    frame_count() { ffprobe -v error -count_packets -select_streams v:0 -show_entries stream=nb_read_packets -of csv=p=0 "$1"; }
    # Uneven frame times in WebM, as browsers record them: ffmpeg counts them as 1000 fps
    ffmpeg -v error -y -f lavfi -i testsrc2=s=320x180:r=1000:d=3 -vf "select='not(mod(n,33))+not(mod(n,47))'" -fps_mode vfr \
        -c:v libvpx -deadline realtime -cpu-used 8 "$WORK/browser.webm"
    ffmpeg -v error -y -f lavfi -i testsrc2=s=7680x4320:r=30:d=0.1 -c:v libx264 -preset ultrafast "$WORK/8k.mp4"
    check "AV1 1000 fps: SVT-AV1 is told 240" "$(dry_run_commands --codec av1 "$WORK/browser.webm" | grep -o 'tune=0[^ ]*')" "tune=0:keyint=5s:fps-num=240:fps-denom=1"
    check "AV1 1000 fps, FPS 30: nothing to limit" "$(dry_run_commands --codec av1 --fps 30 "$WORK/browser.webm" | grep -o 'tune=0[^ ]*')" "tune=0:keyint=5s"
    commands="$(dry_run_commands --codec av1 --mode whatsapp "$WORK/browser.webm")"
    check "AV1 1000 fps, 2-pass: at most 240 fps in both passes" "$(grep -c -- '-svtav1-params tune=0:keyint=5s -fpsmax 240 -pass' <<<"$commands")" "2"
    check "AV1 1000 fps, 2-pass, VFR: no -fpsmax" "$(dry_run_commands --codec av1 --mode whatsapp --fps vfr "$WORK/browser.webm" | grep -c 'fps-num=240:fps-denom=1 .*-fps_mode vfr')" "2"
    check "AV1 8K slow: preset 5" "$(dry_run_commands --codec av1 --preset slow --resolution original "$WORK/8k.mp4" | grep -o -- '-preset [0-9]')" "-preset 5"
    check "AV1 8K slow to 1080p: preset 4" "$(dry_run_commands --codec av1 --preset slow "$WORK/8k.mp4" | grep -o -e 'scale=[0-9:]*' -e '-preset [0-9]' | tr '\n' ' ')" "scale=1920:1080 -preset 4 "
    result="$("$CORE" encode --codec av1 "$WORK/browser.webm" 2>/dev/null)"
    out="$(value_of output <<<"$result")"
    check "AV1 1000 fps encode: done, every frame kept" "$(value_of result <<<"$result"),$(frame_count "$out")" "done,$(frame_count "$WORK/browser.webm")"
    rm -f -- "$out"
    result="$("$CORE" encode --codec av1 --preset slow --resolution original "$WORK/8k.mp4" 2>/dev/null)"
    check "AV1 8K slow encode: done" "$(value_of result <<<"$result")" "done"
    rm -f -- "$(value_of output <<<"$result")" "$WORK/8k.mp4" "$WORK/browser.webm"
}

# ---- Resolution (above 1080p) and Input File Size ----
resolution_and_size_tests() {
    local size result out
    # <size of the video> <expected scale filter, "" = kept>
    for size in "2560x1440 scale=1920:1080" "1440x2560 scale=1080:1920" "3840x1606 scale=2582:1080" "1920x1080 " "1080x1920 "; do
        ffmpeg -v error -y -f lavfi -i "testsrc2=s=${size% *}:r=10:d=0.5" -c:v libx264 -preset ultrafast "$WORK/big.mp4"
        check "resolution: ${size% *}" "$(dry_run_commands "$WORK/big.mp4" | grep -o 'scale=[0-9:]*')" "${size#* }"
    done
    ffmpeg -v error -y -f lavfi -i testsrc2=s=2560x1440:r=10:d=0.5 -c:v libx264 -preset ultrafast "$WORK/big.mp4"
    check "resolution: original keeps 2560x1440" "$(dry_run_commands --resolution original "$WORK/big.mp4" | grep -c scale)" "0"
    check "resolution: lossless keeps 2560x1440" "$(dry_run_commands --quality lossless "$WORK/big.mp4" | grep -c scale)" "0"
    check "resolution: before the speed-up" "$(dry_run_commands --mode speedup "$WORK/big.mp4" | grep -c 'scale=1920:1080.*setpts=PTS/2')" "1"
    check "resolution: NVENC scales on the GPU" "$(dry_run_commands --gpu nvenc "$WORK/big.mp4" | grep -o 'scale_cuda=[a-z0-9:=]*')" "scale_cuda=1920:1080:format=nv12"
    check "resolution: QSV scales on the GPU" "$(dry_run_commands --gpu qsv "$WORK/big.mp4" | grep -o 'vpp_qsv=[a-z0-9:=]*')" "vpp_qsv=w=1920:h=1080:format=nv12"
    check "resolution: VAAPI scales on the GPU" "$(dry_run_commands --gpu vaapi "$WORK/big.mp4" | grep -o 'scale_vaapi=[a-z0-9:=]*')" "scale_vaapi=1920:1080:format=nv12"
    # A phone video: stored as 2560x1440, shown as 1440x2560
    ffmpeg -v error -y -display_rotation 90 -i "$WORK/big.mp4" -c copy "$WORK/phone.mp4"
    result="$("$CORE" encode "$WORK/phone.mp4" 2>/dev/null)"
    out="$(value_of output <<<"$result")"
    check "resolution: rotated video is upright 1080x1920" "$(probe_stream v:0 width,height "$out")" "1080,1920"
    rm -f -- "$out" "$WORK/phone.mp4" "$WORK/big.mp4"
    check "an option without its value is refused" "$(timeout 5 "$CORE" encode --resolution 2>/dev/null)" "error=--resolution needs a value"
    check "merge: an option without its value is refused" "$(timeout 5 "$CORE" merge --mode 2>/dev/null)" "error=--mode needs a value"
    "$CORE" encode --resolution 720p --dry-run "$WORK/sdr.mp4" >/dev/null 2>&1
    check "resolution: unknown choice is refused (exit 2)" "$?" "2"

    # sdr.mp4 is 4 s: 10 x 8000 / 4 - 96 = 19904
    check "size 10 MB: the bitrate in both passes" "$(dry_run_commands --mode whatsapp --whatsapp-mode size --target-mb 10 "$WORK/sdr.mp4" | grep -c -- '-b:v 19904k')" "2"
    result="$("$CORE" encode --mode whatsapp --whatsapp-mode size --target-mb 2 "$WORK/sdr.mp4" 2>/dev/null)"
    out="$(value_of output <<<"$result")"
    size="$(stat -c %s -- "$out")"
    # 2-pass lands close, a few % off is normal for such a short video
    if [ "$size" -gt 1600000 ] && [ "$size" -lt 2200000 ]; then pass "size 2 MB: $size bytes"; else fail "size 2 MB: $size bytes"; fi
    rm -f -- "$out"
    # 200 s: 1 MB gives 40 kbit/s, less than the audio (96)
    ffmpeg -v error -y -f lavfi -i testsrc2=s=128x72:r=1:d=200 -f lavfi -i sine=d=200 -ac 2 -c:v libx264 -c:a aac "$WORK/minutes.mp4"
    result="$("$CORE" encode --mode whatsapp --whatsapp-mode size --target-mb 1 "$WORK/minutes.mp4" 2>/dev/null)"
    check "size too small: exit 2, the minimum is shown" "$?,$(value_of error <<<"$result")" "2,1 MB is too small for 200 s of video (the audio alone needs 96 kbit/s), at least 3 MB"
    rm -f -- "$WORK/minutes.mp4"
    for size in "" 0 1.5 abc; do
        "$CORE" encode --mode whatsapp --whatsapp-mode size --target-mb "$size" --dry-run "$WORK/sdr.mp4" >/dev/null 2>&1
        check "size '$size' is refused (exit 2)" "$?" "2"
    done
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

# sed: with side data (HDR light level) csv adds empty fields at the end
probe_stream() { ffprobe -v error -select_streams "$1" -show_entries "stream=$2" -of csv=p=0 "$3" | head -n 1 | sed 's/,*$//'; }

# gpu-detect with GPUs played by a small script in place of ffmpeg: $1 = the encoders that work
fake_gpu_detect() {
    local folder="$WORK/fake-gpus"
    mkdir -p "$folder"
    printf '#!/usr/bin/env bash\nfor name in %s; do [[ " $* " == *" $name "* ]] && exit 0; done\nexit 1\n' "$1" > "$folder/ffmpeg"
    chmod +x "$folder/ffmpeg"
    HEVC_FFMPEG_DIR="$folder" "$CORE" gpu-detect | grep -v _name= | tr '\n' ' '
}

gpu_choice_tests() {
    check "gpu-detect: one GPU for both codecs" "$(fake_gpu_detect "hevc_nvenc av1_nvenc hevc_qsv av1_qsv")" "gpu_kind=nvenc gpu_hevc=yes gpu_av1=yes "
    check "gpu-detect: AV1 on the second GPU" "$(fake_gpu_detect "hevc_nvenc hevc_qsv av1_qsv")" "gpu_kind=nvenc gpu_hevc=yes gpu_av1=no gpu_second_kind=qsv "
    check "gpu-detect: no GPU has AV1" "$(fake_gpu_detect "hevc_nvenc hevc_qsv")" "gpu_kind=nvenc gpu_hevc=yes gpu_av1=no "
    check "gpu-detect: no GPU" "$(fake_gpu_detect "libx265")" "gpu_kind= gpu_hevc=no gpu_av1=no "
}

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
    local sourceLevel outputLevel
    sourceLevel="$(ffmpeg -i "$WORK/sdr.mp4" -af astats=measure_overall=RMS_level:measure_perchannel=none -f null - 2>&1 | grep -oE 'RMS level dB: -?[0-9]+' | grep -oE -- '-?[0-9]+$')"
    outputLevel="$(ffmpeg -i "$out" -af astats=measure_overall=RMS_level:measure_perchannel=none -f null - 2>&1 | grep -oE 'RMS level dB: -?[0-9]+' | grep -oE -- '-?[0-9]+$')"
    check "encode mono: same level (RMS) in whole dB" "$outputLevel" "$sourceLevel"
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

# ---- 3. ffmpeg-use ----
ffmpeg_use_tests() {
    local home="$WORK/ffhome" data="$WORK/ffhome/.local/share/hevc-transcoder" result codec out
    mkdir -p "$home" "$WORK/fakebin"
    # The core with its own HOME; HEVC_FFMPEG_DIR would decide over ffmpeg-use
    home_core() { env -u HEVC_FFMPEG_DIR HOME="$home" "$CORE" "$@"; }

    home_core ffmpeg-use 7.1 >/dev/null 2>&1
    check "ffmpeg-use: unknown version refused (exit 2)" "$?" "2"
    HEVC_FFMPEG_DIR=/x "$CORE" ffmpeg-use 8.1 >/dev/null 2>&1
    check "ffmpeg-use: refused when HEVC_FFMPEG_DIR is set (exit 2)" "$?" "2"

    # A curl that fails, then one that downloads damaged files: nothing is installed, the download folder is deleted
    printf '#!/bin/sh\nexit 22\n' > "$WORK/fakebin/curl"
    chmod +x "$WORK/fakebin/curl"
    result="$(PATH="$WORK/fakebin:$PATH" home_core ffmpeg-use 8.1 2>/dev/null)"
    check "ffmpeg-use 8.1, download fails: exit 2, error, nothing left" "$?,$(value_of error <<<"$result"),$(ls -A "$data")" "2,FFmpeg 8.1 could not be downloaded; nothing was changed,"
    cat > "$WORK/fakebin/curl" <<'SH'
#!/bin/sh
while [ $# -gt 0 ]; do
    if [ "$1" = -o ]; then for arch in linux64 linuxarm64; do printf '%064d  ffmpeg-n8.1-latest-%s-gpl-8.1.tar.xz\n' 0 "$arch"; done > "$2"; fi
    shift
done
SH
    result="$(PATH="$WORK/fakebin:$PATH" home_core ffmpeg-use 8.1 2>/dev/null)"
    check "ffmpeg-use 8.1, wrong checksum: exit 2, error, nothing left" "$?,$(value_of error <<<"$result"),$(ls -A "$data")" \
        "2,the FFmpeg 8.1 download is damaged (checksum does not match); nothing was changed,"

    home_core ffmpeg-use 8.1 >/dev/null
    check "ffmpeg-use 8.1: exit 0, only its folder" "$?,$(ls -A "$data")" "0,ffmpeg-8.1"
    check "ffmpeg-use 8.1: FFmpeg 8.1 is used" "$(home_core version | value_of ffmpeg_version | cut -c1-4)" "n8.1"
    check "ffmpeg-use 8.1: gpu-detect says so" "$(home_core gpu-detect | value_of ffmpeg_use)" "8.1"
    check "ffmpeg-use 8.1 again: nothing to do" "$(home_core ffmpeg-use 8.1)" "note=FFmpeg 8.1 is used already."
    for codec in hevc av1; do
        result="$(home_core encode --codec "$codec" "$WORK/sdr.mp4" 2>/dev/null)"
        out="$(value_of output <<<"$result")"
        check "encode with FFmpeg 8.1: $codec" "$(value_of result <<<"$result"),$(probe_stream v:0 codec_name "$out")" "done,$codec"
        rm -f -- "$out"
    done
    home_core ffmpeg-use 9.1 >/dev/null
    check "ffmpeg-use 9.1: exit 0, the 8.1 folder is gone" "$?,$(ls -A "$data")" "0,"
    check "ffmpeg-use 9.1: 8.1 is not chosen any more" "$(home_core gpu-detect | grep -c '^ffmpeg_use=')" "0"
}

# ---- WhatsApp 180MB, a video just above 180 MB: only the audio is encoded ----
audio_only_tests() {
    local limit=$((180 * 1024 * 1024)) kbps result out delta want base
    base="$WORK/just_above.mp4"
    ffmpeg -v error -y -f lavfi -i testsrc2=s=640x360:r=30:d=4 -f lavfi -i anoisesrc=d=4 -ac 2 -c:v libx264 -c:a aac -b:a 192k "$WORK/noise.mp4"
    kbps="$("$CORE" probe "$WORK/noise.mp4" | value_of audio_kbps)"
    # Zeros at the end of the file make it as large as needed; the new audio is counted with 5% reserve: 96k = 50400 bytes, 64k = 33600 bytes
    for want in "96:$((kbps * 500 - 50400 - 1000)):96,yes" "64:$((kbps * 500 - 50400 + 1000)):64,yes" "none:$((kbps * 500 - 33600 + 1000)):,yes" \
        "video:$((kbps * 500 + 1000)):,no" "below 180 MB:-1:,no"; do
        delta="${want#*:}"; delta="${delta%:*}"
        cp -- "$WORK/noise.mp4" "$base"
        truncate -s $((limit + delta)) "$base"
        result="$("$CORE" probe "$base")"
        check "audio only, probe: ${want%%:*}" "$(value_of audio_only_kbps <<<"$result"),$(value_of audio_only_none <<<"$result")" "${want##*:}"
    done
    truncate -s $((limit + kbps * 500 - 50400 + 1000)) "$base"
    check "audio only: one command, video copied, Opus 64k stereo" "$("$CORE" encode --mode whatsapp --dry-run "$base" | sed -n 's/^command=.*-c:v/-c:v/p')" \
        "-c:v copy -c:a libopus -b:a 64k -movflags +faststart $WORK/just_above_output.mp4 "
    check "audio only: without audio" "$("$CORE" encode --mode whatsapp --audio none --dry-run "$base" | sed -n 's/^command=.*-c:v/-c:v/p')" "-c:v copy -an -movflags +faststart $WORK/just_above_output.mp4 "
    check "audio only: not in the mode Input File Size" "$("$CORE" encode --mode whatsapp --whatsapp-mode size --target-mb 180 --dry-run "$base" | grep -c '^command=.*libx265')" "2"
    check "audio only: not in Reduce File Size" "$("$CORE" encode --dry-run "$base" | grep -c '^command=.*libx265')" "1"

    # An ffmpeg that cannot copy the video: the 2-pass makes the output
    mkdir -p "$WORK/nocopy"
    ln -sf "$(command -v ffprobe)" "$WORK/nocopy/ffprobe"
    printf '#!/usr/bin/env bash\ncase " $* " in *" -c:v copy "*) exit 1 ;; esac\nexec %q "$@"\n' "$(command -v ffmpeg)" > "$WORK/nocopy/ffmpeg"
    chmod +x "$WORK/nocopy/ffmpeg"
    result="$(HEVC_FFMPEG_DIR="$WORK/nocopy" "$CORE" encode --mode whatsapp --preset medium "$base" 2>/dev/null)"
    out="$(value_of output <<<"$result")"
    check "audio only fails: the 2-pass runs" "$(value_of result <<<"$result"),$(grep -c '^step=' <<<"$result"),$(probe_stream v:0 codec_name "$out")" "done,3,hevc"
    rm -f -- "$out" "$base"

    # A real one: HEVC, 3:02, about 181 MB, AAC 130k (filler data gives the exact bitrate)
    ffmpeg -v error -y -f lavfi -i testsrc2=s=320x180:r=30:d=182 -f lavfi -i anoisesrc=d=182:a=0.3 -ac 2 -c:v libx265 -preset ultrafast -b:v 8210k -maxrate 8210k -bufsize 8210k \
        -x265-params log-level=error:strict-cbr=1:filler=1:nal-hrd=cbr:hrd=1 -c:a aac -b:a 130k "$base"
    if [ "$(stat -c %s "$base")" -lt $((limit + 900000)) ]; then truncate -s 190002000 "$base"; fi
    echo "   test video: $(stat -c %s "$base") bytes, audio $("$CORE" probe "$base" | value_of audio_kbps)k"
    result="$("$CORE" encode --mode whatsapp "$base" 2>/dev/null)"
    out="$(value_of output <<<"$result")"
    check "audio only, 181 MB HEVC: done, Opus 64k" "$(value_of result <<<"$result"),$(grep -c '^step=Audio only' <<<"$result"),$(grep -c 'libopus -b:a 64k' <<<"$result")" "done,1,1"
    check "audio only, 181 MB HEVC: hvc1, opus" "$(probe_stream v:0 codec_name,codec_tag_string "$out"),$(probe_stream a:0 codec_name,channels "$out")" "hevc,hvc1,opus,2"
    [ "$(stat -c %s "$out")" -lt "$limit" ] && pass "audio only, 181 MB HEVC: under 180 MB ($(stat -c %s "$out") bytes)" || fail "audio only: $(stat -c %s "$out") bytes"
    check "audio only: the video frames are the same" "$(ffmpeg -v error -i "$out" -map 0:v -c copy -f md5 -)" "$(ffmpeg -v error -i "$base" -map 0:v -c copy -tag:v hvc1 -f md5 -)"
    rm -f -- "$out" "$base"
}

make_test_videos
dry_run_tests
mode_dry_run_tests
av1_limit_tests
resolution_and_size_tests
check_audio_tests
gpu_choice_tests
real_encode_tests
mode_encode_tests
gpu_tests
audio_only_tests
ffmpeg_use_tests
echo "failures: $FAILURES"
[ "$FAILURES" -eq 0 ]
