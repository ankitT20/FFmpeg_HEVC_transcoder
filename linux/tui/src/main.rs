// HEVC Transcoder for Linux: the terminal user interface.
// The TUI only shows the screens and asks the questions; every ffmpeg command is built and run by the bash
// backend core/hevc-core.sh (see core.rs), which the TUI starts with an argument list (never a command string).

mod app;
mod core;
mod form;
mod picker;
mod settings;
mod theme;
mod ui;

use std::io::stdout;
use std::time::Duration;

use ratatui::crossterm::event::{self, DisableMouseCapture, EnableMouseCapture, Event, KeyEventKind};
use ratatui::crossterm::execute;

fn main() -> std::io::Result<()> {
    let mut app = app::App::new();
    // ratatui's panic hook (set by init) restores the terminal and then calls this one, which also stops the mouse reports
    let hook = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        let _ = execute!(stdout(), DisableMouseCapture);
        hook(info);
    }));
    let mut terminal = ratatui::init();
    // The terminal sends clicks and the wheel to the app (selecting text then needs Shift + drag)
    let _ = execute!(stdout(), EnableMouseCapture);
    let result = run(&mut terminal, &mut app);
    let _ = execute!(stdout(), DisableMouseCapture);
    ratatui::restore();
    // the left/right check may still run; it must not outlive the window
    app.stop_audio_check();
    app.save_settings();
    result
}

// Main loop: read what the backend printed, draw the screen, handle one key or mouse event (wait at most 100 ms
// for it, so progress updates show even when nothing is pressed)
fn run(terminal: &mut ratatui::DefaultTerminal, app: &mut app::App) -> std::io::Result<()> {
    while !app.should_quit {
        app.read_core_events();
        terminal.draw(|frame| ui::draw(frame, app))?;
        if event::poll(Duration::from_millis(100))? {
            match event::read()? {
                // Some terminals also report key releases; only presses are used
                Event::Key(key) if key.kind == KeyEventKind::Press => app.on_key(key),
                Event::Mouse(mouse) => app.on_mouse(mouse),
                _ => {}
            }
        }
    }
    Ok(())
}
