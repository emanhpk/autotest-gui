//! UI language: Vietnamese or English. Asked on the first start (before the main screen), saved in the app's data
//! folder, and changeable later from the top bar.
//!
//! Every text of the app is written in both languages at the place it is used: `tr("…", "…")` for a fixed text,
//! `trf!("… {x}", "… {x}")` for a formatted one (Vietnamese first, English second).

use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};

use crate::setup;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Lang {
    Vi,
    En,
}

impl Lang {
    pub const ALL: [Lang; 2] = [Lang::Vi, Lang::En];

    /// Name of the language in that language (what the language pickers show).
    pub fn native_name(self) -> &'static str {
        match self {
            Lang::Vi => "Tiếng Việt",
            Lang::En => "English",
        }
    }

    fn code(self) -> &'static str {
        match self {
            Lang::Vi => "vi",
            Lang::En => "en",
        }
    }

    fn from_code(code: &str) -> Option<Lang> {
        Lang::ALL.into_iter().find(|l| l.code() == code.trim())
    }
}

static ENGLISH: AtomicBool = AtomicBool::new(false);

pub fn current() -> Lang {
    if ENGLISH.load(Ordering::Relaxed) {
        Lang::En
    } else {
        Lang::Vi
    }
}

/// Switch the language of everything drawn from now on (not saved: see `save`).
pub fn set(lang: Lang) {
    ENGLISH.store(lang == Lang::En, Ordering::Relaxed);
}

fn file() -> PathBuf {
    setup::data_dir().join("language")
}

/// The language picked earlier; `None` on the first start. `AUTOTEST_LANG=vi|en` overrides it (self-checks).
pub fn load() -> Option<Lang> {
    if let Some(lang) = std::env::var("AUTOTEST_LANG").ok().as_deref().and_then(Lang::from_code) {
        return Some(lang);
    }
    std::fs::read_to_string(file()).ok().as_deref().and_then(Lang::from_code)
}

/// Remember the choice for the next starts.
pub fn save(lang: Lang) {
    let path = file();
    if let Some(dir) = path.parent() {
        let _ = std::fs::create_dir_all(dir);
    }
    let _ = std::fs::write(path, lang.code());
}

/// The text in the current language.
pub fn tr(vi: &'static str, en: &'static str) -> &'static str {
    match current() {
        Lang::Vi => vi,
        Lang::En => en,
    }
}

/// `format!` in the current language: `trf!("Vietnamese {x}", "English {x}", args...)`.
macro_rules! trf {
    ($vi:literal, $en:literal $(, $arg:expr)* $(,)?) => {
        match $crate::i18n::current() {
            $crate::i18n::Lang::Vi => format!($vi $(, $arg)*),
            $crate::i18n::Lang::En => format!($en $(, $arg)*),
        }
    };
}
pub(crate) use trf;
