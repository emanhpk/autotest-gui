# shellcheck shell=bash
# lib/results.sh - Results: result folder, record (one step result + evidence), the TC status, report.html.
# Sourced by auto-test.sh (not run on its own); uses the settings and state variables it defines.

make_result_dir() {
  local base dest
  # current folder, else the script's folder, else home: whichever is writable
  for base in . "$SCRIPT_DIR" "${HOME:-}"; do [ -n "$base" ] && [ -d "$base" ] && [ -w "$base" ] && break; base=""; done
  [ -z "$base" ] && { log "$(msg env.tag_err) $(msg results.no_writable_dir dir "$SCRIPT_DIR")"; exit 4; }
  dest="$base/TC_fullscreen_$(date +%Y%m%d_%H%M%S)"
  mkdir -p "$dest" || { log "$(msg env.tag_err) $(msg results.cannot_create dir "$dest")"; exit 4; }
  mv "$TMP_ROOT"/* "$TMP_ROOT"/.[!.]* "$dest"/ 2>/dev/null
  rm -rf "$TMP_ROOT"; TMP_ROOT=""
  ROOT=$dest; LOG="$ROOT/result.log"; OUT="$ROOT"
  [ "$base" != . ] && log "$(msg results.saved_elsewhere dir "$ROOT")"
  log "$(msg results.dir dir "$ROOT")"
  emit result_dir path "$ROOT"
}
ROWS=""   # set in main: TSV of every result for report.html
record() {
  local step="$1" st="$2" msg="$3" name img
  name=$([ "$step" = - ] && echo setup || echo "$step")
  log "  => $st $step: $msg"
  emit step tc "$TC" step "$step" status "$st" msg "$msg"
  img="$OUT/$name.png"
  if [ "$st" != N/A ]; then
    [ -s "$img" ] || shot "$name"
    if [ "$st" != PASS ] && [ -s "$img" ]; then
      local fail="$ROOT/${st}_TC_${TC}_$name.png"
      annotate "$img" "$fail" "TC_$TC $step $st: $msg"
      img=$fail; log "  $(msg results.fail_image path "$fail")"
      emit image tc "$TC" step "$step" path "$fail"
    fi
  else img=""; fi
  SUMMARY+=("$TC$SEP$step$SEP$st$SEP$msg$SEP$img")
  [ -n "$ROWS" ] && printf '%s\t%s\t%s\t%s\t%s\n' "$TC" "$step" "$st" "$msg" "${img#$ROOT/}" >> "$ROWS"
}
# A step of the YAML whose last "run" command failed: its checks were skipped. FAIL, unless the command recorded a result.
yaml_step_failed() {   # <step> <SUMMARY size before the step> <command>
  [ "${#SUMMARY[@]}" -gt "$2" ] && return
  record "$1" FAIL "$(msg results.action_failed cmd "$3")"
}

# Copy of a screenshot with the real on-screen frames of the test apps, the app area (S2) and the error text
annotate() {
  local src="$1" dst="$2" text="$3" args=() p f
  [ -n "${S2_L:-}" ] && args+=("App area S2|$S2_L $S2_T $S2_R $S2_B|#ffd400")
  for p in "$MAP_PKG" "$GUIDE_PKG" "${APP1%%/*}" "${LAPP%%/*}"; do
    [ -z "$p" ] && continue; f=$(frame "$p"); [ -n "$f" ] && args+=("${p##*.}|$f|")
  done
  "$PY" -I - "$src" "$dst" "$text" "${args[@]}" <<'EOF' 2>/dev/null || cp "$src" "$dst"
import sys
from PIL import Image, ImageDraw, ImageFont
src, dst, text, rects = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
im = Image.open(src).convert("RGB"); d = ImageDraw.Draw(im)
W, H = im.size; fs = max(18, H // 40)
def font(size):
    for f in ("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"):
        try: return ImageFont.truetype(f, size)
        except Exception: pass
    return ImageFont.load_default()
F, Fs = font(fs), font(int(fs * 0.8))
colors = ["#ff3b30", "#34c759", "#0a84ff", "#ff9f0a", "#bf5af2"]
for i, r in enumerate(rects):
    label, box, color = (r.split("|") + [""])[:3]
    l, t, rr, b = map(int, box.split())
    color = color or colors[i % len(colors)]
    w = max(3, fs // 6)
    d.rectangle([l + w // 2, t + w // 2, rr - w // 2, b - w // 2], outline=color, width=w)
    tag = f"{label} x={l}..{rr} y={t}..{b}"
    ty = b - fs * 1.4 if label.startswith("App area") else t + w
    tw = d.textlength(tag, font=Fs)
    d.rectangle([l + w, ty, l + w + tw + 12, ty + fs], fill="black")
    d.text((l + w + 6, ty), tag, fill=color, font=Fs)
# error banner (wrapped)
words, lines, cur = text.split(), [], ""
for wd in words:
    if d.textlength(cur + " " + wd, font=F) > W - 40 and cur: lines.append(cur); cur = wd
    else: cur = (cur + " " + wd).strip()
lines.append(cur)
bh = (fs + 8) * len(lines) + 16
d.rectangle([0, 0, W, bh], fill=(160, 0, 0))
for i, ln in enumerate(lines): d.text((20, 8 + i * (fs + 8)), ln, fill="white", font=F)
im.save(dst)
EOF
}

tc_status() {   # overall status of one TC from SUMMARY
  local st=PASS r t s stt
  for r in "${SUMMARY[@]}"; do
    IFS=$SEP read -r t s stt _ <<<"$r"; [ "$t" = "$1" ] || continue
    case "$stt" in PASS) ;; N/A) [ $st = PASS ] && st=N/A ;; BLOCKED) [ $st = FAIL ] || st=BLOCKED ;; *) st=FAIL ;; esac
  done
  echo $st
}
# report.html: every step with its screenshot, plus the video of each TC
write_report() {
  "$PY" -I - "$ROOT" "$1" "$PRODUCT $PLATFORM $DRIVE $EV_TYPE ${DISP_W}x${DISP_H}" "$(date '+%Y-%m-%d %H:%M')" <<'EOF'
import sys, os, html, collections
root, final, device, when = sys.argv[1:5]
rows = [l.rstrip("\n").split("\t") for l in open(os.path.join(root, ".rows.tsv"), encoding="utf-8") if l.strip()]
by = collections.OrderedDict()
for tc, step, st, msg, img in rows: by.setdefault(tc, []).append((step, st, msg, img))
color = {"PASS": "#1e8e3e", "FAIL": "#d93025", "BLOCKED": "#e37400", "N/A": "#80868b"}
def tc_status(items):
    s = [i[1] for i in items]
    return "FAIL" if "FAIL" in s else "BLOCKED" if "BLOCKED" in s else "N/A" if "N/A" in s else "PASS"
out = [f"""<!doctype html><html><head><meta charset="utf-8"><title>HomeScreen full screen test</title><style>
body{{font:14px/1.5 system-ui,sans-serif;margin:24px;background:#fafafa;color:#202124}}
h1{{font-size:20px}} h2{{font-size:16px;margin-top:28px}} .b{{color:#fff;padding:1px 8px;border-radius:4px;font-weight:600}}
table{{border-collapse:collapse;width:100%;background:#fff}} td,th{{border:1px solid #ddd;padding:6px 8px;vertical-align:top;text-align:left}}
img{{max-width:640px;width:100%;cursor:zoom-in;border:1px solid #ccc}} video{{max-width:960px;width:100%}}
</style></head><body><h1>HomeScreen full screen test — <span class="b" style="background:{color.get(final, '#333')}">{final}</span></h1>
<p>{html.escape(device)} · {when}</p>"""]
for tc, items in by.items():
    st = tc_status(items)
    out.append(f'<h2>TC_{tc} <span class="b" style="background:{color[st]}">{st}</span></h2>')
    d = os.path.join(root, f"TC_{tc}")
    vids = [f"TC_{tc}.mp4"] + sorted((f for f in (os.listdir(d) if os.path.isdir(d) else []) if f.startswith(f"TC_{tc}_part")),
                                     key=lambda f: int(f.rsplit("part", 1)[1].split(".")[0]))
    for v in vids:
        if os.path.exists(os.path.join(d, v)): out.append(f'<video controls preload="metadata" src="TC_{tc}/{v}"></video>')
    out.append("<table><tr><th>Step</th><th>Result</th><th>Detail</th><th>Screenshot</th></tr>")
    for step, s, msg, img in items:
        im = f'<a href="{img}" target="_blank"><img loading="lazy" src="{img}"></a>' if img else ""
        out.append(f'<tr><td>{html.escape(step)}</td><td><span class="b" style="background:{color.get(s, "#333")}">{s}</span></td><td>{html.escape(msg)}</td><td>{im}</td></tr>')
    out.append("</table>")
out.append("</body></html>")
open(os.path.join(root, "report.html"), "w", encoding="utf-8").write("\n".join(out))
EOF
}
