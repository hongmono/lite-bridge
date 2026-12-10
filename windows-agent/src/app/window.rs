//! The settings window. Closing it hides it; the tray icon keeps the app running.

use super::bridge::{Action, Model, Msg, RecordTarget, Shared};
use super::tray::Tray;
use crate::core::keys::{PhoneAction, key_name};
use crate::core::updates::AppVersion;
use crate::net::hub::HubState;
use eframe::egui::{self, Color32, RichText};
use std::sync::Arc;
use tokio::sync::mpsc::UnboundedSender;

pub struct SettingsWindow {
    shared: Arc<Shared>,
    tx: UnboundedSender<Msg>,
    tray: Option<Tray>,
    address: String,
    name: String,
    rename: Option<String>,
    show: Arc<dyn Fn() + Send + Sync>,
    /// LITEBRIDGE_SCREENSHOT=<png path>: shows the window as the tray does, closes it, shows it
    /// again, saves it as a PNG and quits. Checks the window's life cycle on any machine.
    screenshot: Option<(String, std::time::Instant, u8)>,
}

impl SettingsWindow {
    pub fn new(
        cc: &eframe::CreationContext<'_>,
        shared: Arc<Shared>,
        tx: UnboundedSender<Msg>,
    ) -> SettingsWindow {
        install_korean_font(&cc.egui_ctx);
        let ctx = cc.egui_ctx.clone();
        *shared.repaint.lock().unwrap() = Some(Box::new({
            let ctx = ctx.clone();
            move || ctx.request_repaint()
        }));
        let show: Arc<dyn Fn() + Send + Sync> = Arc::new(move || {
            ctx.send_viewport_cmd(egui::ViewportCommand::Visible(true));
            ctx.send_viewport_cmd(egui::ViewportCommand::Minimized(false));
            ctx.send_viewport_cmd(egui::ViewportCommand::Focus);
            ctx.request_repaint();
        });
        let tray = Tray::new(tx.clone(), {
            let show = show.clone();
            move || show()
        });
        if tray.is_none() {
            log::error!("no tray icon; closing the window will minimize it instead");
            show();
        }
        let m = shared.snapshot();
        SettingsWindow {
            address: m.prefs.last_address.clone(),
            name: m.default_name.clone(),
            shared,
            tx,
            tray,
            show,
            rename: None,
            screenshot: std::env::var("LITEBRIDGE_SCREENSHOT")
                .ok()
                .map(|path| (path, std::time::Instant::now(), 0)),
        }
    }

    fn send(&self, action: Action) {
        let _ = self.tx.send(Msg::Ui(action));
    }
}

/// egui's bundled fonts have no Hangul; borrow the system's Korean font.
fn install_korean_font(ctx: &egui::Context) {
    let candidates: &[(&str, u32)] = &[
        ("C:\\Windows\\Fonts\\malgun.ttf", 0),
        ("/System/Library/Fonts/AppleSDGothicNeo.ttc", 0),
        ("/usr/share/fonts/truetype/nanum/NanumGothic.ttf", 0),
    ];
    let Some((bytes, index)) = candidates
        .iter()
        .find_map(|(path, index)| std::fs::read(path).ok().map(|b| (b, *index)))
    else {
        return;
    };
    let mut fonts = egui::FontDefinitions::default();
    let mut data = egui::FontData::from_owned(bytes);
    data.index = index;
    fonts.font_data.insert("korean".into(), Arc::new(data));
    for family in [egui::FontFamily::Proportional, egui::FontFamily::Monospace] {
        fonts
            .families
            .entry(family)
            .or_default()
            .push("korean".into());
    }
    ctx.set_fonts(fonts);
}

impl eframe::App for SettingsWindow {
    fn logic(&mut self, ctx: &egui::Context, _frame: &mut eframe::Frame) {
        if ctx.input(|i| i.viewport().close_requested()) {
            ctx.send_viewport_cmd(egui::ViewportCommand::CancelClose);
            // Without a tray icon a hidden window could never come back.
            ctx.send_viewport_cmd(if self.tray.is_some() {
                egui::ViewportCommand::Visible(false)
            } else {
                egui::ViewportCommand::Minimized(true)
            });
            self.send(Action::CancelRecord);
            log::info!("settings window closed");
        }
        self.screenshot_script(ctx);
        let m = self.shared.snapshot();
        if let Some(tray) = &mut self.tray {
            tray.update(&m);
        }
    }

    fn ui(&mut self, ui: &mut egui::Ui, _frame: &mut eframe::Frame) {
        let m = self.shared.snapshot();
        egui::Frame::central_panel(ui.style()).show(ui, |ui| {
            egui::ScrollArea::vertical()
                .auto_shrink(false)
                .show(ui, |ui| {
                    ui.spacing_mut().item_spacing.y = 6.0;
                    self.hub_section(ui, &m);
                    if m.link.is_some() {
                        self.devices_section(ui, &m);
                        self.features_section(ui, &m);
                        self.control_section(ui, &m);
                        self.phone_shortcuts_section(ui, &m);
                    }
                    self.startup_section(ui, &m);
                    self.update_section(ui, &m);
                });
        });
    }
}

fn section(ui: &mut egui::Ui, title: &str, body: impl FnOnce(&mut egui::Ui)) {
    ui.add_space(10.0);
    ui.label(RichText::new(title).strong().size(15.0));
    egui::Frame::group(ui.style()).show(ui, |ui| {
        ui.set_width(ui.available_width());
        body(ui);
    });
}

fn muted(ui: &mut egui::Ui, text: impl Into<String>) {
    ui.label(RichText::new(text).small().weak());
}

fn problem(ui: &mut egui::Ui, text: impl Into<String>) {
    ui.label(RichText::new(text).color(Color32::from_rgb(0xd0, 0x45, 0x3a)));
}

impl SettingsWindow {
    fn screenshot_script(&mut self, ctx: &egui::Context) {
        let Some((path, started, step)) = &mut self.screenshot else {
            return;
        };
        ctx.request_repaint_after(std::time::Duration::from_millis(100));
        let elapsed = started.elapsed().as_millis();
        let visible = ctx
            .input(|i| i.viewport().inner_rect.is_some() && i.viewport().minimized != Some(true));
        match (*step, elapsed) {
            (0, 1000..) => {
                log::info!("script: show from tray");
                (self.show)();
                *step = 1;
            }
            (1, 2000..) => {
                log::info!("script: close");
                ctx.send_viewport_cmd(egui::ViewportCommand::Close);
                *step = 2;
            }
            (2, 3000..) => {
                log::info!("script: show again (visible before: {visible})");
                (self.show)();
                *step = 3;
            }
            (3, 4500..) => {
                *step = 4;
                let path = path.clone();
                ctx.request_screenshot(move |image| {
                    let rgba: Vec<u8> = image.pixels().iter().flat_map(|p| p.to_array()).collect();
                    let saved = image::RgbaImage::from_raw(
                        image.resolution()[0] as u32,
                        image.resolution()[1] as u32,
                        rgba,
                    )
                    .map(|i| i.save(&path));
                    log::info!("screenshot {path}: {saved:?}");
                    std::process::exit(0);
                });
            }
            _ => {}
        }
    }

    fn hub_section(&mut self, ui: &mut egui::Ui, m: &Model) {
        section(ui, "허브", |ui| {
            let Some(link) = &m.link else {
                ui.label("허브의 Tailscale 주소를 넣고 연결하세요. 포트를 생략하면 18420입니다.");
                egui::Grid::new("enroll").num_columns(2).show(ui, |ui| {
                    ui.label("허브 주소");
                    ui.add(
                        egui::TextEdit::singleline(&mut self.address)
                            .hint_text("100.x.y.z 또는 hub.tailnet.ts.net")
                            .desired_width(260.0),
                    );
                    ui.end_row();
                    ui.label("이 PC의 이름");
                    ui.add(egui::TextEdit::singleline(&mut self.name).desired_width(260.0));
                    ui.end_row();
                });
                ui.horizontal(|ui| {
                    let connect = ui.add_enabled(
                        !m.enrolling && !self.address.trim().is_empty(),
                        egui::Button::new("연결"),
                    );
                    if connect.clicked() {
                        self.send(Action::Enroll {
                            address: self.address.clone(),
                            name: self.name.clone(),
                        });
                    }
                    if m.enrolling {
                        ui.spinner();
                    }
                });
                if let Some(error) = &m.enroll_error {
                    problem(ui, error);
                }
                return;
            };
            let (dot, color) = match m.state {
                HubState::Connected { .. } => ("●", Color32::from_rgb(0x34, 0xa8, 0x53)),
                HubState::Stopped(_) => ("●", Color32::from_rgb(0xd0, 0x45, 0x3a)),
                _ => ("●", Color32::from_rgb(0xe0, 0xa0, 0x20)),
            };
            ui.horizontal(|ui| {
                ui.label(RichText::new(dot).color(color));
                ui.label(m.status_text());
            });
            egui::Grid::new("hub").num_columns(2).show(ui, |ui| {
                ui.label("주소");
                ui.label(link.address.display());
                ui.end_row();
                ui.label("이 PC의 이름");
                let current = m
                    .this_device()
                    .map(|d| d.label.clone())
                    .unwrap_or_else(|| link.device_id.clone());
                ui.horizontal(|ui| match &mut self.rename {
                    Some(text) => {
                        let field = ui.add(egui::TextEdit::singleline(text).desired_width(180.0));
                        let save = ui.button("저장").clicked()
                            || (field.lost_focus()
                                && ui.input(|i| i.key_pressed(egui::Key::Enter)));
                        if save {
                            let label = text.clone();
                            self.rename = None;
                            self.send(Action::Rename(label));
                        } else if ui.button("취소").clicked() {
                            self.rename = None;
                        }
                    }
                    None => {
                        ui.label(&current);
                        if ui
                            .add_enabled(
                                matches!(m.state, HubState::Connected { .. }),
                                egui::Button::new("이름 바꾸기"),
                            )
                            .clicked()
                        {
                            self.rename = Some(current.clone());
                        }
                    }
                });
                ui.end_row();
                ui.label("인증서 지문");
                let short: Vec<String> = link
                    .fingerprint
                    .as_bytes()
                    .chunks(4)
                    .take(4)
                    .map(|c| String::from_utf8_lossy(c).into_owned())
                    .collect();
                ui.label(RichText::new(short.join(" ")).monospace())
                    .on_hover_text(&link.fingerprint);
                ui.end_row();
            });
            muted(
                ui,
                "지문이 허브 로그의 certificate fingerprint 앞부분과 같은지 한 번 확인하세요.",
            );
            ui.horizontal(|ui| {
                if matches!(m.state, HubState::Waiting { .. })
                    && ui.button("지금 다시 연결").clicked()
                {
                    self.send(Action::Reconnect);
                }
                if ui
                    .button("연결 해제")
                    .on_hover_text("허브에서 이 PC를 지우고 토큰을 잊습니다")
                    .clicked()
                {
                    self.address = link.address.display();
                    self.send(Action::Forget);
                }
                if let HubState::Stopped(_) = m.state
                    && ui.button("다시 등록").clicked()
                {
                    self.address = link.address.display();
                    self.send(Action::Forget);
                }
            });
        });
    }

    fn devices_section(&mut self, ui: &mut egui::Ui, m: &Model) {
        section(ui, "허브에 등록된 기기", |ui| {
            let others = m.other_devices();
            if others.is_empty() {
                muted(
                    ui,
                    if m.devices.is_empty() {
                        "허브에 연결되면 기기 목록이 보입니다."
                    } else {
                        "아직 다른 기기가 없습니다. 휴대폰 앱에서 같은 허브 주소로 연결하세요."
                    },
                );
            }
            for device in others {
                ui.horizontal(|ui| {
                    let color = if device.online {
                        Color32::from_rgb(0x34, 0xa8, 0x53)
                    } else {
                        Color32::GRAY
                    };
                    ui.label(RichText::new("●").color(color));
                    let kind = match device.platform.as_str() {
                        "android" => "휴대폰",
                        "windows" => "PC",
                        _ => "Mac",
                    };
                    ui.label(format!("{} · {kind}", device.label));
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        if ui
                            .small_button("삭제")
                            .on_hover_text("허브에서 이 기기를 지웁니다. 바로 연결이 끊깁니다")
                            .clicked()
                        {
                            self.send(Action::Remove(device.id.clone()));
                        }
                    });
                });
            }
        });
    }

    fn features_section(&mut self, ui: &mut egui::Ui, m: &Model) {
        section(ui, "기능", |ui| {
            let mut features = m.prefs.features;
            ui.checkbox(&mut features.text, "텍스트 공유");
            ui.checkbox(&mut features.files, "이미지·파일 공유");
            ui.checkbox(&mut features.otp, "휴대폰 인증번호 받기");
            ui.checkbox(&mut features.notifications, "받았을 때 알림 보기");
            if features != m.prefs.features {
                self.send(Action::SetFeatures(features));
            }
            muted(
                ui,
                "끄면 보내기와 받기를 둘 다 멈춥니다. 받은 파일은 다운로드\\LiteBridge에 저장됩니다.",
            );
            if ui.button("받은 파일 폴더 열기").clicked() {
                self.send(Action::OpenDownloads);
            }
        });
    }

    fn record_button(
        &mut self,
        ui: &mut egui::Ui,
        m: &Model,
        target: RecordTarget,
        current: String,
    ) {
        if m.recording == Some(target) {
            ui.label(RichText::new("쓸 키를 누르세요 (Esc 취소)").italics());
            if ui.small_button("취소").clicked() {
                self.send(Action::CancelRecord);
            }
        } else {
            ui.label(RichText::new(current).monospace());
            if ui.small_button("변경").clicked() {
                self.send(Action::Record(target));
            }
        }
    }

    fn control_section(&mut self, ui: &mut egui::Ui, m: &Model) {
        section(ui, "휴대폰 조작", |ui| {
            let phones = m.phones();
            egui::Grid::new("control").num_columns(2).show(ui, |ui| {
                ui.label("조작할 휴대폰");
                let selected = match &m.prefs.control_target {
                    Some(id) => phones
                        .iter()
                        .find(|p| &p.id == id)
                        .map(|p| p.label.clone())
                        .unwrap_or_else(|| id.clone()),
                    None => "자동 (먼저 연결된 휴대폰)".into(),
                };
                egui::ComboBox::from_id_salt("target")
                    .selected_text(selected)
                    .show_ui(ui, |ui| {
                        if ui
                            .selectable_label(
                                m.prefs.control_target.is_none(),
                                "자동 (먼저 연결된 휴대폰)",
                            )
                            .clicked()
                        {
                            self.send(Action::SetPreferredTarget(None));
                        }
                        for phone in &phones {
                            let label = if phone.online {
                                phone.label.clone()
                            } else {
                                format!("{} (오프라인)", phone.label)
                            };
                            if ui
                                .selectable_label(
                                    m.prefs.control_target.as_ref() == Some(&phone.id),
                                    label,
                                )
                                .clicked()
                            {
                                self.send(Action::SetPreferredTarget(Some(phone.id.clone())));
                            }
                        }
                    });
                ui.end_row();
                ui.label("조작 전환 단축키");
                ui.horizontal(|ui| {
                    self.record_button(
                        ui,
                        m,
                        RecordTarget::Toggle,
                        m.prefs.toggle_shortcut.display(),
                    )
                });
                ui.end_row();
                ui.label("한영 전환 키");
                ui.horizontal(|ui| {
                    self.record_button(
                        ui,
                        m,
                        RecordTarget::Language,
                        key_name(m.prefs.language_key),
                    )
                });
                ui.end_row();
            });
            if let Some(error) = m.hotkey_error.as_ref().or(m.shortcut_error.as_ref()) {
                problem(ui, error);
            }
            muted(
                ui,
                "조작 중에는 Ctrl·Alt·Shift가 휴대폰에서도 같은 뜻이고, Windows 키는 휴대폰의 Meta입니다. 한/영 키와 Win+Space는 휴대폰 키보드의 한영 전환이 됩니다. 마우스 왼쪽·오른쪽 버튼을 함께 눌러도 PC로 돌아옵니다.",
            );
            let mut udp = m.prefs.udp_input;
            if ui.checkbox(&mut udp, "마우스 이동을 UDP로 보내기").on_hover_text("모바일 망에서 늦은 패킷이 뒤 패킷을 붙잡지 않게 합니다. 허브의 UDP가 막혀 있으면 자동으로 WebSocket을 씁니다").changed() {
                self.send(Action::SetUdp(udp));
            }
            ui.horizontal(|ui| match &m.controlling {
                Some(phone) => {
                    if ui.button(format!("{} 조작 끝내기", phone.label)).clicked() {
                        self.send(Action::ToggleControl);
                    }
                }
                None => {
                    let target = m.control_target();
                    let label = target
                        .as_ref()
                        .map(|t| format!("{} 조작하기", t.label))
                        .unwrap_or_else(|| "조작할 휴대폰이 연결되어 있지 않음".into());
                    if ui
                        .add_enabled(target.is_some(), egui::Button::new(label))
                        .clicked()
                    {
                        self.send(Action::ToggleControl);
                    }
                }
            });
            if let Some(error) = &m.control_error {
                problem(ui, error);
            }
            if let Some(latency) = m.latency_summary() {
                muted(ui, latency);
            }
        });
    }

    fn phone_shortcuts_section(&mut self, ui: &mut egui::Ui, m: &Model) {
        section(ui, "휴대폰 단축키", |ui| {
            muted(
                ui,
                "조작하는 동안에만 쓰이고, 그 키는 휴대폰에 보내지 않습니다.",
            );
            egui::Grid::new("phone-shortcuts")
                .num_columns(2)
                .striped(true)
                .show(ui, |ui| {
                    for action in PhoneAction::ALL {
                        ui.label(action.title());
                        ui.horizontal(|ui| {
                            let current = m
                                .prefs
                                .phone_shortcuts
                                .get(&action)
                                .map(|s| s.display())
                                .unwrap_or_else(|| "없음".into());
                            self.record_button(ui, m, RecordTarget::Phone(action), current);
                            if m.prefs.phone_shortcuts.contains_key(&action)
                                && m.recording != Some(RecordTarget::Phone(action))
                                && ui.small_button("지우기").clicked()
                            {
                                self.send(Action::Unbind(action));
                            }
                        });
                        ui.end_row();
                    }
                });
        });
    }

    fn startup_section(&mut self, ui: &mut egui::Ui, m: &Model) {
        section(ui, "시작", |ui| {
            let mut autostart = m.autostart;
            if ui
                .checkbox(&mut autostart, "Windows에 로그인할 때 자동 실행")
                .changed()
            {
                self.send(Action::SetAutostart(autostart));
            }
            muted(
                ui,
                "창을 닫아도 알림 영역 아이콘으로 계속 동작합니다. 끝내려면 아이콘 메뉴의 LiteBridge 종료를 누르세요.",
            );
        });
    }

    fn update_section(&mut self, ui: &mut egui::Ui, m: &Model) {
        section(ui, "업데이트", |ui| {
            ui.label(format!("현재 버전 {}", AppVersion::current()));
            let mut auto = m.prefs.auto_update;
            if ui.checkbox(&mut auto, "12시간마다 새 버전 확인").changed() {
                self.send(Action::SetAutoUpdate(auto));
            }
            ui.horizontal(|ui| {
                if ui.button("지금 확인").clicked() {
                    self.send(Action::CheckUpdate);
                }
                if m.update.is_some() && ui.button("릴리스 페이지 열기").clicked() {
                    self.send(Action::OpenUpdatePage);
                }
            });
            if !m.update_status.is_empty() {
                muted(ui, &m.update_status);
            }
            if let Some(summary) = m.update.as_ref().and_then(|u| u.summary.as_ref()) {
                muted(ui, summary);
            }
        });
    }
}
