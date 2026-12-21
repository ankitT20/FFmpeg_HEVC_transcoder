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

use std::time::Duration;

use ratatui::crossterm::event::{self, Event, KeyEventKind};

fn main() -> std::io::Result<()> {
    let mut app = app::App::new();
    let mut terminal = ratatui::init();
    let result = run(&mut terminal, &mut app);
    ratatui::restore();
    // the left/right check may still run; it must not outlive the window
    app.stop_audio_check();
    app.save_settings();
    result
}

// Main loop: read what the backend printed, draw the screen, handle one key (wait at most 100 ms for it,
// so progress updates show even when no key is pressed)
fn run(terminal: &mut ratatui::DefaultTerminal, app: &mut app::App) -> std::io::Result<()> {
    while !app.should_quit {
        app.read_core_events();
        terminal.draw(|frame| ui::draw(frame, app))?;
        if event::poll(Duration::from_millis(100))? {
            if let Event::Key(key) = event::read()? {
                // Some terminals also report key releases; only presses are used
                if key.kind == KeyEventKind::Press {
                    app.on_key(key);
                }
            }
        }
    }
    Ok(())
}
