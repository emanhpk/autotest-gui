//! Central panel: the test cases of each family, as a grid of selectable cells with their status.

use eframe::egui::{self, RichText};

use super::style::bold;
use super::widgets::scroll_gutter;
use crate::i18n::{tr, trf};
use crate::model::{Model, Status};
use crate::msg::{Msg, Pick};

pub fn show(m: &Model, ui: &mut egui::Ui, out: &mut Vec<Msg>) {
    let running = m.running();
    let gutter = scroll_gutter(ui);
    egui::ScrollArea::vertical().id_salt("tcs").auto_shrink([false, false]).show(ui, |ui| {
        // keep the last column clear of the floating scroll bar
        egui::Frame::new().inner_margin(egui::Margin { right: gutter, ..Default::default() }).show(ui, |ui| {
            let device_family = m.device_family();
            for (family, title) in [("W", "Connect Wide (TC_W)"), ("SL", "Connect Standard / Lite (TC_SL)")] {
                let n = m.tcs.iter().filter(|t| t.family == family).count();
                // a Connect device: only its own family
                if n == 0 || device_family.is_some_and(|f| f != family) {
                    continue;
                }
                let n_sel = m.tcs.iter().filter(|t| t.family == family && t.selected).count();
                ui.horizontal(|ui| {
                    ui.spacing_mut().item_spacing.x = 10.0;
                    ui.label(bold(trf!("{title} - đã chọn {n_sel}/{n}", "{title} - {n_sel}/{n} selected")));
                    ui.add_enabled_ui(!running, |ui| {
                        if ui.small_button(bold(tr("Tất cả", "All"))).clicked() {
                            out.push(Msg::PickTcs { family, pick: Pick::All });
                        }
                        if ui.small_button(bold(tr("Bỏ chọn", "None"))).clicked() {
                            out.push(Msg::PickTcs { family, pick: Pick::None });
                        }
                        if ui
                            .small_button(bold(tr("Chỉ TC lỗi", "Failed only")))
                            .on_hover_text(tr("Chọn lại các TC FAIL/BLOCKED của lần chạy trước", "Select the FAIL/BLOCKED TCs of the last run again"))
                            .clicked()
                        {
                            out.push(Msg::PickTcs { family, pick: Pick::Failed });
                        }
                    });
                });
                grid(m, ui, family, running, out);
                ui.add_space(24.0);
            }
        });
    });
}

/// As many columns as fit with cells at least MIN_CELL_W wide, then the cells share the full row width.
fn grid(m: &Model, ui: &mut egui::Ui, family: &'static str, running: bool, out: &mut Vec<Msg>) {
    const MIN_CELL_W: f32 = 200.0;
    const CELL_FRAME: f32 = 14.0; // inner margin (2 x 6) + stroke
    // space between the title row and the cells, and between the cells
    ui.add_space(12.0);
    let gap = 12.0;
    let avail = ui.available_width();
    let cols = (((avail + gap) / (MIN_CELL_W + CELL_FRAME + gap)).floor() as usize).max(1);
    let cell_w = ((avail - gap * (cols as f32 - 1.0)) / cols as f32 - CELL_FRAME).floor().max(MIN_CELL_W);
    let indices: Vec<usize> = (0..m.tcs.len()).filter(|&i| m.tcs[i].family == family).collect();
    egui::Grid::new(format!("grid_{family}")).spacing([gap, gap]).show(ui, |ui| {
        for row in indices.chunks(cols) {
            for &i in row {
                let tc = &m.tcs[i];
                let status = tc.status;
                let frame = egui::Frame::new()
                    .inner_margin(egui::Margin::symmetric(6, 4))
                    .corner_radius(4)
                    .stroke(egui::Stroke::new(if status == Status::Running { 2.0_f32 } else { 1.0 }, status.color().gamma_multiply(0.6)));
                let cell = frame.show(ui, |ui| {
                    ui.set_min_width(cell_w);
                    ui.set_max_width(cell_w);
                    ui.horizontal(|ui| {
                        let mut shown = tc.selected;
                        ui.add_enabled(!running, egui::Checkbox::without_text(&mut shown));
                        ui.label(RichText::new(&tc.id).monospace());
                        if !status.label().is_empty() {
                            ui.label(RichText::new(status.label()).small().color(status.color()).strong());
                        }
                    });
                });
                // the whole cell is the checkbox: it lies on top of the drawn box, so a click toggles once
                let sense = if running { egui::Sense::hover() } else { egui::Sense::click() };
                let toggle = ui.interact(cell.response.rect, ui.id().with(("tc", i)), sense);
                toggle.widget_info(|| egui::WidgetInfo::selected(egui::WidgetType::Checkbox, !running, tc.selected, &tc.id));
                if toggle.hovered() && !running {
                    ui.painter().rect_filled(cell.response.rect, 4, ui.visuals().widgets.hovered.weak_bg_fill.gamma_multiply(0.35));
                    ui.ctx().set_cursor_icon(egui::CursorIcon::PointingHand);
                }
                if toggle.clicked() {
                    out.push(Msg::ToggleTc(i));
                }
            }
            ui.end_row();
        }
    });
}
