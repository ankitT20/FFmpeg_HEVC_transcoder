// Runs the bash backend core/hevc-core.sh and reads what it prints.
// stdout: one "key=value" per line (the protocol, see the header of hevc-core.sh); stderr: ffmpeg's messages for the log.

use std::collections::HashMap;
use std::io::{BufRead, BufReader};
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::sync::mpsc::{channel, Receiver, Sender};
use std::thread;

pub enum CoreEvent {
    // a "key=value" line from stdout
    Value(String, String),
    // a line from stderr (ffmpeg's messages)
    Log(String),
    // the backend ended with this exit code (None = stopped by a signal)
    Finished(Option<i32>),
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum JobKind {
    Estimate,
    Encode,
    // the left/right check (check-audio), runs beside the other jobs
    AudioCheck,
}

pub struct Job {
    pub kind: JobKind,
    pub pid: u32,
    pub events: Receiver<CoreEvent>,
}

// Where the backend is: $HEVC_CORE, else next to this program (installed: hevc-core.sh beside the binary),
// else ../core/hevc-core.sh from the repo folder (development), else "hevc-core.sh" in PATH
pub fn core_path() -> PathBuf {
    if let Ok(path) = std::env::var("HEVC_CORE") {
        return PathBuf::from(path);
    }
    if let Ok(exe) = std::env::current_exe() {
        if let Some(folder) = exe.parent() {
            for candidate in [folder.join("hevc-core.sh"), folder.join("../../../core/hevc-core.sh")] {
                if candidate.is_file() {
                    return candidate.canonicalize().unwrap_or(candidate);
                }
            }
        }
    }
    PathBuf::from("hevc-core.sh")
}

// Runs "hevc-core.sh probe <video>" and returns its values, or the error text
pub fn probe(video: &str) -> Result<HashMap<String, String>, String> {
    let output = Command::new(core_path())
        .arg("probe")
        .arg(video)
        .output()
        .map_err(|error| format!("cannot start {}: {}", core_path().display(), error))?;
    let values = parse_values(&String::from_utf8_lossy(&output.stdout));
    if !output.status.success() {
        return Err(values.get("error").cloned().unwrap_or_else(|| "the video could not be read".to_string()));
    }
    Ok(values)
}

fn parse_values(text: &str) -> HashMap<String, String> {
    text.lines()
        .filter_map(|line| line.split_once('='))
        .map(|(key, value)| (key.to_string(), value.to_string()))
        .collect()
}

// Starts "hevc-core.sh <arguments>" in the background. Two threads read its stdout and stderr and send the lines
// to the returned Job; the stdout thread also waits for the end and sends Finished.
pub fn start(kind: JobKind, arguments: Vec<String>) -> Result<Job, String> {
    let mut child = Command::new(core_path())
        .args(&arguments)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|error| format!("cannot start {}: {}", core_path().display(), error))?;
    let (sender, events) = channel();
    let stdout = child.stdout.take().expect("stdout is piped");
    let stderr = child.stderr.take().expect("stderr is piped");
    let pid = child.id();

    let log_sender: Sender<CoreEvent> = sender.clone();
    thread::spawn(move || {
        for line in BufReader::new(stderr).lines().map_while(Result::ok) {
            let _ = log_sender.send(CoreEvent::Log(line));
        }
    });
    thread::spawn(move || {
        for line in BufReader::new(stdout).lines().map_while(Result::ok) {
            if let Some((key, value)) = line.split_once('=') {
                let _ = sender.send(CoreEvent::Value(key.to_string(), value.to_string()));
            }
        }
        let code = child.wait().ok().and_then(|status| status.code());
        let _ = sender.send(CoreEvent::Finished(code));
    });
    Ok(Job { kind, pid, events })
}

// Cancel: SIGTERM to the backend; it stops ffmpeg cleanly and deletes the unfinished output (hevc-core.sh cancel_encode)
pub fn cancel(job: &Job) {
    unsafe {
        libc::kill(job.pid as libc::pid_t, libc::SIGTERM);
    }
}
