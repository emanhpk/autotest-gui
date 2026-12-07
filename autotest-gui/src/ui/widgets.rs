//! Small widgets shared by the panels.

use eframe::egui::{self, Color32};

use super::style::{bold, ACCENT};
use crate::runner::Device;

/// Height of a button / combo box. Set it as `interact_size.y` of a grid that has `row_label`s: a grid cell is that
/// tall, and a combo box centers itself in the cell, so label and combo box then share one center line.
pub fn row_height(ui: &egui::Ui) -> f32 {
    (ui.text_style_height(&egui::TextStyle::Button) + 2.0 * ui.spacing().button_padding.y).max(ui.spacing().interact_size.y)
}

/// Label for a grid row next to a button / combo box / text field: the text sits in the middle of a box as tall as
/// those (a plain label stays at the top of its row).
pub fn row_label(ui: &mut egui::Ui, text: &str) -> egui::Response {
    let h = row_height(ui);
    let galley = egui::WidgetText::from(text).into_galley(ui, Some(egui::TextWrapMode::Extend), f32::INFINITY, egui::TextStyle::Body);
    let (rect, response) = ui.allocate_exact_size(egui::vec2(galley.size().x, h), egui::Sense::hover());
    response.widget_info(|| egui::WidgetInfo::labeled(egui::WidgetType::Label, ui.is_enabled(), text));
    let pos = egui::pos2(rect.left(), rect.center().y - galley.size().y / 2.0);
    ui.painter().galley(pos, galley, ui.visuals().text_color());
    response
}

/// Single-line text field as tall as a button, so a field and the button next to it line up.
pub fn text_field<'t>(ui: &egui::Ui, text: &'t mut String) -> egui::TextEdit<'t> {
    let button_h = ui.text_style_height(&egui::TextStyle::Button) + 2.0 * ui.spacing().button_padding.y;
    egui::TextEdit::singleline(text).margin(egui::Margin::symmetric(8, 0)).min_size(egui::vec2(0.0, button_h)).vertical_align(egui::Align::Center)
}

/// Line between two sections of the side panel, with space around it.
pub fn section_break(ui: &mut egui::Ui) {
    ui.add_space(12.0);
    ui.separator();
    ui.add_space(12.0);
}

/// Button of a dialog: generous padding and a minimum size; the primary one is filled with the accent colour.
pub fn dialog_button(ui: &mut egui::Ui, text: &str, primary: bool, enabled: bool) -> egui::Response {
    let label = if primary { bold(text).color(Color32::WHITE) } else { bold(text) };
    let mut button = egui::Button::new(label).min_size(egui::vec2(150.0, 42.0)).corner_radius(6);
    if primary {
        button = button.fill(ACCENT);
    }
    ui.scope(|ui| {
        ui.spacing_mut().button_padding = egui::vec2(22.0, 10.0);
        ui.add_enabled(enabled, button)
    })
    .inner
}

pub fn device_label(d: &Device) -> String {
    let model = if d.model.is_empty() { String::new() } else { format!(" - {}", d.model) };
    if d.state == "device" {
        format!("{}{model}", d.serial)
    } else {
        format!("{}{model} ({})", d.serial, d.state)
    }
}

/// Width kept free on the right of a scroll area's content for the floating scroll bar.
pub fn scroll_gutter(ui: &egui::Ui) -> i8 {
    let scroll = ui.spacing().scroll;
    (scroll.bar_width + scroll.bar_inner_margin + scroll.bar_outer_margin).ceil() as i8
}
