<div align="center">

# 🎬 HEVC Transcoder

**Make videos smaller on Windows with HEVC (H.265): on the Intel GPU when it can, on the CPU when it must.**

Reduce the quality · make a video of exactly 180 MB for WhatsApp · speed up video and audio · merge a whole course folder into one file with chapters and subtitles

[![Windows 10 | 11](https://img.shields.io/badge/Windows-10%20%7C%2011-0078D6)](#-requirements)
[![PowerShell 5.1](https://img.shields.io/badge/PowerShell-5.1-5391FE)](#-requirements)
[![FFmpeg 9.1+](https://img.shields.io/badge/FFmpeg-9.1%2B-007808)](https://ffmpeg.org)
[![HEVC / H.265](https://img.shields.io/badge/codec-HEVC%20%2F%20H.265-8A2BE2)](#-how-it-works)
[![Intel Quick Sync](https://img.shields.io/badge/GPU-Intel%20Quick%20Sync-0071C5)](#-how-it-works)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)

[Quick start](#-quick-start) · [Features](#-features) · [The window](#-the-window) · [Merge a library](#-merge-a-library) · [FAQ](#-faq) · [How it works](#-how-it-works) · [Development](#-development)

![HEVC Transcoder, dark theme, speeding up a screen recording on the Intel GPU, with the graphs of frames per second, CPU and GPU usage](screenshots/gui-dark.png)

</div>

## ✨ Features

- 📉 **Reduce quality**: HEVC at Good, Normal or Low quality (CRF 28 / 32 / 35), a custom CRF, or lossless.
- 📱 **WhatsApp 180 MB**: a 2-pass encode to exactly 180 MB, the largest video WhatsApp sends without "send as document".
- ⏩ **Speed up**: 1.25x to 20x, video and audio together.
- 🧩 **All in one**: speed up, then 180 MB if the sped-up video is still larger.
- 📚 **Merge Library**: a whole folder of videos (also nested folders) into one file, with a chapter for every video and all subtitles. Stops and continues where it stopped, and shows the total time left.
- 🧪 **AV1 CPU (Beta)** (window only): one video into AV1 with SVT-AV1 on the CPU, see [AV1 CPU (Beta)](#-av1-cpu-beta).
- ⚡ **Intel Quick Sync** (`hevc_qsv`) for speed, with automatic fallback to the CPU (`libx265`).
- 🌗 **HDR aware**: keep HDR as 10-bit HEVC, or tone map it to 8-bit SDR.
- 📈 **Live graphs**: frames per second, CPU and GPU usage, from the start of the encode to its end.
- 🖥️ **Window or terminal**: the same options and the same ffmpeg commands in both.
- 🛡️ **Careful with your files**: never overwrites an existing video (a free name like `_output(1).mp4` is used), never writes your videos to the system temp folder.

## 🚀 Quick start

1. Open **PowerShell as administrator** (Windows key, type `powershell`, right-click, *Run as administrator*).
2. Paste this line and press Enter:

   ```powershell
   Set-ExecutionPolicy Bypass -Scope Process -Force; irm https://raw.githubusercontent.com/ankitT20/FFmpeg_HEVC_transcoder/refs/heads/main/HEVCTranscoderGUI.ps1 | iex
   ```

3. The terminal installs or updates FFmpeg if needed and detects the GPU, then the window opens. Keep the terminal open while you use the window: it shows messages.

> [!TIP]
> Administrator rights are only needed to install or update FFmpeg. Windows blocks drag and drop into programs that run as administrator, so in an administrator PowerShell use **Browse...** or paste the path. Once FFmpeg is installed, run the same line in a normal PowerShell, and drag and drop works too.

<details>
<summary>⌨️ <b>Text mode</b> (no window): transcode one video, or merge a library</summary>

Same steps, with one of these lines. They ask the same questions in the terminal.

**One video** (`ReduceVideoQuality.ps1`, the output is saved in the current folder):
```powershell
Set-ExecutionPolicy Bypass -Scope Process -Force; iex ((New-Object System.Net.WebClient).DownloadString('https://raw.githubusercontent.com/ankitT20/FFmpeg_HEVC_transcoder/refs/heads/main/ReduceVideoQuality.ps1'))
```

**Merge a library** (`Merger.ps1`, asks for the library folder):
```powershell
Set-ExecutionPolicy Bypass -Scope Process -Force; irm https://raw.githubusercontent.com/ankitT20/FFmpeg_HEVC_transcoder/refs/heads/main/Merger.ps1 | iex
```
</details>

## 🐧 Linux

The Linux version is a terminal app (works over SSH) with the same five tabs as the window: **Reduce quality**, **WhatsApp 180 MB**, **Speed up**, **All in one** and **Merge library**, each in HEVC or AV1. The video runs on the GPU when one works (NVIDIA NVENC, Intel QSV, AMD or Intel VAAPI; full GPU transcode, with fallback to the CPU), otherwise on the CPU.

```bash
curl -fsSL https://raw.githubusercontent.com/ankitT20/FFmpeg_HEVC_transcoder/main/linux/install.sh | bash
```

- Installs into `~/.local` without sudo, and starts the app. If no FFmpeg 9.1 or newer (with libx265, libsvtav1 and zscale) is found, it downloads the static FFmpeg 9.1 build of BtbN (linked from ffmpeg.org) into `~/.local/share/hevc-transcoder/ffmpeg`.
- Keys: Up / Down field, Left / Right change, Enter type or start, `b` browse, Esc cancel, `t` theme, `s` settings (theme, borders, encoder: GPU when possible or CPU only), `?` help, `q` quit.
- Mouse: click a tab or a field, click the selected field again for the next choice (right click: previous) or the file browser, one click on Start. The wheel moves in the form and the browser and scrolls the log. To select text in the terminal, hold Shift while dragging.
- An encode goes on when the terminal closes or the SSH connection drops. Start the app again to follow it (or to see its result if it ended meanwhile).
- GPU: tested with NVENC on a Tesla T4. NVENC with the FFmpeg 9.1 build needs NVIDIA driver 610 or newer; with an older driver the app says so and encodes on the CPU. Intel QSV, AMD / Intel VAAPI and AV1 on the GPU are untested.
- Without the window: `hevc-core.sh encode --quality good --codec av1 video.mp4`, `hevc-core.sh encode --mode speedup --ratio 3 --gpu nvenc video.mp4`, `hevc-core.sh merge --mode target-size --target-mb 2000 ~/Videos/Course` (all options: `hevc-core.sh --help`).
- From a clone (needs Rust): `bash linux/install.sh` builds the app with cargo.

## 📋 Requirements

| | |
|---|---|
| 🪟 **Windows** | Windows 10 or 11 with Windows PowerShell 5.1 (built in). Started from PowerShell 7, the window script starts itself again in Windows PowerShell. |
| 🎞️ **FFmpeg** | `ffmpeg-full` from Chocolatey. Installed automatically if missing, and updated automatically if it is older than `$REQUIRED_FFMPEG_VER` at the top of each script (currently 9.1). Installing and updating need an administrator PowerShell. |
| ⚡ **Intel GPU** (optional) | Quick Sync makes the encode faster. Developed and tested on an Intel Core i7-1165G7 (Iris Xe), aimed at Intel laptops from 11th generation (i3-1115G4) on. Without a usable Intel GPU everything runs on the CPU. |

## 🎛️ What each tab does

| Tab (menu option in text mode) | What it makes | Runs on |
|---|---|---|
| 📉 Reduce quality (1) | HEVC at the chosen quality (CRF), or lossless | GPU with CPU fallback. Lossless: CPU |
| 📱 WhatsApp 180MB (2) | 2-pass encode to exactly 180 MB | CPU only (only 2-pass hits the size exactly) |
| ⏩ Speed up (3) | Video and audio sped up by the ratio | GPU with CPU fallback |
| 🧩 All in one (4) | Speed up, then a 2-pass encode to 180 MB if the sped-up video is over 180 MB | Speed up: GPU with CPU fallback. 2-pass: CPU |
| 📚 Merge Library | A folder of videos merged into one file (or one per top-level folder), see [Merge a library](#-merge-a-library) | GPU with CPU fallback. 2-pass and Lossless: CPU |
| 🧪 AV1 CPU (Beta), window only | AV1 at the chosen quality (CRF), see [AV1 CPU (Beta)](#-av1-cpu-beta) | CPU only (SVT-AV1) |

### Options

In the window these are lists, in text mode they are questions in this order. **Bold** = default (Enter in text mode).

| Option | Choices | Used in |
|---|---|---|
| Speed up ratio | 1.25x, 1.5x, 1.75x, **2x**, 2.25x, 2.5x, 2.75x, 3x, 3.5x, 4x, 4.5x, 5x, 5.5x, 6x, 6.5x, 7x, 8x, 9x, 10x, 15x, 20x. From 7x the output is without audio. | 3, 4 |
| Video quality | **Good (CRF 28)**, Normal (CRF 32), Low (CRF 35), Lossless, Custom CRF (1 to 51) | 1 (all), 3 and 4 (Good, Normal, Low) |
| HDR (only for HDR10/PQ or HLG video) | **Keep HDR, output 10-bit HEVC**, Convert to SDR with tone mapping, output 8-bit HEVC | 1 (not for Lossless), 2, 3, 4 |
| Preset | **Medium**, Slow | all |
| FPS | **Original**, 60 (original kept if lower), 30, 24, VFR, VFR cap to 60 / 30 / 24 | all |
| VFR type (only after a VFR choice) | **Movie**, Screen recording | all |
| FPS for Lossless | **Original (every frame kept)**, Max 60 / 30 / 24 (frames are only dropped, never duplicated) | 1 (Lossless) |
| Include audio (only if the video has audio, and below 7x) | **With audio**, Without audio | all |
| Use mono? (only if left and right are the same, see below) | **Yes, mono**, No, keep stereo | 1, 3, 4 |
| Type of audio | **Mixed or music (movies, songs, most videos)**, Human voice only (lectures, talks, podcasts, calls) | 1, 3, 4 |
| Audio | One fixed list, always in this order: Untouched (original audio, not re-encoded), AAC original bitrate up to 320k, AAC original bitrate up to 160k, AAC 128k, AAC 96k, AAC 64k, Opus 128k, Opus 96k, Opus 64k, Opus 40k, Opus 32k, Opus 24k. Only the choices of the table below can be picked, the others are grey (same numbers in text mode). **Default = the recommended one** | 1 (all), 3 and 4 (no Untouched: the audio is sped up, so it is re-encoded) |

| Type of audio, channels | Choices | Recommended |
|---|---|---|
| Mixed or music, stereo | Untouched, AAC up to 320k, AAC 128k, Opus 128k, Opus 96k | **Opus 96k** |
| Mixed or music, mono | AAC up to 160k, AAC 128k, Opus 128k, Opus 96k, Opus 64k | **Opus 64k** |
| Human voice, stereo | Untouched, AAC up to 320k, AAC 128k, AAC 96k, Opus 40k, Opus 32k | **Opus 40k** |
| Human voice, mono | AAC 96k, AAC 64k, Opus 32k, Opus 24k | **Opus 32k** |

Option 2 and the 2-pass step of option 4 ask nothing about the audio: **Opus 64k mono** if left and right are the same (or the video is mono), else **Opus 96k stereo**; the 180 MB math subtracts this bitrate. HEVC with Opus or AAC, mono or stereo, plays in WhatsApp.

<details>
<summary>🔊 Left/right check, mono, 5.1</summary>

- The check starts in the background as soon as the video is chosen (like a media library that reads new files), so it is usually done before the audio questions. It reads the whole audio track once. The window shows "Checking if left and right are the same (whole audio track): N%" and Start waits for it (the status line says "Checking the audio (left and right the same?). Start is possible when it is done."); text mode waits at the first audio question.
- How alike left and right are, as one number: correlation = (M² − S²) / (M² + S²), with mid M = (L+R)/2 and side S = (L−R)/2 (RMS of the whole track, FFmpeg `pan` + `astats`). Above **0.99** the side is more than 23 dB below the mid: a mono mix keeps more than 99.5 % of the sound, so "Use mono?" is asked. A mono video (1 channel) skips the question and uses the mono choices.
- Merge library: if more than 1 % of the videos are 0.99 or less (1 in 100, 5 in 500), the check stops at once and the audio stays stereo. Otherwise mono is offered if the average is above 0.98.
- The mix-down keeps the loudness: `aresample=ochl=mono:rematrix_maxval=1`. Plain `-ac 1` made the audio 3 dB louder (stereo to mono) and 7.7 dB louder (5.1 to stereo) with AAC in tests, so loud parts could clip.
- 5.1 and 7.1 are mixed down to stereo (or mono), except Untouched.
- Opus is 48 kHz only; FFmpeg resamples 44.1 kHz audio for it by itself.

</details>

## 🪟 The window

- 🗂️ **Tabs**: the 4 options above, **Merge Library** and **AV1 CPU (Beta)**.
- 📥 **Input video**: type or paste a path and press Enter, **Browse...**, or drag a video onto the window. The line below shows resolution, fps, codec, pixel format, duration, size, audio and HDR/SDR.
- 📤 **Output**: "Output folder will be: ..." with **Change...**, and the file name that will be used.
- 🔌 **Encoder line**: where the encode runs and why (GPU, or CPU for 2-pass, Lossless, "CPU only", or a codec the GPU does not decode).
- ⏱️ **Progress**: percent, elapsed time, time left of the running step, ffmpeg speed. A merge also shows the **total time left** below the Cancel button. **Cancel** stops ffmpeg and deletes the unfinished output, `temp.mp4` and the x265 2-pass statistics files. **Show output** opens the folder with the file selected.
- 📜 **Log**: every ffmpeg command and the ffmpeg output.
- 📈 **Graphs** (beside Log): the encoding speed in frames per second, and the CPU usage (blue) and GPU usage (purple) in %, one point a second, from the start of the encode or merge (left) to now or its end (right). The graphs stay until the next encode starts.
- 🌗 **Theme**: Auto (follows the Windows app theme), Dark, Light.
- ⚙️ **Settings** (gear): Encoder Auto (Intel GPU with CPU fallback) or CPU only; Remember my choices; installed and required FFmpeg version, Update FFmpeg now (needs administrator); About; GitHub page.

<details>
<summary>☀️ Light theme</summary>

![HEVC Transcoder, light theme, Reduce quality](screenshots/gui-light.png)

</details>

<details>
<summary>More about the window: settings file, graphs, differences to text mode</summary>

- Settings are saved in `%AppData%\HEVCTranscoder\settings.json`: theme, encoder and "Remember my choices" always, the output folder and the last used options only if "Remember my choices" is on.
- Graphs: the CPU usage is the Windows counter "% Processor Utility", the number Task Manager shows (at most 100%). The GPU usage is the busiest engine of the GPU (3D, Video Decode, Video Processing, ...), counted over all programs, like in Task Manager. The counters are read in the background; right after the window opens they need a few seconds, so the first points of the usage graph can be missing. A long merge keeps at most 1200 points (then a point every 2 s, 4 s, ...).
- Differences to text mode: "Continue anyway?" for Lossless is a Yes/No dialog. If the GPU detection is not certain, the window does not ask "Prefer {GPU name}?" but uses the GPU if the test encode worked (choose CPU only in settings to avoid it).

</details>

## 🧪 AV1 CPU (Beta)

A tab of the window only (not in text mode): one video into **AV1** in MP4, encoded on the CPU with **SVT-AV1** (`libsvtav1`), the AV1 encoder the [FFmpeg AV1 guide](https://trac.ffmpeg.org/wiki/Encode/AV1) focuses on. AV1 is newer than HEVC: older phones, TVs and players may not play it.

| Option | Choices |
|---|---|
| Video quality | **Good (CRF 35, the SVT-AV1 default)**, Normal (CRF 45), Low (CRF 55), Custom CRF (1 to 63). Higher CRF = smaller file, lower quality. AV1 CRF numbers are on a different scale than HEVC CRF numbers. |
| HDR (only for HDR10/PQ or HLG video) | **Keep HDR, output 10-bit AV1**, Convert to SDR with tone mapping, output 8-bit AV1 |
| Preset | **Medium (SVT-AV1 preset 6)**, Slow (SVT-AV1 preset 4). SVT-AV1 presets go from 0 (slowest, smallest file) to 13 (fastest); its documentation recommends 4 to 6. |
| FPS, VFR type, Include audio | Same as Reduce quality |
| Use mono?, Type of audio, Audio | Same as Reduce quality |

The command, with the same filters (tone mapping, VFR) as a CPU encode of Reduce quality:

```
ffmpeg -i input -c:v libsvtav1 -crf 35 -preset 6 -pix_fmt yuv420p -svtav1-params tune=0:keyint=5s <fps> <audio> -movflags +faststart output.mp4
```

- `tune=0`: tuned for visual quality (a sharper picture) instead of the PSNR measure (the SVT-AV1 default, `tune=1`).
- `keyint=5s`: a keyframe every 5 seconds. The SVT-AV1 default of 2-3 seconds is "quite short for most use cases" (FFmpeg AV1 guide); players jump to keyframes when seeking, and fewer keyframes make the file smaller.
- 8-bit (`yuv420p`), 10-bit (`yuv420p10le`) only when HDR is kept.

**Beta: not included (yet):** Lossless, speed-up, 180 MB and target size (2-pass), Merge Library, and AV1 on the GPU (the Iris Xe this was developed on cannot encode AV1).

<details>
<summary>What was tested (FFmpeg 9.1, SVT-AV1 4.3.0)</summary>

- HDR10 and HLG kept as HDR: the output keeps the colour tags (BT.2020, PQ / HLG), the mastering display and the content light level metadata.
- Tone mapping: the output is BT.709 SDR, without HDR metadata.
- "VFR cap to 30" (Screen recording): the same frame timestamps as the HEVC CPU encode (libx265).
- Every test output decodes in FFmpeg without errors and has the MP4 index at the start (`+faststart`). Playback in players and on phones was not tested.

</details>

## 📚 Merge a library

Turn a course or a series (a folder of videos, also in nested folders) into **one HEVC file**, or **one file per top-level folder**, with a **chapter for every video** and **all subtitles**. In the window: open the **Merge Library** tab and choose the folder with **Browse...**, paste the path, or drag the folder onto the window. In text mode: `Merger.ps1`.

![Merge Library tab: a course in 3 top-level folders, sped up 1.5x into one file per folder, videos in human order](screenshots/gui-merge.png)

- 🔢 **Human order**: `1. 2. ... 9. 10.`, not machine order (`1. 10. 2.`). The list is shown before the merge starts.
- 🔖 **Chapters**: one per video, titled folder + file name, for example `2. Basics / 10. Tenth`.
- 💬 **Subtitles**: `.vtt`, `.srt`, `.ass`, `.ssa` and subtitle tracks inside the videos, one subtitle per language, embedded in the MP4 and/or as a separate `.vtt` file. They stay in sync, also when sped up (1.5x, 2.5x, ...).
- ⏯️ **Stop and continue**: Cancel (or Ctrl+C) keeps the finished parts; start the same merge again and it continues.
- ⏳ **Total time left**, measured while it runs.

| Mode | What it makes | Runs on |
|---|---|---|
| Reduce quality | HEVC at the chosen quality (CRF), same as Reduce quality above | GPU with CPU fallback |
| Speed up | Video, audio, subtitles and chapters sped up by the ratio | GPU with CPU fallback |
| Target size (2-pass) | Each output file of the chosen size in MB (default 180). Video bitrate = MB x 8000 / duration in seconds (kbit/s), minus the audio: Opus 64k mono if left and right are the same in the videos, else Opus 96k stereo | CPU only |
| Lossless | Every frame bit-identical to the decoded source, the audio is re-encoded (Audio). Only if all videos of a file have the same size, pixel shape, pixel format and SDR/HDR, and for "every frame kept" the same frame rate (otherwise the reason is shown, for example `different sizes: 1280x720 (147 videos), 1920x1080 (1 video)`). The size is estimated first, as for one video | CPU only |

The other options are the same as for one video (quality, preset, FPS, VFR type, Use mono?, Type of audio, Audio; Untouched is not offered, the audio of all videos is joined), plus **Subtitles** (if any are found): No subtitles, Embedded in the MP4, Separate .vtt file, **Both** (default).

<details>
<summary>📂 Which videos, in which order</summary>

- All videos of the folder and its subfolders. Video files: `.mp4 .mkv .mov .m4v .webm .avi .wmv .flv .ts .m2ts .mts .mpg .mpeg`. Hidden files and folders are skipped, folder links are not followed.
- Human order: numbers are compared as numbers, letters without case. Files and subfolders of a folder are sorted together by name, so `1. Intro.mp4`, `2. Basics\`, `3. Outro.mp4` stay in this order.
- One file per top-level folder: videos directly in the library folder go into one file named after the library folder.

</details>

<details>
<summary>📤 The output file</summary>

- 8-bit HEVC MP4. Lossless keeps the pixel format of the videos, for example 10-bit HDR stays 10-bit HDR.
- Name: the name of the library folder (or of the top-level folder), `.mp4`. If a file is in the way: `(1)`, `(2)`, ... (no file is overwritten).
- Folder: the folder that contains the library, or another folder (not inside the library).
- Size and frame rate: the most common of the videos. A video with another size, rotated, or with non-square pixels is scaled to fit, with black bars. FPS "Original" with different frame rates: the most common frame rate.
- HDR video is tone mapped to SDR (8-bit). If an output file has HDR video, the whole file is tagged BT.709 (the colours of HD SDR video; only the tags of the SDR videos change, not the pixels). Lossless keeps every pixel as it is.
- Audio: stereo, or mono if left and right are the same in the videos (see the left/right check) and mono is chosen; the sample rate of the videos if they all have the same one, otherwise 48 kHz. A video without audio gets silence, so the videos after it stay in sync. "AAC, original bitrate up to 320k / 160k" uses the highest bitrate of the videos.
- Chapter times are in milliseconds, so a chapter starts within 1 ms of the first frame of its video.

</details>

<details>
<summary>💬 Subtitles in detail</summary>

- Found next to the video: `<video name>.vtt`, `.srt`, `.ass`, `.ssa`, or with a language, for example `1. Intro.en.vtt`. Also text subtitle tracks inside the videos (for example in MKV). A subtitle file that is not UTF-8 is read in the Windows ANSI code page (for example windows-1252).
- One merged subtitle per language: `en` and `eng` stay different languages, no language = `und`. A video without a subtitle of a language has no cues in it.
- Speed up: every cue time is divided by the ratio (also decimal ratios like 1.5x and 2.5x), rounded to the millisecond, so subtitles stay in sync with the sped-up video. A cue longer than its video is cut at the end of the video.
- **Separate .vtt file** (exact): `<output name>.vtt` for `und`, `<output name>.<language>.vtt` for the others. WebVTT keeps cue positions (`line:15%`), voice tags (`<v Name>`), `STYLE` and `REGION`. `.srt`, `.ass` and `.ssa` are converted to WebVTT by FFmpeg (ASS styles and positions are lost there).
- **Embedded in the MP4** (`mov_text`): text and times are kept; cue positions and voice tags are lost (mov_text has no such fields).

</details>

<details>
<summary>⚙️ How a merge works, disk space, total time left</summary>

1. Every video is encoded into its own part file in `<output name>.parts` next to the output (never in the system temp folder): HEVC video, and the audio as 16-bit FLAC (lossless, so the audio is encoded only once). Free space needed in the output folder: about the size of the output for the video parts, plus the FLAC audio (measured 0.33 Mbit/s, about 150 MB per hour, for spoken course videos; music needs more, at most 1.5 Mbit/s at 48 kHz).
2. The parts are joined: the video is copied (not encoded again), the audio is encoded (the Audio choice), the chapters and subtitles are added. Then the parts folder is deleted.

- **Total time left** (window: below the Cancel button; text mode: on every "Part N of M" line): the video seconds still to encode (2-pass counts twice; parts of an earlier run count nothing) divided by the speed measured on the parts of this run, plus the joins: their video seconds divided by the join speed of this run, for the first 10 s of joining 80x (measured on an i7-1165G7: 85x to 94x). The window shows "Total: measuring the speed..." for the first 10 s of encoding. After a switch from the GPU to the CPU the speed is measured again.
- Cancel or Ctrl+C keeps the finished parts. Start the same merge again (same library and options) to continue: finished parts are used again, only the missing ones are encoded.
- All parts of one output file come from the same encoder (GPU or CPU): HEVC from `hevc_qsv` and `libx265` cannot be joined into one stream. If one video of a file needs the CPU (other size, rotated, non-square pixels, or a codec the GPU does not decode), the whole file is encoded on the CPU, and the reason is shown. If the GPU fails on a part, all parts of that file are encoded again on the CPU.
- Before joining, the HEVC headers of all parts are compared. Parts that differ only in the colour fields (some sources have colour tags, some do not) get the colour fields of part 1 written into them (stream copy, a few seconds a part, no new encode). Parts from an earlier run with other headers (FFmpeg or GPU driver updated in between) are made again once. If the headers still differ, the merge stops with a message instead of writing a broken file.
- A part is exactly as long as its video (rounded down to the microsecond). So the last frame before a new video can be shown shorter than one frame time (a few milliseconds), and nothing drifts over hundreds of videos.

</details>

## ❓ FAQ

<details>
<summary><b>Drag and drop does not work.</b></summary>

Windows blocks drag and drop into programs that run as administrator. Use **Browse...** or paste the path, or, once FFmpeg is installed, start the window from a normal (not administrator) PowerShell.
</details>

<details>
<summary><b>Why is my lossless file larger than the input?</b></summary>

Lossless keeps every pixel of the decoded video, including the compression artifacts of a normal (lossy) video, so the output is often **larger** than the input. The size is estimated before encoding; if the output may not be smaller than the input, you are asked "Continue anyway?" (default No).
</details>

<details>
<summary><b>Why does it use the CPU and not my GPU?</b></summary>

The encoder line (window) or the messages in the terminal (text mode) say why: 2-pass (WhatsApp 180MB, Target size) and Lossless always use the CPU; the GPU decodes only H.264, HEVC, MPEG-2, VP9 and AV1; "CPU only" is chosen in the window's settings; or no usable Intel GPU was found. In a merge, one video that needs the CPU puts its whole output file on the CPU.
</details>

<details>
<summary><b>Does the output play on my phone / Apple devices?</b></summary>

The files are HEVC in MP4 with `-tag:v hvc1`, the tag Apple devices need, and `-movflags +faststart`, so they start playing before the whole file is downloaded.
</details>

<details>
<summary><b>Where do the temporary files go?</b></summary>

Into the output folder (text mode: the current folder), never into the system temp folder (a video can be 100 GB): `temp.mp4` (or `temp(1).mp4` ... if the name exists) for All in one, the x265 statistics files of a 2-pass encode, and the `<output name>.parts` folder for a merge. They are deleted at the end.
</details>

## 🔬 How it works

<details>
<summary>📤 Output</summary>

- HEVC in MP4 with `-tag:v hvc1` (plays on Apple devices) and `-movflags +faststart` (starts playing before the whole file is downloaded).
- Name: `<input name>_output.mp4`, or `_output(1).mp4`, `_output(2).mp4`, ... if the name exists.
- Folder: window: the folder of the input video, or the folder chosen with **Change...**. Text mode: the current folder.
- 8-bit, except: HDR video with "Keep HDR" (10-bit Main 10, HDR metadata kept), and Lossless of a 10-bit video (the source pixel format is kept, a conversion would not be lossless).

</details>

<details>
<summary>⚡ GPU (full QSV transcode)</summary>

- Decoding, filters and encoding all run on the Intel GPU. Quality: `-global_quality:v` = CRF + 1 (`:v`: only the video encoder; libopus stops with a quality value).
- Only for H.264, HEVC, MPEG-2, VP9 and AV1 video. Other video (for example MPEG-4/DivX/Xvid, WMV, ProRes) uses the CPU.
- If the GPU encode fails (ffmpeg error, or the output has no video frames), the unfinished file is deleted and the encode runs again on the CPU (`libx265`).
- Preset Slow: on Intel GPUs `hevc_qsv` gives exactly the same output for `slow` and `medium`, so Slow sends `-preset veryslow` to the GPU (about 30-50% more time, measured). On the CPU, `libx265` `slow` takes about 70-120% more time (measured).

</details>

<details>
<summary>🎞️ FPS and VFR</summary>

- VFR keeps a variable frame rate (`-fps_mode vfr`) and removes repeated frames with the `mpdecimate` filter. "VFR cap to N" first limits the video to N frames per second (`fps=N`).
- VFR type **Movie** (default): `mpdecimate=hi=0:lo=0:frac=0`, only frames that are exactly the same as the previous one are removed, real motion is never removed. Example (3:29 screen recording, VFR cap to 30): 5645 frames instead of 6270.
- VFR type **Screen recording**: `mpdecimate` with FFmpeg's default thresholds. Also frames that are nearly the same as the previous one are removed, for example a still screen with a blinking cursor. Same example: 537 frames.
- VFR on the GPU uses `-bf 0` (no B-frames). With B-frames `hevc_qsv` writes decode timestamps for a constant frame rate; with uneven frame gaps ffmpeg then moves frames to other times ("Non-monotonic DTS"). Without B-frames every frame keeps its exact timestamp. The file can be larger or smaller than with B-frames (measured: +41% and -6%).

</details>

<details>
<summary>⏩ Speed up</summary>

- Video: `setpts=PTS/<ratio>`, exact for every ratio.
- Audio: `atempo`, chained so that no single `atempo` is above 2 (FFmpeg skips audio samples above 2), for example 3x = `atempo=1.5,atempo=2`.

</details>

<details>
<summary>💎 Lossless</summary>

- `libx265` with `-x265-params lossless=1` on the CPU: every frame is bit-identical to the decoded source.
- Lossless keeps also the compression artifacts of a normal (lossy) video, so the output is often **larger** than the input. Before encoding, the size is estimated with short test encodes (no file is written). If the output may not be smaller than the input, it asks "Continue anyway?" (default No).

</details>

<details>
<summary>📱 WhatsApp 180MB (2-pass)</summary>

- Video bitrate = 1440000 / duration in seconds (kbit/s), minus the audio: 64 (Opus 64k mono) or 96 (Opus 96k stereo). Pass 1 writes only the x265 statistics files, pass 2 writes the video.
- Option 4 writes the sped-up video to `temp.mp4` in the output folder (never the system temp folder) and deletes it at the end.

</details>

<details>
<summary>🧪 Manual FFmpeg commands</summary>

The basic commands behind the options (the scripts add the GPU, HDR, FPS and audio options described above):
```
# Reduce quality, CRF 28 (higher CRF = smaller file, lower quality, range 0 to 51)
ffmpeg -i input.mp4 -vcodec libx265 -crf 28 -tag:v hvc1 -movflags +faststart output.mp4

# Same on the Intel GPU (full QSV transcode)
ffmpeg -hwaccel qsv -hwaccel_output_format qsv -i input.mp4 -vf "vpp_qsv=format=nv12" -vcodec hevc_qsv -global_quality:v 29 -tag:v hvc1 -movflags +faststart output.mp4

# Lossless
ffmpeg -i input.mp4 -vcodec libx265 -x265-params lossless=1 -tag:v hvc1 -movflags +faststart output.mp4

# 180MB in 2 passes (example: 600 s video -> 1440000 / 600 = 2400 kbit/s, minus 96 for the audio = 2304k)
ffmpeg -y -i input.mp4 -c:v libx265 -b:v 2304k -x265-params pass=1 -an -f null NUL
ffmpeg -i input.mp4 -c:v libx265 -b:v 2304k -x265-params pass=2 -c:a libopus -b:a 96k -tag:v hvc1 -movflags +faststart output.mp4

# Left/right check: RMS of mid (channel 1) and side (channel 2); side -inf or far below mid = left and right are the same
ffmpeg -i input.mp4 -map 0:a:0 -af "pan=stereo|c0=0.5*c0+0.5*c1|c1=0.5*c0-0.5*c1,astats=measure_perchannel=RMS_level:measure_overall=none" -f null -

# Mono Opus 64k, same loudness as the stereo source
ffmpeg -i input.mp4 -vcodec libx265 -crf 28 -c:a libopus -b:a 64k -af "aresample=ochl=mono:rematrix_maxval=1" -tag:v hvc1 -movflags +faststart output.mp4

# Speed up 3x, video and audio
ffmpeg -i input.mp4 -filter_complex "[0:v]setpts=PTS/3[v];[0:a]atempo=1.5,atempo=2[a]" -map "[v]" -map "[a]" -vcodec libx265 -crf 28 -tag:v hvc1 -movflags +faststart output.mp4
```
More notes (manual install of FFmpeg, older commands): [OLD_README.md](OLD_README.md).

</details>

## 🔧 Development

```
ReduceVideoQuality.ps1            text mode, one video; the shared encoding functions live here
src/
  HEVCTranscoderGUI.template.ps1  the window
  HEVCTranscoderGUI.xaml          the window layout
  Merger.template.ps1             library merge (text mode, and the merge functions of the window)
  Build.ps1                       builds the two scripts below
HEVCTranscoderGUI.ps1             built: the window (one file, for the irm line)
Merger.ps1                        built: library merge in text mode (one file, for the irm line)
```

`Merger.ps1` and `HEVCTranscoderGUI.ps1` are built from the files in `src` by `src\Build.ps1`: it copies the shared functions from `ReduceVideoQuality.ps1` (and the merge functions into the window) into the templates, so every script stays a single file for the `irm` line. To change them, change `ReduceVideoQuality.ps1` or `src\*.template.ps1` / `src\HEVCTranscoderGUI.xaml`, then run:

```powershell
powershell -ExecutionPolicy Bypass -File src\Build.ps1
```

## 🙏 Credits

- [FFmpeg](https://ffmpeg.org), [x265](https://www.videolan.org/developers/x265.html), Intel Quick Sync Video.
- The window design (theme colours, styles, top bar) is based on [winutil](https://github.com/ChrisTitusTech/winutil) by Chris Titus Tech, MIT License, Copyright (c) 2022 CT Tech Group LLC. The license text is in the header of `HEVCTranscoderGUI.ps1`.

## 📄 License

[MIT](LICENSE)
