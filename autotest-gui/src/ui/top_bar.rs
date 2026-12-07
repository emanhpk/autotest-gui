//! Top bar: title, "Computer components", bash / script in use, language.

use eframe::egui::{self, RichText};

use super::style::bold;
use crate::i18n::{self, tr, trf, Lang};
use crate::model::{Model, Status};
use crate::msg::Msg;

pub fn show(m: &Model, ui: &mut egui::Ui, out: &mut Vec<Msg>) {
    ui.horizontal(|ui| {
        ui.spacing_mut().item_spacing.x = 14.0;
        ui.label(bold("HomeScreen AutoTest").size(22.0));
        ui.separator();
        let missing = m.setup.missing_required();
        // the label does not change while the computer is being checked: the button keeps its size
        let text = if missing > 0 {
            RichText::new(trf!("⚠ Thiếu {missing} thành phần - bấm để cài", "⚠ {missing} components missing - click to install")).color(Status::Fail.color()).strong()
        } else {
            RichText::new(tr("Thành phần máy tính", "Computer components"))
        };
        if ui.button(text).on_hover_text(tr("Kiểm tra / tự cài bash, adb, Python... cho máy tính này", "Check / install bash, adb, Python... on this computer")).clicked() {
            out.push(Msg::OpenSetup);
        }
        ui.separator();
        match &m.bash {
            Some(b) => {
                ui.label(RichText::new(format!("bash: {}", b.display())).small());
            }
            None => {
                let hint = if cfg!(windows) {
                    tr(
                        "Không tìm thấy Git Bash - cài Git for Windows (https://git-scm.com/download/win) rồi mở lại ứng dụng",
                        "Git Bash not found - install Git for Windows (https://git-scm.com/download/win) and reopen the app",
                    )
                } else {
                    tr("Không tìm thấy bash", "bash not found")
                };
                ui.label(RichText::new(hint).color(Status::Fail.color()));
            }
        }
        // only worth a word when it is not the built-in script
        match &m.assets {
            Ok(a) if a.embedded && a.tc_file_embedded => {}
            Ok(a) => {
                if !a.embedded {
                    ui.separator();
                    ui.label(RichText::new(format!("script: {}", a.script.display())).small());
                }
                if !a.tc_file_embedded {
                    ui.separator();
                    ui.label(RichText::new(format!("test case: {}", a.tc_file.display())).small());
                }
            }
            Err(e) => {
                ui.separator();
                ui.label(RichText::new(e).color(Status::Fail.color()));
            }
        }
        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
            let current = i18n::current();
            let mut picked = current;
            egui::ComboBox::from_id_salt("language").selected_text(current.native_name()).show_ui(ui, |ui| {
                for lang in Lang::ALL {
                    ui.selectable_value(&mut picked, lang, lang.native_name());
                }
            });
            ui.label(tr("Ngôn ngữ", "Language"));
            if picked != current {
                out.push(Msg::PickLanguage(picked));
            }
        });
    });
}
