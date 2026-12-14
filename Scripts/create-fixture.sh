#!/bin/bash
set -euo pipefail
base="$(mktemp -d "${TMPDIR:-/tmp}/SomnisStudio-Check.XXXXXX")"
cd "$base"
mkdir -p FocusClock/Examples
cd FocusClock
cat > clock.py <<'PY'
"""Small countdown display for a focus timer."""


def display(seconds: int) -> str:
    return str(seconds)
PY
cat > test_clock.py <<'PY'
import unittest
from clock import display


class ClockTests(unittest.TestCase):
    def test_zero(self):
        self.assertEqual(display(0), "00:00")

    def test_minutes(self):
        self.assertEqual(display(125), "02:05")

    def test_negative(self):
        self.assertEqual(display(-3), "00:00")

    def test_hour(self):
        self.assertEqual(display(3600), "60:00")
PY
cat > README.md <<'DOC'
# FocusClock

A small, local countdown formatter. Run the checks with python3 -B -m unittest -v.
DOC
cat > Examples/index.html <<'HTML'
<!doctype html>
<html lang="en"><meta charset="utf-8"><title>FocusClock</title>
<style>
body { font: 14px -apple-system, sans-serif; background:#152033; color:#e1efff; display:grid; place-items:center; min-height:92vh }
main { text-align:center } h1 { font-weight:350; font-size:20vw; letter-spacing:-.06em; margin:6px } small { color:#7cddcb; letter-spacing:.2em }
</style>
<main><small>FOCUS SESSION</small><h1>25:00</h1><p>FocusClock</p></main></html>
HTML
/usr/bin/git init -q -b main
/usr/bin/git add -- clock.py test_clock.py README.md Examples/index.html
/usr/bin/git -c user.name=StudioCheck -c user.email=studio@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -qm "Create independent focus clock fixture"
pwd -P
