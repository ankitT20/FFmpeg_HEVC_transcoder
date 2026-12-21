// Settings saved between runs, in ~/.config/hevc-transcoder/settings.txt (XDG_CONFIG_HOME if set).
// The file has one "key=value" per line; unknown or broken lines are ignored, so an old or edited file never stops the app.

use std::collections::HashMap;
use std::fs;
use std::path::PathBuf;

pub struct Settings {
    pub values: HashMap<String, String>,
}

impl Settings {
    pub fn load() -> Settings {
        let mut values = HashMap::new();
        if let Ok(text) = fs::read_to_string(settings_path()) {
            for line in text.lines() {
                if let Some((key, value)) = line.split_once('=') {
                    values.insert(key.trim().to_string(), value.to_string());
                }
            }
        }
        Settings { values }
    }

    // The saved value, or the default if there is none
    pub fn get(&self, key: &str, default: &str) -> String {
        self.values.get(key).cloned().unwrap_or_else(|| default.to_string())
    }

    // A saved list position, or the default if there is none or it is not a number
    pub fn get_index(&self, key: &str, default: usize) -> usize {
        self.values.get(key).and_then(|value| value.parse().ok()).unwrap_or(default)
    }

    pub fn set(&mut self, key: &str, value: impl ToString) {
        self.values.insert(key.to_string(), value.to_string());
    }

    // Writes the file (errors are ignored: losing the settings must not stop the app)
    pub fn save(&self) {
        let path = settings_path();
        if let Some(folder) = path.parent() {
            let _ = fs::create_dir_all(folder);
        }
        let mut keys: Vec<&String> = self.values.keys().collect();
        keys.sort();
        let text: String = keys.iter().map(|key| format!("{}={}\n", key, self.values[*key])).collect();
        let _ = fs::write(path, text);
    }
}

fn settings_path() -> PathBuf {
    let config = std::env::var("XDG_CONFIG_HOME")
        .ok()
        .filter(|value| !value.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_folder().join(".config"));
    config.join("hevc-transcoder").join("settings.txt")
}

pub fn home_folder() -> PathBuf {
    std::env::var("HOME").map(PathBuf::from).unwrap_or_else(|_| PathBuf::from("/"))
}
