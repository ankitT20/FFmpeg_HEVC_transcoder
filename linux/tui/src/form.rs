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

pub const AUDIO_CHOICES: [(&str, &str); 4] = [
    ("Untouched (original audio, not re-encoded)", "untouched"),
    ("AAC, original bitrate up to 320k (recommended)", "aac"),
    ("AAC 128k", "aac128"),
    ("Without audio", "none"),
];
pub const DEFAULT_AUDIO_INDEX: usize = 1;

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
            Field::Audio => "Audio",
            Field::Start => "",
        }
    }
}
