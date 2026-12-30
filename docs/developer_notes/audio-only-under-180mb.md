# WhatsApp 180MB: only the audio is re-encoded

A video just above 180 MB (example: 181.2 MB, 3:02, HEVC, AAC 130k) does not need a 2-pass encode. A smaller audio is enough, the
video is copied. Mode Normal only; Detailed and Input File Size always encode the video.

```mermaid
flowchart TD
    A[video chosen, mode Normal] --> B{180 MB or more, playable video, audio bitrate known?}
    B -->|no| P[2-pass, all video options]
    B -->|yes| C{fits with Opus 96k, else 64k? Without audio: fits without it?}
    C -->|no| P
    C -->|yes| D[only Include audio is asked]
    D --> E["-c:v copy, new audio"]
    E --> F{under 180 MB?}
    F -->|yes| G[done]
    F -->|no, or ffmpeg failed| P2[delete the output, 2-pass with the current options]
```

| Rule | Value |
|---|---|
| Limit | 180 x 1024 x 1024 bytes, the same as "under 180MB" of the mode Detailed |
| Size math | file - old audio (kbit/s x 125 x s) + new audio x 1.05 (Opus bitrates are an average) |
| Audio | Opus 96k stereo, else 64k stereo; 64k mono if left and right are the same |
| Video that is copied | H.264 8-bit, HEVC 8/10-bit, AV1 8/10-bit, all 4:2:0; HEVC gets the tag `hvc1` |

| Part | Where |
|---|---|
| Decision | `Get-AudioOnlyKbps` (Windows), `set_audio_only` (hevc-core.sh); the probe prints `audio_only_kbps` and `audio_only_none` |
| Encode | `AudioOnlyCommand` in `Invoke-TranscodeJob` (window), `Invoke-AudioOnlyEncode` (text mode), `encode_audio_only` (Linux) |
| Form | `Update-OptionFields` (window), `is_audio_only` in `app.rs` (Linux app) |

In text mode the check assumes "With audio"; the video that fits only without audio gets the normal questions.

## The video is under 180 MB already

Mode Normal shows a warning in red: try uploading the file directly. Nothing is blocked, because WhatsApp may not accept the format.
Text: `Get-Under180Text` (Windows), `under_180_text` in `app.rs` (Linux app).

## Tests

| What | Where | Result |
|---|---|---|
| `core_test.sh`, `merge_test.sh`, `tui_test.sh` | Linux, FFmpeg 9.1 | 165 / 165, 100 / 100, 157 / 157 |
| Real HEVC file of 189785153 bytes (181.0 MB), 3:02, AAC 129k | `core_test.sh` | 187843785 bytes (179.1 MB), video frames identical |
| Windows scripts, window logic and text mode | PowerShell 7 on Linux, controls replaced by simple objects | 109 / 109 |

In the real window on Windows a 181.2 MB file became 179.8 MB (audio only). Not tested there: the warning.
