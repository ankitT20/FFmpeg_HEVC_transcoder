# FFmpeg HEVC Transcoder with PowerShell GUI

Make videos smaller with HEVC (H.265) on Windows: reduce the quality, make a video of exactly 180MB for WhatsApp, or speed up video and audio.
Runs on the Intel GPU (Quick Sync, `hevc_qsv`) when it can, and falls back to the CPU (`libx265`) when it cannot.

Two scripts with the same options and the same ffmpeg commands:
- `HEVCTranscoderGUI.ps1`: a window (default)
- `ReduceVideoQuality.ps1`: text mode in the terminal (CLI only)

![HEVC Transcoder, dark theme, speeding up a screen recording on the Intel GPU](screenshots/gui-dark.png)

<details>
<summary>Light theme</summary>

![HEVC Transcoder, light theme, Reduce quality](screenshots/gui-light.png)

</details>

## Quick start
1. Open **PowerShell as administrator** (Windows key, type `powershell`, right-click, *Run as administrator*).
2. Paste this line and press Enter:
```
Set-ExecutionPolicy Bypass -Scope Process -Force; irm https://raw.githubusercontent.com/ankitT20/FFmpeg_HEVC_transcoder/refs/heads/main/HEVCTranscoderGUI.ps1 | iex
```
3. The terminal installs or updates FFmpeg if needed and detects the GPU, then the window opens. Keep the terminal open while you use the window, it shows messages.

> [!TIP]
> Administrator rights are only needed to install or update FFmpeg. Windows blocks drag and drop into programs that run as administrator, so in an administrator PowerShell use **Browse...** or paste the path. Once FFmpeg is installed you can run the same line in a normal PowerShell, then drag and drop works too.

### Text mode (CLI only)
Same as above, with this line. It asks the same questions in the terminal, the output is saved in the current folder.
```
Set-ExecutionPolicy Bypass -Scope Process -Force; iex ((New-Object System.Net.WebClient).DownloadString('https://raw.githubusercontent.com/ankitT20/FFmpeg_HEVC_transcoder/refs/heads/main/ReduceVideoQuality.ps1'))
```

## Requirements
- Windows 10 or 11 with Windows PowerShell 5.1 (built in). If started from PowerShell 7, the window script starts itself again in Windows PowerShell.
- FFmpeg (`ffmpeg-full` from Chocolatey). Installed automatically if missing, and updated automatically if it is older than `$REQUIRED_FFMPEG_VER` at the top of each script (currently 9.1). Installing and updating need an administrator PowerShell.
- Intel GPU with Quick Sync: optional, it makes the encode faster. Developed and tested on an Intel Core i7-1165G7 (Iris Xe), aimed at Intel laptops from 11th generation (i3-1115G4) on. Without a usable Intel GPU everything runs on the CPU.

## What it does
| Tab / menu option | What it makes | Runs on |
|---|---|---|
| Reduce quality (1) | HEVC at the chosen quality (CRF), or lossless | GPU with CPU fallback. Lossless: CPU |
| WhatsApp 180MB (2) | 2-pass encode to exactly 180MB, the largest video WhatsApp sends without "send as document" | CPU only (only 2-pass hits the size exactly) |
| Speed up (3) | Speeds up video and audio by the ratio | GPU with CPU fallback |
| All in one (4) | Speed up, then a 2-pass encode to 180MB if the sped-up video is over 180MB | Speed up: GPU with CPU fallback. 2-pass: CPU |

### Options
In the window these are lists, in text mode they are questions in this order. Enter = default.

| Option | Choices | Used in |
|---|---|---|
| Speed up ratio | 1.25x, 1.5x, 1.75x, **2x** (default), 2.25x, 2.5x, 2.75x, 3x, 3.5x, 4x, 4.5x, 5x, 5.5x, 6x, 6.5x, 7x, 8x, 9x, 10x, 15x, 20x. From 7x the output is without audio. | 3, 4 |
| Video quality | **Good (CRF 28)**, Normal (CRF 32), Low (CRF 35), Lossless, Custom CRF (1 to 51) | 1 (all), 3 and 4 (Good, Normal, Low) |
| HDR (only for HDR10/PQ or HLG video) | **Keep HDR, output 10-bit HEVC**, Convert to SDR with tone mapping, output 8-bit HEVC | 1 (not for Lossless), 2, 3, 4 |
| Preset | **Medium**, Slow | all |
| FPS | **Original**, 60 (original kept if lower), 30, 24, VFR, VFR cap to 60 / 30 / 24 | all |
| VFR type (only after a VFR choice) | **Movie**, Screen recording | all |
| FPS for Lossless | **Original (every frame kept)**, Max 60 / 30 / 24 (frames are only dropped, never duplicated) | 1 (Lossless) |
| Include audio (only if the video has audio, and below 7x) | **With audio**, Without audio | all |
| Audio | Untouched (copied, not re-encoded), **AAC, original bitrate up to 320k**, AAC 128k | 1 (all), 3 and 4 (AAC only: the audio is sped up, so it is re-encoded) |

Option 2 and the 2-pass step of option 4 always use AAC 128k, because the 180MB math subtracts 128 kbit/s for the audio.

## Details
**Output**
- HEVC in MP4 with `-tag:v hvc1` (plays on Apple devices) and `-movflags +faststart` (starts playing before the whole file is downloaded).
- Name: `<input name>_output.mp4`, or `_output(1).mp4`, `_output(2).mp4`, ... if the name exists.
- Folder: window: the folder of the input video, or the folder chosen with **Change...**. Text mode: the current folder.
- 8-bit, except: HDR video with "Keep HDR" (10-bit Main 10, HDR metadata kept), and Lossless of a 10-bit video (the source pixel format is kept, a conversion would not be lossless).

**GPU (full QSV transcode)**
- Decoding, filters and encoding all run on the Intel GPU. Quality: `-global_quality` = CRF + 1.
- Only for H.264, HEVC, MPEG-2, VP9 and AV1 video. Other video (for example MPEG-4/DivX/Xvid, WMV, ProRes) uses the CPU.
- If the GPU encode fails (ffmpeg error, or the output has no video frames), the unfinished file is deleted and the encode runs again on the CPU (`libx265`).
- Preset Slow: on Intel GPUs `hevc_qsv` gives exactly the same output for `slow` and `medium`, so Slow sends `-preset veryslow` to the GPU (about 30-50% more time, measured). On the CPU, `libx265` `slow` takes about 70-120% more time (measured).

**FPS and VFR**
- VFR keeps a variable frame rate (`-fps_mode vfr`) and removes repeated frames with the `mpdecimate` filter. "VFR cap to N" first limits the video to N frames per second (`fps=N`).
- VFR type **Movie** (default): `mpdecimate=hi=0:lo=0:frac=0`, only frames that are exactly the same as the previous one are removed, real motion is never removed. Example (3:29 screen recording, VFR cap to 30): 5645 frames instead of 6270.
- VFR type **Screen recording**: `mpdecimate` with FFmpeg's default thresholds. Also frames that are nearly the same as the previous one are removed, for example a still screen with a blinking cursor. Same example: 537 frames.
- VFR on the GPU uses `-bf 0` (no B-frames). With B-frames `hevc_qsv` writes decode timestamps for a constant frame rate; with uneven frame gaps ffmpeg then moves frames to other times ("Non-monotonic DTS"). Without B-frames every frame keeps its exact timestamp. The file can be larger or smaller than with B-frames (measured: +41% and -6%).

**Speed up**
- Video: `setpts=PTS/<ratio>`, exact for every ratio.
- Audio: `atempo`, chained so that no single `atempo` is above 2 (FFmpeg skips audio samples above 2), for example 3x = `atempo=1.5,atempo=2`.

**Lossless**
- `libx265` with `-x265-params lossless=1` on the CPU: every frame is bit-identical to the decoded source.
- Lossless keeps also the compression artifacts of a normal (lossy) video, so the output is often **larger** than the input. Before encoding, the size is estimated with short test encodes (no file is written). If the output may not be smaller than the input, it asks "Continue anyway?" (default No).

**WhatsApp 180MB (2-pass)**
- Video bitrate = 1440000 / duration in seconds (kbit/s), minus 128 for the audio. Pass 1 writes only the x265 statistics files, pass 2 writes the video.
- Option 4 writes the sped-up video to `temp.mp4` in the output folder (never the system temp folder) and deletes it at the end.

## The window
- **Tabs:** the 4 options above.
- **Input video:** type or paste a path and press Enter, **Browse...**, or drag a video onto the window. The line below shows resolution, fps, codec, pixel format, duration, size, audio and HDR/SDR.
- **Output:** "Output folder will be: ..." with **Change...**, and the file name that will be used.
- **Encoder line:** where the encode runs and why (GPU, or CPU for 2-pass, Lossless, "CPU only", or a codec the GPU does not decode).
- **Progress:** percent, elapsed time, time left of the running step, ffmpeg speed. **Cancel** stops ffmpeg and deletes the unfinished output, `temp.mp4` and the x265 2-pass statistics files. **Show output** opens the folder with the file selected.
- **Log:** every ffmpeg command and the ffmpeg output.
- **Theme:** Auto (follows the Windows app theme), Dark, Light.
- **Settings (gear):** Encoder Auto (Intel GPU with CPU fallback) or CPU only; Remember my choices; installed and required FFmpeg version, Update FFmpeg now (needs administrator); About; GitHub page.
- Settings are saved in `%AppData%\HEVCTranscoder\settings.json`: theme, encoder and "Remember my choices" always, the output folder and the last used options only if "Remember my choices" is on.
- Differences to text mode: "Continue anyway?" for Lossless is a Yes/No dialog. If the GPU detection is not certain, the window does not ask "Prefer {GPU name}?" but uses the GPU if the test encode worked (choose CPU only in settings to avoid it).

## Manual FFmpeg commands
The basic commands behind the options (the scripts add the GPU, HDR, FPS and audio options described above):
```
# Reduce quality, CRF 28 (higher CRF = smaller file, lower quality, range 0 to 51)
ffmpeg -i input.mp4 -vcodec libx265 -crf 28 -tag:v hvc1 -movflags +faststart output.mp4

# Same on the Intel GPU (full QSV transcode)
ffmpeg -hwaccel qsv -hwaccel_output_format qsv -i input.mp4 -vf "vpp_qsv=format=nv12" -vcodec hevc_qsv -global_quality 29 -tag:v hvc1 -movflags +faststart output.mp4

# Lossless
ffmpeg -i input.mp4 -vcodec libx265 -x265-params lossless=1 -tag:v hvc1 -movflags +faststart output.mp4

# 180MB in 2 passes (example: 600 s video -> 1440000 / 600 = 2400 kbit/s, minus 128 for the audio = 2272k)
ffmpeg -y -i input.mp4 -c:v libx265 -b:v 2272k -x265-params pass=1 -an -f null NUL
ffmpeg -i input.mp4 -c:v libx265 -b:v 2272k -x265-params pass=2 -c:a aac -b:a 128k -tag:v hvc1 -movflags +faststart output.mp4

# Speed up 3x, video and audio
ffmpeg -i input.mp4 -filter_complex "[0:v]setpts=PTS/3[v];[0:a]atempo=1.5,atempo=2[a]" -map "[v]" -map "[a]" -vcodec libx265 -crf 28 -tag:v hvc1 -movflags +faststart output.mp4
```
More notes (manual install of FFmpeg, older commands): [OLD_README.md](OLD_README.md).

## Credits
- [FFmpeg](https://ffmpeg.org), [x265](https://www.videolan.org/developers/x265.html), Intel Quick Sync Video.
- The window design (theme colours, styles, top bar) is based on [winutil](https://github.com/ChrisTitusTech/winutil) by Chris Titus Tech, MIT License, Copyright (c) 2022 CT Tech Group LLC. The license text is in the header of `HEVCTranscoderGUI.ps1`.

## License
[MIT](LICENSE)
