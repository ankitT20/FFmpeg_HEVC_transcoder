// The file browser popup: choose a video (or a folder for the output) with the arrow keys.
// Folders first, then video files; hidden entries (name starting with ".") are not shown.

use std::fs;
use std::path::{Path, PathBuf};

// Video file extensions shown in the browser (the same list as the Windows library merger)
const VIDEO_EXTENSIONS: [&str; 13] = [
    "mp4", "mkv", "mov", "m4v", "webm", "avi", "wmv", "flv", "ts", "m2ts", "mts", "mpg", "mpeg",
];

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum PickerMode {
    Video,
    Folder,
}

pub struct Entry {
    pub name: String,
    pub path: PathBuf,
    pub is_folder: bool,
}

pub struct Picker {
    pub mode: PickerMode,
    pub folder: PathBuf,
    pub entries: Vec<Entry>,
    pub selected: usize,
    pub error: String,
}

// What Enter did in the browser
pub enum PickerResult {
    Stay,
    Chosen(PathBuf),
}

impl Picker {
    pub fn open(mode: PickerMode, folder: &Path) -> Picker {
        let mut picker = Picker { mode, folder: PathBuf::new(), entries: Vec::new(), selected: 0, error: String::new() };
        picker.show_folder(folder);
        picker
    }

    // Lists a folder; if it cannot be read, the error is shown and the list stays as it was
    fn show_folder(&mut self, folder: &Path) {
        let read = match fs::read_dir(folder) {
            Ok(read) => read,
            Err(error) => {
                self.error = format!("{}: {}", folder.display(), error);
                return;
            }
        };
        let mut folders = Vec::new();
        let mut videos = Vec::new();
        for entry in read.flatten() {
            let name = entry.file_name().to_string_lossy().to_string();
            if name.starts_with('.') {
                continue;
            }
            let path = entry.path();
            if path.is_dir() {
                folders.push(Entry { name, path, is_folder: true });
            } else if self.mode == PickerMode::Video && is_video(&path) {
                videos.push(Entry { name, path, is_folder: false });
            }
        }
        folders.sort_by_key(|entry| entry.name.to_lowercase());
        videos.sort_by_key(|entry| entry.name.to_lowercase());

        self.entries = Vec::new();
        if self.mode == PickerMode::Folder {
            self.entries.push(Entry { name: "[ Use this folder ]".to_string(), path: folder.to_path_buf(), is_folder: false });
        }
        if let Some(parent) = folder.parent() {
            self.entries.push(Entry { name: "..".to_string(), path: parent.to_path_buf(), is_folder: true });
        }
        self.entries.extend(folders);
        self.entries.extend(videos);
        self.folder = folder.to_path_buf();
        self.selected = 0;
        self.error.clear();
    }

    pub fn move_by(&mut self, step: isize) {
        if self.entries.is_empty() {
            return;
        }
        let last = self.entries.len() as isize - 1;
        self.selected = (self.selected as isize + step).clamp(0, last) as usize;
    }

    pub fn go_up(&mut self) {
        if let Some(parent) = self.folder.parent().map(Path::to_path_buf) {
            self.show_folder(&parent);
        }
    }

    // Enter: open a folder, or choose the video / "Use this folder"
    pub fn enter(&mut self) -> PickerResult {
        let Some(entry) = self.entries.get(self.selected) else {
            return PickerResult::Stay;
        };
        if entry.is_folder {
            let path = entry.path.clone();
            self.show_folder(&path);
            return PickerResult::Stay;
        }
        PickerResult::Chosen(entry.path.clone())
    }
}

fn is_video(path: &Path) -> bool {
    path.extension()
        .map(|extension| VIDEO_EXTENSIONS.contains(&extension.to_string_lossy().to_lowercase().as_str()))
        .unwrap_or(false)
}
