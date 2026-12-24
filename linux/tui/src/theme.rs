// The colour themes, and the border lines: Unicode box lines when the terminal is UTF-8, plain ASCII otherwise.
//
// Dark and Light have the colours of the Windows window (HEVCTranscoderGUI.template.ps1). The others are made from the theme
// files of btop (https://github.com/aristocratos/btop, Apache License 2.0, see LICENSE-btop.txt). Changed: the colours btop
// does not have (surface, muted, border) are mixed from its background and text colour, and text colours that were hard to read
// on this background are mixed with the text colour.

use ratatui::style::Color;
use ratatui::symbols::border;

pub struct Theme {
    // shown in the title bar and saved in the settings file
    pub name: &'static str,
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

pub const THEMES: [Theme; 13] = [
    Theme {
        name: "Dark",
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
    Theme {
        name: "Light",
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
    Theme {
        name: "Dracula",
        background: rgb(0x282A36),
        surface: rgb(0x32343F),
        foreground: rgb(0xF8F8F2),
        muted: rgb(0x9FA0A1),
        border: rgb(0x62646B),
        accent: rgb(0xBD93F9),
        accent_text: rgb(0x101010),
        selected: rgb(0x44475A),
        progress: rgb(0x50FA7B),
        error: rgb(0xFF33A8),
        label: rgb(0x8BE9FD),
    },
    Theme {
        name: "Nord",
        background: rgb(0x2E3440),
        surface: rgb(0x363C48),
        foreground: rgb(0xD8DEE9),
        muted: rgb(0xA3A9B4),
        border: rgb(0x5E646F),
        accent: rgb(0x88C0D0),
        accent_text: rgb(0x101010),
        selected: rgb(0x4C566A),
        progress: rgb(0x88C0D0),
        error: rgb(0xC5808A),
        label: rgb(0x9EC3C4),
    },
    Theme {
        name: "Gruvbox Dark",
        background: rgb(0x282828),
        surface: rgb(0x32312F),
        foreground: rgb(0xEBDBB2),
        muted: rgb(0xA59A80),
        border: rgb(0x5F5A4F),
        accent: rgb(0xD79921),
        accent_text: rgb(0x101010),
        selected: rgb(0x4B4841),
        progress: rgb(0x98971A),
        error: rgb(0xD76451),
        label: rgb(0xD9A030),
    },
    Theme {
        name: "Tokyo Night",
        background: rgb(0x1A1B26),
        surface: rgb(0x23242E),
        foreground: rgb(0xCFC9C2),
        muted: rgb(0x928E8E),
        border: rgb(0x4D4C52),
        accent: rgb(0x7DCFFF),
        accent_text: rgb(0x101010),
        selected: rgb(0x414868),
        progress: rgb(0x9ECE6A),
        error: rgb(0xF7768E),
        label: rgb(0x7DCFFF),
    },
    Theme {
        name: "Monokai",
        background: rgb(0x060604),
        surface: rgb(0x121210),
        foreground: rgb(0xF8F8F2),
        muted: rgb(0x8B8B87),
        border: rgb(0x4A4A47),
        accent: rgb(0xF92672),
        accent_text: rgb(0x060604),
        selected: rgb(0x7A1137),
        progress: rgb(0xA6E22E),
        error: rgb(0xF92672),
        label: rgb(0xA6E22E),
    },
    Theme {
        name: "One Dark",
        background: rgb(0x282C34),
        surface: rgb(0x2F333B),
        foreground: rgb(0xBCC1CC),
        muted: rgb(0x979CA7),
        border: rgb(0x51565F),
        accent: rgb(0x61AFEF),
        accent_text: rgb(0x101010),
        selected: rgb(0x43474F),
        progress: rgb(0x98C379),
        error: rgb(0xE06C75),
        label: rgb(0x61AFEF),
    },
    Theme {
        name: "Solarized Dark",
        background: rgb(0x002B36),
        surface: rgb(0x0C343E),
        foreground: rgb(0xEEE8D5),
        muted: rgb(0x8E9C94),
        border: rgb(0x436063),
        accent: rgb(0x268BD2),
        accent_text: rgb(0x101010),
        selected: rgb(0x2B4D53),
        progress: rgb(0xBAD600),
        error: rgb(0xFC5378),
        label: rgb(0xC6A640),
    },
    Theme {
        name: "Everforest",
        background: rgb(0x2D353B),
        surface: rgb(0x353C41),
        foreground: rgb(0xD7CCB2),
        muted: rgb(0xADA794),
        border: rgb(0x5D5F5C),
        accent: rgb(0xA7C080),
        accent_text: rgb(0x101010),
        selected: rgb(0x4C5050),
        progress: rgb(0xA7C080),
        error: rgb(0xF5615C),
        label: rgb(0xDBBC7F),
    },
    Theme {
        name: "Kanagawa",
        background: rgb(0x16161D),
        surface: rgb(0x202025),
        foreground: rgb(0xDCD7BA),
        muted: rgb(0x8C897A),
        border: rgb(0x4D4C49),
        accent: rgb(0x7E9CDB),
        accent_text: rgb(0x101010),
        selected: rgb(0x223249),
        progress: rgb(0x98BB6C),
        error: rgb(0xE82424),
        label: rgb(0xDCA561),
    },
    Theme {
        name: "Gruvbox Light",
        background: rgb(0xFBF1C7),
        surface: rgb(0xF1E8C0),
        foreground: rgb(0x3C3836),
        muted: rgb(0x6B665A),
        border: rgb(0xC6BD9E),
        accent: rgb(0xCC241D),
        accent_text: rgb(0xFFFFFF),
        selected: rgb(0xD9D0AD),
        progress: rgb(0x6F6C27),
        error: rgb(0xCC241D),
        label: rgb(0x984E1E),
    },
    Theme {
        name: "Solarized Light",
        background: rgb(0xFDF6E3),
        surface: rgb(0xF5EFDE),
        foreground: rgb(0x425257),
        muted: rgb(0x5F6C6D),
        border: rgb(0xC9C8BC),
        accent: rgb(0x268BD2),
        accent_text: rgb(0x101010),
        selected: rgb(0xDBD8CA),
        progress: rgb(0x3077A7),
        error: rgb(0xCE5370),
        label: rgb(0x706834),
    },
];

// The theme with this name (any case), the first one if there is none
pub fn theme_index(name: &str) -> usize {
    THEMES.iter().position(|theme| theme.name.eq_ignore_ascii_case(name)).unwrap_or(0)
}

// 0xRRGGBB -> Color::Rgb
const fn rgb(value: u32) -> Color {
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
