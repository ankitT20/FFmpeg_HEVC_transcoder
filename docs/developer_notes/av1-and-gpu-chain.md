# AV1, and the way from GPU to CPU

The Codec option (HEVC or AV1) is in every tab of the window and of the Linux app, see [tabs-codec-whatsapp-modes.md](tabs-codec-whatsapp-modes.md).

How AV1 is encoded, what was checked against the FFmpeg and SVT-AV1 documentation, and which steps run on the GPU for any input.
The output is always .mp4.

## AV1 (AV01)

| Step | What happens |
|---|---|
| Encoder | GPU if one can encode AV1 (NVIDIA RTX 40 and newer, Intel Arc / Core Ultra, AMD RX 7000 and newer), else SVT-AV1 (`libsvtav1`) on the CPU |
| Quality | Good = CRF 35, Normal = 45, Low = 55, own number 1-63. Higher = smaller file. Not the same scale as HEVC |
| Preset | Medium = 6, Slow = 4 (5 above 8K size, SVT-AV1 refuses 4 there) |
| `tune=0` | tuned for how the picture looks, not for a measured number (PSNR) |
| `keyint=5s` | a keyframe every 5 s, so seeking is fast |
| Bits | 8-bit; 10-bit only when HDR is kept. HDR colours, mastering display and light level stay in the file |
| 180 MB / Target size | 2-pass (`-pass 1`, `-pass 2`), CPU only. SVT-AV1 takes at most 100000 kbit/s |
| File | .mp4 with the standard tag `av01`, `+faststart` |
| Lossless | not offered for AV1 |
| Merge | every part AV1 from the same encoder, joined without a new encode; differing colour fields in the headers are repaired; the level may differ (`av1_metadata`) |

| GPU encoder | Quality option | Value |
|---|---|---|
| av1_nvenc | `-rc vbr -cq N` | CRF + 1, at most 63 |
| av1_qsv | `-global_quality N` (ICQ) | CRF + 1, at most 51 |
| av1_vaapi | `-rc_mode CQP -global_quality N` | 4 x (CRF + 1), at most 255 (quantizer index of AV1) |

The GPU numbers are not compared with SVT-AV1 yet (needs a GPU that encodes AV1).

### Limits of SVT-AV1 (`set_svt_limits` in hevc-core.sh, `Get-SvtAv1Settings` on Windows)

| Limit | Which videos | What is done |
|---|---|---|
| 240 fps | slow motion; screen recordings made in a browser (WebM with uneven frame times, FFmpeg counts them as 1000 fps) | CRF: `fps-num=240:fps-denom=1`, the encoder is told 240, every frame keeps its time. 2-pass: `-fpsmax 240`, because with a wrong frame rate a 480 fps test file became twice as large as its target |
| preset 4 up to 21012480 pixels | 8K | preset 5 |
| 100000 kbit/s | short videos to 180 MB | the file is smaller than 180 MB, with a note |

### Checked against the documentation

| Option | Documentation | Test (FFmpeg 9.1, SVT-AV1 4.3) |
|---|---|---|
| `-crf` | 0-63 in FFmpeg | 1 and 63 work, 64 is refused |
| `-preset` | 4-6 = balance | ok; 4 is refused at 7680x4320 -> 5 is used |
| `keyint=5s` | the SVT docs name the `s` ending for their own tool only | works through FFmpeg too: 5.0 s at 24, 29.97, 60 and 120 fps. Without it: 5.3-6.7 s, 16 s with uneven frame times |
| frame rate | at most 240 fps | above it the encode stopped -> fixed, see below |
| 2-pass | `-pass 1/2` | target 300k gave 298k, 1500k gave 1501k |
| HDR | copied by FFmpeg | PQ, BT.2020, mastering display, light level all kept; tone mapping gives clean BT.709 |
| GPU options | nvenc.c, qsvenc.c, vaapi_encode_av1.c read | match the table above; no GPU with AV1 to run them |

## From GPU to CPU

```mermaid
flowchart TD
    V[any input video] --> Q{2-pass, Lossless, 'CPU only' or no GPU for the codec?}
    Q -->|yes| CPU[all on the CPU: libx265 / libsvtav1]
    Q -->|no| D{GPU decodes this codec?}
    D -->|yes| F[full GPU transcode: decode, filter, encode]
    D -->|no| H[CPU decodes and filters, GPU encodes]
    F -->|error or no frames| H
    H -->|error or no frames| CPU
    F --> O[.mp4]
    H --> O
    CPU --> O
```

| GPU | Decodes (full GPU transcode is tried) |
|---|---|
| all | H.264, HEVC, MPEG-2, VP9, AV1 |
| NVIDIA also | MPEG-4 (DivX, Xvid), VC-1, VP8: compared with the CPU decoder on a Tesla T4, same picture (PSNR 53 dB or more, VC-1 and VP8 identical) |
| not used | MPEG-1 and WMV3 on NVIDIA: some test files gave another picture without an error (PSNR down to 22 and 39 dB) |

- "CPU decodes, GPU encodes" uses the filters of the CPU path, then `format=nv12` (`p010` for HDR); VAAPI needs `hwupload` after it.
- No `-hwaccel` in that command: on Windows `-hwaccel qsv` with a codec the GPU cannot decode wrote no frames or hung.
- 10-bit H.264 is tried on the GPU first, fails at once, and goes the second way.
- Merge: videos of another size, rotated or with non-square pixels go the second way, so one such video no longer puts the whole file on
  the CPU. All parts still come from the same encoder.

## Tests

| What | Where | Result |
|---|---|---|
| core_test, merge_test, tui_test | instabox, no GPU | core 128/128, merge 79/79, TUI 133/133, clippy no warnings |
| gpu_test | Colab Tesla T4, driver 580, FFmpeg 8.1 | 42 / 42 |
| Windows scripts | PowerShell 7 on Linux, controls replaced by simple objects | all checks passed, see [tabs-codec-whatsapp-modes.md](tabs-codec-whatsapp-modes.md) |

hevc_qsv with CPU decode was tested on Windows (WMV, AVI, WebM, 10-bit H.264; Intel Iris Xe). Not tested: VAAPI, AV1 on any GPU.
