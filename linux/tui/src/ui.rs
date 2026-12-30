// Drawing the screen: title bar, tabs, the form and the video/progress panel, the log, the key line, popups.

use ratatui::crossterm::event::KeyCode;
use ratatui::layout::{Constraint, Flex, Layout, Position, Rect};
use ratatui::style::{Modifier, Style};
use ratatui::symbols::border;
use ratatui::text::{Line, Span};
use ratatui::widgets::{Block, Clear, Gauge, List, ListItem, ListState, Paragraph, Tabs, Wrap};
use ratatui::Frame;

use crate::app::{format_duration, App, Popup, ScreenAreas, BORDER_CHOICES, ENCODER_CHOICES, TAB_TITLES};
use crate::form::Field;
use crate::theme::{Theme, ASCII_BORDER, THEMES};

pub fn draw(frame: &mut Frame, app: &App) {
    let theme = &THEMES[app.theme];
    app.buttons.borrow_mut().clear();
    let area = frame.area();
    frame.render_widget(Block::new().style(Style::new().bg(theme.background).fg(theme.foreground)), area);

    let [title, tabs, body, log, keys] = Layout::vertical([
        Constraint::Length(1),
        Constraint::Length(1),
        Constraint::Min(12),
        Constraint::Percentage(30),
        Constraint::Length(1),
    ])
    .areas(area);

    // where the parts are drawn, for the mouse (the list offsets of the last frame keep the lists from jumping)
    let mut screen = ScreenAreas { tabs, log, ..app.screen.get() };
    draw_title(frame, app, theme, title);
    draw_tabs(frame, app, theme, tabs);
    let [form_area, side_area] = Layout::horizontal([Constraint::Percentage(62), Constraint::Percentage(38)]).areas(body);
    draw_form(frame, app, theme, form_area, &mut screen);
    draw_side(frame, app, theme, side_area);
    draw_log(frame, app, theme, log);
    draw_keys(frame, app, theme, keys);
    draw_popup(frame, app, theme, area, &mut screen);
    app.screen.set(screen);
}

// A bordered panel in the theme colours (ASCII lines when the terminal is not UTF-8)
fn panel<'a>(app: &App, theme: &Theme, title: &'a str) -> Block<'a> {
    let lines = if app.ascii_borders { ASCII_BORDER } else { border::ROUNDED };
    Block::bordered()
        .border_set(lines)
        .border_style(Style::new().fg(theme.border))
        .title(Span::styled(format!(" {} ", title), Style::new().fg(theme.label).add_modifier(Modifier::BOLD)))
        .style(Style::new().bg(theme.surface).fg(theme.foreground))
}

fn warning_sign(app: &App) -> &'static str {
    if app.ascii_borders { "(!)" } else { "⚠" }
}

// A button in a row of buttons: the key, what it does, and the key press a click sends (None: only a hint, not clickable)
struct Button<'a> {
    key: &'a str,
    text: &'a str,
    code: Option<KeyCode>,
}

fn button<'a>(key: &'a str, text: &'a str, code: KeyCode) -> Button<'a> {
    Button { key, text, code: Some(code) }
}

fn hint<'a>(key: &'a str, text: &'a str) -> Button<'a> {
    Button { key, text, code: None }
}

impl Button<'_> {
    // " key " + " text"
    fn width(&self) -> u16 {
        (self.key.chars().count() + self.text.chars().count() + 3) as u16
    }
}

const BUTTON_GAP: u16 = 2;

// Draws the buttons from left to right (those that do not fit are left out) and stores their places for the mouse
fn draw_buttons(frame: &mut Frame, app: &App, theme: &Theme, area: Rect, buttons: &[Button]) {
    let mut x = area.x;
    for button in buttons {
        if area.height == 0 || x + button.width() > area.right() {
            break;
        }
        let place = Rect::new(x, area.y, button.width(), 1);
        let mut spans = vec![Span::styled(format!(" {} ", button.key), Style::new().bg(theme.selected).fg(theme.foreground).add_modifier(Modifier::BOLD))];
        // the warning sign is the only part of a text with its own colour
        let (text, sign) = match button.text.strip_suffix(warning_sign(app)) {
            Some(text) => (text, warning_sign(app)),
            None => (button.text, ""),
        };
        spans.push(Span::styled(format!(" {}", text), Style::new().fg(theme.foreground)));
        spans.push(Span::styled(sign, Style::new().fg(theme.error).add_modifier(Modifier::BOLD)));
        frame.render_widget(Paragraph::new(Line::from(spans)), place);
        if let Some(code) = button.code {
            app.buttons.borrow_mut().push((place, code));
        }
        x = place.right() + BUTTON_GAP;
    }
}

// The name and the output format on the left, the buttons that work on every tab on the right.
// A narrow terminal (80 columns) gets shorter texts, so every button still fits.
fn draw_title(frame: &mut Frame, app: &App, theme: &Theme, area: Rect) {
    let theme_text = format!("Theme: {}", theme.name);
    let settings_text = if app.driver_too_old() { format!("Settings {}", warning_sign(app)) } else { "Settings".to_string() };
    let buttons_with = |theme_text| {
        [
            button("t", theme_text, KeyCode::Char('t')),
            button("s", &settings_text, KeyCode::Char('s')),
            button("?", "Help", KeyCode::Char('?')),
            button("q", "Quit", KeyCode::Char('q')),
        ]
    };
    let buttons_width = |buttons: &[Button]| buttons.iter().map(Button::width).sum::<u16>() + BUTTON_GAP * (buttons.len() as u16 - 1);
    let title_with = |output_text| {
        Line::from(vec![
            Span::styled(" HEVC Transcoder", Style::new().fg(theme.label).add_modifier(Modifier::BOLD)),
            Span::styled(format!("  {}", output_text), Style::new().fg(theme.muted)),
        ])
    };
    let wide = (title_with("Output is always .mp4"), buttons_with(&theme_text));
    let (title, buttons) = if wide.0.width() as u16 + 1 + buttons_width(&wide.1) <= area.width {
        wide
    } else {
        (title_with("Output: .mp4"), buttons_with("Theme"))
    };
    let name_width = title.width() as u16;
    let width = buttons_width(&buttons);
    frame.render_widget(Paragraph::new(title), area);
    let left = (area.x + name_width + 1).max(area.right().saturating_sub(width)).min(area.right());
    draw_buttons(frame, app, theme, Rect::new(left, area.y, area.right() - left, area.height), &buttons);
}

fn tab_titles() -> Vec<String> {
    TAB_TITLES.iter().enumerate().map(|(index, title)| format!("{} {}", index + 1, title)).collect()
}

// Columns each tab takes, and the space after its title: 1 if all tabs then fit, else 0 (80 columns)
fn tab_widths(area_width: u16) -> (Vec<u16>, u16) {
    let widths: Vec<u16> = tab_titles().iter().map(|title| title.chars().count() as u16 + 1).collect();
    let space_after = u16::from(widths.iter().sum::<u16>() + 2 * widths.len() as u16 - 1 <= area_width);
    (widths.iter().map(|width| width + space_after).collect(), space_after)
}

fn draw_tabs(frame: &mut Frame, app: &App, theme: &Theme, area: Rect) {
    let tabs = Tabs::new(tab_titles())
        .select(app.tab)
        .padding(" ", if tab_widths(area.width).1 == 1 { " " } else { "" })
        .style(Style::new().fg(theme.muted))
        .highlight_style(Style::new().bg(theme.selected).fg(theme.foreground).add_modifier(Modifier::BOLD))
        .divider(if app.ascii_borders { "|" } else { "│" });
    frame.render_widget(tabs, area);
}

// The tab under the mouse, with the widths draw_tabs uses and a 1-column divider
pub fn tab_at(area: Rect, at: Position) -> Option<usize> {
    if !area.contains(at) {
        return None;
    }
    let mut right = area.x;
    for (index, width) in tab_widths(area.width).0.into_iter().enumerate() {
        right += width;
        if at.x < right {
            return Some(index);
        }
        right += 1;
    }
    None
}

// The form: one line per field, "Label    value"; the focused field is highlighted; the Start button is below the fields and
// always shown, also when the fields scroll
fn draw_form(frame: &mut Frame, app: &App, theme: &Theme, area: Rect, screen: &mut ScreenAreas) {
    let mut items = Vec::new();
    let mut selected = None;
    for (index, field) in app.visible_fields().into_iter().filter(|field| *field != Field::Start).enumerate() {
        let focused = field == app.focus;
        if focused {
            selected = Some(index);
        }
        let value = match (&app.editing, focused) {
            (Some(text), true) => format!("{}_", text),
            _ => app.field_value(field),
        };
        let arrows = if focused && is_choice(field) && app.editing.is_none() { "< > " } else { "" };
        items.push(ListItem::new(Line::from(vec![
            Span::styled(format!("{:15}", field.label()), Style::new().fg(theme.label)),
            Span::raw(arrows),
            Span::raw(value),
        ])));
    }
    let block = panel(app, theme, TAB_TITLES[app.tab]);
    let inner = block.inner(area);
    frame.render_widget(block, area);

    // the button is 3 rows high with an empty row above it; in a low window 1 row
    let rows = items.len() as u16;
    let (gap, button_height) = if inner.height >= rows + 4 {
        (1, 3)
    } else if inner.height >= rows + 2 {
        (1, 1)
    } else {
        (0, 1)
    };
    let list_height = rows.min(inner.height.saturating_sub(gap + button_height));
    let [list_area, _, button_area] =
        Layout::vertical([Constraint::Length(list_height), Constraint::Length(gap), Constraint::Length(button_height)]).flex(Flex::Start).areas(inner);
    screen.form = inner;
    screen.form_rows = list_height as usize;
    let list = List::new(items).highlight_style(Style::new().bg(theme.selected).add_modifier(Modifier::BOLD));
    let mut state = ListState::default().with_offset(screen.form_offset).with_selected(selected);
    frame.render_stateful_widget(list, list_area, &mut state);
    screen.form_offset = state.offset();
    screen.start = draw_start(frame, app, theme, button_area);
}

// The Start button (Cancel while an encode runs), under the values of the fields: filled when it is selected, else only its
// border and text in the accent colour. Returns its place.
fn draw_start(frame: &mut Frame, app: &App, theme: &Theme, area: Rect) -> Rect {
    let (text, colour, colour_text) = match (app.encoding(), app.ascii_borders) {
        (true, false) => ("■ Cancel encode (Esc)", theme.error, theme.background),
        (true, true) => ("Cancel encode (Esc)", theme.error, theme.background),
        (false, false) => ("► Start", theme.accent, theme.accent_text),
        (false, true) => ("> Start", theme.accent, theme.accent_text),
    };
    let place = Rect::new(area.x + 15, area.y, 27, area.height).intersection(area);
    let style = if app.focus == Field::Start { Style::new().bg(colour).fg(colour_text) } else { Style::new().fg(colour) }.add_modifier(Modifier::BOLD);
    let mut label = Paragraph::new(text).centered().style(style);
    if place.height >= 3 {
        let lines = if app.ascii_borders { ASCII_BORDER } else { border::ROUNDED };
        label = label.block(Block::bordered().border_set(lines).border_style(Style::new().fg(colour)));
    }
    frame.render_widget(label, place);
    place
}

fn is_choice(field: Field) -> bool {
    !matches!(field, Field::Input | Field::Library | Field::Output | Field::CustomCrf | Field::TargetMb | Field::Start)
}

// Right side: what the chosen video is, the progress bar, speed and time left
fn draw_side(frame: &mut Frame, app: &App, theme: &Theme, area: Rect) {
    let [info_area, progress_area] = Layout::vertical([Constraint::Min(4), Constraint::Length(6)]).areas(area);
    let summary = if app.is_merge() { app.library_summary() } else { app.video_summary() };
    let mut lines = vec![Line::from(summary), Line::from(""), Line::styled(app.audio_check_text(), Style::new().fg(theme.muted))];
    let encoder = app.encoder_text();
    if !encoder.is_empty() {
        lines.push(Line::from(""));
        lines.push(Line::styled(encoder, Style::new().fg(theme.muted)));
    }
    for note in app.mode_notes() {
        lines.push(Line::from(""));
        let colour = if note.starts_with("Warning:") { theme.error } else { theme.muted };
        lines.push(Line::styled(note, Style::new().fg(colour)));
    }
    let info = Paragraph::new(lines)
        .wrap(Wrap { trim: true })
        .block(panel(app, theme, if app.is_merge() { "Library" } else { "Video" }));
    frame.render_widget(info, info_area);

    let progress = &app.progress;
    let ratio = if progress.duration_us > 0 { (progress.out_time_us as f64 / progress.duration_us as f64).clamp(0.0, 1.0) } else { 0.0 };
    let block = panel(app, theme, "Progress");
    let inner = block.inner(progress_area);
    frame.render_widget(block, progress_area);
    let [gauge_area, text_area] = Layout::vertical([Constraint::Length(1), Constraint::Min(1)]).areas(inner);
    let label = format!("{:.0}%", ratio * 100.0);
    if app.ascii_borders {
        // ratatui's Gauge draws Unicode blocks, so ASCII mode draws its own bar: ####---- 45%
        let width = (gauge_area.width as usize).saturating_sub(label.len() + 1);
        let filled = (ratio * width as f64).round() as usize;
        let bar = format!("{}{} {}", "#".repeat(filled), "-".repeat(width - filled), label);
        frame.render_widget(Paragraph::new(bar).style(Style::new().fg(theme.progress)), gauge_area);
    } else {
        let gauge = Gauge::default().ratio(ratio).label(label).gauge_style(Style::new().fg(theme.progress).bg(theme.background));
        frame.render_widget(gauge, gauge_area);
    }
    let mut lines = vec![Line::from(app.status.clone())];
    if app.encoding() && progress.duration_us > 0 {
        lines.push(Line::from(format!("{} fps, speed {}, {}", progress.fps, progress.speed, time_left(app))));
    }
    if app.encoding() {
        if let Some(text) = app.merge_time_left_text() {
            lines.push(Line::from(text));
        }
    }
    frame.render_widget(Paragraph::new(lines).style(Style::new().fg(theme.muted)), text_area);
}

// Time left = video time still to encode / speed (ffmpeg's "speed" = video seconds encoded per second)
fn time_left(app: &App) -> String {
    let progress = &app.progress;
    let speed = progress.speed.trim_end_matches('x').parse::<f64>().unwrap_or(0.0);
    if speed <= 0.0 {
        return "measuring the speed...".to_string();
    }
    let seconds_left = progress.duration_us.saturating_sub(progress.out_time_us) as f64 / 1_000_000.0 / speed;
    format!("about {} left", format_duration(seconds_left))
}

// The log wraps long lines (no horizontal scrolling) and follows the newest line unless scrolled up (PgUp / PgDn)
fn draw_log(frame: &mut Frame, app: &App, theme: &Theme, area: Rect) {
    let block = panel(app, theme, "Log (PgUp / PgDn)");
    let inner = block.inner(area);
    let lines: Vec<Line> = app.log.iter().map(|line| Line::from(line.as_str())).collect();
    let log = Paragraph::new(lines).wrap(Wrap { trim: false });
    // rows after word wrapping (a line breaks at spaces, so it can take more rows than its length / width)
    let wrapped_lines = log.line_count(inner.width.max(1));
    let bottom = wrapped_lines.saturating_sub(inner.height as usize);
    let scroll = bottom.saturating_sub(app.log_scroll.min(bottom));
    let log = log.scroll((scroll.min(u16::MAX as usize) as u16, 0)).block(block);
    frame.render_widget(log, area);
}

// The keys that work now, as buttons
fn draw_keys(frame: &mut Frame, app: &App, theme: &Theme, area: Rect) {
    let (up_down, left_right) = if app.ascii_borders { ("Up/Dn", "Lt/Rt") } else { ("↑↓", "←→") };
    let mut buttons = vec![];
    if app.editing.is_some() {
        buttons.push(button("Enter", "Keep the text", KeyCode::Enter));
        buttons.push(button("Esc", "Drop it", KeyCode::Esc));
        buttons.push(hint("Ctrl+U", "Clear"));
    } else if app.encoding() {
        buttons.push(button("Esc", "Cancel the encode", KeyCode::Esc));
        buttons.push(hint("PgUp/PgDn", "Log"));
    } else {
        let enter = match app.focus {
            Field::Start => "Start",
            field if is_choice(field) => "Next",
            _ => "Type",
        };
        buttons.push(hint(up_down, "Field"));
        buttons.push(hint(left_right, "Change"));
        buttons.push(button("Enter", enter, KeyCode::Enter));
        buttons.push(button("b", "Browse", KeyCode::Char('b')));
        buttons.push(button("Tab", "Next tab", KeyCode::Tab));
        buttons.push(hint("PgUp/PgDn", "Log"));
    }
    let row = Rect { x: area.x + 1, width: area.width.saturating_sub(1), ..area };
    draw_buttons(frame, app, theme, row, &buttons);
}

// An empty panel over the screen with its buttons in the last row; returns the area for its content.
// Only the buttons of the popup can be clicked while it is open.
fn popup_panel(frame: &mut Frame, app: &App, theme: &Theme, area: Rect, title: &str, buttons: &[Button], screen: &mut ScreenAreas) -> Rect {
    let block = panel(app, theme, title);
    let [content, button_row] = Layout::vertical([Constraint::Min(0), Constraint::Length(1)]).areas(block.inner(area));
    frame.render_widget(Clear, area);
    frame.render_widget(block, area);
    app.buttons.borrow_mut().clear();
    draw_buttons(frame, app, theme, button_row, buttons);
    screen.popup = area;
    content
}

fn draw_popup(frame: &mut Frame, app: &App, theme: &Theme, area: Rect, screen: &mut ScreenAreas) {
    match &app.popup {
        Popup::None => {
            screen.popup = Rect::default();
            screen.popup_list = Rect::default();
            screen.popup_offset = 0;
        }
        Popup::Picker(picker) => {
            let popup_area = centered(area, Constraint::Percentage(80), Constraint::Percentage(80));
            let buttons = [
                button("Enter", "Open / choose", KeyCode::Enter),
                button("Backspace", "Up", KeyCode::Backspace),
                button("Esc", "Close", KeyCode::Esc),
            ];
            screen.popup_list = popup_panel(frame, app, theme, popup_area, &picker.folder.display().to_string(), &buttons, screen);
            let items: Vec<ListItem> = picker
                .entries
                .iter()
                .map(|entry| {
                    let name = if entry.is_folder && entry.name != ".." { format!("{}/", entry.name) } else { entry.name.clone() };
                    ListItem::new(name)
                })
                .collect();
            let mut list = List::new(items).highlight_style(Style::new().bg(theme.selected).add_modifier(Modifier::BOLD));
            if !picker.error.is_empty() {
                list = list.style(Style::new().fg(theme.error));
            }
            let mut state = ListState::default().with_offset(screen.popup_offset).with_selected(Some(picker.selected));
            frame.render_stateful_widget(list, screen.popup_list, &mut state);
            screen.popup_offset = state.offset();
        }
        Popup::Settings(row) => {
            let mut rows = vec![
                format!("Theme      < {} >", theme.name),
                format!("Borders    < {} >", BORDER_CHOICES[app.border_mode]),
                format!("Encoder    < {} >", ENCODER_CHOICES[app.encoder_mode]),
            ];
            if app.ffmpeg_switching() {
                rows.push("FFmpeg     changing the version...".to_string());
            } else if app.uses_ffmpeg_81() {
                rows.push("FFmpeg     < 8.1 > for old drivers".to_string());
            } else if app.driver_too_old() {
                rows.push(format!("FFmpeg     < 9.1 > {} GPU needs 8.1", warning_sign(app)));
            }
            // border, rows, an empty row, buttons, border
            let popup_area = centered(area, Constraint::Length(48), Constraint::Length(rows.len() as u16 + 4));
            let left_right = if app.ascii_borders { "Lt/Rt" } else { "←→" };
            let buttons = [hint(left_right, "Change"), button("Enter", "Next", KeyCode::Enter), button("Esc", "Close", KeyCode::Esc)];
            screen.popup_list = popup_panel(frame, app, theme, popup_area, "Settings", &buttons, screen);
            screen.popup_offset = 0;
            let items: Vec<ListItem> = rows.iter().map(|row| ListItem::new(row.as_str())).collect();
            let list = List::new(items).highlight_style(Style::new().bg(theme.selected).add_modifier(Modifier::BOLD));
            let mut state = ListState::default().with_selected(Some(*row));
            frame.render_stateful_widget(list, screen.popup_list, &mut state);
        }
        Popup::Confirm(question, _) => {
            let text = Paragraph::new(question.as_str()).wrap(Wrap { trim: true });
            let width = (area.width * 6 / 10).max(48).min(area.width);
            let popup_area = centered(area, Constraint::Length(width), Constraint::Length(text.line_count(width - 2) as u16 + 4));
            let buttons = [button("y", "Yes", KeyCode::Char('y')), button("n", "No", KeyCode::Char('n'))];
            let content = popup_panel(frame, app, theme, popup_area, "Question", &buttons, screen);
            frame.render_widget(text, content);
        }
        Popup::Help => {
            let popup_area = centered(area, Constraint::Max(102), Constraint::Max(24));
            let content = popup_panel(frame, app, theme, popup_area, "Help (any key: close)", &[], screen);
            frame.render_widget(Paragraph::new(HELP_TEXT).wrap(Wrap { trim: false }), content);
        }
    }
}

const HELP_TEXT: &str = "Up / Down      move between the fields
Left / Right   change a choice (Audio: only the choices that fit the mono and type answers)
Enter          type in a text field, next choice, or press Start
b              browse for the video, the library or the output folder
1-4, Tab       switch tabs
PgUp / PgDn    scroll the log
Esc            cancel a running encode (the unfinished output file is deleted)
t              next theme (Settings: Left / Right goes both ways)
s              settings: theme, border lines, encoder (GPU when possible or CPU only)
               warning sign: the NVIDIA driver is too old for FFmpeg 9.1, change FFmpeg to 8.1 there
q, Ctrl+C      quit

Mouse          click a tab, a button or a field; click the selected field again: next choice
               (right click: previous), browse or type; wheel: move in lists, scroll the log
               selecting text in the terminal: hold Shift while dragging (Option on macOS)

Output         <video name>_output.mp4 (or _output(1).mp4 ...), nothing is overwritten
               Merge Library: <library name>.mp4 next to the library
An encode goes on when the terminal closes (or SSH drops): start the app again to follow it.
Without this window: hevc-core.sh does the same work (hevc-core.sh --help).";

// A rectangle of this width and height in the middle of the area
fn centered(area: Rect, width: Constraint, height: Constraint) -> Rect {
    let [row] = Layout::vertical([height]).flex(Flex::Center).areas(area);
    let [cell] = Layout::horizontal([width]).flex(Flex::Center).areas(row);
    cell
}
