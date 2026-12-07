//! Developer self-check: AUTOTEST_SCREENSHOT=<file.ppm> saves the window after start-up (devices loaded) and exits.
//! AUTOTEST_SELFTEST picks what is done first: check (presses "Check environment" and waits for it), setup (opens
//! "Computer components"), install (presses "Install" in it and waits), advanced (opens "Advanced").

use std::fs;
use std::path::PathBuf;

use eframe::egui;

use crate::model::Model;
use crate::msg::Msg;

pub struct SelfTest {
    path: Option<PathBuf>,
    mode: Option<String>,
    frames: u32,
    requested: bool,
    installing: bool,
}

impl SelfTest {
    pub fn from_env() -> Self {
        SelfTest {
            path: std::env::var_os("AUTOTEST_SCREENSHOT").map(PathBuf::from),
            mode: std::env::var("AUTOTEST_SELFTEST").ok(),
            frames: 0,
            requested: false,
            installing: false,
        }
    }

    /// Called every frame: what to press, then the screenshot once ready.
    pub fn tick(&mut self, m: &Model, ctx: &egui::Context) -> Vec<Msg> {
        let mut out = Vec::new();
        let Some(path) = self.path.clone() else { return out };
        self.frames += 1;
        let mode = self.mode.as_deref();
        if mode == Some("check") && self.frames == 30 {
            out.push(Msg::Start { check_only: true });
        }
        if mode == Some("setup") && !m.setup.reqs.is_empty() && !m.setup.busy && !m.setup.open {
            out.push(Msg::OpenSetup);
        }
        if mode == Some("install") && !self.installing && m.setup.open && !m.setup.busy && !m.setup.selected.is_empty() && self.frames > 30 {
            self.installing = true;
            out.push(Msg::InstallSetup);
        }
        let ready = match mode {
            Some("check") => self.frames > 30 && !m.running() && m.run.result.is_some(),
            Some("install") => m.setup.done && !m.setup.busy,
            _ => self.frames >= 60,
        };
        if ready && !self.requested {
            self.requested = true;
            ctx.send_viewport_cmd(egui::ViewportCommand::Screenshot(Default::default()));
        }
        let shot = ctx.input(|i| {
            i.raw.events.iter().find_map(|e| match e {
                egui::Event::Screenshot { image, .. } => Some(image.clone()),
                _ => None,
            })
        });
        if let Some(img) = shot {
            let mut ppm = format!("P6 {} {} 255\n", img.size[0], img.size[1]).into_bytes();
            ppm.extend(img.pixels.iter().flat_map(|c| [c.r(), c.g(), c.b()]));
            let _ = fs::write(&path, ppm);
            std::process::exit(0);
        }
        ctx.request_repaint();
        out
    }
}
