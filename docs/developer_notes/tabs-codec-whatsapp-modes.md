# Tabs, Codec option and WhatsApp modes

The window and the Linux app have the same four tabs, each with the option **Codec** (HEVC or AV1).

| Tab | Linux backend | Text mode (`ReduceVideoQuality.ps1`, HEVC only) |
|---|---|---|
| Reduce File Size | `--mode reduce` | option 1 |
| Reduce with Speed Up | `--mode speedup --ratio N` | option 3 |
| WhatsApp 180MB, mode Normal | `--mode whatsapp` | option 2 |
| WhatsApp 180MB, mode Detailed | `--mode whatsapp --whatsapp-mode detailed --ratio N` | option 4 |
| WhatsApp 180MB, mode Input File Size | `--mode whatsapp --whatsapp-mode size --target-mb N`, see [Resolution and Input File Size](resolution-and-target-size.md) | - |
| Merge Library | `merge` | `Merger.ps1` |

## WhatsApp modes

```mermaid
flowchart TD
    W[WhatsApp 180MB] --> M{Mode}
    M -->|Normal| P[2-pass to exactly 180 MB, CPU]
    M -->|Detailed| S[speed up with the chosen quality and audio, GPU or CPU]
    S --> Q{180 MB or more?}
    Q -->|no| O[output]
    Q -->|yes| P
    P --> O
```

## Codec in the window

| Part | HEVC | AV1 |
|---|---|---|
| GPU (needs a working test encode at the start) | `hevc_qsv` | `av1_qsv` |
| CPU | `libx265` | `libsvtav1` |
| Quality lists | CRF 28 / 32 / 35, custom to 51, Lossless | CRF 35 / 45 / 55, custom to 63 |
| 2-pass statistics | `-x265-params pass=N` | `-pass N` (`ffmpeg2pass-0.log`), at most 100000 kbit/s |
| MP4 tag | `hvc1` | `av01` (written by ffmpeg) |

Shared functions in `ReduceVideoQuality.ps1`: `Get-VideoEncoderName`, `Get-VideoTagArgs`, `Get-SvtAv1Settings`, `Get-VideoEncoderArgs -codec`.
Without `-codec` they make HEVC, so the commands of the text mode are the HEVC ones.

## Merge: video headers of the parts

An MP4 file has one set of video headers, so all parts need the same ones. FPS 60 (keeps a lower frame rate) and VFR give parts
with different frame rates, and the frame rate and the level are in the headers.

| Field | HEVC | AV1 |
|---|---|---|
| Colours, range, chroma position | written equal to part 1 (`hevc_metadata`) | same (`av1_metadata`) |
| Frame rate (`tick_rate`) | only if the parts differ: the one of part 1, also written into part 1 (`tick_rate` fills the VPS too, where libx265 has no frame rate); players use the frame times of the MP4 | not in the headers |
| Level | the highest of all parts | may differ: every keyframe has its own sequence header |
| Bit rate limits (NVENC only) | equal, because every part gets `-level` of the fastest video (`hevc_level`) | not in the headers |

The time base of the parts must be the same too (FFmpeg concat demuxer documentation). ffmpeg picks it from the frame rate (30 fps:
15360, 25 fps: 12800), and a part with another one plays at the wrong speed. So with different frame rates every part gets
`-video_track_timescale 120000`, exact for 23.976, 24, 25, 29.97, 30, 50, 59.94 and 60 fps.

Known limit: FPS 60 or VFR with different frame rates on the CPU: B-frames need an earlier decode time than the last part leaves, so
ffmpeg shows the first frames of the next part a few ms early. The parts after it are exact.

## Tests

| What | Where | Result |
|---|---|---|
| `core_test.sh`, `merge_test.sh`, `tui_test.sh` | instabox, FFmpeg 9.1, no GPU | 128 / 128, 79 / 79, 133 / 133 |
| `gpu_test.sh` | Colab Tesla T4, driver 580, FFmpeg 8.1 | 42 / 42 |
| Windows scripts: parse, called functions exist, job function list, control names, option logic, commands, real encodes and merges on the CPU | PowerShell 7 on Linux, controls replaced by simple objects | 48 / 48 |

Tested in the real window on Windows (Intel Iris Xe, AV1 on the CPU). Not tested: `av1_qsv` and AV1 on any GPU, playback of AV1 in WhatsApp.
