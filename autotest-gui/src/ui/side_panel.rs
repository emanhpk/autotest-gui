//! Left panel: device, options ("Advanced" included), run / stop, progress and result.

use eframe::egui::{self, RichText};

use super::style::bold;
use super::widgets::{device_label, row_height, row_label, section_break, text_field};
use crate::config::{ADVANCED_EDITABLE, APPS, TC_FILE_EDITABLE};
use crate::i18n::{tr, trf};
use crate::model::{Model, RootMode, Status};
use crate::msg::Msg;
use crate::runner;

pub fn show(m: &Model, ui: &mut egui::Ui, out: &mut Vec<Msg>) {
    // roomy panel: more air between rows and between sections
    ui.spacing_mut().item_spacing = egui::vec2(10.0, 10.0);
    ui.add_space(4.0);
    device(m, ui, out);
    section_break(ui);
    options(m, ui, out);
    section_break(ui);
    run(m, ui, out);
}

fn device(m: &Model, ui: &mut egui::Ui, out: &mut Vec<Msg>) {
    let running = m.running();
    let devices = &m.devices;
    ui.label(bold(tr("Thiết bị", "Device")));
    ui.horizontal(|ui| {
        let selected_text = devices.selected().map(device_label).unwrap_or_else(|| {
            if devices.list.is_empty() { tr("(không có thiết bị)", "(no device)").into() } else { tr("(chọn thiết bị)", "(pick a device)").into() }
        });
        ui.add_enabled_ui(!running, |ui| {
            egui::ComboBox::from_id_salt("device").width(230.0).selected_text(selected_text).show_ui(ui, |ui| {
                for d in &devices.list {
                    if ui.selectable_label(d.serial == devices.serial, device_label(d)).clicked() {
                        out.push(Msg::SelectDevice(d.serial.clone()));
                    }
                }
            });
        });
        if ui
            .add_enabled(!running && !devices.refreshing, egui::Button::new(tr("Tải lại", "Reload")))
            .on_hover_text(tr("Tải lại danh sách thiết bị adb", "Reload the list of adb devices"))
            .clicked()
        {
            out.push(Msg::RefreshDevices);
        }
    });
    if let Some(e) = &devices.error {
        ui.label(RichText::new(e).color(Status::Fail.color()));
    }
    if let Some(d) = devices.selected() {
        match d.state.as_str() {
            "device" => {}
            "unauthorized" => {
                ui.label(
                    RichText::new(tr(
                        "Thiết bị chưa cho phép: bấm 'Allow USB debugging' trên màn hình thiết bị rồi tải lại",
                        "Device not authorized: tap 'Allow USB debugging' on the device screen, then reload",
                    ))
                    .color(Status::Blocked.color()),
                );
            }
            "no permissions" => {
                ui.label(
                    RichText::new(tr(
                        "Linux chưa có quyền USB: cần udev rule (bấm 'Kiểm tra môi trường' để xem hướng dẫn)",
                        "No USB access on Linux: a udev rule is needed (click 'Check environment' for instructions)",
                    ))
                    .color(Status::Blocked.color()),
                );
            }
            s => {
                ui.label(RichText::new(trf!("Trạng thái: {s}", "State: {s}")).color(Status::Blocked.color()));
            }
        }
    }
    match (&devices.product, devices.reading_product) {
        (_, true) => {
            ui.label(RichText::new(tr("Đang đọc thông tin thiết bị...", "Reading device info...")).small());
        }
        (Some(p), _) => {
            let fam = match runner::family_of(p) {
                Some("W") => tr("Connect Wide → bộ TC_W", "Connect Wide → TC_W set"),
                Some(_) => tr("Connect Standard/Lite → bộ TC_SL", "Connect Standard/Lite → TC_SL set"),
                None => tr("không phải Connect W/S/L", "not a Connect W/S/L"),
            };
            ui.label(RichText::new(format!("{p}: {fam}")).small());
        }
        _ => {}
    }
}

fn options(m: &Model, ui: &mut egui::Ui, out: &mut Vec<Msg>) {
    let o = &m.options;
    ui.label(bold(tr("Tùy chọn", "Options")));
    ui.add_enabled_ui(!m.running(), |ui| {
        egui::Grid::new("options").num_columns(2).spacing([12.0, 12.0]).show(ui, |ui| {
            ui.spacing_mut().interact_size.y = row_height(ui);
            row_label(ui, "Video");
            let mut video = o.video;
            egui::ComboBox::from_id_salt("video")
                .selected_text(match video {
                    "all" => tr("giữ tất cả", "keep all"),
                    "none" => tr("không quay", "don't record"),
                    _ => tr("chỉ TC lỗi", "failed TCs only"),
                })
                .show_ui(ui, |ui| {
                    ui.selectable_value(&mut video, "fail", tr("chỉ TC lỗi", "failed TCs only"));
                    ui.selectable_value(&mut video, "all", tr("giữ tất cả", "keep all"));
                    ui.selectable_value(&mut video, "none", tr("không quay", "don't record"));
                });
            if video != o.video {
                out.push(Msg::SetVideo(video));
            }
            ui.end_row();
            row_label(ui, "adb root");
            let mut root = o.root_mode;
            egui::ComboBox::from_id_salt("root")
                .selected_text(match root {
                    RootMode::Auto => tr("tự động khi cần", "automatic when needed"),
                    RootMode::Always => tr("luôn bật", "always on"),
                    RootMode::Never => tr("không dùng", "never"),
                })
                .show_ui(ui, |ui| {
                    ui.selectable_value(&mut root, RootMode::Auto, tr("tự động khi cần", "automatic when needed"));
                    ui.selectable_value(&mut root, RootMode::Always, tr("luôn bật", "always on"));
                    ui.selectable_value(&mut root, RootMode::Never, tr("không dùng", "never"));
                });
            if root != o.root_mode {
                out.push(Msg::SetRootMode(root));
            }
            ui.end_row();
        });
        ui.label(tr("Thư mục lưu kết quả", "Result folder"));
        ui.horizontal(|ui| {
            let mut dir = o.out_dir.clone();
            if ui.add(text_field(ui, &mut dir).desired_width(220.0)).changed() {
                out.push(Msg::SetOutDir(dir));
            }
            if ui.button(tr("Chọn...", "Browse...")).clicked() {
                if let Some(d) = rfd::FileDialog::new().set_directory(&o.out_dir).pick_folder() {
                    out.push(Msg::SetOutDir(d.to_string_lossy().into_owned()));
                }
            }
        });
        // AUTOTEST_SELFTEST=advanced: open, for the screenshot self-check
        let open = std::env::var("AUTOTEST_SELFTEST").is_ok_and(|v| v == "advanced");
        egui::CollapsingHeader::new(tr("Nâng cao", "Advanced")).id_salt("advanced").default_open(open).show(ui, |ui| advanced(m, ui, out));
    });
}

fn advanced(m: &Model, ui: &mut egui::Ui, out: &mut Vec<Msg>) {
    let o = &m.options;
    // test case file: not part of the locked app overrides below
    ui.label(tr("File test case (YAML)", "Test case file (YAML)")).on_hover_text(tr(
        "Danh sách TC và các bước lấy từ file này (--tc-file). Để trống: auto-test.yaml mặc định.",
        "Test cases and their steps come from this file (--tc-file). Empty: the default auto-test.yaml.",
    ));
    ui.horizontal(|ui| {
        let hint = tr("auto-test.yaml (mặc định)", "auto-test.yaml (default)");
        let locked = tr("Tạm thời khóa: dùng auto-test.yaml mặc định", "Locked for now: the default auto-test.yaml is used");
        let mut path = o.tc_file.clone();
        let field = ui.add_enabled(TC_FILE_EDITABLE, text_field(ui, &mut path).hint_text(hint).desired_width(205.0)).on_disabled_hover_text(locked);
        if field.changed() {
            out.push(Msg::EditTcFile(path.clone()));
        }
        if field.lost_focus() {
            out.push(Msg::ApplyTcFile(path));
        }
        if ui
            .add_enabled(TC_FILE_EDITABLE, egui::Button::new("..."))
            .on_hover_text(tr("Chọn file test case", "Pick the test case file"))
            .on_disabled_hover_text(locked)
            .clicked()
        {
            if let Some(f) = rfd::FileDialog::new().add_filter("YAML", &["yaml", "yml"]).pick_file() {
                out.push(Msg::ApplyTcFile(f.to_string_lossy().into_owned()));
            }
        }
        if !o.tc_file.trim().is_empty() && ui.button(tr("Mặc định", "Default")).on_hover_text(tr("Dùng lại auto-test.yaml mặc định", "Back to the default auto-test.yaml")).clicked() {
            out.push(Msg::ApplyTcFile(String::new()));
        }
    });
    match &o.tc_file_error {
        Some(e) => {
            ui.label(RichText::new(e).small().color(Status::Fail.color()));
        }
        None => {
            let (w, sl) = (m.tcs.iter().filter(|t| t.family == "W").count(), m.tcs.iter().filter(|t| t.family == "SL").count());
            ui.label(RichText::new(trf!("{w} TC_W + {sl} TC_SL", "{w} TC_W + {sl} TC_SL")).small());
        }
    }
    ui.add_space(8.0);
    let note = if ADVANCED_EDITABLE {
        tr("App: để trống thì ứng dụng tự dò trên thiết bị.", "Apps: empty = the app finds it on the device.")
    } else {
        tr("App đang khóa: dùng app mặc định / tự dò trên thiết bị.", "Apps locked: default apps / found on the device.")
    };
    ui.label(RichText::new(note).small());
    ui.add_space(4.0);
    let family = m.device_family();
    ui.add_enabled_ui(ADVANCED_EDITABLE, |ui| {
        egui::Grid::new("advanced").num_columns(2).spacing([12.0, 12.0]).show(ui, |ui| {
            ui.spacing_mut().interact_size.y = row_height(ui);
            for (i, (app, value)) in APPS.iter().zip(&o.app_values).enumerate() {
                // apps of the other test family are not needed on this device
                if family.is_some_and(|f| app.family.is_some_and(|af| af != f)) {
                    continue;
                }
                row_label(ui, tr(app.label.0, app.label.1)).on_hover_text(trf!("{}\nDùng ở: {}", "{}\nUsed by: {}", app.flag, tr(app.used_by.0, app.used_by.1)));
                let mut v = value.clone();
                if ui.add(text_field(ui, &mut v).hint_text(app.default).desired_width(190.0)).on_hover_text(trf!("Mặc định: {}", "Default: {}", app.default)).changed() {
                    out.push(Msg::SetAppValue(i, v));
                }
                ui.end_row();
            }
            // the two test apps shipped as APKs: installed on the device when missing
            let apks: [(&str, &String, &str, fn(String) -> Msg); 2] = [
                (tr("HomeScreen Guide\n(Test Fullscreen)", "HomeScreen Guide\n(Test Fullscreen)"), &o.guide_apk, "TestFullscreen.apk", Msg::SetGuideApk),
                (tr("Map bên thứ 3\n(Fake Navi)", "3rd party map\n(Fake Navi)"), &o.map3p_apk, "FakeMap.apk", Msg::SetMap3pApk),
            ];
            for (label, apk, hint, set) in apks {
                row_label(ui, label);
                ui.horizontal(|ui| {
                    let mut v = apk.clone();
                    if ui.add(text_field(ui, &mut v).hint_text(hint).desired_width(145.0)).changed() {
                        out.push(set(v));
                    }
                    if ui.button("...").on_hover_text(tr("Chọn file APK", "Pick the APK file")).clicked() {
                        if let Some(f) = rfd::FileDialog::new().add_filter("APK", &["apk"]).pick_file() {
                            out.push(set(f.to_string_lossy().into_owned()));
                        }
                    }
                });
                ui.end_row();
            }
        });
    });
}

fn run(m: &Model, ui: &mut egui::Ui, out: &mut Vec<Msg>) {
    let running = m.running();
    let ready = m.ready();
    let device_ok = m.device_ok();
    let n_selected = m.selected_tcs().count();
    ui.horizontal(|ui| {
        if ui
            .add_enabled(ready && !running, egui::Button::new(tr("Kiểm tra môi trường", "Check environment")))
            .on_hover_text(tr("Chỉ kiểm tra máy tính + thiết bị, không thay đổi gì trên xe", "Only checks the computer + device, changes nothing on the vehicle"))
            .clicked()
        {
            out.push(Msg::Start { check_only: true });
        }
        let run = egui::Button::new(RichText::new(trf!("▶ Chạy {n_selected} TC", "▶ Run {n_selected} TC")).strong());
        let why_not = if m.options.tc_file_error.is_some() {
            tr("File test case không đọc được (xem mục Nâng cao)", "The test case file cannot be read (see Advanced)")
        } else if !ready {
            tr("Thiếu bash hoặc script", "bash or the script is missing")
        } else if !device_ok {
            tr("Chọn một thiết bị đang ở trạng thái 'device'", "Pick a device in the 'device' state")
        } else if n_selected == 0 {
            tr("Chọn ít nhất một test case", "Select at least one test case")
        } else {
            tr("Chạy các test case đã chọn", "Run the selected test cases")
        };
        if ui.add_enabled(ready && device_ok && n_selected > 0 && !running, run).on_hover_text(why_not).on_disabled_hover_text(why_not).clicked() {
            out.push(Msg::Start { check_only: false });
        }
    });
    if let Some(active) = &m.run.active {
        let stopping = active.stopping;
        ui.horizontal(|ui| {
            ui.spinner();
            ui.label(if stopping {
                tr("Đang dừng...", "Stopping...")
            } else if active.check_only {
                tr("Đang kiểm tra...", "Checking...")
            } else {
                tr("Đang chạy...", "Running...")
            });
        });
        ui.horizontal(|ui| {
            if ui
                .add_enabled(!stopping, egui::Button::new(tr("■ Dừng", "■ Stop")))
                .on_hover_text(tr("Dừng sau bước hiện tại, trả lại gear/safety mode/dev mode", "Stop after the current step, restore gear/safety mode/dev mode"))
                .clicked()
            {
                out.push(Msg::Stop);
            }
            if stopping
                && ui.button(tr("Buộc dừng", "Force stop")).on_hover_text(tr("Kết thúc ngay tiến trình (không trả lại trạng thái xe)", "Kill the process now (the vehicle state is not restored)")).clicked()
            {
                out.push(Msg::ForceStop);
            }
        });
    }

    // progress + result
    let total = m.tcs.iter().filter(|t| t.status != Status::Idle).count();
    let done = m.tcs.iter().filter(|t| !matches!(t.status, Status::Idle | Status::Pending | Status::Running)).count();
    if total > 0 {
        ui.add_space(6.0);
        ui.add(egui::ProgressBar::new(done as f32 / total as f32).text(format!("{done}/{total} TC")));
        ui.horizontal_wrapped(|ui| {
            for s in [Status::Pass, Status::Fail, Status::Blocked, Status::NotApplicable] {
                let n = m.tcs.iter().filter(|t| t.status == s).count();
                ui.label(RichText::new(format!("{} {n}", s.label())).color(s.color()));
            }
        });
    }
    if let Some((text, tone)) = &m.run.result {
        ui.add_space(6.0);
        ui.label(RichText::new(text).color(tone.color()).strong());
    }
    if let Some(dir) = &m.run.result_dir {
        ui.horizontal(|ui| {
            let report = dir.join("report.html");
            if ui.add_enabled(report.is_file(), egui::Button::new(tr("Mở report.html", "Open report.html"))).clicked() {
                out.push(Msg::OpenPath(report));
            }
            if ui.button(tr("Mở thư mục kết quả", "Open result folder")).clicked() {
                out.push(Msg::OpenPath(dir.clone()));
            }
        });
    }
}
