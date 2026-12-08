#!/usr/bin/env python3
"""Headless tests for the grid's bottom-chrome trimming (pi_grid.content_end).

Run: python3 tests/test_grid.py
"""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "scripts"))
import pi_grid  # noqa: E402

RULE = "  ╹" + "▀" * 60
HINT = "   ⬝⬝⬝⬝⬝⬝⬝⬝ esc interrupt            57.4K (1%)  ctrl+p commands"
MODEL = "  ┃  Build · SubQ Savant 1.4 Free OpenCode · high"

# The active input box: empty rows, typed text, empty rows. A blank line
# separates it from the conversation above (which also uses ┃).
OPENCODE = [
    "  ┃  conversation line one",
    "  ┃  conversation line two",
    "  ┃",
    "",
    "  ┃",
    "  ┃  a typed prompt that must be hidden",
    "  ┃  its wrapped second line",
    "  ┃",
    MODEL,
    RULE,
    HINT,
    "",
]

OMP = [
    "  some omp output",
    "▎ input editor",
    "▎ second line",
    "  ⠏ 1m · model · dir · branch",
]

cases = [
    ("OpenCode UI is trimmed, conversation kept", OPENCODE, 3),
    ("no anchor means no trimming", ["plain line", "another"], 2),
    ("omp editor still trimmed", OMP, 1),
]

failed = 0
for label, lines, expected in cases:
    actual = pi_grid.content_end(list(lines))
    if actual == expected:
        print("  ✔ " + label)
    else:
        failed += 1
        print("  ✘ %s (expected %d, got %d)" % (label, expected, actual))

assert failed == 0, "%d grid case(s) failed" % failed
