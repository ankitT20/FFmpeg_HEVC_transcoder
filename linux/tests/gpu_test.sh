#!/usr/bin/env bash
# Tests of the GPU paths of hevc-core.sh with real encodes, run on a machine with a GPU (Kaggle T4 / L4 for NVENC).
# Uses the GPU gpu-detect finds; exits 77 (skipped) if there is none. Also prints sizes and VMAF of GPU vs CPU encodes
# of a real video ($2, optional) for the report; those numbers are not checked.
# Test videos and outputs go in a new folder given as $1 (default ./gpu-test-work); nothing outside it is written.
#   bash linux/tests/gpu_test.sh [work folder] [real video]

set -u
CORE="$(realpath -- "$(dirname -- "$0")/../core/hevc-core.sh")"
WORK="$(realpath -m -- "${1:-./gpu-test-work}")"
REAL=""
[ -n "${2:-}" ] && REAL="$(realpath -- "$2")"
FAILURES=0

pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; FAILURES=$((FAILURES + 1)); }
check() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1"; echo "   expected: $3"; echo "   got:      $2"; fi; }
value_of() { grep -m 1 "^$1=" | cut -d= -f2-; }
# sed: with side data (HDR light level) csv adds empty fields at the end
probe() { ffprobe -v error -select_streams "$1" -show_entries "stream=$2" -of csv=p=0 "$3" | head -n 1 | sed 's/,*$//'; }
frames() { ffprobe -v error -count_frames -select_streams v:0 -show_entries stream=nb_read_frames -of csv=p=0 "$1"; }
decode_errors() { ffmpeg -v error -nostdin -i "$1" -f null - 2>&1 | head -n 3; }
src() { ffmpeg -v error -nostdin -y "$@"; }

DETECT="$("$CORE" gpu-detect)"
echo "$DETECT"
KIND="$(value_of gpu_kind <<<"$DETECT")"
[ -n "$KIND" ] || { echo "no GPU encoder found, skipped"; exit 77; }
CODECS="hevc"
[ "$(value_of gpu_av1 <<<"$DETECT")" = "yes" ] && CODECS="hevc av1"

mkdir -p "$WORK/lib"
cd "$WORK" || exit 1
src -f lavfi -i testsrc2=s=1280x720:r=30:d=10 -f lavfi -i sine=f=440:d=10 -ac 2 -c:v libx264 -c:a aac sdr.mp4
src -f lavfi -i testsrc2=s=3840x2160:r=30:d=2 -c:v libx264 -preset ultrafast uhd.mp4
src -f lavfi -i testsrc2=s=3840x2160:r=30:d=1 -vf format=yuv420p10le -c:v libx265 -preset ultrafast \
    -x265-params log-level=error:colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc:hdr10=1:max-cll=1000,400 uhd_hdr.mp4
src -f lavfi -i testsrc2=s=1280x720:r=30:d=4 -vf format=yuv420p10le -c:v libx265 \
    -x265-params log-level=error:colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc:hdr10=1:max-cll=1000,400 hdr10.mp4
# A still part (repeated frames) for the VFR filter, then motion
src -f lavfi -i "color=gray:s=1280x720:r=30:d=3[a];testsrc2=s=1280x720:r=30:d=3[b];[a][b]concat=n=2:v=1" -c:v libx264 still.mp4
# Video the GPU may not decode: old codecs, 10-bit 4:2:2 (ProRes), 10-bit H.264
src -f lavfi -i testsrc2=s=640x360:r=30:d=2 -c:v mpeg4 mpeg4.avi
src -f lavfi -i testsrc2=s=640x360:r=30:d=2 -c:v wmv2 -b:v 2M wmv2.wmv
src -f lavfi -i testsrc2=s=640x360:r=30:d=2 -pix_fmt yuv422p10le -c:v prores_ks prores.mov
src -f lavfi -i testsrc2=s=640x360:r=30:d=2 -pix_fmt yuv420p10le -c:v libx264 h264_10bit.mp4

# One encode on the GPU: result done, the GPU step, no fallback
gpu_encode() {
    local name="$1"
    shift
    RESULT="$("$CORE" encode --gpu "$KIND" "$@" 2>"$WORK/err.txt")"
    OUT="$(value_of output <<<"$RESULT")"
    check "$name: done" "$(value_of result <<<"$RESULT")" "done"
    if grep -q '^step=.*(video on the GPU' <<<"$RESULT" && ! grep -q '^note=GPU encode' <<<"$RESULT"; then
        pass "$name: on the GPU, no fallback"
    else
        fail "$name: on the GPU, no fallback"
        grep -e '^note=' -e '^step=' <<<"$RESULT" | sed 's/^/   /'
        tail -n 15 "$WORK/err.txt" | sed 's/^/   | /'
    fi
}

for codec in $CODECS; do
    gpu_encode "$codec reduce" --codec "$codec" sdr.mp4
    check "$codec reduce: codec, 8-bit, 300 frames, opus" "$(probe v:0 codec_name,pix_fmt "$OUT"),$(frames "$OUT"),$(probe a:0 codec_name "$OUT")" "$codec,yuv420p,300,opus"
    check "$codec reduce: decodes without errors" "$(decode_errors "$OUT")" ""
    rm -f -- "$OUT"

    gpu_encode "$codec slow preset" --codec "$codec" --preset slow --audio none sdr.mp4
    rm -f -- "$OUT"

    gpu_encode "$codec HDR keep" --codec "$codec" hdr10.mp4
    check "$codec HDR keep: 10-bit, PQ kept" "$(probe v:0 pix_fmt,color_transfer "$OUT")" "yuv420p10le,smpte2084"
    rm -f -- "$OUT"

    gpu_encode "$codec HDR tonemap" --codec "$codec" --hdr tonemap hdr10.mp4
    check "$codec HDR tonemap: 8-bit BT.709" "$(probe v:0 pix_fmt,color_transfer "$OUT")" "yuv420p,bt709"
    check "$codec HDR tonemap: decodes without errors" "$(decode_errors "$OUT")" ""
    rm -f -- "$OUT"

    gpu_encode "$codec 4K to 1080p" --codec "$codec" uhd.mp4
    check "$codec 4K to 1080p: size, 60 frames, decodes without errors" "$(probe v:0 width,height "$OUT"),$(frames "$OUT"),$(decode_errors "$OUT")" "1920,1080,60,"
    rm -f -- "$OUT"

    gpu_encode "$codec 4K original" --codec "$codec" --resolution original uhd.mp4
    check "$codec 4K original: size" "$(probe v:0 width,height "$OUT")" "3840,2160"
    rm -f -- "$OUT"

    gpu_encode "$codec 4K HDR tonemap to 1080p" --codec "$codec" --hdr tonemap uhd_hdr.mp4
    check "$codec 4K HDR tonemap to 1080p: size, 8-bit BT.709" "$(probe v:0 width,height,pix_fmt,color_transfer "$OUT")" "1920,1080,yuv420p,bt709"
    rm -f -- "$OUT"

    gpu_encode "$codec VFR" --codec "$codec" --fps vfr still.mp4
    # 3 s still = 1 frame kept (movie type: exact repeats only) + 90 moving frames
    check "$codec VFR: repeated frames dropped" "$(frames "$OUT" | awk '{ print ($1 <= 95) ? "yes" : $1 }')" "yes"
    check "$codec VFR: decodes without errors (timestamps in order)" "$(decode_errors "$OUT")" ""
    check "$codec VFR: duration kept (6 s +-0.2)" "$(probe v:0 duration "$OUT" | awk '{ print ($1 > 5.6 && $1 < 6.2) ? "yes" : $1 }')" "yes"
    rm -f -- "$OUT"

    gpu_encode "$codec VFR cap 24 + HDR tonemap" --codec "$codec" --fps vfr24 --hdr tonemap hdr10.mp4
    rm -f -- "$OUT"

    gpu_encode "$codec speed up 2x" --codec "$codec" --mode speedup sdr.mp4
    check "$codec speed up 2x: 10 s -> about 5 s" "$(probe v:0 duration "$OUT" | awk '{ print ($1 > 4.8 && $1 < 5.2) ? "yes" : $1 }')" "yes"
    rm -f -- "$OUT"

    gpu_encode "$codec whatsapp detailed" --codec "$codec" --mode whatsapp --whatsapp-mode detailed --ratio 1.5 sdr.mp4
    [ ! -e "$WORK/temp.mp4" ] && pass "$codec whatsapp detailed: temp file gone" || fail "$codec whatsapp detailed: temp file gone"
    rm -f -- "$OUT"
done

# Every input is encoded on the GPU, also video only the CPU can decode; nothing runs on libx265
for codec in $CODECS; do
    for input in mpeg4.avi wmv2.wmv prores.mov h264_10bit.mp4; do
        RESULT="$("$CORE" encode --gpu "$KIND" --codec "$codec" "$input" 2>"$WORK/err.txt")"
        OUT="$(value_of output <<<"$RESULT")"
        check "$input to $codec: done, no CPU encode" "$(value_of result <<<"$RESULT"),$(grep -c '^step=.*(video on the CPU' <<<"$RESULT")" "done,0"
        check "$input to $codec: .mp4, 8-bit, 60 frames, decodes without errors" "${OUT##*.},$(probe v:0 codec_name,pix_fmt "$OUT"),$(frames "$OUT"),$(decode_errors "$OUT")" "mp4,$codec,yuv420p,60,"
        grep '^step=' <<<"$RESULT" | sed 's/^/   /'
        rm -f -- "$OUT"
    done
done

# Cancel on the GPU: exit 130, no output
"$CORE" encode --gpu "$KIND" --preset slow sdr.mp4 > cancel.txt 2>/dev/null &
pid=$!
for _ in $(seq 1 200); do grep -q '^out_time_us=[1-9]' cancel.txt 2>/dev/null && break; sleep 0.05; done
kill -TERM "$pid"
wait "$pid"
check "cancel on the GPU: exit 130" "$?" "130"
[ ! -e "$(value_of output < cancel.txt)" ] && pass "cancel on the GPU: no output" || fail "cancel on the GPU: no output"

# Merge on the GPU: same size, one HDR video (tone mapped; the SDR parts get BT.709 tags)
src -f lavfi -i testsrc2=s=1280x720:r=30:d=2 -f lavfi -i sine=d=2 -ac 2 -c:v libx264 -c:a aac "lib/1. one.mp4"
src -f lavfi -i testsrc2=s=1280x720:r=30:d=2 -c:v libx264 "lib/2. two.mp4"
cp hdr10.mp4 "lib/3. hdr.mp4"
# Decoded on the CPU (other size, old codec), encoded on the GPU like the other parts
src -f lavfi -i testsrc2=s=640x480:r=30:d=2 -c:v libx264 "lib/4. small.mp4"
src -f lavfi -i testsrc2=s=1280x720:r=30:d=2 -c:v wmv2 -b:v 4M "lib/5. old.wmv"
for codec in $CODECS; do
    RESULT="$("$CORE" merge --gpu "$KIND" --codec "$codec" lib 2>"$WORK/err.txt")"
    OUT="$(value_of merge_output <<<"$RESULT")"
    check "merge $codec: done" "$(value_of result <<<"$RESULT")" "done"
    if grep -q "^note=  Encoder: GPU" <<<"$RESULT" && ! grep -q '^note=GPU encode' <<<"$RESULT"; then
        pass "merge $codec: on the GPU, no fallback"
    else
        fail "merge $codec: on the GPU, no fallback"
        grep '^note=' <<<"$RESULT" | sed 's/^/   /'
        tail -n 15 "$WORK/err.txt" | sed 's/^/   | /'
    fi
    grep '^note=Headers' <<<"$RESULT" | sed 's/^/   /'
    check "merge $codec: 5 chapters, decodes without errors" "$(ffprobe -v error -show_chapters -of csv=p=0 "$OUT" | wc -l),$(decode_errors "$OUT")" "5,"
    rm -f -- "$OUT"
done

# 4K library to 1080p: the GPU scales the 4K videos, the CPU the other size, all parts join
mkdir -p lib4
cp uhd.mp4 "lib4/1.mp4"
cp uhd.mp4 "lib4/2.mp4"
cp "lib/2. two.mp4" "lib4/3.mp4"
for codec in $CODECS; do
    RESULT="$("$CORE" merge --gpu "$KIND" --codec "$codec" lib4 2>"$WORK/err.txt")"
    OUT="$(value_of merge_output <<<"$RESULT")"
    check "merge $codec 4K to 1080p: done, no CPU encode, size, decodes without errors" \
        "$(value_of result <<<"$RESULT"),$(grep -c 'full software transcode' <<<"$RESULT"),$(probe v:0 width,height "$OUT"),$(decode_errors "$OUT")" "done,0,1920,1080,"
    rm -f -- "$OUT"
done

# Different frame rates with FPS "VFR": the parts get another frame rate and level in their headers, which the merge repairs
mkdir -p lib3
src -f lavfi -i testsrc2=s=1280x720:r=25:d=2 -c:v libx264 "lib3/1. slow.mp4"
src -f lavfi -i testsrc2=s=1280x720:r=60:d=2 -c:v libx264 "lib3/2. fast.mp4"
for codec in $CODECS; do
    RESULT="$("$CORE" merge --gpu "$KIND" --codec "$codec" --fps vfr lib3 2>"$WORK/err.txt")"
    OUT="$(value_of merge_output <<<"$RESULT")"
    check "merge $codec of 25 and 60 fps with VFR: done, no CPU encode, 170 frames" \
        "$(value_of result <<<"$RESULT"),$(grep -c 'full software transcode' <<<"$RESULT"),$(frames "$OUT")" "done,0,170"
    grep '^note=\(Headers\|Failed\)' <<<"$RESULT" | sed 's/^/   /'
    rm -f -- "$OUT"
done

# A video the GPU cannot decode although its codec is in the list: only this part is made again, still on the GPU encoder
mkdir -p lib2
cp "lib/2. two.mp4" "lib2/1. two.mp4"
src -f lavfi -i testsrc2=s=1280x720:r=30:d=2 -pix_fmt yuv420p10le -c:v libx264 "lib2/2. ten bit.mp4"
RESULT="$("$CORE" merge --gpu "$KIND" lib2 2>"$WORK/err.txt")"
OUT="$(value_of merge_output <<<"$RESULT")"
check "merge with 10-bit H.264: done, one part again, no CPU encode" \
    "$(value_of result <<<"$RESULT"),$(grep -c 'at part 2, trying again: the CPU decodes, the GPU encodes' <<<"$RESULT"),$(grep -c 'full software transcode' <<<"$RESULT")" "done,1,0"
check "merge with 10-bit H.264: 120 frames, decodes without errors" "$(frames "$OUT"),$(decode_errors "$OUT")" "120,"
rm -f -- "$OUT"

# One video with square pixels in its headers, one that does not say it: both decoded on the GPU, same headers
mkdir -p lib5
src -f lavfi -i testsrc2=s=1280x720:r=30:d=2 -c:v libx264 "lib5/1. square.mp4"
src -f lavfi -i testsrc2=s=1280x720:r=30:d=2 -vf setsar=0 -c:v libx264 "lib5/2. not stored.mp4"
for codec in $CODECS; do
    RESULT="$("$CORE" merge --gpu "$KIND" --codec "$codec" lib5 2>"$WORK/err.txt")"
    OUT="$(value_of merge_output <<<"$RESULT")"
    check "merge $codec, pixel shape not stored in one video: done, all on the GPU, 120 frames" \
        "$(value_of result <<<"$RESULT"),$(grep -c -e 'full software transcode' -e 'Decoded and scaled on the CPU' <<<"$RESULT"),$(frames "$OUT")" "done,0,120"
    rm -f -- "$OUT"
done

# Real video: size and VMAF of CPU and GPU encodes at the same quality choice (for the report, not checked)
if [ -f "$REAL" ]; then
    echo "== real video: $REAL"
    for codec in $CODECS; do
        for gpu in none "$KIND"; do
            for preset in medium slow; do
                RESULT="$("$CORE" encode --gpu "$gpu" --codec "$codec" --preset "$preset" --audio none --output-dir "$WORK" "$REAL" 2>/dev/null)"
                OUT="$(value_of output <<<"$RESULT")"
                start=$(date +%s.%N)
                vmaf="$(ffmpeg -nostdin -i "$OUT" -i "$REAL" -lavfi "[0:v]setpts=PTS-STARTPTS[d];[1:v]setpts=PTS-STARTPTS[r];[d][r]libvmaf=n_threads=4" -f null - 2>&1 | sed -n 's/.*VMAF score: //p')"
                echo "REAL codec=$codec gpu=$gpu preset=$preset bytes=$(stat -c %s "$OUT") vmaf=$vmaf steps=$(grep '^step=' <<<"$RESULT" | tr '\n' ' ')"
                rm -f -- "$OUT"
            done
        done
    done
fi

echo "failures: $FAILURES"
[ "$FAILURES" -eq 0 ]
