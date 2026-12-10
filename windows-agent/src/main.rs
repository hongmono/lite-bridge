#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use litebridge::app::bridge::{self, Shared};
use litebridge::app::window::SettingsWindow;
use litebridge::platform;
use std::sync::{Arc, Mutex};

fn main() {
    let uninstalling = std::env::args().any(|a| a == "--uninstall");
    if !platform::claim_single_instance() {
        if uninstalling {
            platform::fatal(
                "LiteBridge가 실행 중입니다. 알림 영역 아이콘 메뉴에서 LiteBridge 종료를 누른 뒤 다시 실행하세요.",
            );
        }
        return;
    }
    if uninstalling {
        uninstall();
        return;
    }
    litebridge::app::logging::init();
    let _ = litebridge::net::tls::provider().install_default();
    let runtime = tokio::runtime::Runtime::new().expect("tokio runtime");
    let _guard = runtime.enter();

    let shared = Arc::new(Shared {
        model: Mutex::new(bridge::initial_model()),
        repaint: Mutex::new(None),
    });
    let tx = bridge::start(shared.clone());
    // Started at login: stay in the tray unless there is no hub yet.
    let visible =
        !std::env::args().any(|a| a == "--background") || shared.snapshot().link.is_none();

    let options = eframe::NativeOptions {
        viewport: eframe::egui::ViewportBuilder::default()
            .with_title("LiteBridge 설정")
            .with_inner_size([860.0, 600.0])
            .with_min_inner_size([760.0, 460.0])
            .with_decorations(false)
            .with_resizable(false)
            .with_visible(visible),
        ..Default::default()
    };
    let result = eframe::run_native(
        "LiteBridge",
        options,
        Box::new(move |cc| Ok(Box::new(SettingsWindow::new(cc, shared, tx)))),
    );
    if let Err(e) = result {
        log::error!("window failed: {e}");
        platform::fatal(&format!(
            "LiteBridge 창을 열지 못했습니다.\n{e}\n\n로그: {}",
            litebridge::app::logging::path().display()
        ));
    }
}

/// `LiteBridge.exe --uninstall`: removes the start-at-login entry and `%APPDATA%\LiteBridge`
/// (settings, sealed hub link, log, cache). The exe itself is deleted by the user.
fn uninstall() {
    let dir = litebridge::app::prefs::data_dir();
    let mut problems = Vec::new();
    if platform::autostart_enabled()
        && let Err(e) = platform::set_autostart(false)
    {
        problems.push(format!("로그인 시 자동 실행 항목: {e}"));
    }
    if dir.exists()
        && let Err(e) = std::fs::remove_dir_all(&dir)
    {
        problems.push(format!("{}: {e}", dir.display()));
    }
    if problems.is_empty() {
        platform::notice(&format!(
            "자동 실행 항목과 {}를 지웠습니다.\n이제 LiteBridge 실행 파일을 지우면 제거가 끝납니다.\n허브의 기기 목록에서 이 PC를 삭제하는 것도 잊지 마세요.",
            dir.display()
        ));
    } else {
        platform::fatal(&format!(
            "일부를 지우지 못했습니다.\n{}",
            problems.join("\n")
        ));
    }
}
