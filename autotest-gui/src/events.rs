//! The machine-readable contract between auto-test.sh and the GUI.
//!
//! The GUI starts the script with `--events`; besides its human log, the script then prints one line per event:
//! `@event ` followed by a flat JSON object whose values are all strings, e.g.
//! `@event {"ev":"step","tc":"W_1.0.5","step":"Step2","status":"FAIL","msg":"..."}`.
//! The UI state is driven only by these events; the log text is just shown, so it can change (or be translated)
//! without breaking the GUI. The list of events is documented in `auto-test.sh --help`.

use std::collections::HashMap;

/// Prefix of an event line on the script's stdout.
pub const PREFIX: &str = "@event ";

/// Result of a test case or a step, as auto-test.sh writes it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Verdict {
    Pass,
    Fail,
    Blocked,
    NotApplicable,
}

impl Verdict {
    pub fn parse(s: &str) -> Verdict {
        match s {
            "PASS" => Verdict::Pass,
            "FAIL" => Verdict::Fail,
            "BLOCKED" => Verdict::Blocked,
            _ => Verdict::NotApplicable,
        }
    }
    pub fn as_str(self) -> &'static str {
        match self {
            Verdict::Pass => "PASS",
            Verdict::Fail => "FAIL",
            Verdict::Blocked => "BLOCKED",
            Verdict::NotApplicable => "N/A",
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub enum Event {
    TcStart { tc: String },
    Step { tc: String, step: String, status: Verdict, msg: String },
    /// annotated screenshot of a step that did not pass
    Image { tc: String, step: String, path: String },
    TcEnd { tc: String, status: Verdict },
    /// result folder, relative to the script's working directory unless absolute
    ResultDir { path: String },
    EnvSummary { errors: u32, warnings: u32 },
    RunResult { status: Verdict, pass: u32, fail: u32, blocked: u32, na: u32, report: String },
}

/// The event carried by a line of the script's output; None for ordinary log lines (and unknown / malformed events,
/// which an older or newer script may print).
pub fn parse(line: &str) -> Option<Event> {
    let fields = parse_object(line.strip_prefix(PREFIX)?.trim())?;
    let s = |k: &str| fields.get(k).cloned().unwrap_or_default();
    let n = |k: &str| fields.get(k).and_then(|v| v.parse().ok()).unwrap_or(0);
    let v = |k: &str| Verdict::parse(&s(k));
    Some(match fields.get("ev")?.as_str() {
        "tc_start" => Event::TcStart { tc: s("tc") },
        "step" => Event::Step { tc: s("tc"), step: s("step"), status: v("status"), msg: s("msg") },
        "image" => Event::Image { tc: s("tc"), step: s("step"), path: s("path") },
        "tc_end" => Event::TcEnd { tc: s("tc"), status: v("status") },
        "result_dir" => Event::ResultDir { path: s("path") },
        "env_summary" => Event::EnvSummary { errors: n("errors"), warnings: n("warnings") },
        "result" => Event::RunResult {
            status: v("status"),
            pass: n("pass"),
            fail: n("fail"),
            blocked: n("blocked"),
            na: n("na"),
            report: s("report"),
        },
        _ => return None,
    })
}

/// A line that belongs to the event channel (hidden from the log shown to the user).
pub fn is_event_line(line: &str) -> bool {
    line.starts_with(PREFIX)
}

/// `{"key":"value",...}` with string values only (what auto-test.sh's `emit` writes).
fn parse_object(text: &str) -> Option<HashMap<String, String>> {
    let mut chars = text.chars().peekable();
    let mut out = HashMap::new();
    let skip_ws = |c: &mut std::iter::Peekable<std::str::Chars>| {
        while c.peek().is_some_and(|ch| ch.is_whitespace()) {
            c.next();
        }
    };
    fn string(c: &mut std::iter::Peekable<std::str::Chars>) -> Option<String> {
        if c.next()? != '"' {
            return None;
        }
        let mut s = String::new();
        loop {
            match c.next()? {
                '"' => return Some(s),
                '\\' => match c.next()? {
                    'n' => s.push('\n'),
                    't' => s.push('\t'),
                    'r' => s.push('\r'),
                    '/' => s.push('/'),
                    '\\' => s.push('\\'),
                    '"' => s.push('"'),
                    'u' => {
                        let hex: String = (0..4).filter_map(|_| c.next()).collect();
                        s.push(char::from_u32(u32::from_str_radix(&hex, 16).ok()?).unwrap_or('\u{fffd}'));
                    }
                    _ => return None,
                },
                ch => s.push(ch),
            }
        }
    }
    skip_ws(&mut chars);
    if chars.next()? != '{' {
        return None;
    }
    loop {
        skip_ws(&mut chars);
        if chars.peek() == Some(&'}') && out.is_empty() {
            chars.next();
            break;
        }
        let key = string(&mut chars)?;
        skip_ws(&mut chars);
        if chars.next()? != ':' {
            return None;
        }
        skip_ws(&mut chars);
        let value = string(&mut chars)?;
        out.insert(key, value);
        skip_ws(&mut chars);
        match chars.next()? {
            ',' => continue,
            '}' => break,
            _ => return None,
        }
    }
    skip_ws(&mut chars);
    chars.next().is_none().then_some(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_every_event() {
        assert_eq!(parse(r#"@event {"ev":"tc_start","tc":"SL_1.0.13"}"#), Some(Event::TcStart { tc: "SL_1.0.13".into() }));
        assert_eq!(
            parse(r#"@event {"ev":"step","tc":"W_1.0.5","step":"Step2","status":"FAIL","msg":"Guide x=0..10, \"S2\"\tà\\b\nc"}"#),
            Some(Event::Step { tc: "W_1.0.5".into(), step: "Step2".into(), status: Verdict::Fail, msg: "Guide x=0..10, \"S2\"\tà\\b\nc".into() })
        );
        assert_eq!(
            parse(r#"@event {"ev":"image","tc":"W_1.0.5","step":"Step2","path":"/r/FAIL_TC_W_1.0.5_Step2.png"}"#),
            Some(Event::Image { tc: "W_1.0.5".into(), step: "Step2".into(), path: "/r/FAIL_TC_W_1.0.5_Step2.png".into() })
        );
        assert_eq!(parse(r#"@event {"ev":"tc_end","tc":"W_1.0.5","status":"N/A"}"#), Some(Event::TcEnd { tc: "W_1.0.5".into(), status: Verdict::NotApplicable }));
        assert_eq!(parse(r#"@event {"ev":"result_dir","path":"./TC_fullscreen_1"}"#), Some(Event::ResultDir { path: "./TC_fullscreen_1".into() }));
        assert_eq!(parse(r#"@event {"ev":"env_summary","errors":"0","warnings":"2"}"#), Some(Event::EnvSummary { errors: 0, warnings: 2 }));
        assert_eq!(
            parse(r#"@event {"ev":"result","status":"PASS","pass":"3","fail":"0","blocked":"0","na":"1","report":"r/report.html"}"#),
            Some(Event::RunResult { status: Verdict::Pass, pass: 3, fail: 0, blocked: 0, na: 1, report: "r/report.html".into() })
        );
    }

    #[test]
    fn ignores_log_lines_and_bad_events() {
        assert_eq!(parse("[18:40:00] TC_W_1.0.5: BLOCKED"), None);
        assert_eq!(parse("[18:40:00] Thư mục kết quả: ./TC_fullscreen_1"), None);
        assert_eq!(parse(r#"@event {"ev":"later_event","x":"1"}"#), None);
        assert_eq!(parse(r#"@event {"ev":"tc_start","tc":"W_1.0.1""#), None);
        assert_eq!(parse(r#"@event {"ev":"tc_start"} trailing"#), None);
        assert!(is_event_line(r#"@event {"ev":"tc_start","tc":"W_1.0.1"}"#));
        assert!(!is_event_line("[18:40:00] log"));
    }
}
