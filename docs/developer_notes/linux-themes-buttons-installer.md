# Linux: themes, buttons and installer output

## Themes

13 themes in `linux/tui/src/theme.rs` (`THEMES`): Dark and Light (colours of the Windows window) and 11 made from the theme files of
[btop](https://github.com/aristocratos/btop) (Apache License 2.0, `linux/tui/LICENSE-btop.txt`, also in the release archive).

| Key / setting | What it does |
|---|---|
| `t` or the Theme button | next theme |
| Settings, Theme, Left / Right | previous / next theme |
| `theme=<name>` in `settings.txt` | saved by name, any case; an unknown name gives Dark |

How a btop theme becomes one of the app:

| Colour | From |
|---|---|
| background, foreground, accent, label, progress, error | btop values (`main_bg`, `main_fg`, box and graph colours) |
| surface, muted, border (and selected, where btop's is too weak) | mixed from background and foreground |
| text colours with too little contrast | mixed with the foreground until: text 7:1, muted 4.6:1, labels 3.8:1, errors 3.5:1 |

A new theme is one more `Theme { name, ... }` entry in `THEMES` (and its number in the array type). The colours are 24-bit, as before.

## Buttons

```mermaid
flowchart LR
    D[ui::draw_buttons] -->|"place + key"| B[(App.buttons)]
    M[mouse click] --> Q{on a button?}
    B --> Q
    Q -->|yes| K[App::on_key with the key of the button]
    Q -->|no| F[tab, field, list as before]
```

- A button is only a key with a place on the screen, so the mouse and the keyboard cannot do different things.
- The top row has the buttons that work on every tab; the bottom row has the keys that work now (it changes while typing and encoding).
- An open popup has its own buttons, and only those can be clicked.
- Start is below the fields and always visible, also when the fields scroll. During an encode it is the Cancel button.
- Buttons that do not fit in a small window are left out; their keys still work.

## Installer output

`linux/install.sh` shows two steps (FFmpeg, App), a progress bar for the big downloads, and a summary.

- Before, the small checksum file was downloaded with a progress bar too. Its size is not known to curl, so curl drew a moving `-=O=-` line
  under the finished 100% bar. Now it is downloaded without a bar (errors are still shown).
- Colours only in a terminal and without `NO_COLOR`; ✓ ⚠ ↓ only with a UTF-8 locale, else OK, !, >.

## Tests

| What | Result |
|---|---|
| `tui_test.sh` (new: theme cycle, buttons by click, two GPUs) | 124 / 124 |
| `core_test.sh` (new: GPU choice per codec) | 115 / 115 |
| `merge_test.sh` | 70 / 70 |
| Installer: first install, second run, output into a file, ASCII locale, no cargo | works |
| Colab Tesla T4: install, FFmpeg 8.1, encode with hevc_nvenc, back to 9.1 | works |
