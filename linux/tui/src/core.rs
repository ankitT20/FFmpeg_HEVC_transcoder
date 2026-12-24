// Runs the bash backend core/hevc-core.sh and reads what it prints.
// stdout: one "key=value" per line (the protocol, see the header of hevc-core.sh); stderr: ffmpeg's messages for the log.

use std::collections::HashMap;
use std::fs::{self, File};
use std::io::{BufRead, BufReader, Read, Seek, SeekFrom};
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::mpsc::{channel, Receiver, Sender};
use std::thread;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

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
    // merge-scan of the library chosen in the Merge Library tab, runs beside the other jobs
    Scan,
    // gpu-detect, at the start and after a change of the FFmpeg version, runs beside the other jobs
    GpuDetect,
    // ffmpeg-use (Settings), runs beside the other jobs
    FfmpegSwitch,
}

pub struct Job {
    pub kind: JobKind,
    pub pid: u32,
    pub events: Receiver<CoreEvent>,
    // the job folder of an encode that survives a closed terminal (start_detached), None for the short jobs
    pub folder: Option<PathBuf>,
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
    Ok(Job { kind, pid, events, folder: None })
}

// ===== Encodes that survive a closed terminal =====
// An encode (or merge) runs in its own session (setsid), so a closed terminal or a dropped SSH connection does not stop
// it, and it writes into files of a job folder instead of pipes:
//   ~/.local/state/hevc-transcoder/jobs/<start time>-<app pid>/  ($XDG_STATE_HOME/hevc-transcoder/jobs if set)
//     arguments.txt (the backend arguments, NUL between them), pid, stdout.txt, stderr.txt, exit_code (if this app saw the end)
// The app follows these files; started again, it finds the job and follows it again (re-attach), or shows the result of a
// job that ended while the app was closed. The folder is deleted when the app has shown the end of its job.
// shortcut: two copies of the app at the same time both follow the same job; the first that sees its end deletes the folder

const JOB_FILES: [&str; 5] = ["arguments.txt", "pid", "stdout.txt", "stderr.txt", "exit_code"];

pub fn jobs_folder() -> PathBuf {
    let state = std::env::var_os("XDG_STATE_HOME")
        .map(PathBuf::from)
        .filter(|path| path.is_absolute())
        .unwrap_or_else(|| crate::settings::home_folder().join(".local").join("state"));
    state.join("hevc-transcoder").join("jobs")
}

// Starts "hevc-core.sh <arguments>" in its own session with its output in a new job folder, and follows it
pub fn start_detached(kind: JobKind, arguments: Vec<String>) -> Result<Job, String> {
    let seconds = SystemTime::now().duration_since(UNIX_EPOCH).map(|time| time.as_secs()).unwrap_or(0);
    let folder = jobs_folder().join(format!("{}-{}", seconds, std::process::id()));
    let error = |what: &str, error: std::io::Error| format!("cannot {} in {}: {}", what, folder.display(), error);
    fs::create_dir_all(&folder).map_err(|e| error("make the job folder", e))?;
    fs::write(folder.join("arguments.txt"), arguments.join("\0")).map_err(|e| error("write arguments.txt", e))?;
    let stdout = File::create(folder.join("stdout.txt")).map_err(|e| error("make stdout.txt", e))?;
    let stderr = File::create(folder.join("stderr.txt")).map_err(|e| error("make stderr.txt", e))?;
    let mut command = Command::new(core_path());
    command.args(&arguments).stdin(Stdio::null()).stdout(stdout).stderr(stderr);
    // SAFETY: only setsid() runs between fork and exec, and it is async-signal-safe as pre_exec requires
    unsafe {
        command.pre_exec(|| {
            libc::setsid();
            Ok(())
        });
    }
    let mut child = command.spawn().map_err(|error| format!("cannot start {}: {}", core_path().display(), error))?;
    let pid = child.id();
    let _ = fs::write(folder.join("pid"), pid.to_string());
    // Waits for the end (no zombie process while the app runs) and keeps the exit code for follow()
    let exit_file = folder.join("exit_code");
    thread::spawn(move || {
        if let Ok(status) = child.wait() {
            let _ = fs::write(exit_file, status.code().map(|code| code.to_string()).unwrap_or_default());
        }
    });
    Ok(follow(kind, pid, folder))
}

// true while the backend of a job folder runs: no exit_code file yet, and process pid is still hevc-core.sh
// (/proc/<pid>/cmdline; a pid used again by another program, or an ended process, does not count)
fn job_running(folder: &Path, pid: u32) -> bool {
    if folder.join("exit_code").exists() {
        return false;
    }
    let name = core_path().file_name().map(|name| name.to_string_lossy().to_string()).unwrap_or_default();
    fs::read(format!("/proc/{}/cmdline", pid))
        .map(|cmdline| !name.is_empty() && String::from_utf8_lossy(&cmdline).contains(&name))
        .unwrap_or(false)
}

// The new complete lines of a file that grows; a line without its line break yet waits for the next call
struct Tail {
    path: PathBuf,
    offset: u64,
    partial: Vec<u8>,
}

impl Tail {
    fn new(path: PathBuf) -> Tail {
        Tail { path, offset: 0, partial: Vec::new() }
    }

    fn new_lines(&mut self, end: bool) -> Vec<String> {
        if let Ok(mut file) = File::open(&self.path) {
            let mut bytes = Vec::new();
            if file.seek(SeekFrom::Start(self.offset)).is_ok() && file.read_to_end(&mut bytes).is_ok() {
                self.offset += bytes.len() as u64;
                self.partial.extend_from_slice(&bytes);
            }
        }
        let mut lines = Vec::new();
        while let Some(position) = self.partial.iter().position(|byte| *byte == b'\n') {
            let line: Vec<u8> = self.partial.drain(..=position).collect();
            lines.push(String::from_utf8_lossy(&line[..line.len() - 1]).trim_end_matches('\r').to_string());
        }
        if end && !self.partial.is_empty() {
            lines.push(String::from_utf8_lossy(&std::mem::take(&mut self.partial)).to_string());
        }
        lines
    }
}

// Follows the output files of a job folder (backend pid): their lines as events, every 0.1 s, then Finished with the exit
// code (from exit_code, else the backend's own exit_code= line, else None)
pub fn follow(kind: JobKind, pid: u32, folder: PathBuf) -> Job {
    let (sender, events) = channel();
    let job_folder = folder.clone();
    thread::spawn(move || {
        let mut stdout = Tail::new(folder.join("stdout.txt"));
        let mut stderr = Tail::new(folder.join("stderr.txt"));
        let mut printed_code = None;
        let mut caught_up = false;
        loop {
            // checked before reading, so everything written before the end is read in this round
            let mut running = job_running(&folder, pid);
            if !running {
                // Asked twice: for a moment after the start, /proc/<pid>/cmdline is still empty, as if the backend had ended;
                // at the real end, this leaves time for exit_code to be written
                thread::sleep(Duration::from_millis(100));
                running = job_running(&folder, pid);
            }
            for line in stderr.new_lines(!running) {
                if sender.send(CoreEvent::Log(line)).is_err() {
                    return;
                }
            }
            for line in stdout.new_lines(!running) {
                if let Some((key, value)) = line.split_once('=') {
                    if key == "exit_code" {
                        printed_code = value.parse().ok();
                    }
                    if sender.send(CoreEvent::Value(key.to_string(), value.to_string())).is_err() {
                        return;
                    }
                }
            }
            // "caught_up": everything written so far was sent (a job of an earlier run: its whole output is replayed first)
            if !caught_up {
                caught_up = true;
                if sender.send(CoreEvent::Value("caught_up".to_string(), String::new())).is_err() {
                    return;
                }
            }
            if !running {
                break;
            }
            thread::sleep(Duration::from_millis(100));
        }
        let code = fs::read_to_string(folder.join("exit_code")).ok().and_then(|text| text.trim().parse().ok()).or(printed_code);
        let _ = sender.send(CoreEvent::Finished(code));
    });
    Job { kind, pid, events, folder: Some(job_folder) }
}

// A job folder left by an earlier run of the app
pub struct FoundJob {
    pub folder: PathBuf,
    pub pid: u32,
    pub arguments: Vec<String>,
    pub running: bool,
}

// The job folders of earlier runs of the app, oldest first
pub fn found_jobs() -> Vec<FoundJob> {
    let Ok(entries) = fs::read_dir(jobs_folder()) else { return Vec::new() };
    let mut folders: Vec<PathBuf> = entries.filter_map(Result::ok).map(|entry| entry.path()).filter(|path| path.is_dir()).collect();
    folders.sort();
    folders
        .into_iter()
        .map(|folder| {
            let pid = fs::read_to_string(folder.join("pid")).ok().and_then(|text| text.trim().parse().ok()).unwrap_or(0);
            let arguments = fs::read_to_string(folder.join("arguments.txt")).map(|text| text.split('\0').map(str::to_string).collect()).unwrap_or_default();
            let running = pid > 0 && job_running(&folder, pid);
            FoundJob { folder, pid, arguments, running }
        })
        .collect()
}

// Deletes a job folder: only the files a job folder has, then the folder (if something else is in it, it is kept)
pub fn remove_job_folder(folder: &Path) {
    for name in JOB_FILES {
        let _ = fs::remove_file(folder.join(name));
    }
    let _ = fs::remove_dir(folder);
}

// Cancel: SIGTERM to the backend; it stops ffmpeg cleanly and deletes the unfinished output (hevc-core.sh cancel_encode)
pub fn cancel(job: &Job) {
    unsafe {
        libc::kill(job.pid as libc::pid_t, libc::SIGTERM);
    }
}
