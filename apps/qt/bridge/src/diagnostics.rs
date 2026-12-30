use quoin::runtime::Runtime;
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

pub(super) fn save(rt: &Runtime, reason: &str, error: Option<&str>) -> Result<PathBuf, String> {
    let dir = match std::env::var_os("QUOIN_DEBUG_TRACE_DIR") {
        Some(path) => PathBuf::from(path),
        None => std::env::current_exe()
            .map_err(|error| error.to_string())?
            .parent()
            .ok_or("the executable has no parent directory")?
            .join("debug-traces"),
    };
    save_to(&dir, rt, reason, error)
}

fn save_to(dir: &Path, rt: &Runtime, reason: &str, error: Option<&str>) -> Result<PathBuf, String> {
    static SEQUENCE: AtomicU64 = AtomicU64::new(0);
    let report = rt
        .debug_report()
        .ok_or("debug diagnostics are unavailable")?;
    fs::create_dir_all(dir).map_err(|error| error.to_string())?;
    let stamp = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_err(|error| error.to_string())?
        .as_millis();
    let stem = format!(
        "quoin-debug-{stamp}-{}-{}",
        std::process::id(),
        SEQUENCE.fetch_add(1, Ordering::Relaxed)
    );
    let log = dir.join(format!("{stem}.log"));
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&log)
        .map_err(|error| error.to_string())?;
    // An error may already contain the report. Keep its original first line just once.
    writeln!(
        file,
        "session_end={reason}\nerror={}\n\n{report}",
        error.and_then(|text| text.lines().next()).unwrap_or("none")
    )
    .map_err(|error| error.to_string())?;
    let mem = &rt.cpu.mem;
    let base = mem.heap_floor();
    let len = mem.heap_high().saturating_sub(base).min(16 * 1024 * 1024);
    if let Ok(bytes) = mem.read_bytes(base, len as usize) {
        fs::write(dir.join(format!("{stem}.heap.bin")), &bytes)
            .map_err(|error| error.to_string())?;
        writeln!(file, "heap_dump base={base:#010x} bytes={}", bytes.len())
            .map_err(|error| error.to_string())?;
    }
    if let Some((base, bytes)) = rt.debug_heap_corruption_dump() {
        fs::write(dir.join(format!("{stem}.first-corruption.heap.bin")), bytes)
            .map_err(|error| error.to_string())?;
        writeln!(
            file,
            "first_corruption_heap_dump base={base:#010x} bytes={}",
            bytes.len()
        )
        .map_err(|error| error.to_string())?;
    }
    let mut screen = quoin::screen::Screen::new();
    rt.capture(&mut screen).map_err(|error| error.to_string())?;
    let (width, height) = screen.size();
    if width > 0 && height > 0 {
        let image = OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(dir.join(format!("{stem}.png")))
            .map_err(|error| error.to_string())?;
        let mut encoder = png::Encoder::new(image, width, height);
        encoder.set_color(png::ColorType::Rgb);
        encoder.set_depth(png::BitDepth::Eight);
        encoder
            .write_header()
            .map_err(|error| error.to_string())?
            .write_image_data(screen.pixels())
            .map_err(|error| error.to_string())?;
    }
    Ok(log)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn stopping_a_debug_session_saves_distinct_reports_and_core_frames() {
        let dir = std::env::temp_dir().join(format!(
            "quoin-debug-test-{}-{}",
            std::process::id(),
            SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        let rt = Runtime::new();
        let first = save_to(
            &dir,
            &rt,
            "Cancelled",
            Some("original error\nold diagnostics"),
        )
        .unwrap();
        let second = save_to(&dir, &rt, "Finished", None).unwrap();
        assert_ne!(first, second);
        let text = fs::read_to_string(&first).unwrap();
        assert!(text.starts_with("session_end=Cancelled\nerror=original error\n"));
        assert!(text.contains("QuoinHLE debug diagnostics v1"));
        assert!(!text.contains("old diagnostics"));
        assert!(text.contains("heap_dump base="));
        assert!(!fs::read(first.with_extension("heap.bin"))
            .unwrap()
            .is_empty());
        assert!(fs::read(first.with_extension("png"))
            .unwrap()
            .starts_with(b"\x89PNG\r\n\x1a\n"));
        fs::remove_dir_all(dir).unwrap();
    }
}
