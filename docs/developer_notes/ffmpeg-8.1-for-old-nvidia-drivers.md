# Linux: FFmpeg 8.1 for NVIDIA drivers older than 610

FFmpeg 9.1 (BtbN build) needs NVENC API 13.1, which NVIDIA drivers have from 610 on. With an older driver (Google Colab: 580)
NVENC does not start and the app encodes on the CPU. FFmpeg 8.1 needs only API 13.0 and works there. The user can change to it
in Settings; the app never does it by itself. It is meant for the time until the drivers are updated.

```mermaid
flowchart TD
    D[gpu-detect: NVENC test encode] -->|"error: Required 13.1 Found 13.0"| N[gpu_note]
    N --> W["warning sign next to settings, FFmpeg row in Settings"]
    W -->|user: change, then y| U81[ffmpeg-use 8.1: download, checksum, run once, move to its folder]
    U81 --> D2[gpu-detect again: NVENC works, no warning sign]
    D2 -->|user: change back, then y| U91[ffmpeg-use 9.1: delete the 8.1 folder]
    U91 --> D
```

## Which FFmpeg is used

| Order | FFmpeg | When |
|---|---|---|
| 1 | `$HEVC_FFMPEG_DIR` | set by the user; then `ffmpeg-use` refuses, because it would change nothing |
| 2 | `~/.local/share/hevc-transcoder/ffmpeg-8.1/bin` | the folder exists only after `ffmpeg-use 8.1`; no other setting is stored |
| 3 | `~/.local/share/hevc-transcoder/ffmpeg/bin` | FFmpeg 9.1 from `install.sh` |
| 4 | `PATH` | |

The choice counts for every encode (also on the CPU, also without the window). `install.sh` does not touch it.

## Details

- The driver is judged by ffmpeg's own error text (`required nvenc API version`), not by a driver number, so it also fits
  later FFmpeg versions and PCs without `nvidia-smi`.
- A failed or damaged download changes nothing: it goes into `download.XXXXXX`, which is always deleted, and is moved to its
  place only after the checksum and a first start.
- The version cannot be changed while an encode, a check or a library scan of this window runs.
- **Merge library:** FFmpeg 8.1 drops the chroma position from the headers when it scales a video, 9.1 keeps it. Parts with and
  without scaling then had different headers and the merge stopped. The header repair (stream copy, no new encode) now also sets
  `chroma_sample_loc_type` (HEVC) and `chroma_sample_position` (AV1).

## Known limits

| Limit | When to upgrade |
|---|---|
| 8.1 comes from BtbN's "latest" release | when 8.1 is no longer in it: use a month-end build (kept for two years) |
| Encodes of a second copy of the app are not seen when the version changes | if it is ever a problem: check the job folders |
| No hint to go back to 9.1 after a driver update | the row stays in Settings while 8.1 is used |

## Tests

| What | Where | Result |
|---|---|---|
| `core_test.sh` with FFmpeg 9.1 and with 8.1 (real download, failed download, wrong checksum, there and back) | instabox | 111 / 111 each |
| `merge_test.sh` with FFmpeg 9.1 and with 8.1 | instabox | 70 / 70 each |
| `tui_test.sh` (warning sign, row, question, y / n, mouse, back; 80 x 24) | instabox, the old driver played by a script | 115 / 115 |
| `gpu_test.sh` with the FFmpeg 8.1 of `ffmpeg-use` | Colab Tesla T4, driver 580.82.07 | 32 / 32 |
| The app itself: warning, change to 8.1 (10 s), encode with hevc_nvenc, back to 9.1 | Colab Tesla T4, driver 580.82.07 | works |

The FFmpeg 8.1 build is `n8.1.4-43` of 2026-12-22. The 8.1 builds for arm64 were not run.
