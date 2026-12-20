# FFmpeg HEVC Transcoder with PowerShell GUI

Make videos smaller with HEVC (H.265) on Windows: reduce the quality, make a video of exactly 180MB for WhatsApp, or speed up video and audio.
Or merge a whole library (a folder of videos, also in nested folders) into one HEVC file with a chapter for every video and the subtitles.
Runs on the Intel GPU (Quick Sync, `hevc_qsv`) when it can, and falls back to the CPU (`libx265`) when it cannot.

Scripts with the same options and the same ffmpeg commands:
- `HEVCTranscoderGUI.ps1`: a window (default), with the tab **Merge Library**
- `ReduceVideoQuality.ps1`: text mode in the terminal (CLI only)
- `Merger.ps1`: library merge in text mode (CLI only)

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

### Merge a library in text mode (CLI only)
Same as above, with this line. It asks for the library folder and the options in the terminal.
```
Set-ExecutionPolicy Bypass -Scope Process -Force; irm https://raw.githubusercontent.com/ankitT20/FFmpeg_HEVC_transcoder/refs/heads/main/Merger.ps1 | iex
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
- **Tabs:** the 4 options above, and **Merge Library** (see [Merge a library](#merge-a-library-tab-merge-library-mergerps1)).
- **Input video:** type or paste a path and press Enter, **Browse...**, or drag a video onto the window. The line below shows resolution, fps, codec, pixel format, duration, size, audio and HDR/SDR.
- **Output:** "Output folder will be: ..." with **Change...**, and the file name that will be used.
- **Encoder line:** where the encode runs and why (GPU, or CPU for 2-pass, Lossless, "CPU only", or a codec the GPU does not decode).
- **Progress:** percent, elapsed time, time left of the running step, ffmpeg speed. **Cancel** stops ffmpeg and deletes the unfinished output, `temp.mp4` and the x265 2-pass statistics files. **Show output** opens the folder with the file selected.
- **Log:** every ffmpeg command and the ffmpeg output.
- **Theme:** Auto (follows the Windows app theme), Dark, Light.
- **Settings (gear):** Encoder Auto (Intel GPU with CPU fallback) or CPU only; Remember my choices; installed and required FFmpeg version, Update FFmpeg now (needs administrator); About; GitHub page.
- Settings are saved in `%AppData%\HEVCTranscoder\settings.json`: theme, encoder and "Remember my choices" always, the output folder and the last used options only if "Remember my choices" is on.
- Differences to text mode: "Continue anyway?" for Lossless is a Yes/No dialog. If the GPU detection is not certain, the window does not ask "Prefer {GPU name}?" but uses the GPU if the test encode worked (choose CPU only in settings to avoid it).

## Merge a library (tab Merge Library, Merger.ps1)
Merges all videos of a folder and its subfolders into 8-bit HEVC MP4 (Lossless: the pixel format of the videos, for example 10-bit HDR stays 10-bit HDR): one file for the whole library, or one file per top-level folder (videos directly in the library folder then go into one file named after the library folder). In the window: choose the folder with **Browse...**, paste the path, or drag the folder onto the window.

![Merge Library tab: a course in 3 top-level folders, sped up 1.5x into one file per folder, videos in human order](screenshots/gui-merge.png)

**Order:** human order, not machine order: `1. 2. ... 9. 10.` (numbers are compared as numbers, letters without case). Files and subfolders of a folder are sorted together by name, so `1. Intro.mp4`, `2. Basics\`, `3. Outro.mp4` stay in this order. The list of videos in this order is shown before the merge starts. Hidden files and folders are skipped, folder links are not followed. Video files: `.mp4 .mkv .mov .m4v .webm .avi .wmv .flv .ts .m2ts .mts .mpg .mpeg`.

**Modes**
| Mode | What it makes | Runs on |
|---|---|---|
| Reduce quality | HEVC at the chosen quality (CRF), same as Reduce quality above | GPU with CPU fallback |
| Speed up | Video, audio, subtitles and chapters sped up by the ratio | GPU with CPU fallback |
| Target size (2-pass) | Each output file of the chosen size in MB (default 180). Video bitrate = MB x 8000 / duration in seconds (kbit/s), minus 128 for the audio (AAC 128k) | CPU only |
| Lossless | Every frame bit-identical to the decoded source, the audio is AAC. Only if all videos of a file have the same size, pixel shape, pixel format and SDR/HDR, and for "every frame kept" the same frame rate (otherwise the reason is shown, for example `different sizes: 1280x720 (147 videos), 1920x1080 (1 video)`). The size is estimated first, as above | CPU only |

The other options are the same as above (quality, preset, FPS, VFR type, audio), plus **Subtitles** (if any are found): No subtitles, Embedded in the MP4, Separate .vtt file, **Both** (default).

**Output**
- Name: the name of the library folder (or of the top-level folder), `.mp4`. If a file is in the way: `(1)`, `(2)`, ... (no file is overwritten).
- Folder: the folder that contains the library, or another folder (not inside the library).
- Size and frame rate: the most common of the videos. A video with another size, rotated, or with non-square pixels is scaled to fit, with black bars. FPS "Original" with different frame rates: the most common frame rate.
- HDR video is tone mapped to SDR (8-bit). If an output file has HDR video, the whole file is tagged BT.709 (the colours of HD SDR video, only the tags of the SDR videos change, not the pixels). Lossless keeps every pixel as it is.
- Audio: stereo, the sample rate of the videos if they all have the same one, otherwise 48 kHz. A video without audio gets silence, so the videos after it stay in sync. "AAC, original bitrate up to 320k" uses the highest bitrate of the videos.
- **Chapters:** one per video, title = folder + file name, for example `2. Basics / 10. Tenth`. Chapter times are in milliseconds, so a chapter starts within 1 ms of the first frame of its video.

**Subtitles**
- Found next to the video: `<video name>.vtt`, `.srt`, `.ass`, `.ssa`, or with a language, for example `1. Intro.en.vtt`. Also text subtitle tracks inside the videos (for example in MKV). A subtitle file that is not UTF-8 is read in the Windows ANSI code page (for example windows-1252).
- One merged subtitle per language: `en` and `eng` stay different languages, no language = `und`. A video without a subtitle of a language has no cues in it.
- Speed up: every cue time is divided by the ratio (also decimal ratios like 1.5x and 2.5x), rounded to the millisecond, so subtitles stay in sync with the sped-up video. A cue longer than its video is cut at the end of the video.
- **Separate .vtt file** (exact): `<output name>.vtt` for `und`, `<output name>.<language>.vtt` for the others. WebVTT keeps cue positions (`line:15%`), voice tags (`<v Name>`), `STYLE` and `REGION`. `.srt`, `.ass` and `.ssa` are converted to WebVTT by FFmpeg (ASS styles and positions are lost there).
- **Embedded in the MP4** (`mov_text`): text and times are kept; cue positions and voice tags are lost (mov_text has no such fields).

**How a merge works, and disk space**
1. Every video is encoded into its own part file in `<output name>.parts` next to the output (never in the system temp folder): HEVC video, and the audio as 16-bit FLAC (lossless, so the audio is encoded to AAC only once). Free space needed in the output folder: about the size of the output for the video parts, plus the FLAC audio (measured 0.33 Mbit/s, about 150 MB per hour, for spoken course videos; music needs more, at most 1.5 Mbit/s at 48 kHz).
2. The parts are joined: the video is copied (not encoded again), the audio is encoded to AAC, the chapters and subtitles are added. Then the parts folder is deleted.

- Cancel or Ctrl+C keeps the finished parts. Start the same merge again (same library and options) to continue: finished parts are used again, only the missing ones are encoded.
- All parts of one output file come from the same encoder (GPU or CPU): HEVC from `hevc_qsv` and `libx265` cannot be joined into one stream. If one video of a file needs the CPU (other size, rotated, non-square pixels, or a codec the GPU does not decode), the whole file is encoded on the CPU, and the reason is shown. If the GPU fails on a part, all parts of that file are encoded again on the CPU.
- Before joining, the HEVC headers of all parts are compared; if they differ, the merge stops with a message instead of writing a broken file.
- A part is exactly as long as its video (rounded down to the microsecond). So the last frame before a new video can be shown shorter than one frame time (a few milliseconds), and nothing drifts over hundreds of videos.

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

## Development
`Merger.ps1` and `HEVCTranscoderGUI.ps1` are built from the files in `src` by `src\Build.ps1`: it copies the shared functions from `ReduceVideoQuality.ps1` (and the merge functions into the window) into the templates, so every script stays a single file for the `irm` line. To change them, change `ReduceVideoQuality.ps1` or `src\*.template.ps1` / `src\HEVCTranscoderGUI.xaml`, then run:
```
powershell -ExecutionPolicy Bypass -File src\Build.ps1
```

## Credits
- [FFmpeg](https://ffmpeg.org), [x265](https://www.videolan.org/developers/x265.html), Intel Quick Sync Video.
- The window design (theme colours, styles, top bar) is based on [winutil](https://github.com/ChrisTitusTech/winutil) by Chris Titus Tech, MIT License, Copyright (c) 2022 CT Tech Group LLC. The license text is in the header of `HEVCTranscoderGUI.ps1`.

## License
[MIT](LICENSE)
