// The state of the app and what each key does.

use std::collections::HashMap;
use std::path::{Path, PathBuf};

use ratatui::crossterm::event::{KeyCode, KeyEvent, KeyModifiers};

use crate::core::{self, CoreEvent, Job, JobKind};
use crate::form::{self, Codec, Field, Quality};
use crate::picker::{Picker, PickerMode, PickerResult};
use crate::settings::{home_folder, Settings};
use crate::theme::{self, ThemeKind};

pub const TAB_TITLES: [&str; 5] = ["Reduce quality", "WhatsApp 180 MB", "Speed up", "All in one", "Merge library"];

// Text shown on the tabs that are not built yet (milestone 1 = Reduce quality only)
pub const NOT_YET_TEXT: &str = "This tab comes in a later milestone. Milestone 1 of the Linux version has Reduce quality only.";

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
}

// Progress of the running encode, from the backend's -progress lines
#[derive(Default)]
pub struct Progress {
    pub duration_us: u64,
    pub out_time_us: u64,
    pub speed: String,
    pub fps: String,
}

pub struct App {
    pub tab: usize,
    pub theme: ThemeKind,
    pub ascii_borders: bool,
    pub border_mode: usize,
    pub input: String,
    pub output_folder: String,
    pub video: Option<HashMap<String, String>>,
    pub codec: Codec,
    pub quality: Quality,
    pub custom_crf: String,
    pub preset: usize,
    pub hdr: usize,
    pub fps: usize,
    pub lossless_fps: usize,
    pub vfr_type: usize,
    // Audio: 0 = with audio, 1 = without; mono 0 = yes, 1 = no; audio_type 0 = mixed or music, 1 = human voice;
    // audio_key = the chosen --audio key, "" = the recommended one (it changes with the answers)
    pub include_audio: usize,
    pub mono: usize,
    pub audio_type: usize,
    pub audio_key: String,
    // The left/right check of the chosen video (check-audio), started as soon as the video is chosen
    audio_check: Option<Job>,
    audio_check_values: HashMap<String, String>,
    audio_check_progress: Progress,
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
}

// Border choice in Settings: Auto (Unicode if the terminal is UTF-8), Unicode, ASCII
pub const BORDER_CHOICES: [&str; 3] = ["Auto", "Unicode", "ASCII"];

impl App {
    pub fn new() -> App {
        let settings = Settings::load();
        let theme = if settings.get("theme", "dark") == "light" { ThemeKind::Light } else { ThemeKind::Dark };
        let codec = if settings.get("codec", "hevc") == "av1" { Codec::Av1 } else { Codec::Hevc };
        let border_mode = settings.get_index("borders", 0).min(BORDER_CHOICES.len() - 1);
        let mut app = App {
            tab: 0,
            theme,
            ascii_borders: false,
            border_mode,
            input: String::new(),
            output_folder: settings.get("output_folder", ""),
            video: None,
            codec,
            quality: Quality::Good,
            custom_crf: String::new(),
            preset: settings.get_index("preset", 0).min(1),
            hdr: 0,
            fps: settings.get_index("fps", 0).min(form::FPS_CHOICES.len() - 1),
            lossless_fps: 0,
            vfr_type: settings.get_index("vfr_type", 0).min(1),
            include_audio: settings.get_index("include_audio", 0).min(1),
            mono: settings.get_index("mono", 0).min(1),
            audio_type: settings.get_index("audio_type", 0).min(1),
            audio_key: settings.get("audio_key", ""),
            audio_check: None,
            audio_check_values: HashMap::new(),
            audio_check_progress: Progress::default(),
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
            settings,
        };
        app.apply_border_mode();
        app.add_log("WELCOME TO HEVC Transcoder output is tuned 8-bit HEVC or AV1.");
        app.add_log(&format!("Backend: {}", core::core_path().display()));
        app
    }

    pub fn save_settings(&mut self) {
        let theme = if self.theme == ThemeKind::Light { "light" } else { "dark" };
        let codec = if self.codec == Codec::Av1 { "av1" } else { "hevc" };
        self.settings.set("theme", theme);
        self.settings.set("codec", codec);
        self.settings.set("borders", self.border_mode);
        self.settings.set("output_folder", &self.output_folder);
        self.settings.set("preset", self.preset);
        self.settings.set("fps", self.fps);
        self.settings.set("vfr_type", self.vfr_type);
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

    fn is_lossless(&self) -> bool {
        self.quality == Quality::Lossless
    }

    fn video_value(&self, key: &str) -> String {
        self.video.as_ref().and_then(|values| values.get(key).cloned()).unwrap_or_default()
    }

    pub fn video_is_hdr(&self) -> bool {
        !self.video_value("hdr").is_empty()
    }

    fn video_has_audio(&self) -> bool {
        self.video_value("audio") == "yes"
    }

    fn with_audio(&self) -> bool {
        self.video_has_audio() && self.include_audio == 0
    }

    // The check is done when it printed same_left_right (a failed check prints "no": the audio stays stereo)
    fn audio_check_value(&self, key: &str) -> String {
        self.audio_check_values.get(key).cloned().unwrap_or_default()
    }

    fn audio_check_done(&self) -> bool {
        self.audio_check.is_none() && !self.audio_check_value("same_left_right").is_empty()
    }

    // (mono, voice) for the Audio rules: mono if the source is mono, or left and right are the same and "Yes, mono" is chosen
    fn audio_answers(&self) -> (bool, bool) {
        let mono = self.audio_check_value("all_mono") == "yes" || (self.audio_check_value("same_left_right") == "yes" && self.mono == 0);
        (mono, self.audio_type == 1)
    }

    // The chosen Audio key if it fits the answers, else the recommended one
    fn selected_audio_key(&self) -> &'static str {
        let (mono, voice) = self.audio_answers();
        let (enabled, recommended) = form::audio_rules(mono, voice);
        enabled.iter().copied().find(|key| *key == self.audio_key).unwrap_or(recommended)
    }

    // Left / Right on Audio: the previous / next choice of the fixed list that fits the answers (the others are skipped)
    fn turn_audio(&mut self, step: isize) {
        let (mono, voice) = self.audio_answers();
        let (enabled, _) = form::audio_rules(mono, voice);
        let keys: Vec<&str> = form::AUDIO_CHOICES.iter().map(|choice| choice.1).filter(|key| enabled.contains(key)).collect();
        let index = keys.iter().position(|key| *key == self.selected_audio_key()).unwrap_or(0);
        self.audio_key = keys[((index as isize + step).rem_euclid(keys.len() as isize)) as usize].to_string();
    }

    // "Checking ... 45%" while the left/right check runs, its result line when it is done
    pub fn audio_check_text(&self) -> String {
        if self.audio_check.is_some() {
            let progress = &self.audio_check_progress;
            let percent = if progress.duration_us > 0 { (progress.out_time_us as f64 / progress.duration_us as f64 * 100.0).clamp(0.0, 99.0) } else { 0.0 };
            return format!("Checking if left and right are the same (whole audio track): {:.0}%. Start is possible when it is done.", percent);
        }
        self.audio_check_value("text")
    }

    // The fields shown now: CRF only for Custom CRF, HDR only for an HDR video (not lossless),
    // VFR type only for a VFR choice, Audio only if the video has audio
    pub fn visible_fields(&self) -> Vec<Field> {
        let mut fields = vec![Field::Input, Field::Output, Field::Codec, Field::Quality];
        if self.quality == Quality::Custom {
            fields.push(Field::CustomCrf);
        }
        fields.push(Field::Preset);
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
        if self.with_audio() {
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

    // Text shown as the value of a field
    pub fn field_value(&self, field: Field) -> String {
        match field {
            Field::Input => {
                if self.input.is_empty() { "(Enter: type a path, b: browse)".to_string() } else { self.input.clone() }
            }
            Field::Output => {
                if self.output_folder.is_empty() { "Same folder as the video (Enter: type, b: browse)".to_string() } else { self.output_folder.clone() }
            }
            Field::Codec => form::CODEC_CHOICES.iter().find(|choice| choice.1 == self.codec).map(|choice| choice.0).unwrap_or("").to_string(),
            Field::Quality => form::quality_choices(self.codec).iter().find(|choice| choice.1 == self.quality).map(|choice| choice.0).unwrap_or("").to_string(),
            Field::CustomCrf => {
                if self.custom_crf.is_empty() { format!("(Enter: type 1 to {}, higher value means more compression)", form::max_crf(self.codec)) } else { self.custom_crf.clone() }
            }
            Field::Preset => form::preset_choices(self.codec)[self.preset].0.to_string(),
            Field::Hdr => form::hdr_choices(self.codec)[self.hdr].0.to_string(),
            Field::Fps => {
                if self.is_lossless() { form::LOSSLESS_FPS_CHOICES[self.lossless_fps].0.to_string() } else { form::FPS_CHOICES[self.fps].0.to_string() }
            }
            Field::VfrType => form::VFR_TYPE_CHOICES[self.vfr_type].0.to_string(),
            Field::IncludeAudio => form::AUDIO_INCLUDE_CHOICES[self.include_audio].to_string(),
            Field::Mono => form::MONO_CHOICES[self.mono].to_string(),
            Field::AudioType => form::AUDIO_TYPE_CHOICES[self.audio_type].to_string(),
            Field::Audio => {
                let key = self.selected_audio_key();
                let text = form::AUDIO_CHOICES.iter().find(|choice| choice.1 == key).map(|choice| choice.0).unwrap_or("");
                let (mono, voice) = self.audio_answers();
                if key == form::audio_rules(mono, voice).1 { format!("{} (recommended)", text) } else { text.to_string() }
            }
            Field::Start => if self.encoding() { "[ Encoding... Esc: cancel ]".to_string() } else { "[ Start ]".to_string() },
        }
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
            KeyCode::Char('t') => self.toggle_theme(),
            KeyCode::Char('s') => self.popup = Popup::Settings(0),
            KeyCode::Char('?') | KeyCode::F(1) => self.popup = Popup::Help,
            KeyCode::Char(digit @ '1'..='5') => self.tab = digit as usize - '1' as usize,
            KeyCode::Tab => self.tab = (self.tab + 1) % TAB_TITLES.len(),
            KeyCode::BackTab => self.tab = (self.tab + TAB_TITLES.len() - 1) % TAB_TITLES.len(),
            KeyCode::PageUp => self.log_scroll = (self.log_scroll + 5).min(self.log.len()),
            KeyCode::PageDown => self.log_scroll = self.log_scroll.saturating_sub(5),
            KeyCode::Esc if self.encoding() => {
                self.popup = Popup::Confirm("Cancel the encode? The unfinished output file is deleted. (y/N)".to_string(), ConfirmAction::CancelEncode)
            }
            _ if self.tab == 0 => self.on_form_key(key),
            _ => {}
        }
    }

    fn on_form_key(&mut self, key: KeyEvent) {
        let fields = self.visible_fields();
        let position = fields.iter().position(|field| *field == self.focus).unwrap_or(0);
        match key.code {
            KeyCode::Up => self.focus = fields[position.saturating_sub(1)],
            KeyCode::Down => self.focus = fields[(position + 1).min(fields.len() - 1)],
            KeyCode::Left => self.change_choice(-1),
            KeyCode::Right => self.change_choice(1),
            KeyCode::Char('b') => self.open_picker(),
            KeyCode::Enter => match self.focus {
                Field::Input => self.editing = Some(self.input.clone()),
                Field::Output => self.editing = Some(self.output_folder.clone()),
                Field::CustomCrf => self.editing = Some(self.custom_crf.clone()),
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
                    Field::Output => self.set_output_folder(text.trim()),
                    Field::CustomCrf => self.custom_crf = text.trim().to_string(),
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
            Field::Quality => {
                let choices = form::quality_choices(self.codec);
                let index = choices.iter().position(|choice| choice.1 == self.quality).unwrap_or(0);
                self.quality = choices[turn(index, choices.len())].1;
            }
            Field::Preset => self.preset = turn(self.preset, 2),
            Field::Hdr => self.hdr = turn(self.hdr, 2),
            Field::Fps => {
                if self.is_lossless() {
                    self.lossless_fps = turn(self.lossless_fps, form::LOSSLESS_FPS_CHOICES.len());
                } else {
                    self.fps = turn(self.fps, form::FPS_CHOICES.len());
                }
            }
            Field::VfrType => self.vfr_type = turn(self.vfr_type, 2),
            Field::IncludeAudio => self.include_audio = turn(self.include_audio, 2),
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
        self.stop_audio_check();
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
        match core::start(JobKind::AudioCheck, vec!["check-audio".to_string(), self.input.clone()]) {
            Ok(job) => self.audio_check = Some(job),
            Err(error) => self.add_log(&error),
        }
    }

    pub fn stop_audio_check(&mut self) {
        if let Some(job) = self.audio_check.take() {
            core::cancel(&job);
        }
        self.audio_check_values.clear();
        self.audio_check_progress = Progress::default();
    }

    fn read_audio_check_events(&mut self) {
        let Some(job) = &self.audio_check else { return };
        let events: Vec<CoreEvent> = job.events.try_iter().collect();
        for event in events {
            match event {
                CoreEvent::Log(_) => {}
                CoreEvent::Value(key, value) => {
                    match key.as_str() {
                        "duration_us" => self.audio_check_progress.duration_us = value.parse().unwrap_or(0),
                        "out_time_us" => self.audio_check_progress.out_time_us = value.parse().unwrap_or(self.audio_check_progress.out_time_us),
                        _ => {}
                    }
                    self.audio_check_values.insert(key, value);
                }
                CoreEvent::Finished(_) => {
                    self.audio_check = None;
                    if self.audio_check_value("same_left_right").is_empty() {
                        // e.g. the core could not start ffmpeg: stereo, as for a failed check
                        self.audio_check_values.insert("same_left_right".to_string(), "no".to_string());
                        self.audio_check_values.insert("text".to_string(), "The left/right check did not work, the audio stays stereo.".to_string());
                    }
                    self.add_log(&self.audio_check_text());
                }
            }
        }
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
            Field::Output => (PickerMode::Folder, self.output_folder.clone()),
            _ => return,
        };
        let current = PathBuf::from(current);
        let start = if current.is_dir() {
            current
        } else {
            current.parent().filter(|folder| folder.is_dir()).map(Path::to_path_buf).unwrap_or_else(home_folder)
        };
        self.popup = Popup::Picker(Picker::open(mode, &start));
    }

    fn on_popup_key(&mut self, key: KeyEvent) {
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
                        let mode = picker.mode;
                        self.popup = Popup::None;
                        let text = path.to_string_lossy().to_string();
                        if mode == PickerMode::Video { self.set_input(&text) } else { self.set_output_folder(&text) }
                    }
                }
                _ => {}
            },
            Popup::Settings(row) => match key.code {
                KeyCode::Up | KeyCode::Down => *row = 1 - *row,
                KeyCode::Left | KeyCode::Right | KeyCode::Enter => {
                    if *row == 0 {
                        self.toggle_theme();
                    } else {
                        self.border_mode = (self.border_mode + 1) % BORDER_CHOICES.len();
                        self.apply_border_mode();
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

    fn toggle_theme(&mut self) {
        self.theme = if self.theme == ThemeKind::Dark { ThemeKind::Light } else { ThemeKind::Dark };
    }

    fn ask_quit(&mut self) {
        if self.encoding() {
            self.popup = Popup::Confirm("An encode is running. Cancel it and quit? (y/N)".to_string(), ConfirmAction::CancelAndQuit);
        } else {
            self.should_quit = true;
        }
    }

    fn run_confirmed(&mut self, action: ConfirmAction) {
        match action {
            ConfirmAction::StartLosslessEncode => self.start_job(JobKind::Encode),
            ConfirmAction::CancelEncode => self.cancel_job(),
            ConfirmAction::CancelAndQuit => {
                self.quit_after_job = true;
                self.cancel_job();
            }
        }
    }

    // ===== running the backend =====

    // The backend options for the current choices (see the header of hevc-core.sh)
    fn core_options(&self) -> Result<Vec<String>, String> {
        let mut options = Vec::new();
        options.push("--codec".to_string());
        options.push(if self.codec == Codec::Av1 { "av1" } else { "hevc" }.to_string());
        let quality = match self.quality {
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
        options.extend(["--preset".to_string(), form::preset_choices(self.codec)[self.preset].1.to_string()]);
        let fps = if self.is_lossless() { form::LOSSLESS_FPS_CHOICES[self.lossless_fps].1 } else { form::FPS_CHOICES[self.fps].1 };
        options.extend(["--fps".to_string(), fps.to_string()]);
        options.extend(["--vfr-type".to_string(), form::VFR_TYPE_CHOICES[self.vfr_type].1.to_string()]);
        options.extend(["--hdr".to_string(), form::hdr_choices(self.codec)[self.hdr].1.to_string()]);
        if self.with_audio() {
            options.extend(["--audio".to_string(), self.selected_audio_key().to_string()]);
            options.extend(["--mono".to_string(), if self.audio_answers().0 { "yes" } else { "no" }.to_string()]);
        } else {
            options.extend(["--audio".to_string(), "none".to_string()]);
        }
        if !self.output_folder.is_empty() {
            options.extend(["--output-dir".to_string(), self.output_folder.clone()]);
        }
        Ok(options)
    }

    // Start: lossless first estimates the size (Windows does the same), everything else encodes at once
    fn start(&mut self) {
        if self.encoding() {
            return;
        }
        if self.video.is_none() {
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
            self.add_log("Lossless: estimating the output size with a short test encode (no file is written)...");
            self.start_job(JobKind::Estimate);
        } else {
            self.start_job(JobKind::Encode);
        }
    }

    fn start_job(&mut self, kind: JobKind) {
        let Ok(mut arguments) = self.core_options() else { return };
        let command = if kind == JobKind::Estimate { "estimate-lossless" } else { "encode" };
        arguments.insert(0, command.to_string());
        arguments.push("--".to_string());
        arguments.push(self.input.clone());
        match core::start(kind, arguments) {
            Ok(job) => {
                self.job = Some(job);
                self.job_values.clear();
                self.progress = Progress::default();
                self.status = if kind == JobKind::Estimate { "Estimating size...".to_string() } else { "Encoding...".to_string() };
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
            self.job = None;
            self.on_job_finished(kind, code);
        }
    }

    fn on_core_value(&mut self, key: &str, value: &str) {
        match key {
            "note" | "error" => self.add_log(value),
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
            self.add_log(&format!("Lossless: estimated output size about {} MB, input size {} MB.", get("output_mb"), get("input_mb")));
            if get("larger_than_input") == "yes" {
                self.status = String::new();
                self.popup = Popup::Confirm(
                    "The output size may not be less than the input: lossless keeps every pixel exactly, also the compression artifacts of the input. Continue anyway? (y/N)".to_string(),
                    ConfirmAction::StartLosslessEncode,
                );
            } else {
                self.start_job(JobKind::Encode);
            }
            return;
        }
        let output = values.get("output").cloned().unwrap_or_default();
        match values.get("result").map(String::as_str) {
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

// h:mm:ss, e.g. 1:05:09
pub fn format_duration(seconds: f64) -> String {
    let total = seconds.max(0.0).round() as u64;
    format!("{}:{:02}:{:02}", total / 3600, total / 60 % 60, total % 60)
}
