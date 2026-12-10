#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use litebridge::app::bridge::{self, Shared};
use litebridge::app::window::SettingsWindow;
use litebridge::platform;
use std::sync::{Arc, Mutex};

fn main() {
    if !platform::claim_single_instance() {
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
            .with_inner_size([
                520.0,
                if std::env::var_os("LITEBRIDGE_SCREENSHOT").is_some() {
                    1500.0
                } else {
                    760.0
                },
            ])
            .with_min_inner_size([420.0, 400.0])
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
