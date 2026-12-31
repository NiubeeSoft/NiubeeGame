#!/bin/sh
# Headless contract check for the scene editor MVP (Arc D). Layers:
#   1. stage-1 gate: runtime typecheck + the se_* oracle suite (shadow model,
#      undo/redo exact-text fidelity, refusal forms, determinism);
#   2. build the windowed app ONCE (native);
#   3. scripted headless scenarios through the app's own test hook
#      (NIUBEE_SCENE_EDITOR_SCRIPT): happy-path editing + save, app-level
#      undo/redo fidelity, refusal forms with untouched-document proof,
#      run-to-run determinism (saved JSON + BMP byte identity), legacy v2
#      seed migration on open, the glTF import leg (hierarchy.glb ->
#      4 nodes / 3 raw meshes, undoable replace) with a preview-pane pixel
#      witness (imported-scene BMP differs from empty-scene BMP - the 3D
#      preview really rasterizes mesh nodes), the inline-edit commit flow
#      (editopen/edittypes/editcommit through the line-edit kernels into
#      plain RENAME/ADD commands), hierarchy-aware navigation (pre-order
#      vertical walking + collapse/expand with marker-level selection
#      assertions), and subtree removal.
#   4. scenario J: play-in-editor - the F5 moment headlessly: PLAY captures
#      the doc by clone into a live MiniEngine (si_instantiate), the instance
#      steps under gravity (element-wise milli-unit fall witness), STOP
#      returns to editing; the EDIT LOCK refuses mutating ops mid-play
#      (reason=playing) and the wrong-way play control refuses fail-closed;
#      the LOAD-BEARING neutrality witness cmps the post-play saved document
#      against the pre-play save AND a separate control run that never plays
#      (byte-exact); a second STOP-edit-PLAY cycle witnesses the hot-swap
#      shape; determinism reruns pin JSON + BMP byte identity; the play pane
#      gets a direct pixel probe of the headless BMP witness (orange body
#      markers inside the preview pane - present mid-play, absent in the
#      no-play control, MOVING between tick counts: the instance is alive).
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

# ---------------------------------------------------------------
# Scenario H: inline-edit commit flow (stage 2) - the scripted
# equivalent of typing: editopen prefills from the session,
# edittypes runs the line-edit kernel (le_type), editcommit
# translates the buffer into a PLAIN RENAME / ADD command (the
# exact grammar the keyboard commit path uses). Refusal forms:
# commit with the field closed, rename collision, and the
# no-trace proof (collision commit + cancel leave the doc
# byte-identical).
# ---------------------------------------------------------------
cat > "$WORK/h.script" <<'EOF'
new
add Root _ 0 0 0
add A Root 1 0 0
select 1
editopen rename
editclear
edittypes Beta
editcommit
save SCENE_H1
editopen add
editclear
edittypes Kid
editcommit
save SCENE_H2
editcommit
select 0
editopen rename
editclear
edittypes Beta
editcommit
editopen add
editcancel
save SCENE_H3
EOF
sed -i '' -e "s|SCENE_H1|$WORK/h1.json|" -e "s|SCENE_H2|$WORK/h2.json|" -e "s|SCENE_H3|$WORK/h3.json|" "$WORK/h.script" 2>/dev/null || sed -i -e "s|SCENE_H1|$WORK/h1.json|" -e "s|SCENE_H2|$WORK/h2.json|" -e "s|SCENE_H3|$WORK/h3.json|" "$WORK/h.script"
mkdir -p "$WORK/runH"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/h.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runH" "$APP" > "$WORK/h.out" 2>&1
grep -q "^\[se\] edit open mode=rename node=1" "$WORK/h.out" || { echo "FAIL: scenario H rename-open marker missing"; exit 1; }
grep -q "^\[se\] edit commit mode=0 rc=0 text=Beta" "$WORK/h.out" || { echo "FAIL: scenario H rename-commit marker missing"; exit 1; }
grep -q '"name":"Beta","parent":"Root"' "$WORK/h1.json" || { echo "FAIL: rename commit not persisted"; exit 1; }
grep -q "^\[se\] edit open mode=add parent_sel=1" "$WORK/h.out" || { echo "FAIL: scenario H add-open marker missing"; exit 1; }
grep -q '"name":"Kid","parent":"Beta"' "$WORK/h2.json" || { echo "FAIL: add commit not persisted under selection"; exit 1; }
# Refusals: commit with the field closed; rename collision (Beta exists).
grep -q "^\[se\] refused op=editcommit reason=notopen" "$WORK/h.out" || { echo "FAIL: closed-field commit refusal missing"; exit 1; }
grep -q "^\[se\] edit commit mode=0 rc=1 text=Beta" "$WORK/h.out" || { echo "FAIL: collision-commit refusal missing"; exit 1; }
grep -q "^\[se\] edit cancel" "$WORK/h.out" || { echo "FAIL: cancel marker missing"; exit 1; }
# No-trace proof: the collision commit and the cancel left the document
# byte-identical to the post-add state.
cmp "$WORK/h2.json" "$WORK/h3.json" || { echo "FAIL: edit refusals left a trace in the saved document"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/h.out" || { echo "FAIL: scenario H not green"; tail -5 "$WORK/h.out"; exit 1; }
echo "scenario H green (inline-rename/add commit flow, collision + closed-field refusals pinned)"

# ---------------------------------------------------------------
# Scenario I: hierarchy-aware navigation (stage 3) - the scripted
# equivalent of arrow keys through the SAME se_run_cmd dispatch.
# Forest R>A>C, R>B inserted as R,A,B,C: pre-order rows are
# R(0),A(1),C(3),B(2), so the down-chain from A must land on C(3)
# (displayed adjacency), NOT B(2) (insertion adjacency - the old
# linear-nav behavior). Collapse/expand and parent/child jumps are
# asserted via marker lines; the final leg proves the no-selection
# entry point (after removesub clears the selection, navdown
# re-enters at the first visible row) and the sel= summary state.
# ---------------------------------------------------------------
cat > "$WORK/i.script" <<'EOF'
new
add R _ 0 0 0
add A R 0 0 0
add B R 0 0 0
add C A 0 0 0
navup
navup
navdown
navdown
navdown
navdown
navleft
navright
navleft
navdown
navup
navleft
navright
navright
navright
removesub 3
navdown
EOF
mkdir -p "$WORK/runI"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/i.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runI" "$APP" > "$WORK/i.out" 2>&1
grep -q "^\[se\] nav dir=up from=3 to=1" "$WORK/i.out" || { echo "FAIL: scenario I pre-order up C->A missing"; exit 1; }
grep -q "^\[se\] nav dir=up from=1 to=0" "$WORK/i.out" || { echo "FAIL: scenario I up A->R missing"; exit 1; }
grep -q "^\[se\] nav dir=down from=0 to=1" "$WORK/i.out" || { echo "FAIL: scenario I down R->A missing"; exit 1; }
# The load-bearing assertion: A's displayed next row is C(3), not B(2).
grep -q "^\[se\] nav dir=down from=1 to=3" "$WORK/i.out" || { echo "FAIL: scenario I pre-order down A->C missing (nav not hierarchy-aware?)"; exit 1; }
grep -q "^\[se\] nav dir=down from=3 to=2" "$WORK/i.out" || { echo "FAIL: scenario I down C->B missing"; exit 1; }
grep -q "^\[se\] nav dir=down from=2 to=2" "$WORK/i.out" || { echo "FAIL: scenario I bottom-edge stay missing"; exit 1; }
grep -q "^\[se\] nav dir=left node=2 act=parent" "$WORK/i.out" || { echo "FAIL: scenario I leaf-parent jump missing"; exit 1; }
grep -q "^\[se\] nav dir=right node=0 act=child" "$WORK/i.out" || { echo "FAIL: scenario I first-child descent missing"; exit 1; }
grep -q "^\[se\] nav dir=left node=1 act=collapse" "$WORK/i.out" || { echo "FAIL: scenario I collapse missing"; exit 1; }
# Collapse-filtered walk: with A collapsed, A's next visible row is B(2).
grep -q "^\[se\] nav dir=down from=1 to=2" "$WORK/i.out" || { echo "FAIL: scenario I collapse-filtered walk missing"; exit 1; }
grep -q "^\[se\] nav dir=up from=2 to=1" "$WORK/i.out" || { echo "FAIL: scenario I up B->A missing"; exit 1; }
grep -q "^\[se\] nav dir=left node=1 act=parent" "$WORK/i.out" || { echo "FAIL: scenario I collapsed-node parent jump missing"; exit 1; }
grep -q "^\[se\] nav dir=right node=1 act=expand" "$WORK/i.out" || { echo "FAIL: scenario I expand missing"; exit 1; }
grep -q "^\[se\] nav dir=right node=1 act=child" "$WORK/i.out" || { echo "FAIL: scenario I post-expand descent missing"; exit 1; }
# No-selection entry: removesub cleared the selection; navdown re-enters at
# the first visible row (-1 label proves the sentinel formatting).
grep -q "^\[se\] nav dir=down from=-1 to=0" "$WORK/i.out" || { echo "FAIL: scenario I no-selection entry missing"; exit 1; }
grep -q "^\[se\] frames=.* sel=0" "$WORK/i.out" || { echo "FAIL: scenario I final selection state missing"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/i.out" || { echo "FAIL: scenario I not green"; tail -5 "$WORK/i.out"; exit 1; }
echo "scenario I green (pre-order nav + collapse/expand + no-selection entry, markers pinned)"

# ---------------------------------------------------------------
# Scenario J: play-in-editor (Arc D deepening part 2) - the F5
# moment, headlessly. J1 drives the FULL cycle through the same
# se_run_cmd dispatch the keyboard uses: setup a physics crate,
# save the PRE-play control, PLAY (instantiates via si_instantiate
# and steps frame 0), refuse mutating ops mid-play (the edit lock),
# refuse already-playing / toomany, step 60 frames (element-wise
# milli-unit fall witness - the crate falls under gravity), STOP,
# refuse notplaying forms, save POST-play, then a SECOND
# STOP-edit-PLAY cycle (the hot-swap shape: edit between cycles,
# re-instantiate fresh). Neutrality: PRE == POST byte-exact AND
# POST == a control run that never plays. Determinism: full rerun,
# JSON + BMP byte-identical.
# ---------------------------------------------------------------
cat > "$WORK/j.script" <<EOF
new
add Crate _ 0 4 0
select 0
setfield 0 has_body 1
save $WORK/j_pre.json
play
add X _ 0 0 0
undo
play
playstep 999999
playstep 60
stop
stop
playstep 5
save $WORK/j_post.json
add Floor _ 0 -5 0
play
playstep 30
stop
save $WORK/j_swap.json
EOF
# Control run: the SAME setup, no play commands at all - the neutrality
# comparison target the task requires (post-play doc vs pre-play control).
cat > "$WORK/jctrl.script" <<EOF
new
add Crate _ 0 4 0
select 0
setfield 0 has_body 1
save $WORK/j_ctrl.json
EOF
mkdir -p "$WORK/runJ" "$WORK/runJctrl"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/j.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runJ" "$APP" > "$WORK/j.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/jctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runJctrl" "$APP" > "$WORK/jctrl.out" 2>&1
# Play lifecycle markers.
grep -q "^\[se\] play started nodes=1 bodies=1" "$WORK/j.out" || { echo "FAIL: scenario J play-start marker missing"; exit 1; }
grep -q "^\[se\] playstep n=60 ticks=61 bodies=1  y0=-6505" "$WORK/j.out" || { echo "FAIL: scenario J fall witness missing (ticks=61: frame 0 at play + 60 steps)"; grep "playstep" "$WORK/j.out"; exit 1; }
grep -q "^\[se\] stopped ticks=61" "$WORK/j.out" || { echo "FAIL: scenario J stop marker missing"; exit 1; }
# Edit-lock refusals mid-play (fail-closed, reason=playing).
grep -q "^\[se\] refused op=add reason=playing" "$WORK/j.out" || { echo "FAIL: scenario J edit-lock add refusal missing"; exit 1; }
grep -q "^\[se\] refused op=undo reason=playing" "$WORK/j.out" || { echo "FAIL: scenario J edit-lock undo refusal missing"; exit 1; }
# Wrong-way play control refusals.
grep -q "^\[se\] refused op=play reason=already-playing" "$WORK/j.out" || { echo "FAIL: scenario J already-playing refusal missing"; exit 1; }
grep -q "^\[se\] refused op=playstep reason=toomany" "$WORK/j.out" || { echo "FAIL: scenario J playstep cap refusal missing"; exit 1; }
grep -q "^\[se\] refused op=stop reason=notplaying" "$WORK/j.out" || { echo "FAIL: scenario J stop-when-stopped refusal missing"; exit 1; }
grep -q "^\[se\] refused op=playstep reason=notplaying" "$WORK/j.out" || { echo "FAIL: scenario J playstep-when-stopped refusal missing"; exit 1; }
# Second cycle (hot-swap shape): fresh instance over the edited doc.
grep -q "^\[se\] play started nodes=2 bodies=1" "$WORK/j.out" || { echo "FAIL: scenario J second-cycle play marker missing"; exit 1; }
grep -q "^\[se\] playstep n=30 ticks=31 bodies=1" "$WORK/j.out" || { echo "FAIL: scenario J second-cycle playstep marker missing"; exit 1; }
grep -q "^\[se\] stopped ticks=31" "$WORK/j.out" || { echo "FAIL: scenario J second-cycle stop marker missing"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/j.out" || { echo "FAIL: scenario J not green"; tail -5 "$WORK/j.out"; exit 1; }
# NEUTRALITY (load-bearing): post-play doc == pre-play save, byte-exact;
# and == the control run that never played. The refused mid-play add and
# the refused undo left NO trace (they would have changed the doc).
cmp "$WORK/j_pre.json" "$WORK/j_post.json" || { echo "FAIL: play mutated the session document (PRE != POST)"; exit 1; }
cmp "$WORK/j_post.json" "$WORK/j_ctrl.json" || { echo "FAIL: post-play doc != never-played control run"; exit 1; }
# The second cycle DID edit (Floor added) - proving the lock released at STOP.
grep -q '"name":"Floor"' "$WORK/j_swap.json" || { echo "FAIL: post-stop edit did not persist (lock stuck?)"; exit 1; }
# Determinism: full rerun; saved JSON + BMP byte-identical.
cp "$WORK/j_post.json" "$WORK/j_post_run1.json"
mkdir -p "$WORK/runJ2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/j.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runJ2" "$APP" > "$WORK/j2.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/j2.out" || { echo "FAIL: scenario J determinism rerun not green"; exit 1; }
cmp "$WORK/j_post_run1.json" "$WORK/j_post.json" || { echo "FAIL: scenario J saved JSON not deterministic across runs"; exit 1; }
cmp "$WORK/runJ/scene_editor.bmp" "$WORK/runJ2/scene_editor.bmp" || { echo "FAIL: scenario J BMP not deterministic across runs"; exit 1; }
echo "scenario J green (play cycle, edit lock, neutrality cmp x2, hot-swap cycle, determinism)"

# ---------------------------------------------------------------
# Scenario J-pixels: the play pane's direct pixel probe (the honest
# visual-gap substitute - cua cannot screenshot the live window here,
# so the probe reads the headless BMP witness, the SAME framebuffer
# the window uploads). J2a/J2b run the SAME falling-crate scene to
# different tick counts and end MID-PLAY (final BMP shows the play
# pane): orange body markers (WARN 220,120,60 -> BGR 60,120,220 in
# the 24-bit BMP) must appear inside the preview pane region, the two
# tick counts must differ (the marker MOVED - the instance is alive),
# the no-play control must show ZERO marker pixels, and a J2a rerun
# must be byte-identical (determinism).
# ---------------------------------------------------------------
cat > "$WORK/j2a.script" <<EOF
new
add Crate _ 0 4 0
select 0
setfield 0 has_body 1
play
playstep 20
EOF
cat > "$WORK/j2b.script" <<EOF
new
add Crate _ 0 4 0
select 0
setfield 0 has_body 1
play
playstep 40
EOF
cat > "$WORK/j2c.script" <<EOF
new
add Crate _ 0 4 0
select 0
setfield 0 has_body 1
EOF
mkdir -p "$WORK/runJ2a" "$WORK/runJ2b" "$WORK/runJ2c"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/j2a.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runJ2a" "$APP" > "$WORK/j2a.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/j2b.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runJ2b" "$APP" > "$WORK/j2b.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/j2c.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runJ2c" "$APP" > "$WORK/j2c.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/j2a.out" || { echo "FAIL: scenario J-pixels J2a not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/j2b.out" || { echo "FAIL: scenario J-pixels J2b not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/j2c.out" || { echo "FAIL: scenario J-pixels J2c not green"; exit 1; }
# Probe failures must surface the friendly message, not an abrupt set -e
# abort (the scenario-D capture pattern).
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def count_orange(path):
    """Count WARN-color pixels (BGR 60,120,220 = RGB 220,120,60) inside the
    preview pane region (framebuffer coords x 644..951, y 28..315) of a
    24-bit bottom-up BGR BMP with 4-byte row padding."""
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    n = 0
    for y in range(28, 316):
        base = off + (h - 1 - y) * row
        for x in range(644, 952):
            i = base + x * 3
            if data[i] == 60 and data[i + 1] == 120 and data[i + 2] == 220:
                n += 1
    return n
a = count_orange(work + "/runJ2a/scene_editor.bmp")
b = count_orange(work + "/runJ2b/scene_editor.bmp")
c = count_orange(work + "/runJ2c/scene_editor.bmp")
print("marker pixels: tick20=%d tick40=%d noplay=%d" % (a, b, c))
assert a >= 16, "tick-20 play pane shows no body marker (>=16 px expected for one 4x4 marker)"
assert b >= 16, "tick-40 play pane shows no body marker"
assert c == 0, "no-play control shows marker pixels (pane leaked?)"
PYEOF
PROBE_RC=$?
set -e
[ "$PROBE_RC" = "0" ] || { echo "FAIL: scenario J-pixels marker probe"; exit 1; }
if cmp -s "$WORK/runJ2a/scene_editor.bmp" "$WORK/runJ2b/scene_editor.bmp"; then
    echo "FAIL: tick-20 and tick-40 play panes identical (body marker inert? simulation not stepping?)"
    exit 1
fi
# Determinism: J2a rerun byte-identical.
mkdir -p "$WORK/runJ2a2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/j2a.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runJ2a2" "$APP" > "$WORK/j2a2.out" 2>&1
cmp "$WORK/runJ2a/scene_editor.bmp" "$WORK/runJ2a2/scene_editor.bmp" || { echo "FAIL: scenario J-pixels BMP not deterministic across runs"; exit 1; }
echo "scenario J-pixels green (markers present mid-play, absent in control, moving across ticks, deterministic)"

echo "scene-editor check: all stages green (core oracles + 10 headless scenarios)"
