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
    wait_for "Enter: open / choose" 1 || click_on "Video    "
    expect "$1" "Enter: open / choose"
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

# The Start button of the form (the 15-column label space before it; "Start" alone is also in other texts)
START_BUTTON="               Start "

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

start_app() {
    tmux new-session -d -s "$SESSION" -x "$1" -y "$2" bash --norc
    # its own HOME: the settings file of the user is not read or changed
    key "HOME=$WORK/home XDG_CONFIG_HOME=$WORK/home/.config XDG_STATE_HOME=$WORK/home/.local/state $(printf '%q' "$APP")" Enter
    expect "app starts" "HEVC Transcoder" 10
}

keyboard_tests() {
    key '?'
    expect "key ?: help" "Help (any key: close)"
    expect "help names the mouse" "selecting text in the terminal: hold Shift"
    key x
    expect_not "any key closes the help" "Help (any key: close)"
    key s
    expect "key s: settings" "Settings (Left/Right: change"
    key Escape
    expect_not "Esc closes the settings" "Settings (Left/Right: change"
    key 3
    expect "key 3: Speed up tab" "╭ Speed up "
    key 1
    expect "key 1: Reduce quality tab" "╭ Reduce quality "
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
    click_on "3 Speed up"
    expect "click tab 3" "╭ Speed up "
    click_on "5 Merge library"
    expect "click tab 5" "╭ Merge library "
    click_on "1 Reduce quality"
    expect "click tab 1" "╭ Reduce quality "

    click_on "Codec    "
    expect_selected "click selects Codec" "Codec    "
    click_on "Codec    "
    expect "second click: next choice (AV1)" "AV1 (SVT-AV1"
    click_on "Codec    " 2
    expect "right click: previous choice (HEVC)" "< > HEVC (x265)"
    wheel_on "Codec    " down
    expect_selected "wheel down: next field" "Video quality"
    wheel_on "Codec    " up
    expect_selected "wheel up: previous field" "Codec    "

    open_browser_by_click "click the selected Video field: browser"
    click_at 1 1
    expect_not "click outside: browser closed" "Enter: open / choose"
    click_on "Video    "
    expect "browser again" "Enter: open / choose"
    click_on "long.mp4"
    click_on "long.mp4"
    expect "click the selected entry: video chosen" "h264 1280x720"
    wait_audio_check "left/right check of long.mp4"

    click_on "$START_BUTTON"
    expect "one click on Start: encoding" "Encoding..." 10
    click_on "Video    "
    click_on "Video    "
    expect_not "while encoding: no browser" "Enter: open / choose"
    wheel_on "Log (PgUp" up
    key Escape
    expect "Esc: cancel question" "Cancel the encode?"
    click_on "Cancel the encode?"
    click_at 1 1
    wheel_on "Cancel the encode?" down
    expect "question stays after clicks and the wheel" "Cancel the encode?"
    key n
    expect "n: still encoding" "Encoding..."
    key Escape
    key y
    expect "Esc + y: cancelled" "Cancelled" 10

    key s
    click_on "Theme   "
    expect "click the selected settings row: theme changes" "theme (Light)"
    click_at 1 1
    expect_not "click outside: settings closed" "Settings (Left/Right: change"
    key t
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

# Tabs 2-4 with the short clip (3 s, the same sine left and right): WhatsApp 180 MB, Speed up, All in one
tab_tests() {
    key 2
    expect "key 2: WhatsApp tab" "╭ WhatsApp 180 MB "
    expect_not "WhatsApp: no Video quality field" "Video quality"
    expect_not "WhatsApp: no Audio list" "Audio          "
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

    key 3
    expect "key 3: Speed up tab with the form" "╭ Speed up "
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
    expect "Reduce quality: Lossless chosen" "< > Lossless"
    key 3
    expect "Speed up: Lossless of Reduce quality counts as Good" "Good (Recommended, CRF 28)"
    key 1
    expect "Reduce quality keeps Lossless" "Lossless"
    key Left
    key Left
    key Left
    expect "Reduce quality: back to Good" "< > Good (Recommended, CRF 28)"

    key 4
    expect "key 4: All in one tab" "╭ All in one "
    expect "All in one: 2-pass audio note" "If the 2-pass to 180MB is needed"
    click_on "$START_BUTTON"
    expect "All in one: small speed-up is the output" "already under 180MB" 60
    expect "All in one: done" "DONE: output file name" 60
    if [ -z "$(find "$WORK" -maxdepth 1 -name 'temp*.mp4')" ]; then pass "All in one: temp file gone"; else fail "All in one: temp file left"; fi
    key 1
}

# Merge library: a small library (2 videos at the top, 1 in a subfolder, a WebVTT file), typed path, scan, audio check of all
# videos, fields by mode, a real merge
merge_tab_tests() {
    mkdir -p "$WORK/Lib/Sub"
    ffmpeg -v error -y -f lavfi -i testsrc2=s=640x360:r=30:d=2 -f lavfi -i sine=f=440:d=2 -ac 2 -c:v libx264 -c:a aac "$WORK/Lib/1. a.mp4"
    ffmpeg -v error -y -f lavfi -i testsrc2=s=640x360:r=30:d=2 -f lavfi -i sine=f=550:d=2 -ac 2 -c:v libx264 -c:a aac "$WORK/Lib/2. b.mp4"
    printf 'WEBVTT\n\n00:00:00.500 --> 00:00:01.500\nHello\n' > "$WORK/Lib/2. b.vtt"
    ffmpeg -v error -y -f lavfi -i testsrc2=s=640x360:r=30:d=2 -f lavfi -i sine=f=660:d=2 -ac 2 -c:v libx264 -c:a aac "$WORK/Lib/Sub/1. c.mp4"
    key 5
    expect "key 5: Merge library tab with its form" "Library        (Enter: type a folder, b: browse)"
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
    expect "small window: form scrolled to Start" "$START_BUTTON"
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

# An encode survives a closed terminal (tmux kill-session sends the same hangup as a dropped SSH connection); started again,
# the app follows it (re-attach), and shows an encode that ended while it was closed
JOBS_FOLDER="$WORK/home/.local/state/hevc-transcoder/jobs"
encode_running() { pgrep -f "hevc-core.sh encode .*long.mp4" >/dev/null; }

start_long_encode() {
    key 1
    # a click on the Video field selects it; if it was selected already, the click opens the browser, which Esc closes
    click_on "Video    "
    wait_for "Enter: open / choose" 1 && key Escape
    key Enter
    type_text "$WORK/long.mp4"
    key Enter
    expect "$1: video read" "h264 1280x720"
    wait_gone "Start is possible" 120
    click_on "$START_BUTTON"
    expect "$1: encoding" "Encoding..." 10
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
reattach_tests
tmux kill-session -t "$SESSION" 2>/dev/null
echo "failures: $FAILURES"
[ "$FAILURES" -eq 0 ]
