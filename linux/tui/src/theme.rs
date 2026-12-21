// Colours of the light and dark theme, the same as the Windows window (HEVCTranscoderGUI.template.ps1),
// and the border lines: Unicode box lines when the terminal is UTF-8, plain ASCII otherwise.

use ratatui::style::Color;
use ratatui::symbols::border;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum ThemeKind {
    Dark,
    Light,
}

pub struct Theme {
    pub background: Color,
    pub surface: Color,
    pub foreground: Color,
    pub muted: Color,
    pub border: Color,
    pub accent: Color,
    pub accent_text: Color,
    pub selected: Color,
    pub progress: Color,
    pub error: Color,
    pub label: Color,
}

impl Theme {
    pub fn of(kind: ThemeKind) -> Theme {
        match kind {
            ThemeKind::Dark => Theme {
                background: rgb(0x1B2029),
                surface: rgb(0x212835),
                foreground: rgb(0xE4E8F0),
                muted: rgb(0x98A2B3),
                border: rgb(0x3A4660),
                accent: rgb(0x4C8DFF),
                accent_text: rgb(0xFFFFFF),
                selected: rgb(0x3D5E99),
                progress: rgb(0x4ADE80),
                error: rgb(0xFF6B6B),
                label: rgb(0x7FB2FF),
            },
            ThemeKind::Light => Theme {
                background: rgb(0xEFEBE4),
                surface: rgb(0xFBF9F5),
                foreground: rgb(0x2E2A25),
                muted: rgb(0x6E665C),
                border: rgb(0xB8AE9F),
                accent: rgb(0x2F7D78),
                accent_text: rgb(0xFFFFFF),
                selected: rgb(0xE3EDEA),
                progress: rgb(0x2F7D78),
                error: rgb(0xC93C3C),
                label: rgb(0x2F6A66),
            },
        }
    }
}

// 0xRRGGBB -> Color::Rgb
fn rgb(value: u32) -> Color {
    Color::Rgb((value >> 16) as u8, (value >> 8) as u8, value as u8)
}

// Plain ASCII border lines for terminals that are not UTF-8
pub const ASCII_BORDER: border::Set = border::Set {
    top_left: "+",
    top_right: "+",
    bottom_left: "+",
    bottom_right: "+",
    vertical_left: "|",
    vertical_right: "|",
    horizontal_top: "-",
    horizontal_bottom: "-",
};

// true if the terminal uses UTF-8 (the first of LC_ALL, LC_CTYPE, LANG that is set decides, like most programs)
pub fn terminal_is_utf8() -> bool {
    for name in ["LC_ALL", "LC_CTYPE", "LANG"] {
        if let Ok(value) = std::env::var(name) {
            if !value.is_empty() {
                let value = value.to_lowercase();
                return value.contains("utf-8") || value.contains("utf8");
            }
        }
    }
    false
}
