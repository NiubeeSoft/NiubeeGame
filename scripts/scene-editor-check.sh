#!/bin/sh
# Headless contract check for the scene editor MVP (Arc D). Layers:
#   1. stage-1 gate: runtime typecheck + the se_* oracle suite (shadow model,
#      undo/redo exact-text fidelity, refusal forms, determinism);
#   2. build the windowed app ONCE (native);
#   3. scripted headless scenarios through the app's own test hook
#      (NIUBEE_SCENE_EDITOR_SCRIPT): happy-path editing + save, app-level
#      undo/redo fidelity, refusal forms with untouched-document proof,
#      run-to-run determinism (saved JSON + BMP byte identity), legacy v2
#      seed migration on open, and the glTF import leg (hierarchy.glb ->
#      4 nodes / 3 raw meshes, undoable replace) with a preview-pane pixel
#      witness (imported-scene BMP differs from empty-scene BMP - the 3D
#      preview really rasterizes mesh nodes).
# Saved-scene assertions are ELEMENT-WISE: exact JSON field fragments
# grepped out of the serialized documents (never folded hashes); equality
# claims use byte-exact cmp. Exits non-zero on any mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "== stage 1: runtime check + core oracle tests =="
(cd runtime && blood check > "$WORK/check.out" 2>&1) || { echo "FAIL: runtime blood check"; tail -5 "$WORK/check.out"; exit 1; }
grep -q "^ok: check" "$WORK/check.out" || { echo "FAIL: runtime check not ok"; tail -5 "$WORK/check.out"; exit 1; }
(cd runtime && blood test -k "scene-editor" > "$WORK/tests.out" 2>&1) || { echo "FAIL: scene-editor tests"; tail -10 "$WORK/tests.out"; exit 1; }
grep -q "failed=0" "$WORK/tests.out" || { echo "FAIL: scene-editor tests not green"; tail -10 "$WORK/tests.out"; exit 1; }
echo "stage 1 green"

echo "== build scene.editor.main =="
blood build scene.editor.main --dev -o "$WORK/scene-editor"
test -x "$WORK/scene-editor" || { echo "FAIL: editor binary missing"; exit 1; }

APP="$WORK/scene-editor"

# ---------------------------------------------------------------
# Scenario A: happy path - build a small scene, edit everything, save.
# ---------------------------------------------------------------
cat > "$WORK/a.script" <<'EOF'
new
add Root _ 0 0 0
add A Root 1 0 0
add B Root -1 2 0
select 1
setprop speed 4.5
setprop speed 9
setfield 1 px 2.25
rename 1 Alpha
add C Root 0 0 0.5
reparent 3 Alpha
remove 3
save SCENE_A
EOF
sed -i '' "s|SCENE_A|$WORK/a.json|" "$WORK/a.script" 2>/dev/null || sed -i "s|SCENE_A|$WORK/a.json|" "$WORK/a.script"
mkdir -p "$WORK/runA"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/a.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runA" "$APP" > "$WORK/a.out" 2>&1
grep -v "^\[gd\]" "$WORK/a.out" | head -30 || true
OKN=$(grep -c "^\[se\] ok line=" "$WORK/a.out")
[ "$OKN" = "13" ] || { echo "FAIL: scenario A expected 13 ok lines, got $OKN"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/a.out" || { echo "FAIL: scenario A not green"; exit 1; }
grep -q "^\[se\] saved path=$WORK/a.json" "$WORK/a.out" || { echo "FAIL: scenario A save marker"; exit 1; }
test -s "$WORK/a.json" || { echo "FAIL: a.json missing"; exit 1; }
# Element-wise saved-content assertions (exact JSON field fragments).
grep -q '"name":"Alpha","parent":"Root"' "$WORK/a.json" || { echo "FAIL: rename not persisted"; exit 1; }
grep -q '"key":"speed","value":9.0' "$WORK/a.json" || { echo "FAIL: replaced prop value not persisted"; exit 1; }
grep -q '"px":2.25' "$WORK/a.json" || { echo "FAIL: setfield px not persisted"; exit 1; }
if grep -q '"name":"C"' "$WORK/a.json"; then echo "FAIL: removed node C persisted"; exit 1; fi
grep -q '"version":3' "$WORK/a.json" || { echo "FAIL: schema version not 3"; exit 1; }
test -s "$WORK/runA/scene_editor.bmp" || { echo "FAIL: scenario A BMP witness missing"; exit 1; }
echo "scenario A green (13 ops, saved-doc fragments pinned)"

# ---------------------------------------------------------------
# Scenario B: app-level undo/redo fidelity - undo all 10 ops (empty
# doc), redo all 10 (final doc); the redo pass must reproduce the
# saved final document BYTE-FOR-BYTE.
# ---------------------------------------------------------------
cat > "$WORK/b.script" <<'EOF'
new
add Root _ 0 0 0
add A Root 1 0 0
add B Root -1 2 0
select 1
setprop speed 4.5
setprop speed 9
setfield 1 px 2.25
rename 1 Alpha
add C Root 0 0 0.5
reparent 3 Alpha
remove 3
undo
undo
undo
undo
undo
undo
undo
undo
undo
undo
redo
redo
redo
redo
redo
redo
redo
redo
redo
redo
save SCENE_B
EOF
sed -i '' "s|SCENE_B|$WORK/b.json|" "$WORK/b.script" 2>/dev/null || sed -i "s|SCENE_B|$WORK/b.json|" "$WORK/b.script"
mkdir -p "$WORK/runB"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/b.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runB" "$APP" > "$WORK/b.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/b.out" || { echo "FAIL: scenario B not green"; tail -5 "$WORK/b.out"; exit 1; }
cmp "$WORK/b.json" "$WORK/a.json" || { echo "FAIL: redo-all did not reproduce the final document byte-for-byte"; exit 1; }
echo "scenario B green (undo x10 + redo x10 reproduces final doc exactly)"

# ---------------------------------------------------------------
# Scenario C: undo-all lands on the EMPTY document - byte-compared
# against a fresh new+save run.
# ---------------------------------------------------------------
cat > "$WORK/c.script" <<'EOF'
new
add Root _ 0 0 0
add A Root 1 0 0
select 1
setprop speed 4.5
setfield 1 px 2.25
rename 1 Alpha
undo
undo
undo
undo
undo
save SCENE_C
EOF
sed -i '' "s|SCENE_C|$WORK/c.json|" "$WORK/c.script" 2>/dev/null || sed -i "s|SCENE_C|$WORK/c.json|" "$WORK/c.script"
cat > "$WORK/empty.script" <<'EOF'
new
save SCENE_EMPTY
EOF
sed -i '' "s|SCENE_EMPTY|$WORK/empty.json|" "$WORK/empty.script" 2>/dev/null || sed -i "s|SCENE_EMPTY|$WORK/empty.json|" "$WORK/empty.script"
mkdir -p "$WORK/runC" "$WORK/runE"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/c.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runC" "$APP" > "$WORK/c.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/empty.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runE" "$APP" > "$WORK/e.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/c.out" || { echo "FAIL: scenario C not green"; exit 1; }
cmp "$WORK/c.json" "$WORK/empty.json" || { echo "FAIL: undo-all did not restore the empty document"; exit 1; }
echo "scenario C green (undo-all == fresh empty document, byte-exact)"

# ---------------------------------------------------------------
# Scenario D: refusal forms leave the document untouched; strict
# mode turns refusals into a failing exit code.
# ---------------------------------------------------------------
cat > "$WORK/d.script" <<'EOF'
new
add X _ 0 0 0
add X _ 1 1 1
save SCENE_D1
add Y Ghost 0 0 0
save SCENE_D2
setprop speed abc
EOF
sed -i '' -e "s|SCENE_D1|$WORK/d1.json|" -e "s|SCENE_D2|$WORK/d2.json|" "$WORK/d.script" 2>/dev/null || sed -i -e "s|SCENE_D1|$WORK/d1.json|" -e "s|SCENE_D2|$WORK/d2.json|" "$WORK/d.script"
mkdir -p "$WORK/runD"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/d.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runD" "$APP" > "$WORK/d.out" 2>&1
grep -q "^\[se\] refused line=2 op=add" "$WORK/d.out" || { echo "FAIL: duplicate-add refusal missing"; exit 1; }
grep -q "^\[se\] refused line=4 op=add" "$WORK/d.out" || { echo "FAIL: missing-parent refusal missing"; exit 1; }
grep -q "^\[se\] badline line=6" "$WORK/d.out" || { echo "FAIL: empty-rename badline missing"; exit 1; }
cmp "$WORK/d1.json" "$WORK/d2.json" || { echo "FAIL: refusals left a trace in the saved document"; exit 1; }
grep -q '"name":"X"' "$WORK/d1.json" || { echo "FAIL: accepted add missing after refusals"; exit 1; }
# Strict mode: the same script must fail the run (refusals counted).
set +e
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/d.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runD" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/dstrict.out" 2>&1
STRICT_RC=$?
set -e
[ "$STRICT_RC" = "1" ] || { echo "FAIL: strict mode exit=$STRICT_RC expected 1"; exit 1; }
grep -q "^\[se\] checks failed" "$WORK/dstrict.out" || { echo "FAIL: strict mode summary missing"; exit 1; }
echo "scenario D green (refusals pinned, doc untouched, strict wiring ok)"

# ---------------------------------------------------------------
# Scenario E: determinism - rerun scenario A; saved JSON and BMP
# must be byte-identical across runs. The script's save path is
# absolute, so run 1's artifact is snapshotted before the rerun.
# ---------------------------------------------------------------
cp "$WORK/a.json" "$WORK/a_run1.json"
mkdir -p "$WORK/runA2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/a.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runA2" "$APP" > "$WORK/a2.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/a2.out" || { echo "FAIL: determinism rerun not green"; exit 1; }
cmp "$WORK/a_run1.json" "$WORK/a.json" || { echo "FAIL: saved JSON not deterministic across runs"; exit 1; }
cmp "$WORK/runA/scene_editor.bmp" "$WORK/runA2/scene_editor.bmp" || { echo "FAIL: BMP not deterministic across runs"; exit 1; }
echo "scenario E green (saved JSON + BMP byte-identical across runs)"

# ---------------------------------------------------------------
# Scenario S: legacy v2 seed migrates on open (si_load_migrated),
# edits stamp the current schema on save.
# ---------------------------------------------------------------
cat > "$WORK/seed_v2.json" <<'EOF'
{"version":2,"nodes":[{"name":"Legacy","parent":"","px":0.0,"py":0.0,"pz":0.0,"qx":0.0,"qy":0.0,"qz":0.0,"qw":1.0,"has_body":false,"body_half":0.5,"body_grav":1.0,"body_trigger":false,"lc_flags":0,"mesh":-1}],"statics":[],"boxes":[]}
EOF
cat > "$WORK/s.script" <<'EOF'
add Kid Legacy 1 0 0
save SCENE_S
EOF
sed -i '' "s|SCENE_S|$WORK/s.json|" "$WORK/s.script" 2>/dev/null || sed -i "s|SCENE_S|$WORK/s.json|" "$WORK/s.script"
mkdir -p "$WORK/runS"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/s.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runS" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_v2.json" "$APP" > "$WORK/s.out" 2>&1
grep -q "^\[se\] opened nodes=1 props=0" "$WORK/s.out" || { echo "FAIL: v2 seed open marker"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/s.out" || { echo "FAIL: scenario S not green"; exit 1; }
grep -q '"version":3' "$WORK/s.json" || { echo "FAIL: migration did not stamp version 3"; exit 1; }
grep -q '"name":"Kid","parent":"Legacy"' "$WORK/s.json" || { echo "FAIL: seed edit not persisted"; exit 1; }
echo "scenario S green (v2 -> v3 migration on open)"

# ---------------------------------------------------------------
# Scenario F: glTF import leg - hierarchy.glb imports as 4 nodes /
# 3 raw meshes (preview-bound), replaces the doc undoably, and the
# preview pane's pixels prove mesh nodes really rasterize (imported
# BMP differs from the empty-scene BMP).
# ---------------------------------------------------------------
GLB="experiments/gltf-demo/assets/hierarchy.glb"
test -s "$GLB" || { echo "FAIL: $GLB missing"; exit 1; }
cat > "$WORK/f.script" <<EOF
new
add Old _ 0 0 0
importglb $PWD/$GLB
save SCENE_F1
undo
save SCENE_F2
EOF
sed -i '' "s|SCENE_F1|$WORK/f1.json|" "$WORK/f.script" 2>/dev/null || sed -i "s|SCENE_F1|$WORK/f1.json|" "$WORK/f.script"
sed -i '' "s|SCENE_F2|$WORK/f2.json|" "$WORK/f.script" 2>/dev/null || sed -i "s|SCENE_F2|$WORK/f2.json|" "$WORK/f.script"
mkdir -p "$WORK/runF"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/f.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runF" "$APP" > "$WORK/f.out" 2>&1
grep -q "^\[se\] imported glb path=.* nodes=4 meshes_appended=3 offset=0" "$WORK/f.out" || { echo "FAIL: glTF import shape marker"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/f.out" || { echo "FAIL: scenario F not green"; tail -5 "$WORK/f.out"; exit 1; }
grep -q '"name":"Side"' "$WORK/f1.json" || { echo "FAIL: imported node missing from save"; exit 1; }
if grep -q '"name":"Old"' "$WORK/f1.json"; then echo "FAIL: replace-doc kept the old node"; exit 1; fi
grep -q '"name":"Old"' "$WORK/f2.json" || { echo "FAIL: import undo did not restore the prior doc"; exit 1; }
if grep -q '"name":"Side"' "$WORK/f2.json"; then echo "FAIL: import undo kept imported nodes"; exit 1; fi
# Preview pixel witness: imported scene (meshes bound) vs empty scene.
cat > "$WORK/g.script" <<'EOF'
new
EOF
mkdir -p "$WORK/runG"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/g.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runG" "$APP" > "$WORK/g.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/g.out" || { echo "FAIL: scenario G not green"; exit 1; }
if cmp -s "$WORK/runF/scene_editor.bmp" "$WORK/runG/scene_editor.bmp"; then
    echo "FAIL: imported-scene BMP identical to empty-scene BMP (preview pane inert?)"
    exit 1
fi
echo "scenario F green (glTF import 4/3, undoable replace, preview pixels differ)"

echo "scene-editor check: all stages green (core oracles + 6 headless scenarios)"