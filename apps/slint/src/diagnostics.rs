#[path = "../../../shared/log-privacy.rs"]
mod privacy;
use privacy::{Filter, truncate, MAX_LINE};
use serde_json::{json, Value};
use std::{
    collections::VecDeque,
    path::PathBuf,
    sync::{Arc, Mutex},
    time::Instant,
};

const MAX_ROWS: usize = 1000;
const MAX_BYTES: usize = 256 * 1024;

/// Keep guest addresses and instruction words. Remove paths, network identifiers,
/// credentials and host pointers before storing a line when privacy filtering is on.
pub fn redact(text: &str) -> String {
    Filter::default().redact(text)
}

#[derive(Clone)]
struct Entry {
    ms: u64,
    last_ms: u64,
    session: u64,
    level: &'static str,
    source: &'static str,
    message: String,
    count: u32,
}
impl Entry {
    fn value(&self) -> Value {
        json!({"elapsedMs":self.ms,"lastElapsedMs":self.last_ms,"session":self.session,"level":self.level,"source":self.source,"message":self.message,"count":self.count})
    }
    fn bytes(&self) -> usize {
        self.message.len() + 96
    }
}
struct State {
    rows: VecDeque<Entry>,
    bytes: usize,
    privacy: bool,
    session: u64,
    revision: u64,
    previous: Option<Value>,
    filter: Filter,
}
struct Inner {
    started: Instant,
    state: Mutex<State>,
    path: PathBuf,
    io: Mutex<Option<Instant>>,
}
#[derive(Clone)]
pub struct Log(Arc<Inner>);

impl Log {
    pub fn new(path: PathBuf, privacy: bool) -> Self {
        let previous = std::fs::File::open(&path)
            .ok()
            .and_then(|f| {
                use std::io::Read;
                let mut bytes = Vec::new();
                f.take(1024 * 1024 + 1).read_to_end(&mut bytes).ok()?;
                (bytes.len() <= 1024 * 1024).then_some(bytes)
            })
            .and_then(|b| serde_json::from_slice::<Value>(&b).ok())
            .map(|v| previous_report(&v, privacy));
        Self(Arc::new(Inner {
            started: Instant::now(),
            path,
            io: Mutex::new(None),
            state: Mutex::new(State {
                rows: VecDeque::new(),
                bytes: 0,
                privacy,
                session: 0,
                revision: 0,
                previous,
                filter: Filter::default(),
            }),
        }))
    }
    pub fn next_session(&self) -> u64 {
        let mut s = self.0.state.lock().unwrap_or_else(|e| e.into_inner());
        s.session += 1;
        s.session
    }
    pub fn record(&self, level: &'static str, source: &'static str, message: impl AsRef<str>) {
        let mut s = self.0.state.lock().unwrap_or_else(|e| e.into_inner());
        let message = if s.privacy {
            s.filter.redact(message.as_ref())
        } else {
            truncate(message.as_ref())
        };
        if message.trim().is_empty() {
            return;
        }
        let ms = self.0.started.elapsed().as_millis() as u64;
        let session = s.session;
        if let Some(last) = s.rows.back_mut().filter(|e| {
            e.session == session && e.level == level && e.source == source && e.message == message
        }) {
            last.count = last.count.saturating_add(1);
            last.last_ms = ms;
        } else {
            let entry = Entry {
                ms,
                last_ms: ms,
                session,
                level,
                source,
                message,
                count: 1,
            };
            s.bytes += entry.bytes();
            s.rows.push_back(entry);
            while s.rows.len() > MAX_ROWS || s.bytes > MAX_BYTES {
                if let Some(old) = s.rows.pop_front() {
                    s.bytes = s.bytes.saturating_sub(old.bytes());
                } else {
                    break;
                }
            }
        }
        s.revision = s.revision.wrapping_add(1);
    }
    pub fn privacy(&self) -> bool {
        self.0
            .state
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .privacy
    }
    pub fn set_privacy(&self, enabled: bool) {
        // Wait for an older raw snapshot before clearing it, so it cannot overwrite
        // the filtered file after this operation returns. Keep the writer's lock order.
        let mut saved = self.0.io.lock().unwrap_or_else(|e| e.into_inner());
        let mut s = self.0.state.lock().unwrap_or_else(|e| e.into_inner());
        s.privacy = enabled;
        s.rows.clear();
        s.bytes = 0;
        s.previous = None;
        s.filter.clear();
        s.revision += 1;
        drop(s);
        let temp = self.0.path.with_extension("new");
        let report = json!({"schema":1,"privacyFiltered":enabled,"entries":[]});
        if std::fs::write(&temp, report.to_string()).is_ok()
            && std::fs::rename(temp, &self.0.path).is_ok()
        {
            *saved = Some(Instant::now());
        }
    }
    pub fn clear(&self) {
        let p = self.privacy();
        self.set_privacy(p);
    }
    pub fn revision(&self) -> u64 {
        self.0
            .state
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .revision
    }
    pub fn len(&self) -> usize {
        self.0
            .state
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .rows
            .len()
    }
    pub fn text(&self) -> String {
        let s = self.0.state.lock().unwrap_or_else(|e| e.into_inner());
        s.rows
            .iter()
            .skip(s.rows.len().saturating_sub(200))
            .map(|e| {
                format!(
                    "[{:>7} ms] #{} {}/{} {}{}",
                    e.ms,
                    e.session,
                    e.level,
                    e.source,
                    e.message,
                    if e.count > 1 {
                        format!(" ×{}", e.count)
                    } else {
                        String::new()
                    }
                )
            })
            .collect::<Vec<_>>()
            .join("\n")
    }
    pub fn entries(&self) -> Value {
        let s = self.0.state.lock().unwrap_or_else(|e| e.into_inner());
        Value::Array(s.rows.iter().map(Entry::value).collect())
    }
    pub fn previous(&self) -> Option<Value> {
        self.0
            .state
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .previous
            .clone()
    }
    pub fn persist(&self) {
        self.save(false);
    }
    fn save(&self, throttle: bool) {
        let Ok(mut saved) = self.0.io.try_lock() else {
            return;
        };
        if throttle && saved.is_some_and(|at| at.elapsed() < std::time::Duration::from_secs(1)) {
            return;
        }
        let s = self.0.state.lock().unwrap_or_else(|e| e.into_inner());
        let report = json!({"schema":1,"privacyFiltered":s.privacy,"entries":s.rows.iter().map(Entry::value).collect::<Vec<_>>()});
        drop(s);
        let temp = self.0.path.with_extension("new");
        if std::fs::write(&temp, report.to_string()).is_ok()
            && std::fs::rename(temp, &self.0.path).is_ok()
        {
            *saved = Some(Instant::now());
        }
    }
    pub fn core_line(&self, line: &str) {
        let lower = line.to_ascii_lowercase();
        let level = if ["panic", "guest fault", "fatal", "error:", "failed"]
            .iter()
            .any(|s| lower.contains(s))
        {
            "error"
        } else if ["unimplemented", "unsupported", "warning", "stub"]
            .iter()
            .any(|s| lower.contains(s))
        {
            "warn"
        } else {
            "info"
        };
        self.record(level, "core", line);
        // Only critical core output is persisted synchronously on this reader thread.
        if level == "error" {
            self.save(true);
        }
    }
}

fn previous_report(value: &Value, privacy: bool) -> Value {
    let mut filter = Filter::default();
    let mut bytes = 0;
    let rows=value["entries"].as_array().into_iter().flatten().rev().take(MAX_ROWS).map(|r|json!({
        "elapsedMs":r["elapsedMs"].as_u64().unwrap_or(0),"session":r["session"].as_u64().unwrap_or(0),
        "level":match r["level"].as_str(){Some("error")=>"error",Some("warn")=>"warn",_=>"info"},
        "source":"previous","count":r["count"].as_u64().unwrap_or(1).min(u32::MAX as u64),
        "lastElapsedMs":r["lastElapsedMs"].as_u64().unwrap_or_else(||r["elapsedMs"].as_u64().unwrap_or(0)),
        "message":if privacy {filter.redact(r["message"].as_str().unwrap_or(""))}else{truncate(r["message"].as_str().unwrap_or(""))}
    })).take_while(|row| {bytes += row["message"].as_str().unwrap_or("").len() + 96; bytes <= MAX_BYTES}).collect::<Vec<_>>();
    json!({"privacyFiltered":privacy,"entries":rows.into_iter().rev().collect::<Vec<_>>()})
}

/// A fixed-size line reader: a guest printf without a newline cannot grow memory indefinitely.
fn read_stream(mut input: impl std::io::Read, log: Log) {
    let mut chunk = [0u8; 4096];
    let mut line = Vec::with_capacity(MAX_LINE);
    let mut truncated = false;
    loop {
        let n = match input.read(&mut chunk) {
            Ok(0) => break,
            Ok(n) => n,
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
            Err(_) => break,
        };
        for &byte in &chunk[..n] {
            if byte == b'\n' {
                let mut text = stream_text(&line, truncated);
                if truncated {
                    text.push_str("\n[truncated]");
                }
                log.core_line(&text);
                line.clear();
                truncated = false;
            } else if line.len() < MAX_LINE {
                line.push(byte);
            } else {
                truncated = true;
            }
        }
    }
    if !line.is_empty() {
        let mut text = stream_text(&line, truncated);
        if truncated { text.push_str("\n[truncated]"); }
        log.core_line(&text);
    }
}

fn stream_text(bytes: &[u8], truncated: bool) -> String {
    // A byte budget can cut through a valid UTF-8 character. Do not manufacture
    // a replacement character merely because our reader stopped storing bytes.
    let bytes = if truncated {
        match std::str::from_utf8(bytes) {
            Err(error) if error.error_len().is_none() => &bytes[..error.valid_up_to()],
            _ => bytes,
        }
    } else { bytes };
    String::from_utf8_lossy(bytes).into_owned()
}

#[cfg(target_os = "android")]
pub struct Capture {
    saved_out: i32,
    saved_err: i32,
}
#[cfg(target_os = "android")]
pub fn capture(log: Log) -> std::io::Result<Capture> {
    use std::os::fd::FromRawFd;
    let mut fds = [-1; 2];
    // All descriptors are owned here. No signal handler or process-wide environment is installed.
    unsafe {
        if libc::pipe2(fds.as_mut_ptr(), libc::O_CLOEXEC) != 0 {
            return Err(std::io::Error::last_os_error());
        }
        let out = libc::dup(1);
        let err = libc::dup(2);
        if out < 0 || err < 0 {
            for fd in [out, err, fds[0], fds[1]] {
                if fd >= 0 {
                    libc::close(fd);
                }
            }
            return Err(std::io::Error::last_os_error());
        }
        if libc::dup2(fds[1], 1) < 0 || libc::dup2(fds[1], 2) < 0 {
            libc::dup2(out, 1);
            libc::dup2(err, 2);
            for fd in [out, err, fds[0], fds[1]] {
                libc::close(fd);
            }
            return Err(std::io::Error::last_os_error());
        }
        libc::close(fds[1]);
        let input = std::fs::File::from_raw_fd(fds[0]);
        if let Err(e) = std::thread::Builder::new()
            .name("runtime-log".into())
            .spawn(move || read_stream(input, log))
        {
            libc::dup2(out, 1);
            libc::dup2(err, 2);
            libc::close(out);
            libc::close(err);
            return Err(e);
        }
        Ok(Capture {
            saved_out: out,
            saved_err: err,
        })
    }
}
#[cfg(target_os = "android")]
impl Drop for Capture {
    fn drop(&mut self) {
        use std::io::Write;
        let _ = std::io::stdout().flush();
        let _ = std::io::stderr().flush();
        unsafe {
            libc::dup2(self.saved_out, 1);
            libc::dup2(self.saved_err, 2);
            libc::close(self.saved_out);
            libc::close(self.saved_err);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn log() -> Log {
        static NEXT: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
        Log::new(
            std::env::temp_dir().join(format!(
                "quoin-log-test-{}-{}.json",
                std::process::id(),
                NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed)
            )),
            true,
        )
    }
    #[test]
    fn fault_details_survive_filtering() {
        let s = "guest fault: unimplemented Thumb BLX 0xe12fff20 at 0x10001234 (ARM)";
        assert_eq!(redact(s), s);
    }
    #[test]
    fn path_does_not_swallow_fault_fields() {
        let clean = redact("open C:\\Users\\Alice\\Private Game\\data.dat pc=0x10001234 failed_hle=IFile_Read result=-1");
        assert!(clean.contains("pc=0x10001234 failed_hle=IFile_Read result=-1"), "{clean}");
        assert!(!clean.contains("Alice") && !clean.contains("Private Game"));
    }
    #[test]
    fn eof_truncation_is_visible() {
        let l = log();
        read_stream(std::io::Cursor::new("x".repeat(MAX_LINE * 2)), l.clone());
        assert!(l.text().contains("[truncated]"));
    }
    #[test]
    fn stream_truncation_marker_survives_credentials_and_utf8() {
        for text in [format!("password=\"{}", "private ".repeat(MAX_LINE)), "字".repeat(MAX_LINE)] {
            let l = log();
            read_stream(std::io::Cursor::new(text), l.clone());
            let clean = l.text();
            assert!(clean.contains("[truncated]"));
            assert!(!clean.contains("private") && !clean.contains('\u{fffd}'));
        }
    }
    #[test]
    fn resources_are_not_merged_and_clear_resets_aliases() {
        let l = log();
        let session = l.next_session();
        l.record("error", "test", "missing alpha.dat pc=0x10001234");
        l.record("error", "test", "missing alpha.dat pc=0x10001234");
        l.record("error", "test", "missing beta.dat pc=0x10001234");
        let rows = l.entries();
        assert_eq!(rows[0]["session"], session);
        assert_eq!(rows[0]["count"], 2);
        assert_eq!(l.len(), 2);
        assert_ne!(rows[0]["message"], rows[1]["message"]);
        let revision = l.revision();
        l.clear();
        assert!(l.privacy() && l.revision() > revision);
        l.record("error", "test", "missing beta.dat pc=0x10001234");
        assert_eq!(l.entries()[0]["message"], rows[0]["message"]);
        let _ = std::fs::remove_file(&l.0.path);
    }
    #[test]
    fn complete_debug_fault_report_is_retained_within_the_log_budget() {
        let l = log();
        let report = format!("guest fault: test\nQuoinHLE debug diagnostics v1\n{}\nrecent_hle=24", "registers ".repeat(700));
        l.record("error", "guest", &report);
        assert_eq!(l.entries()[0]["message"].as_str().unwrap(), report);
        assert!(l.0.state.lock().unwrap().bytes <= MAX_BYTES);
    }
    #[test]
    fn removes_private_identifiers_but_not_guest_hex() {
        let text="failed \"D:\\Users\\Secret User\\Game\\title.mod\" pc=0x10001234 ptr=0x7fff12345678 email=person@example.com https://host.test/?token=abc password=secret";
        let clean = redact(text);
        for secret in [
            "Secret User",
            "title.mod",
            "7fff12345678",
            "person@",
            "host.test",
            "password=secret",
        ] {
            assert!(!clean.contains(secret), "{clean}");
        }
        assert!(clean.contains("0x10001234"));
        assert!(!redact(
            "load failed /data/user/0/org.quoin.mobile/files/My Private Game/test.mod"
        )
        .contains("My Private Game"));
    }
    #[test]
    fn repeats_are_counted_and_storage_is_bounded() {
        let l = log();
        l.record("warn", "test", "same");
        l.record("warn", "test", "same");
        assert_eq!(l.len(), 1);
        assert_eq!(l.entries()[0]["count"], 2);
        for i in 0..2000 {
            l.record("info", "test", format!("{i} {}", "x".repeat(4096)));
        }
        let s = l.0.state.lock().unwrap();
        assert!(s.bytes <= MAX_BYTES);
        assert!(s.rows.len() <= MAX_ROWS);
    }
    #[test]
    fn oversized_core_lines_are_truncated_and_following_error_is_kept() {
        let l = log();
        let text = format!(
            "{}\nguest fault: instruction fetch from 0x00000000 at 0x10001234 (ARM)\n",
            "x".repeat(200_000)
        );
        read_stream(std::io::Cursor::new(text), l.clone());
        assert_eq!(l.len(), 2);
        assert!(l.entries()[0]["message"].as_str().unwrap().len() < MAX_LINE + 32);
        assert!(l.text().contains("0x10001234"));
        let _ = std::fs::remove_file(&l.0.path);
    }
    #[test]
    fn enabling_privacy_discards_raw_history_and_previous_run_is_filtered() {
        let l = log();
        l.set_privacy(false);
        l.record("error", "test", "failed C:\\Users\\Secret\\game.mod");
        l.persist();
        let loaded = Log::new(l.0.path.clone(), true);
        assert!(!loaded.previous().unwrap().to_string().contains("Secret"));
        l.set_privacy(true);
        assert_eq!(l.len(), 0);
        assert!(l.previous().is_none());
        let _ = std::fs::remove_file(&l.0.path);
    }
}
