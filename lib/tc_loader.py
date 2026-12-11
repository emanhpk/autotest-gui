"""Test case file (auto-test.yaml) -> bash, for auto-test.sh.

Output: one tc_<arg>() function per test case, W_TCS / SL_TCS (run order) and tc_meta <tc> <field> (drive, requires,
needs, start, allows_camera - see the top of auto-test.yaml).
Usage: python3 -I tc_loader.py FILE [LANG]   (LANG: vi (default) or en, the language of the error messages)
"""
import os, re, sys

# Reads the subset of YAML the file uses (no PyYAML needed): mappings, "- " lists, [a, b] lists, plain / 'single' /
# "double" quoted scalars, | and |- blocks, # comments. Errors: "file:line: message" on stderr, exit code 1.

PATH = sys.argv[1]
LANG = sys.argv[2] if len(sys.argv) > 2 else "vi"


def _strings(lang):
    """lib/strings/<lang>.strings: "key = text" lines (escapes \\n \\t \\s \\\\), as auto-test.sh reads them."""
    table = {}
    try:
        lines = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "strings", lang + ".strings"), encoding="utf-8").read().splitlines()
    except OSError:
        return table
    for line in lines:
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, text = (p.strip() for p in line.split("=", 1))
        text = re.sub(r"\\(.)", lambda m: {"n": "\n", "t": "\t", "s": " ", "\\": "\\"}.get(m.group(1), m.group(0)), text)
        table[key] = text
    return table


STRINGS = _strings(LANG)


def T(key, **args):
    """The text of <key> in LANG with its {name} placeholders filled in."""
    text = STRINGS.get(key, key)
    for name, value in args.items():
        text = text.replace("{" + name + "}", str(value))
    return text


class Err(Exception):
    pass


class Node:
    __slots__ = ("v", "line")

    def __init__(self, v, line):
        self.v, self.line = v, line


def load(text):
    raw = text.replace("\r\n", "\n").replace("\t", "    ").split("\n")
    lines = []   # [indent, content, lineno, rawline]
    for no, l in enumerate(raw, 1):
        s = l.strip()
        if not s or s.startswith("#"):
            lines.append([None, "", no, l]); continue
        lines.append([len(l) - len(l.lstrip(" ")), l.strip(), no, l])
    pos = [0]

    def skip():
        while pos[0] < len(lines) and lines[pos[0]][0] is None:
            pos[0] += 1

    def peek():
        skip()
        return lines[pos[0]] if pos[0] < len(lines) else None

    def strip_comment(s):
        q = None
        for i, c in enumerate(s):
            if q:
                if c == q:
                    if q == "'" and i + 1 < len(s) and s[i + 1] == "'": continue
                    q = None
                elif q == '"' and c == "\\": pass
            elif c in "'\"" and (i == 0 or s[i - 1] in " [,:"):
                q = c
            elif c == "#" and (i == 0 or s[i - 1] == " "):
                return s[:i].rstrip()
        return s

    def scalar(s, no):
        s = s.strip()
        if s.startswith("'"):
            if not s.endswith("'") or len(s) < 2: raise Err(f"{no}: " + T("loader.no_closing_single"))
            body = s[1:-1]
            if re.search(r"(?<!')'(?!')", body.replace("''", "")): raise Err(f"{no}: " + T("loader.single_in_single"))
            return body.replace("''", "'")
        if s.startswith('"'):
            out, i = [], 1
            esc = {'"': '"', "\\": "\\", "/": "/", "n": "\n", "t": "\t", "0": "\0", " ": " ", "$": "\\$"}
            while i < len(s):
                c = s[i]
                if c == "\\" and i + 1 < len(s):
                    if s[i + 1] not in esc: raise Err(f"{no}: " + T("loader.bad_escape", esc=s[i + 1]))
                    out.append(esc[s[i + 1]]); i += 2; continue
                if c == '"':
                    if s[i + 1:].strip(): raise Err(f"{no}: " + T("loader.after_double"))
                    return "".join(out)
                out.append(c); i += 1
            raise Err(f"{no}: " + T("loader.no_closing_double"))
        if s.startswith("[") :
            if not s.endswith("]"): raise Err(f"{no}: " + T("loader.list_one_line"))
            inner = s[1:-1].strip()
            if not inner: return []
            items, cur, q = [], "", None
            for c in inner:
                if q:
                    cur += c
                    if c == q: q = None
                elif c in "'\"":
                    q = c; cur += c
                elif c == ",":
                    items.append(cur); cur = ""
                else:
                    cur += c
            items.append(cur)
            return [Node(scalar(x, no), no) for x in items]
        if s in ("~", "null"): return None
        if s.startswith(("{", "&", "*", "!", ">", "|")): raise Err(f"{no}: " + T("loader.unsupported", text=s[:20]))
        return s

    def block_scalar(ind, mode, no):
        out = []
        content_ind = None
        while pos[0] < len(lines):
            i, c, n, r = lines[pos[0]]
            if r.strip() == "":
                out.append(""); pos[0] += 1; continue
            li = len(r) - len(r.lstrip(" "))
            if li <= ind: break
            if content_ind is None: content_ind = li
            if li < content_ind: raise Err(f"{n}: " + T("loader.block_indent"))
            out.append(r[content_ind:]); pos[0] += 1
        while out and out[-1] == "": out.pop()
        text = "\n".join(out)
        return text if mode == "|-" else text + "\n"

    KEY = re.compile(r'^([A-Za-z_][A-Za-z0-9_-]*)\s*:(?:\s+(.*))?$')

    def value_after(rest, ind, no):
        rest = strip_comment(rest or "").strip()
        if rest in ("|", "|-"):
            pos[0] += 1
            return Node(block_scalar(ind, rest, no), no)
        pos[0] += 1
        if rest:
            return Node(scalar(rest, no), no)
        nxt = peek()
        if nxt and nxt[0] > ind:
            return block(nxt[0])
        if nxt and nxt[0] == ind and (nxt[1] == "-" or nxt[1].startswith("- ")):
            return block(ind)
        return Node(None, no)

    def block(ind):
        first = peek()
        if first[1] == "-" or first[1].startswith("- "):
            items = []
            while True:
                l = peek()
                if not l or l[0] < ind: break
                if l[0] > ind: raise Err(f"{l[2]}: " + T("loader.bad_indent"))
                if not (l[1] == "-" or l[1].startswith("- ")): break
                rest = l[1][1:].strip()
                no = l[2]
                if not rest:
                    pos[0] += 1
                    nxt = peek()
                    items.append(block(nxt[0]) if nxt and nxt[0] > ind else Node(None, no)); continue
                if KEY.match(strip_comment(rest)) and not rest.startswith(("'", '"')):
                    # "- key: v" : a mapping whose first key sits after the dash
                    l[0] = ind + (len(l[1]) - len(rest)); l[1] = rest
                    items.append(block(l[0])); continue
                if strip_comment(rest) in ("|", "|-"):
                    pos[0] += 1; items.append(Node(block_scalar(ind, strip_comment(rest), no), no)); continue
                pos[0] += 1
                items.append(Node(scalar(strip_comment(rest), no), no))
            return Node(items, first[2])
        d = {}
        while True:
            l = peek()
            if not l or l[0] < ind: break
            if l[0] > ind: raise Err(f"{l[2]}: " + T("loader.bad_indent"))
            if l[1] == "-" or l[1].startswith("- "): break
            m = KEY.match(strip_comment(l[1]))
            if not m: raise Err(f"{l[2]}: " + T("loader.need_key", text=l[1][:40]))
            k = m.group(1)
            if k in d: raise Err(f"{l[2]}: " + T("loader.dup_key", k=k))
            d[k] = value_after(m.group(2), ind, l[2])
        return Node(d, first[2])

    if peek() is None: raise Err("1: " + T("loader.empty"))
    root = block(peek()[0])
    if peek() is not None: raise Err(f"{peek()[2]}: " + T("loader.bad_indent"))
    return root


def text_list(node, what):
    """str or list of str -> list of str"""
    if node is None or node.v is None: return []
    if isinstance(node.v, str): return [node.v]
    if isinstance(node.v, list):
        out = []
        for it in node.v:
            if not isinstance(it.v, str): raise Err(f"{it.line}: " + T("loader.line_not_cmd", what=what))
            out.append(it.v)
        return out
    raise Err(f"{node.line}: " + T("loader.not_str_list", what=what))


def sq(s):
    return "'" + s.replace("'", "'\\''") + "'"


TC_KEYS = {"id", "arg", "platform", "drive", "requires", "needs", "start", "allows_camera", "title", "description",
           "setup", "steps", "cleanup"}
# apps a test case can require (auto-test.sh: app_var)
REQUIRES = {"app1", "ax1", "ax2", "lapp", "camera", "map3p", "phone", "vc", "btm", "call", "man", "gleo", "guide_pkg", "aa", "webos", "vdc"}
# what the device / vehicle must support
NEEDS = {"s1s2", "safety_popup", "dev_mode", "touch"}
STARTS = {"default", "first_boot"}


def word_list(node, what, allowed):
    """[a, b] of known words -> "a b" (empty when missing)"""
    if node is None or node.v is None: return ""
    if not isinstance(node.v, list): raise Err(f"{node.line}: " + T("loader.not_list", what=what))
    words = []
    for it in node.v:
        if not isinstance(it.v, str) or it.v not in allowed:
            raise Err(f"{it.line}: " + T("loader.bad_value", what=what, v=it.v, allowed=', '.join(sorted(allowed))))
        if it.v not in words: words.append(it.v)
    return " ".join(words)
STEP_KEYS = {"action", "run", "checks", "step"}


def compile_(root):
    if not isinstance(root.v, dict) or "test_cases" not in root.v:
        raise Err("1: " + T("loader.no_test_cases"))
    tcs = root.v["test_cases"]
    if not isinstance(tcs.v, list) or not tcs.v: raise Err(f"{tcs.line}: " + T("loader.tcs_not_list"))
    out, fam, meta, seen = [], {"W": [], "SL": []}, [], {}
    for tc in tcs.v:
        if not isinstance(tc.v, dict): raise Err(f"{tc.line}: " + T("loader.tc_form"))
        d = tc.v
        for k in d:
            if k not in TC_KEYS: raise Err(f"{d[k].line}: " + T("loader.bad_key", k=k, allowed=', '.join(sorted(TC_KEYS))))
        if "id" not in d or not isinstance(d["id"].v, str): raise Err(f"{tc.line}: " + T("loader.no_id"))
        tid = d["id"].v
        arg = d["arg"].v if "arg" in d else re.sub(r"^TC_", "", tid)
        if not isinstance(arg, str) or not re.match(r"^(W|SL)_[0-9][0-9.]*$", arg):
            raise Err(f"{tc.line}: " + T("loader.bad_arg", tid=tid))
        if "arg" in d and tid != "TC_" + arg: raise Err(f"{tc.line}: " + T("loader.id_arg", tid=tid, arg=arg))
        if arg in seen: raise Err(f"{tc.line}: " + T("loader.dup_tc", tid=tid, line=seen[arg]))
        seen[arg] = tc.line
        platform = d["platform"].v if "platform" in d else arg.split("_")[0]
        if platform != arg.split("_")[0]: raise Err(f"{d['platform'].line}: " + T("loader.platform", platform=platform, arg=arg))
        drive = (d["drive"].v if "drive" in d else "LHD/RHD") or "LHD/RHD"
        if drive not in ("LHD", "RHD", "LHD/RHD"): raise Err(f"{d['drive'].line}: " + T("loader.drive"))
        if drive != "LHD/RHD": meta.append((arg, "drive", drive))
        for key, allowed in (("requires", REQUIRES), ("needs", NEEDS)):
            words = word_list(d.get(key), key, allowed)
            if words: meta.append((arg, key, words))
        start = d["start"].v if "start" in d else "default"
        if start not in STARTS: raise Err(f"{d['start'].line}: " + T("loader.start", values=T('loader.or').join(sorted(STARTS))))
        if start != "default": meta.append((arg, "start", start))
        cam = d["allows_camera"].v if "allows_camera" in d else "false"
        if cam not in ("true", "false"): raise Err(f"{d['allows_camera'].line}: " + T("loader.allows_camera"))
        if cam == "true": meta.append((arg, "allows_camera", "true"))
        steps = d.get("steps")
        if steps is None or not isinstance(steps.v, list) or not steps.v:
            raise Err(f"{tc.line}: " + T("loader.no_steps", tid=tid))
        fam[platform].append(arg)
        fn = "tc_" + arg.replace(".", "_")
        b = [f"# yaml:{tc.line} TC_{arg}", f"{fn}() {{", "  local __yt_n"]
        # A variable set in a step's checks (e.g. local sw=$LAST_LAYOUT) is not set when the step's run fails and its
        # checks are skipped: declare it empty up front, or a later step that reads it stops the TC under set -u.
        later = []
        for st in steps.v:
            if isinstance(st.v, dict):
                for line in text_list(st.v.get("checks"), "checks"):
                    for v in re.findall(r"(?:^|;)\s*local\s+([A-Za-z_][A-Za-z0-9_]*)=", line):
                        if v not in later: later.append(v)
        if later: b[-1] += " " + " ".join(f'{v}=""' for v in later)
        b += text_list(d.get("setup"), "setup")
        for st in steps.v:
            if not isinstance(st.v, dict): raise Err(f"{st.line}: " + T("loader.step_form"))
            s = st.v
            for k in s:
                if k not in STEP_KEYS: raise Err(f"{s[k].line}: " + T("loader.bad_step_key", k=k))
            action = s["action"].v if "action" in s else None
            if action is not None and not isinstance(action, str): raise Err(f"{s['action'].line}: " + T("loader.action_str"))
            run, checks = text_list(s.get("run"), "run"), text_list(s.get("checks"), "checks")
            if action is None and not run and not checks: raise Err(f"{st.line}: " + T("loader.empty_step"))
            b.append(f"# yaml:{st.line} TC_{arg}")
            if action is not None:
                b.append(f'log "{action}"')
            if not checks:
                b += run; continue
            if not run:
                b += checks; continue
            name = s["step"].v if "step" in s else None
            if not name:
                m = re.match(r"^expect_\w+\s+([A-Za-z0-9_.]+)", checks[0])
                name = m.group(1) if m else (re.sub(r"^Step\s*([0-9]+[a-z]?).*", r"Step\1", action) if action and re.match(r"^Step\s*[0-9]", action) else "-")
            b.append("__yt_n=${#SUMMARY[@]}")
            b.append("if")
            b += run
            b.append("then")
            b += checks
            b.append(f"else yaml_step_failed {sq(name)} \"$__yt_n\" {sq(run[-1].splitlines()[0])}; fi")
        if d.get("cleanup") is not None:
            b.append(f"# yaml:{d['cleanup'].line} TC_{arg} cleanup")
            b += text_list(d.get("cleanup"), "cleanup")
        b.append("}")
        out += b
    out.append("W_TCS=(" + " ".join(fam["W"]) + ")")
    out.append("SL_TCS=(" + " ".join(fam["SL"]) + ")")
    out.append("tc_meta() {   # <tc> <field>: drive | requires | needs | start | allows_camera (empty = default)")
    out.append('  case "$1:$2" in')
    for a, k, v in meta: out.append(f"    {a}:{k}) echo {sq(v)} ;;")
    out.append("  esac")
    out.append("}")
    return "\n".join(out) + "\n"


try:
    try:
        text = open(PATH, encoding="utf-8-sig").read()
    except OSError as e:
        raise Err("0: " + T("loader.unreadable", err=e.strerror))
    sys.stdout.write(compile_(load(text)))
except Err as e:
    no, _, msg = str(e).partition(": ")
    sys.stderr.write(f"{PATH}:{no}: {msg}\n")
    sys.exit(1)
