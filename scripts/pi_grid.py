#!/usr/bin/env python3
"""Live grid of agent panes, rendered inside a tmux popup.

Usage: pi_grid.py <pane_id>...

Launched by pi_grid_popup.sh, which passes the agent panes and sets:
  ORBLER_STATES_FILE      the watcher's "pane_id:state" file
  ORBLER_SYM_<STATE>      orb symbol per state (thinking, working, ...)
  ORBLER_CLIENT           the client to switch when jumping to a pane

One process for the popup's whole life. Each frame is one `tmux list-panes`
plus ONE batched `tmux capture-pane -e` call for every pane, and only the
screen lines that changed are rewritten (inside a synchronized update), so
the grid doesn't flicker or fork per pane. Captures keep their colours: SGR
state is tracked across lines so a cell that starts mid-way through a
coloured span still starts in the right colour.

Keys: 1-9 jump to that cell's pane (and close), q / Esc / Ctrl-C close.
"""
import os
import re
import select
import signal
import subprocess
import sys
import termios
import time
import tty
import unicodedata

REFRESH_SEC = 0.5
MIN_INNER_W = 8
BORDER = 2  # a cell's box adds one column/line on each side
MAX_JUMP = 9  # cells 1-9 get a jump key
# A line of cell height is worth this many columns when picking the grid
# shape: a character is ~2x taller than wide, and agent output is wide prose
LINE_WORTH_COLS = 3
# A wrapped line's repeated gutter may take at most this share of the cell
MAX_GUTTER_SHARE = 0.5

STATES = ("thinking", "working", "background", "idle", "error", "none")

# Colours come from the tmux theme (see load_theme); these ANSI palette
# colours, which follow the terminal's theme, are only the fallback.
FALLBACK_COLOUR = {
    "thinking": "34", "working": "34", "background": "35",
    "idle": "33", "error": "31", "none": "90",
}
FALLBACK_FOOTER = "2"  # dim

ESC = "\x1b"
RESET = ESC + "[0m"

# Reflow. Horizontal rules are truncated, not wrapped; a list item never
# joins the line above; a wrapped line under a box/tree gutter repeats its
# verticals.
RULE_RE = re.compile(r"[─━═┄┅┈┉╌╍]{4,}")
BULLET_RE = re.compile(r"(?:[-*+•●◦▪⎿※✻·▶]|\d+[.)])\s+")
GUTTER_CONT = {"│": "│", "┃": "┃", "║": "║", "├": "│", "┣": "┃", "╟": "║",
               "┊": "┊", "▎": "▎"}
WRAP_MARGIN = 4  # agents leave a column or few free at the right edge

OMP_INPUT = "▎"
OMP_CHROME_SCAN = 8  # lines from the bottom to look for omp's input editor

# OpenCode's bottom UI: an input box drawn with ┃ (its typed text included),
# a model row, a ╹▀▀ bottom rule and a ⬝⬝⬝ … esc interrupt … ctrl+p commands
# hint row. The box is bounded, so it can't be trimmed by the generic
# chrome loop below: conversation lines also start with ┃.
OPENCODE_CHROME_SCAN = 14  # lines from the bottom to look for the UI
OPENCODE_HINT_RE = re.compile(r"esc interrupt|ctrl\+p commands")
OPENCODE_RULE_RE = re.compile(r"^\s*╹?▀{4,}")
OPENCODE_INPUT_RE = re.compile(r"^\s*[┃│](?:\s|$)")

# The coding agent's own bottom UI (input bar, rules, status/permission
# lines). Stripped from the bottom of a capture before taking the last N
# lines, so it doesn't eat a small cell.
CHROME_RE = re.compile(
    "|".join([
        r"^\s*$",
        r"[─━┄┅┈┉╌╍═]{4,}",          # rules, some with a label mid-line
        r"^\s*[│┃]?\s*[❯>]\s*[│┃]?\s*$",  # empty input prompt
        r"ctx:\s*\d+%",               # "ctx: 66% | cache: ..." status line
        r"bypass permissions|for agents|shift\+tab to cycle|\? for shortcuts",
        r"^\s*update available",
    ]),
    re.IGNORECASE,
)

# SGR sequences we keep; any other escape (cursor moves, OSC 8 links) is
# dropped so it can't break the layout.
TOKEN_RE = re.compile(
    r"\x1b\[([0-9;:]*)m"                # 1: SGR params
    r"|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)"  # OSC
    r"|\x1b\[[0-9;:?<>=]*[ -/]*[@-~]"   # other CSI
    r"|\x1b[@-Z\\-_]"                   # other 2-byte escapes
)


# ── Display width ────────────────────────────────────────────────────────────

def char_width(ch):
    o = ord(ch)
    if o < 32 or o == 0x7F:
        return 0
    if ch in "‍︎":
        return 0
    cat = unicodedata.category(ch)
    if cat in ("Mn", "Me", "Cf"):
        return 0
    return 2 if unicodedata.east_asian_width(ch) in ("W", "F") else 1


class Width:
    """Running display width; VS16 widens the narrow symbol before it (⚠️)."""

    def __init__(self):
        self.total = self.prev = 0

    def step(self, ch):
        """Columns `ch` adds."""
        if ch == "\ufe0f":
            if self.prev == 1:
                self.prev = 2
                return 1
            return 0
        self.prev = char_width(ch)
        return self.prev


def text_width(s):
    w = Width()
    return sum(w.step(ch) for ch in s)


def clip_plain(s, width):
    """Truncate plain text to `width` columns, padded with spaces."""
    out, w, total = [], Width(), 0
    for ch in s:
        n = w.step(ch)
        if total + n > width:
            break
        out.append(ch)
        total += n
    return "".join(out) + " " * (width - total)


# ── SGR state ────────────────────────────────────────────────────────────────

class Style:
    """Running SGR state, so any line can be re-entered in the right style."""

    OFF = {"22": ("1", "2"), "23": ("3",), "24": ("4", "21"), "25": ("5", "6"),
           "27": ("7",), "28": ("8",), "29": ("9",), "55": ("53",)}

    def __init__(self):
        self.reset()

    def reset(self):
        self.attrs = {}   # base attr -> full token ("4" may be "4:3")
        self.fg = self.bg = self.ul = None

    def apply(self, params):
        toks = params.split(";") if params else ["0"]
        i = 0
        while i < len(toks):
            t = toks[i]
            base = t.split(":", 1)[0] or "0"
            if base == "0":
                self.reset()
            elif base in ("38", "48", "58"):
                if ":" in t:
                    val = t
                elif i + 1 < len(toks) and toks[i + 1] == "5":
                    val = ";".join(toks[i:i + 3])
                    i += 2
                elif i + 1 < len(toks) and toks[i + 1] == "2":
                    val = ";".join(toks[i:i + 5])
                    i += 4
                else:
                    val = None
                setattr(self, {"38": "fg", "48": "bg", "58": "ul"}[base], val)
            elif base == "39":
                self.fg = None
            elif base == "49":
                self.bg = None
            elif base == "59":
                self.ul = None
            elif base in self.OFF:
                for a in self.OFF[base]:
                    self.attrs.pop(a, None)
            elif base.isdigit():
                n = int(base)
                if 30 <= n <= 37 or 90 <= n <= 97:
                    self.fg = base
                elif 40 <= n <= 47 or 100 <= n <= 107:
                    self.bg = base
                elif base in ("1", "2", "3", "4", "5", "6", "7", "8", "9", "21", "53"):
                    if base == "4" and t == "4:0":
                        self.attrs.pop("4", None)
                    else:
                        self.attrs[base] = t
            i += 1

    def sgr(self):
        parts = list(self.attrs.values())
        parts += [p for p in (self.fg, self.bg, self.ul) if p]
        return ESC + "[" + ";".join(parts) + "m" if parts else ""


def parse_line(line, style):
    """Split one captured line into [(sgr_or_None, text)], updating style."""
    out, pos = [], 0
    for m in TOKEN_RE.finditer(line):
        if m.start() > pos:
            out.append((None, line[pos:m.start()]))
        if m.group(1) is not None:
            params = m.group(1)
            style.apply(params)
            out.append((ESC + "[" + params + "m", None))
        pos = m.end()
    if pos < len(line):
        out.append((None, line[pos:]))
    return out


def plain(segments):
    return "".join(t for s, t in segments if t)


def flatten(segments):
    """Segments -> items: ("s", sgr_params) or ("c", char, columns)."""
    items, w = [], Width()
    for sgr, text in segments:
        if sgr is not None:
            items.append(("s", sgr[2:-1]))
            continue
        for ch in text:
            if ch == "\t":
                ch = " "
            items.append(("c", ch, w.step(ch)))
    return items


def emit(prefix, items, width):
    """One screen line of exactly `width` columns (items must fit)."""
    out, total = [prefix], 0
    for it in items:
        if it[0] == "s":
            out.append(ESC + "[" + it[1] + "m")
        elif total + it[2] <= width:
            out.append(it[1])
            total += it[2]
        else:
            break
    out.append(RESET + " " * (width - total))
    return "".join(out)


def fit_segments(prefix, segments, width):
    """Render parsed segments truncated to exactly `width` columns."""
    return emit(prefix, flatten(segments), width)


def is_gutter(ch):
    return ch == " " or "\u2500" <= ch <= "\u257f" or ch == "▎"


def continuation(text):
    """What a wrapped continuation of `text` starts with: its leading
    gutter (spaces / box drawing) with verticals kept ("├─ " -> "│  "),
    plus spaces under a bullet. None for horizontal rules (never wrapped)."""
    if RULE_RE.search(text):
        return None
    g = 0
    while g < len(text) and is_gutter(text[g]):
        g += 1
    m = BULLET_RE.match(text[g:])
    return "".join(GUTTER_CONT.get(ch, " ") for ch in text[:g]) + " " * (
        text_width(m.group(0)) if m else 0)


def wrap_segments(prefix, segments, text, width):
    """Word-wrap one logical line to `width` screen lines. Colours carry
    across breaks; continuations repeat the gutter in its own colour."""
    cont = continuation(text)
    if cont is None or width < MIN_INNER_W:
        return [fit_segments(prefix, segments, width)]
    items = flatten(segments)
    # Trailing spaces would only wrap into blank lines
    last = len(items) - 1
    while last >= 0 and (items[last][0] == "s" or items[last][1] == " "):
        last -= 1
    items = [it for i, it in enumerate(items) if i <= last or it[0] == "s"]

    # Style in force before each item, to restore after a repeated gutter
    style, before = Style(), []
    if prefix:
        style.apply(prefix[2:-1])
    for it in items:
        before.append(style.sgr())
        if it[0] == "s":
            style.apply(it[1])

    # Items before body_start are the gutter + bullet: never a break point
    body_start, cols = 0, 0
    while body_start < len(items) and cols < len(cont):
        if items[body_start][0] == "c":
            cols += items[body_start][2]
        body_start += 1

    if len(cont) > width * MAX_GUTTER_SHARE:
        cont = ""
    cont_items = []
    gi = 0
    for it in items[:body_start]:  # the gutter, recoloured as the original
        if it[0] == "s":
            cont_items.append((it, None))
        elif gi < len(cont):
            cont_items.append((("c", cont[gi], 1), None))
            gi += 1
    cont_items += [(("c", " ", 1), None)] * (len(cont) - gi)

    lines, cur, cur_w = [], [], 0
    for i, it in enumerate(items):
        if it[0] == "s":
            cur.append((it, i))
            continue
        if cur_w + it[2] > width:
            cut = None
            for k in range(len(cur) - 1, -1, -1):
                (ci, idx) = cur[k]
                if idx is not None and idx > body_start and ci[0] == "c" and ci[1] == " ":
                    cut = k
                    break
            done, rest = (cur[:cut], cur[cut + 1:]) if cut is not None else (cur, [])
            lines.append(emit(prefix, [d for d, _ in done], width))
            while rest and rest[0][0][0] == "c" and rest[0][0][1] == " ":
                rest.pop(0)
            first = next((idx for _, idx in rest), i)
            restore = before[first][2:-1] if before[first] else ""
            cur = cont_items + [(("s", "0;" + restore if restore else "0"), None)] + rest
            cur_w = sum(c[2] for c, _ in cur if c[0] == "c")
            if it[1] == " " and not rest:
                continue
        cur.append((it, i))
        cur_w += it[2]
    lines.append(emit(prefix, [c for c, _ in cur], width))
    return lines


def join_paragraphs(parsed, pane_w):
    """Re-join prose the agent wrapped at its own pane width: line B
    continues line A when B starts with A's continuation gutter and B's
    first word would not have fit on A."""
    out = []
    last_w = 0      # width of the last physical line merged into out[-1]
    cont = None     # continuation gutter of out[-1]
    for prefix, segs, text in parsed:
        if out and cont is not None and text.startswith(cont) \
                and len(text) > len(cont) and not is_gutter(text[len(cont)]) \
                and not BULLET_RE.match(text[len(cont):]) and not RULE_RE.search(text):
            word = text[len(cont):].split(" ", 1)[0]
            if last_w + 1 + text_width(word) > pane_w - WRAP_MARGIN:
                p0, s0, t0 = out[-1]
                out[-1] = (p0, rstrip_segs(s0) + [(None, " ")] + drop_chars(segs, len(cont)),
                           t0.rstrip() + " " + text[len(cont):])
                last_w = text_width(text.rstrip())
                continue
        out.append((prefix, segs, text))
        last_w = text_width(text.rstrip())
        cont = continuation(text) if text.strip() else None
    return out


def drop_chars(segs, n):
    """segs without their first n text characters (SGRs kept)."""
    out = []
    for sgr, t in segs:
        if t is not None and n > 0:
            take = min(n, len(t))
            t, n = t[take:], n - take
        out.append((sgr, t))
    return out


def rstrip_segs(segs):
    segs = list(segs)
    for i in range(len(segs) - 1, -1, -1):
        if segs[i][1] is None:
            continue
        t = segs[i][1].rstrip()
        if t:
            segs[i] = (None, t)
            break
        segs[i] = (None, "")
    return segs


# ── Theme ────────────────────────────────────────────────────────────────────

ANSI = ("black", "red", "green", "yellow", "blue", "magenta", "cyan", "white")

# X11 names tmux's own theme defaults use (dark-/light-theme-*); grayN /
# greyN are computed. Anything else unknown falls back.
X11 = {
    "yellowgreen": (154, 205, 50), "darkgoldenrod": (184, 134, 11),
    "indianred": (205, 92, 92), "indianred4": (139, 58, 58),
    "skyblue3": (108, 166, 205), "cadetblue": (95, 158, 160),
    "mediumpurple": (147, 112, 219), "seagreen": (46, 139, 87),
    "steelblue": (70, 130, 180), "darkcyan": (0, 139, 139),
    "purple4": (85, 26, 139),
}
THEME_NAMES = {"black": "black", "white": "white", "lightgrey": "light-grey",
               "darkgrey": "dark-grey", "green": "green", "yellow": "yellow",
               "red": "red", "blue": "blue", "cyan": "cyan", "magenta": "magenta"}


def colour_sgr(value, theme_colours, base=38):
    """SGR params for a tmux colour (#rrggbb, colourN, red, brightred,
    themered, gray15, ...); base 38 = foreground, 48 = background. None
    for default/unknown."""
    v = value.strip().lower().replace(" ", "")
    if v.startswith("theme") and v[5:] in THEME_NAMES:
        v = theme_colours.get(v[5:], "").strip().lower()
    if not v or v in ("default", "terminal", "none"):
        return None
    m = re.fullmatch(r"#([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})", v)
    if m:
        return "%d;2;%d;%d;%d" % ((base,) + tuple(int(x, 16) for x in m.groups()))
    m = re.fullmatch(r"colou?r(\d{1,3})", v)
    if m and int(m.group(1)) < 256:
        return "%d;5;%s" % (base, m.group(1))
    if v in ANSI:
        return str(base - 8 + ANSI.index(v))
    if v.startswith("bright") and v[6:] in ANSI:
        return str(base + 52 + ANSI.index(v[6:]))
    m = re.fullmatch(r"gr[ae]y(\d{1,3})", v)
    if m and int(m.group(1)) <= 100:
        n = int(int(m.group(1)) * 255 / 100 + 0.5)
        return "%d;2;%d;%d;%d" % (base, n, n, n)
    if v in X11:
        return "%d;2;%d;%d;%d" % ((base,) + X11[v])
    return None


def style_colour(style, key, theme_colours):
    """The fg= or bg= colour of a tmux style string, as SGR params."""
    found = None
    for part in re.split(r"[,\s]+", style):
        if part.startswith(key + "="):
            found = part[len(key) + 1:]
    if found is None:
        return None
    return colour_sgr(found, theme_colours, 38 if key == "fg" else 48)


def load_theme():
    """Colours for the grid, read from the running tmux:
      error / idle / background  @pi_window_bg_<state> (the window-tab tints)
      thinking / working         pane-active-border-style fg (theme accent)
      none                       pane-border-style fg
      footer                     status-style
    """
    fields = ["#{@pi_window_bg_error}", "#{@pi_window_bg_idle}",
              "#{@pi_window_bg_background}", "#{pane-active-border-style}",
              "#{pane-border-style}", "#{status-style}", "#{theme}"]
    names = list(THEME_NAMES.values())
    for shade in ("dark", "light"):
        fields += ["#{E:%s-theme-%s}" % (shade, n) for n in names]
    rc, out = tmux("display-message", "-p", "\x1f".join(fields))
    vals = out.rstrip("\n").split("\x1f") if rc == 0 else []
    if len(vals) != len(fields):
        vals = [""] * len(fields)
    error, idle, bg, active, border, status, mode = vals[:7]
    shade = 7 + (len(names) if mode == "light" else 0)
    tc = {short: vals[shade + names.index(long_)]
          for short, long_ in THEME_NAMES.items()}

    accent = style_colour(active, "fg", tc)
    colour = {
        "error": colour_sgr(error, tc),
        "idle": colour_sgr(idle, tc),
        "background": colour_sgr(bg, tc),
        "thinking": accent,
        "working": accent,
        "none": style_colour(border, "fg", tc),
    }
    colour = {k: v or FALLBACK_COLOUR[k] for k, v in colour.items()}
    footer = ";".join(filter(None, [style_colour(status, "fg", tc),
                                    style_colour(status, "bg", tc)])) or FALLBACK_FOOTER
    return colour, footer


# ── tmux ─────────────────────────────────────────────────────────────────────

def tmux(*args):
    try:
        r = subprocess.run(("tmux",) + args, capture_output=True, text=True,
                           errors="replace")
    except OSError:
        return 1, ""
    return r.returncode, r.stdout


def pane_info():
    """{pane_id: (target, command, dir, width)} for every live pane."""
    rc, out = tmux("list-panes", "-a", "-F",
                   "#{pane_id}\t#{session_name}:#{window_index}.#{pane_index}"
                   "\t#{pane_current_command}\t#{pane_current_path}\t#{pane_width}")
    info = {}
    if rc != 0:
        return info
    for line in out.splitlines():
        parts = line.split("\t")
        if len(parts) == 5 and parts[4].isdigit():
            info[parts[0]] = (parts[1], parts[2], os.path.basename(parts[3]) or parts[3],
                              int(parts[4]))
    return info


# Marker printed before each capture. Keyed by index, not pane id: tmux
# runs display-message text through strftime, which mangles "%12".
MARK = "\x1e\x1forbler-grid-"


def capture_all(panes):
    """{pane_id: [raw lines]} in one tmux call (falls back per pane)."""
    args = []
    for i, p in enumerate(panes):
        args += ["display-message", "-p", MARK + str(i), ";",
                 "capture-pane", "-p", "-e", "-J", "-t", p, ";"]
    rc, out = tmux(*args[:-1]) if args else (0, "")
    caps = {}
    if rc == 0:
        cur = None
        for line in out.split("\n"):
            if line.startswith(MARK) and line[len(MARK):].isdigit():
                idx = int(line[len(MARK):])
                cur = panes[idx] if idx < len(panes) else None
                if cur is not None:
                    caps[cur] = []
            elif cur is not None:
                caps[cur].append(line)
        return caps
    # A pane died between list and capture: the batch aborts, so go slow
    for p in panes:
        rc, out = tmux("capture-pane", "-p", "-e", "-J", "-t", p)
        if rc == 0:
            caps[p] = out.split("\n")
    return caps


def read_states(path):
    states = {}
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            for line in f:
                pid, _, st = line.rstrip("\n").partition(":")
                states[pid] = st or "none"
    except OSError:
        pass
    return states


# ── Layout ───────────────────────────────────────────────────────────────────

def grid_shape(n, w, h):
    """cols, rows giving the best-proportioned cells (LINE_WORTH_COLS):
    4 agents get 2x2, not four slivers."""
    best, best_score = (1, n), -1
    for c in range(1, n + 1):
        r = -(-n // c)
        cw, ch = w // c - BORDER, h // r - BORDER
        if cw < 1 or ch < 1:
            continue
        score = min(cw, ch * LINE_WORTH_COLS)
        if score > best_score:
            best, best_score = (c, r), score
    return best


def split(total, parts):
    """`parts` sizes summing to exactly `total`."""
    base, extra = divmod(total, parts)
    return [base + (1 if i < extra else 0) for i in range(parts)]


def layout(n, w, h):
    """[(x, y, cell_w, cell_h)] filling w×h; the last row stretches."""
    cols, rows = grid_shape(n, w, h)
    heights = split(h, rows)
    cells, idx, y = [], 0, 0
    for r in range(rows):
        in_row = min(cols, n - idx)
        x = 0
        for cw in split(w, in_row):
            cells.append((x, y, cw, heights[r]))
            x += cw
            idx += 1
        y += heights[r]
    return cells


# ── Rendering ────────────────────────────────────────────────────────────────

def opencode_end(lines, end):
    """Index just past the conversation, before OpenCode's bottom UI.

    Anchored on the hint row / bottom rule (both unique to the UI), then
    walks up over the rule, the model row and the input box (┃ lines, with
    any typed text), plus one separator blank. Conversation lines also use
    ┃, so only the bounded block directly above the anchor is removed."""
    start = max(0, end - OPENCODE_CHROME_SCAN)
    anchor = None
    for i in range(end - 1, start - 1, -1):
        if OPENCODE_HINT_RE.search(lines[i]) or OPENCODE_RULE_RE.match(lines[i]):
            anchor = i
            break
    if anchor is None:
        return end

    i = anchor
    while i > 0 and (OPENCODE_HINT_RE.search(lines[i - 1])
                    or OPENCODE_RULE_RE.match(lines[i - 1])):
        i -= 1
    while i > 0 and OPENCODE_INPUT_RE.match(lines[i - 1]):
        i -= 1
    if i > 0 and not lines[i - 1].strip():
        i -= 1
    return min(end, i)


def content_end(lines):
    """Index just past the last conversation line, i.e. before the agent's
    bottom chrome."""
    end = len(lines)
    while end > 0 and CHROME_RE.search(lines[end - 1]):
        end -= 1
    # omp / pi: an input editor whose lines start with "▎", then a status
    # line ("⠏ 1m · model · dir · branch") the rules above don't know. If
    # that editor sits near the bottom, cut it and everything under it.
    for i in range(end - 1, max(-1, end - OMP_CHROME_SCAN), -1):
        if lines[i].startswith(OMP_INPUT):
            while i > 0 and lines[i - 1].startswith(OMP_INPUT):
                i -= 1
            end = i
            while end > 0 and CHROME_RE.search(lines[end - 1]):
                end -= 1
            break
    return opencode_end(lines, end)


def cell_body(raw, pane_w, inner_w, inner_h):
    """Last `inner_h` screen lines of a capture, reflowed to `inner_w`."""
    style = Style()
    parsed = []
    for line in raw:
        prefix = style.sgr()
        segs = parse_line(line, style)
        parsed.append((prefix, segs, plain(segs)))
    end = content_end([t for _, _, t in parsed])
    lines = []
    for prefix, segs, text in reversed(join_paragraphs(parsed[:end], pane_w)):
        lines[0:0] = wrap_segments(prefix, segs, text, inner_w)
        if len(lines) >= inner_h:
            break
    lines = lines[-inner_h:] if inner_h else []
    lines += [" " * inner_w] * (inner_h - len(lines))
    return lines


def box(title, colour, body, cw, ch):
    """Rounded box of cw×ch, title in the top border."""
    c = ESC + "[" + colour + "m"
    inner_w = cw - BORDER
    t = " " + title + " "
    if text_width(t) > inner_w - 1:  # "╭─" + title: one corner column used
        t = clip_plain(t, max(0, inner_w - 3)).rstrip() + "… "  # room for "… "
    tw = text_width(t)
    top = (c + "╭─" + ESC + "[1m" + t + RESET + c
           + "─" * max(0, inner_w - 1 - tw) + "╮" + RESET)
    side = c + "│" + RESET
    lines = [top]
    for b in body:
        lines.append(side + b + side)
    lines.append(c + "╰" + "─" * inner_w + "╯" + RESET)
    return lines[:ch]


def render(panes, info, states, symbols, theme, w, h):
    """Full frame as a list of `h` strings."""
    if not panes:
        msg = clip_plain("  No agents left — press q to close", w)
        return [msg] + [" " * w] * (h - 1)

    grid_h = h - 1  # last line: footer
    cells = layout(len(panes), w, grid_h)
    caps = capture_all(panes)
    canvas = [[] for _ in range(grid_h)]  # per row: [(x, rendered)]

    for n, (p, (x, y, cw, ch)) in enumerate(zip(panes, cells), 1):
        target, cmd, cwd, pane_w = info.get(p, (p, "?", "", 0))
        state = states.get(p, "none")
        colours, footer_sgr = theme
        if state not in colours:
            state = "none"
        key = str(n) if n <= MAX_JUMP else ""
        title = "  ".join(filter(None, [key, symbols.get(state, ""), state, target, cmd, cwd]))
        inner_w, inner_h = max(cw - BORDER, 1), max(ch - BORDER, 0)
        body = cell_body(caps.get(p, []), pane_w, inner_w, inner_h)
        for i, line in enumerate(box(title, colours[state], body, cw, ch)):
            if y + i < grid_h:
                canvas[y + i].append((x, line))

    frame = []
    for row in canvas:
        row.sort()
        frame.append("".join(line for _, line in row))
    n = len(panes)
    jump = "1" if n == 1 else "1-%d" % min(n, MAX_JUMP)
    footer = " %d agent%s  ·  %s jump  ·  q close" % (n, "" if n == 1 else "s", jump)
    frame.append(ESC + "[" + theme[1] + "m" + clip_plain(footer, w) + RESET)
    return frame


# ── Main loop ────────────────────────────────────────────────────────────────

def main():
    wanted = [p for p in sys.argv[1:] if p]
    states_file = os.environ.get("ORBLER_STATES_FILE", "")
    symbols = {s: os.environ.get("ORBLER_SYM_" + s.upper(), "") for s in STATES}
    client = os.environ.get("ORBLER_CLIENT", "")
    theme = load_theme()

    fd_in, fd_out = sys.stdin.fileno(), sys.stdout.fileno()
    old_attrs = termios.tcgetattr(fd_in)
    wake_r, wake_w = os.pipe()
    os.set_blocking(wake_w, False)

    def on_winch(_sig, _frm):
        try:
            os.write(wake_w, b"w")
        except OSError:
            pass

    signal.signal(signal.SIGWINCH, on_winch)

    def out(s):
        data = s.encode("utf-8", "replace")
        while data:
            n = os.write(fd_out, data)
            data = data[n:]

    prev, prev_size = [], None
    try:
        tty.setcbreak(fd_in)
        out(ESC + "[?1049h" + ESC + "[?25l" + ESC + "[2J")
        while True:
            size = os.get_terminal_size(fd_out)
            w, h = size.columns, size.lines
            if (w, h) != prev_size:
                prev, prev_size = [], (w, h)
                out(ESC + "[2J")

            info = pane_info()
            panes = [p for p in wanted if p in info]
            frame = render(panes, info, read_states(states_file), symbols, theme, w, h)

            buf = [ESC + "[?2026h"]
            for i, line in enumerate(frame):
                if i >= len(prev) or prev[i] != line:
                    buf.append(ESC + "[%d;1H" % (i + 1) + line + RESET + ESC + "[K")
            buf.append(ESC + "[?2026l")
            if len(buf) > 2:
                out("".join(buf))
            prev = frame

            deadline = time.monotonic() + REFRESH_SEC
            while True:
                left = deadline - time.monotonic()
                if left <= 0:
                    break
                try:
                    ready, _, _ = select.select([fd_in, wake_r], [], [], left)
                except InterruptedError:
                    continue
                if wake_r in ready:
                    os.read(wake_r, 64)
                    break  # resized: redraw now
                if fd_in in ready:
                    key = os.read(fd_in, 32)
                    if not key or key[:1] in (b"q", b"Q", b"\x1b", b"\x03"):
                        return
                    if len(key) == 1 and b"1"[0] <= key[0] <= b"9"[0]:
                        n = key[0] - b"0"[0]
                        if n <= min(len(panes), MAX_JUMP):
                            # Same jump as the HUD; a pane target also
                            # selects its window and pane
                            tmux("switch-client", *(("-c", client) if client else ()),
                                 "-t", panes[n - 1])
                            return
    except KeyboardInterrupt:
        pass
    finally:
        out(RESET + ESC + "[?25h" + ESC + "[?1049l")
        termios.tcsetattr(fd_in, termios.TCSADRAIN, old_attrs)


if __name__ == "__main__":
    main()
