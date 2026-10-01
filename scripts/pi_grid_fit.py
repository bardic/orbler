#!/usr/bin/env python3
"""Fit one pane's captured screen into a fixed grid cell.

Used by pi_grid_render.sh. Two jobs:

1. Pad/truncate lines to an exact display-column width. Plain byte/char
   padding (e.g. bash's `printf %-*.*s`) undercounts wide characters
   (box-drawing, emoji, CJK) that occupy two terminal columns, which
   visibly wrecks alignment once cells are pasted side by side. This
   counts display width instead.

2. Strip the coding agent's own bottom UI chrome (input bar, separators,
   the ctx/cache/cost status line, the permission-mode line) from the
   tail of the capture before deciding what the "last N lines" are —
   otherwise the chrome eats most/all of a small cell and the actual
   conversation content never shows.

Usage: pi_grid_fit.py <width> <total_height>
Stdin: line 1 is the (already-fits) label, the rest is the raw pane capture.
"""
import re
import sys
import unicodedata

CHROME_PATTERNS = [
    r"^\s*$",  # blank lines
    r"[─━┄┅┈┉╌╍═]{4,}",  # separator lines — some variants embed a short
    # label (e.g. the git branch name) mid-line, so match a long run of
    # rule characters anywhere, not just a whole line made of them
    r"^\s*[❯>]\s*$",  # bare input prompt (❯)
    r"ctx:\s*\d+%",  # "ctx: 66% | cache: ... | session: ..." status line
    r"bypass permissions|for agents|shift\+tab to cycle",  # permission-mode line
    r"^\s*update available",  # CLI update nag
]
CHROME_RE = re.compile("|".join(CHROME_PATTERNS), re.IGNORECASE)


def is_chrome(line):
    return bool(CHROME_RE.search(line)) or line.strip() == ""


def strip_trailing_chrome(lines):
    end = len(lines)
    while end > 0 and is_chrome(lines[end - 1]):
        end -= 1
    return lines[:end]


def disp_width(ch):
    if unicodedata.combining(ch):
        return 0
    return 2 if unicodedata.east_asian_width(ch) in ("W", "F") else 1


def fit(line, width):
    out = []
    total = 0
    for ch in line:
        w = disp_width(ch)
        if total + w > width:
            break
        out.append(ch)
        total += w
    out.append(" " * (width - total))
    return "".join(out)


def main():
    width = int(sys.argv[1])
    total_height = int(sys.argv[2])

    raw = sys.stdin.read().split("\n")
    if raw and raw[-1] == "":
        raw = raw[:-1]

    label = raw[0] if raw else ""
    content = strip_trailing_chrome(raw[1:])

    # label line + a divider line under it, so it's clear where the
    # pane's own header ends and its content starts
    content_height = total_height - 2
    tail = content[-content_height:] if content_height > 0 else []

    print(fit(label, width))
    print("─" * width)
    for i in range(content_height):
        line = tail[i] if i < len(tail) else ""
        print(fit(line, width))


if __name__ == "__main__":
    main()
