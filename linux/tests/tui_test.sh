#!/usr/bin/env bash
# Tests for the TUI (keys and mouse), run in tmux on a machine with ffmpeg >= 9.1 (not on the coding server).
# The app runs in a tmux window; keys go in with "tmux send-keys", mouse clicks and the wheel as SGR mouse
# sequences (the bytes a terminal sends); the screen is read with "tmux capture-pane".
# Places on the screen are found by their text, so the tests do not depend on exact rows and columns.
# Needs: tmux, and a built app (cd linux/tui && cargo build --release).
# Test videos and outputs go in a new folder given as $1 (default ./tui-test-work); nothing outside it is written.
#   bash linux/tests/tui_test.sh [work folder]

set -u
export LC_ALL=C.UTF-8
HERE="$(realpath -- "$(dirname -- "$0")")"
APP="$HERE/../tui/target/release/hevc-transcoder"
WORK="$(realpath -m -- "${1:-./tui-test-work}")"
SESSION="hevc-tui-test-$$"
FAILURES=0

pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; FAILURES=$((FAILURES + 1)); }

screen() { tmux capture-pane -p -t "$SESSION"; }

# Column and row (1-based, as the terminal counts) of the first place TEXT is on the screen
pos_of() {
    local row=0 line prefix
    while IFS= read -r line; do
        row=$((row + 1))
        if [[ "$line" == *"$1"* ]]; then
            prefix="${line%%"$1"*}"
            echo "$((${#prefix} + 1)) $row"
            return 0
        fi
    done < <(screen)
    return 1
}

# Waits until TEXT is on the screen (at most $2 seconds, default 5); checks the screen every 0.1 s
wait_for() {
    local tries=$((${2:-5} * 10))
    while [ "$tries" -gt 0 ]; do
        screen | grep -qF -- "$1" && return 0
        sleep 0.1
        tries=$((tries - 1))
    done
    return 1
}

expect() { if wait_for "$2" "${3:-5}"; then pass "$1"; else fail "$1"; echo "   not on the screen: $2"; screen | sed 's/^/   | /'; fi; }
expect_not() { sleep 0.5; if screen | grep -qF -- "$2"; then fail "$1"; echo "   on the screen: $2"; else pass "$1"; fi; }

# Waits until TEXT is gone from the screen (at most $2 seconds, default 30)
wait_gone() {
    local tries=$((${2:-30} * 10))
    while [ "$tries" -gt 0 ] && screen | grep -qF -- "$1"; do
        sleep 0.1
        tries=$((tries - 1))
    done
}

# Opens the file browser with the mouse: the first click selects the Video field, the second opens the browser
# (one click is enough when the field is selected already)
open_browser_by_click() {
    click_on "Video    "
    wait_for "Open / choose" 1 || click_on "Video    "
    expect "$1" "Open / choose"
}

# Waits for the end of the left/right check (its progress text says "Start is possible when it is done", wrapped)
wait_audio_check() {
    wait_gone "Start is possible" 60
    expect "$1" "Left and right are the same"
}

key() { tmux send-keys -t "$SESSION" "$@"; sleep 0.2; }
type_text() { tmux send-keys -t "$SESSION" -l -- "$1"; sleep 0.2; }

# A mouse event at column $2, row $3: button 0 = left, 2 = right, 64 / 65 = wheel up / down ("M" press, "m" release)
mouse() { tmux send-keys -t "$SESSION" -l -- "$(printf '\033[<%s;%s;%s%s' "$1" "$2" "$3" "$4")"; }
click_at() { mouse "${3:-0}" "$1" "$2" M; mouse "${3:-0}" "$1" "$2" m; sleep 0.3; }

# The Start button of the form ("Start" alone is also in other texts)
START_BUTTON="► Start"

# Clicks on the first place TEXT is shown (button: 0 left, 2 right)
click_on() {
    local position
    position="$(pos_of "$1")" || { fail "click: '$1' is not on the screen"; return 1; }
    click_at $position "${2:-0}"
}

wheel_on() {
    local position button=65
    [ "$2" = up ] && button=64
    position="$(pos_of "$1")" || { fail "wheel: '$1' is not on the screen"; return 1; }
    mouse "$button" $position M
    sleep 0.3
}

# The row with TEXT has the "< >" marks of the selected choice field
expect_selected() {
    if wait_for "$2" 2 && screen | grep -F -- "$2" | grep -qF '< >'; then pass "$1"; else fail "$1"; screen | grep -F -- "$2" | sed 's/^/   | /'; fi
}

make_test_videos() {
    mkdir -p "$WORK/home"
    cd "$WORK" || exit 1
    ffmpeg -v error -y -f lavfi -i testsrc2=s=640x360:r=30:d=3 -f lavfi -i sine=f=440:d=3 -ac 2 -c:v libx264 -c:a aac clip.mp4
    ffmpeg -v error -y -f lavfi -i testsrc2=s=1280x720:r=30:d=120 -f lavfi -i sine=f=440:d=120 -ac 2 -c:v libx264 -preset ultrafast -c:a aac long.mp4
}

# start_app <columns> <rows> [more variables, e.g. HEVC_CORE=...]
start_app() {
    tmux new-session -d -s "$SESSION" -x "$1" -y "$2" bash --norc
    # its own HOME: the settings file of the user is not read or changed
    key "HOME=$WORK/home XDG_CONFIG_HOME=$WORK/home/.config XDG_STATE_HOME=$WORK/home/.local/state ${3:-} $(printf '%q' "$APP")" Enter
    expect "app starts" "HEVC Transcoder" 10
}

keyboard_tests() {
    expect "header: output format" "HEVC Transcoder  Output is always .mp4"
    key '?'
    expect "key ?: help" "Help (any key: close)"
    expect "help names the mouse" "selecting text in the terminal: hold Shift"
    key x
    expect_not "any key closes the help" "Help (any key: close)"
    key s
    expect "key s: settings" "╭ Settings "
    key Escape
    expect_not "Esc closes the settings" "╭ Settings "
    key 2
    expect "key 2: Reduce with Speed Up tab" "╭ Reduce with Speed Up "
    key 1
    expect "key 1: Reduce File Size tab" "╭ Reduce File Size "
    key Enter
    type_text "$WORK/clip.mp4"
    key Enter
    expect "typed path: video read" "h264 640x360"
    wait_audio_check "left/right check done"
}

# GPU: gpu-detect runs at the start (its result is in the log); the Encoder row of Settings
gpu_ui_tests() {
    if [ -z "$("$HERE/../core/hevc-core.sh" gpu-detect | grep '^gpu_kind=' | cut -d= -f2)" ]; then
        expect "gpu-detect result in the log" "GPU: no GPU encoder works (NVENC, QSV and VAAPI test encodes)" 60
        key s
        expect_not "no NVIDIA GPU: no FFmpeg row in the settings" "FFmpeg     <"
        key Escape
        expect_not "no NVIDIA GPU: no warning sign" "⚠"
    else
        expect "gpu-detect result in the log" "GPU: " 60
    fi
    key s
    expect "settings: Encoder row" "Encoder    < Auto (GPU when possible) >"
    key Down
    key Down
    key Right
    expect "settings: Encoder CPU only" "Encoder    < CPU only >"
    key Right
    expect "settings: Encoder back to Auto" "Encoder    < Auto (GPU when possible) >"
    key Escape
}

mouse_tests() {
    click_on "2 Reduce with Speed Up"
    expect "click tab 2" "╭ Reduce with Speed Up "
    click_on "4 Merge Library"
    expect "click tab 4" "╭ Merge Library "
    click_on "1 Reduce File Size"
    expect "click tab 1" "╭ Reduce File Size "

    click_on "Codec    "
    expect_selected "click selects Codec" "Codec    "
    click_on "Codec    "
    expect "second click: next choice (AV1)" "AV1 (newer"
    click_on "Codec    " 2
    expect "right click: previous choice (HEVC)" "< > HEVC (H.265)"
    wheel_on "Codec    " down
    expect_selected "wheel down: next field" "Video quality"
    wheel_on "Codec    " up
    expect_selected "wheel up: previous field" "Codec    "

    open_browser_by_click "click the selected Video field: browser"
    click_at 1 1
    expect_not "click outside: browser closed" "Open / choose"
    click_on "Video    "
    expect "browser again" "Open / choose"
    click_on "long.mp4"
    click_on "long.mp4"
    expect "click the selected entry: video chosen" "h264 1280x720"
    wait_audio_check "left/right check of long.mp4"

    click_on "$START_BUTTON"
    expect "one click on Start: encoding" "■ Cancel encode" 10
    click_on "Video    "
    click_on "Video    "
    expect_not "while encoding: no browser" "Open / choose"
    wheel_on "Log (PgUp" up
    key Escape
    expect "Esc: cancel question" "Cancel the encode?"
    click_on "Cancel the encode?"
    click_at 1 1
    wheel_on "Cancel the encode?" down
    expect "question stays after clicks and the wheel" "Cancel the encode?"
    key n
    expect "n: still encoding" "■ Cancel encode"
    click_on "■ Cancel encode"
    expect "Cancel button: question" "Cancel the encode?"
    click_on " n  No"
    expect "No button: still encoding" "■ Cancel encode"
    key Escape
    click_on " y  Yes"
    expect "Esc + Yes button: cancelled" "Cancelled" 10

    key s
    click_on "Theme   "
    expect "click the selected settings row: theme changes" "Theme: Light"
    key Left
    key Left
    expect "Left: back over the first theme to the last one" "Theme: Solarized Light"
    click_on "Esc  Close"
    expect_not "Close button: settings closed" "╭ Settings "
    click_on " t  Theme"
    expect "click on the Theme button: next theme" "Theme: Dark"
    click_on " s  Settings"
    expect "click on the Settings button" "╭ Settings "
    click_at 1 1
    expect_not "click outside: settings closed" "╭ Settings "
    key '?'
    click_at 1 1
    expect_not "click closes the help" "Help (any key: close)"

    open_browser_by_click "browser for the short clip"
    click_on "clip.mp4"
    click_on "clip.mp4"
    expect "short clip chosen" "h264 640x360"
    wait_audio_check "its left/right check"
    click_on "$START_BUTTON"
    expect "short encode done" "DONE: output file name" 60
}

# The newest output of the short clip
newest_clip_output() { ls -t -- "$WORK"/clip_output*.mp4 2>/dev/null | head -n 1; }
probe() { ffprobe -v error -select_streams "$1" -show_entries "stream=$2" -of csv=p=0 "$3" | head -n 1; }

# Tabs 2 and 3 with the short clip (3 s, the same sine left and right): WhatsApp normal, Reduce with Speed Up, WhatsApp detailed
tab_tests() {
    key 3
    expect "key 3: WhatsApp tab" "╭ WhatsApp 180MB "
    expect "WhatsApp: mode Normal by default" "Normal (2-pass to 180MB)"
    expect_not "WhatsApp: no Video quality field" "Video quality"
    expect_not "WhatsApp: no Audio list" "Audio          "
    expect "WhatsApp: warning, the video is under 180MB already" "Warning: The selected file is"
    expect "WhatsApp: audio note" "Audio: Opus 64k mono if left and right are the"
    click_on "$START_BUTTON"
    expect "WhatsApp: done" "DONE: output file name" 120
    local out
    out="$(newest_clip_output)"
    if [ "$(probe v:0 codec_name,codec_tag_string "$out"),$(probe a:0 codec_name,channels "$out")" = "hevc,hvc1,opus,1" ]; then
        pass "WhatsApp: hevc hvc1 + Opus mono (left and right the same)"
    else
        fail "WhatsApp: hevc hvc1 + Opus mono"
    fi
    if [ -z "$(find "$WORK" -maxdepth 1 -name 'x265_2pass.log*')" ]; then pass "WhatsApp: 2-pass statistics deleted"; else fail "WhatsApp: 2-pass statistics left"; fi

    key 2
    expect "key 2: Reduce with Speed Up tab with the form" "╭ Reduce with Speed Up "
    expect "Speed up: ratio field, default 2x" "2x (default)"
    click_on "Speed up       "
    click_on "Speed up       "
    expect "Speed up: click changes the ratio" "2.25x"
    local i
    for i in 1 2 3 4 5 6 7 8 9 10 11; do key Right; done
    expect "Speed up: 7x is without audio" "7x (no audio)"
    expect "Speed up: Include audio says why" "Without audio (speed up 7x and more is without audio)"
    expect_not "Speed up 7x: no Audio list" "Audio          "
    for i in 1 2 3 4 5 6 7 8 9 10 11 12; do key Left; done
    expect "Speed up: back to 2x" "2x (default)"
    click_on "$START_BUTTON"
    expect "Speed up: done" "DONE: output file name" 60
    out="$(newest_clip_output)"
    if awk -v d="$(probe v:0 duration "$out")" 'BEGIN { exit !(d > 1.4 && d < 1.6) }'; then pass "Speed up 2x: 3 s -> about 1.5 s"; else fail "Speed up 2x: duration $(probe v:0 duration "$out")"; fi

    key 1
    click_on "Video quality"
    click_on "Video quality"
    key Right
    key Right
    expect "Reduce File Size: Lossless chosen" "< > Lossless"
    key 2
    expect "Speed up: Lossless of Reduce File Size counts as Good" "Good (Recommended, CRF 28)"
    key 1
    expect "Reduce File Size keeps Lossless" "Lossless"
    key Left
    key Left
    key Left
    expect "Reduce File Size: back to Good" "< > Good (Recommended, CRF 28)"

    key 3
    click_on "Mode           "
    click_on "Mode           "
    expect "WhatsApp: mode Detailed" "Detailed (choose speed up, quality and audio, then 180MB)"
    expect_not "WhatsApp detailed: no warning" "Warning: The selected"
    expect "WhatsApp detailed: ratio field" "Speed up       2x (default)"
    expect "WhatsApp detailed: quality field" "Video quality  Good"
    expect "WhatsApp detailed: 2-pass audio note" "If the 2-pass to 180MB is needed"
    click_on "$START_BUTTON"
    expect "WhatsApp detailed: small speed-up is the output" "already under 180MB" 60
    expect "WhatsApp detailed: done" "DONE: output file name" 60
    if [ -z "$(find "$WORK" -maxdepth 1 -name 'temp*.mp4')" ]; then pass "WhatsApp detailed: temp file gone"; else fail "WhatsApp detailed: temp file left"; fi
    click_on "Mode           "
    key Right
    expect "WhatsApp: mode Input File Size" "Input File Size (type the target size in MB, 2-pass)"
    expect "Input File Size: size field" "Target size MB 180 (the output file)"
    click_on "Target size MB "
    key Enter
    key C-u
    type_text "1"
    key Enter
    # 1 x 8000 / 3 s - 64 (left and right the same)
    expect "Input File Size: the calculated bitrate" "2602 kbit/s"
    click_on "$START_BUTTON"
    expect "Input File Size: done" "2-pass to 1MB" 60
    wait_gone "Encoding" 60
    out="$(newest_clip_output)"
    if [ "$(stat -c %s "$out")" -lt 1200000 ]; then pass "Input File Size 1 MB: $(stat -c %s "$out") bytes"; else fail "Input File Size 1 MB: $(stat -c %s "$out") bytes"; fi
    click_on "Target size MB "
    key Enter
    key C-u
    type_text "180"
    key Enter
    click_on "Mode           "
    key Right
    expect "WhatsApp: back to Normal" "Normal (2-pass to 180MB)"

    # A video just above 180 MB (zeros at the end of the file): only "Include audio" is asked
    ffmpeg -v error -y -f lavfi -i testsrc2=s=640x360:r=30:d=4 -f lavfi -i anoisesrc=d=4 -ac 2 -c:v libx264 -c:a aac -b:a 192k "$WORK/above.mp4"
    truncate -s $((180 * 1024 * 1024 + 10000)) "$WORK/above.mp4"
    click_on "Video    "
    key Enter
    key C-u
    type_text "$WORK/above.mp4"
    key Enter
    expect "audio only: the text" "Re-encoding only the audio (Opus" 20
    expect "audio only: Include audio is asked" "Include audio  With audio"
    expect_not "audio only: no warning" "Warning: The selected"
    expect_not "audio only: no Codec" "Codec          "
    expect_not "audio only: no Preset" "Preset         "
    expect_not "audio only: no FPS" "FPS            "
    wait_gone "Start is possible" 60
    # Codec is selected in tab 1 and hidden in tab 3: the arrow key must not change it
    key 1
    click_on "Codec          "
    key 3
    key Right
    key 1
    expect "a hidden field is not changed by the keys" "Codec          HEVC"
    key 3
    expect "audio only: the text again" "Re-encoding only the audio (Opus"
    click_on "Include audio  "
    key Right
    expect "audio only: without audio" "Leaving out the audio gets"
    key Left
    click_on "$START_BUTTON"
    expect "audio only: done" "DONE: output file name is $WORK/above_output.mp4" 60
    if [ "$(probe v:0 codec_name "$WORK/above_output.mp4"),$(probe a:0 codec_name "$WORK/above_output.mp4")" = "h264,opus" ]; then pass "audio only: video copied, Opus"; else fail "audio only: video copied, Opus"; fi
    key 1

    # Resolution: asked only above 1080p
    expect_not "Resolution: not asked for a 360p video" "Resolution     "
    ffmpeg -v error -y -f lavfi -i testsrc2=s=2560x1440:r=10:d=1 -c:v libx264 -preset ultrafast "$WORK/big.mp4"
    click_on "Video    "
    key Enter
    key C-u
    type_text "$WORK/big.mp4"
    key Enter
    expect "Resolution: 1080p is the default" "Resolution     2560x1440 to 1080p (default)"
    click_on "$START_BUTTON"
    expect "Resolution: done" "DONE: output file name is $WORK/big_output.mp4" 60
    if [ "$(probe v:0 width,height "$WORK/big_output.mp4")" = "1920,1080" ]; then pass "Resolution: 1920x1080"; else fail "Resolution: $(probe v:0 width,height "$WORK/big_output.mp4")"; fi
    click_on "Resolution     "
    click_on "Resolution     "
    expect "Resolution: Keep original" "Keep original (no change)"
    key Left
    click_on "Video    "
    key Enter
    key C-u
    type_text "$WORK/clip.mp4"
    key Enter
    wait_audio_check "Resolution: back to the short clip"
}

# Merge Library: a small library (2 videos at the top, 1 in a subfolder, a WebVTT file), typed path, scan, audio check of all
# videos, fields by mode, a real merge
merge_tab_tests() {
    mkdir -p "$WORK/Lib/Sub"
    ffmpeg -v error -y -f lavfi -i testsrc2=s=640x360:r=30:d=2 -f lavfi -i sine=f=440:d=2 -ac 2 -c:v libx264 -c:a aac "$WORK/Lib/1. a.mp4"
    ffmpeg -v error -y -f lavfi -i testsrc2=s=640x360:r=30:d=2 -f lavfi -i sine=f=550:d=2 -ac 2 -c:v libx264 -c:a aac "$WORK/Lib/2. b.mp4"
    printf 'WEBVTT\n\n00:00:00.500 --> 00:00:01.500\nHello\n' > "$WORK/Lib/2. b.vtt"
    ffmpeg -v error -y -f lavfi -i testsrc2=s=640x360:r=30:d=2 -f lavfi -i sine=f=660:d=2 -ac 2 -c:v libx264 -c:a aac "$WORK/Lib/Sub/1. c.mp4"
    key 4
    expect "key 4: Merge Library tab with its form" "Library        (Enter: type a folder, b: browse)"
    click_on "Library        "
    key Enter
    type_text "$WORK/Lib"
    key Enter
    expect "library read: 3 videos" "Found 3 videos, 0:00:06 in total, in this order:" 20
    expect "video list in human order" "   3. Sub/1. c.mp4  (0:00:02)"
    expect "Output files asked (2 top-level groups)" "One file for the whole library"
    expect "Subtitles asked" "Both (recommended)"
    expect "subtitles found" "Subtitles found: 'und' in 1 of 3 videos"
    wait_gone "Start is possible" 60
    expect "left/right check of all videos" "Left and right are the same in 3 videos"
    expect "Use mono? asked" "Use mono?"
    click_on "Merge mode     "
    click_on "Merge mode     "
    expect "merge mode: Speed up shows the ratio" "2x (default)"
    click_on "Merge mode     "
    expect "merge mode: Target size shows the size field" "Target size MB 180 (each output file)"
    expect_not "target size: no Audio list" "Audio          "
    click_on "Merge mode     "
    expect "merge mode: Lossless note" "Lossless: every frame bit-identical"
    click_on "Merge mode     "
    expect "merge mode: back to Reduce quality" "Reduce quality (at the chosen quality, CRF)"
    click_on "$START_BUTTON"
    expect "merge: done" "DONE: the merge is finished" 120
    if [ "$(ffprobe -v error -show_chapters -of csv=p=0 "$WORK/Lib.mp4" | wc -l)" = "3" ] && [ -f "$WORK/Lib.vtt" ]; then
        pass "merge: Lib.mp4 with 3 chapters and Lib.vtt"
    else
        fail "merge: Lib.mp4 with 3 chapters and Lib.vtt"
    fi
    key 1
}

# A small window: the form scrolls; a click must still hit the field that is shown there
small_window_tests() {
    tmux resize-window -t "$SESSION" -x 110 -y 22
    sleep 0.5
    local i
    for i in 1 2 3 4 5 6 7 8 9 10 11 12; do wheel_on "Codec    " down; done
    expect "small window: Start is shown" "$START_BUTTON"
    click_on "Video quality"
    expect_selected "small window: click selects the field under the mouse" "Video quality"
    click_on "Video quality"
    expect "small window: second click changes it" "Normal (CRF 32)"
}

quit_tests() {
    key q
    sleep 0.5
    local flag
    flag="$(tmux display -p -t "$SESSION" '#{mouse_any_flag}')"
    if [ "$flag" = 0 ]; then pass "after quit the terminal reports no mouse events"; else fail "after quit the mouse reporting is still on"; fi
}

# An NVIDIA GPU with a driver older than 610, played by a small script in place of the backend (HEVC_CORE): the warning sign
# next to "settings", the FFmpeg row, its question, 8.1 and back. In a small terminal (80 x 24), where the row must still fit.
# The real download is tested in core_test.sh.
old_driver_tests() {
    local core="$WORK/old-driver-core.sh"
    cat > "$core" <<'SH'
#!/usr/bin/env bash
chosen="$HOME/ffmpeg-8.1-chosen"
case "$1" in
    gpu-detect)
        if [ -e "$chosen" ]; then
            printf 'ffmpeg_use=8.1\ngpu_kind=nvenc\ngpu_name=Test GPU\ngpu_hevc=yes\ngpu_av1=no\n'
        else
            printf 'gpu_note=NVIDIA GPU found, but its driver is too old\ngpu_kind=\ngpu_hevc=no\ngpu_av1=no\n'
        fi ;;
    ffmpeg-use)
        echo "note=ffmpeg-use $2 was called"
        if [ "$2" = 8.1 ]; then : > "$chosen"; else rm -f "$chosen"; fi ;;
esac
SH
    chmod +x "$core"
    start_app 80 24 "HEVC_CORE=$(printf '%q' "$core")"
    expect "old driver: warning sign next to settings" "Settings ⚠"
    expect "old driver: the reason beside the form" "driver is too old for FFmpeg"
    expect "80 columns: all tabs fit" "4 Merge Library"
    click_on "4 Merge Library"
    expect "80 columns: click the last tab" "╭ Merge Library "
    click_on "2 Reduce with Speed Up"
    expect "80 columns: click tab 2" "╭ Reduce with Speed Up "
    key 1
    key s
    expect "80 columns: short header" "HEVC Transcoder  Output: .mp4"
    expect "old driver: FFmpeg row" "FFmpeg     < 9.1 > ⚠ GPU needs 8.1"
    key Up
    key Right
    expect "FFmpeg row: question" "Download FFmpeg 8.1"
    expect "FFmpeg row: whole question fits" "use the GPU now?"
    key n
    expect_not "n: FFmpeg is not changed" "ffmpeg-use 8.1 was called"
    key s
    click_on "FFmpeg     "
    click_on "FFmpeg     "
    expect "mouse: second click asks too" "Download FFmpeg 8.1"
    key y
    expect "y: ffmpeg-use 8.1 runs, then the GPU is found" "GPU: Test GPU (NVENC: HEVC yes, AV1 no)."
    expect_not "FFmpeg 8.1: no warning sign" "⚠"
    key s
    expect "FFmpeg 8.1: the row stays, to go back" "FFmpeg     < 8.1 > for old drivers"
    key Up
    key Enter
    expect "back to 9.1: question" "Use FFmpeg 9.1 again"
    key y
    expect "back to 9.1: warning sign again" "Settings ⚠"
    key q
    tmux kill-session -t "$SESSION" 2>/dev/null
}

# Two GPUs, played by a small script: the first encodes only HEVC, so AV1 goes to the second one
second_gpu_tests() {
    local core="$WORK/two-gpus-core.sh"
    cat > "$core" <<'SH'
#!/usr/bin/env bash
[ "$1" = gpu-detect ] && printf 'gpu_kind=nvenc\ngpu_name=First GPU\ngpu_hevc=yes\ngpu_av1=no\ngpu_second_kind=qsv\ngpu_second_name=Second GPU\n'
SH
    chmod +x "$core"
    start_app 130 40 "HEVC_CORE=$(printf '%q' "$core")"
    expect "two GPUs: HEVC on the first" "GPU: First GPU (hevc_nvenc"
    click_on "Codec    "
    click_on "Codec    "
    expect "two GPUs: AV1 on the second" "GPU: Second GPU (av1_qsv"
    click_on "Codec    "
    key q
    tmux kill-session -t "$SESSION" 2>/dev/null
}

# An encode survives a closed terminal (tmux kill-session sends the same hangup as a dropped SSH connection); started again,
# the app follows it (re-attach), and shows an encode that ended while it was closed
JOBS_FOLDER="$WORK/home/.local/state/hevc-transcoder/jobs"
encode_running() { pgrep -f "hevc-core.sh encode .*long.mp4" >/dev/null; }

start_long_encode() {
    key 1
    # a click on the Video field selects it; if it was selected already, the click opens the browser, which Esc closes
    click_on "Video    "
    wait_for "Open / choose" 1 && key Escape
    key Enter
    type_text "$WORK/long.mp4"
    key Enter
    expect "$1: video read" "h264 1280x720"
    wait_gone "Start is possible" 120
    click_on "$START_BUTTON"
    expect "$1: encoding" "■ Cancel encode" 10
}

reattach_tests() {
    tmux kill-session -t "$SESSION" 2>/dev/null
    start_app 130 40
    start_long_encode "re-attach"
    tmux kill-session -t "$SESSION"
    sleep 1
    if encode_running; then pass "closed terminal: the encode still runs"; else fail "closed terminal: the encode still runs"; fi
    start_app 130 40
    expect "started again: re-attached to the running encode" "Re-attached: this encode started earlier and still runs" 10
    expect "re-attached: progress" "fps, speed" 20
    key Escape
    key y
    expect "re-attached: cancel works" "Cancelled" 20
    sleep 0.5
    if encode_running; then fail "re-attached cancel: backend stopped"; else pass "re-attached cancel: backend stopped"; fi
    if [ -z "$(ls -A "$JOBS_FOLDER" 2>/dev/null)" ]; then pass "re-attached cancel: job folder deleted"; else fail "re-attached cancel: job folder deleted"; fi

    start_long_encode "ended while closed"
    tmux kill-session -t "$SESSION"
    local tries=0
    while encode_running && [ "$tries" -lt 3000 ]; do sleep 0.1; tries=$((tries + 1)); done
    start_app 130 40
    expect "ended while closed: shown at the next start" "This encode ended while the app was closed" 10
    expect "ended while closed: its result" "DONE: output file name is" 10
    sleep 0.5
    if [ -z "$(ls -A "$JOBS_FOLDER" 2>/dev/null)" ]; then pass "ended while closed: job folder deleted"; else fail "ended while closed: job folder deleted"; fi
    key q
}

command -v tmux >/dev/null || { echo "tmux is needed"; exit 2; }
[ -x "$APP" ] || { echo "build the app first: cd linux/tui && cargo build --release"; exit 2; }
make_test_videos
start_app 130 40
keyboard_tests
gpu_ui_tests
mouse_tests
tab_tests
merge_tab_tests
small_window_tests
quit_tests
tmux kill-session -t "$SESSION" 2>/dev/null
old_driver_tests
second_gpu_tests
reattach_tests
tmux kill-session -t "$SESSION" 2>/dev/null
echo "failures: $FAILURES"
[ "$FAILURES" -eq 0 ]
