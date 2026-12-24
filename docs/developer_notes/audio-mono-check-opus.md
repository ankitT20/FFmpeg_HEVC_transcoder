# Audio: left/right check, mono, Opus, the fixed Audio list

All tools offer the same audio choices: `ReduceVideoQuality.ps1`, `Merger.ps1`, the window (`HEVCTranscoderGUI.ps1`), and on Linux `hevc-core.sh` with the TUI.
The left and right channels are compared in the background as soon as an input is chosen. Mono is offered only when they are the same.
The Audio list is one fixed list. Choices that do not fit the answers are disabled, never removed, so every item stays at the same place.

## Flow

```mermaid
flowchart TD
    A[Input chosen: video, or merge library after the scan] --> B{Has audio?}
    B -- no --> Z[-an]
    B -- yes --> C[Start the left/right check in the background<br/>Windows: runspace, Linux: hevc-core.sh check-audio]
    C --> D[User answers the other questions meanwhile]
    D --> E{Check done?}
    E -- no --> W[Window/TUI: Start waits, shows N%<br/>Text mode: waits with a progress bar]
    W --> E
    E -- yes --> F{Result}
    F -- mono source, 1 channel --> G[Mono lists, no question]
    F -- "same: correlation > 0.99" --> H[Ask: Left and right are the same. Use mono?]
    F -- different or failed --> I[Stereo lists]
    G --> J[Ask: Type of audio]
    H --> J
    I --> J
    J --> K[Audio: fixed list, only the choices of the rules can be picked,<br/>default = recommended]
    K --> L[Args: -c:a ... -b:a ...k plus the mix-down filter]
```

Size target modes (WhatsApp 180MB, the All-in-one 2-pass step, merge Target size) ask nothing about the audio:

```mermaid
flowchart LR
    A[Check result] --> B{Mono source, or same?}
    B -- yes --> C[Opus 64k mono<br/>video bitrate - 64]
    B -- no --> D[Opus 96k stereo<br/>video bitrate - 96]
```

## The measurement

| Item | Value |
|---|---|
| Filter | `pan=stereo\|c0=0.5*c0+0.5*c1\|c1=0.5*c0-0.5*c1,astats=measure_perchannel=RMS_level:measure_overall=none` |
| Meaning | channel 1 = mid M = (L+R)/2, channel 2 = side S = (L−R)/2, RMS over the whole track |
| Correlation | r = (M² − S²) / (M² + S²) = (1 − k) / (1 + k), k = 10^((side dB − mid dB) / 10) |
| Same | r > 0.99, so the side is more than 23 dB below the mid and a mono mix keeps > 99.5 % of the energy |
| Side `-inf` | r = 1 (identical channels, also digital silence) |
| Mid `-inf` | r = −1 (opposite phase) |
| 5.1 / 7.1 | measured on `aresample=ochl=stereo:rematrix_maxval=1` first, the same mix-down the encode uses |
| Progress | `-progress pipe:1` `out_time_us` / duration |

## Merge library rule

| Step | Rule |
|---|---|
| Rule 1 | allowed = floor(videos × 1 %). A video counts as "different" if r ≤ 0.99 or the check failed. As soon as more than "allowed" videos are different, the check stops (no time wasted on the rest) and the audio stays stereo |
| Rule 2 | if rule 1 passed: the average r must be above 0.98, else stereo |
| Mono videos | count as r = 1.0; all mono = the mono lists without a question |

## Audio rules

Fixed list (the same keys in PowerShell `Get-AudioChoiceList`, Rust `form::AUDIO_CHOICES` and bash `audio_choice`):

| # | Key | Text | Codec, bitrate |
|---|---|---|---|
| 1 | untouched | Untouched (original audio, not re-encoded) | copy (aac, mp3, ac3, eac3, opus only; others fall back to AAC up to 320k with a note) |
| 2 | aac-up-to-320 | AAC, original bitrate up to 320k | aac, min(original, 320) |
| 3 | aac-up-to-160 | AAC, original bitrate up to 160k | aac, min(original, 160) |
| 4-6 | aac-128 / aac-96 / aac-64 | AAC 128k / 96k / 64k | aac |
| 7-12 | opus-128 / 96 / 64 / 40 / 32 / 24 | Opus 128k ... 24k | libopus (VBR, the libopus defaults) |

| Type, channels | Enabled | Recommended |
|---|---|---|
| Mixed or music, stereo | untouched, aac-up-to-320, aac-128, opus-128, opus-96 | opus-96 |
| Mixed or music, mono | aac-up-to-160, aac-128, opus-128, opus-96, opus-64 | opus-64 |
| Human voice, stereo | untouched, aac-up-to-320, aac-128, aac-96, opus-40, opus-32 | opus-40 |
| Human voice, mono | aac-96, aac-64, opus-32, opus-24 | opus-32 |

Untouched is removed for Speed up, All in one and Merge (the audio is re-encoded there).

## Mix-down

| Case | Filter |
|---|---|
| Mono chosen (source has 2 or more channels) | `aresample=ochl=mono:rematrix_maxval=1` |
| Stereo, source has more than 2 channels (not Untouched) | `aresample=ochl=stereo:rematrix_maxval=1` |
| Speed up | the filter is appended after `atempo` in `-filter_complex` (an output fed by `-filter_complex` cannot also take `-af`) |
| Speed up and merge parts | `aresample=first_pts=0` in front: audio that starts later than its video (some MKV and WMV files) gets silence there, so it keeps its place. `atempo` does not make a late start time shorter, and the join of a merge ignores it |

`-ac 1` / `-ac 2` alone was not used: with float input encoders (aac) it made stereo→mono 3 dB louder and 5.1→stereo 7.7 dB louder in tests (peak −16.2 dB vs −23.6 dB with `rematrix_maxval=1`), so loud parts clip.

## Where it lives

| Part | Windows | Linux |
|---|---|---|
| List, rules, args | `ReduceVideoQuality.ps1` (`Get-AudioChoiceList`, `Get-AudioChoiceRules`, `Get-AudioArgs`, `Get-SizeTargetAudio`), copied into Merger and GUI by `src/Build.ps1` | `linux/tui/src/form.rs` (`AUDIO_CHOICES`, `audio_rules`), `hevc-core.sh` (`audio_choice`, `set_audio_args`) |
| Check | `Get-StereoCorrelation`, `Invoke-MonoCheck`, `Start-MonoCheck` (runspace + synchronized hashtable, ffmpeg via `System.Diagnostics.Process`), `Stop-MonoCheck` (`taskkill /T /F`: the Chocolatey shim starts the real ffmpeg as a child) | `hevc-core.sh check-audio <video>`: `channels`, `duration_us`, progress lines, `correlation`, `all_mono`, `same_left_right`, `text`; SIGTERM stops it |
| Text mode | `Read-ListChoice`: all items numbered, disabled ones in dark grey, a grey number is asked again | — |
| Window / TUI | `Set-AudioComboItems` (ComboBoxItem.IsEnabled, XAML trigger opacity 0.4), `Update-AudioFields`, `Update-MonoCheckUi`; Start disabled while checking, status line "Checking the audio ..." (`Get-IdleStatusText`), back to "Ready ..." when done | `app.rs`: Include audio, Use mono?, Type of audio, Audio (Left/Right skips disabled items), check text in the Video panel, Start waits |
| Remembered | MonoIndex, AudioTypeIndex, AudioCodec (key), the same for Merge | `include_audio`, `mono`, `audio_type`, `audio_key` in settings.txt |
| hevc-core.sh options | — | `--audio <key>` (default opus-96; `aac`, `aac128` kept as old names), `--mono yes\|no` |

A changed mono or type answer resets the Audio choice to "" (= the recommended one for the new answers).

## Tests

| Test | Where | Result |
|---|---|---|
| Function tests (speech r = 0.9994, 5.1 music r = 0.9877, mono, silence, merge early stop "1 of the first 3") | instabox, pwsh 7 | pass |
| Console Reduce / Speed up / WhatsApp, Merger reduce and target size | instabox, pwsh 7 | pass, Opus mono/stereo as expected, speed-up filter order right |
| `linux/tests/core_test.sh` (52 checks: new dry-run audio cases, check-audio on same / different / mono / 5.1 / no audio, mono encode keeps the peak level) | instabox, FFmpeg n9.1 | 52/52 |
| TUI in tmux: check text + %, Start blocked while checking, new video stops the old check, rules and reset to recommended, encode gives Opus 32k mono | instabox | pass |
| Window (WPF), Windows PowerShell 5.1 | Windows 11 | pass |
