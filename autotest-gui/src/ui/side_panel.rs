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
    ui.label(bold(tr("side_panel.device")));
    ui.horizontal(|ui| {
        let selected_text = devices.selected().map(device_label).unwrap_or_else(|| {
            if devices.list.is_empty() { tr("side_panel.no_device").into() } else { tr("side_panel.pick_device").into() }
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
            .add_enabled(!running && !devices.refreshing, egui::Button::new(tr("side_panel.reload")))
            .on_hover_text(tr("side_panel.reload_list_adb_devices"))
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
                    RichText::new(tr("side_panel.device_not_authorized_tap_allow"))
                    .color(Status::Blocked.color()),
                );
            }
            "no permissions" => {
                ui.label(
                    RichText::new(tr("side_panel.no_usb_access_linux_udev"))
                    .color(Status::Blocked.color()),
                );
            }
            s => {
                ui.label(RichText::new(trf!("side_panel.state", s = s)).color(Status::Blocked.color()));
            }
        }
    }
    match (&devices.product, devices.reading_product) {
        (_, true) => {
            ui.label(RichText::new(tr("side_panel.reading_device_info")).small());
        }
        (Some(p), _) => {
            let fam = match runner::family_of(p) {
                Some("W") => tr("side_panel.connect_wide_tc_w_set"),
                Some(_) => tr("side_panel.connect_standard_lite_tc_sl"),
                None => tr("side_panel.not_connect_w_l"),
            };
            ui.label(RichText::new(format!("{p}: {fam}")).small());
        }
        _ => {}
    }
}

fn options(m: &Model, ui: &mut egui::Ui, out: &mut Vec<Msg>) {
    let o = &m.options;
    ui.label(bold(tr("side_panel.options")));
    ui.add_enabled_ui(!m.running(), |ui| {
        egui::Grid::new("options").num_columns(2).spacing([12.0, 12.0]).show(ui, |ui| {
            ui.spacing_mut().interact_size.y = row_height(ui);
            row_label(ui, tr("side_panel.video"));
            let mut video = o.video;
            egui::ComboBox::from_id_salt("video")
                .selected_text(match video {
                    "all" => tr("side_panel.keep_all"),
                    "none" => tr("side_panel.don_t_record"),
                    _ => tr("side_panel.failed_tcs_only"),
                })
                .show_ui(ui, |ui| {
                    ui.selectable_value(&mut video, "fail", tr("side_panel.failed_tcs_only"));
                    ui.selectable_value(&mut video, "all", tr("side_panel.keep_all"));
                    ui.selectable_value(&mut video, "none", tr("side_panel.don_t_record"));
                });
            if video != o.video {
                out.push(Msg::SetVideo(video));
            }
            ui.end_row();
            row_label(ui, tr("side_panel.adb_root"));
            let mut root = o.root_mode;
            egui::ComboBox::from_id_salt("root")
                .selected_text(match root {
                    RootMode::Auto => tr("side_panel.automatic_when_needed"),
                    RootMode::Always => tr("side_panel.always"),
                    RootMode::Never => tr("side_panel.never"),
                })
                .show_ui(ui, |ui| {
                    ui.selectable_value(&mut root, RootMode::Auto, tr("side_panel.automatic_when_needed"));
                    ui.selectable_value(&mut root, RootMode::Always, tr("side_panel.always"));
                    ui.selectable_value(&mut root, RootMode::Never, tr("side_panel.never"));
                });
            if root != o.root_mode {
                out.push(Msg::SetRootMode(root));
            }
            ui.end_row();
        });
        ui.label(tr("side_panel.result_folder"));
        ui.horizontal(|ui| {
            let mut dir = o.out_dir.clone();
            if ui.add(text_field(ui, &mut dir).desired_width(220.0)).changed() {
                out.push(Msg::SetOutDir(dir));
            }
            if ui.button(tr("side_panel.browse")).clicked() {
                if let Some(d) = rfd::FileDialog::new().set_directory(&o.out_dir).pick_folder() {
                    out.push(Msg::SetOutDir(d.to_string_lossy().into_owned()));
                }
            }
        });
        // AUTOTEST_SELFTEST=advanced: open, for the screenshot self-check
        let open = std::env::var("AUTOTEST_SELFTEST").is_ok_and(|v| v == "advanced");
        egui::CollapsingHeader::new(tr("side_panel.advanced")).id_salt("advanced").default_open(open).show(ui, |ui| advanced(m, ui, out));
    });
}

fn advanced(m: &Model, ui: &mut egui::Ui, out: &mut Vec<Msg>) {
    let o = &m.options;
    // test case file: not part of the locked app overrides below
    ui.label(tr("side_panel.test_case_file_yaml")).on_hover_text(tr("side_panel.test_cases_their_steps_come"));
    ui.horizontal(|ui| {
        let hint = tr("side_panel.auto_test_yaml_default");
        let locked = tr("side_panel.locked_now_default_auto_test");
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
            .on_hover_text(tr("side_panel.pick_test_case_file"))
            .on_disabled_hover_text(locked)
            .clicked()
        {
            if let Some(f) = rfd::FileDialog::new().add_filter("YAML", &["yaml", "yml"]).pick_file() {
                out.push(Msg::ApplyTcFile(f.to_string_lossy().into_owned()));
            }
        }
        if !o.tc_file.trim().is_empty() && ui.button(tr("side_panel.default")).on_hover_text(tr("side_panel.back_default_auto_test_yaml")).clicked() {
            out.push(Msg::ApplyTcFile(String::new()));
        }
    });
    match &o.tc_file_error {
        Some(e) => {
            ui.label(RichText::new(e).small().color(Status::Fail.color()));
        }
        None => {
            let (w, sl) = (m.tcs.iter().filter(|t| t.family == "W").count(), m.tcs.iter().filter(|t| t.family == "SL").count());
            ui.label(RichText::new(trf!("side_panel.tc_w_tc_sl", w = w, sl = sl)).small());
        }
    }
    ui.add_space(8.0);
    let note = if ADVANCED_EDITABLE {
        tr("side_panel.apps_empty_app_finds_device")
    } else {
        tr("side_panel.apps_locked_default_apps_found")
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
                row_label(ui, tr(app.label)).on_hover_text(trf!("side_panel.used_by", flag = app.flag, tcs = tr(app.used_by)));
                let mut v = value.clone();
                if ui.add(text_field(ui, &mut v).hint_text(app.default).desired_width(190.0)).on_hover_text(trf!("side_panel.default_2", default = app.default)).changed() {
                    out.push(Msg::SetAppValue(i, v));
                }
                ui.end_row();
            }
            // the two test apps shipped as APKs: installed on the device when missing
            let apks: [(&str, &String, &str, fn(String) -> Msg); 2] = [
                (tr("side_panel.homescreen_guide_test_fullscreen"), &o.guide_apk, "TestFullscreen.apk", Msg::SetGuideApk),
                (tr("side_panel.3rd_party_map_fake_navi"), &o.map3p_apk, "FakeMap.apk", Msg::SetMap3pApk),
            ];
            for (label, apk, hint, set) in apks {
                row_label(ui, label);
                ui.horizontal(|ui| {
                    let mut v = apk.clone();
                    if ui.add(text_field(ui, &mut v).hint_text(hint).desired_width(145.0)).changed() {
                        out.push(set(v));
                    }
                    if ui.button("...").on_hover_text(tr("side_panel.pick_apk_file")).clicked() {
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
            .add_enabled(ready && !running, egui::Button::new(tr("side_panel.check_environment")))
            .on_hover_text(tr("side_panel.only_checks_computer_device_changes"))
            .clicked()
        {
            out.push(Msg::Start { check_only: true });
        }
        let run = egui::Button::new(RichText::new(trf!("side_panel.run_tc", n_selected = n_selected)).strong());
        let why_not = if m.options.tc_file_error.is_some() {
            tr("side_panel.test_case_file_cannot_read")
        } else if !ready {
            tr("side_panel.bash_script_missing")
        } else if !device_ok {
            tr("side_panel.pick_device_device_state")
        } else if n_selected == 0 {
            tr("side_panel.select_at_least_one_test")
        } else {
            tr("side_panel.run_selected_test_cases")
        };
        if ui.add_enabled(ready && device_ok && n_selected > 0 && !running, run).on_hover_text(why_not).on_disabled_hover_text(why_not).clicked() {
            out.push(Msg::Start { check_only: false });
        }
    });
    if let Some(active) = &m.run.active {
        let (stopping, paused) = (active.stopping, active.paused);
        ui.horizontal(|ui| {
            if !paused {
                ui.spinner();
            }
            ui.label(if stopping {
                tr("side_panel.stopping")
            } else if paused {
                tr("side_panel.paused")
            } else if active.check_only {
                tr("side_panel.checking")
            } else {
                tr("side_panel.running")
            });
        });
        ui.horizontal(|ui| {
            let pause = if paused { tr("side_panel.resume") } else { tr("side_panel.pause") };
            if ui.add_enabled(!stopping, egui::Button::new(pause)).on_hover_text(tr("side_panel.pause_hint")).clicked() {
                out.push(Msg::TogglePause);
            }
            if ui
                .add_enabled(!stopping, egui::Button::new(tr("side_panel.force_stop")))
                .on_hover_text(tr("side_panel.force_stop_hint"))
                .clicked()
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
            if ui.add_enabled(report.is_file(), egui::Button::new(tr("side_panel.open_report_html"))).clicked() {
                out.push(Msg::OpenPath(report));
            }
            if ui.button(tr("side_panel.open_result_folder")).clicked() {
                out.push(Msg::OpenPath(dir.clone()));
            }
        });
    }
}
