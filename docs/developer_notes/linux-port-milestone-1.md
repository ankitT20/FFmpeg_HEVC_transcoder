# Linux port, milestone 1: bash backend + Rust TUI + installer

(History. The later work, all tabs, GPU and encodes that survive a closed terminal, is in linux-full-app.md.)

Milestone 1 brings the **Reduce quality** tab to Linux, on the CPU (libx265 for HEVC, libsvtav1 for AV1).
The other tabs (WhatsApp 180 MB, Speed up, All in one, Merge library) and the GPU paths come in later milestones.

## Files

| File | What it is |
|---|---|
| `linux/core/hevc-core.sh` | Backend. Builds and runs every ffmpeg command, never asks questions. Also usable alone (`hevc-core.sh --help`). |
| `linux/tui/` | Rust crate `hevc-transcoder` (ratatui 0.30 + crossterm, libc for SIGTERM). Only screens and questions. |
| `linux/tests/core_test.sh` | 38 checks: dry-run commands compared with the Windows commands, real encodes, cancel, failure. |
| `linux/install.sh` | `curl ... \| bash` installer into `~/.local`, no sudo. |
| `.github/workflows/linux-release.yml` | On a `v*` tag: static musl binaries (x86_64, aarch64) + sha256 uploaded to the release. |
| `.gitattributes` | `linux/**` and `.github/**` keep LF line ends, also in a Windows clone. |

## How the parts talk

```mermaid
flowchart LR
    U[User keys] --> T[hevc-transcoder TUI]
    T -- "argv: encode --codec hevc --quality good ... -- video" --> C[hevc-core.sh]
    C -- "argv array" --> F[ffmpeg 9.1]
    F -- "-progress pipe:1" --> C
    C -- "stdout: key=value lines" --> T
    F -- "stderr: messages" --> T
    T -- "Esc + y: SIGTERM" --> C
    C -- "SIGTERM, then delete the unfinished output" --> F
```

- The TUI starts the core with an argument list, never a command string, so file names with spaces, quotes, `$` or a leading `-` are safe (tested with `-[x] $y 'q' name.mp4`).
- stdout of the core is the protocol (`output=`, `command=`, `duration_us=`, `out_time_us=`, `speed=`, `result=done|failed|cancelled`, `size_bytes=` ...). stderr (ffmpeg's messages) goes to the log panel, wrapped, no horizontal scroll.
- Exit codes of the core: 0 done, 1 ffmpeg failed, 2 wrong options / video not found, 130 cancelled.

## Start button flow

```mermaid
flowchart TD
    S[Start] --> V{Video chosen and CRF valid?}
    V -- no --> L[Message in the log]
    V -- yes --> Q{Lossless?}
    Q -- no --> E[encode]
    Q -- yes --> X[estimate-lossless: 3 x 5 s samples, no file written]
    X --> B{output >= input?}
    B -- no --> E
    B -- yes --> P["Popup: Continue anyway? (y/N)"]
    P -- y --> E
    P -- other key --> N[Nothing]
    E --> R{result}
    R --> D[DONE: output file name ...]
    R --> C[Cancelled: output deleted]
    R --> F[Failed: exit code]
```

## The form (same lists and defaults as Windows)

| Field | Shown when | Choices |
|---|---|---|
| Video | always | type a path (Enter) or browse (b) |
| Output folder | always | empty = folder of the video |
| Codec | always | HEVC (x265), AV1 (SVT-AV1, CPU) |
| Video quality | always | HEVC: Good 28, Normal 32, Low 35, Lossless, Custom CRF 1-51. AV1: Good 35, Normal 45, Low 55, Custom 1-63 (no lossless) |
| CRF value | Custom CRF | whole number, checked before start |
| Preset | always | Medium, Slow (AV1: preset 6 / 4) |
| HDR | HDR video and not lossless | Keep (10-bit), tone map to SDR (8-bit) |
| FPS | always | Original, 60, 30, 24, VFR, VFR cap 60/30/24. Lossless: Original, Max 60/30/24 |
| VFR type | a VFR choice | Movie, Screen recording |
| Audio | the video has audio | Untouched, AAC up to 320k (default), AAC 128k, Without audio |

Settings (theme, borders, codec, preset, FPS, VFR type, audio, output folder) are saved in `~/.config/hevc-transcoder/settings.txt` (or `$XDG_CONFIG_HOME`). Unknown or broken lines are ignored.

## Themes and borders

- Light and dark use the colours of the Windows window (`HEVCTranscoderGUI.template.ps1` theme table).
- Borders: Auto (Unicode when `LC_ALL` / `LC_CTYPE` / `LANG` says UTF-8, else ASCII), Unicode, ASCII. In ASCII mode the progress bar is drawn as `####----` because ratatui's Gauge draws Unicode blocks.

## Finding the core

`$HEVC_CORE`, else `hevc-core.sh` next to the binary (installed layout), else `../../../core/hevc-core.sh` from the binary (a `cargo build` in the repo), else `hevc-core.sh` in PATH.

## Installer

```mermaid
flowchart TD
    A[install.sh] --> B{Linux x86_64 / aarch64, curl tar xz sha256sum awk?}
    B -- no --> Z[Error, nothing installed]
    B -- yes --> F1{~/.local/share/hevc-transcoder/ffmpeg usable?}
    F1 -- yes --> APP
    F1 -- no --> F2{ffmpeg in PATH usable?}
    F2 -- yes --> APP
    F2 -- no --> F3[Download BtbN n9.1 gpl static + checksums.sha256, check, test, replace]
    F3 --> APP{Run from a git clone?}
    APP -- yes --> G[cargo build from the clone]
    APP -- no --> H[Download release tar.gz + .sha256, check]
    G --> I[~/.local/bin: hevc-transcoder, hevc-core.sh]
    H --> I
    I --> J{/dev/tty and no HEVC_NO_START?}
    J -- yes --> K[exec hevc-transcoder with /dev/tty]
    J -- no --> M[Print how to start]
```

"Usable" ffmpeg = version 9.1 or newer (`n9.1` or `9.1.x`; git builds `N-...` are not trusted) with the libx265 and libsvtav1 encoders and the zscale filter.

Points that are easy to break:

- The whole installer is inside `main`, called on the last line, so a half-downloaded `curl | bash` script never runs.
- `set -o pipefail` + `ffmpeg ... | grep -q` fails: grep stops reading, ffmpeg gets SIGPIPE. The ffmpeg output is read into a variable first.
- `work` (the download folder) is global, because the EXIT trap runs after `main` has returned.
- The app is started with `< /dev/tty > /dev/tty`, because with `curl | bash` stdin is the pipe.
- From a clone, rustup without a default toolchain makes `cargo` fail ("rustup could not choose a version of cargo"). The installer then runs `rustup toolchain install stable --profile minimal` + `rustup default stable`, and checks `cargo --version` (not rustup's exit code) before building.

## Tests (instabox, Debian 13 x86_64, FFmpeg n9.1 BtbN)

| Test | Result |
|---|---|
| `core_test.sh` (dry-run vs Windows commands, real HEVC / AV1 HDR keep / tone map / lossless framemd5 / estimate / cancel / failure) | 38 PASS, 0 FAIL |
| TUI in tmux: HDR10 video, HDR field shown, encode, progress 100%, DONE line | OK |
| TUI: 60 s video, progress + fps + speed + time left, Esc + y cancel, output deleted | OK |
| TUI: Custom CRF 99 refused ("1 to 51") | OK |
| TUI: lossless, estimate 2.1 MB vs input 0.5 MB, popup, y, lossless encode (2.1 MB, hevc + aac) | OK |
| TUI: ASCII borders with `LANG=C`, light theme, settings file saved and loaded | OK |
| TUI: file browser, tabs 2-5 show "later milestone", q quits | OK |
| `cargo build --release`: 0 warnings; musl static x86_64 build: static-pie, 894 KB | OK |
| install.sh from a clone, fresh HOME: BtbN download + checksum, build, install, core uses the installed ffmpeg | OK |
| install.sh second run: "installed before", no new download | OK |
| install.sh as `cat install.sh \| bash` with no release yet: clear error, exit 1, download folder removed | OK |
| install.sh in a terminal (tmux): TUI starts | OK |
| install.sh from a clone, rustup with no default toolchain: installs stable (minimal), builds, installs | OK |
| install.sh on an aarch64 server (user's run): BtbN linuxarm64 FFmpeg downloaded, checksum and feature check OK | OK |

Not tested yet: the release workflow (runs only when a `v*` tag is pushed), the aarch64 build, the `curl | bash` download of a real release.

## Not done in milestone 1 (known limits)

- If the SSH connection drops, the encode stops (the core and ffmpeg are in the terminal's process group and get SIGHUP). Surviving a drop needs the core to write its progress to a file instead of the TUI pipe, plus a way to attach again; planned for a later milestone.
- GPU paths (NVENC, VAAPI, QSV, AMF), the other tabs, subtitles.
- No uninstall command: remove `~/.local/bin/hevc-transcoder`, `~/.local/bin/hevc-core.sh`, `~/.local/share/hevc-transcoder`, `~/.config/hevc-transcoder`.
