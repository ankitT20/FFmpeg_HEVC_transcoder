// Drawing the screen: title bar, tabs, the form and the video/progress panel, the log, the key line, popups.

use ratatui::layout::{Constraint, Flex, Layout, Position, Rect};
use ratatui::style::{Modifier, Style};
use ratatui::symbols::border;
use ratatui::text::{Line, Span};
use ratatui::widgets::{Block, Clear, Gauge, List, ListItem, ListState, Paragraph, Tabs, Wrap};
use ratatui::Frame;

use crate::app::{format_duration, App, Popup, ScreenAreas, BORDER_CHOICES, ENCODER_CHOICES, TAB_TITLES};
use crate::form::Field;
use crate::theme::{Theme, ThemeKind, ASCII_BORDER};

pub fn draw(frame: &mut Frame, app: &App) {
    let theme = Theme::of(app.theme);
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
    draw_title(frame, app, &theme, title);
    draw_tabs(frame, app, &theme, tabs);
    let [form_area, side_area] = Layout::horizontal([Constraint::Percentage(62), Constraint::Percentage(38)]).areas(body);
    draw_form(frame, app, &theme, form_area, &mut screen);
    draw_side(frame, app, &theme, side_area);
    draw_log(frame, app, &theme, log);
    draw_keys(frame, app, &theme, keys);
    draw_popup(frame, app, &theme, area, &mut screen);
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

fn draw_title(frame: &mut Frame, app: &App, theme: &Theme, area: Rect) {
    let theme_name = if app.theme == ThemeKind::Dark { "Dark" } else { "Light" };
    let line = Line::from(vec![
        Span::styled(" HEVC Transcoder ", Style::new().bg(theme.accent).fg(theme.accent_text).add_modifier(Modifier::BOLD)),
        Span::styled("  Linux  ", Style::new().fg(theme.muted)),
        Span::styled(format!("t: theme ({})   s: settings   ?: help   q: quit ", theme_name), Style::new().fg(theme.muted)),
    ]);
    frame.render_widget(Paragraph::new(line), area);
}

fn tab_titles() -> Vec<String> {
    TAB_TITLES.iter().enumerate().map(|(index, title)| format!("{} {}", index + 1, title)).collect()
}

fn draw_tabs(frame: &mut Frame, app: &App, theme: &Theme, area: Rect) {
    let tabs = Tabs::new(tab_titles())
        .select(app.tab)
        .style(Style::new().fg(theme.muted))
        .highlight_style(Style::new().bg(theme.selected).fg(theme.foreground).add_modifier(Modifier::BOLD))
        .divider(if app.ascii_borders { "|" } else { "│" });
    frame.render_widget(tabs, area);
}

// The tab under the mouse, with the widths ratatui's Tabs draws: one space on both sides of a title, a 1-column divider
pub fn tab_at(area: Rect, at: Position) -> Option<usize> {
    if !area.contains(at) {
        return None;
    }
    let mut right = area.x;
    for (index, title) in tab_titles().iter().enumerate() {
        right += title.chars().count() as u16 + 2;
        if at.x < right {
            return Some(index);
        }
        right += 1;
    }
    None
}

// The form: one line per field, "Label    value"; the focused field is highlighted; Start is a button
fn draw_form(frame: &mut Frame, app: &App, theme: &Theme, area: Rect, screen: &mut ScreenAreas) {
    let mut items = Vec::new();
    let mut selected = 0;
    for (index, field) in app.visible_fields().into_iter().enumerate() {
        let focused = field == app.focus;
        if focused {
            selected = index;
        }
        let value = match (&app.editing, focused) {
            (Some(text), true) => format!("{}_", text),
            _ => app.field_value(field),
        };
        let line = if field == Field::Start {
            let style = Style::new().bg(theme.accent).fg(theme.accent_text).add_modifier(Modifier::BOLD);
            Line::from(vec![Span::raw(format!("{:15}", "")), Span::styled(format!(" {} ", value.trim_matches(|c| c == '[' || c == ']' || c == ' ')), style)])
        } else {
            let arrows = if focused && is_choice(field) && app.editing.is_none() { "< > " } else { "" };
            Line::from(vec![
                Span::styled(format!("{:15}", field.label()), Style::new().fg(theme.label)),
                Span::styled(arrows, Style::new().fg(theme.muted)),
                Span::raw(value),
            ])
        };
        items.push(ListItem::new(line));
    }
    let block = panel(app, theme, TAB_TITLES[app.tab]);
    screen.form = block.inner(area);
    let list = List::new(items).block(block).highlight_style(Style::new().bg(theme.selected).add_modifier(Modifier::BOLD));
    let mut state = ListState::default().with_offset(screen.form_offset).with_selected(Some(selected));
    frame.render_stateful_widget(list, area, &mut state);
    screen.form_offset = state.offset();
}

fn is_choice(field: Field) -> bool {
    !matches!(field, Field::Input | Field::Library | Field::Output | Field::CustomCrf | Field::TargetMb | Field::Start)
}

// Right side: what the chosen video is, the progress bar, speed and time left
fn draw_side(frame: &mut Frame, app: &App, theme: &Theme, area: Rect) {
    let [info_area, progress_area] = Layout::vertical([Constraint::Min(4), Constraint::Length(6)]).areas(area);
    let summary = if app.tab == 4 { app.library_summary() } else { app.video_summary() };
    let mut lines = vec![Line::from(summary), Line::from(""), Line::styled(app.audio_check_text(), Style::new().fg(theme.muted))];
    let encoder = app.encoder_text();
    if !encoder.is_empty() {
        lines.push(Line::from(""));
        lines.push(Line::styled(encoder, Style::new().fg(theme.muted)));
    }
    for note in app.mode_notes() {
        lines.push(Line::from(""));
        lines.push(Line::styled(note, Style::new().fg(theme.muted)));
    }
    let info = Paragraph::new(lines)
        .wrap(Wrap { trim: true })
        .block(panel(app, theme, if app.tab == 4 { "Library" } else { "Video" }));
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

fn draw_keys(frame: &mut Frame, app: &App, theme: &Theme, area: Rect) {
    let text = if app.editing.is_some() {
        "Type the text   Enter: keep   Esc: drop   Ctrl+U: clear"
    } else if app.encoding() {
        "Esc: cancel the encode   PgUp/PgDn: scroll log   t: theme   q: quit"
    } else {
        "Up/Down: field   Left/Right: change   Enter: edit / start   b: browse   1-5 / Tab: tabs   PgUp/PgDn: log   mouse: click / wheel"
    };
    frame.render_widget(Paragraph::new(text).style(Style::new().fg(theme.muted)), area);
}

fn draw_popup(frame: &mut Frame, app: &App, theme: &Theme, area: Rect, screen: &mut ScreenAreas) {
    match &app.popup {
        Popup::None => {
            screen.popup = Rect::default();
            screen.popup_list = Rect::default();
            screen.popup_offset = 0;
        }
        Popup::Picker(picker) => {
            let popup_area = centered(area, 80, 80);
            frame.render_widget(Clear, popup_area);
            let title = format!("{}  (Enter: open / choose, Backspace: up, Esc: close)", picker.folder.display());
            let block = panel(app, theme, &title);
            screen.popup = popup_area;
            screen.popup_list = block.inner(popup_area);
            let items: Vec<ListItem> = picker
                .entries
                .iter()
                .map(|entry| {
                    let name = if entry.is_folder && entry.name != ".." { format!("{}/", entry.name) } else { entry.name.clone() };
                    ListItem::new(name)
                })
                .collect();
            let mut list = List::new(items).block(block).highlight_style(Style::new().bg(theme.selected).add_modifier(Modifier::BOLD));
            if !picker.error.is_empty() {
                list = list.style(Style::new().fg(theme.error));
            }
            let mut state = ListState::default().with_offset(screen.popup_offset).with_selected(Some(picker.selected));
            frame.render_stateful_widget(list, popup_area, &mut state);
            screen.popup_offset = state.offset();
        }
        Popup::Settings(row) => {
            let popup_area = centered(area, 50, 30);
            frame.render_widget(Clear, popup_area);
            let theme_name = if app.theme == ThemeKind::Dark { "Dark" } else { "Light" };
            let rows = [
                format!("Theme      < {} >", theme_name),
                format!("Borders    < {} >", BORDER_CHOICES[app.border_mode]),
                format!("Encoder    < {} >", ENCODER_CHOICES[app.encoder_mode]),
            ];
            let items: Vec<ListItem> = rows.iter().map(|row| ListItem::new(row.as_str())).collect();
            let block = panel(app, theme, "Settings (Left/Right: change, Esc: close)");
            screen.popup = popup_area;
            screen.popup_list = block.inner(popup_area);
            screen.popup_offset = 0;
            let list = List::new(items).block(block).highlight_style(Style::new().bg(theme.selected).add_modifier(Modifier::BOLD));
            let mut state = ListState::default().with_selected(Some(*row));
            frame.render_stateful_widget(list, popup_area, &mut state);
        }
        Popup::Confirm(question, _) => {
            let popup_area = centered(area, 60, 25);
            screen.popup = popup_area;
            frame.render_widget(Clear, popup_area);
            let text = Paragraph::new(question.as_str()).wrap(Wrap { trim: true }).block(panel(app, theme, "Question"));
            frame.render_widget(text, popup_area);
        }
        Popup::Help => {
            let popup_area = centered(area, 70, 70);
            screen.popup = popup_area;
            frame.render_widget(Clear, popup_area);
            let text = Paragraph::new(HELP_TEXT).wrap(Wrap { trim: false }).block(panel(app, theme, "Help (any key: close)"));
            frame.render_widget(text, popup_area);
        }
    }
}

const HELP_TEXT: &str = "Up / Down      move between the fields
Left / Right   change a choice (Audio: the choices that do not fit the mono and type answers are skipped)
Enter          type in a text field (Video, Library, Output folder, CRF value, Target size MB), or press Start
b              browse for the video, the library or the output folder (the field that is selected)
1-5, Tab       switch tabs
PgUp / PgDn    scroll the log
Esc            cancel a running encode (the unfinished output file is deleted)
t              light / dark theme
s              settings (theme, border lines, encoder: GPU when possible or CPU only)
q, Ctrl+C      quit
Mouse          click a tab or a field; click the selected field again: next choice (right click: previous),
               browse (Video, Output folder), type the CRF value; one click on Start starts
               browser and settings: click an entry, click it again to open / choose / change; click outside: close
               wheel: move in the form or the browser, scroll the log; yes/no questions: keyboard only (y / n)
               selecting text in the terminal: hold Shift while dragging (Option on macOS)

The output file is <video name>_output.mp4 (or _output(1).mp4 ...; an existing file is never overwritten),
in the folder of the video unless an output folder is chosen. Merge library: <library name>.mp4 next to the library.
An encode goes on when the terminal closes (or the SSH connection drops): start the app again to follow it.
The work is done by hevc-core.sh with ffmpeg; it can also be run without this window (hevc-core.sh --help).";

// A rectangle of percent x percent of the area, in its middle
fn centered(area: Rect, width_percent: u16, height_percent: u16) -> Rect {
    let [row] = Layout::vertical([Constraint::Percentage(height_percent)]).flex(Flex::Center).areas(area);
    let [cell] = Layout::horizontal([Constraint::Percentage(width_percent)]).flex(Flex::Center).areas(row);
    cell
}
