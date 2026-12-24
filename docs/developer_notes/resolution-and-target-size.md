# Resolution and Input File Size

Two options in the window and the Linux app. The text mode on Windows does not ask them.

| Option | Where | Linux backend | Default |
|---|---|---|---|
| Resolution | all 4 tabs, only for a video above 1080p, not for Lossless | `--resolution original\|1080p` | 1080p |
| Mode: Input File Size | WhatsApp 180MB | `--mode whatsapp --whatsapp-mode size --target-mb N` | Normal (180 MB) |

## Resolution

Above 1080p = the **shorter side** has more than 1080 pixels, so an upright phone video counts too.

| Input | Output |
|---|---|
| 3840x2160 | 1920x1080 |
| 1440x2560 | 1080x1920 |
| 3840x1606 | 2582x1080 (longer side in proportion, rounded to an even number) |
| 1920x1080, 1080x1920 | not asked, not changed |

```mermaid
flowchart TD
    V[video] --> A{above 1080p, 1080p chosen, not Lossless?}
    A -->|no| K[size stays]
    A -->|yes| D{who decodes?}
    D -->|GPU| G[scale_cuda / vpp_qsv / scale_vaapi]
    D -->|CPU| C[scale, before speed-up, tone mapping and FPS]
    G --> E[encoder]
    C --> E
```

- One filter of the GPU does size and pixel format together, so there is no extra step. With HDR to SDR: NVENC scales before the
  tone mapping on the CPU, QSV scales in the tone mapping filter, VAAPI scales before its tone mapping filter.
- A sideways phone video (stored 3840x2160 with a rotation): ffmpeg turns it upright when the CPU decodes it, so width and height are
  swapped for the CPU filter. GPU frames are not turned, the rotation stays in the file.
- The limits of SVT-AV1 (preset 5 above 21012480 pixels) use the size of the output.
- WhatsApp Detailed: the speed-up makes the video smaller, the 2-pass keeps that size.

### Merge

The output has the most common size of its videos. If this size is above 1080p, it is made 1080p.

| Video in the library | Filter |
|---|---|
| the most common size (e.g. 4K) | scaled to 1080p, on the GPU if the GPU decodes it |
| already the output size | none |
| another size, rotated, non-square pixels | scaled to fit with black bars on the CPU |

All scaled parts get square pixels (`setsar=1`), because the parts need the same video headers. A video that does not store its
pixel shape gets it too: players show it with square pixels, but without `setsar=1` its headers differ from the other parts.
`merge-scan` prints `above_1080p_one` and `above_1080p_folder`, so the app knows if it must ask.

## Input File Size

`video kbit/s = floor(MB x 8000 / whole seconds) - audio kbit/s`, the same math as 180 MB (180 x 8000 = 1440000).

| Part | Rule |
|---|---|
| Size | whole number of MB, 1 MB = 1000000 bytes |
| Audio | not asked: Opus 64k mono if left and right are the same, else Opus 96k stereo |
| Shown before Start | the calculated bitrate, and a note if the target is not smaller than the input |
| Too small | refused, with the smallest possible size |
| Encoder | CPU, 2-pass (`libx265` or `libsvtav1`, AV1 at most 100000 kbit/s) |

In the Linux app the size is the same field as Target size of Merge Library. The window has one box per tab.

## Tests

| What | Where | Result |
|---|---|---|
| `core_test.sh`, `merge_test.sh`, `tui_test.sh` | instabox, FFmpeg 9.1, no GPU | 151 / 151, 100 / 100, 144 / 144 |
| `gpu_test.sh` (4K to 1080p, 4K HDR to SDR, merges) | Colab Tesla T4, driver 580, FFmpeg 8.1 | 53 / 53 |
| Windows scripts | PowerShell 7 on Linux, controls replaced by simple objects | all passed |
| The real window: 4K to 1080p (`vpp_qsv`), keep original, sideways video, HDR kept and HDR to SDR, Input File Size, merges | Windows 11, Intel Iris Xe, FFmpeg 9.1 | all passed |

Not tested: scaling with `scale_vaapi`.
