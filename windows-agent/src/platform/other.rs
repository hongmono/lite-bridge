use super::{InputCommand, InputEvent};
use tokio::sync::mpsc::UnboundedSender;

/// No input capture off Windows: control reports that the hooks could not start.
pub struct Input {
    events: UnboundedSender<InputEvent>,
}

impl Input {
    pub fn start(events: UnboundedSender<InputEvent>) -> Input {
        Input { events }
    }

    pub fn send(&self, command: InputCommand) {
        let event = match command {
            InputCommand::BeginCapture(_) => InputEvent::CaptureStarted(false),
            InputCommand::SetHotkey(_) => {
                InputEvent::HotkeyRegistered(Err("Windows에서만 동작합니다".into()))
            }
            InputCommand::Record { .. } => InputEvent::Recorded(None),
            InputCommand::EndCapture | InputCommand::CancelRecord => return,
        };
        let _ = self.events.send(event);
    }
}

pub fn seal(data: &[u8]) -> Option<Vec<u8>> {
    Some(data.to_vec())
}

pub fn unseal(data: &[u8]) -> Option<Vec<u8>> {
    Some(data.to_vec())
}

pub fn autostart_enabled() -> bool {
    false
}

pub fn set_autostart(_on: bool) -> Result<(), String> {
    Err("Windows에서만 동작합니다".into())
}

pub fn clipboard_sequence() -> Option<u32> {
    None
}

pub fn clipboard_is_private() -> bool {
    false
}

pub fn open(target: &str) {
    let _ = std::process::Command::new("open").arg(target).spawn();
}

pub fn claim_single_instance() -> bool {
    true
}
