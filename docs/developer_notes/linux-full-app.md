# Linux: the full app (all tabs, Merge library, GPU, encodes that survive a closed terminal)

The Linux version has the same five tabs as the Windows window. Every ffmpeg command is built by the bash backend
`linux/core/hevc-core.sh`; the Rust TUI (`linux/tui`) only asks the questions and shows what the backend prints.

## Overview

```mermaid
flowchart LR
    U[User: keys / mouse] --> T[TUI app.rs]
    T -->|start_detached: setsid, output to files| J[(job folder\n~/.local/state/hevc-transcoder/jobs/...)]
    J -->|follow: reads the files every 0.1 s| T
    T -->|short jobs: pipes| C2[probe / check-audio / merge-scan / gpu-detect / estimate]
    J --- C[hevc-core.sh encode / merge]
    C --> F[ffmpeg: GPU first, CPU fallback]
```

## Tabs and backend commands

| Tab | Backend | Video encoder | Notes |
|---|---|---|---|
| 1 Reduce quality | `encode --mode reduce` | GPU or CPU; Lossless: CPU (libx265) | HEVC or AV1 |
| 2 WhatsApp 180 MB | `encode --mode whatsapp` | CPU only (2-pass) | video kbit/s = floor(1440000 / s) - audio; SVT-AV1 capped at 100000 |
| 3 Speed up | `encode --mode speedup --ratio N` | GPU or CPU | from 7x without audio |
| 4 All in one | `encode --mode allinone --ratio N` | step 1 GPU or CPU, step 2 CPU (2-pass) | step 2 only if the sped-up file is 180 MB or more |
| 5 Merge library | `merge-scan`, then `merge --mode reduce/speedup/target-size/lossless` | GPU or CPU per output file; target size and lossless: CPU | same rules as Merger.ps1 |

## Merge library

```mermaid
flowchart TD
    S[merge-scan: videos in human order, groups, subtitles, lossless problems] --> A[check-audio of all videos: mono?]
    A --> P[merge_plan per output file: size, fps, sample rate, bitrate, GPU or CPU]
    P --> Parts[parts: one encode per video, FLAC audio, -t exact length; kept for resume]
    Parts --> H{headers equal to part 1?}
    H -->|colour fields only| R[hevc_metadata / av1_metadata repair, no new encode]
    H -->|stale parts of an earlier run| Redo[made again, once]
    H -->|equal| Sub[subtitles: one merged WebVTT per label]
    R --> Sub
    Redo --> Parts
    Sub --> Ch[chapters FFMETADATA] --> Join[concat join, -movie_timescale 1000] --> Out[<library>.mp4 + .vtt]
```

| Rule | Linux | Windows |
|---|---|---|
| Non-UTF-8 subtitles | uchardet if installed, else windows-1252 (the log says which) | .NET detection |
| Language codes 2 -> 3 letters | table from iso-codes (iso_639-2.json) | CultureInfo |
| Parts folder cleanup | exact file names, then rmdir | same idea |
| Names with tab / line break | skipped with a note | allowed |

## GPU

`gpu-detect` runs a 0.1 s test encode (black video made in memory, nothing written) in the order NVENC, QSV, VAAPI and
prints `gpu_kind`, `gpu_name`, `gpu_hevc`, `gpu_av1`. The TUI runs it once at the start and passes `--gpu <kind>`.

| | NVENC | QSV | VAAPI |
|---|---|---|---|
| Decode | `-hwaccel cuda` | `-hwaccel qsv` | `-hwaccel vaapi` (`/dev/dri/renderD128`) |
| 8-bit / 10-bit | `scale_cuda=format=nv12/p010` | `vpp_qsv=format=nv12/p010` | `scale_vaapi=format=nv12/p010` |
| HDR -> SDR | CPU (`hwdownload` + zscale/tonemap), no CUDA tonemap in FFmpeg | `vpp_qsv=tonemap=1` | `tonemap_vaapi` |
| VFR cap | `hwdownload` + fps/mpdecimate on the CPU | same | same + `hwupload` |
| Quality (CRF + 1, user's rule) | `-rc vbr -cq N` (AV1 up to 63) | `-global_quality N` (max 51) | HEVC `-global_quality N`; AV1 CQP, qindex 4 x (CRF + 1) |
| Preset medium / slow | p4 / p7 | medium / veryslow | none |
| VFR output | `-bf 0` | `-bf 0` | `-bf 0` |

CPU only: Lossless, every 2-pass, video codecs other than H.264 / HEVC / MPEG-2 / VP9 / AV1, and "CPU only" in Settings.
A merge file uses the GPU only if every video of it can (same size, not rotated, square pixels, a codec the GPU decodes),
because parts from different encoders can have other headers.

Fallback: if the GPU encode exits with an error or writes no video frames, the output is deleted and the same encode runs
on the CPU. In a merge the whole file is then made on the CPU (`MERGE_GPU_FAILED`), and the time-left estimate counts
the part work again.

## Encodes that survive a closed terminal

```mermaid
sequenceDiagram
    participant App as TUI
    participant Dir as job folder
    participant Core as hevc-core.sh (own session)
    App->>Dir: arguments.txt, stdout.txt, stderr.txt
    App->>Core: spawn with setsid, output to the files
    App->>Dir: pid
    Core->>Dir: key=value lines, ffmpeg messages
    App->>Dir: follow (every 0.1 s)
    Note over App: terminal closes / SSH drops: the app ends, the encode goes on
    App->>Dir: next start: found_jobs()
    alt still running
        App->>Dir: follow again (re-attach), Esc cancels (SIGTERM to the pid)
    else ended meanwhile
        App->>Dir: replay its output: DONE / Failed
    end
    App->>Dir: delete the folder (exact file names, then rmdir)
```

- A job runs while there is no `exit_code` file and `/proc/<pid>/cmdline` still names hevc-core.sh (a pid used again by
  another program does not count).
- The size estimate, the left/right check, merge-scan and gpu-detect are short and still use pipes.

## Tested on a real GPU (Colab Tesla T4)

- **Driver:** the FFmpeg 9.1 build needs NVENC API 13.1 = NVIDIA driver 610 or newer. With driver 580, `gpu-detect` prints
  `gpu_note` (the app logs it) and everything runs on the CPU. FFmpeg 8.1 works with driver 580.
- **Frame check bug found and fixed:** with HDR light-level side data, `ffprobe -of csv` prints `120,`; the frame count is
  now cut at the comma (before, HDR keep on NVENC fell back to the CPU).
- **Quality (Big Buck Bunny 1080p, 10 s, VMAF):**

| Encoder | Size | VMAF |
|---|---|---|
| x265 CRF 28 (Good) | 3.16 MB | 86.0 |
| x265 CRF 32 (Normal) | 1.59 MB | 77.2 |
| NVENC p4 cq 29 (= CRF + 1, used now) | 8.53 MB | 92.1 |
| NVENC p4 cq 35 | 3.44 MB | 85.4 |
| NVENC p4 cq 39 | 1.99 MB | 78.0 |
| NVENC p7 cq 35 | 3.40 MB | 85.7 |

NVENC cq = CRF + 7 matches the x265 quality; CRF + 1 (the QSV rule from Windows) gives files about 2.7x larger.

## Known limits (shortcuts)

| Limit | When to upgrade |
|---|---|
| VAAPI uses `/dev/dri/renderD128` | PCs with two GPUs: add a device option |
| NVENC tone mapping runs on the CPU | libplacebo (Vulkan) could do it on the GPU |
| AV1 GPU quality numbers are not calibrated | compare sizes on an AV1 GPU (RTX 40, Arc, RX 7000) |
| NVENC uses CRF + 1 (QSV rule) | the T4 sweep says CRF + 7 gives the x265 quality; waits for the user's decision |
| One earlier job is picked up per app start | several jobs that ended while the app was closed |
| Two app copies follow the same job | the first that sees the end deletes the folder |

## Tests

| Script | Where | Result |
|---|---|---|
| `linux/tests/core_test.sh` | instabox (no GPU) | 99 / 99 (GPU commands by dry run, CPU fallback by a real encode) |
| `linux/tests/merge_test.sh` | instabox | 70 / 70 |
| `linux/tests/tui_test.sh` | instabox, tmux | 100 / 100 (incl. tmux kill-session during an encode, re-attach, cancel) |
| `linux/tests/gpu_test.sh` | Colab Tesla T4, driver 580, FFmpeg 8.1 | 32 / 32 (reduce, slow, HDR keep, HDR tonemap, VFR, VFR + tonemap, speed up, all in one, MPEG-4 to CPU, cancel, merge) |
