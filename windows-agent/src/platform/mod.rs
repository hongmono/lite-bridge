//! The OS behind one small surface. `windows.rs` is the real thing; `other.rs` lets the app build
//! and run on a Mac for development, without input capture.

use crate::core::capture::{CaptureConfig, Emit};
use crate::core::keys::{Mods, Shortcut};

#[cfg(windows)]
mod windows;
#[cfg(windows)]
pub use self::windows::*;

#[cfg(not(windows))]
mod other;
#[cfg(not(windows))]
pub use self::other::*;

#[derive(Debug)]
pub enum InputEvent {
    Emit(Emit),
    /// The toggle shortcut was pressed outside of capture.
    Hotkey,
    /// Whether the hooks went in.
    CaptureStarted(bool),
    HotkeyRegistered(Result<(), String>),
    /// A key the user pressed for a setting; None when they cancelled with Esc.
    Recorded(Option<(u16, Mods)>),
}

pub enum InputCommand {
    SetHotkey(Shortcut),
    BeginCapture(CaptureConfig),
    EndCapture,
    /// Record the next key: `any_key` takes a lone modifier too, as the language key may be right Alt.
    Record {
        any_key: bool,
    },
    CancelRecord,
}
