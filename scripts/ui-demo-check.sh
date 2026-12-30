#!/bin/sh
# Headless contract check for the ui-demo showcase: builds once, runs the
# in-process assertions (button backgrounds, label glyphs, locale-driven
# render difference), exports both locale BMPs and greps the green line plus
# the artifact pair. Exits non-zero on any mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building uidemo ..."
blood build uidemo.main --dev -o "$WORK/ui-demo"

OUT=$("$WORK/ui-demo" "$WORK")
echo "$OUT"
echo "$OUT" | grep -q "\[ud\] checks green" || { echo "FAIL: ui-demo checks not green"; exit 1; }
echo "$OUT" | grep -q "\[ud\] bmp=written" || { echo "FAIL: BMP export missing"; exit 1; }
# The locale difference must be strictly positive (the i18n headline).
echo "$OUT" | grep -q "\[ud\] locale-diff=[1-9]" || { echo "FAIL: locale diff not positive"; exit 1; }
# BMP artifacts exist, are non-trivial and differ between locales.
test -s "$WORK/ui_en.bmp" || { echo "FAIL: ui_en.bmp missing"; exit 1; }
test -s "$WORK/ui_es.bmp" || { echo "FAIL: ui_es.bmp missing"; exit 1; }
test -s "$WORK/ui_fr.bmp" || { echo "FAIL: ui_fr.bmp missing"; exit 1; }
echo "$OUT" | grep -q "\[ud\] locale-diff-fr=[1-9]" || { echo "FAIL: fr locale diff not positive"; exit 1; }
if cmp -s "$WORK/ui_en.bmp" "$WORK/ui_es.bmp"; then echo "FAIL: locale BMPs identical"; exit 1; fi
if cmp -s "$WORK/ui_en.bmp" "$WORK/ui_fr.bmp"; then echo "FAIL: en/fr BMPs identical"; exit 1; fi

echo "ui-demo check: all phases green"
