//! Bottom panel: the script's log, live.

use eframe::egui::{self, RichText};

use super::style::{bold, regular};
use crate::i18n::tr;
use crate::model::Model;
use crate::msg::Msg;

pub fn show(m: &Model, ui: &mut egui::Ui, out: &mut Vec<Msg>) {
    // header bar: taller, everything centred vertically
    let bar = egui::vec2(ui.available_width(), 48.0);
    ui.allocate_ui_with_layout(bar, egui::Layout::left_to_right(egui::Align::Center), |ui| {
        ui.set_min_height(bar.y);
        ui.spacing_mut().item_spacing.x = 12.0;
        ui.label(bold("Log"));
        let mut auto_scroll = m.run.auto_scroll;
        if ui.checkbox(&mut auto_scroll, regular(tr("Tự cuộn", "Auto-scroll"))).changed() {
            out.push(Msg::SetAutoScroll(auto_scroll));
        }
        let mut only_problems = m.run.only_problems;
        if ui.checkbox(&mut only_problems, regular(tr("Chỉ lỗi / cảnh báo", "Errors / warnings only"))).changed() {
            out.push(Msg::SetOnlyProblems(only_problems));
        }
        if ui.button(tr("Sao chép", "Copy")).clicked() {
            out.push(Msg::CopyLog);
        }
        if ui.add_enabled(!m.running(), egui::Button::new(tr("Xóa", "Clear"))).clicked() {
            out.push(Msg::ClearLog);
        }
    });
    ui.add_space(4.0);
    let log = &m.run.log;
    let rows: Vec<usize> = if m.run.only_problems { (0..log.len()).filter(|&i| log[i].1.is_problem()).collect() } else { (0..log.len()).collect() };
    let row_h = ui.text_style_height(&egui::TextStyle::Monospace);
    // one axis at a time: a diagonal wheel / touchpad scroll over the log moves only along its main direction
    let over_log = ui.ctx().pointer_hover_pos().is_some_and(|p| ui.max_rect().contains(p));
    if over_log {
        ui.ctx().input_mut(|i| {
            let d = i.smooth_scroll_delta;
            if d.x.abs() > d.y.abs() {
                i.smooth_scroll_delta.y = 0.0;
            } else {
                i.smooth_scroll_delta.x = 0.0;
            }
        });
    }
    egui::ScrollArea::both()
        .id_salt("log")
        .auto_shrink([false, false])
        // no drag-to-scroll: holding the mouse button selects text instead of moving the log
        .drag_to_scroll(false)
        .stick_to_bottom(m.run.auto_scroll)
        .show_rows(ui, row_h, rows.len(), |ui, range| {
            for &i in &rows[range] {
                let (line, kind) = &log[i];
                ui.add(egui::Label::new(RichText::new(line).monospace().color(kind.color())).extend());
            }
        });
}
