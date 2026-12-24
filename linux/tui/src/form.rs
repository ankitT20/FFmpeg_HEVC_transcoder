// The choices of the tabs with one video (Reduce File Size, Reduce with Speed Up, WhatsApp 180MB): the same lists, texts
// and defaults as the Windows scripts, and how each choice becomes an option of the backend (core/hevc-core.sh --help).

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Codec {
    Hevc,
    Av1,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Quality {
    Good,
    Normal,
    Low,
    Lossless,
    Custom,
}

pub const CODEC_CHOICES: [(&str, Codec); 2] = [
    ("HEVC (H.265)", Codec::Hevc),
    ("AV1 (newer: older phones and TVs may not play it)", Codec::Av1),
];

// Video quality: HEVC CRF 28 / 32 / 35 (x265), AV1 CRF 35 / 45 / 55 (SVT-AV1); Lossless only for HEVC
pub fn quality_choices(codec: Codec) -> Vec<(&'static str, Quality)> {
    match codec {
        Codec::Hevc => vec![
            ("Good (Recommended, CRF 28)", Quality::Good),
            ("Normal (CRF 32)", Quality::Normal),
            ("Low (CRF 35)", Quality::Low),
            ("Lossless", Quality::Lossless),
            ("Custom CRF", Quality::Custom),
        ],
        Codec::Av1 => vec![
            ("Good (Recommended, CRF 35)", Quality::Good),
            ("Normal (CRF 45)", Quality::Normal),
            ("Low (CRF 55)", Quality::Low),
            ("Custom CRF", Quality::Custom),
        ],
    }
}

// Reduce with Speed Up and WhatsApp detailed offer Good / Normal / Low only (as the Windows window)
pub fn speed_up_quality_choices(codec: Codec) -> Vec<(&'static str, Quality)> {
    quality_choices(codec).into_iter().filter(|choice| matches!(choice.1, Quality::Good | Quality::Normal | Quality::Low)).collect()
}

// Mode of WhatsApp 180MB (text, --whatsapp-mode of the backend)
pub const WHATSAPP_MODE_CHOICES: [(&str, &str); 3] = [
    ("Normal (2-pass to 180MB)", "normal"),
    ("Detailed (choose speed up, quality and audio, then 180MB)", "detailed"),
    ("Input File Size (type the target size in MB, 2-pass)", "size"),
];

// Resolution, asked only for a video above 1080p (--resolution of the backend); the text of the second one starts with the
// size of the video (App::field_value)
pub const RESOLUTION_CHOICES: [(&str, &str); 2] = [("Keep original (no change)", "original"), ("to 1080p (default)", "1080p")];
pub const DEFAULT_RESOLUTION: usize = 1;

// Above 1080p: the shorter side has more than 1080 pixels (same rule as size_1080p in hevc-core.sh)
pub fn above_1080p(width: &str, height: &str) -> bool {
    matches!((width.parse::<u32>(), height.parse::<u32>()), (Ok(width), Ok(height)) if width.min(height) > 1080)
}

// Speed-up ratios, same list as Get-SpeedUpRatioList on Windows (the --ratio values of the backend); default 2x
pub const RATIO_CHOICES: [&str; 21] = [
    "1.25", "1.5", "1.75", "2", "2.25", "2.5", "2.75", "3", "3.5", "4", "4.5", "5", "5.5", "6", "6.5", "7", "8", "9", "10", "15", "20",
];
pub const DEFAULT_RATIO_INDEX: usize = 3;

// Merge Library: the questions of Merger.ps1 as lists (same order and texts as the Windows window; "Reduce quality" says
// "the chosen quality" instead of "HEVC", because the Codec field can be AV1). (text, --mode of hevc-core.sh merge)
pub const MERGE_MODE_CHOICES: [(&str, &str); 4] = [
    ("Reduce quality (at the chosen quality, CRF)", "reduce"),
    ("Speed up (video, audio, subtitles and chapters)", "speedup"),
    ("Target size (2-pass, CPU only)", "target-size"),
    ("Lossless (CPU only, HEVC)", "lossless"),
];
pub const MERGE_SUBTITLE_CHOICES: [(&str, &str); 4] = [
    ("No subtitles", "none"),
    ("Embedded in the MP4 (positions and voice tags are lost)", "embed"),
    ("Separate .vtt file next to the MP4 (exact)", "separate"),
    ("Both (recommended)", "both"),
];
pub const DEFAULT_MERGE_SUBTITLES: usize = 3;

// From 7x the sped-up video is without audio (Test-SpeedUpWithoutAudio on Windows)
pub fn ratio_without_audio(index: usize) -> bool {
    RATIO_CHOICES[index].parse::<f64>().map(|ratio| ratio >= 7.0).unwrap_or(false)
}

// "2x (default)", "7x (no audio)", as the Windows list shows them
pub fn ratio_text(index: usize) -> String {
    let mut text = format!("{}x", RATIO_CHOICES[index]);
    if index == DEFAULT_RATIO_INDEX {
        text.push_str(" (default)");
    }
    if ratio_without_audio(index) {
        text.push_str(" (no audio)");
    }
    text
}

// Highest custom CRF: x265 0-51, SVT-AV1 0-63 (ffmpeg-codecs documentation)
pub fn max_crf(codec: Codec) -> u32 {
    match codec {
        Codec::Hevc => 51,
        Codec::Av1 => 63,
    }
}

// Preset: "slow" is SVT-AV1 preset 4 for AV1 (medium = 6); the HEVC time was measured on Windows (i7-1165G7, libx265)
pub fn preset_choices(codec: Codec) -> [(&'static str, &'static str); 2] {
    match codec {
        Codec::Hevc => [
            ("Medium (default, recommended)", "medium"),
            ("Slow (about 70-120% more time)", "slow"),
        ],
        Codec::Av1 => [
            ("Medium (default, recommended, SVT-AV1 preset 6)", "medium"),
            ("Slow (SVT-AV1 preset 4, takes longer)", "slow"),
        ],
    }
}

pub fn hdr_choices(codec: Codec) -> [(&'static str, &'static str); 2] {
    match codec {
        Codec::Hevc => [
            ("Keep HDR, output 10-bit HEVC", "keep"),
            ("Convert to SDR with tone mapping, output 8-bit HEVC", "tonemap"),
        ],
        Codec::Av1 => [
            ("Keep HDR, output 10-bit AV1", "keep"),
            ("Convert to SDR with tone mapping, output 8-bit AV1", "tonemap"),
        ],
    }
}

pub const FPS_CHOICES: [(&str, &str); 8] = [
    ("Original", "original"),
    ("60 (if original has less, original is kept)", "60"),
    ("30", "30"),
    ("24", "24"),
    ("VFR (not recommended)", "vfr"),
    ("VFR cap to 60", "vfr60"),
    ("VFR cap to 30", "vfr30"),
    ("VFR cap to 24", "vfr24"),
];

// Lossless: frames are only dropped, never duplicated
pub const LOSSLESS_FPS_CHOICES: [(&str, &str); 4] = [
    ("Original (every frame kept)", "original"),
    ("Max 60", "60"),
    ("Max 30", "30"),
    ("Max 24", "24"),
];

pub const VFR_TYPE_CHOICES: [(&str, &str); 2] = [
    ("Movie (removes only frames that are exactly the same as the previous one)", "movie"),
    ("Screen recording (also removes frames that are nearly the same, e.g. a still screen)", "screen"),
];

pub const AUDIO_INCLUDE_CHOICES: [&str; 2] = ["With audio", "Without audio"];

// "Use mono?" is shown only when check-audio finds left and right the same; "Type of audio" always (same texts as Windows)
pub const MONO_CHOICES: [&str; 2] = ["Yes, mono (recommended)", "No, keep stereo"];
pub const AUDIO_TYPE_CHOICES: [&str; 2] = [
    "Mixed or music (movies, songs, most videos) (recommended)",
    "Human voice only (lectures, talks, podcasts, calls)",
];

// The Audio list: one fixed list with the same texts and order as Windows (Get-AudioChoiceList), so every choice is
// always at the same place; the choices that do not fit the answers are disabled, never removed. (text, --audio key)
pub const AUDIO_CHOICES: [(&str, &str); 12] = [
    ("Untouched (original audio, not re-encoded)", "untouched"),
    ("AAC, original bitrate up to 320k", "aac-up-to-320"),
    ("AAC, original bitrate up to 160k", "aac-up-to-160"),
    ("AAC 128k", "aac-128"),
    ("AAC 96k", "aac-96"),
    ("AAC 64k", "aac-64"),
    ("Opus 128k", "opus-128"),
    ("Opus 96k", "opus-96"),
    ("Opus 64k", "opus-64"),
    ("Opus 40k", "opus-40"),
    ("Opus 32k", "opus-32"),
    ("Opus 24k", "opus-24"),
];

// The Audio choices that fit the answers, and the recommended one (same rules as Get-AudioChoiceRules on Windows).
// The voice bitrates are generous on purpose: a lecture or talk is kept for its content, so every word must stay clear.
// allow_untouched = false where the audio is re-encoded anyway (speed-up: atempo changes it)
pub fn audio_rules(mono: bool, voice: bool, allow_untouched: bool) -> (Vec<&'static str>, &'static str) {
    let (enabled, recommended): (&[&'static str], &'static str) = match (voice, mono) {
        (true, true) => (&["aac-96", "aac-64", "opus-32", "opus-24"], "opus-32"),
        (true, false) => (&["untouched", "aac-up-to-320", "aac-128", "aac-96", "opus-40", "opus-32"], "opus-40"),
        (false, true) => (&["aac-up-to-160", "aac-128", "opus-128", "opus-96", "opus-64"], "opus-64"),
        (false, false) => (&["untouched", "aac-up-to-320", "aac-128", "opus-128", "opus-96"], "opus-96"),
    };
    let enabled = enabled.iter().copied().filter(|key| allow_untouched || *key != "untouched").collect();
    (enabled, recommended)
}

// The fields of the form, top to bottom; some are shown only when they matter (App::visible_fields)
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Field {
    Input,
    // Merge Library: the library folder, one file or one per top-level folder, the merge mode, the target size, subtitles
    Library,
    Output,
    PerFolder,
    MergeMode,
    WhatsappMode,
    Codec,
    Ratio,
    Quality,
    CustomCrf,
    Preset,
    Resolution,
    Hdr,
    Fps,
    VfrType,
    IncludeAudio,
    Mono,
    AudioType,
    Audio,
    TargetMb,
    Subtitles,
    Start,
}

impl Field {
    pub fn label(self) -> &'static str {
        match self {
            Field::Input => "Video",
            Field::Library => "Library",
            Field::PerFolder => "Output files",
            Field::MergeMode => "Merge mode",
            Field::WhatsappMode => "Mode",
            Field::TargetMb => "Target size MB",
            Field::Subtitles => "Subtitles",
            Field::Output => "Output folder",
            Field::Codec => "Codec",
            Field::Ratio => "Speed up",
            Field::Quality => "Video quality",
            Field::CustomCrf => "CRF value",
            Field::Preset => "Preset",
            Field::Resolution => "Resolution",
            Field::Hdr => "HDR",
            Field::Fps => "FPS",
            Field::VfrType => "VFR type",
            Field::IncludeAudio => "Include audio",
            Field::Mono => "Use mono?",
            Field::AudioType => "Type of audio",
            Field::Audio => "Audio",
            Field::Start => "",
        }
    }
}
