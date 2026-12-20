# FFmpeg_whatsapp
PowerShell HEVC (H.265) transcoder using FFmpeg: reduce video size and quality, make a video of exactly 180MB for WhatsApp, speed up video+audio.  
Uses the Intel GPU (hevc_qsv) when available, with fallback to the CPU (libx265).  
## Requirements:  
- Windows with PowerShell 5.1 (built in)
- ```FFmpeg```: the script installs it (via Chocolatey) if it is missing, and updates it if it is older than ```$REQUIRED_FFMPEG_VER``` (top of the script, currently 9.1). Installing/updating needs an administrative PowerShell.
- Intel GPU: optional (faster). Without it, everything runs on the CPU.

### Run
1. Open an **administrative PowerShell** *(press Windows key, search powershell and right-click Run as administrator)*
2. Run the following *(right click on terminal for paste or Ctrl+V)*: 
```
Set-ExecutionPolicy Bypass -Scope Process -Force; iex ((New-Object System.Net.WebClient).DownloadString('https://raw.githubusercontent.com/ankitT20/FFmpeg_whatsapp/refs/heads/main/ReduceVideoQuality.ps1'))
```
<!-- If you want to install yt-dlp: ```choco install yt-dlp``` -->
### Manual Method (NOT RECOMMENDED)  
<details>
<summary>Click to see the process</summary>
<!-- ### Download ffmpeg via Official website: 
[FFmpeg download website for windows](https://www.gyan.dev/ffmpeg/builds/#release-builds)  
[Direct Download link](https://www.gyan.dev/ffmpeg/builds/ffmpeg-release-full.7z) use [7-Zip](https://www.7-zip.org) for extraction.
ffmpeg.exe will be inside ```bin``` folder, copy the folder path including bin.  
Search Environment Variables open ```Edit the system environment variables```, Go to Environment Variables, Under System variables(bottom box), double click ```Path```, click New, paste folder path, click ok, ok.  
### Instructions to run ReduceVideoQuality.ps1:
1. Download ReduceVideoQuality.ps1 file *from github*
>    - *OR  Download Repository as Zip and Extract*
>    - *OR ```git clone https://github.com/ankitT20/FFmpeg_whatsapp.git```*
2. Ensure *ReduceVideoQuality.ps1* and input video file are all in same directory/*folder*.
3. Right click *ReduceVideoQuality.ps1*, click **Run with PowerShell**.
>    - *OR Open PowerShell, navigate to the directory containing the script, and run it using ```.\ReduceVideoQuality.ps1```.*
4. Follow the prompts to provide the filename and select options.  
> [!NOTE]
> If running scripts is dissabled on your system, search powershell, *Right click and 'Run as Administrator'*, and run the following:  ```Set-ExecutionPolicy Bypass -Scope Process```  
> [!TIP]
> After work is completed: ```Set-ExecutionPolicy -ExecutionPolicy Undefined```  
> To view all policy: ```Get-ExecutionPolicy -List```   -->
<h3>Download ffmpeg via Official website:</h3>
<p><a href="https://www.gyan.dev/ffmpeg/builds/#release-builds">FFmpeg download website for windows</a><br><a href="https://www.gyan.dev/ffmpeg/builds/ffmpeg-release-full.7z">Direct Download link</a> use <a href="https://www.7-zip.org">7-Zip</a> for extraction.
ffmpeg.exe will be inside <code>bin</code> folder, copy the folder path including bin.<br>Search Environment Variables open <code>Edit the system environment variables</code>, Go to Environment Variables, Under System variables(bottom box), double click <code>Path</code>, click New, paste folder path, click ok, ok.  </p>
<h3>Instructions to run ReduceVideoQuality.ps1:</h3>
<ol>
<li>Download ReduceVideoQuality.ps1 file <em>from github</em><blockquote>
<ul>
<li><em>OR  Download Repository as Zip and Extract</em></li>
<li><em>OR <code>git clone https://github.com/ankitT20/FFmpeg_whatsapp.git</code></em></li>
</ul>
</blockquote>
</li>
<li>Ensure <em>ReduceVideoQuality.ps1</em> and input video file are all in same directory/<em>folder</em>.</li>
<li>Right click <em>ReduceVideoQuality.ps1</em>, click <strong>Run with PowerShell</strong>.<blockquote>
<ul>
<li><em>OR Open PowerShell, navigate to the directory containing the script, and run it using <code>.\ReduceVideoQuality.ps1</code>.</em></li>
</ul>
</blockquote>
</li>
<li>Follow the prompts to provide the filename and select options.</li>
</ol>
<blockquote>
<p>[!NOTE] 
If running scripts is dissabled on your system, search powershell, <em>Right click and &#39;Run as Administrator&#39;</em>, and run the following:  <code>Set-ExecutionPolicy -Scope Process Bypass</code>, to Enable for user <code>Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
</code>  </p>
<!-- Set-ExecutionPolicy Bypass -Scope Process -->
<p>[!TIP] 
After work is completed: ```Set-ExecutionPolicy -ExecutionPolicy Undefined```  
To view all policy: <code>Get-ExecutionPolicy -List</code>  </p>
</blockquote>

</details>

# What the script does
At start it prints ```WELCOME TO HEVC Transcoder output is tuned 8-bit HEVC.```, then:
1. installs Chocolatey and ```ffmpeg-full``` if missing, updates FFmpeg only if it is older than ```$REQUIRED_FFMPEG_VER```
2. detects the Intel GPU, e.g. ```Using Intel(R) Iris(R) Xe Graphics with hevc_qsv codec, with fallback to libx265```  
   (if the detection is not certain, it asks ```Prefer {GPU name}? (Y/n)``` after you select an option)
3. asks for the video file name (```.mp4``` is added if there is no extension)

### Menu
| Option | What it does | Runs on |
|---|---|---|
| 1. For Reducing video quality | HEVC at the chosen quality (CRF), or lossless | GPU, CPU fallback. Lossless: CPU |
| 2. For WHATSAPP highest quality video 180MB limit | 2-pass encode to exactly 180MB | CPU only (only 2-pass hits the size exactly) |
| 3) Speed up Video+Audio | speeds up video and audio by the ratio (2 = 2x) | GPU, CPU fallback |
| 4) ALL IN ONE | speed up, then 2-pass to 180MB if the result is over 180MB | speed-up: GPU, CPU fallback. 2-pass: CPU |

### Questions (in this order, Enter = default)
| Question | Choices | Asked in option |
|---|---|---|
| Speed up ratio | a number, e.g. 2 for 2x | 3, 4 |
| Video quality | 1. Good (CRF 28, default), 2. Normal (CRF 32), 3. Low (CRF 35), 4. Lossless, 5. Custom CRF (1 to 51) | 1 (all), 3 and 4 (1 to 3) |
| HDR (only if the video is HDR10/PQ or HLG) | 1. Keep HDR, output 10-bit HEVC (default), 2. Convert to SDR with tone mapping, output 8-bit HEVC | 1 (not for lossless), 2, 3, 4 |
| Preset | 1. Medium (default), 2. Slow | all |
| FPS | 1. Original (default), 2. 60 (original kept if lower), 3. 30, 4. 24, 5. VFR, 6./7./8. VFR cap to 60/30/24 | all |
| FPS (lossless) | 1. Original (every frame kept, default), 2./3./4. Max 60/30/24 (frames are only dropped, never duplicated) | 1 (lossless) |
| Include audio (skipped if the video has no audio) | 1. With audio (default), 2. Without audio | all |
| Audio | 1. Untouched (copied, not re-encoded), 2. AAC, original bitrate up to 320k (default), 3. AAC 128k | 1 (all), 3 and 4 (AAC only, the audio speed changes so it must be re-encoded) |

Option 2 and the 2-pass step of option 4 always use AAC 128k (the 180MB math subtracts 128).

### Details
- **Output:** HEVC in MP4, ```-tag:v hvc1``` (plays on Apple devices) and ```-movflags +faststart``` (starts playing before the whole file is loaded).  
  Saved as ```<input name>_output.mp4``` (```_output(1).mp4```, ... if it exists) in the current folder.
- **8-bit:** the output is 8-bit, except:
  - an HDR video when you choose "Keep HDR" (10-bit)
  - Lossless of a 10-bit video (the source format is kept)
- **GPU (full QSV transcode):** decode, filters and encode run on the Intel GPU.
  - GPU quality is ```-global_quality``` = CRF + 1.
  - If the GPU encode fails, the unfinished output file is deleted and the encode runs again on the CPU (libx265).
- **Slow preset:** CPU uses libx265 ```slow```, about 70-120% more time (measured). On Intel GPUs hevc_qsv ```slow``` gives exactly the same output as ```medium```, so the GPU gets ```veryslow```, about 30-50% more time (measured).
- **VFR cap to N:** ```fps=N,mpdecimate=hi=0:lo=0:frac=0``` + ```-fps_mode vfr```. At most N frames per second, and frames that are exactly the same as the previous one are removed, so the output stays variable frame rate.
- **Lossless:** libx265 ```lossless=1``` on the CPU, every frame is bit-identical to the source.
  - Before encoding, the script estimates the output size with a short test encode (no file is written).
  - If the output may not be smaller than the input, it asks ```Continue anyway? (y/N)```.
  - Lossless of a normal (lossy) video, e.g. from a phone, camera or screen recorder, is usually **larger** than the input: it keeps every pixel exactly, also the compression artifacts.
- **Option 4 temporary file:** ```temp.mp4``` in the current folder (not the system temp folder), deleted at the end.

# Documentation
Manual FFmpeg commands (notes). These are the basic commands; the script adds the options described in "What the script does" above.
## For Reducing video quality
> [!TIP]
> Similar to x264, the x265 encoder has 2 rate control algorithms:  
> Constant Rate Factor (CRF)  
> 2-pass target bitrate  
### higher crf means reduced quality , range is 0 to 51
```
ffmpeg -i input.mp4 -vcodec libx265 -crf 28 output.mp4
ffmpeg -i input.mp4 -vcodec libx265 -crf 23 output.mp4
ffmpeg -i input.mp4 -c:v libx265 -crf 26 -preset fast -c:a aac -b:a 128k output.mp4
```
default crf value of libx265 is 28 (x264: 23), and libx265 is HEVC (*High Efficiency Video Coding*) , for x264 [refer](https://unix.stackexchange.com/questions/28803/how-can-i-reduce-a-videos-size-with-ffmpeg)

### for lossless
```
ffmpeg -i input.mp4 -vcodec libx265 -x265-params lossless=1 output.mp4
```
verify using console output - x265 [info]: Rate Control                        : Lossless


# For WHATSAPP higgest quality video 180MB limit, without sending as document.
As of 14 May 2025: (Android WhatsApp V2.25.14.76) HD LIMIT: 180MB, SD LIMIT: 67MB
### Two-Pass Encoding
## for 180MB video
calculate bitrate  
1440000 / 349 = 4126  
180(desired file size) * 8(byte to bit) * 1000(MB to KB) / 349(**duration of video in seconds**) = 4126 (do multiplication first)  
4126 - 128 kBit/s (desired audio bitrate) = 3998 kBit/s video bitrate
```
ffmpeg -y -i input.mp4 -c:v libx265 -b:v 3998k -x265-params pass=1 -an -f null NUL && ^
ffmpeg -i input.mp4 -c:v libx265 -b:v 3998k -x265-params pass=2 -c:a aac -b:a 128k output.mp4
```
## for 180MB video without audio
calculate bitrate  
180 * 8000 / 349 = 4126  
180(desired file size) * 8(byte to bit) * 1000(MB to KB) / 349(**duration of video in seconds**) = 4126 (do multiplication first)  
1440000 / [duration of video in seconds]
```
ffmpeg -y -i input.mp4 -c:v libx265 -b:v 4126k -x265-params pass=1 -an -f null NUL && ^
ffmpeg -i input.mp4 -c:v libx265 -b:v 4126k -x265-params pass=2 -an output_180MB.mp4
```
### for 180MB video without audio with Framerate of 30FPS
```
ffmpeg -y -i input.mp4 -c:v libx265 -b:v 4126k -r 30 -x265-params pass=1 -an -f null NUL && ^
ffmpeg -i input.mp4 -c:v libx265 -b:v 4126k -r 30 -x265-params pass=2 -an output_180MB.mp4
```
[Refrence](https://trac.ffmpeg.org/wiki/Encode/H.265#Ratecontrolmodes)  

## Speed up video and audio at the same time:
> Using a complex filtergraph (without ```-c:v```, ffmpeg uses its default encoder and quality; the script encodes HEVC at the chosen quality),  
> setpts value = 1 / ratio, rounded to 3 decimals (as the script does), for 3x: 
```
ffmpeg -i input.mp4 -filter_complex "[0:v]setpts=0.333*PTS[v];[0:a]atempo=3.0[a]" -map "[v]" -map "[a]" output.mp4
```
> For 2x: ```ffmpeg -i input.mp4 -filter_complex "[0:v]setpts=0.5*PTS[v];[0:a]atempo=2.0[a]" -map "[v]" -map "[a]" output.mp4```  

### Slow Down video and audio at the same time:
> raw bitstream method
```
ffmpeg -fflags +genpts -r 15 -i raw.h264 -i input.mp4 -map 0:v -c:v copy -map 1:a -af atempo=0.5 -movflags faststart output.mp4
```
[Refrence](https://trac.ffmpeg.org/wiki/How%20to%20speed%20up%20/%20slow%20down%20a%20video)  

## Speed Up or Slow Down a Video(without audio)  
> For 3x speed (LOW QUALITY) (to slow PTS*3)  
```ffmpeg -i 'input.mp4' -filter:v "setpts=PTS/3,fps=60" -an output.mp4```  
> For 3x speed (lossless) where 0.333 is 1/3 in decimal representation. *(this will create a video with 3x the original frame rate, e.g. 30fps becomes 90fps, so -r 30 is MANDATORY afterwords)*  
```ffmpeg -itsscale 0.333 -i 'input.mp4' -c copy -an fast.mp4```  
  
## Change framerate  
> Change framerate without re-encoding *(won't reduce file size to 180MB afterwards, but still -r 30 is MANDATORY if using reduce size commands)*:  ```(./ffmpeg -y -i input.mp4 -an -c copy -f h264 seeing_noaudio.h264) ; (./ffmpeg -y -r 30 -i seeing_noaudio.h264 -an -c copy fps.mp4)```  
  
> [!TIP]
> All links are saved at Internet Archive [Wayback Machine](https://web.archive.org)
