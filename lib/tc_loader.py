"""Test case file (auto-test.yaml) -> bash, for auto-test.sh.

Output: one tc_<arg>() function per test case, W_TCS / SL_TCS (run order) and tc_meta <tc> <field> (drive, requires,
needs, start, allows_camera - see the top of auto-test.yaml).
Usage: python3 -I tc_loader.py FILE
"""
import re, sys

# Reads the subset of YAML the file uses (no PyYAML needed): mappings, "- " lists, [a, b] lists, plain / 'single' /
# "double" quoted scalars, | and |- blocks, # comments. Errors: "file:line: message" on stderr, exit code 1.

PATH = sys.argv[1]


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
            if not s.endswith("'") or len(s) < 2: raise Err(f"{no}: thiếu dấu ' đóng chuỗi")
            body = s[1:-1]
            if re.search(r"(?<!')'(?!')", body.replace("''", "")): raise Err(f"{no}: dấu ' trong chuỗi '...' phải viết thành ''")
            return body.replace("''", "'")
        if s.startswith('"'):
            out, i = [], 1
            esc = {'"': '"', "\\": "\\", "/": "/", "n": "\n", "t": "\t", "0": "\0", " ": " ", "$": "\\$"}
            while i < len(s):
                c = s[i]
                if c == "\\" and i + 1 < len(s):
                    if s[i + 1] not in esc: raise Err(f'{no}: chuỗi "..." không hỗ trợ \\{s[i + 1]} (dùng chuỗi \'...\')')
                    out.append(esc[s[i + 1]]); i += 2; continue
                if c == '"':
                    if s[i + 1:].strip(): raise Err(f"{no}: có ký tự sau dấu \" đóng chuỗi")
                    return "".join(out)
                out.append(c); i += 1
            raise Err(f'{no}: thiếu dấu " đóng chuỗi')
        if s.startswith("[") :
            if not s.endswith("]"): raise Err(f"{no}: danh sách [..] phải nằm trên một dòng")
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
        if s.startswith(("{", "&", "*", "!", ">", "|")): raise Err(f"{no}: cú pháp YAML không hỗ trợ: {s[:20]}")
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
            if li < content_ind: raise Err(f"{n}: thụt lề trong khối | không đều")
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
                if l[0] > ind: raise Err(f"{l[2]}: thụt lề sai")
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
            if l[0] > ind: raise Err(f"{l[2]}: thụt lề sai")
            if l[1] == "-" or l[1].startswith("- "): break
            m = KEY.match(strip_comment(l[1]))
            if not m: raise Err(f"{l[2]}: cần dạng 'khoá: giá trị': {l[1][:40]}")
            k = m.group(1)
            if k in d: raise Err(f"{l[2]}: khoá '{k}' bị lặp")
            d[k] = value_after(m.group(2), ind, l[2])
        return Node(d, first[2])

    if peek() is None: raise Err("1: file rỗng")
    root = block(peek()[0])
    if peek() is not None: raise Err(f"{peek()[2]}: thụt lề sai")
    return root


def text_list(node, what):
    """str or list of str -> list of str"""
    if node is None or node.v is None: return []
    if isinstance(node.v, str): return [node.v]
    if isinstance(node.v, list):
        out = []
        for it in node.v:
            if not isinstance(it.v, str): raise Err(f"{it.line}: mỗi dòng của '{what}' phải là một chuỗi lệnh")
            out.append(it.v)
        return out
    raise Err(f"{node.line}: '{what}' phải là chuỗi hoặc danh sách chuỗi")


def sq(s):
    return "'" + s.replace("'", "'\\''") + "'"


TC_KEYS = {"id", "arg", "platform", "drive", "requires", "needs", "start", "allows_camera", "title", "description",
           "setup", "steps", "cleanup"}
# apps a test case can require (auto-test.sh: app_var)
REQUIRES = {"app1", "ax1", "ax2", "lapp", "camera", "map3p", "phone", "vc", "btm", "call", "man", "gleo", "guide_pkg"}
# what the device / vehicle must support
NEEDS = {"s1s2", "safety_popup", "dev_mode", "touch"}
STARTS = {"default", "first_boot"}


def word_list(node, what, allowed):
    """[a, b] of known words -> "a b" (empty when missing)"""
    if node is None or node.v is None: return ""
    if not isinstance(node.v, list): raise Err(f"{node.line}: '{what}' phải là danh sách [a, b]")
    words = []
    for it in node.v:
        if not isinstance(it.v, str) or it.v not in allowed:
            raise Err(f"{it.line}: '{what}' không có giá trị '{it.v}' (dùng: {', '.join(sorted(allowed))})")
        if it.v not in words: words.append(it.v)
    return " ".join(words)
STEP_KEYS = {"action", "run", "checks", "step"}


def compile_(root):
    if not isinstance(root.v, dict) or "test_cases" not in root.v:
        raise Err("1: thiếu khoá 'test_cases:'")
    tcs = root.v["test_cases"]
    if not isinstance(tcs.v, list) or not tcs.v: raise Err(f"{tcs.line}: 'test_cases' phải là danh sách test case")
    out, fam, meta, seen = [], {"W": [], "SL": []}, [], {}
    for tc in tcs.v:
        if not isinstance(tc.v, dict): raise Err(f"{tc.line}: mỗi test case phải có dạng '- id: ...'")
        d = tc.v
        for k in d:
            if k not in TC_KEYS: raise Err(f"{d[k].line}: khoá '{k}' không hợp lệ (dùng: {', '.join(sorted(TC_KEYS))})")
        if "id" not in d or not isinstance(d["id"].v, str): raise Err(f"{tc.line}: test case thiếu 'id'")
        tid = d["id"].v
        arg = d["arg"].v if "arg" in d else re.sub(r"^TC_", "", tid)
        if not isinstance(arg, str) or not re.match(r"^(W|SL)_[0-9][0-9.]*$", arg):
            raise Err(f"{tc.line}: '{tid}': arg phải có dạng W_1.0.x hoặc SL_1.0.x (hoặc id TC_W_1.0.x)")
        if "arg" in d and tid != "TC_" + arg: raise Err(f"{tc.line}: id '{tid}' không khớp với arg '{arg}' (id phải là TC_{arg})")
        if arg in seen: raise Err(f"{tc.line}: '{tid}' trùng với test case ở dòng {seen[arg]}")
        seen[arg] = tc.line
        platform = d["platform"].v if "platform" in d else arg.split("_")[0]
        if platform != arg.split("_")[0]: raise Err(f"{d['platform'].line}: platform '{platform}' không khớp với '{arg}'")
        drive = (d["drive"].v if "drive" in d else "LHD/RHD") or "LHD/RHD"
        if drive not in ("LHD", "RHD", "LHD/RHD"): raise Err(f"{d['drive'].line}: drive phải là LHD, RHD hoặc LHD/RHD")
        if drive != "LHD/RHD": meta.append((arg, "drive", drive))
        for key, allowed in (("requires", REQUIRES), ("needs", NEEDS)):
            words = word_list(d.get(key), key, allowed)
            if words: meta.append((arg, key, words))
        start = d["start"].v if "start" in d else "default"
        if start not in STARTS: raise Err(f"{d['start'].line}: start phải là {' hoặc '.join(sorted(STARTS))}")
        if start != "default": meta.append((arg, "start", start))
        cam = d["allows_camera"].v if "allows_camera" in d else "false"
        if cam not in ("true", "false"): raise Err(f"{d['allows_camera'].line}: allows_camera phải là true hoặc false")
        if cam == "true": meta.append((arg, "allows_camera", "true"))
        steps = d.get("steps")
        if steps is None or not isinstance(steps.v, list) or not steps.v:
            raise Err(f"{tc.line}: '{tid}' thiếu 'steps' (danh sách bước)")
        fam[platform].append(arg)
        fn = "tc_" + arg.replace(".", "_")
        b = [f"# yaml:{tc.line} TC_{arg}", f"{fn}() {{", "  local __yt_n"]
        b += text_list(d.get("setup"), "setup")
        for st in steps.v:
            if not isinstance(st.v, dict): raise Err(f"{st.line}: mỗi bước phải là mapping (action / run / checks)")
            s = st.v
            for k in s:
                if k not in STEP_KEYS: raise Err(f"{s[k].line}: khoá '{k}' không hợp lệ trong bước (dùng: action, run, checks, step)")
            action = s["action"].v if "action" in s else None
            if action is not None and not isinstance(action, str): raise Err(f"{s['action'].line}: action phải là chuỗi")
            run, checks = text_list(s.get("run"), "run"), text_list(s.get("checks"), "checks")
            if action is None and not run and not checks: raise Err(f"{st.line}: bước rỗng")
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
        raise Err(f"0: không đọc được file: {e.strerror}")
    sys.stdout.write(compile_(load(text)))
except Err as e:
    no, _, msg = str(e).partition(": ")
    sys.stderr.write(f"{PATH}:{no}: {msg}\n")
    sys.exit(1)
