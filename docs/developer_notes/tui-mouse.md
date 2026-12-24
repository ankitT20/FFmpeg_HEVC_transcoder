# TUI mouse support

The Linux TUI (`linux/tui`) takes mouse clicks and the wheel as well as keys. Every mouse action does the same thing as a key, so the keys and the mouse can never do different things.

## How it works

```mermaid
flowchart LR
    A[main.rs: EnableMouseCapture at start] --> B[event::read]
    B -->|Event::Key| K[App::on_key]
    B -->|Event::Mouse| M[App::on_mouse]
    D[ui::draw] -->|stores the areas of each part| S[(App.screen: ScreenAreas)]
    S --> M
    M -->|same actions as keys| K2[on_form_key / on_popup_key / change_choice / start]
```

- `ui::draw` stores where it drew the tabs, the form rows, the log and the popup in `App.screen` (a `Cell<ScreenAreas>`, because drawing only gets `&App`).
- A click is matched against the areas of the **last drawn** frame, which is the screen the user sees.
- The form and the browser lists scroll. `ScreenAreas` keeps the first shown entry (`form_offset`, `popup_offset`). The next frame starts from it, so a click does not make the list jump.
- `ui::tab_at` uses the same widths as ratatui's `Tabs`: one space on both sides of a title and a 1-column divider.

## What each mouse action does

| Where | Left click | Right click | Wheel |
|---|---|---|---|
| Tab bar | switch to that tab | same | - |
| Form, field not selected | select it | select it | move the selected field up / down |
| Form, selected choice field | next choice | previous choice | move the selected field |
| Form, selected Video / Output folder | open the file browser | same | move the selected field |
| Form, selected CRF value | type the value | same | move the selected field |
| Start / Cancel button, every other button (top and bottom row, popups) | presses its key (one click) | same | - |
| Log | - | - | scroll (3 lines) |
| File browser | select an entry; click the selected one: open the folder / choose; outside: close | same | move 3 entries |
| Settings | select a row; click the selected one: change it; outside: close | same | - |
| Help | close | close | - |
| Yes/no question | its Yes / No buttons answer; beside them nothing, so a stray click cannot cancel an encode | same | nothing |

A click while you type in a text field keeps the typed text, like Enter.

While an encode runs, the Video, Output folder and CRF value fields cannot be changed, by key (Enter, b) or by click. The choice fields were already locked (`change_choice`). Mouse actions on a selected field go through `on_form_key`, so the keys and the mouse share this lock.

## Terminal state

| When | What happens |
|---|---|
| Start | `EnableMouseCapture`: the terminal sends mouse reports to the app |
| Normal exit | `DisableMouseCapture`, then `ratatui::restore()` |
| Panic | ratatui's panic hook restores the terminal, then the app's hook turns the mouse reports off |
| Selecting text | while the app runs, hold Shift while dragging (Option on macOS) |

## Tests

`linux/tests/tui_test.sh` (40 checks) runs the app in tmux. It sends keys with `send-keys` and mouse events as SGR sequences with `send-keys -l`, then reads the screen with `capture-pane`. It finds places by their text, not fixed rows and columns, so layout changes don't break it. Run it with `bash linux/tests/tui_test.sh [work folder]` after `cargo build --release`. The app gets its own HOME there, so the user's settings are not touched.

Two lessons from writing it:
- The left/right check text in the Video panel wraps. Wait for a short part of it ("Start is possible") to disappear, not the whole sentence.
- "Start" also appears in that text, so the test finds the Start button by the 15 spaces of the empty label before it.

Results on instabox (Debian 13, FFmpeg n9.1): `tui_test.sh` 40/40 twice in a row, `core_test.sh` 52/52, clippy 0 warnings.

Manual checks done before the script:

| Test | Result |
|---|---|
| Click tabs 1, 3, 5 (also the first column) | pass |
| Codec: click selects, second click AV1, right click HEVC; Audio next / previous | pass |
| Wheel over the form moves the selected field; over the log scrolls | pass |
| Browser: open a folder, ".." with one click (already selected), choose a video, click outside closes | pass |
| Start with one click, encode finished | pass |
| Settings: theme and borders by click, click outside closes; help closes on click | pass |
| Yes/no question stays open after clicks and the wheel; n continues, y cancels | pass |
| 110x22 window: form scrolled by the wheel, a click hits the right field, the list does not jump | pass |
| Mouse reporting off after quit (tmux mouse_any_flag 1 -> 0) | pass |

Clippy is clean. `cargo fmt` was not run, as before: the code keeps its own long-line style.
