//! One app per user: a second start brings the running window to the front and exits.
//!
//! The running app holds an exclusive lock on `instance.lock` in the app's data folder (the OS drops it when the
//! process ends, also on a crash) and listens on a loopback port written to `instance.port`. A second start that
//! cannot take the lock connects to that port and hands over its activation token; the running app raises its
//! window with it.
//!
//! Why the token: GNOME / KDE on Wayland ignore a plain "focus me" from an app (focus-stealing prevention) and only
//! show a "… is ready" notification. They do raise a window for the activation token the desktop gives to a start
//! from the dock, the app grid or the file manager (`XDG_ACTIVATION_TOKEN`; `DESKTOP_STARTUP_ID` on X11).

use std::fs::{File, OpenOptions};
use std::io::{Read, Write};
use std::net::{Ipv4Addr, SocketAddr, TcpListener, TcpStream};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use eframe::egui;

use crate::setup;

/// Held for the app's lifetime: dropping it releases the lock.
pub struct Instance {
    _lock: Option<File>,
    listener: Option<TcpListener>,
}

/// Activation token of the last second start, for the UI thread to apply (`Some("")`: no token was given).
pub type Wake = Arc<Mutex<Option<String>>>;

/// `Some` when this is the only running app; `None` after asking the running one to come to the front.
pub fn acquire() -> Option<Instance> {
    let dir = setup::data_dir();
    let _ = std::fs::create_dir_all(&dir);
    let Ok(lock) = OpenOptions::new().read(true).write(true).create(true).truncate(false).open(dir.join("instance.lock"))
    else {
        // no writable data folder: better to allow a second window than to refuse to start
        return Some(Instance { _lock: None, listener: None });
    };
    match lock.try_lock() {
        Ok(()) => {}
        Err(std::fs::TryLockError::WouldBlock) => {
            wake_running(&dir);
            return None;
        }
        // file system without locks: run unguarded rather than not at all
        Err(std::fs::TryLockError::Error(_)) => return Some(Instance { _lock: None, listener: None }),
    }
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).ok();
    if let Some(port) = listener.as_ref().and_then(|l| l.local_addr().ok()).map(|a| a.port()) {
        let _ = std::fs::write(dir.join("instance.port"), port.to_string());
    }
    Some(Instance { _lock: Some(lock), listener })
}

impl Instance {
    /// Wait for second starts in the background; their tokens arrive in the returned `Wake`, which starts with this
    /// start's own token (if any).
    pub fn listen(&mut self, ctx: &egui::Context, startup_token: Option<String>) -> Wake {
        let wake: Wake = Arc::new(Mutex::new(startup_token));
        let Some(listener) = self.listener.take() else { return wake };
        let (ctx, shared) = (ctx.clone(), wake.clone());
        std::thread::spawn(move || {
            for stream in listener.incoming() {
                let Ok(stream) = stream else { continue };
                let _ = stream.set_read_timeout(Some(Duration::from_secs(2)));
                let mut text = String::new();
                let _ = stream.take(4096).read_to_string(&mut text);
                let Some(token) = text.strip_prefix("focus\n") else { continue };
                *shared.lock().unwrap_or_else(|e| e.into_inner()) = Some(token.trim().to_owned());
                ctx.request_repaint();
            }
        });
        wake
    }
}

fn wake_running(dir: &std::path::Path) {
    let Some(port) = std::fs::read_to_string(dir.join("instance.port")).ok().and_then(|s| s.trim().parse::<u16>().ok()) else {
        return;
    };
    let token = std::env::var("XDG_ACTIVATION_TOKEN").or_else(|_| std::env::var("DESKTOP_STARTUP_ID")).unwrap_or_default();
    let addr = SocketAddr::from((Ipv4Addr::LOCALHOST, port));
    if let Ok(mut stream) = TcpStream::connect_timeout(&addr, Duration::from_secs(2)) {
        let _ = stream.write_all(format!("focus\n{token}\n").as_bytes());
    }
}

/// This start's activation token, removed from the environment so the programs the app runs do not inherit it.
pub fn take_startup_token() -> Option<String> {
    let token = std::env::var("XDG_ACTIVATION_TOKEN").ok().filter(|t| !t.is_empty());
    std::env::remove_var("XDG_ACTIVATION_TOKEN");
    std::env::remove_var("DESKTOP_STARTUP_ID");
    token
}

/// UI thread: raise the window when a second start knocked; on the first frames, use our own launch token, which
/// tells the desktop the app has started (GNOME shows a busy cursor until then).
pub fn apply(wake: &Wake, ctx: &egui::Context, frame: &eframe::Frame) {
    let mut pending = wake.lock().unwrap_or_else(|e| e.into_inner());
    if pending.is_none() {
        return;
    }
    // wait until the window has been shown: an activation before that is dropped
    if ctx.cumulative_pass_nr() < 3 {
        ctx.request_repaint();
        return;
    }
    let Some(token) = pending.take() else { return };
    drop(pending);
    ctx.send_viewport_cmd(egui::ViewportCommand::Minimized(false));
    // X11, Windows, macOS
    ctx.send_viewport_cmd(egui::ViewportCommand::Focus);
    #[cfg(target_os = "linux")]
    if !token.is_empty() {
        wayland::activate(frame, &token);
    }
    let _ = (frame, token);
}

#[cfg(target_os = "linux")]
mod wayland {
    use raw_window_handle::{HasDisplayHandle, HasWindowHandle, RawDisplayHandle, RawWindowHandle};
    use wayland_backend::client::{Backend, ObjectId};
    use wayland_client::globals::{registry_queue_init, GlobalListContents};
    use wayland_client::protocol::{wl_registry, wl_surface::WlSurface};
    use wayland_client::{Connection, Dispatch, Proxy, QueueHandle};
    use wayland_protocols::xdg::activation::v1::client::xdg_activation_v1::{self, XdgActivationV1};

    struct State;

    impl Dispatch<wl_registry::WlRegistry, GlobalListContents> for State {
        fn event(_: &mut Self, _: &wl_registry::WlRegistry, _: wl_registry::Event, _: &GlobalListContents, _: &Connection, _: &QueueHandle<Self>) {}
    }

    impl Dispatch<XdgActivationV1, ()> for State {
        fn event(_: &mut Self, _: &XdgActivationV1, _: xdg_activation_v1::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {}
    }

    /// xdg_activation_v1.activate(token, our surface) on the window's own Wayland connection. No-op on X11.
    pub fn activate(frame: &eframe::Frame, token: &str) {
        let (Ok(display), Ok(window)) = (frame.display_handle(), frame.window_handle()) else { return };
        let (RawDisplayHandle::Wayland(display), RawWindowHandle::Wayland(window)) = (display.as_raw(), window.as_raw()) else {
            return;
        };
        let _ = (|| -> Result<(), String> {
            // SAFETY: both pointers come from the live window of this frame; the connection is borrowed, not owned
            let conn = Connection::from_backend(unsafe { Backend::from_foreign_display(display.display.as_ptr().cast()) });
            let (globals, mut queue) = registry_queue_init::<State>(&conn).map_err(|e| e.to_string())?;
            let activation: XdgActivationV1 = globals.bind(&queue.handle(), 1..=1, ()).map_err(|e| e.to_string())?;
            let id = unsafe { ObjectId::from_ptr(WlSurface::interface(), window.surface.as_ptr().cast()) }.map_err(|e| e.to_string())?;
            let surface = WlSurface::from_id(&conn, id).map_err(|e| e.to_string())?;
            activation.activate(token.to_owned(), &surface);
            activation.destroy();
            queue.roundtrip(&mut State).map_err(|e| e.to_string())?;
            Ok(())
        })();
    }
}
