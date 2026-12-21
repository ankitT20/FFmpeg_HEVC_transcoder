// The choices of the "Reduce quality" tab: the same lists, texts and defaults as the Windows scripts,
// and how each choice becomes an option of the backend (core/hevc-core.sh encode --help lists them).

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
    ("HEVC (x265)", Codec::Hevc),
    ("AV1 (SVT-AV1, CPU, slower)", Codec::Av1),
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
pub fn audio_rules(mono: bool, voice: bool) -> (&'static [&'static str], &'static str) {
    match (voice, mono) {
        (true, true) => (&["aac-96", "aac-64", "opus-32", "opus-24"], "opus-32"),
        (true, false) => (&["untouched", "aac-up-to-320", "aac-128", "aac-96", "opus-40", "opus-32"], "opus-40"),
        (false, true) => (&["aac-up-to-160", "aac-128", "opus-128", "opus-96", "opus-64"], "opus-64"),
        (false, false) => (&["untouched", "aac-up-to-320", "aac-128", "opus-128", "opus-96"], "opus-96"),
    }
}

// The fields of the form, top to bottom; some are shown only when they matter (App::visible_fields)
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Field {
    Input,
    Output,
    Codec,
    Quality,
    CustomCrf,
    Preset,
    Hdr,
    Fps,
    VfrType,
    IncludeAudio,
    Mono,
    AudioType,
    Audio,
    Start,
}

impl Field {
    pub fn label(self) -> &'static str {
        match self {
            Field::Input => "Video",
            Field::Output => "Output folder",
            Field::Codec => "Codec",
            Field::Quality => "Video quality",
            Field::CustomCrf => "CRF value",
            Field::Preset => "Preset",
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
