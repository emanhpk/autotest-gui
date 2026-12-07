//! UI language: Vietnamese or English. Asked on the first start (before the main screen), saved in the app's data
//! folder, and changeable later from the top bar.
//!
//! The texts are not in the code: each language has a raw text file, `strings/<code>.strings` (one `key = text`
//! line per text), built into the app. The code names a text by its key: `tr("module.key")` for a fixed text,
//! `trf!("module.key", name = value, ...)` for one with `{name}` placeholders. A file of the same name in a
//! `strings` folder next to the app replaces the built-in one (fix a wording without rebuilding).
//!
//! A key missing in the current language falls back to the other language, then to the key itself.

use std::collections::HashMap;
use std::fmt::{Display, Write as _};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::OnceLock;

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
        tr_in(self, "language.name")
    }

    /// "vi" / "en": the file name of its texts, also auto-test.sh's --lang.
    pub fn code(self) -> &'static str {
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

/// The raw text files built into the app, one per language (same order as `Lang::ALL`).
const BUILT_IN: [(Lang, &str); 2] = [(Lang::Vi, include_str!("../strings/vi.strings")), (Lang::En, include_str!("../strings/en.strings"))];

type Table = HashMap<String, &'static str>;

/// Parse one strings file: `key = text` per line, `#` comment lines and blank lines skipped.
/// In the text: `\n` new line, `\t` tab, `\s` a space (for a space at the start / end), `\\` a backslash.
fn parse(src: &str) -> Result<HashMap<String, String>, String> {
    let mut map = HashMap::new();
    for (i, line) in src.lines().enumerate() {
        let line = line.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        let (key, raw) = line.split_once('=').ok_or_else(|| format!("line {}: no '=': {line}", i + 1))?;
        let key = key.trim();
        if key.is_empty() || !key.chars().all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '.') {
            return Err(format!("line {}: bad key '{key}'", i + 1));
        }
        let mut text = String::new();
        let mut chars = raw.trim().chars();
        while let Some(c) = chars.next() {
            if c != '\\' {
                text.push(c);
                continue;
            }
            match chars.next() {
                Some('n') => text.push('\n'),
                Some('t') => text.push('\t'),
                Some('s') => text.push(' '),
                Some('\\') => text.push('\\'),
                other => return Err(format!("line {}: bad escape '\\{}'", i + 1, other.map(String::from).unwrap_or_default())),
            }
        }
        if map.insert(key.to_owned(), text).is_some() {
            return Err(format!("line {}: key '{key}' given twice", i + 1));
        }
    }
    Ok(map)
}

/// The override next to the app (`strings/<code>.strings`), else the built-in file. A broken override is ignored.
fn load_table(lang: Lang, built_in: &str) -> Table {
    let over = std::env::current_exe()
        .ok()
        .and_then(|exe| exe.parent().map(|d| d.join("strings").join(format!("{}.strings", lang.code()))))
        .and_then(|p| std::fs::read_to_string(p).ok())
        .and_then(|src| parse(&src).ok());
    let map = over.unwrap_or_else(|| parse(built_in).unwrap_or_default());
    // the tables live as long as the app: leak them once so `tr` can hand out &'static str
    map.into_iter().map(|(k, v)| (k, &*Box::leak(v.into_boxed_str()))).collect()
}

fn tables() -> &'static [Table; 2] {
    static TABLES: OnceLock<[Table; 2]> = OnceLock::new();
    TABLES.get_or_init(|| BUILT_IN.map(|(lang, src)| load_table(lang, src)))
}

fn index(lang: Lang) -> usize {
    match lang {
        Lang::Vi => 0,
        Lang::En => 1,
    }
}

/// The text of `key` in `lang` (falls back to the other language, then to the key).
pub fn tr_in(lang: Lang, key: &'static str) -> &'static str {
    let t = tables();
    let i = index(lang);
    t[i].get(key).or_else(|| t[1 - i].get(key)).copied().unwrap_or(key)
}

/// The text of `key` in the current language.
pub fn tr(key: &'static str) -> &'static str {
    tr_in(current(), key)
}

/// The text of `key` with its `{name}` placeholders filled in (`{{` / `}}` give `{` / `}`). Used by `trf!`.
pub fn format(key: &'static str, args: &[(&str, &dyn Display)]) -> String {
    fill(tr(key), args)
}

fn fill(template: &str, args: &[(&str, &dyn Display)]) -> String {
    let mut out = String::with_capacity(template.len() + 16);
    let mut rest = template;
    while let Some(pos) = rest.find(['{', '}']) {
        out.push_str(&rest[..pos]);
        let tail = &rest[pos..];
        if tail.starts_with("{{") || tail.starts_with("}}") {
            out.push_str(&tail[..1]);
            rest = &tail[2..];
            continue;
        }
        if let Some(end) = tail.find('}').filter(|_| tail.starts_with('{')) {
            let name = &tail[1..end];
            match args.iter().find(|(n, _)| *n == name) {
                Some((_, v)) => {
                    let _ = write!(out, "{v}");
                }
                None => out.push_str(&tail[..=end]),
            }
            rest = &tail[end + 1..];
        } else {
            out.push_str(&tail[..1]);
            rest = &tail[1..];
        }
    }
    out.push_str(rest);
    out
}

/// A text with placeholders, in the current language: `trf!("module.key", name = value, ...)`.
macro_rules! trf {
    ($key:literal $(, $name:ident = $val:expr)* $(,)?) => {
        $crate::i18n::format($key, &[$((stringify!($name), &$val as &dyn std::fmt::Display)),*])
    };
}
pub(crate) use trf;

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::BTreeSet;

    fn placeholders(text: &str) -> BTreeSet<String> {
        let mut set = BTreeSet::new();
        let unescaped = text.replace("{{", "").replace("}}", "");
        let mut rest = unescaped.as_str();
        while let Some(a) = rest.find('{') {
            let Some(b) = rest[a..].find('}') else { break };
            set.insert(rest[a + 1..a + b].to_owned());
            rest = &rest[a + b + 1..];
        }
        set
    }

    fn files() -> Vec<(Lang, HashMap<String, String>)> {
        BUILT_IN.iter().map(|(l, src)| (*l, parse(src).unwrap_or_else(|e| panic!("{l:?}.strings: {e}")))).collect()
    }

    #[test]
    fn every_language_has_the_same_keys_and_placeholders() {
        let files = files();
        let (base_lang, base) = &files[0];
        for (lang, map) in &files[1..] {
            let a: BTreeSet<_> = base.keys().collect();
            let b: BTreeSet<_> = map.keys().collect();
            assert_eq!(a.difference(&b).collect::<Vec<_>>(), Vec::<&&String>::new(), "missing in {lang:?}");
            assert_eq!(b.difference(&a).collect::<Vec<_>>(), Vec::<&&String>::new(), "missing in {base_lang:?}");
            for (k, v) in base {
                assert_eq!(placeholders(v), placeholders(&map[k]), "placeholders of {k}");
            }
        }
    }

    /// Keys named in the code (tr / trf! / tr_in / the app table) exist, and every key in the files is used.
    #[test]
    fn keys_in_code_match_the_files() {
        fn walk(dir: &std::path::Path, out: &mut String) {
            for e in std::fs::read_dir(dir).unwrap().flatten() {
                let p = e.path();
                if p.is_dir() {
                    walk(&p, out);
                } else if p.extension().is_some_and(|x| x == "rs") && !p.ends_with("i18n.rs") {
                    out.push_str(&std::fs::read_to_string(&p).unwrap());
                }
            }
        }
        let mut code = String::new();
        walk(&std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("src"), &mut code);
        let mut used = BTreeSet::new();
        for pat in ["tr(\"", "trf!(\"", "label: \"", "used_by: \"", "tr_in("] {
            for (i, _) in code.match_indices(pat) {
                let rest = &code[i + pat.len()..];
                // tr_in(lang, "key"): the key is the first string inside the call
                let rest = if pat == "tr_in(" { &rest[rest.find('"').map_or(0, |q| q + 1)..] } else { rest };
                let key = &rest[..rest.find('"').unwrap_or(0)];
                if key.contains('.') && key.chars().all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '.') {
                    used.insert(key.to_owned());
                }
            }
        }
        used.insert("language.name".to_owned()); // native_name
        let keys: BTreeSet<String> = files()[0].1.keys().cloned().collect();
        let missing: Vec<_> = used.iter().filter(|k| !keys.contains(*k)).collect();
        assert!(missing.is_empty(), "keys used in code but not in strings/: {missing:?}");
        let unused: Vec<_> = keys.difference(&used).collect();
        assert!(unused.is_empty(), "keys in strings/ never used: {unused:?}");
    }

    #[test]
    fn looks_up_texts() {
        assert_eq!(tr_in(Lang::Vi, "language.name"), "Tiếng Việt");
        assert_eq!(tr_in(Lang::En, "language.name"), "English");
        assert_eq!(tr_in(Lang::En, "no.such.key"), "no.such.key");
        let used_by = fill(tr_in(Lang::En, "side_panel.used_by"), &[("flag", &"--camera"), ("tcs", &"W_1.0.41")]);
        assert_eq!(used_by, "--camera\nUsed by: W_1.0.41");
    }

    #[test]
    fn fills_placeholders() {
        let n = 3;
        assert_eq!(fill("{a} / {{b}} / {n}{x}", &[("a", &"A"), ("n", &n)]), "A / {b} / 3{x}");
        assert_eq!(fill("a}b{", &[]), "a}b{");
    }

    #[test]
    fn parses_escapes() {
        let m = parse("# c\nk.a = \\sx\\ny\\\\\\s\n").unwrap();
        assert_eq!(m["k.a"], " x\ny\\ ");
        assert!(parse("k.a = 1\nk.a = 2").is_err());
        assert!(parse("no equal sign").is_err());
    }
}
