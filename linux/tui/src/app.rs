// The state of the app and what each key does.

use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::time::Instant;

use ratatui::crossterm::event::{KeyCode, KeyEvent, KeyModifiers, MouseButton, MouseEvent, MouseEventKind};
use ratatui::layout::{Position, Rect};

use crate::core::{self, CoreEvent, Job, JobKind};
use crate::form::{self, Codec, Field, Quality};
use crate::picker::{Picker, PickerMode, PickerResult};
use crate::settings::{home_folder, Settings};
use crate::theme::{self, theme_index, THEMES};

pub const TAB_TITLES: [&str; 4] = ["Reduce File Size", "Reduce with Speed Up", "WhatsApp 180MB", "Merge Library"];

// The --mode of the backend for each tab (Merge Library has its own backend commands)
const TAB_MODES: [&str; 4] = ["reduce", "speedup", "whatsapp", "merge"];

// What each tab does (the descriptions of the Windows window)
const TAB_DESCRIPTIONS: [&str; 4] = [
    "HEVC or AV1 at the chosen quality (CRF), or lossless (HEVC).",
    "Speeds up video and audio by the ratio.",
    "WhatsApp highest quality video, 180MB limit, without sending as document: 2-pass encode to exactly 180MB. Runs on the CPU only, because only 2-pass hits the size exactly. This takes longer than a normal encode.",
    "Merges a library (a folder with videos, also in subfolders) into one video with a chapter for every video, same as Merger.ps1 on Windows.",
];
const WHATSAPP_DETAILED_DESCRIPTION: &str =
    "Speeds up video and audio, then makes a 2-pass encode to exactly 180MB if the sped-up video is over 180MB.";
const WHATSAPP_SIZE_DESCRIPTION: &str =
    "2-pass encode to exactly the size you type in (1 MB = 1,000,000 bytes). The app calculates the video bitrate from the size, the duration and the audio. Runs on the CPU only, because only 2-pass hits the size exactly.";

// What a popup over the main screen shows
pub enum Popup {
    None,
    Picker(Picker),
    Settings(usize),
    // a yes/no question; the action runs on "y"
    Confirm(String, ConfirmAction),
    Help,
}

#[derive(Clone, Copy)]
pub enum ConfirmAction {
    StartLosslessEncode,
    CancelEncode,
    CancelAndQuit,
    SwitchFfmpeg,
}

// Progress of the running encode, from the backend's -progress lines
#[derive(Default)]
pub struct Progress {
    pub duration_us: u64,
    pub out_time_us: u64,
    pub speed: String,
    pub fps: String,
}

// Where the last drawn screen put its parts, so a click can be matched to a tab, field or list entry (set by ui::draw)
//   form / popup_list = the rows inside the border; *_offset = the first list entry shown (the list scrolls)
#[derive(Clone, Copy, Default)]
pub struct ScreenAreas {
    pub tabs: Rect,
    pub form: Rect,
    pub form_offset: usize,
    // how many rows of the form show fields; the Start button is below them
    pub form_rows: usize,
    pub start: Rect,
    pub log: Rect,
    pub popup: Rect,
    pub popup_list: Rect,
    pub popup_offset: usize,
}

pub struct App {
    pub tab: usize,
    // index in theme::THEMES
    pub theme: usize,
    pub ascii_borders: bool,
    pub border_mode: usize,
    pub input: String,
    pub output_folder: String,
    pub video: Option<HashMap<String, String>>,
    pub codec: Codec,
    pub quality: Quality,
    pub custom_crf: String,
    pub preset: usize,
    // index in form::RESOLUTION_CHOICES
    pub resolution: usize,
    pub hdr: usize,
    pub fps: usize,
    pub lossless_fps: usize,
    pub vfr_type: usize,
    // index in form::RATIO_CHOICES (Reduce with Speed Up, WhatsApp detailed)
    pub ratio: usize,
    // index in form::WHATSAPP_MODE_CHOICES
    pub whatsapp_mode: usize,
    // Audio: 0 = with audio, 1 = without; mono 0 = yes, 1 = no; audio_type 0 = mixed or music, 1 = human voice;
    // audio_key = the chosen --audio key, "" = the recommended one (it changes with the answers)
    pub include_audio: usize,
    pub mono: usize,
    pub audio_type: usize,
    pub audio_key: String,
    // The left/right check of the chosen video, and of all videos of the library (Merge Library tab)
    video_check: AudioCheck,
    library_check: AudioCheck,
    // Merge Library: the folder, its merge-scan (running, then its values), and the merge choices
    pub library: String,
    library_scan: Option<Job>,
    library_values: HashMap<String, String>,
    // video= lines of merge-scan: (duration in microseconds, has audio, path in the library)
    library_videos: Vec<(u64, bool, String)>,
    // subtitles= lines of merge-scan: (number of videos, label)
    library_subtitles: Vec<(String, String)>,
    // index in form::MERGE_MODE_CHOICES; per_folder 0 = one file, 1 = one per top-level folder; subtitles: MERGE_SUBTITLE_CHOICES
    pub merge_mode: usize,
    pub per_folder: usize,
    pub target_mb: String,
    pub subtitles: usize,
    // total time left of a running merge (merge_left_s of the backend) and when it was printed
    merge_left: Option<(f64, Instant)>,
    // the field whose browser is open (Video, Library or Output folder)
    picker_field: Field,
    pub focus: Field,
    // Some(text) while a text field is being typed in
    pub editing: Option<String>,
    pub popup: Popup,
    pub log: Vec<String>,
    // how many lines the log is scrolled up from the end (0 = follows the newest line)
    pub log_scroll: usize,
    pub job: Option<Job>,
    pub progress: Progress,
    pub status: String,
    pub quit_after_job: bool,
    pub should_quit: bool,
    // the key=value lines of the running job, kept until it ends (estimate sizes, output name, result)
    job_values: HashMap<String, String>,
    settings: Settings,
    pub screen: Cell<ScreenAreas>,
    // the buttons of the last drawn screen: where, and the key a click on it presses
    pub buttons: RefCell<Vec<(Rect, KeyCode)>>,
    // the log line about a job of an earlier run, shown when its replayed output has been read (core "caught_up")
    reattach_note: Option<String>,
    // ffmpeg-use: the change of the FFmpeg version chosen in Settings, while it runs
    ffmpeg_job: Option<Job>,
    // gpu-detect (at the start and after ffmpeg-use) and its values; encoder_mode: index in ENCODER_CHOICES (Settings)
    gpu_job: Option<Job>,
    gpu_values: HashMap<String, String>,
    pub encoder_mode: usize,
}

// Border choice in Settings: Auto (Unicode if the terminal is UTF-8), Unicode, ASCII
pub const BORDER_CHOICES: [&str; 3] = ["Auto", "Unicode", "ASCII"];

// Encoder choice in Settings, as on Windows: the GPU when it can be used (with fallback to the CPU), or always the CPU
pub const ENCODER_CHOICES: [&str; 2] = ["Auto (GPU when possible)", "CPU only"];

// True if the GPU decodes this video codec (same lists as gpu_decodes in hevc-core.sh); the GPU encodes every video
fn gpu_decodes(kind: &str, video_codec: &str) -> bool {
    match video_codec {
        "h264" | "hevc" | "mpeg2video" | "vp9" | "av1" => true,
        "mpeg4" | "vc1" | "vp8" => kind == "nvenc",
        _ => false,
    }
}

impl App {
    pub fn new() -> App {
        let settings = Settings::load();
        let codec = if settings.get("codec", "hevc") == "av1" { Codec::Av1 } else { Codec::Hevc };
        let border_mode = settings.get_index("borders", 0).min(BORDER_CHOICES.len() - 1);
        let mut app = App {
            tab: 0,
            theme: theme_index(&settings.get("theme", "")),
            ascii_borders: false,
            border_mode,
            input: String::new(),
            output_folder: settings.get("output_folder", ""),
            video: None,
            codec,
            quality: Quality::Good,
            custom_crf: String::new(),
            preset: settings.get_index("preset", 0).min(1),
            resolution: settings.get_index("resolution", form::DEFAULT_RESOLUTION).min(form::RESOLUTION_CHOICES.len() - 1),
            hdr: 0,
            fps: settings.get_index("fps", 0).min(form::FPS_CHOICES.len() - 1),
            lossless_fps: 0,
            vfr_type: settings.get_index("vfr_type", 0).min(1),
            ratio: settings.get_index("ratio", form::DEFAULT_RATIO_INDEX).min(form::RATIO_CHOICES.len() - 1),
            whatsapp_mode: settings.get_index("whatsapp_mode", 0).min(form::WHATSAPP_MODE_CHOICES.len() - 1),
            include_audio: settings.get_index("include_audio", 0).min(1),
            mono: settings.get_index("mono", 0).min(1),
            audio_type: settings.get_index("audio_type", 0).min(1),
            audio_key: settings.get("audio_key", ""),
            video_check: AudioCheck::default(),
            library_check: AudioCheck::default(),
            library: String::new(),
            library_scan: None,
            library_values: HashMap::new(),
            library_videos: Vec::new(),
            library_subtitles: Vec::new(),
            merge_mode: settings.get_index("merge_mode", 0).min(form::MERGE_MODE_CHOICES.len() - 1),
            per_folder: settings.get_index("per_folder", 0).min(1),
            target_mb: settings.get("target_mb", "180"),
            subtitles: settings.get_index("subtitles", form::DEFAULT_MERGE_SUBTITLES).min(form::MERGE_SUBTITLE_CHOICES.len() - 1),
            merge_left: None,
            picker_field: Field::Input,
            focus: Field::Input,
            editing: None,
            popup: Popup::None,
            log: Vec::new(),
            log_scroll: 0,
            job: None,
            progress: Progress::default(),
            status: String::new(),
            quit_after_job: false,
            should_quit: false,
            job_values: HashMap::new(),
            encoder_mode: settings.get_index("encoder", 0).min(ENCODER_CHOICES.len() - 1),
            settings,
            screen: Cell::new(ScreenAreas::default()),
            buttons: RefCell::new(Vec::new()),
            ffmpeg_job: None,
            gpu_job: None,
            gpu_values: HashMap::new(),
            reattach_note: None,
        };
        app.apply_border_mode();
        app.add_log("WELCOME TO HEVC Transcoder output is tuned 8-bit HEVC or AV1.");
        app.add_log(&format!("Backend: {}", core::core_path().display()));
        app.start_gpu_detect();
        app.reattach_job();
        app
    }

    pub fn save_settings(&mut self) {
        let codec = if self.codec == Codec::Av1 { "av1" } else { "hevc" };
        self.settings.set("theme", THEMES[self.theme].name);
        self.settings.set("codec", codec);
        self.settings.set("borders", self.border_mode);
        self.settings.set("encoder", self.encoder_mode);
        self.settings.set("output_folder", &self.output_folder);
        self.settings.set("preset", self.preset);
        self.settings.set("resolution", self.resolution);
        self.settings.set("fps", self.fps);
        self.settings.set("vfr_type", self.vfr_type);
        self.settings.set("ratio", self.ratio);
        self.settings.set("whatsapp_mode", self.whatsapp_mode);
        self.settings.set("merge_mode", self.merge_mode);
        self.settings.set("per_folder", self.per_folder);
        self.settings.set("target_mb", &self.target_mb);
        self.settings.set("subtitles", self.subtitles);
        self.settings.set("include_audio", self.include_audio);
        self.settings.set("mono", self.mono);
        self.settings.set("audio_type", self.audio_type);
        self.settings.set("audio_key", &self.audio_key);
        self.settings.save();
    }

    fn apply_border_mode(&mut self) {
        self.ascii_borders = match self.border_mode {
            1 => false,
            2 => true,
            _ => !theme::terminal_is_utf8(),
        };
    }

    pub fn add_log(&mut self, text: &str) {
        for line in text.lines() {
            self.log.push(line.to_string());
        }
        // keep the log from growing without end on very long encodes
        if self.log.len() > 5000 {
            self.log.drain(0..1000);
        }
    }

    pub fn encoding(&self) -> bool {
        self.job.is_some()
    }

    // Lossless: the quality Lossless in Reduce File Size, the merge mode Lossless in Merge Library
    fn is_lossless(&self) -> bool {
        (self.tab == 0 && self.quality == Quality::Lossless) || (self.is_merge() && self.merge_mode_key() == "lossless")
    }

    pub fn is_merge(&self) -> bool {
        self.tab == 3
    }

    // The merge modes of the codec: AV1 has no Lossless (only HEVC lossless is proven)
    fn merge_mode_choices(&self) -> Vec<(&'static str, &'static str)> {
        form::MERGE_MODE_CHOICES.iter().copied().filter(|choice| self.codec == Codec::Hevc || choice.1 != "lossless").collect()
    }

    // The merge mode used now (Lossless chosen and then AV1: Reduce quality; the choice stays for HEVC)
    fn merge_mode_key(&self) -> &'static str {
        let key = form::MERGE_MODE_CHOICES[self.merge_mode].1;
        if self.merge_mode_choices().iter().any(|choice| choice.1 == key) { key } else { "reduce" }
    }

    // A value of merge-scan, "" if not there
    fn library_value(&self, key: &str) -> String {
        self.library_values.get(key).cloned().unwrap_or_default()
    }

    // The library is read (merge-scan done without error)
    fn library_ready(&self) -> bool {
        self.library_scan.is_none() && !self.library_value("video_count").is_empty()
    }

    // More than one top-level folder: "Output files" is asked
    fn library_folder_groups(&self) -> usize {
        self.library_value("folder_groups").parse().unwrap_or(0)
    }

    // Lossless problem of the chosen output files and FPS ("" = lossless possible), from merge-scan
    fn merge_lossless_problem(&self) -> String {
        let grouping = if self.per_folder_chosen() { "folder" } else { "one" };
        let frames = if form::LOSSLESS_FPS_CHOICES[self.lossless_fps].1 == "original" { "every" } else { "max" };
        self.library_value(&format!("lossless_{}_{}", grouping, frames))
    }

    fn per_folder_chosen(&self) -> bool {
        self.library_folder_groups() > 1 && self.per_folder == 1
    }

    // WhatsApp 180MB, mode Normal (to 180MB) and Input File Size (to the typed size): always a 2-pass
    fn is_whatsapp_two_pass(&self) -> bool {
        self.tab == 2 && !self.is_whatsapp_detailed()
    }

    fn is_whatsapp_size(&self) -> bool {
        self.tab == 2 && form::WHATSAPP_MODE_CHOICES[self.whatsapp_mode].1 == "size"
    }

    // The size the 2-pass of the WhatsApp tab makes, for the texts
    fn size_target_text(&self) -> String {
        match self.target_size_mb() {
            _ if !self.is_whatsapp_size() => "180MB".to_string(),
            Ok(value) => format!("{}MB", value),
            Err(_) => "target size".to_string(),
        }
    }

    // The typed target size (at most 9 digits, as in hevc-core.sh)
    fn target_size_mb(&self) -> Result<u64, String> {
        match self.target_mb.parse::<u64>() {
            Ok(value) if (1..=999_999_999).contains(&value) => Ok(value),
            _ => Err("Target size: please enter a whole number of MB, e.g. 180 or 2000.".to_string()),
        }
    }

    // Opus 64k mono when left and right are the same (or all sources are mono), else Opus 96k stereo; not asked
    fn size_target_mono(&self) -> bool {
        self.audio_check_value("same_left_right") == "yes" || self.audio_check_value("all_mono") == "yes"
    }

    // The size math of hevc-core.sh, shown before Start; None while the video or its audio check is missing
    fn size_math_text(&self) -> Option<String> {
        let target = self.target_size_mb().ok()?;
        let seconds = (self.video_value("duration_s").parse::<f64>().ok()? + 0.005) as u64;
        if seconds == 0 || (self.with_audio() && !self.audio_check_done()) {
            return None;
        }
        let audio = if !self.with_audio() { 0 } else if self.size_target_mono() { 64 } else { 96 };
        let total = target * 8000 / seconds;
        if total <= audio {
            let minimum = ((audio + 1) * seconds).div_ceil(8000);
            return Some(format!("{} MB is too small for this video, at least {} MB.", target, minimum));
        }
        let mut text = format!("Video bitrate: {} MB x 8000 / {} s - {} (audio) = {} kbit/s.", target, seconds, audio, total - audio);
        if std::fs::metadata(&self.input).is_ok_and(|file| target * 1_000_000 >= file.len()) {
            text.push_str(" The target is not smaller than the input file: the quality does not get better than the input.");
        }
        Some(text)
    }

    // The size of a video above 1080p, e.g. "3840x2160", None if there is nothing to ask. Merge Library: the most common size of
    // an output file (merge-scan); Lossless always keeps the size
    fn size_above_1080p(&self) -> Option<String> {
        if self.is_lossless() {
            return None;
        }
        if self.is_merge() {
            let key = if self.per_folder_chosen() { "above_1080p_folder" } else { "above_1080p_one" };
            return Some(self.library_value(key)).filter(|size| !size.is_empty());
        }
        let (width, height) = (self.video_value("width"), self.video_value("height"));
        form::above_1080p(&width, &height).then(|| format!("{}x{}", width, height))
    }

    // WhatsApp 180MB, mode Detailed: a speed-up, then a 2-pass to 180MB only if it is over 180MB
    fn is_whatsapp_detailed(&self) -> bool {
        self.tab == 2 && self.whatsapp_mode == 1
    }

    // Reduce with Speed Up and WhatsApp detailed
    fn is_speed_up(&self) -> bool {
        self.tab == 1 || self.is_whatsapp_detailed()
    }

    // The speed-up ratio is used: Reduce with Speed Up, WhatsApp detailed, and the merge mode Speed up
    fn uses_ratio(&self) -> bool {
        self.is_speed_up() || (self.is_merge() && self.merge_mode_key() == "speedup")
    }

    // From 7x the sped-up video is without audio
    fn speed_up_without_audio(&self) -> bool {
        self.uses_ratio() && form::ratio_without_audio(self.ratio)
    }

    // The quality used in this tab: Reduce with Speed Up and WhatsApp detailed offer Good / Normal / Low only, so Lossless or
    // Custom CRF chosen in Reduce File Size counts as Good there (the choice of Reduce File Size stays); Merge Library has no
    // Lossless quality (it is a merge mode)
    fn mode_quality(&self) -> Quality {
        if self.is_speed_up() && !matches!(self.quality, Quality::Good | Quality::Normal | Quality::Low) {
            return Quality::Good;
        }
        if self.is_merge() && self.quality == Quality::Lossless {
            return Quality::Good;
        }
        self.quality
    }

    fn quality_choices(&self) -> Vec<(&'static str, Quality)> {
        if self.is_speed_up() {
            form::speed_up_quality_choices(self.codec)
        } else if self.is_merge() {
            form::quality_choices(self.codec).into_iter().filter(|choice| choice.1 != Quality::Lossless).collect()
        } else {
            form::quality_choices(self.codec)
        }
    }

    // WhatsApp Normal, for a video just above 180MB: the audio choice alone gets it under 180MB (audio_only_* of the probe),
    // so the video is copied and its options are not asked
    fn is_audio_only(&self) -> bool {
        self.is_whatsapp_two_pass()
            && !self.is_whatsapp_size()
            && if self.with_audio() { !self.video_value("audio_only_kbps").is_empty() } else { self.video_value("audio_only_none") == "yes" }
    }

    fn audio_only_text(&self) -> String {
        let way = if !self.with_audio() {
            "Leaving out the audio".to_string()
        } else if self.size_target_mono() {
            "Re-encoding only the audio (Opus 64k mono)".to_string()
        } else {
            format!("Re-encoding only the audio (Opus {}k)", self.video_value("audio_only_kbps"))
        };
        format!("{} gets this video under 180MB. No video transcode is needed: the video is copied and keeps its quality, so there are no video options. To encode it anyway, choose the mode Input File Size.", way)
    }

    // Untouched audio only where the video is not sped up (Reduce File Size; the WhatsApp 2-pass modes do not ask the audio)
    fn allow_untouched(&self) -> bool {
        self.tab == 0
    }

    // The warning for WhatsApp Normal if the video is under 180MB already (Get-Under180Text on Windows).
    // It is shown in place of the description, so the audio note still fits on a small screen
    fn under_180_text(&self) -> Option<String> {
        if !self.is_whatsapp_two_pass() || self.video.is_none() || std::fs::metadata(&self.input).ok()?.len() >= 180 * 1024 * 1024 {
            return None;
        }
        Some("Warning: The selected file is less than 180MB, try uploading it directly. Encoding it again is a waste of time, unless WhatsApp does not accept its format.".to_string())
    }

    // Lines under the video info: what the tab does, and how the audio of the 180MB 2-pass is chosen (as the Windows window)
    pub fn mode_notes(&self) -> Vec<String> {
        if self.is_audio_only() {
            return vec![self.audio_only_text()];
        }
        let description = if self.is_whatsapp_detailed() {
            WHATSAPP_DETAILED_DESCRIPTION
        } else if self.is_whatsapp_size() {
            WHATSAPP_SIZE_DESCRIPTION
        } else {
            TAB_DESCRIPTIONS[self.tab]
        };
        // The calculated bitrate first: on a small screen the last lines are cut off
        let mut notes = if self.is_whatsapp_size() { Vec::from_iter(self.size_math_text()) } else { Vec::new() };
        notes.push(self.under_180_text().unwrap_or(description.to_string()));
        if self.is_merge() {
            notes.extend(self.merge_notes());
            return notes;
        }
        if self.is_whatsapp_two_pass() && self.with_audio() {
            notes.push(format!("Audio: Opus 64k mono if left and right are the same, otherwise Opus 96k stereo (the {} math subtracts the audio bitrate).", self.size_target_text()));
        }
        if self.is_whatsapp_detailed() && self.with_audio() {
            notes.push("If the 2-pass to 180MB is needed, its audio is Opus 64k mono if mono was chosen, otherwise Opus 96k stereo (the 180MB math subtracts the audio bitrate).".to_string());
        }
        notes
    }

    fn video_value(&self, key: &str) -> String {
        self.video.as_ref().and_then(|values| values.get(key).cloned()).unwrap_or_default()
    }

    pub fn video_is_hdr(&self) -> bool {
        !self.video_value("hdr").is_empty()
    }

    // Merge Library: at least one video of the library has audio
    fn video_has_audio(&self) -> bool {
        if self.is_merge() {
            return self.library_value("any_audio") == "yes";
        }
        self.video_value("audio") == "yes"
    }

    fn with_audio(&self) -> bool {
        self.video_has_audio() && self.include_audio == 0 && !self.speed_up_without_audio()
    }

    // The check is done when it printed same_left_right (a failed check prints "no": the audio stays stereo)
    fn audio_check_value(&self, key: &str) -> String {
        self.check().values.get(key).cloned().unwrap_or_default()
    }

    // The left/right check of this tab: of the library in Merge Library, else of the chosen video
    fn check(&self) -> &AudioCheck {
        if self.is_merge() { &self.library_check } else { &self.video_check }
    }

    fn audio_check_done(&self) -> bool {
        self.check().job.is_none() && !self.audio_check_value("same_left_right").is_empty()
    }

    // (mono, voice) for the Audio rules: mono if the source is mono, or left and right are the same and "Yes, mono" is chosen
    fn audio_answers(&self) -> (bool, bool) {
        let mono = self.audio_check_value("all_mono") == "yes" || (self.audio_check_value("same_left_right") == "yes" && self.mono == 0);
        (mono, self.audio_type == 1)
    }

    // The chosen Audio key if it fits the answers, else the recommended one
    fn selected_audio_key(&self) -> &'static str {
        let (mono, voice) = self.audio_answers();
        let (enabled, recommended) = form::audio_rules(mono, voice, self.allow_untouched());
        enabled.into_iter().find(|key| *key == self.audio_key).unwrap_or(recommended)
    }

    // Left / Right on Audio: the previous / next choice of the fixed list that fits the answers (the others are skipped)
    fn turn_audio(&mut self, step: isize) {
        let (mono, voice) = self.audio_answers();
        let (enabled, _) = form::audio_rules(mono, voice, self.allow_untouched());
        let keys: Vec<&str> = form::AUDIO_CHOICES.iter().map(|choice| choice.1).filter(|key| enabled.contains(key)).collect();
        let index = keys.iter().position(|key| *key == self.selected_audio_key()).unwrap_or(0);
        self.audio_key = keys[((index as isize + step).rem_euclid(keys.len() as isize)) as usize].to_string();
    }

    // "Checking ... 45%" while the left/right check runs, its result line when it is done
    pub fn audio_check_text(&self) -> String {
        self.check().text()
    }

    // The fields shown now: the speed-up ratio only in Reduce with Speed Up and WhatsApp detailed; no quality in WhatsApp
    // normal and Input File Size (the size math decides the bitrate); CRF only for Custom CRF, Resolution only above 1080p,
    // HDR only for an HDR video (not lossless), VFR type only for a VFR choice, the audio fields only if the video has audio (the WhatsApp 2-pass modes do not ask them: Opus 64k mono or 96k stereo)
    pub fn visible_fields(&self) -> Vec<Field> {
        if self.is_merge() {
            return self.merge_fields();
        }
        let mut fields = vec![Field::Input, Field::Output];
        if self.tab == 2 {
            fields.push(Field::WhatsappMode);
        }
        if self.is_audio_only() {
            fields.extend([Field::IncludeAudio, Field::Start]);
            return fields;
        }
        if self.is_whatsapp_size() {
            fields.push(Field::TargetMb);
        }
        fields.push(Field::Codec);
        if self.is_speed_up() {
            fields.push(Field::Ratio);
        }
        if !self.is_whatsapp_two_pass() {
            fields.push(Field::Quality);
        }
        if self.tab == 0 && self.quality == Quality::Custom {
            fields.push(Field::CustomCrf);
        }
        fields.push(Field::Preset);
        if self.size_above_1080p().is_some() {
            fields.push(Field::Resolution);
        }
        if self.video_is_hdr() && !self.is_lossless() {
            fields.push(Field::Hdr);
        }
        fields.push(Field::Fps);
        if !self.is_lossless() && form::FPS_CHOICES[self.fps].1.starts_with("vfr") {
            fields.push(Field::VfrType);
        }
        if self.video_has_audio() {
            fields.push(Field::IncludeAudio);
        }
        if self.with_audio() && !self.is_whatsapp_two_pass() {
            // "Use mono?" only when the check found left and right the same; a mono source needs no question
            if self.audio_check_value("same_left_right") == "yes" {
                fields.push(Field::Mono);
            }
            fields.push(Field::AudioType);
            fields.push(Field::Audio);
        }
        fields.push(Field::Start);
        fields
    }

    // The fields of Merge Library, in the order of the questions of Merger.ps1: "Output files" only if the library has more
    // than one top-level folder; HDR is not asked (always tone mapped to 8-bit, Lossless keeps it); the audio questions only
    // if a video has audio (Target size: Opus 64k mono or 96k stereo, not asked); Subtitles only if subtitles were found
    fn merge_fields(&self) -> Vec<Field> {
        let mut fields = vec![Field::Library, Field::Output];
        if self.library_folder_groups() > 1 {
            fields.push(Field::PerFolder);
        }
        fields.extend([Field::MergeMode, Field::Codec]);
        let mode = self.merge_mode_key();
        if mode == "speedup" {
            fields.push(Field::Ratio);
        }
        if mode == "reduce" || mode == "speedup" {
            fields.push(Field::Quality);
            if self.quality == Quality::Custom {
                fields.push(Field::CustomCrf);
            }
        }
        if mode == "target-size" {
            fields.push(Field::TargetMb);
        }
        fields.push(Field::Preset);
        if self.size_above_1080p().is_some() {
            fields.push(Field::Resolution);
        }
        fields.push(Field::Fps);
        if !self.is_lossless() && form::FPS_CHOICES[self.fps].1.starts_with("vfr") {
            fields.push(Field::VfrType);
        }
        if self.video_has_audio() {
            fields.push(Field::IncludeAudio);
        }
        if self.with_audio() && mode != "target-size" {
            if self.audio_check_value("same_left_right") == "yes" {
                fields.push(Field::Mono);
            }
            fields.push(Field::AudioType);
            fields.push(Field::Audio);
        }
        if !self.library_subtitles.is_empty() {
            fields.push(Field::Subtitles);
        }
        fields.push(Field::Start);
        fields
    }

    // Text shown as the value of a field
    pub fn field_value(&self, field: Field) -> String {
        match field {
            Field::Library => {
                if self.library.is_empty() { "(Enter: type a folder, b: browse)".to_string() } else { self.library.clone() }
            }
            Field::PerFolder => {
                if self.per_folder == 1 { format!("One file per top-level folder ({} files)", self.library_folder_groups()) } else { "One file for the whole library".to_string() }
            }
            Field::MergeMode => self.merge_mode_choices().iter().find(|choice| choice.1 == self.merge_mode_key()).map(|choice| choice.0).unwrap_or("").to_string(),
            Field::TargetMb => {
                let each = if self.is_merge() { "each" } else { "the" };
                if self.target_mb.is_empty() { format!("(Enter: type the size of {} output file in MB, e.g. 180)", each) } else { format!("{} ({} output file)", self.target_mb, each) }
            }
            Field::Subtitles => form::MERGE_SUBTITLE_CHOICES[self.subtitles].0.to_string(),
            Field::Input => {
                if self.input.is_empty() { "(Enter: type a path, b: browse)".to_string() } else { self.input.clone() }
            }
            Field::Output => {
                if !self.output_folder.is_empty() {
                    self.output_folder.clone()
                } else if self.is_merge() {
                    "The folder that contains the library (Enter: type, b: browse)".to_string()
                } else {
                    "Same folder as the video (Enter: type, b: browse)".to_string()
                }
            }
            Field::Codec => form::CODEC_CHOICES.iter().find(|choice| choice.1 == self.codec).map(|choice| choice.0).unwrap_or("").to_string(),
            Field::WhatsappMode => form::WHATSAPP_MODE_CHOICES[self.whatsapp_mode].0.to_string(),
            Field::Ratio => form::ratio_text(self.ratio),
            Field::Quality => self.quality_choices().iter().find(|choice| choice.1 == self.mode_quality()).map(|choice| choice.0).unwrap_or("").to_string(),
            Field::CustomCrf => {
                if self.custom_crf.is_empty() { format!("(Enter: type 1 to {}, higher value means more compression)", form::max_crf(self.codec)) } else { self.custom_crf.clone() }
            }
            Field::Preset => form::preset_choices(self.codec)[self.preset].0.to_string(),
            Field::Resolution => {
                let text = form::RESOLUTION_CHOICES[self.resolution].0;
                if self.resolution == form::DEFAULT_RESOLUTION { format!("{} {}", self.size_above_1080p().unwrap_or_default(), text) } else { text.to_string() }
            }
            Field::Hdr => form::hdr_choices(self.codec)[self.hdr].0.to_string(),
            Field::Fps => {
                if self.is_lossless() { form::LOSSLESS_FPS_CHOICES[self.lossless_fps].0.to_string() } else { form::FPS_CHOICES[self.fps].0.to_string() }
            }
            Field::VfrType => form::VFR_TYPE_CHOICES[self.vfr_type].0.to_string(),
            Field::IncludeAudio => {
                if self.speed_up_without_audio() { "Without audio (speed up 7x and more is without audio)".to_string() } else { form::AUDIO_INCLUDE_CHOICES[self.include_audio].to_string() }
            }
            Field::Mono => form::MONO_CHOICES[self.mono].to_string(),
            Field::AudioType => form::AUDIO_TYPE_CHOICES[self.audio_type].to_string(),
            Field::Audio => {
                let key = self.selected_audio_key();
                let text = form::AUDIO_CHOICES.iter().find(|choice| choice.1 == key).map(|choice| choice.0).unwrap_or("");
                let (mono, voice) = self.audio_answers();
                if key == form::audio_rules(mono, voice, self.allow_untouched()).1 { format!("{} (recommended)", text) } else { text.to_string() }
            }
            // drawn as a button (ui::draw_start)
            Field::Start => String::new(),
        }
    }

    // The GPU kind gpu-detect found (nvenc, qsv or vaapi), None if no GPU encoder works or the check still runs
    fn gpu_kind(&self) -> Option<&str> {
        self.gpu_values.get("gpu_kind").map(String::as_str).filter(|kind| !kind.is_empty())
    }

    // Kind and name of the GPU that encodes the chosen codec: the first GPU, or the second one if only that one can
    fn gpu_for_codec(&self) -> Option<(String, String)> {
        let get = |key: &str| self.gpu_values.get(key).cloned().unwrap_or_default();
        let codec = if self.codec == Codec::Av1 { "gpu_av1" } else { "gpu_hevc" };
        let gpu = if get(codec) == "yes" { "gpu" } else { "gpu_second" };
        Some((get(&format!("{}_kind", gpu)), get(&format!("{}_name", gpu)))).filter(|(kind, _)| !kind.is_empty())
    }

    fn start_gpu_detect(&mut self) {
        self.gpu_values.clear();
        match core::start(JobKind::GpuDetect, vec!["gpu-detect".to_string()]) {
            Ok(job) => self.gpu_job = Some(job),
            Err(error) => self.add_log(&format!("GPU check did not start: {}", error)),
        }
    }

    // FFmpeg 8.1 was chosen in Settings (ffmpeg-use 8.1)
    pub fn uses_ffmpeg_81(&self) -> bool {
        self.gpu_values.contains_key("ffmpeg_use")
    }

    // An NVIDIA GPU is there, but its driver is too old for FFmpeg 9.1: the warning sign next to "settings"
    pub fn driver_too_old(&self) -> bool {
        self.gpu_values.contains_key("gpu_note") && !self.uses_ffmpeg_81()
    }

    pub fn ffmpeg_switching(&self) -> bool {
        self.ffmpeg_job.is_some()
    }

    // Rows of the Settings popup: Theme, Borders, Encoder, and FFmpeg only when its version matters for the NVIDIA GPU
    pub fn settings_rows(&self) -> usize {
        if self.driver_too_old() || self.uses_ffmpeg_81() || self.ffmpeg_switching() { 4 } else { 3 }
    }

    // The FFmpeg row of Settings: the version is changed only after a "y"
    fn ask_switch_ffmpeg(&mut self) {
        let question = if self.uses_ffmpeg_81() {
            "Use FFmpeg 9.1 again and delete the 8.1 copy? NVENC then needs NVIDIA driver 610 or newer."
        } else {
            "NVENC in FFmpeg 9.1 needs NVIDIA driver 610 or newer. Download FFmpeg 8.1 (about 60 MB) for this app, to use the GPU now?"
        };
        self.popup = Popup::Confirm(question.to_string(), ConfirmAction::SwitchFfmpeg);
    }

    fn switch_ffmpeg(&mut self) {
        // The jobs start ffmpeg several times, so its folder must not change while one runs
        // shortcut: jobs of a second copy of the app are not seen, check the job folders if that is ever a problem
        if self.encoding() || self.ffmpeg_switching() || self.library_scan.is_some() || self.video_check.job.is_some() || self.library_check.job.is_some() {
            self.add_log("The FFmpeg version cannot be changed while an encode, a check or a download runs. Try again when it is done.");
            return;
        }
        let version = if self.uses_ffmpeg_81() { "9.1" } else { "8.1" };
        match core::start(JobKind::FfmpegSwitch, vec!["ffmpeg-use".to_string(), version.to_string()]) {
            Ok(job) => self.ffmpeg_job = Some(job),
            Err(error) => self.add_log(&error),
        }
    }

    // Reads what ffmpeg-use printed; after it the GPU is checked again with the new FFmpeg
    fn read_ffmpeg_switch_events(&mut self) {
        let Some(job) = &self.ffmpeg_job else { return };
        let events: Vec<CoreEvent> = job.events.try_iter().collect();
        for event in events {
            match event {
                CoreEvent::Log(line) => self.add_log(&line),
                CoreEvent::Value(key, value) => self.on_core_value(&key, &value),
                CoreEvent::Finished(code) => {
                    self.ffmpeg_job = None;
                    if code == Some(0) {
                        self.start_gpu_detect();
                    }
                }
            }
        }
    }

    // Reads what gpu-detect printed; at its end the log says which GPU encoder is used
    fn read_gpu_detect_events(&mut self) {
        let Some(job) = &self.gpu_job else { return };
        let events: Vec<CoreEvent> = job.events.try_iter().collect();
        for event in events {
            match event {
                CoreEvent::Value(key, value) => {
                    self.gpu_values.insert(key, value);
                }
                CoreEvent::Log(_) => {}
                CoreEvent::Finished(_) => {
                    self.gpu_job = None;
                    let get = |key: &str| self.gpu_values.get(key).cloned().unwrap_or_default();
                    let text = match self.gpu_kind() {
                        Some(kind) => format!("GPU: {} ({}: HEVC {}, AV1 {}).", get("gpu_name"), gpu_kind_text(kind), get("gpu_hevc"), get("gpu_av1")),
                        None => "GPU: no GPU encoder works (NVENC, QSV and VAAPI test encodes), the video is encoded on the CPU.".to_string(),
                    };
                    let second = self.gpu_values.get("gpu_second_kind").map(|kind| {
                        let codec = if get("gpu_av1") == "yes" { "HEVC" } else { "AV1" };
                        format!("GPU: {} ({}) is used for {}.", get("gpu_second_name"), gpu_kind_text(kind), codec)
                    });
                    let note = self.gpu_values.get("gpu_note").map(|note| format!("GPU: {}", note));
                    for line in [note, Some(text), second].into_iter().flatten() {
                        self.add_log(&line);
                    }
                }
            }
        }
    }

    // GPU or CPU for the current choices, and the text shown beside the form (same rules as the Windows window):
    // CPU for every 2-pass, Lossless, "CPU only" in Settings and no GPU encoder for the codec
    fn encoder_choice(&self) -> (bool, String) {
        let cpu = format!("CPU ({})", if self.codec == Codec::Av1 && !self.is_lossless() { "libsvtav1" } else { "libx265" });
        if self.gpu_job.is_some() {
            return (false, format!("{}: looking for a GPU (test encodes)...", cpu));
        }
        if self.is_whatsapp_two_pass() {
            return (false, format!("{}: 2-pass encoding runs on the CPU only (only 2-pass hits the {} target exactly).", cpu, self.size_target_text()));
        }
        if self.is_merge() && self.merge_mode_key() == "target-size" {
            return (false, format!("{}: 2-pass encoding runs on the CPU only (only 2-pass hits the target size exactly).", cpu));
        }
        if self.is_lossless() {
            return (false, format!("{}: Lossless runs on the CPU only.", cpu));
        }
        if self.encoder_mode == 1 {
            return (false, format!("{}: 'CPU only' is selected in settings.", cpu));
        }
        if self.gpu_kind().is_none() && self.driver_too_old() {
            return (false, format!("{}: the NVIDIA driver is too old for FFmpeg 9.1. FFmpeg 8.1 can use this GPU, see settings (s).", cpu));
        }
        if self.gpu_kind().is_none() {
            return (false, format!("{}: no GPU encoder works (NVENC, QSV and VAAPI test encodes).", cpu));
        }
        let (codec, codec_text) = if self.codec == Codec::Av1 { ("av1", "AV1") } else { ("hevc", "HEVC") };
        let Some((kind, name)) = self.gpu_for_codec() else {
            return (false, format!("{}: {} cannot encode {}.", cpu, self.gpu_values.get("gpu_name").cloned().unwrap_or_default(), codec_text));
        };
        let video_codec = self.video.as_ref().and_then(|values| values.get("video_codec")).cloned().unwrap_or_default();
        let way = if self.video.is_some() && !gpu_decodes(&kind, &video_codec) {
            format!("the CPU decodes the {} video", video_codec)
        } else {
            format!("full {} transcode", gpu_kind_text(&kind))
        };
        let encoder = format!("{}_{}", codec, kind);
        let text = if self.is_whatsapp_detailed() {
            format!("Speed-up: {} ({}), with fallback to {}. 2-pass to 180MB (if needed): {}.", name, encoder, cpu, cpu)
        } else if self.is_merge() {
            format!(
                "GPU: {} ({}, full {} transcode), with fallback to {}. Videos of another size, rotated video and codecs the GPU does not decode are decoded on the CPU (the Log shows which).",
                name, encoder, gpu_kind_text(&kind), cpu
            )
        } else {
            format!("GPU: {} ({}, {}), with fallback to {}.", name, encoder, way, cpu)
        };
        (true, text)
    }

    // "" for the WhatsApp 2-pass modes: their note already says that it runs on the CPU only
    pub fn encoder_text(&self) -> String {
        if self.is_whatsapp_two_pass() {
            return String::new();
        }
        self.encoder_choice().1
    }

    // One line about the chosen video, e.g. "h264 1280x720, 0:01:24, audio aac 128 kbit/s"
    pub fn video_summary(&self) -> String {
        let Some(values) = &self.video else {
            return "No video chosen".to_string();
        };
        let get = |key: &str| values.get(key).cloned().unwrap_or_default();
        let seconds = get("duration_s").parse::<f64>().unwrap_or(0.0);
        let mut text = format!("{} {}x{} {}, {}", get("video_codec"), get("width"), get("height"), get("pix_fmt"), format_duration(seconds));
        if !get("hdr").is_empty() {
            text.push_str(&format!(", {}", get("hdr")));
        }
        if get("audio") == "yes" {
            text.push_str(&format!(", audio {} {} kbit/s", get("audio_codec"), get("audio_kbps")));
        } else {
            text.push_str(", no audio");
        }
        text
    }

    // ===== keys =====

    pub fn on_key(&mut self, key: KeyEvent) {
        if key.modifiers.contains(KeyModifiers::CONTROL) && key.code == KeyCode::Char('c') {
            self.ask_quit();
            return;
        }
        match self.popup {
            Popup::None => {}
            _ => {
                self.on_popup_key(key);
                return;
            }
        }
        if self.editing.is_some() {
            self.on_edit_key(key);
            return;
        }
        match key.code {
            KeyCode::Char('q') => self.ask_quit(),
            KeyCode::Char('t') => self.theme = (self.theme + 1) % THEMES.len(),
            KeyCode::Char('s') => self.popup = Popup::Settings(0),
            KeyCode::Char('?') | KeyCode::F(1) => self.popup = Popup::Help,
            KeyCode::Char(digit @ '1'..='4') => self.tab = digit as usize - '1' as usize,
            KeyCode::Tab => self.tab = (self.tab + 1) % TAB_TITLES.len(),
            KeyCode::BackTab => self.tab = (self.tab + TAB_TITLES.len() - 1) % TAB_TITLES.len(),
            KeyCode::PageUp => self.log_scroll = (self.log_scroll + 5).min(self.log.len()),
            KeyCode::PageDown => self.log_scroll = self.log_scroll.saturating_sub(5),
            KeyCode::Esc if self.encoding() => {
                self.popup = Popup::Confirm("Cancel the encode? The unfinished output file is deleted.".to_string(), ConfirmAction::CancelEncode)
            }
            _ => self.on_form_key(key),
        }
    }

    // ===== mouse =====

    // A click on a button presses its key. Else: left click selects; a click on the selected line does what Enter does (next
    // choice, browse, Start); right click on the selected choice: previous choice; wheel: move in the form, the browser or the log under the pointer
    pub fn on_mouse(&mut self, mouse: MouseEvent) {
        let screen = self.screen.get();
        let at = Position::new(mouse.column, mouse.row);
        let step: isize = match mouse.kind {
            MouseEventKind::ScrollUp => -1,
            MouseEventKind::ScrollDown => 1,
            MouseEventKind::Down(_) => 0,
            _ => return,
        };
        let button = self.buttons.borrow().iter().find(|(area, _)| area.contains(at)).map(|(_, code)| *code);
        if let (Some(code), 0) = (button, step) {
            // while typing, Enter and Esc belong to the text; any other button keeps the typed text first
            if self.editing.is_some() && !matches!(code, KeyCode::Enter | KeyCode::Esc) {
                self.on_edit_key(KeyEvent::from(KeyCode::Enter));
            }
            self.on_key(KeyEvent::from(code));
            return;
        }
        if !matches!(self.popup, Popup::None) {
            self.on_popup_mouse(at, step, screen);
            return;
        }
        if self.editing.is_some() {
            // a click away from a text field keeps the typed text, like Enter
            self.on_edit_key(KeyEvent::from(KeyCode::Enter));
        }
        if step != 0 {
            if screen.log.contains(at) {
                self.log_scroll = if step < 0 { (self.log_scroll + 3).min(self.log.len()) } else { self.log_scroll.saturating_sub(3) };
            } else if screen.form.contains(at) {
                self.on_form_key(KeyEvent::from(if step < 0 { KeyCode::Up } else { KeyCode::Down }));
            }
            return;
        }
        if let Some(tab) = crate::ui::tab_at(screen.tabs, at) {
            self.tab = tab;
            return;
        }
        if screen.start.contains(at) {
            // one click starts; while an encode runs the button is "Cancel"
            if !self.encoding() {
                self.focus = Field::Start;
            }
            self.on_key(KeyEvent::from(if self.encoding() { KeyCode::Esc } else { KeyCode::Enter }));
            return;
        }
        if !screen.form.contains(at) {
            return;
        }
        let row = (at.y - screen.form.y) as usize;
        let fields = self.visible_fields();
        let Some(&field) = fields.get(screen.form_offset + row).filter(|_| row < screen.form_rows) else { return };
        // the first click only selects
        if field != self.focus {
            self.focus = field;
            return;
        }
        match field {
            Field::Input | Field::Library | Field::Output => self.on_form_key(KeyEvent::from(KeyCode::Char('b'))),
            Field::CustomCrf | Field::TargetMb => self.on_form_key(KeyEvent::from(KeyCode::Enter)),
            _ => self.change_choice(if mouse.kind == MouseEventKind::Down(MouseButton::Right) { -1 } else { 1 }),
        }
    }

    // Browser and settings: click an entry to select it, click it again to open / choose / change it; a click outside closes
    fn on_popup_mouse(&mut self, at: Position, step: isize, screen: ScreenAreas) {
        let settings_rows = self.settings_rows();
        let inside = screen.popup.contains(at);
        let row = if screen.popup_list.contains(at) { Some(screen.popup_offset + (at.y - screen.popup_list.y) as usize) } else { None };
        match &mut self.popup {
            Popup::Picker(picker) => {
                if step != 0 {
                    picker.move_by(step * 3);
                } else if !inside {
                    self.popup = Popup::None;
                } else if let Some(row) = row.filter(|row| *row < picker.entries.len()) {
                    if row == picker.selected {
                        self.on_popup_key(KeyEvent::from(KeyCode::Enter));
                    } else {
                        picker.selected = row;
                    }
                }
            }
            Popup::Settings(selected) => {
                if step != 0 {
                    return;
                }
                if !inside {
                    self.popup = Popup::None;
                } else if let Some(row) = row.filter(|row| *row < settings_rows) {
                    if row == *selected {
                        self.on_popup_key(KeyEvent::from(KeyCode::Enter));
                    } else {
                        *selected = row;
                    }
                }
            }
            // a yes/no question is answered with its buttons or y / n, a click beside them does nothing
            Popup::Confirm(..) => {}
            Popup::Help => {
                if step == 0 {
                    self.popup = Popup::None;
                }
            }
            Popup::None => {}
        }
    }

    fn on_form_key(&mut self, key: KeyEvent) {
        let fields = self.visible_fields();
        let position = fields.iter().position(|field| *field == self.focus).unwrap_or(0);
        // The selected field can be hidden after a change of the tab or the video: then the first field is selected
        self.focus = fields[position];
        // While an encode runs, the video, the output folder and the CRF value stay as they are (choices are locked in change_choice)
        let edits_text = matches!(key.code, KeyCode::Char('b') | KeyCode::Enter) && self.focus != Field::Start;
        if self.encoding() && edits_text {
            return;
        }
        match key.code {
            KeyCode::Up => self.focus = fields[position.saturating_sub(1)],
            KeyCode::Down => self.focus = fields[(position + 1).min(fields.len() - 1)],
            KeyCode::Left => self.change_choice(-1),
            KeyCode::Right => self.change_choice(1),
            KeyCode::Char('b') => self.open_picker(),
            KeyCode::Enter => match self.focus {
                Field::Input => self.editing = Some(self.input.clone()),
                Field::Library => self.editing = Some(self.library.clone()),
                Field::Output => self.editing = Some(self.output_folder.clone()),
                Field::CustomCrf => self.editing = Some(self.custom_crf.clone()),
                Field::TargetMb => self.editing = Some(self.target_mb.clone()),
                Field::Start => self.start(),
                _ => self.change_choice(1),
            },
            _ => {}
        }
    }

    // Typing in a text field: Enter keeps the text, Esc drops it, Ctrl+U clears it
    fn on_edit_key(&mut self, key: KeyEvent) {
        let Some(text) = self.editing.as_mut() else { return };
        match key.code {
            KeyCode::Char('u') if key.modifiers.contains(KeyModifiers::CONTROL) => text.clear(),
            KeyCode::Char(character) => text.push(character),
            KeyCode::Backspace => {
                text.pop();
            }
            KeyCode::Esc => self.editing = None,
            KeyCode::Enter => {
                let text = self.editing.take().unwrap_or_default();
                match self.focus {
                    Field::Input => self.set_input(text.trim()),
                    Field::Library => self.set_library(text.trim()),
                    Field::Output => self.set_output_folder(text.trim()),
                    Field::CustomCrf => self.custom_crf = text.trim().to_string(),
                    Field::TargetMb => self.target_mb = text.trim().to_string(),
                    _ => {}
                }
            }
            _ => {}
        }
    }

    // Left / Right on a choice field: the previous / next choice (wraps around)
    fn change_choice(&mut self, step: isize) {
        if self.encoding() {
            return;
        }
        let turn = |index: usize, count: usize| ((index as isize + step).rem_euclid(count as isize)) as usize;
        match self.focus {
            Field::Codec => {
                self.codec = if self.codec == Codec::Hevc { Codec::Av1 } else { Codec::Hevc };
                // AV1 has no Lossless (only HEVC lossless is proven), so Lossless becomes Good
                if self.codec == Codec::Av1 && self.quality == Quality::Lossless {
                    self.quality = Quality::Good;
                }
            }
            Field::Ratio => self.ratio = turn(self.ratio, form::RATIO_CHOICES.len()),
            Field::WhatsappMode => self.whatsapp_mode = turn(self.whatsapp_mode, form::WHATSAPP_MODE_CHOICES.len()),
            Field::PerFolder => self.per_folder = turn(self.per_folder, 2),
            Field::MergeMode => {
                let choices = self.merge_mode_choices();
                let index = choices.iter().position(|choice| choice.1 == self.merge_mode_key()).unwrap_or(0);
                let key = choices[turn(index, choices.len())].1;
                self.merge_mode = form::MERGE_MODE_CHOICES.iter().position(|choice| choice.1 == key).unwrap_or(0);
            }
            Field::Subtitles => self.subtitles = turn(self.subtitles, form::MERGE_SUBTITLE_CHOICES.len()),
            Field::Quality => {
                let choices = self.quality_choices();
                let index = choices.iter().position(|choice| choice.1 == self.mode_quality()).unwrap_or(0);
                self.quality = choices[turn(index, choices.len())].1;
            }
            Field::Preset => self.preset = turn(self.preset, 2),
            Field::Resolution => self.resolution = turn(self.resolution, form::RESOLUTION_CHOICES.len()),
            Field::Hdr => self.hdr = turn(self.hdr, 2),
            Field::Fps => {
                if self.is_lossless() {
                    self.lossless_fps = turn(self.lossless_fps, form::LOSSLESS_FPS_CHOICES.len());
                } else {
                    self.fps = turn(self.fps, form::FPS_CHOICES.len());
                }
            }
            Field::VfrType => self.vfr_type = turn(self.vfr_type, 2),
            Field::IncludeAudio if !self.speed_up_without_audio() => self.include_audio = turn(self.include_audio, 2),
            // A new mono or type answer brings Audio back to the recommended choice for these answers
            Field::Mono => {
                self.mono = turn(self.mono, 2);
                self.audio_key.clear();
            }
            Field::AudioType => {
                self.audio_type = turn(self.audio_type, 2);
                self.audio_key.clear();
            }
            Field::Audio => self.turn_audio(step),
            _ => {}
        }
    }

    fn set_input(&mut self, path: &str) {
        self.input = path.to_string();
        self.video = None;
        self.video_check.stop();
        if path.is_empty() {
            return;
        }
        match core::probe(path) {
            Ok(values) => {
                self.video = Some(values);
                self.add_log(&format!("Video: {} ({})", path, self.video_summary()));
                if self.video_has_audio() {
                    self.start_audio_check();
                }
            }
            Err(error) => self.add_log(&format!("Cannot use this video: {}", error)),
        }
    }

    // The left/right check reads the whole audio track, so it starts at once in the background (like a media library
    // scan) and is usually done before the user has gone through the other choices
    fn start_audio_check(&mut self) {
        let files = vec![self.input.clone()];
        if let Err(error) = self.video_check.start(files) {
            self.add_log(&error);
        }
    }

    // Stops both left/right checks (when the app ends)
    pub fn stop_audio_check(&mut self) {
        self.video_check.stop();
        self.library_check.stop();
        if let Some(job) = self.library_scan.take() {
            core::cancel(&job);
        }
    }

    fn read_audio_check_events(&mut self) {
        if self.video_check.read_events() {
            self.add_log(&self.video_check.text());
        }
        if self.library_check.read_events() {
            self.add_log(&self.library_check.text());
        }
    }

    // ===== Merge Library: the library folder =====

    // A new library: merge-scan reads every video (one ffprobe each) in the background; the left/right check of all videos
    // with audio starts when it is done
    fn set_library(&mut self, path: &str) {
        if let Some(job) = self.library_scan.take() {
            core::cancel(&job);
        }
        self.library_check.stop();
        self.library = path.to_string();
        self.library_values.clear();
        self.library_videos.clear();
        self.library_subtitles.clear();
        if path.is_empty() {
            return;
        }
        if !Path::new(path).is_dir() {
            self.add_log(&format!("Folder not found: '{}'. Please choose the folder of the library.", path));
            return;
        }
        match core::start(JobKind::Scan, vec!["merge-scan".to_string(), "--".to_string(), path.to_string()]) {
            Ok(job) => {
                self.library_scan = Some(job);
                self.add_log(&format!("Library: {} - reading the video details...", path));
            }
            Err(error) => self.add_log(&error),
        }
    }

    fn read_library_scan_events(&mut self) {
        let Some(job) = &self.library_scan else { return };
        let events: Vec<CoreEvent> = job.events.try_iter().collect();
        for event in events {
            match event {
                CoreEvent::Log(_) => {}
                CoreEvent::Value(key, value) => match key.as_str() {
                    "video" => {
                        let mut parts = value.splitn(3, '|');
                        let duration = parts.next().and_then(|text| text.parse().ok()).unwrap_or(0);
                        let audio = parts.next() == Some("yes");
                        self.library_videos.push((duration, audio, parts.next().unwrap_or("").to_string()));
                    }
                    "subtitles" => {
                        let (count, label) = value.split_once('|').unwrap_or(("0", ""));
                        self.library_subtitles.push((count.to_string(), label.to_string()));
                    }
                    "unreadable" => self.add_log(&format!("No video or no duration that ffprobe can read: {}", value)),
                    "note" | "error" => self.add_log(&value),
                    _ => {
                        self.library_values.insert(key, value);
                    }
                },
                CoreEvent::Finished(code) => {
                    self.library_scan = None;
                    self.on_library_scanned(code == Some(0));
                }
            }
        }
    }

    // Lists the videos in the log (the order of the merge, as Merger.ps1 shows it) and starts the left/right check
    fn on_library_scanned(&mut self, ok: bool) {
        if !ok {
            self.library_values.clear();
            self.add_log("The library cannot be merged, see the messages above.");
            return;
        }
        let total: u64 = self.library_videos.iter().map(|video| video.0).sum();
        self.add_log(&format!("Found {}, {} in total, in this order:", video_count_text(self.library_videos.len()), format_duration(total as f64 / 1e6)));
        let lines: Vec<String> = self.library_videos.iter().enumerate().map(|(index, video)| format!("{:4}. {}  ({})", index + 1, video.2, format_duration(video.0 as f64 / 1e6))).collect();
        for line in lines {
            self.add_log(&line);
        }
        self.add_log(&self.subtitles_found_text());
        let files: Vec<String> = self.library_videos.iter().filter(|video| video.1).map(|video| format!("{}/{}", self.library_value("library"), video.2)).collect();
        if !files.is_empty() {
            if let Err(error) = self.library_check.start(files) {
                self.add_log(&error);
            }
        }
    }

    // "Subtitles found: 'und' in 3 of 9 videos, ..." (as Merger.ps1)
    fn subtitles_found_text(&self) -> String {
        if self.library_subtitles.is_empty() {
            return "No subtitles found (.vtt, .srt, .ass, .ssa next to the videos, or text subtitle tracks in the videos).".to_string();
        }
        let labels: Vec<String> = self.library_subtitles.iter().map(|(count, label)| format!("'{}' in {} of {} videos", label, count, self.library_videos.len())).collect();
        format!("Subtitles found: {}", labels.join(", "))
    }

    // First line of the side panel in Merge Library
    pub fn library_summary(&self) -> String {
        if self.library.is_empty() {
            return "No library chosen".to_string();
        }
        if self.library_scan.is_some() {
            let number = self.library_value("probe_number");
            let count = self.library_value("probe_count");
            if count.is_empty() {
                return "Looking for videos...".to_string();
            }
            return format!("Reading video details {} of {}...", if number.is_empty() { "0".to_string() } else { number }, count);
        }
        if !self.library_ready() {
            return "The library cannot be merged, see the log.".to_string();
        }
        let total: u64 = self.library_videos.iter().map(|video| video.0).sum();
        format!("{}, {} in total", video_count_text(self.library_videos.len()), format_duration(total as f64 / 1e6))
    }

    // The notes of Merge Library under the library info
    fn merge_notes(&self) -> Vec<String> {
        let mut notes = Vec::new();
        if !self.library_ready() {
            return notes;
        }
        if self.is_lossless() {
            let problem = self.merge_lossless_problem();
            if problem.is_empty() {
                notes.push("Lossless: every frame bit-identical to the decoded source, the audio is re-encoded.".to_string());
            } else {
                notes.push(format!("Lossless is not possible: {}. Please choose another mode.", problem));
            }
        }
        if self.library_value("any_hdr") == "yes" {
            if self.is_lossless() {
                notes.push("HDR videos found: Lossless keeps them as they are (HDR, not 8-bit).".to_string());
            } else {
                notes.push("HDR videos found: they are converted to SDR with tone mapping, the output is 8-bit.".to_string());
            }
        }
        if self.merge_mode_key() == "target-size" && self.with_audio() {
            notes.push("Audio: Opus 64k mono if left and right are the same, otherwise Opus 96k stereo (the size math subtracts the audio bitrate).".to_string());
        }
        notes.push(self.subtitles_found_text());
        notes.push("Parts are made in '<output name>.parts' next to the output and deleted at the end. If the merge stops, Start the same merge again: the finished parts are used again.".to_string());
        notes
    }

    // Total time left of a running merge (all its output files), counted down between the backend's updates
    pub fn merge_time_left_text(&self) -> Option<String> {
        let (seconds, at) = self.merge_left?;
        if seconds < 0.0 {
            return Some("Total: measuring the speed...".to_string());
        }
        Some(format!("Total (all parts and joins): about {} left", format_duration((seconds - at.elapsed().as_secs_f64()).max(0.0))))
    }

    fn set_output_folder(&mut self, path: &str) {
        if path.is_empty() || Path::new(path).is_dir() {
            self.output_folder = path.to_string();
        } else {
            self.add_log(&format!("Folder not found: '{}'. The output folder was not changed.", path));
        }
    }

    // b on the Video or Output field: the file browser, starting in the folder of the current value
    fn open_picker(&mut self) {
        let (mode, current) = match self.focus {
            Field::Input => (PickerMode::Video, self.input.clone()),
            Field::Library => (PickerMode::Folder, self.library.clone()),
            Field::Output => (PickerMode::Folder, self.output_folder.clone()),
            _ => return,
        };
        self.picker_field = self.focus;
        let current = PathBuf::from(current);
        let start = if current.is_dir() {
            current
        } else {
            current.parent().filter(|folder| folder.is_dir()).map(Path::to_path_buf).unwrap_or_else(home_folder)
        };
        self.popup = Popup::Picker(Picker::open(mode, &start));
    }

    fn on_popup_key(&mut self, key: KeyEvent) {
        let settings_rows = self.settings_rows();
        match &mut self.popup {
            Popup::Picker(picker) => match key.code {
                KeyCode::Up => picker.move_by(-1),
                KeyCode::Down => picker.move_by(1),
                KeyCode::PageUp => picker.move_by(-10),
                KeyCode::PageDown => picker.move_by(10),
                KeyCode::Home => picker.move_by(-100000),
                KeyCode::End => picker.move_by(100000),
                KeyCode::Backspace | KeyCode::Left => picker.go_up(),
                KeyCode::Esc => self.popup = Popup::None,
                KeyCode::Enter | KeyCode::Right => {
                    if let PickerResult::Chosen(path) = picker.enter() {
                        self.popup = Popup::None;
                        let text = path.to_string_lossy().to_string();
                        match self.picker_field {
                            Field::Input => self.set_input(&text),
                            Field::Library => self.set_library(&text),
                            _ => self.set_output_folder(&text),
                        }
                    }
                }
                _ => {}
            },
            Popup::Settings(row) => match key.code {
                KeyCode::Up => *row = (*row + settings_rows - 1) % settings_rows,
                KeyCode::Down => *row = (*row + 1) % settings_rows,
                KeyCode::Left | KeyCode::Right | KeyCode::Enter => {
                    let turn = |index: usize, count: usize| if key.code == KeyCode::Left { (index + count - 1) % count } else { (index + 1) % count };
                    match *row {
                        0 => self.theme = turn(self.theme, THEMES.len()),
                        1 => {
                            self.border_mode = turn(self.border_mode, BORDER_CHOICES.len());
                            self.apply_border_mode();
                        }
                        2 => self.encoder_mode = turn(self.encoder_mode, ENCODER_CHOICES.len()),
                        _ => self.ask_switch_ffmpeg(),
                    }
                }
                KeyCode::Esc | KeyCode::Char('s') | KeyCode::Char('q') => self.popup = Popup::None,
                _ => {}
            },
            Popup::Confirm(_, action) => {
                let action = *action;
                self.popup = Popup::None;
                if key.code == KeyCode::Char('y') || key.code == KeyCode::Char('Y') {
                    self.run_confirmed(action);
                }
            }
            Popup::Help => self.popup = Popup::None,
            Popup::None => {}
        }
    }

    fn ask_quit(&mut self) {
        if self.encoding() {
            self.popup = Popup::Confirm("An encode is running. Cancel it and quit?".to_string(), ConfirmAction::CancelAndQuit);
        } else {
            self.should_quit = true;
        }
    }

    fn run_confirmed(&mut self, action: ConfirmAction) {
        match action {
            ConfirmAction::StartLosslessEncode => self.start_job(JobKind::Encode),
            ConfirmAction::CancelEncode => self.cancel_job(),
            ConfirmAction::SwitchFfmpeg => self.switch_ffmpeg(),
            ConfirmAction::CancelAndQuit => {
                self.quit_after_job = true;
                self.cancel_job();
            }
        }
    }

    // ===== running the backend =====

    // The options of "hevc-core.sh merge" for the Merge Library tab (see the header of hevc-core.sh)
    fn merge_options(&self) -> Result<Vec<String>, String> {
        let mode = self.merge_mode_key();
        let mut options = vec!["--mode".to_string(), mode.to_string()];
        if mode == "speedup" {
            options.extend(["--ratio".to_string(), form::RATIO_CHOICES[self.ratio].to_string()]);
        }
        options.extend(["--codec".to_string(), if self.codec == Codec::Av1 { "av1" } else { "hevc" }.to_string()]);
        if mode == "reduce" || mode == "speedup" {
            let quality = match self.mode_quality() {
                Quality::Normal => "normal".to_string(),
                Quality::Low => "low".to_string(),
                Quality::Custom => {
                    let max = form::max_crf(self.codec);
                    match self.custom_crf.parse::<u32>() {
                        Ok(value) if (1..=max).contains(&value) => value.to_string(),
                        _ => return Err(format!("CRF value must be a whole number from 1 to {}.", max)),
                    }
                }
                _ => "good".to_string(),
            };
            options.extend(["--quality".to_string(), quality]);
        }
        if mode == "target-size" {
            options.extend(["--target-mb".to_string(), self.target_size_mb()?.to_string()]);
        }
        options.extend(["--resolution".to_string(), form::RESOLUTION_CHOICES[self.resolution].1.to_string()]);
        options.extend(["--preset".to_string(), form::preset_choices(self.codec)[self.preset].1.to_string()]);
        let fps = if self.is_lossless() { form::LOSSLESS_FPS_CHOICES[self.lossless_fps].1 } else { form::FPS_CHOICES[self.fps].1 };
        options.extend(["--fps".to_string(), fps.to_string()]);
        options.extend(["--vfr-type".to_string(), form::VFR_TYPE_CHOICES[self.vfr_type].1.to_string()]);
        if self.with_audio() && mode == "target-size" {
            options.extend(["--audio".to_string(), "opus-96".to_string(), "--mono".to_string(), if self.size_target_mono() { "yes" } else { "no" }.to_string()]);
        } else if self.with_audio() {
            options.extend(["--audio".to_string(), self.selected_audio_key().to_string()]);
            options.extend(["--mono".to_string(), if self.audio_answers().0 { "yes" } else { "no" }.to_string()]);
        } else {
            options.extend(["--audio".to_string(), "none".to_string()]);
        }
        options.extend(["--per-folder".to_string(), if self.per_folder_chosen() { "yes" } else { "no" }.to_string()]);
        let subtitles = if self.library_subtitles.is_empty() { "none" } else { form::MERGE_SUBTITLE_CHOICES[self.subtitles].1 };
        options.extend(["--subtitles".to_string(), subtitles.to_string()]);
        if !self.output_folder.is_empty() {
            options.extend(["--output-dir".to_string(), self.output_folder.clone()]);
        }
        if let (true, Some((kind, _))) = (self.encoder_choice().0, self.gpu_for_codec()) {
            options.extend(["--gpu".to_string(), kind]);
        }
        Ok(options)
    }

    // The backend options for the current choices (see the header of hevc-core.sh)
    fn core_options(&self) -> Result<Vec<String>, String> {
        if self.is_merge() {
            return self.merge_options();
        }
        let mut options = vec!["--mode".to_string(), TAB_MODES[self.tab].to_string()];
        if self.tab == 2 {
            options.extend(["--whatsapp-mode".to_string(), form::WHATSAPP_MODE_CHOICES[self.whatsapp_mode].1.to_string()]);
        }
        if self.is_whatsapp_size() {
            options.extend(["--target-mb".to_string(), self.target_size_mb()?.to_string()]);
        }
        options.extend(["--resolution".to_string(), form::RESOLUTION_CHOICES[self.resolution].1.to_string()]);
        if self.is_speed_up() {
            options.extend(["--ratio".to_string(), form::RATIO_CHOICES[self.ratio].to_string()]);
        }
        options.push("--codec".to_string());
        options.push(if self.codec == Codec::Av1 { "av1" } else { "hevc" }.to_string());
        // WhatsApp 2-pass: no quality, the size math decides the bitrate
        if !self.is_whatsapp_two_pass() {
            let quality = match self.mode_quality() {
                Quality::Good => "good".to_string(),
                Quality::Normal => "normal".to_string(),
                Quality::Low => "low".to_string(),
                Quality::Lossless => "lossless".to_string(),
                Quality::Custom => {
                    let max = form::max_crf(self.codec);
                    match self.custom_crf.parse::<u32>() {
                        Ok(value) if (1..=max).contains(&value) => value.to_string(),
                        _ => return Err(format!("CRF value must be a whole number from 1 to {}.", max)),
                    }
                }
            };
            options.extend(["--quality".to_string(), quality]);
        }
        options.extend(["--preset".to_string(), form::preset_choices(self.codec)[self.preset].1.to_string()]);
        let fps = if self.is_lossless() { form::LOSSLESS_FPS_CHOICES[self.lossless_fps].1 } else { form::FPS_CHOICES[self.fps].1 };
        options.extend(["--fps".to_string(), fps.to_string()]);
        options.extend(["--vfr-type".to_string(), form::VFR_TYPE_CHOICES[self.vfr_type].1.to_string()]);
        options.extend(["--hdr".to_string(), form::hdr_choices(self.codec)[self.hdr].1.to_string()]);
        if self.is_whatsapp_two_pass() && self.with_audio() {
            options.extend(["--audio".to_string(), "opus-96".to_string()]);
            options.extend(["--mono".to_string(), if self.size_target_mono() { "yes" } else { "no" }.to_string()]);
        } else if self.with_audio() {
            options.extend(["--audio".to_string(), self.selected_audio_key().to_string()]);
            options.extend(["--mono".to_string(), if self.audio_answers().0 { "yes" } else { "no" }.to_string()]);
        } else {
            options.extend(["--audio".to_string(), "none".to_string()]);
        }
        if !self.output_folder.is_empty() {
            options.extend(["--output-dir".to_string(), self.output_folder.clone()]);
        }
        if let (true, Some((kind, _))) = (self.encoder_choice().0, self.gpu_for_codec()) {
            options.extend(["--gpu".to_string(), kind]);
        }
        Ok(options)
    }

    // Start: lossless first estimates the size (Windows does the same), everything else encodes at once
    fn start(&mut self) {
        if self.encoding() {
            return;
        }
        if self.is_merge() {
            if self.library_scan.is_some() {
                self.add_log("Reading the video details of the library. Start is possible when it is done.");
                return;
            }
            if !self.library_ready() {
                self.add_log("Choose a library first (Library field: Enter to type a folder, b to browse).");
                return;
            }
            if self.is_lossless() && !self.merge_lossless_problem().is_empty() {
                self.add_log(&format!("Lossless is not possible: {}. Please choose another mode.", self.merge_lossless_problem()));
                return;
            }
        } else if self.video.is_none() {
            self.add_log("Choose a video first (Video field: Enter to type a path, b to browse).");
            return;
        }
        if let Err(error) = self.core_options() {
            self.add_log(&error);
            return;
        }
        if self.with_audio() && !self.audio_check_done() {
            self.add_log(&self.audio_check_text());
            return;
        }
        if self.is_lossless() {
            self.add_log("Lossless: estimating the output size with short test encodes (no file is written)...");
            self.start_job(JobKind::Estimate);
        } else {
            self.start_job(JobKind::Encode);
        }
    }

    fn start_job(&mut self, kind: JobKind) {
        let Ok(mut arguments) = self.core_options() else { return };
        if self.is_merge() {
            // merge --estimate-lossless only prints the size estimate
            arguments.insert(0, "merge".to_string());
            if kind == JobKind::Estimate {
                arguments.push("--estimate-lossless".to_string());
            }
            arguments.push("--".to_string());
            arguments.push(self.library.clone());
        } else {
            let command = if kind == JobKind::Estimate { "estimate-lossless" } else { "encode" };
            arguments.insert(0, command.to_string());
            arguments.push("--".to_string());
            arguments.push(self.input.clone());
        }
        // An encode runs on when the terminal closes (start_detached); the size estimate is short and ends with the app
        let started = if kind == JobKind::Encode { core::start_detached(kind, arguments) } else { core::start(kind, arguments) };
        match started {
            Ok(job) => {
                self.job = Some(job);
                self.job_values.clear();
                self.progress = Progress::default();
                self.status = if kind == JobKind::Estimate { "Estimating size...".to_string() } else { "Encoding...".to_string() };
                self.merge_left = None;
                self.log_scroll = 0;
            }
            Err(error) => self.add_log(&error),
        }
    }

    fn cancel_job(&mut self) {
        if let Some(job) = &self.job {
            core::cancel(job);
            self.add_log("Cancelling...");
        }
    }

    // Reads everything the backend printed since the last screen update
    pub fn read_core_events(&mut self) {
        self.read_audio_check_events();
        self.read_library_scan_events();
        self.read_gpu_detect_events();
        self.read_ffmpeg_switch_events();
        let Some(job) = &self.job else { return };
        let kind = job.kind;
        let events: Vec<CoreEvent> = job.events.try_iter().collect();
        let mut values: HashMap<String, String> = HashMap::new();
        let mut finished = None;
        for event in events {
            match event {
                CoreEvent::Log(line) => self.add_log(&line),
                CoreEvent::Value(key, value) => {
                    self.on_core_value(&key, &value);
                    values.insert(key, value);
                }
                CoreEvent::Finished(code) => finished = Some(code),
            }
        }
        self.job_values.extend(values);
        if let Some(code) = finished {
            let folder = self.job.take().and_then(|job| job.folder);
            self.on_job_finished(kind, code);
            if let Some(folder) = folder {
                core::remove_job_folder(&folder);
            }
        }
    }

    // An encode of an earlier run of the app: one that still runs is followed again (the terminal was closed or the SSH
    // connection dropped); else one that ended while the app was closed is shown (its messages, then DONE or Failed).
    // shortcut: one job per start; more job folders (rare: several encodes ended while the app was closed) come next start
    fn reattach_job(&mut self) {
        let jobs = core::found_jobs();
        let Some(found) = jobs.iter().rev().find(|job| job.running).or_else(|| jobs.first()) else { return };
        let arguments = found.arguments.clone();
        self.tab = if arguments.first().map(String::as_str) == Some("merge") {
            3
        } else {
            let value = |option: &str| arguments.iter().position(|argument| argument == option).and_then(|index| arguments.get(index + 1));
            if let Some(mode) = value("--whatsapp-mode") {
                self.whatsapp_mode = form::WHATSAPP_MODE_CHOICES.iter().position(|choice| choice.1 == mode).unwrap_or(0);
            }
            value("--mode").and_then(|mode| TAB_MODES.iter().position(|tab_mode| tab_mode == mode)).unwrap_or(0)
        };
        let command = format!("hevc-core.sh {}", arguments.join(" "));
        if found.running {
            self.reattach_note = Some(format!("Re-attached: this encode started earlier and still runs (pid {}): {}", found.pid, command));
            self.status = "Encoding...".to_string();
        } else {
            self.reattach_note = Some(format!("This encode ended while the app was closed (its messages are above): {}", command));
        }
        self.job = Some(core::follow(JobKind::Encode, found.pid, found.folder.clone()));
        self.job_values.clear();
        self.progress = Progress::default();
        self.merge_left = None;
    }

    fn on_core_value(&mut self, key: &str, value: &str) {
        match key {
            "note" | "error" => self.add_log(value),
            "subtitle_file" => self.add_log(&format!("Subtitles: {}", value)),
            "caught_up" => {
                if let Some(note) = self.reattach_note.take() {
                    self.add_log(&note);
                }
            }
            "merge_left_s" => self.merge_left = value.parse().ok().map(|seconds| (seconds, Instant::now())),
            // A new ffmpeg run (2-pass: pass 1, pass 2; WhatsApp detailed: speed-up, then maybe the 2-pass): its own progress
            "step" => {
                self.status = format!("Encoding: {}", value);
                self.progress.out_time_us = 0;
            }
            "command" => self.add_log(&format!("Running command: {}", value)),
            "duration_us" => self.progress.duration_us = value.parse().unwrap_or(0),
            "out_time_us" => self.progress.out_time_us = value.parse().unwrap_or(self.progress.out_time_us),
            "speed" => self.progress.speed = value.trim().to_string(),
            "fps" => self.progress.fps = value.trim().to_string(),
            _ => {}
        }
    }

    fn on_job_finished(&mut self, kind: JobKind, code: Option<i32>) {
        let values = std::mem::take(&mut self.job_values);
        if kind == JobKind::Estimate {
            if code != Some(0) {
                self.status = "Estimate failed".to_string();
                self.add_log("Lossless: the size estimate failed, see the log above.");
                return;
            }
            let get = |key: &str| values.get(key).cloned().unwrap_or_default();
            if get("larger_than_input") == "unknown" {
                self.status = String::new();
                self.popup = Popup::Confirm(
                    "Lossless: the size could not be estimated (no test encode worked). Lossless output is often larger than the input. Continue anyway?".to_string(),
                    ConfirmAction::StartLosslessEncode,
                );
                return;
            }
            self.add_log(&format!("Lossless: estimated output size about {} MB, input size {} MB.", get("output_mb"), get("input_mb")));
            if get("larger_than_input") == "yes" {
                self.status = String::new();
                self.popup = Popup::Confirm(
                    "The output size may not be less than the input: lossless keeps every pixel exactly, also the compression artifacts of the input. Continue anyway?".to_string(),
                    ConfirmAction::StartLosslessEncode,
                );
            } else {
                self.start_job(JobKind::Encode);
            }
            return;
        }
        let output = values.get("output").cloned().unwrap_or_default();
        let merge = values.contains_key("merge_files");
        self.merge_left = None;
        match values.get("result").map(String::as_str) {
            Some("done") if merge => {
                self.status = "Done".to_string();
                self.progress.out_time_us = self.progress.duration_us;
                self.add_log("DONE: the merge is finished (the output files are listed above).");
            }
            Some("cancelled") if merge => self.status = "Cancelled".to_string(),
            Some("done") => {
                let size = values.get("size_bytes").and_then(|value| value.parse::<f64>().ok()).unwrap_or(0.0);
                self.status = "Done".to_string();
                self.progress.out_time_us = self.progress.duration_us;
                self.add_log(&format!("DONE: output file name is {} ({:.1} MB)", output, size / 1048576.0));
            }
            Some("cancelled") => {
                self.status = "Cancelled".to_string();
                self.add_log("Cancelled. The unfinished output file was deleted.");
            }
            _ => {
                self.status = "Failed".to_string();
                self.add_log(&format!("Failed (backend exit code {}), see the ffmpeg messages above.", code.map(|value| value.to_string()).unwrap_or_else(|| "none".to_string())));
            }
        }
        if self.quit_after_job {
            self.should_quit = true;
        }
    }
}

// The left/right check (hevc-core.sh check-audio) of one video, or of all videos with audio of a library
#[derive(Default)]
struct AudioCheck {
    job: Option<Job>,
    values: HashMap<String, String>,
    progress: Progress,
}

impl AudioCheck {
    fn start(&mut self, files: Vec<String>) -> Result<(), String> {
        self.stop();
        let mut arguments = vec!["check-audio".to_string(), "--".to_string()];
        arguments.extend(files);
        self.job = Some(core::start(JobKind::AudioCheck, arguments)?);
        Ok(())
    }

    fn stop(&mut self) {
        if let Some(job) = self.job.take() {
            core::cancel(&job);
        }
        self.values.clear();
        self.progress = Progress::default();
    }

    // Reads what the check printed since the last screen update; true when it has just ended
    fn read_events(&mut self) -> bool {
        let Some(job) = &self.job else { return false };
        let events: Vec<CoreEvent> = job.events.try_iter().collect();
        let mut finished = false;
        for event in events {
            match event {
                CoreEvent::Log(_) => {}
                CoreEvent::Value(key, value) => {
                    match key.as_str() {
                        "duration_us" => {
                            self.progress.duration_us = value.parse().unwrap_or(0);
                            self.progress.out_time_us = 0;
                        }
                        "out_time_us" => self.progress.out_time_us = value.parse().unwrap_or(self.progress.out_time_us),
                        _ => {}
                    }
                    self.values.insert(key, value);
                }
                CoreEvent::Finished(_) => finished = true,
            }
        }
        if finished {
            self.job = None;
            if !self.values.contains_key("same_left_right") {
                // e.g. the core could not start ffmpeg: stereo, as for a failed check
                self.values.insert("same_left_right".to_string(), "no".to_string());
                self.values.insert("text".to_string(), "The left/right check did not work, the audio stays stereo.".to_string());
            }
        }
        finished
    }

    // "Checking ... 45%" (several videos: "video 3 of 120, 45%") while it runs, its result line when it is done
    fn text(&self) -> String {
        let get = |key: &str| self.values.get(key).cloned().unwrap_or_default();
        if self.job.is_some() {
            let percent = if self.progress.duration_us > 0 { (self.progress.out_time_us as f64 / self.progress.duration_us as f64 * 100.0).clamp(0.0, 99.0) } else { 0.0 };
            let count = get("file_count");
            if !count.is_empty() {
                return format!("Checking if left and right are the same (whole audio tracks): video {} of {}, {:.0}%. Start is possible when it is done.", get("file_number"), count, percent);
            }
            return format!("Checking if left and right are the same (whole audio track): {:.0}%. Start is possible when it is done.", percent);
        }
        get("text")
    }
}

fn gpu_kind_text(kind: &str) -> &str {
    match kind {
        "nvenc" => "NVENC",
        "qsv" => "QSV",
        _ => "VAAPI",
    }
}

// "1 video", "2 videos"
fn video_count_text(count: usize) -> String {
    if count == 1 { "1 video".to_string() } else { format!("{} videos", count) }
}

// h:mm:ss, e.g. 1:05:09
pub fn format_duration(seconds: f64) -> String {
    let total = seconds.max(0.0).round() as u64;
    format!("{}:{:02}:{:02}", total / 3600, total / 60 % 60, total % 60)
}
