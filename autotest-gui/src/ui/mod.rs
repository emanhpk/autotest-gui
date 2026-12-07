//! The View: draws the model and returns what the user did as `Msg`s. Views never change the model or start
//! anything themselves (file dialogs aside: picking a file is part of the interaction).

mod language;
mod log_panel;
mod setup_window;
mod side_panel;
pub mod style;
mod tc_panel;
mod top_bar;
mod widgets;

use eframe::egui;

use crate::model::Model;
use crate::msg::Msg;

/// The whole window for one frame.
pub fn view(m: &Model, ctx: &egui::Context) -> Vec<Msg> {
    let mut out = Vec::new();
    // first start: only the language question, before the main screen and the computer check
    if m.lang_pending {
        egui::CentralPanel::default().show(ctx, |_| {});
        language::show(ctx, &mut out);
        return out;
    }
    let top_frame = egui::Frame::side_top_panel(&ctx.style()).inner_margin(egui::Margin::symmetric(16, 12));
    egui::TopBottomPanel::top("top").frame(top_frame).show(ctx, |ui| top_bar::show(m, ui, &mut out));
    let side_frame = egui::Frame::side_top_panel(&ctx.style()).inner_margin(egui::Margin::symmetric(16, 12));
    egui::SidePanel::left("side").frame(side_frame).resizable(true).default_width(470.0).min_width(450.0).show(ctx, |ui| {
        // same floating scroll bar as everywhere else; the content keeps clear of the strip it appears in
        let gutter = widgets::scroll_gutter(ui);
        egui::ScrollArea::vertical().id_salt("side_scroll").show(ui, |ui| {
            egui::Frame::new().inner_margin(egui::Margin { right: gutter, ..Default::default() }).show(ui, |ui| side_panel::show(m, ui, &mut out));
        });
    });
    egui::TopBottomPanel::bottom("log").resizable(true).default_height(300.0).min_height(120.0).show(ctx, |ui| log_panel::show(m, ui, &mut out));
    egui::CentralPanel::default().show(ctx, |ui| tc_panel::show(m, ui, &mut out));
    setup_window::show(m, ctx, &mut out);
    out
}
