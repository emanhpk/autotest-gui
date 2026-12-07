//! First start: which language the app speaks. Cannot be dismissed without a choice; asked in both languages.

use eframe::egui::{self, Color32};

use super::style::bold;
use crate::i18n::Lang;
use crate::msg::Msg;

pub fn show(ctx: &egui::Context, out: &mut Vec<Msg>) {
    let frame = egui::Frame::popup(&ctx.style()).inner_margin(egui::Margin::same(28)).corner_radius(10);
    egui::Modal::new(egui::Id::new("language_modal")).frame(frame).backdrop_color(Color32::from_black_alpha(200)).show(ctx, |ui| {
        ui.set_width(520.0_f32.min(ctx.screen_rect().width() - 100.0));
        ui.label(bold("Chọn ngôn ngữ / Choose language").size(22.0));
        ui.add_space(10.0);
        ui.label("Ngôn ngữ của ứng dụng, đổi lại được ở góc trên bên phải.");
        ui.label("The app's language, can be changed later in the top-right corner.");
        ui.add_space(24.0);
        ui.horizontal(|ui| {
            ui.spacing_mut().item_spacing.x = 12.0;
            let w = (ui.available_width() - 12.0) / 2.0;
            for lang in Lang::ALL {
                let button = egui::Button::new(bold(lang.native_name()).size(18.0)).min_size(egui::vec2(w, 56.0)).corner_radius(6);
                if ui.add(button).clicked() {
                    out.push(Msg::PickLanguage(lang));
                }
            }
        });
    });
}
