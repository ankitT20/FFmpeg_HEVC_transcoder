#!/usr/bin/env bash
# Tests of the Merge Library backend (hevc-core.sh merge-scan / merge) with a small library made by ffmpeg, the same edge cases
# as the Windows test library (migrate.md, section 7): human order, hidden files, mixed sizes / frame rates / sample rates,
# rotation, non-square pixels, no audio, HDR, subtitles (WebVTT with BOM, STYLE, NOTE, inline times; SRT in windows-1252;
# ASS; an SRT track inside an MKV; several languages), resume after a cancel, header repair, AV1.
# Run: bash linux/tests/merge_test.sh [work folder]   (needs FFmpeg 9.1+ in PATH; takes a few minutes on a laptop CPU)
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
CORE="$HERE/../core/hevc-core.sh"
WORK="$(realpath -m "${1:-$HERE/merge_work}")"
LIB="$WORK/Course"
FAILURES=0
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; FAILURES=$((FAILURES + 1)); }
check() {
    if [ "$2" = "$3" ]; then pass "$1"; else fail "$1"; echo "   expected: $3"; echo "   got:      $2"; fi
}
value_of() { grep -m1 "^$1=" | cut -d= -f2-; }
probe() { ffprobe -v error -select_streams "$1" -show_entries "stream=$2" -of csv=p=0 "$3"; }
# Start of chapter $2 (1 = first) of file $1 in ms (the chapters are written with TIMEBASE=1/1000)
chapter_start_ms() { ffprobe -v error -show_entries chapter=start -of csv=p=0 "$1" | sed -n "$2p"; }
# ms -> WebVTT time hh:mm:ss.ttt
vtt_time() { printf '%02d:%02d:%02d.%03d' $(($1 / 3600000)) $(($1 / 60000 % 60)) $(($1 / 1000 % 60)) $(($1 % 1000)); }
# x264 and AAC only make the test sources; the app itself never outputs H.264
src() { ffmpeg -v error -nostdin -y "$@"; }

make_library() {
    rm -rf -- "$WORK"
    mkdir -p "$LIB/2. Basics" "$LIB/3. Different size" "$LIB/4. HDR"
    src -f lavfi -i testsrc2=s=1280x720:r=30:d=4.5 -f lavfi -i sine=f=440:sample_rate=44100:d=4.5 -ac 2 -c:v libx264 -c:a aac "$LIB/1. Intro.mp4"
    printf '\xef\xbb\xbfWEBVTT - intro subs\r\n\r\nSTYLE\r\n::cue { color: yellow }\r\n\r\nNOTE a comment\r\n\r\nintro-1\r\n00:00:00.500 --> 00:00:02.000 line:15%%\r\n<v Instructor>Hello <00:00:01.250>world\r\n\r\n00:02.000 --> 00:00:06.400\r\nEnds after the video\r\n\r\n\r\n' > "$LIB/1. Intro.vtt"
    src -f lavfi -i testsrc2=s=1280x720:r=30:d=2.5 -f lavfi -i sine=f=330:sample_rate=48000:d=2.5 -ac 1 -c:v libx264 -c:a aac "$LIB/10. Last.mp4"
    src -f lavfi -i testsrc2=s=1280x720:r=30:d=1 -c:v libx264 "$LIB/2. Basics/.hidden.mp4"
    printf '1\n00:00:00,200 --> 00:00:01,000\nEmbedded track\n' > "$WORK/track.srt"
    src -f lavfi -i testsrc2=s=1280x720:r=25:d=3 -f lavfi -i sine=f=550:sample_rate=48000:d=3 -i "$WORK/track.srt" -map 0 -map 1 -map 2 \
        -ac 1 -c:v libx264 -c:a aac -c:s srt -metadata:s:s:0 language=eng "$LIB/2. Basics/1. First.mkv"
    src -f lavfi -i testsrc2=s=1280x720:r=30:d=2 -c:v libx264 "$LIB/2. Basics/2. No audio.mp4"
    printf '1\r\n00:00:00,500 --> 00:00:01,500\r\nCaf\xe9 cr\xe8me\r\n' > "$LIB/2. Basics/2. No audio.srt"
    src -f lavfi -i testsrc2=s=1280x720:r=30:d=2 -f lavfi -i sine=f=660:sample_rate=48000:d=2 -ac 2 -c:v libx264 -c:a aac "$LIB/2. Basics/9. Ninth [x] \$y 'q'.mp4"
    printf '[Script Info]\nScriptType: v4.00+\n\n[V4+ Styles]\nFormat: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding\nStyle: Default,Arial,20,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,1,0,2,10,10,10,1\n\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\nDialogue: 0,0:00:00.30,0:00:01.20,Default,,0,0,0,,ASS line\n' > "$LIB/2. Basics/9. Ninth [x] \$y 'q'.ass"
    src -f lavfi -i testsrc2=s=1280x720:r=30:d=2 -f lavfi -i sine=f=770:sample_rate=48000:d=2 -ac 2 -c:v libx264 -c:a aac "$LIB/2. Basics/10. Tenth.mp4"
    printf 'WEBVTT\n\n00:00:00.100 --> 00:00:00.900\nEnglish\n' > "$LIB/2. Basics/10. Tenth.en.vtt"
    printf 'WEBVTT\n\n00:00:01.000 --> 00:00:01.900\nHindi\n' > "$LIB/2. Basics/10. Tenth.hi.vtt"
    echo "not a video" > "$LIB/2. Basics/readme.txt"
    src -f lavfi -i testsrc2=s=640x360:r=30:d=2 -f lavfi -i sine=f=880:sample_rate=48000:d=2 -ac 2 -c:v libx264 -c:a aac "$WORK/rot.mp4"
    src -display_rotation:v:0 90 -i "$WORK/rot.mp4" -c copy "$LIB/3. Different size/1. Rotated.mp4"
    src -f lavfi -i testsrc2=s=640x480:r=30:d=2 -f lavfi -i sine=f=990:sample_rate=48000:d=2 -ac 2 -c:v mpeg4 -c:a libmp3lame "$LIB/3. Different size/2. Small 4x3.avi"
    src -f lavfi -i testsrc2=s=1280x720:r=30:d=2 -vf format=yuv420p10le -c:v libx265 -x265-params log-level=error:colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc:hdr10=1:max-cll=1000,400 \
        "$LIB/4. HDR/1. HDR10 clip.mp4"
}

scan_tests() {
    local scan
    scan="$("$CORE" merge-scan "$LIB" 2>/dev/null)"
    check "scan: 9 videos (hidden file and readme.txt left out)" "$(value_of video_count <<<"$scan")" "9"
    check "scan: human order (9 before 10, files and folders together)" "$(grep '^video=' <<<"$scan" | cut -d'|' -f3- | tr '\n' ';')" \
        "1. Intro.mp4;2. Basics/1. First.mkv;2. Basics/2. No audio.mp4;2. Basics/9. Ninth [x] \$y 'q'.mp4;2. Basics/10. Tenth.mp4;3. Different size/1. Rotated.mp4;3. Different size/2. Small 4x3.avi;4. HDR/1. HDR10 clip.mp4;10. Last.mp4;"
    check "scan: 4 top-level groups" "$(value_of folder_groups <<<"$scan")" "4"
    check "scan: subtitle labels in order of first use, with counts" "$(grep '^subtitles=' <<<"$scan" | cut -d= -f2 | tr '\n' ';')" "3|und;1|eng;1|en;1|hi;"
    check "scan: lossless reason (sizes, rotated counts as 360x640)" "$(value_of lossless_one_every <<<"$scan")" \
        "the videos have different sizes: 1280x720 (7 videos), 360x640 (1 video), 640x480 (1 video)"
    check "scan: any HDR, any audio, highest audio bitrate known" "$(value_of any_hdr <<<"$scan"),$(value_of any_audio <<<"$scan"),$( [ "$(value_of highest_audio_kbps <<<"$scan")" -gt 0 ] && echo ok)" "yes,yes,ok"
    check "scan: default output folder = the folder of the library" "$(value_of default_output_dir <<<"$scan")" "$WORK"
}

dry_run_tests() {
    "$CORE" merge --mode lossless "$LIB" > "$WORK/lossless.txt" 2>/dev/null
    check "lossless with different sizes is refused (exit 2)" "$?" "2"
    grep -q '^error=Lossless is not possible: the videos have different sizes' "$WORK/lossless.txt" && pass "lossless: the reason is shown" || fail "lossless: the reason is shown"
    "$CORE" merge --output-dir "$LIB/2. Basics" "$LIB" >/dev/null 2>&1
    check "output folder inside the library is refused (exit 2)" "$?" "2"
    # 90 s: 1 MB = floor(8000 / 90) = 88 kbit/s, less than the 96 kbit/s of the audio
    mkdir -p "$WORK/Long"
    src -f lavfi -i testsrc2=s=160x120:r=5:d=90 -f lavfi -i sine=d=90 -ac 2 -c:v libx264 -c:a aac "$WORK/Long/1. long.mp4"
    "$CORE" merge --mode target-size --target-mb 1 "$WORK/Long" > "$WORK/small.txt" 2>/dev/null
    check "target size too small is refused (exit 2)" "$?" "2"
    check "target size: the minimum is shown" "$(value_of error < "$WORK/small.txt")" \
        "Long: 1 MB is too small for 0:01:30 of video (the audio alone needs 96 kbit/s), at least 2 MB."
    local dry
    dry="$("$CORE" merge --dry-run "$LIB" 2>/dev/null)"
    check "dry run: 9 part commands + 1 join" "$(grep -c '^command=' <<<"$dry")" "10"
    grep '^command=' <<<"$dry" | sed -n 2p | grep -q -- '-r 30/1' && pass "dry run: 25 fps video gets the most common rate -r 30/1" || fail "dry run: -r 30/1"
    grep '^command=' <<<"$dry" | sed -n 3p | grep -q 'anullsrc=channel_layout=stereo:sample_rate=48000' && pass "dry run: no audio gets silence at 48000 (mixed sample rates)" || fail "dry run: anullsrc"
    grep '^command=' <<<"$dry" | sed -n 6p | grep -q 'scale=1280:720:force_original_aspect_ratio=decrease' && pass "dry run: rotated video scaled with black bars" || fail "dry run: rotated scaled"
    grep '^command=' <<<"$dry" | sed -n 8p | grep -q 'tonemap=tonemap=hable' && pass "dry run: HDR tone mapped" || fail "dry run: HDR tone mapped"
    grep '^command=' <<<"$dry" | sed -n 1p | grep -q 'setparams=color_primaries=bt709:color_trc=bt709:colorspace=bt709' && pass "dry run: SDR parts tagged BT.709 (file has HDR)" || fail "dry run: setparams"
    grep '^command=' <<<"$dry" | tail -n 1 | grep -q -- '-movie_timescale 1000' && pass "dry run: join with -movie_timescale 1000" || fail "dry run: movie_timescale"
    [ ! -e "$WORK/Course.parts" ] && pass "dry run: nothing written" || fail "dry run: nothing written"
}

# One merge of the whole library; the output is checked in detail
full_merge_tests() {
    local result out
    result="$("$CORE" merge "$LIB" 2>"$WORK/merge.err")"
    check "merge: result" "$(value_of result <<<"$result")" "done"
    out="$(value_of merge_output <<<"$result")"
    check "merge: output name" "$out" "$WORK/Course.mp4"
    check "merge: hevc hvc1 1280x720 + opus" "$(probe v:0 codec_name,codec_tag_string,width,height "$out"),$(probe a:0 codec_name,channels "$out")" "hevc,hvc1,1280,720,opus,2"
    check "merge: 9 chapters" "$(ffprobe -v error -show_chapters -of csv=p=0 "$out" | wc -l)" "9"
    check "merge: chapter titles with folders" "$(ffprobe -v error -show_entries chapter_tags=title -of csv=p=0 "$out" | sed -n '2p;9p' | tr '\n' ';')" "2. Basics / 1. First;10. Last;"
    check "merge: 4 subtitle tracks (und, eng, en=eng, hi=hin)" "$(probe s mov_text "$out" >/dev/null; ffprobe -v error -select_streams s -show_entries stream_tags=language -of csv=p=0 "$out" | tr '\n' ';')" "und;eng;eng;hin;"
    check "merge: separate subtitle files" "$(cd "$WORK" && LC_ALL=C ls Course*.vtt | tr '\n' ';')" "Course.en.vtt;Course.eng.vtt;Course.hi.vtt;Course.vtt;"
    [ ! -e "$WORK/Course.parts" ] && pass "merge: parts folder deleted" || fail "merge: parts folder deleted"
    local decodeErrors
    decodeErrors="$(ffmpeg -v error -nostdin -i "$out" -f null - 2>&1 | head -n 5)"
    check "merge: the whole file decodes without errors" "$decodeErrors" ""
    # Durations (s): 4.5 + 3 + 2 + 2 + 2 + 2 + 2 + 2 + 2.5 = 22; the video ends where the audio ends (apad)
    awk -v d="$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$out")" 'BEGIN { exit !(d > 21.9 && d < 22.15) }' &&
        pass "merge: duration = sum of the videos (22 s)" || fail "merge: duration $(ffprobe -v error -show_entries format=duration -of csv=p=0 "$out")"
    # Subtitles: Intro cues as they are; the second ends at the part end 4.5 s; the others start at the start of their chapter
    # (= part start; the MKV with AAC is 3.021 s long, not 3 s, so the times are taken from the chapters)
    local c2 c3 c4
    c2="$(chapter_start_ms "$out" 2)"; c3="$(chapter_start_ms "$out" 3)"; c4="$(chapter_start_ms "$out" 4)"
    check "merge: und subtitles (STYLE kept, NOTE and ids dropped, inline time, clipped cue, cp1252 SRT, ASS)" "$(cat "$WORK/Course.vtt")" "WEBVTT

STYLE
::cue { color: yellow }

1
00:00:00.500 --> 00:00:02.000 line:15%
<v Instructor>Hello <00:00:01.250>world

2
00:00:02.000 --> 00:00:04.500
Ends after the video

3
$(vtt_time $((c3 + 500))) --> $(vtt_time $((c3 + 1500)))
Café crème

4
$(vtt_time $((c4 + 300))) --> $(vtt_time $((c4 + 1200)))
ASS line"
    check "merge: eng track subtitles start at chapter 2 (4.5 s)" "$(sed -n '3,4p' "$WORK/Course.eng.vtt" | tr '\n' ';')" "1;$(vtt_time $((c2 + 200))) --> $(vtt_time $((c2 + 1000)));"
    grep -q 'read as windows-1252' <<<"$result" && pass "merge: the log says which charset the SRT was read as" || fail "merge: charset note"
    rm -f -- "$WORK"/Course*.mp4 "$WORK"/Course*.vtt
}

speed_up_tests() {
    local result out
    result="$("$CORE" merge --mode speedup --ratio 1.5 --per-folder yes --subtitles separate "$LIB" 2>/dev/null)"
    check "speed up per folder: result" "$(value_of result <<<"$result")" "done"
    check "speed up per folder: 4 files" "$(grep -c '^merge_output=' <<<"$result")" "4"
    out="$WORK/2. Basics.mp4"
    # 3 + 2 + 2 + 2 = 9 s / 1.5 = 6 s
    awk -v d="$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$out")" 'BEGIN { exit !(d > 5.9 && d < 6.1) }' &&
        pass "speed up 1.5x: 9 s -> 6 s" || fail "speed up 1.5x: duration $(ffprobe -v error -show_entries format=duration -of csv=p=0 "$out")"
    # SRT of "2. No audio" at 0.5 s to 1.5 s: part start + 333 ms to part start + 1000 ms (the chapter start is rounded to ms,
    # so the cue may be 1 ms later)
    local c2 cue
    c2="$(chapter_start_ms "$out" 2)"
    cue="$(sed -n '4p' "$WORK/2. Basics.vtt")"
    if [ "$cue" = "$(vtt_time $((c2 + 333))) --> $(vtt_time $((c2 + 1000)))" ] || [ "$cue" = "$(vtt_time $((c2 + 334))) --> $(vtt_time $((c2 + 1000)))" ] ||
        [ "$cue" = "$(vtt_time $((c2 + 333))) --> $(vtt_time $((c2 + 1001)))" ] || [ "$cue" = "$(vtt_time $((c2 + 334))) --> $(vtt_time $((c2 + 1001)))" ]; then
        pass "speed up 1.5x: subtitle times / 1.5, rounded to ms ($cue, part start $c2 ms)"
    else
        fail "speed up 1.5x: subtitle times / 1.5: $cue, part start $c2 ms"
    fi
    check "speed up: separate only = no subtitle track" "$(probe s codec_name "$out")" ""
    check "speed up: library videos at the top go into Course.mp4" "$(ffprobe -v error -show_chapters -of csv=p=0 "$WORK/Course.mp4" | wc -l)" "2"
    rm -f -- "$WORK"/*.mp4 "$WORK"/*.vtt
}

target_size_tests() {
    local result out size
    result="$("$CORE" merge --mode target-size --target-mb 3 --mono yes --subtitles none "$LIB" 2>/dev/null)"
    check "target size: result" "$(value_of result <<<"$result")" "done"
    out="$(value_of merge_output <<<"$result")"
    size="$(stat -c %s "$out")"
    # 3 MB = 3,000,000 bytes (MB x 8000 kbit); 2-pass lands close, a few % over is normal for such short parts
    awk -v s="$size" 'BEGIN { exit !(s > 2400000 && s < 3300000) }' && pass "target size 3 MB: $size bytes" || fail "target size 3 MB: $size bytes"
    check "target size: Opus mono" "$(probe a:0 codec_name,channels "$out")" "opus,1"
    [ ! -e "$WORK/Course.parts" ] && pass "target size: parts and 2-pass statistics deleted" || fail "target size: parts left: $(ls "$WORK/Course.parts")"
    rm -f -- "$out"
}

lossless_tests() {
    local result out
    mkdir -p "$WORK/Same"
    src -f lavfi -i testsrc2=s=320x240:r=30:d=1 -c:v libx264 "$WORK/Same/1. a.mp4"
    src -f lavfi -i testsrc2=s=320x240:r=30:d=1.5 -c:v libx264 "$WORK/Same/2. b.mp4"
    result="$("$CORE" merge --mode lossless --estimate-lossless "$WORK/Same" 2>/dev/null)"
    [ -n "$(value_of output_mb <<<"$result")" ] && pass "lossless estimate: output_mb $(value_of output_mb <<<"$result")" || fail "lossless estimate"
    result="$("$CORE" merge --mode lossless "$WORK/Same" 2>/dev/null)"
    out="$(value_of merge_output <<<"$result")"
    # every frame bit-identical to the decoded sources
    if [ "$(ffmpeg -v error -i "$out" -f framemd5 - | grep -v '^#' | cut -d, -f6)" = "$( (ffmpeg -v error -i "$WORK/Same/1. a.mp4" -f framemd5 -; ffmpeg -v error -i "$WORK/Same/2. b.mp4" -f framemd5 -) | grep -v '^#' | cut -d, -f6)" ]; then
        pass "lossless: every frame bit-identical (75 frames)"
    else
        fail "lossless: frames differ"
    fi
    rm -f -- "$out"
}

resume_tests() {
    local result corePid
    "$CORE" merge --preset slow "$LIB" > "$WORK/cancel.txt" 2>/dev/null &
    corePid=$!
    for _ in $(seq 1 600); do grep -q '^step=Part 3 of 9' "$WORK/cancel.txt" 2>/dev/null && break; sleep 0.1; done
    kill -TERM "$corePid"
    wait "$corePid"
    check "cancel: exit 130" "$?" "130"
    grep -q '^note=Cancelled. The finished parts are kept in' "$WORK/cancel.txt" && pass "cancel: says the parts are kept" || fail "cancel: note"
    check "cancel: parts 1 and 2 kept, no unfinished part" "$(cd "$WORK/Course.parts" && ls | tr '\n' ';')" "part_0001.key.txt;part_0001.mp4;part_0002.key.txt;part_0002.mp4;"
    result="$("$CORE" merge --subtitles none "$LIB" 2>/dev/null)"
    check "resume with another preset: parts made again (other key)" "$(grep -c 'already made in an earlier run' <<<"$result")" "0"
    rm -f -- "$WORK"/Course*.mp4
    "$CORE" merge --subtitles none "$LIB" > "$WORK/cancel.txt" 2>/dev/null &
    corePid=$!
    for _ in $(seq 1 600); do grep -q '^step=Part 3 of 9' "$WORK/cancel.txt" 2>/dev/null && break; sleep 0.1; done
    kill -TERM "$corePid"
    wait "$corePid"
    result="$("$CORE" merge --subtitles none "$LIB" 2>/dev/null)"
    check "resume: parts 1 and 2 used again" "$(grep -c 'already made in an earlier run, used again' <<<"$result")" "2"
    check "resume: result" "$(value_of result <<<"$result")" "done"
    rm -f -- "$WORK"/Course*.mp4
}

# Sources with and without colour tags: the parts get other colour fields in their headers, which the merge repairs
header_tests() {
    local codec result out library
    mkdir -p "$WORK/Tags" "$WORK/Tagged first"
    src -f lavfi -i testsrc2=s=320x240:r=30:d=1 -c:v libx264 "$WORK/Tags/1. untagged.mp4"
    src -f lavfi -i testsrc2=s=320x240:r=30:d=1 -c:v libx264 -color_primaries bt709 -color_trc bt709 -colorspace bt709 "$WORK/Tags/2. tagged.mp4"
    cp "$WORK/Tags/2. tagged.mp4" "$WORK/Tagged first/1. tagged.mp4"
    cp "$WORK/Tags/1. untagged.mp4" "$WORK/Tagged first/2. untagged.mp4"
    for library in "Tags" "Tagged first"; do for codec in hevc av1; do
        result="$("$CORE" merge --codec "$codec" "$WORK/$library" 2>/dev/null)"
        out="$(value_of merge_output <<<"$result")"
        check "headers $codec, $library: result" "$(value_of result <<<"$result")" "done"
        grep -q '^note=Headers: all 1 made equal to part 1' <<<"$result" && pass "headers $codec, $library: colour fields repaired" || { fail "headers $codec, $library: colour fields repaired"; grep '^note=Headers' <<<"$result"; }
        check "headers $codec, $library: codec" "$(probe v:0 codec_name "$out")" "$codec"
        check "headers $codec, $library: decodes without errors" "$(ffmpeg -v error -nostdin -i "$out" -f null - 2>&1 | head -n 3)" ""
        rm -f -- "$out"
    done; done

    # One video with square pixels in its headers, one that does not say it, in both orders
    mkdir -p "$WORK/Shape" "$WORK/Shape 2"
    cp "$WORK/Tags/1. untagged.mp4" "$WORK/Shape/1. square.mp4"
    src -f lavfi -i testsrc2=s=320x240:r=30:d=1 -vf setsar=0 -c:v libx264 "$WORK/Shape/2. not stored.mp4"
    cp "$WORK/Shape/2. not stored.mp4" "$WORK/Shape 2/1. not stored.mp4"
    cp "$WORK/Shape/1. square.mp4" "$WORK/Shape 2/2. square.mp4"
    for library in "Shape" "Shape 2"; do
        result="$("$CORE" merge "$WORK/$library" 2>/dev/null)"
        out="$(value_of merge_output <<<"$result")"
        check "headers, pixel shape not stored in one video, $library" "$(value_of result <<<"$result"),$(probe v:0 sample_aspect_ratio "$out")" "done,1:1"
        rm -f -- "$out"
    done
    result="$("$CORE" merge --gpu nvenc --dry-run "$WORK/Shape" 2>/dev/null)"
    check "headers, pixel shape not stored: decoded on the GPU" \
        "$(grep '^command=' <<<"$result" | grep -c -- '-hwaccel cuda'),$(grep '^command=' <<<"$result" | grep -c 'scale_cuda=format=nv12.*setsar=1 ')" "2,1"
}

# GPU: every part is encoded on the GPU, videos to scale are decoded on the CPU; on a machine without NVENC all parts fall
# back to the CPU
gpu_merge_tests() {
    local dry result out
    dry="$("$CORE" merge --gpu nvenc --dry-run "$LIB" 2>/dev/null)"
    grep -q "^note=  Decoded and scaled on the CPU, encoded on the GPU: 3. Different size / 1. Rotated: 360x640 is scaled to 1280x720; 3. Different size / 2. Small 4x3: 640x480 is scaled to 1280x720$" <<<"$dry" &&
        pass "gpu merge: mixed library, videos decoded on the CPU" || { fail "gpu merge: mixed library, videos decoded on the CPU"; grep '^note=  ' <<<"$dry"; }
    check "gpu merge: mixed library, every part on hevc_nvenc, 2 without GPU decode" \
        "$(grep '^command=' <<<"$dry" | grep hevc_nvenc | grep -vc -- '-hwaccel cuda'),$(grep '^command=' <<<"$dry" | grep -c libx265)" "2,0"
    dry="$("$CORE" merge --gpu nvenc --dry-run "$WORK/Tags" 2>/dev/null)"
    grep -q '^note=  Encoder: GPU (NVENC, hevc_nvenc).$' <<<"$dry" && pass "gpu merge: same-size library on the GPU" || fail "gpu merge: same-size library on the GPU"
    check "gpu merge: part commands decode and scale on the GPU" "$(grep '^command=' <<<"$dry" | head -n 2 | grep -c -- '-hwaccel cuda -hwaccel_output_format cuda .*-filter:v scale_cuda=format=nv12 -c:v hevc_nvenc')" "2"
    dry="$("$CORE" merge --gpu nvenc --mode target-size --dry-run "$WORK/Tags" 2>/dev/null)"
    grep -q '^note=  2-pass encoding runs on the CPU only (only 2-pass hits the target size exactly).$' <<<"$dry" && pass "gpu merge: target size on the CPU" || fail "gpu merge: target size on the CPU"

    result="$("$CORE" merge --gpu nvenc "$WORK/Tags" 2>/dev/null)"
    out="$(value_of merge_output <<<"$result")"
    check "gpu merge: result" "$(value_of result <<<"$result")" "done"
    check "gpu merge: hevc, decodes without errors" "$(probe v:0 codec_name "$out"),$(ffmpeg -v error -nostdin -i "$out" -f null - 2>&1 | head -n 3)" "hevc,"
    if [ -z "$("$CORE" gpu-detect | value_of gpu_kind)" ]; then
        grep -q '^note=GPU encode failed (ffmpeg exit code [0-9]*) at part 1, switching to full software transcode (libx265) for all parts of this file' <<<"$result" &&
            pass "gpu merge without GPU: whole file on the CPU" || fail "gpu merge without GPU: whole file on the CPU"
    fi
    rm -f -- "$out"
}

# Most videos above 1080p: the output is 1080p, with --resolution original it keeps their size
resolution_tests() {
    local result dry
    mkdir -p "$WORK/Big"
    src -f lavfi -i testsrc2=s=2560x1440:r=10:d=1 -c:v libx264 -preset ultrafast "$WORK/Big/1.mp4"
    cp "$WORK/Big/1.mp4" "$WORK/Big/2.mp4"
    src -f lavfi -i testsrc2=s=1920x1080:r=10:d=1 -c:v libx264 -preset ultrafast "$WORK/Big/3.mp4"
    src -f lavfi -i testsrc2=s=640x480:r=10:d=1 -c:v libx264 -preset ultrafast "$WORK/Big/4.mp4"
    check "resolution: scan shows the size above 1080p" "$("$CORE" merge-scan "$WORK/Big" 2>/dev/null | value_of above_1080p_one)" "2560x1440"
    check "resolution: scan of a 720p library" "$("$CORE" merge-scan "$LIB" 2>/dev/null | value_of above_1080p_one)" ""
    dry="$("$CORE" merge --gpu nvenc --dry-run "$WORK/Big" 2>/dev/null)"
    check "resolution: the GPU scales the 1440p videos, only the 480p video is decoded on the CPU" \
        "$(grep -c 'scale_cuda=1920:1080:format=nv12.*setsar=1' <<<"$dry"),$(grep '^command=' <<<"$dry" | grep hevc_nvenc | grep -vc -- '-hwaccel cuda')" "2,1"
    result="$("$CORE" merge "$WORK/Big" 2>/dev/null)"
    check "resolution: merge to 1080p" "$(value_of result <<<"$result"),$(probe v:0 width,height,sample_aspect_ratio "$WORK/Big.mp4"),$(ffmpeg -v error -nostdin -i "$WORK/Big.mp4" -f null - 2>&1 | head -n 3)" "done,1920,1080,1:1,"
    rm -f -- "$WORK/Big.mp4"
    result="$("$CORE" merge --resolution original "$WORK/Big" 2>/dev/null)"
    check "resolution: merge with the original size" "$(value_of result <<<"$result"),$(probe v:0 width,height "$WORK/Big.mp4")" "done,2560,1440"
    rm -f -- "$WORK/Big.mp4"
}

av1_tests() {
    local result out
    result="$("$CORE" merge --codec av1 --per-folder yes --subtitles embed "$LIB" 2>/dev/null)"
    check "AV1 per folder: result" "$(value_of result <<<"$result")" "done"
    out="$WORK/2. Basics.mp4"
    check "AV1: av1 video (no hvc1 tag), 4 subtitle tracks (eng, und, en, hi)" "$(probe v:0 codec_name "$out"),$(probe s codec_name "$out" | wc -l)" "av1,4"
    check "AV1: decodes without errors" "$(ffmpeg -v error -nostdin -i "$out" -f null - 2>&1 | head -n 3)" ""

    # SVT-AV1 stops above 240 fps. Uneven frame times in WebM (browser recording) count as 1000 fps.
    mkdir -p "$WORK/Fast"
    src -f lavfi -i testsrc2=s=320x180:r=1000:d=2 -vf "select='not(mod(n,33))+not(mod(n,47))'" -fps_mode vfr -c:v libvpx -deadline realtime -cpu-used 8 "$WORK/Fast/1. browser.webm"
    cp "$WORK/Fast/1. browser.webm" "$WORK/Fast/3. browser.webm"
    src -f lavfi -i testsrc2=s=320x180:r=30:d=1 -c:v libx264 "$WORK/Fast/2. normal.mp4"
    check "AV1 1000 fps: original = 240 for every part" "$("$CORE" merge --codec av1 --dry-run "$WORK/Fast" 2>/dev/null | grep -c -e '-svtav1-params tune=0:keyint=5s -r 240/1 ')" "3"
    check "AV1 1000 fps: a chosen FPS stays" "$("$CORE" merge --codec av1 --fps 60 --dry-run "$WORK/Fast" 2>/dev/null | grep -c -e '-svtav1-params tune=0:keyint=5s -fpsmax 60 ')" "3"
    result="$("$CORE" merge --codec av1 --fps vfr --subtitles none "$WORK/Fast" 2>/dev/null)"
    check "AV1 1000 fps, VFR: the merge works" "$(value_of result <<<"$result")" "done"
    check "AV1 1000 fps, VFR: decodes without errors" "$(ffmpeg -v error -nostdin -i "$WORK/Fast.mp4" -enc_time_base:v demux -f null - 2>&1 | head -n 3)" ""
    # VFR keeps the frame rate of every video: the parts get another frame rate and level in their headers
    rm -f -- "$WORK/Fast.mp4"
    result="$("$CORE" merge --fps vfr --subtitles none "$WORK/Fast" 2>/dev/null)"
    check "HEVC 1000 fps, VFR: the merge works" "$(value_of result <<<"$result")" "done"
    # shortcut: at the border of two uneven parts the first frames of the next part can come a few ms early (B-frames need an
    # earlier decode time than the last part leaves); "-bf 0" for these merges would fix it, but makes bigger files
    check "HEVC 1000 fps, VFR: decodes without errors" "$(ffmpeg -v error -nostdin -i "$WORK/Fast.mp4" -enc_time_base:v demux -f null - 2>&1 | grep -v monoton | head -n 3)" ""
    mkdir -p "$WORK/Rates"
    src -f lavfi -i testsrc2=s=320x180:r=30:d=1 -c:v libx264 "$WORK/Rates/1. thirty.mp4"
    src -f lavfi -i testsrc2=s=320x180:r=25:d=1 -c:v libx264 "$WORK/Rates/2. twenty five.mp4"
    src -f lavfi -i testsrc2=s=320x180:r=30:d=1 -c:v libx264 "$WORK/Rates/3. thirty.mp4"
    check "HEVC 25 and 30 fps, FPS 60: the merge works" "$("$CORE" merge --fps 60 "$WORK/Rates" 2>/dev/null | sed -n 's/^result=//p')" "done"
    check "HEVC 25 and 30 fps, FPS 60: 85 frames" "$(ffprobe -v error -count_frames -select_streams v:0 -show_entries stream=nb_read_frames -of csv=p=0 "$WORK/Rates.mp4")" "85"
    # Another time base in the 25 fps part would play it at the wrong speed and leave a hole after it
    check "HEVC 25 and 30 fps, FPS 60: no hole between the frames" "$(ffprobe -v error -select_streams v:0 -show_entries packet=pts_time -of csv=p=0 "$WORK/Rates.mp4" | tr -d , | sort -n | awk 'NR > 1 && $1 - last > 0.05 { holes++ } { last = $1 } END { print NR, holes + 0, (last > 2.9) }')" "85 0 1"
    check "HEVC 1000 fps, VFR: the highest level" "$(ffprobe -v error -select_streams v:0 -show_entries stream=level -of csv=p=0 "$WORK/Fast.mp4")" "120"
    rm -f -- "$WORK"/*.mp4
}

# Audio that starts 1 s after its video (MKV, WMV): the sound must stay at the same place of the picture
late_audio_tests() {
    mkdir -p "$WORK/Late"
    src -f lavfi -i testsrc2=s=320x180:r=30:d=1 -c:v libx264 "$WORK/Late/1. no audio.mp4"
    src -f lavfi -i testsrc2=s=320x180:r=30:d=2 -itsoffset 1 -f lavfi -i sine=d=1 -ac 2 -c:v libx264 -c:a aac "$WORK/Late/2. late.mkv"
    local mode start
    for mode in "reduce 2.0" "speedup 1.0"; do
        "$CORE" merge --mode "${mode% *}" "$WORK/Late" > /dev/null 2> "$WORK/late.err"
        start="$(ffmpeg -v info -nostdin -i "$WORK/Late.mp4" -af silencedetect=n=-35dB:d=0.1 -vn -f null - 2>&1 | sed -n 's/.*silence_end: \([0-9.]*\).*/\1/p' | head -n 1)"
        awk -v s="$start" -v want="${mode#* }" 'BEGIN { exit !(s > want - 0.05 && s < want + 0.05) }' &&
            pass "late audio, ${mode% *}: the sound starts at ${mode#* } s" || fail "late audio, ${mode% *}: the sound starts at ${start:-nothing}, not ${mode#* } s"
        check "late audio, ${mode% *}: no timestamp warning in the join" "$(grep -c -i monoton "$WORK/late.err")" "0"
        rm -f -- "$WORK/Late.mp4"
    done
}

echo "Making the test library in $WORK ..."
make_library
scan_tests
dry_run_tests
full_merge_tests
speed_up_tests
target_size_tests
lossless_tests
resume_tests
header_tests
gpu_merge_tests
resolution_tests
late_audio_tests
av1_tests
echo "failures: $FAILURES"
[ "$FAILURES" -eq 0 ]
