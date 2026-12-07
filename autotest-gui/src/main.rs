//! HomeScreen AutoTest - GUI for auto-test.sh (Linux, macOS, Windows).
//! The test logic stays in auto-test.sh; this app picks the device and test cases, runs the script through bash,
//! shows its log live, the result of every test case, and opens the report.
//!
//! One-way data flow (Model - Message - Update - View):
//! - `model`    the state, plain data
//! - `ui`       draws the model, returns what the user did as `Msg`s
//! - `update`   the only place the state changes: `Msg` -> new state + `Effect`s
//! - `services` carries out the effects (script, adb, installer, files) and turns their results into `Msg`s
//! Below them: `runner` (bash / adb), `events` (the script's --events contract), `setup` (computer components),
//! `assets` (embedded script + test cases), `i18n`, `instance` (single instance), `config`.

#![cfg_attr(windows, windows_subsystem = "windows")]

mod assets;
mod config;
mod events;
mod i18n;
mod instance;
mod model;
mod msg;
mod runner;
mod selftest;
mod services;
mod setup;
mod ui;
mod update;

use std::collections::VecDeque;
use std::time::Duration;

use eframe::egui;

use model::Model;
use msg::{Effect, Msg};
use selftest::SelfTest;
use services::Services;

fn main() -> eframe::Result {
    // one app at a time: a second start focuses the running window and exits
    // (the AUTOTEST_SCREENSHOT self-check runs alongside a normal window)
    let mut single = None;
    if std::env::var_os("AUTOTEST_SCREENSHOT").is_none() {
        match instance::acquire() {
            Some(i) => single = Some(i),
            None => return Ok(()),
        }
    }
    // the desktop's launch token: used by our own window once it shows (ends the launcher's busy cursor),
    // and not passed on to bash / adb
    let startup_token = instance::take_startup_token();
    // the language picked on an earlier start (None: ask before the main screen)
    let language = i18n::load();
    if let Some(lang) = language {
        i18n::set(lang);
    }
    let options = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default()
            .with_title("HomeScreen AutoTest")
            // = autotest-gui.desktop: the dock groups the window with its launcher and the launch token applies
            .with_app_id("autotest-gui")
            .with_inner_size([1440.0, 900.0])
            .with_min_inner_size([1100.0, 680.0]),
        ..Default::default()
    };
    eframe::run_native(
        "HomeScreen AutoTest",
        options,
        Box::new(|cc| {
            let mut app = App::new(&cc.egui_ctx, language.is_none());
            app.wake = single.as_mut().map(|s| s.listen(&cc.egui_ctx, startup_token));
            Ok(Box::new(app))
        }),
    )
}

/// The app shell: holds the model and the services, and runs the Msg -> update -> Effect loop every frame.
struct App {
    model: Model,
    services: Services,
    /// a second start of the app asked this window to come to the front
    wake: Option<instance::Wake>,
    selftest: SelfTest,
}

impl App {
    fn new(ctx: &egui::Context, lang_pending: bool) -> Self {
        ui::style::install(ctx);
        setup::extend_path(); // tools installed by the app (adb, Python on Windows...) are found by everything it starts
        let out_dir = services::home_dir().join("AutoTest-results").to_string_lossy().into_owned();
        let model = Model::new(assets::prepare(), runner::find_bash(), lang_pending, out_dir, services::saved_tc_file());
        let mut app = App { model, services: Services::new(ctx), wake: None, selftest: SelfTest::from_env() };
        let mut first = vec![Effect::ListDevices];
        app.model.devices.refreshing = true;
        // test case file picked on an earlier start
        if !app.model.options.tc_file.is_empty() {
            first.push(Effect::LoadTcList(app.model.options.tc_file.clone().into()));
        }
        // the computer check writes its texts in the UI language: on the first start it waits for the choice
        if !lang_pending {
            first.push(Effect::DetectSetup);
        }
        for e in first {
            let msgs = app.services.run(e);
            app.dispatch(msgs);
        }
        app
    }

    /// Apply messages one by one; effects run right away and what they give back is applied too.
    fn dispatch(&mut self, msgs: Vec<Msg>) {
        let mut queue: VecDeque<Msg> = msgs.into();
        while let Some(msg) = queue.pop_front() {
            for effect in update::update(&mut self.model, msg) {
                queue.extend(self.services.run(effect));
            }
        }
    }
}

impl eframe::App for App {
    fn update(&mut self, ctx: &egui::Context, frame: &mut eframe::Frame) {
        if let Some(wake) = &self.wake {
            instance::apply(wake, ctx, frame);
        }
        let mut msgs = self.selftest.tick(&self.model, ctx);
        msgs.extend(self.services.poll());
        self.dispatch(msgs);
        if self.model.running() {
            ctx.request_repaint_after(Duration::from_millis(250));
        }
        let msgs = ui::view(&self.model, ctx);
        if !msgs.is_empty() {
            self.dispatch(msgs);
            // show the result of a click at once, not at the next input
            ctx.request_repaint();
        }
    }

    fn on_exit(&mut self, _gl: Option<&eframe::glow::Context>) {
        // closing the window during a run: ask the script to stop and give the vehicle state back
        self.services.shutdown();
    }
}
