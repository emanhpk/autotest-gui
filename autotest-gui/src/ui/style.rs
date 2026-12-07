//! Look of the app: fonts, text sizes, colours, and how statuses / log lines are shown.

use std::fs;

use eframe::egui::{self, Color32, RichText};

use crate::i18n::tr;
use crate::model::{LineKind, Status};

pub const RED: Color32 = Color32::from_rgb(235, 90, 80);
pub const ORANGE: Color32 = Color32::from_rgb(235, 160, 60);
pub const GREEN: Color32 = Color32::from_rgb(90, 190, 110);
pub const BLUE: Color32 = Color32::from_rgb(110, 170, 255);
pub const ACCENT: Color32 = Color32::from_rgb(45, 110, 200);

impl Status {
    pub fn label(self) -> &'static str {
        match self {
            Status::Idle => "",
            Status::Pending => tr("chờ", "waiting"),
            Status::Running => tr("đang chạy", "running"),
            Status::Pass => "PASS",
            Status::Fail => "FAIL",
            Status::Blocked => "BLOCKED",
            Status::NotApplicable => "N/A",
            Status::Stopped => tr("đã dừng", "stopped"),
        }
    }
    pub fn color(self) -> Color32 {
        match self {
            Status::Pass => Color32::from_rgb(60, 180, 90),
            Status::Fail => Color32::from_rgb(230, 70, 60),
            Status::Blocked => Color32::from_rgb(230, 150, 40),
            Status::Running => Color32::from_rgb(80, 160, 255),
            Status::NotApplicable | Status::Stopped | Status::Pending => Color32::GRAY,
            Status::Idle => Color32::LIGHT_GRAY,
        }
    }
}

impl LineKind {
    pub fn color(self) -> Color32 {
        match self {
            LineKind::Error => RED,
            LineKind::Warning => ORANGE,
            LineKind::Ok => GREEN,
            LineKind::Heading => BLUE,
            LineKind::NotApplicable => Color32::GRAY,
            LineKind::Plain => Color32::from_gray(200),
        }
    }
}

const BOLD: &str = "bold";

/// Regular-weight text for widgets that use the (bold) button text style, e.g. a checkbox label.
pub fn regular(text: impl Into<String>) -> RichText {
    RichText::new(text).family(egui::FontFamily::Proportional)
}

/// Text in the bold face loaded by `install_fonts`.
pub fn bold(text: impl Into<String>) -> RichText {
    RichText::new(text).family(egui::FontFamily::Name(BOLD.into()))
}

/// Fonts and text sizes of the app.
pub fn install(ctx: &egui::Context) {
    install_fonts(ctx);
    set_text_sizes(ctx);
}

/// System fonts as fallback so Vietnamese text renders on every OS (egui's built-in fonts miss some glyphs).
fn install_fonts(ctx: &egui::Context) {
    let proportional: &[&str] = &[
        "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
        "/usr/share/fonts/TTF/DejaVuSans.ttf",
        "/usr/share/fonts/dejavu/DejaVuSans.ttf",
        "/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf",
        "/usr/share/fonts/noto/NotoSans-Regular.ttf",
        "C:\\Windows\\Fonts\\segoeui.ttf",
        "C:\\Windows\\Fonts\\arial.ttf",
        "/System/Library/Fonts/Supplemental/Arial.ttf",
        "/Library/Fonts/Arial Unicode.ttf",
    ];
    let monospace: &[&str] = &[
        "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf",
        "/usr/share/fonts/TTF/DejaVuSansMono.ttf",
        "/usr/share/fonts/dejavu/DejaVuSansMono.ttf",
        "C:\\Windows\\Fonts\\consola.ttf",
        "/System/Library/Fonts/Supplemental/Courier New.ttf",
    ];
    let load = |paths: &[&str]| paths.iter().find_map(|p| fs::read(p).ok());
    let mut fonts = egui::FontDefinitions::default();
    if let Some(bytes) = load(proportional) {
        fonts.font_data.insert("sys-sans".into(), egui::FontData::from_owned(bytes).into());
        for fam in [egui::FontFamily::Proportional, egui::FontFamily::Monospace] {
            fonts.families.entry(fam).or_default().push("sys-sans".into());
        }
    }
    if let Some(bytes) = load(monospace) {
        fonts.font_data.insert("sys-mono".into(), egui::FontData::from_owned(bytes).into());
        let mono = fonts.families.entry(egui::FontFamily::Monospace).or_default();
        // before the proportional fallback, so missing glyphs keep a fixed width
        let pos = mono.iter().position(|f| f == "sys-sans").unwrap_or(mono.len());
        mono.insert(pos, "sys-mono".into());
    }
    // a real bold face (egui's .strong() only brightens the text): titles and buttons
    let bold: &[&str] = &[
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
        "/usr/share/fonts/TTF/DejaVuSans-Bold.ttf",
        "/usr/share/fonts/dejavu/DejaVuSans-Bold.ttf",
        "/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf",
        "/usr/share/fonts/noto/NotoSans-Bold.ttf",
        "C:\\Windows\\Fonts\\segoeuib.ttf",
        "C:\\Windows\\Fonts\\arialbd.ttf",
        "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
    ];
    let mut bold_family = Vec::new();
    if let Some(bytes) = load(bold) {
        fonts.font_data.insert("sys-bold".into(), egui::FontData::from_owned(bytes).into());
        bold_family.push("sys-bold".to_owned());
    }
    // no bold font on this computer: same text, regular weight
    bold_family.extend(fonts.families.get(&egui::FontFamily::Proportional).cloned().unwrap_or_default());
    fonts.families.insert(egui::FontFamily::Name(BOLD.into()), bold_family);
    ctx.set_fonts(fonts);
}

/// Text sizes (16 for body / buttons / log, small and heading scaled with it), bold buttons, roomier buttons.
fn set_text_sizes(ctx: &egui::Context) {
    use egui::{FontFamily, FontId, TextStyle};
    ctx.style_mut(|style| {
        style.text_styles = [
            (TextStyle::Heading, FontId::new(22.0, FontFamily::Proportional)),
            (TextStyle::Body, FontId::new(16.0, FontFamily::Proportional)),
            (TextStyle::Button, FontId::new(16.0, FontFamily::Name(BOLD.into()))),
            (TextStyle::Monospace, FontId::new(16.0, FontFamily::Monospace)),
            (TextStyle::Small, FontId::new(13.0, FontFamily::Proportional)),
        ]
        .into();
        style.spacing.button_padding = egui::vec2(10.0, 5.0);
    });
}
