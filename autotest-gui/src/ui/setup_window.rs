//! "Computer components" dialog: what this computer has / misses, install, and the installer's log.

use eframe::egui::{self, Color32, RichText};

use super::style::bold;
use super::widgets::dialog_button;
use crate::i18n::{tr, trf};
use crate::model::{Model, Status};
use crate::msg::Msg;

pub fn show(m: &Model, ctx: &egui::Context, out: &mut Vec<Msg>) {
    let s = &m.setup;
    let blocking = s.blocking();
    if !s.open && !blocking {
        return;
    }
    let frame = egui::Frame::popup(&ctx.style()).inner_margin(egui::Margin::same(28)).corner_radius(10);
    let modal = egui::Modal::new(egui::Id::new("setup_modal"))
        .frame(frame)
        .backdrop_color(Color32::from_black_alpha(if blocking { 200 } else { 140 }))
        .show(ctx, |ui| {
            const NAME_W: f32 = 340.0;
            const COL_GAP: f32 = 24.0;
            ui.set_width(820.0_f32.min(ctx.screen_rect().width() - 100.0));
            ui.label(bold(tr("setup_window.components_needed_this_computer")).size(22.0));
            ui.add_space(18.0);
            if s.reqs.is_empty() {
                ui.horizontal(|ui| {
                    ui.spinner();
                    ui.label(tr("setup_window.checking_computer"));
                });
                return;
            }
            if s.missing_required() == 0 {
                ui.label(RichText::new(tr("setup_window.this_computer_has_everything_needed")).color(Status::Pass.color()).strong());
                if s.reqs.iter().any(|r| !r.ok) {
                    ui.label(RichText::new(tr("setup_window.optional_components_tick_install_install")).small());
                }
                ui.add_space(14.0);
            }
            // one padded, rounded card per row (striped), the status column takes the remaining width
            let row_frame = |fill: Color32| egui::Frame::new().fill(fill).inner_margin(egui::Margin::symmetric(16, 12)).corner_radius(6);
            ui.spacing_mut().item_spacing.y = 6.0;
            row_frame(Color32::TRANSPARENT).show(ui, |ui| {
                ui.horizontal_top(|ui| {
                    ui.spacing_mut().item_spacing.x = COL_GAP;
                    ui.vertical(|ui| {
                        ui.set_width(NAME_W);
                        ui.label(bold(tr("setup_window.component")));
                    });
                    ui.label(bold(tr("setup_window.status")));
                });
            });
            for (i, r) in s.reqs.iter().enumerate() {
                let fill = if i % 2 == 0 { ui.visuals().faint_bg_color } else { Color32::TRANSPARENT };
                row_frame(fill).show(ui, |ui| {
                    ui.set_width(ui.available_width());
                    ui.horizontal_top(|ui| {
                        ui.spacing_mut().item_spacing.x = COL_GAP;
                        ui.vertical(|ui| {
                            ui.set_width(NAME_W);
                            if r.tool.required() {
                                ui.label(bold(r.tool.name()));
                            } else {
                                ui.label(bold(format!("{} {}", r.tool.name(), tr("setup_window.optional"))));
                            }
                            ui.label(RichText::new(r.tool.purpose()).small());
                        });
                        ui.vertical(|ui| {
                            ui.set_width(ui.available_width());
                            let manual = |ui: &mut egui::Ui| {
                                // the app cannot install it on this computer: say how to do it by hand
                                ui.add(egui::Label::new(RichText::new(trf!("setup_window.install_by_hand", manual = r.manual)).small().color(Status::Blocked.color())).wrap());
                            };
                            if r.ok {
                                ui.add(egui::Label::new(RichText::new(format!("✓ {}", r.found)).color(Status::Pass.color())).wrap());
                            } else if !r.tool.required() {
                                // optional: never blocks the app, installed only when ticked
                                ui.horizontal(|ui| {
                                    ui.label(RichText::new(tr("setup_window.not_installed_can_skipped")).color(Status::Blocked.color()).strong());
                                    if r.installable() {
                                        let mut on = s.selected.contains(&r.tool);
                                        if ui.add_enabled(!s.busy, egui::Checkbox::new(&mut on, tr("setup_window.install"))).changed() {
                                            out.push(Msg::ToggleSetupTool(r.tool));
                                        }
                                    }
                                });
                                if !r.installable() {
                                    manual(ui);
                                }
                            } else {
                                ui.label(RichText::new(tr("setup_window.missing")).color(Status::Fail.color()).strong());
                                if !r.installable() {
                                    manual(ui);
                                }
                            }
                        });
                    });
                });
            }
            ui.add_space(24.0);
            ui.horizontal(|ui| {
                ui.spacing_mut().item_spacing.x = 12.0;
                let n = s.selected.len();
                if dialog_button(ui, &trf!("setup_window.install_2", n = n), true, n > 0 && !s.busy).clicked() {
                    out.push(Msg::InstallSetup);
                }
                if blocking {
                    if dialog_button(ui, tr("setup_window.quit_app"), false, !s.busy).clicked() {
                        out.push(Msg::Quit);
                    }
                } else if dialog_button(ui, tr("setup_window.close"), false, !s.busy).clicked() {
                    out.push(Msg::CloseSetup);
                }
                if s.busy {
                    ui.spinner();
                    ui.label(tr("setup_window.installing_don_t_close_app"));
                }
            });
            if !s.log.is_empty() {
                ui.add_space(14.0);
                ui.separator();
                egui::ScrollArea::vertical().max_height(220.0).stick_to_bottom(true).auto_shrink([false, true]).show(ui, |ui| {
                    for l in &s.log {
                        let color = if l.starts_with('✓') {
                            Status::Pass.color()
                        } else if l.starts_with('✗') {
                            Status::Fail.color()
                        } else {
                            Color32::from_gray(190)
                        };
                        ui.label(RichText::new(l).monospace().small().color(color));
                    }
                });
            }
        });
    // Esc / click outside: update closes it only when nothing required is missing
    if modal.should_close() {
        out.push(Msg::CloseSetup);
    }
}
