//! A release build has no console, so the log and any panic go to `litebridge.log` in the data folder.

use super::prefs::data_dir;
use std::fs::{File, OpenOptions};
use std::io::Write;
use std::sync::Mutex;

struct FileLog(Mutex<Option<File>>);

impl log::Log for FileLog {
    fn enabled(&self, metadata: &log::Metadata) -> bool {
        metadata.level() <= log::Level::Info && metadata.target().starts_with("litebridge")
    }

    fn log(&self, record: &log::Record) {
        if !self.enabled(record.metadata()) {
            return;
        }
        let line = format!(
            "{} {} {}\n",
            chrono::Local::now().format("%Y-%m-%d %H:%M:%S"),
            record.level(),
            record.args()
        );
        if cfg!(debug_assertions) {
            eprint!("{line}");
        }
        if let Some(file) = self.0.lock().unwrap().as_mut() {
            let _ = file.write_all(line.as_bytes());
        }
    }

    fn flush(&self) {}
}

pub fn path() -> std::path::PathBuf {
    data_dir().join("litebridge.log")
}

/// Starts a fresh log once the old one passes 1 MB.
pub fn init() {
    let path = path();
    let _ = std::fs::create_dir_all(data_dir());
    let fresh = std::fs::metadata(&path)
        .map(|m| m.len() > 1 << 20)
        .unwrap_or(true);
    let file = OpenOptions::new()
        .create(true)
        .append(!fresh)
        .write(true)
        .truncate(fresh)
        .open(&path)
        .ok();
    if log::set_boxed_logger(Box::new(FileLog(Mutex::new(file)))).is_ok() {
        log::set_max_level(log::LevelFilter::Info);
    }
    let default_hook = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        log::error!("panic: {info}");
        default_hook(info);
    }));
    log::info!("LiteBridge {} starting", env!("CARGO_PKG_VERSION"));
}
