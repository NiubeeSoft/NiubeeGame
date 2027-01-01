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
#   5. scenarios R / R-pixels (Arc D deepening part 4): animation tracks
#      wired into scene docs + play - author keyframe clips through the
#      animadd/animkey grammar, PLAY samples them into the INSTANCE's node
#      tree (element-wise milli-unit witnesses: midpoint exactness, loop
#      wrap, clamp-hold), the edit lock refuses mid-play authoring, and the
#      neutrality cmp extends to animated scenes (PRE == POST == control);
#      R-pixels probes the play pane's pixels directly (the imported mesh
#      MOVES across ticks and differs from a no-animation control).
#   6. scenarios T / T-pixels (Arc D deepening part 5): the inline animation
#      timeline - scrub cursor (animseek), key insertion at the cursor
#      (animkeyat: sampled value on existing tracks, first-key capture on
#      track-less ones), active-clip selection (animclip), duplicate-time
#      policy mirroring R124, the play lock freezing all three timeline
#      opcodes mid-play, neutrality (PRE == POST == control) and determinism;
#      T-pixels probes the timeline panel's pixels directly (key markers
#      painted, playhead moving with the cursor time, insert adding exactly
#      one marker, no-clip control clean).
#   7. scenarios U / U-pixels (Arc D deepening part 6): quaternion ROTATION
#      channels with slerp interpolation - the "rot" grammar arity (9 tokens,
#      fail-closed parse gates, component channel words staying refused),
#      rotation authoring + play sampling into the INSTANCE's local basis
#      (element-wise hundred-thousandth quaternion witnesses read back through
#      se_basis_to_quat), the timeline rot composite (sampled slerp value /
#      first-key capture of the authored orientation), undo/redo byte-exact
#      for rotation keys, neutrality (PRE == POST == never-played control) and
#      determinism; U-pixels is the MOTION witness - the imported mesh node's
#      rendered geometry ORIENTS differently across sample times (pane-region
#      pixel probes: rotated vs t=0 vs no-animation control) with a
#      determinism rerun.
#   8. scenarios V / V-pixels (Arc D deepening part 7): per-key EASING -
#      the optional trailing animkey ease word (linear/step/easein/easeout/
#      easeinout), the se_ease_f shape kernel's hand-computed dyadic pins at
#      t=0.25 (EXACT: 15*TICK_DT is 0.25 in f32 - measured), the eased-slerp
#      state witness, explicit-"linear" normalization staying byte-neutral in
#      the saved document, fail-closed parse gates (unknown word / arity
#      overflow badline), neutrality (PRE == POST == never-played control)
#      and determinism; V-pixels is the MOTION-QUALITY witness - the imported
#      mesh node under an EASE_IN clip renders DIFFERENTLY from the same node
#      under a LINEAR clip at the SAME tick (pane-region pixel probes) plus
#      the no-animation control, with a determinism rerun.
#   9. scenarios W / W-pixels (Arc D deepening part 8): CLIP BLENDING /
#      CROSSFADE - the animblend/animblendclear grammar (strict parse gates,
#      op-level refusals, play-lock membership), the persisted blend list
#      (element-wise JSON fragments, linear ease omit_empty neutral), the
#      INSTANCE crossfade witnesses (t=0.25 pure-A px=500 via the w=0 identity
#      fast path, t=0.5 midpoint px=1500 hand-computed, t>=0.75 pure-B
#      px=3000/4000), the CUR readout showing the BLENDED value inside the
#      window (timeline-region pixel differential vs the no-blend control),
#      the violet window-shade region (countable fill pixels), refusal forms
#      leaving the doc untouched, neutrality (PRE == POST == never-played
#      control), undo/redo byte-exactness and determinism; W-pixels is the
#      MOTION witness - the imported mesh node crossfading between two clips
#      renders DIFFERENTLY from both the no-blend last-write-wins run and the
#      no-animation control at the SAME tick (pane-region pixel probes) with
#      a determinism rerun.
#   10. scenarios X (Arc D deepening part 9): ADDITIVE ANIMATION LAYERING -
#      the animaddlayer/animaddlayerclear grammar (strict parse gates, op-level
#      refusals incl. the negative reftime/weight domain and the self-layer
#      form, play-lock membership), the persisted additive list (element-wise
#      JSON fragments), the INSTANCE idle+wave composition witnesses (frame 0
#      px=-1000/py=-1000 = the reference term pulling down; tick 45 px=3500/
#      py=1250 hand-computed composed values; tick 60 px=5000/py=2000 with the
#      ZERO-DELTA guard returning the base BIT-EXACTLY), the CUR readout
#      showing the COMPOSED value on a covered channel (timeline-region pixel
#      differential vs the no-addlayer control), the amber per-layer pip
#      region (countable fill pixels), refusal forms leaving the doc untouched,
#      neutrality (PRE == POST == never-played control), undo/redo
#      byte-exactness and determinism.
#   11. scenario X-pixels (Arc D deepening part 9): the additive MOTION
#      witness - the imported mesh node under an idle+wave additive layer
#      renders DIFFERENTLY from BOTH the no-addlayer last-write-wins run AND
#      the naive (zero-reference) addition at the SAME tick (pane-region pixel
#      probes: the composed motion is neither base-only nor crossfade-
#      reparameterized), plus the no-animation control and the amber pip
#      region, with a determinism rerun.
#   12. scenario Y (Arc D deepening part 10): BEZIER/EASE CURVE EDITING -
#      the animease grammar (exact 6-token arity in BOTH lanes, strict parse
#      gates on channel/number/mode words), the core ease-edit ops (exact-time
#      targeting, persistence with LINEAR storing .None byte-neutrally,
#      refusal forms doc-untouched, undo/redo byte-exact), the play lock
#      freezing the op mid-play (reason=playing), neutrality (the never-edited
#      control run saves byte-identically to the pre-edit save; refusals leave
#      no trace; explicit-linear editing is byte-neutral) and determinism.
#   13. scenario Y-pixels (Arc D deepening part 10): the curve view's pixel
#      witnesses - the timeline pane's lower band paints the active channel's
#      value profile through the CORE samplers: the STEP hold segment counts
#      magenta pixels, the LINEAR diagonal counts cyan, the five-mode clip
#      counts EVERY mode color (countable per-mode regions), the rotation lane
#      plots the qw profile (yellow EASE_IN descent), the keyless control
#      paints NOTHING (byte-identical-frame contract), and the animease edit
#      FLIPS the painted pattern live (STEP -> LINEAR erases the magenta
#      hold), with a determinism rerun.
#   14. scenario Z (Arc D deepening part 11): FREE-FORM BEZIER HANDLES -
#       the animhandle/animhandleclear grammar (strict parse gates, 9/5-token
#       arity in BOTH lanes), the core handle ops (exact-time targeting,
#       persistence with the "handles" object riding the text, refusals
#       doc-untouched, undo/redo byte-exact), the play lock freezing the op
#       mid-play (reason=playing), clear-all-handles restoring the NEVER-
#       HANDLED document byte-for-byte (the omit_empty neutrality witness at
#       its strongest), the never-handled control run saving byte-identically
#       to the pre-edit save, and determinism.
#   15. scenario Z-pixels (Arc D deepening part 11): the handle language's
#       pixel witnesses - handled segments paint the SIXTH hue (handle blue,
#       countable region), the cubic profile matches an INDEPENDENT python
#       re-evaluation of the Bezier basis column-by-column (the painted curve
#       IS the sampling chain, witnessed at the BMP level), the 3x3 control-
#       point glyphs paint at their mapped positions (all 9 pixels each), the
#       out_dy sign flip RESHAPE the painted profile (before/after probes
#       differ at the predicted rows), the rotation lane paints glyphs too,
#       the keyless/handle-less controls paint ZERO blue (byte-identity
#       contract), the white selected-glyph path stays inert without hedit
#       state, with a determinism rerun.
#   16. scenario AA (Arc D deepening part 12): the dock/resizable panel
#       layout's grammar surface - `layoutset <pane> <dim> <value>` markers
#       pin the clamp bounds (timeline h ceiling 412 / floor 120, the linked
#       preview complement, the tree width budget after a props shrink), the
#       width cascade (prop_x/prev_x follow the widths), the nodim refusal
#       (tree h), the play-lock refusal mid-play (reason=playing - the
#       uniformity precedent), the parse refusals under STRICT (bad pane/dim
#       words, negative/fractional/garbage values, arity), and the document
#       neutrality (the layout ops never touch the saved doc: cmp against a
#       no-layout control run).
#   17. scenario AA-pixels (Arc D deepening part 12): the curve-overlap
#       resolution's pixel witnesses on a SEVEN-track document (the R131
#       documented limitation's exact shape) - at the DEFAULT split the row
#       bands 5-7 intrude into the curve frame region (accent-dark row
#       backgrounds + DIM axis lines countable INSIDE the frame rect);
#       enlarging the timeline (h 300) lifts the pane top so every row band
#       clears the frame (zero accent-dark inside the frame region, the gap
#       band probes PANEL) while the frame stays ANCHORED at its bottom-band
#       position (the frame-top probe DIM in both); the revert (h back to
#       236) restores the default frame BYTE-IDENTICALLY; determinism rerun.
#   18. scenario AB (Arc D deepening part 13): mouse targeting / click
#       selection - the headless pointer-injection hook (`pointer <x> <y>`
#       lines route synthetic EV_DOWN/EV_UP through the REAL pkg/ui routing
#       path) drives the se_run_cmd click router: a tree-row click selects
#       the row's node, a timeline-band click seeks the scrub cursor to the
#       dyadic-exact x-mapped time, a props-row click opens the numeric
#       inline field for that field; the refusal forms pin fail-closed
#       (nopane on the menu bar / column gap / status band - out-of-window
#       coordinates never reach the dispatch: se_ptr_reply drops them, the
#       encoding-overflow guard - noview on the preview, norow above the
#       property field band, nozone in the timeline header).
#   19. scenario AC (Arc D deepening part 13): the click-selection MOTION
#       witnesses - TWO INDEPENDENT click runs against one control (the
#       witnesses interfere when combined: selecting a clip-less node
#       degenerates the timeline's cursor mapping): the tree click moves the
#       selection accent (ACC blue) from row 0's band to row 2's band; the
#       timeline click moves the scrub cursor (white playhead column) from
#       the axis origin to the half-span; each clicked BMP differs from the
#       control, the timeline-click rerun is byte-identical (determinism).
#   20. scenario AD (Arc D deepening part 13): the resize-mode pane indicator
#       - the keyboard alternative's visible focus model for the pane handles
#       (`key <scalar>` injection drives 'g'/Tab without a display): mode ON
#       paints the rose 2px border around the SELECTED pane (timeline by
#       default), Tab cycles it to the tree (the border MOVES), mode OFF
#       restores the control frame BYTE-IDENTICALLY; the inactive state paints
#       zero rose pixels (the additive-witness contract); determinism rerun.
#   21. scenario AE (Arc D deepening part 14): PANE-RESIZE SPLITTER DRAGGING -
#       the `drag <sx> <sy> <ex> <ey>` hook synthesizes EV_DOWN+EV_MOVE+EV_UP
#       through the REAL pkg/ui routing; the resize mode ('g') arms the
#       splitter surface (the se_ptr_reply Pass gate hands splitter-zone
#       presses to the engine's drag-grip machinery, View.on_drag delivers the
#       lifecycle): dragging the tree|props gap shrinks the tree LIVE (the
#       pane boundary moves mid-gesture - probe regions flip PANEL<->BG on
#       BOTH sides of the moved edge), dragging the preview|timeline gap grows
#       the timeline through the LINKED split (prev_h + tl_h = VSUM holds -
#       the bottom-anchored curve frame stays put while the header text and
#       the pane top move); markers pin base/from/to/final element-wise;
#       determinism rerun.
#   22. scenario AF (Arc D deepening part 14): TIMELINE KEY DRAGGING - the
#       handle-edit mode ('h') arms the key surface; dragging a painted 4x4
#       key marker RETIMES it (the grab footprint IS the painted square; the
#       commit routes through the core retime op - ONE snapshot per gesture):
#       the saved document carries the retimed key element-wise, UNDO restores
#       the prior time byte-exactly, the marker MOVES in the BMP (WARN-count
#       probes at the old/new footprints, the untouched py-row markers stay
#       neutral), determinism rerun.
#   23. scenario AG (Arc D deepening part 14): the drag surface's refusal
#       forms - malformed hook lines fail closed (badline: arity, out-of-window
#       coordinates, negative tokens), UNARMED drags degrade to the EXACT R133
#       click behavior (a splitter-zone press still refuses nopane; a timeline
#       press still seeks), the play lock refuses every drag act mid-play
#       (reason=playing - the uniformity precedent, armed BEFORE play so the
#       Pass gate still fires), and a clean drag run passes STRICT mode.
#   24. scenario AH (Arc D deepening part 15): MENU-BAR CLICKS - the menu
#       chrome becomes pointer-addressable through the app-side click router
#       (no pkg/ui kernel change): a title-band press opens its dropdown (the
#       SAME State the keyboard f/e/r sets), an item-band press dispatches the
#       item's command through se_menu_apply - the ONE table the keyboard Enter
#       path shares - and anything else while open CLOSES the dropdown (the
#       Godot outside-click-close convention; the press is consumed). The
#       witnesses pin the open/toggle/switch shapes, the File > Save nopath
#       refusal through the click path, the outside-click consumption (the
#       selection stays put), the click-vs-keyboard COMMAND CONVERGENCE
#       element-wise (byte-identical play markers AND saved documents), the
#       dropdown region's pixels (the pm_select close-on-choose defect fix made
#       the list visible for the first time; the anchor correction puts it
#       under the title), a strict-clean run, and determinism.
#   25. scenario AI (Arc D deepening part 15): POINTER HOVER STATES - the
#       `hover <x> <y>` hook injects EV_MOVE through the REAL routing; the
#       renderer's slate tint (48,58,78) paints on the menu title cell (skipped
#       while that menu is open), the tree VISIBLE row under the pointer and
#       the property field row (the edit-overlay box geometry). Witnesses:
#       countable per-surface tints with the sibling cells/rows clean, the
#       selection accent winning over the hovered+selected row, gap hover
#       painting NOTHING (fail-closed), the control frame carrying zero tint
#       anywhere (the additive-witness contract), and determinism.
#   26. scenario AJ (Arc D deepening part 16): PREVIEW RAYCAST PICKING - a
#       click inside the preview pane unprojects through the preview camera
#       (se_preview_cam - ONE source of truth shared by the paint and the
#       picker) and intersects the collision kernel's two-sided ray-triangle
#       machinery (ray3_mesh) against every mesh-bearing node's world-space
#       geometry; nearest hit wins, exact ties resolve to the earliest
#       tree-order node. The `pointer <x> <y>` hook injects through the real
#       routing; witnesses pin the Side/Leaf/Arm selections (the tree accent
#       MOVES to the picked node's DFS row), the empty-sky noview refusal
#       form preserved EXACTLY (byte-identical to the pre-part-16 miss), the
#       clicked frames differing from the control, and determinism.
#   27. scenario AK (Arc D deepening part 16): WHEEL SCROLL - the overflowing
#       timeline row window and property field column become navigable. THE
#       WHEEL VERDICT (investigated, REACHABLE): pkg/ui v0.0.28's mac shell
#       pushes EV_SCROLL from NSEventTypeScrollWheel with a preceding EV_MOVE
#       ping, core.blood decodes it into InputKind.Wheel, and step.blood's
#       wheel probe delivers it to on_input_masked handlers covering
#       InputMask.Flag.Wheel - so the image-node mask grew the Wheel flag and
#       the `scroll <x> <y> <dy16>` hook injects EV_MOVE+EV_SCROLL through the
#       REAL routing. Witnesses: the timeline wheel-down scrolls the row
#       window (the active-channel highlight leaves the band - countable px to
#       ZERO), the clamp holds, wheel-up restores, the property wheel prints
#       the applied offset + cap, the scrolled frame differs from the control,
#       and determinism.
#   28. scenario AL (Arc D deepening part 17): PREVIEW-HOVER HIGHLIGHT - the
#       R136 deferral's edge-overlay machinery. Hovering the preview pane
#       resolves the mesh node under the pointer through the core's
#       se_hover_node (a gate over the R136 se_pick_node stack - hover and
#       click can never disagree) and overlays its world-space triangle edges
#       projected via mat4_xform_ndc through the preview camera's view-
#       projection, stroked 1px in pure green (0,255,0 - exact-RGB distinct
#       from every chrome color). The existing `hover <x> <y>` hook injects
#       through the REAL routing; witnesses pin the wireframe appearing on a
#       mesh hover (countable region + two pinned projection pixels: the
#       dyadic-exact axis/base pixel (798,172) and the apex-edge pixel
#       (768,130)), the sky hover painting NOTHING, the hover-off state
#       reverting BYTE-IDENTICALLY to the sky-only frame, the region MOVING
#       between nodes (Side vs Arm bounding boxes differ), containment (no
#       highlight pixel outside the sub-buffer rect), the control frame clean,
#       and determinism. The MID-PLAY phase pins the pose-following choice:
#       with Side animated away from its authored pose (animadd/animkey +
#       playstep 30), the hover wireframe stays EXACTLY at the document pose
#       (pixel-set-identical to the static frame's wireframe) while the
#       instance rendering diverges - the highlight follows the DOCUMENT
#       (consistent with picking), not the instance.
# Saved-scene assertions are ELEMENT-WISE: exact JSON field fragments
# grepped out of the serialized documents (never folded hashes); equality
# claims use byte-exact cmp. Exits non-zero on any mismatch.
# LANES (part 47): default = long mktemp WORK (the status-bar save-path label
# clips past the pane edge); NIUBEE_SE_WORK=<short /tmp path> pins a FIXED
# short WORK dir so the label FITS the band - the path-fits-in-band regime
# that pins the R166 same-script-rerun determinism fixes (see the WORK setup
# below). The short-WORK lane is ADDITIVE: zero product change, the default
# lane stays byte-identical.
# Part 48 adds the lane's POSITIVE "label fits the band" witness: inside
# scenario BB's pixel probe, under NIUBEE_SE_WORK the BB status-band diff
# must be NONZERO and reach the save path's LAST-CHAR CELL (the silent-
# degradation detector for clip-point drift - a future pane/font change that
# moves the clip left fails the probe loudly instead of degrading silently
# toward the masked regime); INERT under the long lane. Pure harness.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
# Short-WORK suite lane (Arc D deepening part 47): the status bar paints the
# session save path VERBATIM (experiments/scene-editor/render.blood se_r_status,
# x=560 y=588), so any pair of runs whose save paths differ is a
# path-DEPENDENT witness whenever the label fits the status band. Under
# mktemp's long paths the label clips past the pane edge and the dependence
# is MASKED (the R166 cross-save-path BMP class, 6 scenarios AV/AW/AX/AY/CB/CD
# fixed via same-script reruns); NIUBEE_SE_WORK pins a FIXED SHORT WORK dir
# to exercise the path-fits-in-band regime DELIBERATELY, pinning those fixes
# in CI. macOS mktemp IGNORES TMPDIR (editaudit part-46 measurement), so the
# override must be a fixed path, not a temp-dir knob. Unset -> the normal
# mktemp lane (byte-identical behavior; the short-WORK lane is additive).
# Usage: NIUBEE_SE_WORK=/tmp/wk sh scripts/scene-editor-check.sh
if [ -n "${NIUBEE_SE_WORK:-}" ]; then
    WORK="$NIUBEE_SE_WORK"
    case "$WORK" in
        /tmp/*) ;;
        *) echo "FAIL: NIUBEE_SE_WORK must be an absolute /tmp/... path (got '$WORK')"; exit 1 ;;
    esac
    case "$WORK" in
        */) echo "FAIL: NIUBEE_SE_WORK must not end with / (got '$WORK')"; exit 1 ;;
    esac
    # rm -rf safety: '/tmp/..' and '/tmp/.' match the /tmp/* shape above but
    # would wipe ALL of /tmp - refuse dot-segments outright.
    case "$WORK" in
        *..*) echo "FAIL: NIUBEE_SE_WORK must not contain '..' (got '$WORK')"; exit 1 ;;
    esac
    if [ "$WORK" = "/tmp/." ]; then
        echo "FAIL: NIUBEE_SE_WORK must not be '/tmp/.' (got '$WORK')"; exit 1
    fi
    # The lane exists to exercise the SHORT-path regime: a long override
    # defeats its purpose (the label clips again) AND guards the rm -rf
    # below against fat-fingered paths. Measured bound: a 16-char WORK keeps
    # the deepest save path (~46 chars incl. the run subdir) fully visible
    # at px < 960 (editaudit: /tmp/wk3-class dirs put the label end at 770).
    WLEN=${#WORK}
    if [ "$WLEN" -gt 16 ]; then
        echo "FAIL: NIUBEE_SE_WORK too long ($WLEN chars > 16) - the short-WORK lane needs a SHORT dir so the status-bar save-path label FITS the band"
        exit 1
    fi
    rm -rf "$WORK"
    mkdir -p "$WORK"
    SHORT_WORK_LANE=1
else
    WORK=$(mktemp -d)
    SHORT_WORK_LANE=0
fi
trap 'rc=$?; if [ "$SHORT_WORK_LANE" = "1" ] && [ "$rc" != "0" ]; then echo "short-WORK lane FAILED (rc=$rc); WORK kept at $WORK for inspection"; else rm -rf "$WORK"; fi' EXIT
if [ "$SHORT_WORK_LANE" = "1" ]; then
    echo "== SHORT-WORK lane: fixed WORK=$WORK (${#WORK} chars) - status-bar save-path labels FIT the band (path-fits-in-band regime; pins the R166 same-script-rerun determinism fixes) =="
fi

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

# ---------------------------------------------------------------
# Scenario K: numeric inline fields (Arc D deepening part 3) - the
# scripted equivalent of the 'p'/Tab editing flow. K1 drives the FULL
# cycle through the same se_run_cmd dispatch: editnum opens the field
# prefilled with the CURRENT value (se_fmt_num plain decimal), the typed
# buffer commits through the strict se_parse_num gate into the PLAIN
# SETFIELD command. BYTE-IDENTITY WITNESS: the committed document cmps
# against a control run that sets the SAME value through the `setfield`
# grammar - inline path == grammar path by construction (same parser,
# same rounding). As-is prefill commits (no typing) must leave the doc
# unchanged (the formatter's output always parses back). K2 pins the
# refusal forms: no-selection open, garbage ("abc"), double dot
# ("1.2.3"), empty buffer - each refused with a diagnostic and the doc
# proven untouched (pre == post cmp); a non-whitelisted field word fails
# closed at PARSE (badline). Strict mode turns the refusals into a
# failing exit code. K-pixels: the numeric overlay paints over the
# PROPERTY panel row it edits (fill-color probe of the headless BMP
# witness - present mid-edit, absent in control, deterministic rerun).
# ---------------------------------------------------------------
cat > "$WORK/k.script" <<'EOF'
new
add Root _ 0 0 0
add A Root 1 0 0
select 1
editnum px
editclear
edittypes 2.25
editcommit
save SCENE_K1
editnum px
editcommit
editnum py
editcommit
save SCENE_K1B
EOF
cat > "$WORK/kctrl.script" <<'EOF'
new
add Root _ 0 0 0
add A Root 1 0 0
select 1
setfield 1 px 2.25
save SCENE_KCTRL
EOF
# NOTE: SCENE_K1B must be substituted BEFORE SCENE_K1 (the shorter token is a
# prefix of the longer one - order matters, defect caught on first full run).
sed -i '' -e "s|SCENE_K1B|$WORK/k1b.json|" -e "s|SCENE_K1|$WORK/k1.json|" "$WORK/k.script" 2>/dev/null || sed -i -e "s|SCENE_K1B|$WORK/k1b.json|" -e "s|SCENE_K1|$WORK/k1.json|" "$WORK/k.script"
sed -i '' "s|SCENE_KCTRL|$WORK/kctrl.json|" "$WORK/kctrl.script" 2>/dev/null || sed -i "s|SCENE_KCTRL|$WORK/kctrl.json|" "$WORK/kctrl.script"
mkdir -p "$WORK/runK" "$WORK/runKctrl"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/k.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runK" "$APP" > "$WORK/k.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/kctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runKctrl" "$APP" > "$WORK/kctrl.out" 2>&1
grep -q "^\[se\] edit open mode=num node=1 field=px" "$WORK/k.out" || { echo "FAIL: scenario K numeric-open marker missing"; exit 1; }
grep -q "^\[se\] edit commit mode=2 rc=0 field=px text=2.25" "$WORK/k.out" || { echo "FAIL: scenario K numeric-commit marker missing"; exit 1; }
grep -q '"px":2.25' "$WORK/k1.json" || { echo "FAIL: numeric commit not persisted"; exit 1; }
# As-is prefill commits: the formatter's output parses back (round-trip), and
# committing unchanged values leaves the document byte-identical.
grep -q "^\[se\] edit commit mode=2 rc=0 field=py text=0" "$WORK/k.out" || { echo "FAIL: scenario K prefill integer-form commit missing"; exit 1; }
cmp "$WORK/k1.json" "$WORK/k1b.json" || { echo "FAIL: as-is prefill commits left a trace in the saved document"; exit 1; }
# BYTE-IDENTITY (load-bearing): inline commit == grammar setfield path.
cmp "$WORK/k1.json" "$WORK/kctrl.json" || { echo "FAIL: inline numeric commit != grammar setfield path (byte mismatch)"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/k.out" || { echo "FAIL: scenario K not green"; tail -5 "$WORK/k.out"; exit 1; }
# K2: refusal forms - doc untouched, strict-mode exit.
cat > "$WORK/k2.script" <<'EOF'
new
editnum px
add Root _ 0 0 0
add A Root 1 0 0
select 1
save SCENE_K2PRE
editnum px
editclear
edittypes abc
editcommit
editnum py
editclear
edittypes 1.2.3
editcommit
editnum pz
editclear
editcommit
editnum bogus
save SCENE_K2
EOF
sed -i '' -e "s|SCENE_K2PRE|$WORK/k2_pre.json|" -e "s|SCENE_K2|$WORK/k2.json|" "$WORK/k2.script" 2>/dev/null || sed -i -e "s|SCENE_K2PRE|$WORK/k2_pre.json|" -e "s|SCENE_K2|$WORK/k2.json|" "$WORK/k2.script"
mkdir -p "$WORK/runK2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/k2.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runK2" "$APP" > "$WORK/k2.out" 2>&1
grep -q "^\[se\] refused op=editnum reason=noselection" "$WORK/k2.out" || { echo "FAIL: scenario K noselection refusal missing"; exit 1; }
grep -q "^\[se\] refused op=editcommit reason=badnum field=px text=abc" "$WORK/k2.out" || { echo "FAIL: scenario K garbage-input refusal missing"; exit 1; }
grep -q "^\[se\] refused op=editcommit reason=badnum field=py text=1.2.3" "$WORK/k2.out" || { echo "FAIL: scenario K double-dot refusal missing"; exit 1; }
grep -q "^\[se\] refused op=editcommit reason=badnum field=pz text=$" "$WORK/k2.out" || { echo "FAIL: scenario K empty-buffer refusal missing"; exit 1; }
grep -q "^\[se\] badline line=[0-9]* text=editnum bogus" "$WORK/k2.out" || { echo "FAIL: scenario K non-whitelisted-field badline missing"; exit 1; }
cmp "$WORK/k2_pre.json" "$WORK/k2.json" || { echo "FAIL: numeric refusals left a trace in the saved document"; exit 1; }
set +e
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/k2.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runK2" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/k2strict.out" 2>&1
K2STRICT_RC=$?
set -e
[ "$K2STRICT_RC" = "1" ] || { echo "FAIL: scenario K strict mode exit=$K2STRICT_RC expected 1"; exit 1; }
grep -q "^\[se\] checks failed" "$WORK/k2strict.out" || { echo "FAIL: scenario K strict summary missing"; exit 1; }
# K-pixels: the numeric overlay's direct pixel probe (same substitute the play
# pane uses - cua cannot screenshot the live window here, so the probe reads
# the headless BMP witness, the SAME framebuffer the window uploads).
cat > "$WORK/k3a.script" <<'EOF'
new
add A _ 0 0 0
select 0
editnum px
editclear
edittypes 1.5
EOF
cat > "$WORK/k3b.script" <<'EOF'
new
add A _ 0 0 0
select 0
EOF
mkdir -p "$WORK/runK3a" "$WORK/runK3b"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/k3a.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runK3a" "$APP" > "$WORK/k3a.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/k3b.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runK3b" "$APP" > "$WORK/k3b.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/k3a.out" || { echo "FAIL: scenario K-pixels K3a not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/k3b.out" || { echo "FAIL: scenario K-pixels K3b not green"; exit 1; }
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def count_overlay(path):
    """Count numeric-overlay fill pixels (RGB 40,52,84 -> BGR 84,52,40 in the
    24-bit BMP) inside the property-panel px-row region (x 290..630,
    y 92..109) - the box se_r_edit_field_num paints over the edited row."""
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    n = 0
    for y in range(92, 110):
        base = off + (h - 1 - y) * row
        for x in range(290, 631):
            i = base + x * 3
            if data[i] == 84 and data[i + 1] == 52 and data[i + 2] == 40:
                n += 1
    return n
a = count_overlay(work + "/runK3a/scene_editor.bmp")
b = count_overlay(work + "/runK3b/scene_editor.bmp")
print("numeric-overlay px: editing=%d control=%d" % (a, b))
assert a > 100, "mid-edit BMP shows no numeric overlay box (>=100 px expected)"
assert b == 0, "control BMP shows overlay pixels (panel leaked?)"
PYEOF
KP_RC=$?
set -e
[ "$KP_RC" = "0" ] || { echo "FAIL: scenario K-pixels overlay probe"; exit 1; }
# Determinism: K3a rerun byte-identical.
mkdir -p "$WORK/runK3a2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/k3a.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runK3a2" "$APP" > "$WORK/k3a2.out" 2>&1
cmp "$WORK/runK3a/scene_editor.bmp" "$WORK/runK3a2/scene_editor.bmp" || { echo "FAIL: scenario K BMP not deterministic across runs"; exit 1; }
echo "scenario K green (numeric commit == grammar byte-exact, prefill round-trip, badnum/noselection/badline refusals doc-untouched, strict exit 1, overlay pixel probe, determinism)"

# ---------------------------------------------------------------
# Scenario Q: quit grammar closure (Arc D deepening part 3) - the flagged
# dead opcode (SE_OP_QUIT parsed but dispatched nowhere) now exits cleanly:
# the scripted run stops AT the quit line (commands after it NEVER execute -
# the q2.json absence is the witness), the normal shutdown tail completes
# (BMP witness + summary + exit 0), and no partial save happens (q1 holds
# exactly the pre-quit document; quit itself wrote nothing). Strict mode also
# exits 0: quit is a clean lifecycle exit, not a refusal.
# ---------------------------------------------------------------
cat > "$WORK/q.script" <<'EOF'
new
add X _ 0 0 0
save SCENE_Q1
quit
add Y _ 0 0 0
save SCENE_Q2
EOF
sed -i '' -e "s|SCENE_Q1|$WORK/q1.json|" -e "s|SCENE_Q2|$WORK/q2.json|" "$WORK/q.script" 2>/dev/null || sed -i -e "s|SCENE_Q1|$WORK/q1.json|" -e "s|SCENE_Q2|$WORK/q2.json|" "$WORK/q.script"
mkdir -p "$WORK/runQ"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/q.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runQ" "$APP" > "$WORK/q.out" 2>&1
Q_RC=$?
[ "$Q_RC" = "0" ] || { echo "FAIL: scenario Q quit exit=$Q_RC expected 0"; exit 1; }
grep -q "^\[se\] quit" "$WORK/q.out" || { echo "FAIL: scenario Q quit marker missing"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/q.out" || { echo "FAIL: scenario Q shutdown tail incomplete"; exit 1; }
test -s "$WORK/q1.json" || { echo "FAIL: scenario Q pre-quit save missing"; exit 1; }
grep -q '"name":"X"' "$WORK/q1.json" || { echo "FAIL: scenario Q pre-quit content wrong"; exit 1; }
if grep -q '"name":"Y"' "$WORK/q1.json"; then echo "FAIL: scenario Q post-quit command leaked into the doc"; exit 1; fi
if test -e "$WORK/q2.json"; then echo "FAIL: scenario Q ran commands after quit (q2.json written)"; exit 1; fi
# Strict mode: quit is a clean lifecycle exit, not a refusal -> still 0.
mkdir -p "$WORK/runQstrict"
set +e
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/q.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runQstrict" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/qstrict.out" 2>&1
QSTRICT_RC=$?
set -e
[ "$QSTRICT_RC" = "0" ] || { echo "FAIL: scenario Q strict-mode quit exit=$QSTRICT_RC expected 0"; exit 1; }
echo "scenario Q green (quit exits cleanly at its line, post-quit commands never run, no partial save, strict exit 0)"

# ---------------------------------------------------------------
# Scenario R: animation tracks wired into play mode (Arc D deepening
# part 4) - the author -> save -> play -> watch-it-move loop, headlessly.
# R1 drives the FULL cycle through the same se_run_cmd dispatch: author a
# keyframe clip (animadd/animkey grammar), refuse malformed forms fail-closed
# (unknown node / duplicate clip rc=1; bad channel word / exponent-form
# duration badline at PARSE), PLAY samples the clip into the INSTANCE's node
# tree (element-wise milli-unit anim witnesses: frame 0 at t=0 shows the
# authored start, playstep 30 lands the hand-computed midpoint px=1000),
# the edit lock refuses mid-play authoring (reason=playing), STOP releases
# it, and a SECOND cycle witnesses the loop-wrap kernel (bounce clip wraps
# by whole periods: 2000 -> 0 -> 1999 f32-accumulation) AND the clamp-hold
# kernel (non-loop ride pins at its final key: px=2000 past duration).
# NEUTRALITY (load-bearing, extends scenario J): PRE == POST byte-exact AND
# POST == a control run that never plays - even with clips authored AND
# played. Determinism: full rerun, JSON + anim markers + BMP byte-identical.
# ---------------------------------------------------------------
cat > "$WORK/r.script" <<EOF
new
add Root _ 0 0 0
add Box Root 0 0 0
add Mover Root 0 0 0
animadd Ghost x 1 0
animadd Box ride 1 0
animadd Box ride 1 0
animkey Box ride bogus 0 0
animadd Box nan 1e5 0
animkey Box ride px 0 0
animkey Box ride px 1 2
save $WORK/r_pre.json
play
animadd Box mid 1 0
playstep 30
stop
save $WORK/r_post.json
animadd Mover bounce 0.5 1
animkey Mover bounce px 0 0
animkey Mover bounce px 0.25 2
animkey Mover bounce px 0.5 0
play
playstep 15
playstep 15
playstep 15
playstep 15
stop
EOF
# Control run: the SAME authored scene, no play commands at all - the
# neutrality comparison target (post-play doc vs never-played control).
cat > "$WORK/rctrl.script" <<EOF
new
add Root _ 0 0 0
add Box Root 0 0 0
add Mover Root 0 0 0
animadd Box ride 1 0
animkey Box ride px 0 0
animkey Box ride px 1 2
save $WORK/r_ctrl.json
EOF
mkdir -p "$WORK/runR" "$WORK/runRctrl"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/r.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runR" "$APP" > "$WORK/r.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/rctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runRctrl" "$APP" > "$WORK/rctrl.out" 2>&1
# Authoring refusal forms (fail-closed, doc untouched - proven by the
# PRE==POST cmp below: none of these refusals left a trace).
grep -q "^\[se\] refused line=[0-9]* op=animadd rc=1" "$WORK/r.out" || { echo "FAIL: scenario R unknown-node animadd refusal missing"; exit 1; }
grep -q "^\[se\] badline line=[0-9]* text=animkey Box ride bogus 0 0" "$WORK/r.out" || { echo "FAIL: scenario R bad-channel badline missing"; exit 1; }
grep -q "^\[se\] badline line=[0-9]* text=animadd Box nan 1e5 0" "$WORK/r.out" || { echo "FAIL: scenario R exponent-form badline missing"; exit 1; }
# Play-side sampling witnesses (element-wise milli-units, hand-computed).
grep -q "^\[se\] anim clip=ride node=1 px=0 py=0 pz=0$" "$WORK/r.out" || { echo "FAIL: scenario R frame-0 anim witness missing"; grep "\[se\] anim" "$WORK/r.out"; exit 1; }
grep -q "^\[se\] refused op=animadd reason=playing" "$WORK/r.out" || { echo "FAIL: scenario R anim edit-lock refusal missing"; exit 1; }
grep -q "^\[se\] anim clip=ride node=1 px=1000 py=0 pz=0$" "$WORK/r.out" || { echo "FAIL: scenario R midpoint anim witness missing (px=1000 at t~0.5)"; grep "\[se\] anim" "$WORK/r.out"; exit 1; }
grep -q "^\[se\] stopped ticks=31" "$WORK/r.out" || { echo "FAIL: scenario R first-cycle stop marker missing"; exit 1; }
# Second cycle: loop-wrap + clamp-hold kernels (both clips sample every tick;
# separate target nodes keep the per-clip witnesses unambiguous).
grep -q "^\[se\] anim clip=ride node=1 px=0 py=0 pz=0 clip=bounce node=2 px=0 py=0 pz=0$" "$WORK/r.out" || { echo "FAIL: scenario R second-cycle frame-0 witnesses missing"; exit 1; }
grep -q "^\[se\] anim clip=ride node=1 px=500 py=0 pz=0 clip=bounce node=2 px=2000 py=0 pz=0$" "$WORK/r.out" || { echo "FAIL: scenario R quarter-period witnesses missing (ride=500, bounce peak=2000)"; exit 1; }
grep -q "^\[se\] anim clip=ride node=1 px=1000 py=0 pz=0 clip=bounce node=2 px=0 py=0 pz=0$" "$WORK/r.out" || { echo "FAIL: scenario R loop-wrap witness missing (bounce wrapped to 0)"; exit 1; }
grep -q "^\[se\] anim clip=ride node=1 px=1500 py=0 pz=0 clip=bounce node=2 px=1999 py=0 pz=0$" "$WORK/r.out" || { echo "FAIL: scenario R three-quarter witnesses missing (bounce 1999 = f32 accumulation)"; exit 1; }
grep -q "^\[se\] anim clip=ride node=1 px=2000 py=0 pz=0 clip=bounce node=2 px=0 py=0 pz=0$" "$WORK/r.out" || { echo "FAIL: scenario R clamp-hold witness missing (ride pinned at final key past duration)"; exit 1; }
grep -q "^\[se\] stopped ticks=61" "$WORK/r.out" || { echo "FAIL: scenario R second-cycle stop marker missing"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/r.out" || { echo "FAIL: scenario R not green"; tail -5 "$WORK/r.out"; exit 1; }
# NEUTRALITY (load-bearing): post-play doc == pre-play save, byte-exact;
# and == the control run that never played. The mid-play refused animadd
# left NO trace (it would have changed the doc).
cmp "$WORK/r_pre.json" "$WORK/r_post.json" || { echo "FAIL: animated play mutated the session document (PRE != POST)"; exit 1; }
cmp "$WORK/r_post.json" "$WORK/r_ctrl.json" || { echo "FAIL: post-animated-play doc != never-played control run"; exit 1; }
# Determinism: full rerun; saved JSON + anim markers + BMP byte-identical.
cp "$WORK/r_post.json" "$WORK/r_post_run1.json"
mkdir -p "$WORK/runR2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/r.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runR2" "$APP" > "$WORK/r2.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/r2.out" || { echo "FAIL: scenario R determinism rerun not green"; exit 1; }
cmp "$WORK/r_post_run1.json" "$WORK/r_post.json" || { echo "FAIL: scenario R saved JSON not deterministic across runs"; exit 1; }
grep "\[se\] anim" "$WORK/r.out" > "$WORK/r_anim1.txt"
grep "\[se\] anim" "$WORK/r2.out" > "$WORK/r_anim2.txt"
cmp "$WORK/r_anim1.txt" "$WORK/r_anim2.txt" || { echo "FAIL: scenario R anim markers not deterministic across runs"; exit 1; }
cmp "$WORK/runR/scene_editor.bmp" "$WORK/runR2/scene_editor.bmp" || { echo "FAIL: scenario R BMP not deterministic across runs"; exit 1; }
echo "scenario R green (author->play->move loop, loop-wrap + clamp kernels, edit lock, neutrality cmp x2, determinism)"

# ---------------------------------------------------------------
# Scenario R-pixels: the animation's direct pixel probe (the honest
# visual-gap substitute - cua cannot screenshot the live window here, so
# the probe reads the headless BMP witness, the SAME framebuffer the
# window uploads). A glTF-imported mesh node (Side, mesh-bound at the
# root level) carries a px clip 0 -> 2 over 1s: the play pane's pane-region
# pixels must DIFFER between two tick counts (the mesh MOVED - the sampled
# transform reached me_frame's per-frame plan compilation) and DIFFER from
# a no-animation control at the same tick (animation changed the render).
# Non-bg pixel counts prove the mesh really rasterizes in the play pane.
# The pz=3000 witness leg proves UNANIMATED channels keep their authored
# values (the clip writes px only). Determinism: rp-a rerun byte-identical.
# ---------------------------------------------------------------
GLB_ANIM="experiments/gltf-demo/assets/hierarchy.glb"
test -s "$GLB_ANIM" || { echo "FAIL: $GLB_ANIM missing"; exit 1; }
cat > "$WORK/rp_a.script" <<EOF
new
importglb $PWD/$GLB_ANIM
animadd Side move 1 0
animkey Side move px 0 0
animkey Side move px 1 2
play
playstep 30
EOF
cat > "$WORK/rp_b.script" <<EOF
new
importglb $PWD/$GLB_ANIM
animadd Side move 1 0
animkey Side move px 0 0
animkey Side move px 1 2
play
playstep 60
EOF
cat > "$WORK/rp_c.script" <<EOF
new
importglb $PWD/$GLB_ANIM
play
playstep 30
EOF
mkdir -p "$WORK/runRPa" "$WORK/runRPb" "$WORK/runRPC"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/rp_a.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runRPa" "$APP" > "$WORK/rpa.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/rp_b.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runRPb" "$APP" > "$WORK/rpb.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/rp_c.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runRPC" "$APP" > "$WORK/rpc.out" 2>&1
grep -q "^\[se\] anim clip=move node=1 px=1000 py=0 pz=3000" "$WORK/rpa.out" || { echo "FAIL: scenario R-pixels tick-30 witness missing (pz=3000 proves untouched channels)"; grep "\[se\] anim" "$WORK/rpa.out"; exit 1; }
grep -q "^\[se\] anim clip=move node=1 px=2000 py=0 pz=3000" "$WORK/rpb.out" || { echo "FAIL: scenario R-pixels tick-60 witness missing"; grep "\[se\] anim" "$WORK/rpb.out"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/rpa.out" || { echo "FAIL: scenario R-pixels rp-a not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/rpb.out" || { echo "FAIL: scenario R-pixels rp-b not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/rpc.out" || { echo "FAIL: scenario R-pixels rp-c not green"; exit 1; }
# Probe failures must surface the friendly message, not an abrupt set -e
# abort (the scenario-D capture pattern).
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def pane_bytes(path):
    """Extract the preview-pane region (x 644..951, y 28..315) as raw BGR
    bytes - the region ABOVE the PLAYING label row, so the comparison sees
    rasterized content only (never the tick-count label text)."""
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    out = bytearray()
    for y in range(28, 316):
        base = off + (h - 1 - y) * row
        out += data[base + 644*3 : base + 952*3]
    return bytes(out)
def count_nonbg(path):
    """Count pixels inside the pane differing from the pane bg color
    (RGB 12,13,18 -> BGR 18,13,12 in the 24-bit BMP)."""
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
            if not (data[i] == 18 and data[i + 1] == 13 and data[i + 2] == 12):
                n += 1
    return n
a_path = work + "/runRPa/scene_editor.bmp"
b_path = work + "/runRPb/scene_editor.bmp"
c_path = work + "/runRPC/scene_editor.bmp"
na = count_nonbg(a_path)
nb = count_nonbg(b_path)
nc = count_nonbg(c_path)
print("pane non-bg px: tick30=%d tick60=%d noplay=%d" % (na, nb, nc))
assert na > 500, "tick-30 play pane shows no rasterized mesh content"
assert nb > 500, "tick-60 play pane shows no rasterized mesh content"
assert nc > 500, "no-animation control pane shows no rasterized mesh content"
a = pane_bytes(a_path)
b = pane_bytes(b_path)
c = pane_bytes(c_path)
assert a != b, "tick-30 and tick-60 panes identical (animated mesh inert? sampling not reaching the draw plan?)"
assert a != c, "animated pane identical to no-animation control (animation did not change the render?)"
PYEOF
RP_RC=$?
set -e
[ "$RP_RC" = "0" ] || { echo "FAIL: scenario R-pixels pane probe"; exit 1; }
# Determinism: rp-a rerun byte-identical.
mkdir -p "$WORK/runRPa2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/rp_a.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runRPa2" "$APP" > "$WORK/rpa2.out" 2>&1
cmp "$WORK/runRPa/scene_editor.bmp" "$WORK/runRPa2/scene_editor.bmp" || { echo "FAIL: scenario R-pixels BMP not deterministic across runs"; exit 1; }
echo "scenario R-pixels green (mesh pixels move across ticks, differ from control, pz witness, deterministic)"

# ---------------------------------------------------------------
# Scenario T: inline animation timeline (Arc D deepening part 5) -
# the author -> SEE -> steer loop, headlessly. T drives the FULL
# timeline cycle through the same se_run_cmd dispatch: author clips,
# move the scrub cursor (animseek), insert keys AT THE CURSOR
# (animkeyat - sampled value on an existing track, first-key capture
# on a track-less one), pick the active clip (animclip), and pin the
# refusal forms: negative seek (op-level, the animkey responsibility
# split), unknown node/clip, bad channel word (badline at PARSE),
# unowned clip, and the play lock (all three timeline opcodes refuse
# mid-play - authoring intent frozen uniformly). Duplicate-time
# policy mirrors R124's animkey (new key BEFORE existing, witnessed
# by the element-wise key-count delta). NEUTRALITY: the play cycle
# leaves the doc byte-identical (PRE == POST == never-played control).
# Determinism: full rerun, JSON + BMP byte-identical.
# ---------------------------------------------------------------
cat > "$WORK/t.script" <<EOF
new
add Root _ 0 0 0
add Box Root 0 0 0
add Mover Root 0 0 0
animadd Ghost x 1 0
animadd Box ride 1 0
animadd Box walk 2 1
animkey Box ride px 0 0
animkey Box ride px 1 2
select 1
setfield 1 pz 7
animseek 0.5
animkeyat Box ride px
save SCENE_T1
animkeyat Box ride pz
save SCENE_T2
animclip Box walk
animkey Box walk py 0 5
animkey Box walk py 2 1
animseek 1
animkeyat Box walk py
save SCENE_T3
animclip Box ride
animseek 0
animkeyat Box ride px
save SCENE_T4
animseek -1
animkeyat Box ghost px
animkeyat Ghost ride px
animkeyat Box ride bogus
animclip Box ghost
animclip Ghost ride
save SCENE_TPLAYPRE
play
animkeyat Box ride px
animseek 0.5
animclip Box walk
stop
save SCENE_TPOST
EOF
# Control run: the SAME authoring, no play commands at all - the neutrality
# comparison target (post-play doc vs never-played control).
cat > "$WORK/tctrl.script" <<EOF
new
add Root _ 0 0 0
add Box Root 0 0 0
add Mover Root 0 0 0
animadd Ghost x 1 0
animadd Box ride 1 0
animadd Box walk 2 1
animkey Box ride px 0 0
animkey Box ride px 1 2
select 1
setfield 1 pz 7
animseek 0.5
animkeyat Box ride px
animkeyat Box ride pz
animclip Box walk
animkey Box walk py 0 5
animkey Box walk py 2 1
animseek 1
animkeyat Box walk py
animclip Box ride
animseek 0
animkeyat Box ride px
save SCENE_TCTRL
EOF
# Substitution note (the K-scenario prefix-collision habit): no SCENE_T* token
# here is a prefix of another, so substitution order does not matter; the
# longest-first -e chain keeps the pattern explicit anyway.
sed -i '' -e "s|SCENE_TPLAYPRE|$WORK/t_playpre.json|" -e "s|SCENE_TPOST|$WORK/t_post.json|" -e "s|SCENE_TCTRL|$WORK/t_ctrl.json|" -e "s|SCENE_T1|$WORK/t1.json|" -e "s|SCENE_T2|$WORK/t2.json|" -e "s|SCENE_T3|$WORK/t3.json|" -e "s|SCENE_T4|$WORK/t4.json|" "$WORK/t.script" 2>/dev/null || sed -i -e "s|SCENE_TPLAYPRE|$WORK/t_playpre.json|" -e "s|SCENE_TPOST|$WORK/t_post.json|" -e "s|SCENE_TCTRL|$WORK/t_ctrl.json|" -e "s|SCENE_T1|$WORK/t1.json|" -e "s|SCENE_T2|$WORK/t2.json|" -e "s|SCENE_T3|$WORK/t3.json|" -e "s|SCENE_T4|$WORK/t4.json|" "$WORK/t.script"
sed -i '' "s|SCENE_TCTRL|$WORK/t_ctrl.json|" "$WORK/tctrl.script" 2>/dev/null || sed -i "s|SCENE_TCTRL|$WORK/t_ctrl.json|" "$WORK/tctrl.script"
mkdir -p "$WORK/runT" "$WORK/runTctrl"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/t.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runT" "$APP" > "$WORK/t.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/tctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runTctrl" "$APP" > "$WORK/tctrl.out" 2>&1
# Authoring refusal forms (fail-closed, doc untouched - proven by the
# T4 == TPLAYPRE cmp below: none of these refusals left a trace).
grep -q "^\[se\] refused line=[0-9]* op=animadd rc=1" "$WORK/t.out" || { echo "FAIL: scenario T unknown-node animadd refusal missing"; exit 1; }
# Cursor + key-insertion-at-cursor markers (element-wise, hand-computed).
grep -q "^\[se\] anim seek t=0.5 from=0$" "$WORK/t.out" || { echo "FAIL: scenario T seek marker missing"; grep "\[se\] anim" "$WORK/t.out"; exit 1; }
grep -q "^\[se\] anim keyat node=Box clip=ride ch=px t=0.5 v=1$" "$WORK/t.out" || { echo "FAIL: scenario T sampled-keyat marker missing (midpoint 0->2 over 1s at t=0.5 = 1)"; exit 1; }
grep -q "^\[se\] anim keyat node=Box clip=ride ch=pz t=0.5 v=7$" "$WORK/t.out" || { echo "FAIL: scenario T first-key-capture marker missing (captures the node's authored pz=7)"; exit 1; }
grep -q "^\[se\] anim clip select node=Box clip=walk from=$" "$WORK/t.out" || { echo "FAIL: scenario T clip-select marker missing"; exit 1; }
grep -q "^\[se\] anim keyat node=Box clip=walk ch=py t=1 v=3$" "$WORK/t.out" || { echo "FAIL: scenario T walk-midpoint marker missing (5->1 over 2s at t=1 = 3)"; exit 1; }
grep -q "^\[se\] anim clip select node=Box clip=ride from=walk" "$WORK/t.out" || { echo "FAIL: scenario T clip-switch-back marker missing"; exit 1; }
grep -q "^\[se\] anim keyat node=Box clip=ride ch=px t=0 v=0$" "$WORK/t.out" || { echo "FAIL: scenario T duplicate-time keyat marker missing"; exit 1; }
# Refusal forms.
grep -q "^\[se\] refused op=animseek reason=negtime" "$WORK/t.out" || { echo "FAIL: scenario T negative-seek refusal missing"; exit 1; }
grep -q "^\[se\] refused op=animkeyat node=Box clip=ghost reason=noclip" "$WORK/t.out" || { echo "FAIL: scenario T unknown-clip keyat refusal missing"; exit 1; }
grep -q "^\[se\] refused op=animkeyat node=Ghost clip=ride reason=badnode" "$WORK/t.out" || { echo "FAIL: scenario T unknown-node keyat refusal missing"; exit 1; }
grep -q "^\[se\] badline line=[0-9]* text=animkeyat Box ride bogus" "$WORK/t.out" || { echo "FAIL: scenario T bad-channel badline missing"; exit 1; }
grep -q "^\[se\] refused op=animclip node=Box clip=ghost reason=noclip" "$WORK/t.out" || { echo "FAIL: scenario T unowned-clip refusal missing"; exit 1; }
grep -q "^\[se\] refused op=animclip node=Ghost reason=badnode" "$WORK/t.out" || { echo "FAIL: scenario T badnode clip refusal missing"; exit 1; }
# Play lock: ALL THREE timeline opcodes refuse mid-play (uniform freeze).
grep -q "^\[se\] refused op=animkeyat reason=playing" "$WORK/t.out" || { echo "FAIL: scenario T keyat play-lock refusal missing"; exit 1; }
grep -q "^\[se\] refused op=animseek reason=playing" "$WORK/t.out" || { echo "FAIL: scenario T seek play-lock refusal missing"; exit 1; }
grep -q "^\[se\] refused op=animclip reason=playing" "$WORK/t.out" || { echo "FAIL: scenario T clip play-lock refusal missing"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/t.out" || { echo "FAIL: scenario T not green"; tail -5 "$WORK/t.out"; exit 1; }
# Element-wise persistence witnesses (exact JSON field fragments).
grep -q '"t":0.5,"v":1.0' "$WORK/t1.json" || { echo "FAIL: scenario T sampled key not persisted at t=0.5 v=1"; exit 1; }
grep -q '"t":0.5,"v":7.0' "$WORK/t2.json" || { echo "FAIL: scenario T captured key not persisted at t=0.5 v=7"; exit 1; }
grep -q '"t":1.0,"v":3.0' "$WORK/t3.json" || { echo "FAIL: scenario T walk midpoint key not persisted at t=1 v=3"; exit 1; }
grep -q '"pz":7' "$WORK/t4.json" || { echo "FAIL: scenario T setfield pz not persisted"; exit 1; }
# Duplicate-time policy (mirrors R124's animkey: the track GROWS and the new
# key lands BEFORE the existing one): the t=0 key count goes 1 -> 2 between
# the first save and the duplicate-time insert. (The f32 JSON form carries
# the ".0" tail - the scenario-A '"value":9.0' pin - so the fragment matches
# the serialized zero-key form; VERIFIED empirically against the first run's
# t1.json before staging.)
N_T1=$(grep -o '"t":0.0,"v":0.0' "$WORK/t1.json" | wc -l | tr -d ' ')
N_T4=$(grep -o '"t":0.0,"v":0.0' "$WORK/t4.json" | wc -l | tr -d ' ')
[ "$N_T1" = "1" ] || { echo "FAIL: scenario T expected 1 t=0 key in t1.json, got $N_T1"; exit 1; }
[ "$N_T4" = "2" ] || { echo "FAIL: scenario T duplicate-time insert did not grow the t=0 key count (got $N_T4, expected 2)"; exit 1; }
# No-trace proof: the six refusals left the document byte-identical.
cmp "$WORK/t4.json" "$WORK/t_playpre.json" || { echo "FAIL: timeline refusals left a trace in the saved document"; exit 1; }
# NEUTRALITY (load-bearing): post-play doc == pre-play save, byte-exact;
# and == the control run that never played.
cmp "$WORK/t_playpre.json" "$WORK/t_post.json" || { echo "FAIL: timeline play mutated the session document (PRE != POST)"; exit 1; }
cmp "$WORK/t_post.json" "$WORK/t_ctrl.json" || { echo "FAIL: post-play doc != never-played control run"; exit 1; }
# Determinism: full rerun; saved JSON + BMP byte-identical.
cp "$WORK/t_post.json" "$WORK/t_post_run1.json"
mkdir -p "$WORK/runT2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/t.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runT2" "$APP" > "$WORK/t2.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/t2.out" || { echo "FAIL: scenario T determinism rerun not green"; exit 1; }
cmp "$WORK/t_post_run1.json" "$WORK/t_post.json" || { echo "FAIL: scenario T saved JSON not deterministic across runs"; exit 1; }
cmp "$WORK/runT/scene_editor.bmp" "$WORK/runT2/scene_editor.bmp" || { echo "FAIL: scenario T BMP not deterministic across runs"; exit 1; }
echo "scenario T green (seek/keyat-at-cursor/capture/clip-select, duplicate-time policy, 8 refusal forms, neutrality cmp x2, determinism)"

# ---------------------------------------------------------------
# Scenario T-pixels: the timeline panel's direct pixel probe (the
# honest visual-gap substitute - cua cannot screenshot the live
# window here, so the probe reads the headless BMP witness, the SAME
# framebuffer the window uploads). tp-a/tp-b run the SAME authored
# scene with the cursor at DIFFERENT times: the bright-white playhead
# (250,250,250) must sit in the LEFT half of the track band for the
# early cursor and the RIGHT half for the late one (the time -> x
# mapping really paints), and the two band regions must DIFFER.
# tp-c (no clips) must show ZERO marker and ZERO playhead pixels.
# tp-d inserts a key AT the cursor: the WARN marker count (220,120,60
# -> BGR 60,120,220) grows by exactly one 4x4 marker (16 px).
# Determinism: tp-a rerun byte-identical.
# ---------------------------------------------------------------
cat > "$WORK/tp_a.script" <<EOF
new
add Box _ 0 0 0
select 0
animadd Box ride 1 0
animkey Box ride px 0 0
animkey Box ride px 1 2
animseek 0.25
EOF
cat > "$WORK/tp_b.script" <<EOF
new
add Box _ 0 0 0
select 0
animadd Box ride 1 0
animkey Box ride px 0 0
animkey Box ride px 1 2
animseek 0.75
EOF
cat > "$WORK/tp_c.script" <<EOF
new
add Box _ 0 0 0
select 0
EOF
cat > "$WORK/tp_d.script" <<EOF
new
add Box _ 0 0 0
select 0
animadd Box ride 1 0
animkey Box ride px 0 0
animkey Box ride px 1 2
animseek 0.5
animkeyat Box ride px
EOF
mkdir -p "$WORK/runTPa" "$WORK/runTPb" "$WORK/runTPc" "$WORK/runTPd"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/tp_a.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runTPa" "$APP" > "$WORK/tpa.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/tp_b.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runTPb" "$APP" > "$WORK/tpb.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/tp_c.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runTPc" "$APP" > "$WORK/tpc.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/tp_d.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runTPd" "$APP" > "$WORK/tpd.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/tpa.out" || { echo "FAIL: scenario T-pixels tp-a not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/tpb.out" || { echo "FAIL: scenario T-pixels tp-b not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/tpc.out" || { echo "FAIL: scenario T-pixels tp-c not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/tpd.out" || { echo "FAIL: scenario T-pixels tp-d not green"; exit 1; }
grep -q "^\[se\] anim keyat node=Box clip=ride ch=px t=0.5 v=1" "$WORK/tpd.out" || { echo "FAIL: scenario T-pixels tp-d keyat marker missing"; exit 1; }
# Probe failures must surface the friendly message, not an abrupt set -e
# abort (the scenario-D capture pattern).
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def count_warn(path):
    """Count key-marker pixels (BGR 60,120,220 = RGB 220,120,60) inside the
    timeline track band (x 670..950, y 394..552) of a 24-bit bottom-up BMP."""
    data, off, w, h, row = read_bmp(path)
    n = 0
    for y in range(394, 553):
        base = off + (h - 1 - y) * row
        for x in range(670, 951):
            i = base + x * 3
            if data[i] == 60 and data[i + 1] == 120 and data[i + 2] == 220:
                n += 1
    return n
def count_cursor_halves(path):
    """Count playhead pixels (RGB 250,250,250) in the track band, split into
    the LEFT half (x 674..809) and RIGHT half (x 810..946) of the time axis."""
    data, off, w, h, row = read_bmp(path)
    left = 0
    right = 0
    for y in range(394, 553):
        base = off + (h - 1 - y) * row
        for x in range(674, 947):
            i = base + x * 3
            if data[i] == 250 and data[i + 1] == 250 and data[i + 2] == 250:
                if x < 810:
                    left += 1
                else:
                    right += 1
    return left, right
def band_bytes(path):
    """Raw BGR bytes of the track band (x 670..950, y 394..552)."""
    data, off, w, h, row = read_bmp(path)
    out = bytearray()
    for y in range(394, 553):
        base = off + (h - 1 - y) * row
        out += data[base + 670*3 : base + 951*3]
    return bytes(out)
a_path = work + "/runTPa/scene_editor.bmp"
b_path = work + "/runTPb/scene_editor.bmp"
c_path = work + "/runTPc/scene_editor.bmp"
d_path = work + "/runTPd/scene_editor.bmp"
wa = count_warn(a_path)
wb = count_warn(b_path)
wc = count_warn(c_path)
wd = count_warn(d_path)
la, ra = count_cursor_halves(a_path)
lb, rb = count_cursor_halves(b_path)
lc, rc = count_cursor_halves(c_path)
print("timeline warn px: a=%d b=%d c=%d d=%d" % (wa, wb, wc, wd))
print("timeline cursor px: a=(L%d,R%d) b=(L%d,R%d) c=(L%d,R%d)" % (la, ra, lb, rb, lc, rc))
assert wa >= 32, "tp-a shows fewer than 2 key markers (>=32 px expected for two 4x4 markers)"
assert wb >= 32, "tp-b shows fewer than 2 key markers"
assert wc == 0, "tp-c (no clips) shows marker pixels (panel leaked?)"
assert wd == wa + 16, "tp-d inserted key did not add exactly one 4x4 marker (a=%d d=%d)" % (wa, wd)
assert la >= 16 and ra == 0, "tp-a playhead not in the LEFT half (early cursor; L=%d R=%d)" % (la, ra)
assert lb == 0 and rb >= 16, "tp-b playhead not in the RIGHT half (late cursor; L=%d R=%d)" % (lb, rb)
assert lc == 0 and rc == 0, "tp-c (no clips) shows playhead pixels"
assert band_bytes(a_path) != band_bytes(b_path), "tp-a and tp-b bands identical (cursor mapping inert?)"
PYEOF
TP_RC=$?
set -e
[ "$TP_RC" = "0" ] || { echo "FAIL: scenario T-pixels timeline probe"; exit 1; }
# Determinism: tp-a rerun byte-identical.
mkdir -p "$WORK/runTPa2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/tp_a.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runTPa2" "$APP" > "$WORK/tpa2.out" 2>&1
cmp "$WORK/runTPa/scene_editor.bmp" "$WORK/runTPa2/scene_editor.bmp" || { echo "FAIL: scenario T-pixels BMP not deterministic across runs"; exit 1; }
echo "scenario T-pixels green (markers painted, playhead moves with cursor time, insert adds a marker, control clean, deterministic)"

# ---------------------------------------------------------------
# Scenario U: rotation channels with slerp (Arc D deepening part
# 6) - the quaternion authoring + play loop, headlessly. U drives the
# FULL cycle through the same se_run_cmd dispatch: the "rot" grammar
# arity parses (9 tokens) while malformed forms fail closed at PARSE
# (8/10-token arities, component channel words, animkeyat extra token)
# and semantic refusals fail closed at the OP (negative time, unknown
# clip/node - rc=1, doc untouched proven by the PRE==POST cmp); PLAY
# samples the rotation clip into the INSTANCE's local BASIS (frame-0
# identity witness qw=100000, tick-16 hand-computed slerp witness
# qw=98078 qy=19509 at t~=0.25 - element-wise hundred-thousandths,
# read back through se_basis_to_quat, never folded); the edit lock
# refuses mid-play rotation authoring (reason=playing); the timeline
# rot composite inserts the SAMPLED slerp value on an existing track
# and CAPTURES the authored orientation on a track-less one; undo/redo
# is byte-exact over the rotation keys (undo x2 lands on the
# post-animadd state witnessed by the rot-track count; redo x2
# reproduces the pre-undo document BYTE-FOR-BYTE). NEUTRALITY
# (load-bearing, extends scenario R): PRE == POST byte-exact AND
# POST == a control run that never plays. Determinism: full rerun,
# JSON + BMP byte-identical.
# ---------------------------------------------------------------
cat > "$WORK/u.script" <<EOF
new
add Root _ 0 0 0
add Door Root 0 0 0
add Static Root 0 0 0
animkey Door spin rot 0 0 0 0
animkey Door spin rot 0 0 0 0 0 0
animkey Door spin qx 0 0
animkeyat Door spin rot 1
animadd Ghost x 1 0
animadd Door spin 1 0
animkey Door spin rot -1 0 0 0 1
animkey Door ghost rot 0 0 0 0 1
animkey Door spin rot 0 0 0 0 1
animkey Door spin rot 1 0 0.70710678 0 0.70710678
save $WORK/u_pre.json
play
animkey Door spin rot 0.5 0 0 0 1
playstep 15
stop
save $WORK/u_post.json
select 1
animadd Door sway 2 0
animseek 0.5
animkeyat Door sway rot
animclip Door spin
animseek 0.25
animkeyat Door spin rot
save $WORK/u_ins.json
undo
undo
save $WORK/u_undo.json
redo
redo
save $WORK/u_redo.json
EOF
# Control run: the SAME authored scene up to the play point, no play
# commands at all - the neutrality comparison target (post-play doc vs
# never-played control).
cat > "$WORK/uctrl.script" <<EOF
new
add Root _ 0 0 0
add Door Root 0 0 0
add Static Root 0 0 0
animadd Door spin 1 0
animkey Door spin rot 0 0 0 0 1
animkey Door spin rot 1 0 0.70710678 0 0.70710678
save $WORK/u_ctrl.json
EOF
mkdir -p "$WORK/runU" "$WORK/runUctrl"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/u.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runU" "$APP" > "$WORK/u.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/uctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runUctrl" "$APP" > "$WORK/uctrl.out" 2>&1
# Parse-time refusal forms (fail-closed at PARSE: badline, doc untouched).
grep -q "^\[se\] badline line=4 text=animkey Door spin rot 0 0 0 0$" "$WORK/u.out" || { echo "FAIL: scenario U 8-token rot badline missing"; exit 1; }
grep -q "^\[se\] badline line=5 text=animkey Door spin rot 0 0 0 0 0 0$" "$WORK/u.out" || { echo "FAIL: scenario U 10-token rot badline missing"; exit 1; }
grep -q "^\[se\] badline line=6 text=animkey Door spin qx 0 0$" "$WORK/u.out" || { echo "FAIL: scenario U component-channel badline missing"; exit 1; }
grep -q "^\[se\] badline line=7 text=animkeyat Door spin rot 1$" "$WORK/u.out" || { echo "FAIL: scenario U animkeyat-extra badline missing"; exit 1; }
# Op-level refusal forms (rc=1; the PRE==POST cmp below proves no trace).
grep -q "^\[se\] refused line=8 op=animadd rc=1$" "$WORK/u.out" || { echo "FAIL: scenario U unknown-node animadd refusal missing"; exit 1; }
grep -q "^\[se\] refused line=10 op=animkey rc=1$" "$WORK/u.out" || { echo "FAIL: scenario U negative-time rot refusal missing"; exit 1; }
grep -q "^\[se\] refused line=11 op=animkey rc=1$" "$WORK/u.out" || { echo "FAIL: scenario U unknown-clip rot refusal missing"; exit 1; }
# Play-side rotation witnesses (element-wise hundred-thousandths, hand-
# computed: frame 0 = identity exact; tick 16 samples t~=0.25 -> slerp
# (identity, 90deg-Y, 0.25) = 22.5deg about Y = (0, 0.19509032, 0,
# 0.98078528) -> qw=98078 qy=19509 truncated).
grep -q "^\[se\] anim clip=spin node=1 px=0 py=0 pz=0 qw=100000 qx=0 qy=0 qz=0$" "$WORK/u.out" || { echo "FAIL: scenario U frame-0 rot witness missing"; grep "\[se\] anim" "$WORK/u.out"; exit 1; }
grep -q "^\[se\] anim clip=spin node=1 px=0 py=0 pz=0 qw=98078 qx=0 qy=19509 qz=0$" "$WORK/u.out" || { echo "FAIL: scenario U tick-16 slerp witness missing"; grep "\[se\] anim" "$WORK/u.out"; exit 1; }
# Edit lock: mid-play rotation authoring refuses (reason=playing).
grep -q "^\[se\] refused op=animkey reason=playing" "$WORK/u.out" || { echo "FAIL: scenario U rot edit-lock refusal missing"; exit 1; }
# Timeline rot composite: capture (track-less clip -> authored identity) and
# sampled slerp value (existing track at t=0.25).
grep -q "^\[se\] anim keyat node=Door clip=sway ch=rot t=0.5 q=1 0 0 0$" "$WORK/u.out" || { echo "FAIL: scenario U capture-fallback marker missing"; grep "keyat" "$WORK/u.out"; exit 1; }
grep -q "^\[se\] anim keyat node=Door clip=spin ch=rot t=0.25 q=0.980785 0 0.19509 0$" "$WORK/u.out" || { echo "FAIL: scenario U sampled-slerp marker missing"; grep "keyat" "$WORK/u.out"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/u.out" || { echo "FAIL: scenario U not green"; tail -5 "$WORK/u.out"; exit 1; }
# Element-wise persistence witnesses (exact JSON fragments; the qkeys lane
# shape was probed empirically before staging).
grep -q '"channel":"rot","keys":\[\],"qkeys":\[{"t":0.0,"x":0.0,"y":0.0,"z":0.0,"w":1.0}' "$WORK/u_pre.json" || { echo "FAIL: scenario U rot track shape not persisted"; exit 1; }
grep -q '"y":0.70710677' "$WORK/u_pre.json" || { echo "FAIL: scenario U quarter-turn key component not persisted"; exit 1; }
# Undo/redo fidelity over rotation keys: undo x2 removes BOTH inserted keys
# (the rot-track count drops 2 -> 1: only the authored spin track remains);
# redo x2 reproduces the pre-undo document BYTE-FOR-BYTE.
N_ROT_INS=$(grep -o '"channel":"rot"' "$WORK/u_ins.json" | wc -l | tr -d ' ')
N_ROT_UNDO=$(grep -o '"channel":"rot"' "$WORK/u_undo.json" | wc -l | tr -d ' ')
[ "$N_ROT_INS" = "2" ] || { echo "FAIL: scenario U expected 2 rot tracks in u_ins.json, got $N_ROT_INS"; exit 1; }
[ "$N_ROT_UNDO" = "1" ] || { echo "FAIL: scenario U undo x2 did not drop both inserted keys (got $N_ROT_UNDO, expected 1)"; exit 1; }
cmp "$WORK/u_redo.json" "$WORK/u_ins.json" || { echo "FAIL: redo x2 did not reproduce the pre-undo document byte-for-byte"; exit 1; }
# NEUTRALITY (load-bearing): post-play doc == pre-play save, byte-exact;
# and == the control run that never played. The mid-play refused animkey
# left NO trace (it would have changed the doc).
cmp "$WORK/u_pre.json" "$WORK/u_post.json" || { echo "FAIL: rotated play mutated the session document (PRE != POST)"; exit 1; }
cmp "$WORK/u_post.json" "$WORK/u_ctrl.json" || { echo "FAIL: post-rotated-play doc != never-played control run"; exit 1; }
# Determinism: full rerun; saved JSON + BMP byte-identical.
cp "$WORK/u_redo.json" "$WORK/u_redo_run1.json"
mkdir -p "$WORK/runU2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/u.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runU2" "$APP" > "$WORK/u2.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/u2.out" || { echo "FAIL: scenario U determinism rerun not green"; exit 1; }
cmp "$WORK/u_redo_run1.json" "$WORK/u_redo.json" || { echo "FAIL: scenario U saved JSON not deterministic across runs"; exit 1; }
cmp "$WORK/runU/scene_editor.bmp" "$WORK/runU2/scene_editor.bmp" || { echo "FAIL: scenario U BMP not deterministic across runs"; exit 1; }
echo "scenario U green (rot grammar arity + refusals, slerp play witnesses, capture/sampled inserts, undo/redo byte-exact, neutrality cmp x2, determinism)"

# ---------------------------------------------------------------
# Scenario U-pixels: the rotation MOTION witness (the honest visual-
# gap substitute - cua cannot screenshot the live window here, so the
# probe reads the headless BMP witness, the SAME framebuffer the window
# uploads). A glTF-imported mesh node (Side, mesh-bound) carries a rot
# clip identity -> 90deg-Y over 1s. up-a plays to tick 16 (t~=0.25 ->
# 22.5deg about Y), up-b plays frame 0 only (t=0, identity), up-c is the
# NO-ANIMATION control at the SAME tick count. The pane-region pixels
# must DIFFER between up-a and up-b (the geometry ORIENTS differently -
# the sampled slerp reached me_frame's per-frame plan compilation) and
# between up-a and up-c (animation changed the render). Non-bg pixel
# counts prove the mesh really rasterizes in the play pane. The
# element-wise quaternion witnesses pin the sampled orientations
# (frame-0 identity; tick-16 22.5deg). Determinism: up-a rerun
# byte-identical.
# ---------------------------------------------------------------
GLB_ROT="experiments/gltf-demo/assets/hierarchy.glb"
test -s "$GLB_ROT" || { echo "FAIL: $GLB_ROT missing"; exit 1; }
cat > "$WORK/up_a.script" <<EOF
new
importglb $PWD/$GLB_ROT
animadd Side spin 1 0
animkey Side spin rot 0 0 0 0 1
animkey Side spin rot 1 0 0.70710678 0 0.70710678
play
playstep 15
EOF
cat > "$WORK/up_b.script" <<EOF
new
importglb $PWD/$GLB_ROT
animadd Side spin 1 0
animkey Side spin rot 0 0 0 0 1
animkey Side spin rot 1 0 0.70710678 0 0.70710678
play
EOF
cat > "$WORK/up_c.script" <<EOF
new
importglb $PWD/$GLB_ROT
play
playstep 15
EOF
mkdir -p "$WORK/runUPa" "$WORK/runUPb" "$WORK/runUPc"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/up_a.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runUPa" "$APP" > "$WORK/upa.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/up_b.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runUPb" "$APP" > "$WORK/upb.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/up_c.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runUPc" "$APP" > "$WORK/upc.out" 2>&1
grep -q "^\[se\] anim clip=spin node=1 px=0 py=0 pz=3000 qw=100000 qx=0 qy=0 qz=0$" "$WORK/upa.out" || { echo "FAIL: scenario U-pixels frame-0 witness missing (pz=3000 proves untouched channels)"; grep "\[se\] anim" "$WORK/upa.out"; exit 1; }
grep -q "^\[se\] anim clip=spin node=1 px=0 py=0 pz=3000 qw=98078 qx=0 qy=19509 qz=0$" "$WORK/upa.out" || { echo "FAIL: scenario U-pixels tick-16 witness missing"; grep "\[se\] anim" "$WORK/upa.out"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/upa.out" || { echo "FAIL: scenario U-pixels up-a not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/upb.out" || { echo "FAIL: scenario U-pixels up-b not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/upc.out" || { echo "FAIL: scenario U-pixels up-c not green"; exit 1; }
# Probe failures must surface the friendly message, not an abrupt set -e
# abort (the scenario-D capture pattern).
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def pane_bytes(path):
    """Extract the preview-pane region (x 644..951, y 28..315) as raw BGR
    bytes - the region ABOVE the PLAYING label row, so the comparison sees
    rasterized content only (never the tick-count label text)."""
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    out = bytearray()
    for y in range(28, 316):
        base = off + (h - 1 - y) * row
        out += data[base + 644*3 : base + 952*3]
    return bytes(out)
def count_nonbg(path):
    """Count pixels inside the pane differing from the pane bg color
    (RGB 12,13,18 -> BGR 18,13,12 in the 24-bit BMP)."""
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
            if not (data[i] == 18 and data[i + 1] == 13 and data[i + 2] == 12):
                n += 1
    return n
a_path = work + "/runUPa/scene_editor.bmp"
b_path = work + "/runUPb/scene_editor.bmp"
c_path = work + "/runUPc/scene_editor.bmp"
na = count_nonbg(a_path)
nb = count_nonbg(b_path)
nc = count_nonbg(c_path)
print("rotation pane non-bg px: tick16=%d frame0=%d noplay=%d" % (na, nb, nc))
assert na > 500, "tick-16 play pane shows no rasterized mesh content"
assert nb > 500, "frame-0 play pane shows no rasterized mesh content"
assert nc > 500, "no-animation control pane shows no rasterized mesh content"
a = pane_bytes(a_path)
b = pane_bytes(b_path)
c = pane_bytes(c_path)
assert a != b, "tick-16 and frame-0 panes identical (rotation inert? sampling not reaching the draw plan?)"
assert a != c, "rotated pane identical to no-animation control (rotation did not change the render?)"
PYEOF
UP_RC=$?
set -e
[ "$UP_RC" = "0" ] || { echo "FAIL: scenario U-pixels pane probe"; exit 1; }
# Determinism: up-a rerun byte-identical.
mkdir -p "$WORK/runUPa2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/up_a.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runUPa2" "$APP" > "$WORK/upa2.out" 2>&1
cmp "$WORK/runUPa/scene_editor.bmp" "$WORK/runUPa2/scene_editor.bmp" || { echo "FAIL: scenario U-pixels BMP not deterministic across runs"; exit 1; }
echo "scenario U-pixels green (mesh orients differently across sample times, differs from control, quaternion witnesses, deterministic)"

# ---------------------------------------------------------------
# Scenario V: per-key easing (Arc D deepening part 7) - the authored
# clip stops looking robotic. V drives the FULL cycle through the same
# se_run_cmd dispatch: five position clips over the SAME 0 -> 2 range,
# one per ease mode (explicit "linear" word included - it must NORMALIZE
# to the declared default and stay byte-neutral in the saved doc), plus
# one eased-slerp rotation clip; PLAY samples them all at tick 15, where
# t = 15*TICK_DT is EXACTLY 0.25 in f32 (measured), so every witness is
# the hand-computed dyadic value: LINEAR px=500, STEP px=0 (hold-left),
# EASE_IN px=125 (2*0.0625), EASE_OUT px=875 (2*0.4375), EASE_IN_OUT
# px=312 (truncated 312.5 = 2*0.15625), and the eased slerp at
# u'=smoothstep(0.25)=0.15625 -> 14.0625deg about Y. Fail-closed parse
# gates: unknown ease word and arity overflow are badline. NEUTRALITY
# (load-bearing, extends R/T/U): PRE == POST byte-exact AND POST == a
# control run that never plays. Determinism: full rerun, JSON + anim
# markers + BMP byte-identical.
# ---------------------------------------------------------------
cat > "$WORK/v.script" <<EOF
new
add Root _ 0 0 0
add Lin Root 0 0 0
add Ein Root 0 0 0
add Est Root 0 0 0
add Eou Root 0 0 0
add Eio Root 0 0 0
add Rot Root 0 0 0
animkey Lin c px 0 0 bogus
animkey Lin c px 0 0 easein extra
animadd Lin c 1 0
animkey Lin c px 0 0 linear
animkey Lin c px 1 2
animadd Ein c 1 0
animkey Ein c px 0 0 easein
animkey Ein c px 1 2
animadd Est c 1 0
animkey Est c px 0 0 step
animkey Est c px 1 2
animadd Eou c 1 0
animkey Eou c px 0 0 easeout
animkey Eou c px 1 2
animadd Eio c 1 0
animkey Eio c px 0 0 easeinout
animkey Eio c px 1 2
animadd Rot c 1 0
animkey Rot c rot 0 0 0 0 1 easeinout
animkey Rot c rot 1 0 0.70710678 0 0.70710678
save $WORK/v_pre.json
play
playstep 15
stop
save $WORK/v_post.json
EOF
# Control run: the SAME authored scene, no play commands at all - the
# neutrality comparison target (post-play doc vs never-played control).
cat > "$WORK/vctrl.script" <<EOF
new
add Root _ 0 0 0
add Lin Root 0 0 0
add Ein Root 0 0 0
add Est Root 0 0 0
add Eou Root 0 0 0
add Eio Root 0 0 0
add Rot Root 0 0 0
animadd Lin c 1 0
animkey Lin c px 0 0 linear
animkey Lin c px 1 2
animadd Ein c 1 0
animkey Ein c px 0 0 easein
animkey Ein c px 1 2
animadd Est c 1 0
animkey Est c px 0 0 step
animkey Est c px 1 2
animadd Eou c 1 0
animkey Eou c px 0 0 easeout
animkey Eou c px 1 2
animadd Eio c 1 0
animkey Eio c px 0 0 easeinout
animkey Eio c px 1 2
animadd Rot c 1 0
animkey Rot c rot 0 0 0 0 1 easeinout
animkey Rot c rot 1 0 0.70710678 0 0.70710678
save $WORK/v_ctrl.json
EOF
mkdir -p "$WORK/runV" "$WORK/runVctrl"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/v.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runV" "$APP" > "$WORK/v.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/vctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runVctrl" "$APP" > "$WORK/vctrl.out" 2>&1
# Fail-closed parse gates (badline at PARSE: doc untouched - proven by the
# PRE==POST cmp below).
grep -q "^\[se\] badline line=[0-9]* text=animkey Lin c px 0 0 bogus" "$WORK/v.out" || { echo "FAIL: scenario V unknown-ease-word badline missing"; exit 1; }
grep -q "^\[se\] badline line=[0-9]* text=animkey Lin c px 0 0 easein extra" "$WORK/v.out" || { echo "FAIL: scenario V ease-arity-overflow badline missing"; exit 1; }
# Frame-0 witnesses (t=0: easing identity - every clip at its authored start).
grep -q "^\[se\] anim clip=c node=1 px=0 py=0 pz=0" "$WORK/v.out" || { echo "FAIL: scenario V frame-0 lin witness missing"; grep "\[se\] anim" "$WORK/v.out"; exit 1; }
grep -q "clip=c node=6 px=0 py=0 pz=0 qw=100000 qx=0 qy=0 qz=0" "$WORK/v.out" || { echo "FAIL: scenario V frame-0 rot identity witness missing"; grep "\[se\] anim" "$WORK/v.out"; exit 1; }
# Tick-15 witnesses (t=0.25 EXACT: hand-computed dyadic pins, element-wise
# milli-units; the eased slerp at u'=0.15625 -> 14.0625deg about Y).
grep -q "^\[se\] anim clip=c node=1 px=500 py=0 pz=0" "$WORK/v.out" || { echo "FAIL: scenario V LINEAR witness missing (px=500)"; grep "\[se\] anim" "$WORK/v.out"; exit 1; }
grep -q "clip=c node=2 px=125 py=0 pz=0" "$WORK/v.out" || { echo "FAIL: scenario V EASE_IN witness missing (px=125 = 2*0.0625)"; grep "\[se\] anim" "$WORK/v.out"; exit 1; }
grep -q "clip=c node=3 px=0 py=0 pz=0" "$WORK/v.out" || { echo "FAIL: scenario V STEP witness missing (px=0 hold-left)"; grep "\[se\] anim" "$WORK/v.out"; exit 1; }
grep -q "clip=c node=4 px=875 py=0 pz=0" "$WORK/v.out" || { echo "FAIL: scenario V EASE_OUT witness missing (px=875 = 2*0.4375)"; grep "\[se\] anim" "$WORK/v.out"; exit 1; }
grep -q "clip=c node=5 px=312 py=0 pz=0" "$WORK/v.out" || { echo "FAIL: scenario V EASE_IN_OUT witness missing (px=312 truncated from 312.5 = 2*0.15625)"; grep "\[se\] anim" "$WORK/v.out"; exit 1; }
grep -q "clip=c node=6 px=0 py=0 pz=0 qw=99247 qx=0 qy=12241 qz=0" "$WORK/v.out" || { echo "FAIL: scenario V eased-slerp witness missing (14.0625deg about Y)"; grep "\[se\] anim" "$WORK/v.out"; exit 1; }
grep -q "^\[se\] stopped ticks=16$" "$WORK/v.out" || { echo "FAIL: scenario V stop marker missing"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/v.out" || { echo "FAIL: scenario V not green"; tail -5 "$WORK/v.out"; exit 1; }
# Explicit-"linear" normalization is BYTE-NEUTRAL in the saved document: the
# Lin t=0 key encodes WITHOUT an ease field (the closing-brace fragment
# matches ONLY that key - every other t=0 v=0 key carries an explicit mode),
# while the eased keys DO carry theirs (element-wise fragments).
grep -q '"t":0.0,"v":0.0}' "$WORK/v_pre.json" || { echo "FAIL: scenario V explicit-linear key not byte-neutral (missing bare t=0 key form)"; exit 1; }
grep -q '"t":0.0,"v":0.0,"ease":2' "$WORK/v_pre.json" || { echo "FAIL: scenario V easein key field not persisted"; exit 1; }
grep -q '"t":0.0,"v":0.0,"ease":1' "$WORK/v_pre.json" || { echo "FAIL: scenario V step key field not persisted"; exit 1; }
grep -q '"t":0.0,"v":0.0,"ease":3' "$WORK/v_pre.json" || { echo "FAIL: scenario V easeout key field not persisted"; exit 1; }
grep -q '"t":0.0,"v":0.0,"ease":4' "$WORK/v_pre.json" || { echo "FAIL: scenario V easeinout key field not persisted"; exit 1; }
grep -q '"w":1.0,"ease":4' "$WORK/v_pre.json" || { echo "FAIL: scenario V eased rot qkey field not persisted"; exit 1; }
# NEUTRALITY (load-bearing): post-play doc == pre-play save, byte-exact;
# and == the control run that never played. The two badline forms left NO
# trace (they would have changed the doc).
cmp "$WORK/v_pre.json" "$WORK/v_post.json" || { echo "FAIL: eased play mutated the session document (PRE != POST)"; exit 1; }
cmp "$WORK/v_post.json" "$WORK/v_ctrl.json" || { echo "FAIL: post-eased-play doc != never-played control run"; exit 1; }
# Determinism: full rerun; saved JSON + anim markers + BMP byte-identical.
cp "$WORK/v_post.json" "$WORK/v_post_run1.json"
mkdir -p "$WORK/runV2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/v.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runV2" "$APP" > "$WORK/v2.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/v2.out" || { echo "FAIL: scenario V determinism rerun not green"; exit 1; }
cmp "$WORK/v_post_run1.json" "$WORK/v_post.json" || { echo "FAIL: scenario V saved JSON not deterministic across runs"; exit 1; }
grep "\[se\] anim" "$WORK/v.out" > "$WORK/v_anim1.txt"
grep "\[se\] anim" "$WORK/v2.out" > "$WORK/v_anim2.txt"
cmp "$WORK/v_anim1.txt" "$WORK/v_anim2.txt" || { echo "FAIL: scenario V anim markers not deterministic across runs"; exit 1; }
cmp "$WORK/runV/scene_editor.bmp" "$WORK/runV2/scene_editor.bmp" || { echo "FAIL: scenario V BMP not deterministic across runs"; exit 1; }
# Timeline DISPLAY leg (the ease-pip witness, the T-pixels precedent): the
# timeline pane paints a 2x2 green pip (RGB 90,210,130 -> BGR 130,210,90)
# over every NON-LINEAR key marker. v-tl-a authors ONE easein key (t=0) plus
# a linear key (t=1): exactly ONE pip (4 px) in the track band. v-tl-b is
# the all-linear control: ZERO pip pixels (and the WARN marker squares still
# paint - the pre-ease marker body is untouched). Determinism: v-tl-a rerun.
cat > "$WORK/vtl_a.script" <<EOF
new
add Box _ 0 0 0
select 0
animadd Box ride 1 0
animkey Box ride px 0 0 easein
animkey Box ride px 1 2
EOF
cat > "$WORK/vtl_b.script" <<EOF
new
add Box _ 0 0 0
select 0
animadd Box ride 1 0
animkey Box ride px 0 0
animkey Box ride px 1 2
EOF
mkdir -p "$WORK/runVTLA" "$WORK/runVTLB"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/vtl_a.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runVTLA" "$APP" > "$WORK/vtla.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/vtl_b.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runVTLB" "$APP" > "$WORK/vtlb.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/vtla.out" || { echo "FAIL: scenario V timeline leg vtla not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/vtlb.out" || { echo "FAIL: scenario V timeline leg vtlb not green"; exit 1; }
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def count_pips(path):
    """Count ease-pip pixels (BGR 130,210,90 = RGB 90,210,130) inside the
    timeline track band (x 670..950, y 394..552)."""
    data, off, w, h, row = read_bmp(path)
    n = 0
    for y in range(394, 553):
        base = off + (h - 1 - y) * row
        for x in range(670, 951):
            i = base + x * 3
            if data[i] == 130 and data[i + 1] == 210 and data[i + 2] == 90:
                n += 1
    return n
def count_warn(path):
    """Count key-marker pixels (BGR 60,120,220 = RGB 220,120,60) in the band
    - the pre-ease marker body must survive unchanged."""
    data, off, w, h, row = read_bmp(path)
    n = 0
    for y in range(394, 553):
        base = off + (h - 1 - y) * row
        for x in range(670, 951):
            i = base + x * 3
            if data[i] == 60 and data[i + 1] == 120 and data[i + 2] == 220:
                n += 1
    return n
a_path = work + "/runVTLA/scene_editor.bmp"
b_path = work + "/runVTLB/scene_editor.bmp"
pa = count_pips(a_path)
pb = count_pips(b_path)
wa = count_warn(a_path)
wb = count_warn(b_path)
print("timeline pips: eased=%d linear=%d" % (pa, pb))
print("timeline warn px: eased=%d linear=%d" % (wa, wb))
assert pa == 4, "expected exactly one 2x2 ease pip for the single eased key (got %d)" % pa
assert pb == 0, "all-linear control shows pip pixels (leak?)" % pb
assert wa >= 32, "eased run lost key marker bodies (>=32 px expected for two 4x4 markers)"
assert wa == wb, "marker body footprint differs between eased and linear runs (%d vs %d)" % (wa, wb)
PYEOF
VTL_RC=$?
set -e
[ "$VTL_RC" = "0" ] || { echo "FAIL: scenario V timeline pip probe"; exit 1; }
mkdir -p "$WORK/runVTLA2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/vtl_a.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runVTLA2" "$APP" > "$WORK/vtla2.out" 2>&1
cmp "$WORK/runVTLA/scene_editor.bmp" "$WORK/runVTLA2/scene_editor.bmp" || { echo "FAIL: scenario V timeline leg BMP not deterministic across runs"; exit 1; }
echo "scenario V green (five ease modes + eased slerp at t=0.25 exact, linear-normalization byte-neutral, badline gates, neutrality cmp x2, determinism)"

# ---------------------------------------------------------------
# Scenario V-pixels: the MOTION-QUALITY pixel witness (the honest
# visual-gap substitute - cua cannot screenshot the live window here, so
# the probe reads the headless BMP witness, the SAME framebuffer the
# window uploads). A glTF-imported mesh node (Side) carries a px clip
# 0 -> 16 over 1s under EASE_IN (vp-a) versus the SAME clip under LINEAR
# (vp-b): at tick 15 (t=0.25 exact) the eased mesh sits at px=1.0 world
# units while the linear one sits at 4.0 - the pane-region pixels must
# DIFFER between the two runs at the SAME tick (the ease function genuinely
# reshapes the rendered motion, not just the numbers), and both must differ
# from the no-animation control (vp-c). Range 0 -> 16 keeps the eased-vs-
# linear delta at 3.0 world units and the eased-vs-control delta at 1.0 -
# the R-pixels-proven-visible scale band (its 1.0-unit delta produced
# different pane bytes; the authored Side px is 0, parsed from the asset
# before staging). Element-wise milli witnesses pin the sampled positions
# (px=1000 vs px=4000; pz=3000 proves untouched channels keep their
# authored values). Determinism: vp-a rerun byte-identical.
# ---------------------------------------------------------------
GLB_EASE="experiments/gltf-demo/assets/hierarchy.glb"
test -s "$GLB_EASE" || { echo "FAIL: $GLB_EASE missing"; exit 1; }
cat > "$WORK/vp_a.script" <<EOF
new
importglb $PWD/$GLB_EASE
animadd Side move 1 0
animkey Side move px 0 0 easein
animkey Side move px 1 16
play
playstep 15
EOF
cat > "$WORK/vp_b.script" <<EOF
new
importglb $PWD/$GLB_EASE
animadd Side move 1 0
animkey Side move px 0 0
animkey Side move px 1 16
play
playstep 15
EOF
cat > "$WORK/vp_c.script" <<EOF
new
importglb $PWD/$GLB_EASE
play
playstep 15
EOF
mkdir -p "$WORK/runVPa" "$WORK/runVPb" "$WORK/runVPc"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/vp_a.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runVPa" "$APP" > "$WORK/vpa.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/vp_b.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runVPb" "$APP" > "$WORK/vpb.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/vp_c.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runVPc" "$APP" > "$WORK/vpc.out" 2>&1
grep -q "^\[se\] anim clip=move node=1 px=1000 py=0 pz=3000" "$WORK/vpa.out" || { echo "FAIL: scenario V-pixels eased witness missing (px=1000 = 16*0.0625; pz=3000 proves untouched channels)"; grep "\[se\] anim" "$WORK/vpa.out"; exit 1; }
grep -q "^\[se\] anim clip=move node=1 px=4000 py=0 pz=3000" "$WORK/vpb.out" || { echo "FAIL: scenario V-pixels linear witness missing (px=4000 = 16*0.25)"; grep "\[se\] anim" "$WORK/vpb.out"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/vpa.out" || { echo "FAIL: scenario V-pixels vp-a not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/vpb.out" || { echo "FAIL: scenario V-pixels vp-b not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/vpc.out" || { echo "FAIL: scenario V-pixels vp-c not green"; exit 1; }
# Probe failures must surface the friendly message, not an abrupt set -e
# abort (the scenario-D capture pattern).
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def pane_bytes(path):
    """Extract the preview-pane region (x 644..951, y 28..315) as raw BGR
    bytes - the region ABOVE the PLAYING label row, so the comparison sees
    rasterized content only (never the tick-count label text)."""
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    out = bytearray()
    for y in range(28, 316):
        base = off + (h - 1 - y) * row
        out += data[base + 644*3 : base + 952*3]
    return bytes(out)
def count_nonbg(path):
    """Count pixels inside the pane differing from the pane bg color
    (RGB 12,13,18 -> BGR 18,13,12 in the 24-bit BMP)."""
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
            if not (data[i] == 18 and data[i + 1] == 13 and data[i + 2] == 12):
                n += 1
    return n
a_path = work + "/runVPa/scene_editor.bmp"
b_path = work + "/runVPb/scene_editor.bmp"
c_path = work + "/runVPc/scene_editor.bmp"
na = count_nonbg(a_path)
nb = count_nonbg(b_path)
nc = count_nonbg(c_path)
print("ease pane non-bg px: easein=%d linear=%d noplay=%d" % (na, nb, nc))
assert na > 500, "ease-in play pane shows no rasterized mesh content"
assert nb > 500, "linear play pane shows no rasterized mesh content"
assert nc > 500, "no-animation control pane shows no rasterized mesh content"
a = pane_bytes(a_path)
b = pane_bytes(b_path)
c = pane_bytes(c_path)
assert a != b, "ease-in and linear panes identical at the SAME tick (easing inert? sampling not reaching the draw plan?)"
assert a != c, "ease-in pane identical to no-animation control (animation did not change the render?)"
PYEOF
VP_RC=$?
set -e
[ "$VP_RC" = "0" ] || { echo "FAIL: scenario V-pixels pane probe"; exit 1; }
# Determinism: vp-a rerun byte-identical.
mkdir -p "$WORK/runVPa2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/vp_a.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runVPa2" "$APP" > "$WORK/vpa2.out" 2>&1
cmp "$WORK/runVPa/scene_editor.bmp" "$WORK/runVPa2/scene_editor.bmp" || { echo "FAIL: scenario V-pixels BMP not deterministic across runs"; exit 1; }
echo "scenario V-pixels green (eased vs linear mesh pixels differ at the same tick, differ from control, milli witnesses, deterministic)"

# ---------------------------------------------------------------
# Scenario W: clip blending / crossfade (Arc D deepening part 8) -
# the editor gap list's top animation item. W drives the FULL authoring
# cycle through the same se_run_cmd dispatch: two clips on one node composed
# by `animblend` over the absolute-time window [0.25, 0.75]; PLAY samples the
# crossfade into the INSTANCE's node tree (element-wise milli-unit anim
# witnesses, hand-computed: frame 0 px=0; t=0.25 px=500 = pure walk via the
# w=0 IDENTITY FAST PATH; t=0.5 px=1500 = the 1.0/2.0 midpoint lerp;
# t=0.75+ px=3000 = pure run via the w=1 fast path; t=1.0 px=4000 = run
# hold-last). Refusal forms pin fail-closed behavior (unknown node / unknown
# clip / self-pair / negative start / zero duration rc=1; exponent start /
# unknown ease word / arity overflow badline at PARSE; the edit lock refuses
# mid-play authoring reason=playing). The blend list PERSISTS (element-wise
# JSON fragment; linear ease emits NO "ease" field - omit_empty
# byte-neutrality). The timeline CUR readout shows the BLENDED value inside
# the window (pixel differential against the no-blend control at the SAME
# cursor time) and the window shades violet across the row band (countable
# fill pixels). Undo/redo byte-exactness for the blend entry. NEUTRALITY
# (load-bearing, two-sided): PRE (saved AFTER the accepted blend, right
# before play) == POST (after the full play cycle incl. the refused mid-play
# authoring) proves PLAY touched nothing; POST == a control run carrying the
# SAME refusal suite but never playing proves the refusals left no trace.
# Determinism: full rerun, JSON + anim markers + BMP byte-identical.
# ---------------------------------------------------------------
cat > "$WORK/w.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Ghost walk run 0.25 0.5
animblend Box ghost run 0.25 0.5
animblend Box walk walk 0.25 0.5
animblend Box walk run -0.5 0.5
animblend Box walk run 0.25 0
animblend Box walk run 1e5 0.5
animblend Box walk run 0.25 0.5 bogusword
animblend Box walk run 0.25
animblendclear Box walk nosuch
animblend Box walk run 0.25 0.5
save $WORK/w_pre.json
select 0
animseek 0.5
play
animblend Box walk run 0.25 0.5
playstep 15
playstep 15
playstep 15
playstep 15
stop
save $WORK/w_post.json
undo
save $WORK/w_undo.json
redo
save $WORK/w_redo.json
EOF
# Control run: the SAME script minus every play-cycle command (the refusal
# suite INCLUDED - POST == CTRL proves the refusals left no trace) and minus
# the undo/redo tail. It carries the same select+seek so the CUR-readout
# pixel differential compares like-for-like states.
cat > "$WORK/wctrl.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Ghost walk run 0.25 0.5
animblend Box ghost run 0.25 0.5
animblend Box walk walk 0.25 0.5
animblend Box walk run -0.5 0.5
animblend Box walk run 0.25 0
animblend Box walk run 1e5 0.5
animblend Box walk run 0.25 0.5 bogusword
animblend Box walk run 0.25
animblendclear Box walk nosuch
animblend Box walk run 0.25 0.5
select 0
animseek 0.5
save $WORK/w_ctrl.json
EOF
# No-blend control: identical clips WITHOUT the descriptor - the CUR readout
# shows the single-clip sample (V:1) instead of the blended value (V:1.5).
cat > "$WORK/wblendless.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
select 0
animseek 0.5
save $WORK/w_blendless.json
EOF
mkdir -p "$WORK/runW" "$WORK/runWctrl" "$WORK/runWblendless"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/w.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runW" "$APP" > "$WORK/w.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/wctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runWctrl" "$APP" > "$WORK/wctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/wblendless.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runWblendless" "$APP" > "$WORK/wblendless.out" 2>&1
# Authoring refusal forms (fail-closed, doc untouched - proven by the
# PRE==POST cmp below: none of these refusals left a trace).
grep -q "^\[se\] refused line=[0-9]* op=animblend rc=1" "$WORK/w.out" || { echo "FAIL: scenario W animblend refusal missing"; exit 1; }
# 6 = the 5 authoring refusals above (unknown node / unknown clip / self-pair
# / negative start / zero duration) PLUS the mid-play lock refusal (the hook
# prints its generic refused line on top of the reason=playing marker - the
# standing pattern scenario R pins for animadd).
REFN=$(grep -c "^\[se\] refused line=[0-9]* op=animblend rc=1" "$WORK/w.out")
[ "$REFN" = "6" ] || { echo "FAIL: scenario W expected 6 animblend rc=1 refusals, got $REFN"; exit 1; }
grep -q "^\[se\] badline line=[0-9]* text=animblend Box walk run 1e5 0.5" "$WORK/w.out" || { echo "FAIL: scenario W exponent-start badline missing"; exit 1; }
grep -q "^\[se\] badline line=[0-9]* text=animblend Box walk run 0.25 0.5 bogusword" "$WORK/w.out" || { echo "FAIL: scenario W bad-ease-word badline missing"; exit 1; }
grep -q "^\[se\] badline line=[0-9]* text=animblend Box walk run 0.25$" "$WORK/w.out" || { echo "FAIL: scenario W arity-overflow badline missing"; exit 1; }
grep -q "^\[se\] refused line=[0-9]* op=animblendclear rc=1" "$WORK/w.out" || { echo "FAIL: scenario W animblendclear unknown-triple refusal missing"; exit 1; }
# Edit lock: mid-play authoring refuses (reason=playing).
grep -q "^\[se\] refused op=animblend reason=playing" "$WORK/w.out" || { echo "FAIL: scenario W blend edit-lock refusal missing"; exit 1; }
# Play-side crossfade witnesses (element-wise milli-units, hand-computed).
grep -q "^\[se\] anim clip=walk node=0 px=0 py=0 pz=0 clip=run node=0 px=0 py=0 pz=0$" "$WORK/w.out" || { echo "FAIL: scenario W frame-0 anim witness missing"; grep "\[se\] anim" "$WORK/w.out"; exit 1; }
grep -q "^\[se\] anim clip=walk node=0 px=500 py=0 pz=0 clip=run node=0 px=500 py=0 pz=0$" "$WORK/w.out" || { echo "FAIL: scenario W t=0.25 identity-edge witness missing (px=500 = pure walk(0.25) via w=0 fast path)"; grep "\[se\] anim" "$WORK/w.out"; exit 1; }
grep -q "^\[se\] anim clip=walk node=0 px=1500 py=0 pz=0 clip=run node=0 px=1500 py=0 pz=0$" "$WORK/w.out" || { echo "FAIL: scenario W t=0.5 midpoint witness missing (px=1500 = 1.0+(2.0-1.0)*0.5)"; grep "\[se\] anim" "$WORK/w.out"; exit 1; }
grep -q "^\[se\] anim clip=walk node=0 px=3000 py=0 pz=0 clip=run node=0 px=3000 py=0 pz=0$" "$WORK/w.out" || { echo "FAIL: scenario W t=0.75 identity-edge witness missing (px=3000 = pure run via w=1 fast path)"; grep "\[se\] anim" "$WORK/w.out"; exit 1; }
grep -q "^\[se\] anim clip=walk node=0 px=4000 py=0 pz=0 clip=run node=0 px=4000 py=0 pz=0$" "$WORK/w.out" || { echo "FAIL: scenario W t=1.0 post-window purity witness missing (px=4000 = run hold-last)"; grep "\[se\] anim" "$WORK/w.out"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/w.out" || { echo "FAIL: scenario W not green"; tail -5 "$WORK/w.out"; exit 1; }
# Persisted blend list: element-wise JSON fragment (linear ease emits NO
# "ease" field - the omit_empty byte-neutrality mechanism).
grep -q '"blends":\[{"node":"Box","clip_a":"walk","clip_b":"run","start":0.25,"duration":0.5}\]' "$WORK/w_post.json" || { echo "FAIL: scenario W blend list not persisted verbatim"; cat "$WORK/w_post.json"; exit 1; }
if grep -q 'ease":' "$WORK/w_post.json"; then echo "FAIL: scenario W linear blend emitted an ease field (omit_empty broken)"; exit 1; fi
# Undo/redo fidelity: undo drops the blend (empty list), redo restores the
# post-blend document BYTE-FOR-BYTE.
grep -q '"blends":\[\]' "$WORK/w_undo.json" || { echo "FAIL: scenario W undo did not drop the blend"; exit 1; }
cmp "$WORK/w_redo.json" "$WORK/w_post.json" || { echo "FAIL: scenario W redo did not reproduce the post-blend document byte-for-byte"; exit 1; }
# NEUTRALITY (load-bearing): post-play doc == pre-play save, byte-exact;
# and == the control run that never played.
cmp "$WORK/w_pre.json" "$WORK/w_post.json" || { echo "FAIL: blended play mutated the session document (PRE != POST)"; exit 1; }
cmp "$WORK/w_post.json" "$WORK/w_ctrl.json" || { echo "FAIL: post-blended-play doc != never-played control run"; exit 1; }
# Timeline CUR readout + shade region: probe failures must surface the
# friendly message, not an abrupt set -e abort (the scenario-D capture pattern).
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def rows(path, y0, y1, x0, x1):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    out = bytearray()
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        out += data[base + x0*3 : base + x1*3]
    return bytes(out)
def count_color(path, r, g, b, y0, y1, x0, x1):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    n = 0
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        for x in range(x0, x1):
            i = base + x * 3
            if data[i] == b and data[i + 1] == g and data[i + 2] == r:
                n += 1
    return n
w_path = work + "/runW/scene_editor.bmp"
c_path = work + "/runWctrl/scene_editor.bmp"
l_path = work + "/runWblendless/scene_editor.bmp"
# CUR readout row (timeline y 378..390): the blended run shows V:1.5 while
# the no-blend control shows V:1 - different glyphs, different pixels.
cur_w = rows(w_path, 378, 390, 640, 956)
cur_l = rows(l_path, 378, 390, 640, 956)
assert cur_w != cur_l, "CUR readout identical with and without the blend (readout override inert?)"
# Violet shade region (BLEND RGB 120,70,200 -> BMP BGR 200,70,120) inside
# the timeline row band: present in the blended run, ABSENT in the no-blend
# control (byte-identical-frame contract).
nv = count_color(w_path, 120, 70, 200, 396, 560, 640, 956)
nl = count_color(l_path, 120, 70, 200, 396, 560, 640, 956)
print("violet shade px: blended=%d blendless=%d" % (nv, nl))
assert nv > 1000, "blended run shows no window shade (shading pass inert?)"
assert nl == 0, "no-blend control painted shade pixels (neutrality broken?)"
PYEOF
W_RC=$?
set -e
[ "$W_RC" = "0" ] || { echo "FAIL: scenario W timeline probes"; exit 1; }
# Determinism: full rerun; saved JSON + anim markers + BMP byte-identical.
cp "$WORK/w_post.json" "$WORK/w_post_run1.json"
mkdir -p "$WORK/runW2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/w.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runW2" "$APP" > "$WORK/w2.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/w2.out" || { echo "FAIL: scenario W determinism rerun not green"; exit 1; }
cmp "$WORK/w_post_run1.json" "$WORK/w_post.json" || { echo "FAIL: scenario W saved JSON not deterministic across runs"; exit 1; }
grep "\[se\] anim" "$WORK/w.out" > "$WORK/w_anim1.txt"
grep "\[se\] anim" "$WORK/w2.out" > "$WORK/w_anim2.txt"
cmp "$WORK/w_anim1.txt" "$WORK/w_anim2.txt" || { echo "FAIL: scenario W anim markers not deterministic across runs"; exit 1; }
cmp "$WORK/runW/scene_editor.bmp" "$WORK/runW2/scene_editor.bmp" || { echo "FAIL: scenario W BMP not deterministic across runs"; exit 1; }
echo "scenario W green (crossfade witnesses + identity edges, persistence, CUR readout override, shade region, refusals, edit lock, undo/redo, neutrality cmp x2, determinism)"

# ---------------------------------------------------------------
# Scenario W-pixels: the crossfade MOTION witness (the honest visual-gap
# substitute - cua cannot screenshot the live window here, so the probe
# reads the headless BMP witness, the SAME framebuffer the window uploads).
# A glTF-imported mesh node (Side) carries TWO px clips - slow 0 -> 2 and
# fast 0 -> 6 over 1s - composed by `animblend Side slow fast 0.25 0.5`:
#   wp-a (blended):    at tick 30 (t=0.5) the instance sits at px=2.0
#                      (slow=1.0, fast=3.0, w=0.5) - the anim witnesses pin
#                      BOTH the identity edge (tick 15, t=0.25, px=500 =
#                      pure slow) and the midpoint (px=2000);
#   wp-b (no blend):   the same clips WITHOUT the descriptor resolve
#                      last-write-wins (fast drives px): tick 30 shows
#                      px=3000 - the pane pixels MUST DIFFER from wp-a at
#                      the SAME tick (the blend genuinely composes the
#                      rendered motion);
#   wp-c (control):    no animation at all - the pane differs from both.
# The timeline pane additionally witnesses the violet window shade (countable
# fill pixels in the blended run, absent in the controls). Determinism:
# wp-a rerun byte-identical.
# ---------------------------------------------------------------
GLB_BLEND="experiments/gltf-demo/assets/hierarchy.glb"
test -s "$GLB_BLEND" || { echo "FAIL: $GLB_BLEND missing"; exit 1; }
cat > "$WORK/wp_a.script" <<EOF
new
importglb $PWD/$GLB_BLEND
animadd Side slow 1 0
animkey Side slow px 0 0
animkey Side slow px 1 2
animadd Side fast 1 0
animkey Side fast px 0 0
animkey Side fast px 1 6
animblend Side slow fast 0.25 0.5
select 1
play
playstep 15
playstep 15
EOF
cat > "$WORK/wp_b.script" <<EOF
new
importglb $PWD/$GLB_BLEND
animadd Side slow 1 0
animkey Side slow px 0 0
animkey Side slow px 1 2
animadd Side fast 1 0
animkey Side fast px 0 0
animkey Side fast px 1 6
select 1
play
playstep 30
EOF
cat > "$WORK/wp_c.script" <<EOF
new
importglb $PWD/$GLB_BLEND
select 1
play
playstep 30
EOF
mkdir -p "$WORK/runWPa" "$WORK/runWPb" "$WORK/runWPC"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/wp_a.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runWPa" "$APP" > "$WORK/wpa.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/wp_b.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runWPb" "$APP" > "$WORK/wpb.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/wp_c.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runWPC" "$APP" > "$WORK/wpc.out" 2>&1
# State-dump witnesses (hand-computed): identity edge at t=0.25, midpoint at
# t=0.5; the no-blend control lands on last-write-wins px=3000.
grep -q "^\[se\] anim clip=slow node=1 px=500 py=0 pz=3000 clip=fast node=1 px=500 py=0 pz=3000" "$WORK/wpa.out" || { echo "FAIL: scenario W-pixels identity-edge witness missing (px=500 = pure slow(0.25); pz=3000 proves untouched channels)"; grep "\[se\] anim" "$WORK/wpa.out"; exit 1; }
grep -q "^\[se\] anim clip=slow node=1 px=2000 py=0 pz=3000 clip=fast node=1 px=2000 py=0 pz=3000" "$WORK/wpa.out" || { echo "FAIL: scenario W-pixels midpoint witness missing (px=2000 = 1.0+(3.0-1.0)*0.5)"; grep "\[se\] anim" "$WORK/wpa.out"; exit 1; }
grep -q "^\[se\] anim clip=slow node=1 px=3000 py=0 pz=3000 clip=fast node=1 px=3000 py=0 pz=3000" "$WORK/wpb.out" || { echo "FAIL: scenario W-pixels no-blend control witness missing (px=3000 = fast last-write-wins)"; grep "\[se\] anim" "$WORK/wpb.out"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/wpa.out" || { echo "FAIL: scenario W-pixels wp-a not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/wpb.out" || { echo "FAIL: scenario W-pixels wp-b not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/wpc.out" || { echo "FAIL: scenario W-pixels wp-c not green"; exit 1; }
# Probe failures must surface the friendly message, not an abrupt set -e
# abort (the scenario-D capture pattern).
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def pane_bytes(path):
    """Extract the preview-pane region (x 644..951, y 28..315) as raw BGR
    bytes - the region ABOVE the PLAYING label row, so the comparison sees
    rasterized content only (never the tick-count label text)."""
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    out = bytearray()
    for y in range(28, 316):
        base = off + (h - 1 - y) * row
        out += data[base + 644*3 : base + 952*3]
    return bytes(out)
def count_nonbg(path):
    """Count pixels inside the pane differing from the pane bg color
    (RGB 12,13,18 -> BGR 18,13,12 in the 24-bit BMP)."""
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
            if not (data[i] == 18 and data[i + 1] == 13 and data[i + 2] == 12):
                n += 1
    return n
def count_violet(path):
    """Count BLEND-violet pixels (RGB 120,70,200 -> BGR 200,70,120) inside
    the timeline row band (the window-shade region)."""
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    n = 0
    for y in range(396, 560):
        base = off + (h - 1 - y) * row
        for x in range(640, 956):
            i = base + x * 3
            if data[i] == 200 and data[i + 1] == 70 and data[i + 2] == 120:
                n += 1
    return n
a_path = work + "/runWPa/scene_editor.bmp"
b_path = work + "/runWPb/scene_editor.bmp"
c_path = work + "/runWPC/scene_editor.bmp"
na = count_nonbg(a_path)
nb = count_nonbg(b_path)
nc = count_nonbg(c_path)
va = count_violet(a_path)
vb = count_violet(b_path)
vc = count_violet(c_path)
print("pane non-bg px: blended=%d noblend=%d noplay=%d | violet shade: blended=%d noblend=%d noplay=%d" % (na, nb, nc, va, vb, vc))
assert na > 500, "blended play pane shows no rasterized mesh content"
assert nb > 500, "no-blend play pane shows no rasterized mesh content"
assert nc > 500, "no-animation control pane shows no rasterized mesh content"
a = pane_bytes(a_path)
b = pane_bytes(b_path)
c = pane_bytes(c_path)
assert a != b, "blended and no-blend panes identical at the SAME tick (blend inert? sampling not reaching the draw plan?)"
assert a != c, "blended pane identical to no-animation control (animation did not change the render?)"
assert b != c, "no-blend pane identical to no-animation control (clips inert?)"
assert va > 1000, "blended run shows no window shade (shading pass inert?)"
assert vb == 0, "no-blend run painted shade pixels (neutrality broken?)"
assert vc == 0, "no-animation control painted shade pixels (neutrality broken?)"
PYEOF
WP_RC=$?
set -e
[ "$WP_RC" = "0" ] || { echo "FAIL: scenario W-pixels pane probe"; exit 1; }
# Determinism: wp-a rerun byte-identical.
mkdir -p "$WORK/runWPa2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/wp_a.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runWPa2" "$APP" > "$WORK/wpa2.out" 2>&1
cmp "$WORK/runWPa/scene_editor.bmp" "$WORK/runWPa2/scene_editor.bmp" || { echo "FAIL: scenario W-pixels BMP not deterministic across runs"; exit 1; }
echo "scenario W-pixels green (crossfaded mesh pixels differ from no-blend and control at the same tick, identity-edge + midpoint witnesses, shade region, deterministic)"

# ---------------------------------------------------------------
# Scenario X: additive animation layering (Arc D deepening part 9) -
# the editor gap list's animation item left after R128's crossfade. X
# drives the FULL authoring cycle through the same se_run_cmd dispatch:
# an idle clip (px 0 -> 2, py 0 -> 2) and a wave clip (px 0 -> 4, py 0 -> 1)
# on one node composed by `animaddlayer Box idle wave idle 0.5 1` - the
# classic idle+wave idiom with the reference = idle@0.5 (the explicit anchor
# pose). PLAY samples the composition into the INSTANCE's node tree
# (element-wise milli-unit anim witnesses, hand-computed: frame 0 px=-1000/
# py=-1000 = the reference term pulling BOTH channels down - the naive form
# would give 0; tick 45 px=3500/py=1250 = the composed midpoints; tick 60
# px=5000/py=2000 with the ZERO-DELTA guard returning idle_py(1)=2.0
# BIT-EXACTLY because wave_py(1) == ref_py). Refusal forms pin fail-closed
# behavior (unknown node / unknown base / unknown layer / unknown reference /
# self-layer / negative reftime / negative weight / duplicate triple rc=1;
# exponent reftime / arity overflow badline at PARSE; the edit lock refuses
# mid-play authoring reason=playing). The additive list PERSISTS (element-wise
# JSON fragment). The timeline CUR readout shows the COMPOSED value on the
# covered channel (pixel differential against the no-addlayer control at the
# SAME cursor time) and one amber pip per add-layer (countable fill pixels).
# Undo/redo byte-exactness for the additive entry. NEUTRALITY (load-bearing,
# two-sided): PRE (saved AFTER the accepted add-layer, right before play) ==
# POST (after the full play cycle incl. the refused mid-play authoring) proves
# PLAY touched nothing; POST == a control run carrying the SAME refusal suite
# but never playing proves the refusals left no trace. Determinism: full
# rerun, JSON + anim markers + BMP byte-identical.
# ---------------------------------------------------------------
cat > "$WORK/x.script" <<EOF
new
add Box _ 0 0 0
animadd Box idle 1 0
animkey Box idle px 0 0
animkey Box idle px 1 2
animkey Box idle py 0 0
animkey Box idle py 1 2
animadd Box wave 1 0
animkey Box wave px 0 0
animkey Box wave px 1 4
animkey Box wave py 0 0
animkey Box wave py 1 1
animaddlayer Ghost idle wave idle 0.5 1
animaddlayer Box ghost wave idle 0.5 1
animaddlayer Box idle ghost idle 0.5 1
animaddlayer Box idle wave ghost 0.5 1
animaddlayer Box idle idle idle 0.5 1
animaddlayer Box idle wave idle -0.5 1
animaddlayer Box idle wave idle 0.5 -1
animaddlayer Box idle wave idle 1e5 1
animaddlayer Box idle wave idle 0.5
animaddlayerclear Box idle nosuch
animaddlayer Box idle wave idle 0.5 1
animaddlayer Box idle wave idle 0.25 0.5
save $WORK/x_pre.json
select 0
animseek 0.5
play
animaddlayer Box idle wave idle 0.5 1
playstep 45
playstep 15
stop
save $WORK/x_post.json
undo
save $WORK/x_undo.json
redo
save $WORK/x_redo.json
EOF
# Control run: the SAME script minus every play-cycle command (the refusal
# suite INCLUDED - POST == CTRL proves the refusals left no trace) and minus
# the undo/redo tail. It carries the same select+seek so the CUR-readout
# pixel differential compares like-for-like states.
cat > "$WORK/xctrl.script" <<EOF
new
add Box _ 0 0 0
animadd Box idle 1 0
animkey Box idle px 0 0
animkey Box idle px 1 2
animkey Box idle py 0 0
animkey Box idle py 1 2
animadd Box wave 1 0
animkey Box wave px 0 0
animkey Box wave px 1 4
animkey Box wave py 0 0
animkey Box wave py 1 1
animaddlayer Ghost idle wave idle 0.5 1
animaddlayer Box ghost wave idle 0.5 1
animaddlayer Box idle ghost idle 0.5 1
animaddlayer Box idle wave ghost 0.5 1
animaddlayer Box idle idle idle 0.5 1
animaddlayer Box idle wave idle -0.5 1
animaddlayer Box idle wave idle 0.5 -1
animaddlayer Box idle wave idle 1e5 1
animaddlayer Box idle wave idle 0.5
animaddlayerclear Box idle nosuch
animaddlayer Box idle wave idle 0.5 1
animaddlayer Box idle wave idle 0.25 0.5
select 0
animseek 0.5
save $WORK/x_ctrl.json
EOF
# No-addlayer control: identical clips WITHOUT the descriptor - the CUR
# readout shows the single-clip sample (V:1) instead of the composed value
# (V:2), and paints NO amber pip (the W scenario's blendless-control shape:
# the neutrality ctrl above CARRIES the add-layer for the POST==CTRL cmp, so
# the readout/pip differential needs this separate control).
cat > "$WORK/xblendless.script" <<EOF
new
add Box _ 0 0 0
animadd Box idle 1 0
animkey Box idle px 0 0
animkey Box idle px 1 2
animkey Box idle py 0 0
animkey Box idle py 1 2
animadd Box wave 1 0
animkey Box wave px 0 0
animkey Box wave px 1 4
animkey Box wave py 0 0
animkey Box wave py 1 1
select 0
animseek 0.5
save $WORK/x_blendless.json
EOF
mkdir -p "$WORK/runX" "$WORK/runXctrl" "$WORK/runXblendless"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/x.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runX" "$APP" > "$WORK/x.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/xctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runXctrl" "$APP" > "$WORK/xctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/xblendless.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runXblendless" "$APP" > "$WORK/xblendless.out" 2>&1
# Authoring refusal forms (fail-closed, doc untouched - proven by the
# PRE==POST cmp below: none of these refusals left a trace).
grep -q "^\[se\] refused line=[0-9]* op=animaddlayer rc=1" "$WORK/x.out" || { echo "FAIL: scenario X animaddlayer refusal missing"; exit 1; }
# 9 = the 7 authoring refusals (unknown node / unknown base / unknown layer /
# unknown reference / self-layer / negative reftime / negative weight) PLUS
# the duplicate-triple refusal PLUS the mid-play lock refusal (the hook prints
# its generic refused line on top of the reason=playing marker - the standing
# pattern scenario R pins for animadd).
REFN=$(grep -c "^\[se\] refused line=[0-9]* op=animaddlayer rc=1" "$WORK/x.out")
[ "$REFN" = "9" ] || { echo "FAIL: scenario X expected 9 animaddlayer rc=1 refusals, got $REFN"; exit 1; }
grep -q "^\[se\] badline line=[0-9]* text=animaddlayer Box idle wave idle 1e5 1" "$WORK/x.out" || { echo "FAIL: scenario X exponent-reftime badline missing"; exit 1; }
grep -q "^\[se\] badline line=[0-9]* text=animaddlayer Box idle wave idle 0.5$" "$WORK/x.out" || { echo "FAIL: scenario X arity-overflow badline missing"; exit 1; }
grep -q "^\[se\] refused line=[0-9]* op=animaddlayerclear rc=1" "$WORK/x.out" || { echo "FAIL: scenario X animaddlayerclear unknown-triple refusal missing"; exit 1; }
# Edit lock: mid-play authoring refuses (reason=playing).
grep -q "^\[se\] refused op=animaddlayer reason=playing" "$WORK/x.out" || { echo "FAIL: scenario X additive edit-lock refusal missing"; exit 1; }
# Play-side composition witnesses (element-wise milli-units, hand-computed).
grep -q "^\[se\] anim clip=idle node=0 px=-1000 py=-1000 pz=0 clip=wave node=0 px=-1000 py=-1000 pz=0$" "$WORK/x.out" || { echo "FAIL: scenario X frame-0 anim witness missing (reference term pulls down)"; grep "\[se\] anim" "$WORK/x.out"; exit 1; }
grep -q "^\[se\] anim clip=idle node=0 px=3500 py=1250 pz=0 clip=wave node=0 px=3500 py=1250 pz=0$" "$WORK/x.out" || { echo "FAIL: scenario X t=0.75 composed witness missing (px=3500 = 1.5+(3.0-1.0), py=1250 = 1.5+(0.75-1.0))"; grep "\[se\] anim" "$WORK/x.out"; exit 1; }
grep -q "^\[se\] anim clip=idle node=0 px=5000 py=2000 pz=0 clip=wave node=0 px=5000 py=2000 pz=0$" "$WORK/x.out" || { echo "FAIL: scenario X t=1.0 zero-delta witness missing (py=2000 = idle hold-last via the guard)"; grep "\[se\] anim" "$WORK/x.out"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/x.out" || { echo "FAIL: scenario X not green"; tail -5 "$WORK/x.out"; exit 1; }
# Persisted additive list: element-wise JSON fragment (the encoder's exact
# field order).
grep -q '"addlayers":\[{"node":"Box","base":"idle","layer":"wave","reference":"idle","ref_time":0.5,"weight":1.0}\]' "$WORK/x_post.json" || { echo "FAIL: scenario X additive list not persisted verbatim"; cat "$WORK/x_post.json"; exit 1; }
# Undo/redo fidelity: undo drops the add-layer (empty list), redo restores
# the post-addlayer document BYTE-FOR-BYTE.
grep -q '"addlayers":\[\]' "$WORK/x_undo.json" || { echo "FAIL: scenario X undo did not drop the add-layer"; exit 1; }
cmp "$WORK/x_redo.json" "$WORK/x_post.json" || { echo "FAIL: scenario X redo did not reproduce the post-addlayer document byte-for-byte"; exit 1; }
# NEUTRALITY (load-bearing): post-play doc == pre-play save, byte-exact;
# and == the control run that never played.
cmp "$WORK/x_pre.json" "$WORK/x_post.json" || { echo "FAIL: additive play mutated the session document (PRE != POST)"; exit 1; }
cmp "$WORK/x_post.json" "$WORK/x_ctrl.json" || { echo "FAIL: post-additive-play doc != never-played control run"; exit 1; }
# Timeline CUR readout + amber pip region: probe failures must surface the
# friendly message, not an abrupt set -e abort (the scenario-D capture pattern).
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def rows(path, y0, y1, x0, x1):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    out = bytearray()
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        out += data[base + x0*3 : base + x1*3]
    return bytes(out)
def count_color(path, r, g, b, y0, y1, x0, x1):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    n = 0
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        for x in range(x0, x1):
            i = base + x * 3
            if data[i] == b and data[i + 1] == g and data[i + 2] == r:
                n += 1
    return n
x_path = work + "/runX/scene_editor.bmp"
l_path = work + "/runXblendless/scene_editor.bmp"
# CUR readout row (timeline y 378..390): the additive run shows V:2 (the
# composed px at t=0.5) while the no-addlayer control shows V:1 (the plain
# idle sample) - different glyphs, different pixels.
cur_x = rows(x_path, 378, 390, 640, 956)
cur_l = rows(l_path, 378, 390, 640, 956)
assert cur_x != cur_l, "CUR readout identical with and without the additive layer (readout override inert?)"
# Amber pip region (ADDL RGB 230,180,60 -> BMP BGR 60,180,230) inside the
# timeline row band: present in the additive run, ABSENT in the no-addlayer
# control (byte-identical-frame contract).
nx = count_color(x_path, 230, 180, 60, 396, 560, 640, 956)
nl = count_color(l_path, 230, 180, 60, 396, 560, 640, 956)
print("amber pips: additive=%d blendless=%d" % (nx, nl))
assert nx > 0, "additive run shows no layer pip (pip pass inert?)"
assert nl == 0, "no-addlayer control painted pip pixels (neutrality broken?)"
PYEOF
X_RC=$?
set -e
[ "$X_RC" = "0" ] || { echo "FAIL: scenario X timeline probes"; exit 1; }
# Determinism: full rerun; saved JSON + anim markers + BMP byte-identical.
cp "$WORK/x_post.json" "$WORK/x_post_run1.json"
mkdir -p "$WORK/runX2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/x.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runX2" "$APP" > "$WORK/x2.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/x2.out" || { echo "FAIL: scenario X determinism rerun not green"; exit 1; }
cmp "$WORK/x_post_run1.json" "$WORK/x_post.json" || { echo "FAIL: scenario X saved JSON not deterministic across runs"; exit 1; }
grep "\[se\] anim" "$WORK/x.out" > "$WORK/x_anim1.txt"
grep "\[se\] anim" "$WORK/x2.out" > "$WORK/x_anim2.txt"
cmp "$WORK/x_anim1.txt" "$WORK/x_anim2.txt" || { echo "FAIL: scenario X anim markers not deterministic across runs"; exit 1; }
cmp "$WORK/runX/scene_editor.bmp" "$WORK/runX2/scene_editor.bmp" || { echo "FAIL: scenario X BMP not deterministic across runs"; exit 1; }
echo "scenario X green (idle+wave composition witnesses + zero-delta guard, persistence, CUR readout override, amber pip region, refusals, edit lock, undo/redo, neutrality cmp x2, determinism)"

# ---------------------------------------------------------------
# Scenario X-pixels: the additive MOTION witness (the honest visual-gap
# substitute - cua cannot screenshot the live window here, so the probe
# reads the headless BMP witness, the SAME framebuffer the window uploads).
# A glTF-imported mesh node (Side) carries an idle clip (px 0 -> 1) and a
# wave clip (px 0 -> 2) over 1s. Three compositions at the SAME tick 45
# (t=0.75):
#   xp-a (additive):    idle + wave composed over reference idle@0.5:
#                       px = 0.75 + (1.5 - 0.5) = 1.75 (the anim witness
#                       pins px=1750);
#   xp-b (no additive): the same clips WITHOUT the descriptor resolve
#                       last-write-wins (wave drives px): px = 1.5 (witness
#                       px=1500) - the pane pixels MUST DIFFER from xp-a
#                       (the additive layer genuinely composes the rendered
#                       motion);
#   xp-c (naive):       the delta against a ZERO reference clip (px 0 -> 0)
#                       reproduces the naive non-reference addition
#                       base + w*layer: px = 0.75 + 1.5 = 2.25 (witness
#                       px=2250) - the pane pixels MUST DIFFER from BOTH
#                       xp-a and xp-b (the reference term is load-bearing:
#                       the composed motion is neither base-only nor
#                       crossfade-reparameterized);
#   xp-d (control):     no animation at all - the pane differs from all.
# The timeline pane additionally witnesses the amber layer pip (countable
# fill pixels in xp-a, absent in xp-b). Determinism: xp-a rerun
# byte-identical.
# ---------------------------------------------------------------
GLB_ADD="experiments/gltf-demo/assets/hierarchy.glb"
test -s "$GLB_ADD" || { echo "FAIL: $GLB_ADD missing"; exit 1; }
cat > "$WORK/xpa.script" <<EOF
new
importglb $PWD/$GLB_ADD
animadd Side idle 1 0
animkey Side idle px 0 0
animkey Side idle px 1 1
animadd Side wave 1 0
animkey Side wave px 0 0
animkey Side wave px 1 2
animaddlayer Side idle wave idle 0.5 1
select 1
play
playstep 45
EOF
cat > "$WORK/xpb.script" <<EOF
new
importglb $PWD/$GLB_ADD
animadd Side idle 1 0
animkey Side idle px 0 0
animkey Side idle px 1 1
animadd Side wave 1 0
animkey Side wave px 0 0
animkey Side wave px 1 2
select 1
play
playstep 45
EOF
cat > "$WORK/xpc.script" <<EOF
new
importglb $PWD/$GLB_ADD
animadd Side idle 1 0
animkey Side idle px 0 0
animkey Side idle px 1 1
animadd Side wave 1 0
animkey Side wave px 0 0
animkey Side wave px 1 2
animadd Side zero 1 0
animkey Side zero px 0 0
animkey Side zero px 1 0
animaddlayer Side idle wave zero 0 1
select 1
play
playstep 45
EOF
cat > "$WORK/xpd.script" <<EOF
new
importglb $PWD/$GLB_ADD
select 1
play
playstep 45
EOF
mkdir -p "$WORK/runXPa" "$WORK/runXPb" "$WORK/runXPc" "$WORK/runXPd"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/xpa.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runXPa" "$APP" > "$WORK/xpa.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/xpb.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runXPb" "$APP" > "$WORK/xpb.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/xpc.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runXPc" "$APP" > "$WORK/xpc.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/xpd.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runXPd" "$APP" > "$WORK/xpd.out" 2>&1
# State-dump witnesses (hand-computed): the composed midpoint at tick 45 vs
# the base-only last-write-wins value vs the naive zero-reference value.
grep -q "^\[se\] anim clip=idle node=1 px=1750 py=0 pz=3000 clip=wave node=1 px=1750 py=0 pz=3000" "$WORK/xpa.out" || { echo "FAIL: scenario X-pixels composed witness missing (px=1750 = 0.75+(1.5-0.5); pz=3000 proves untouched channels)"; grep "\[se\] anim" "$WORK/xpa.out"; exit 1; }
grep -q "^\[se\] anim clip=idle node=1 px=1500 py=0 pz=3000 clip=wave node=1 px=1500 py=0 pz=3000" "$WORK/xpb.out" || { echo "FAIL: scenario X-pixels no-addlayer control witness missing (px=1500 = wave last-write-wins)"; grep "\[se\] anim" "$WORK/xpb.out"; exit 1; }
grep -q "^\[se\] anim clip=idle node=1 px=2250 py=0 pz=3000 clip=wave node=1 px=2250 py=0 pz=3000 clip=zero node=1 px=2250 py=0 pz=3000" "$WORK/xpc.out" || { echo "FAIL: scenario X-pixels naive witness missing (px=2250 = 0.75+1.5 zero-reference)"; grep "\[se\] anim" "$WORK/xpc.out"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/xpa.out" || { echo "FAIL: scenario X-pixels xp-a not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/xpb.out" || { echo "FAIL: scenario X-pixels xp-b not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/xpc.out" || { echo "FAIL: scenario X-pixels xp-c not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/xpd.out" || { echo "FAIL: scenario X-pixels xp-d not green"; exit 1; }
# Probe failures must surface the friendly message, not an abrupt set -e
# abort (the scenario-D capture pattern).
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def pane_bytes(path):
    """Extract the preview-pane region (x 644..951, y 28..315) as raw BGR
    bytes - the region ABOVE the PLAYING label row, so the comparison sees
    rasterized content only (never the tick-count label text)."""
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    out = bytearray()
    for y in range(28, 316):
        base = off + (h - 1 - y) * row
        out += data[base + 644*3 : base + 952*3]
    return bytes(out)
def count_nonbg(path):
    """Count pixels inside the pane differing from the pane bg color
    (RGB 12,13,18 -> BGR 18,13,12 in the 24-bit BMP)."""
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
            if not (data[i] == 18 and data[i + 1] == 13 and data[i + 2] == 12):
                n += 1
    return n
def count_amber(path):
    """Count ADDL-amber pixels (RGB 230,180,60 -> BGR 60,180,230) inside
    the timeline row band (the layer-pip region)."""
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    n = 0
    for y in range(396, 560):
        base = off + (h - 1 - y) * row
        for x in range(640, 956):
            i = base + x * 3
            if data[i] == 60 and data[i + 1] == 180 and data[i + 2] == 230:
                n += 1
    return n
a_path = work + "/runXPa/scene_editor.bmp"
b_path = work + "/runXPb/scene_editor.bmp"
c_path = work + "/runXPc/scene_editor.bmp"
d_path = work + "/runXPd/scene_editor.bmp"
na = count_nonbg(a_path)
nb = count_nonbg(b_path)
nc = count_nonbg(c_path)
nd = count_nonbg(d_path)
aa = count_amber(a_path)
ab = count_amber(b_path)
print("pane non-bg px: additive=%d noblend=%d naive=%d noplay=%d | amber pip: additive=%d noblend=%d" % (na, nb, nc, nd, aa, ab))
assert na > 500, "additive play pane shows no rasterized mesh content"
assert nb > 500, "no-addlayer play pane shows no rasterized mesh content"
assert nc > 500, "naive play pane shows no rasterized mesh content"
assert nd > 500, "no-animation control pane shows no rasterized mesh content"
a = pane_bytes(a_path)
b = pane_bytes(b_path)
c = pane_bytes(c_path)
d = pane_bytes(d_path)
assert a != b, "additive and no-addlayer panes identical at the SAME tick (additive layer inert? sampling not reaching the draw plan?)"
assert a != c, "additive and naive panes identical at the SAME tick (the reference term degenerated to the naive form?)"
assert b != c, "no-addlayer and naive panes identical at the SAME tick (clips inert?)"
assert a != d, "additive pane identical to no-animation control (animation did not change the render?)"
assert b != d, "no-addlayer pane identical to no-animation control (clips inert?)"
assert c != d, "naive pane identical to no-animation control (clips inert?)"
assert aa > 0, "additive run shows no layer pip (pip pass inert?)"
assert ab == 0, "no-addlayer run painted pip pixels (neutrality broken?)"
PYEOF
XP_RC=$?
set -e
[ "$XP_RC" = "0" ] || { echo "FAIL: scenario X-pixels pane probe"; exit 1; }
# Determinism: xp-a rerun byte-identical.
mkdir -p "$WORK/runXPa2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/xpa.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runXPa2" "$APP" > "$WORK/xpa2.out" 2>&1
cmp "$WORK/runXPa/scene_editor.bmp" "$WORK/runXPa2/scene_editor.bmp" || { echo "FAIL: scenario X-pixels BMP not deterministic across runs"; exit 1; }
echo "scenario X-pixels green (composed mesh pixels differ from base-only AND naive at the same tick, no-animation control, amber pip region, deterministic)"

# ---------------------------------------------------------------
# Scenario Y: Bezier/ease curve editing (Arc D deepening part 10) -
# the animease grammar + core ease-edit ops, headlessly. Y drives the
# scalar and rotation lanes through the FULL pipeline (se_parse_command
# -> se_run_cmd -> se_apply): exact-time targeting persists the mode
# (element-wise JSON fragments), LINEAR stores .None (byte-neutral),
# refusals (no key at the exact time / unknown node / unknown clip)
# leave the document untouched, badline forms fail closed at parse,
# the play lock freezes the op mid-play (reason=playing), explicit-
# linear editing is byte-neutral, undo/redo round-trips byte-exactly,
# the never-edited control run saves byte-identically to the pre-edit
# save (the arc does not perturb non-ease authoring), and a full
# rerun pins JSON + BMP determinism.
# ---------------------------------------------------------------
cat > "$WORK/y.script" <<EOF
new
add Box _ 0 0 0
add Door _ 0 0 0
select 0
animadd Box ride 1 0
animkey Box ride px 0 0
animkey Box ride px 0.5 1
animkey Box ride px 1 2
animadd Door spin 1 0
animkey Door spin rot 0 0 0 0 1
animkey Door spin rot 1 0 0.70710678 0 0.70710678
save $WORK/y_pre.json
animease Box ride px 0.5 step
animease Box ride px 0 easeinout
animease Door spin rot 0 easein
save $WORK/y_post.json
undo
undo
undo
redo
redo
redo
save $WORK/y_final.json
animease Box ride px 0.6 step
animease Ghost ride px 0 step
animease Box ghost px 0 step
save $WORK/y_ref.json
animease Box ride bogus 0 step
animease Box ride px 0 bogus
animease Box ride px 1e5 step
play
animease Box ride px 0 linear
stop
animease Box ride px 1 linear
save $WORK/y_done.json
EOF
cat > "$WORK/yctrl.script" <<EOF
new
add Box _ 0 0 0
add Door _ 0 0 0
select 0
animadd Box ride 1 0
animkey Box ride px 0 0
animkey Box ride px 0.5 1
animkey Box ride px 1 2
animadd Door spin 1 0
animkey Door spin rot 0 0 0 0 1
animkey Door spin rot 1 0 0.70710678 0 0.70710678
save $WORK/y_ctrl.json
EOF
mkdir -p "$WORK/runY" "$WORK/runYctrl"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/y.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runY" "$APP" > "$WORK/y.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/yctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runYctrl" "$APP" > "$WORK/yctrl.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/y.out" || { echo "FAIL: scenario Y not green"; tail -5 "$WORK/y.out"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/yctrl.out" || { echo "FAIL: scenario Y control not green"; exit 1; }
# Accepted-edit markers (lines 12-14: the three animease commits).
grep -q "^\[se\] ok line=12 op=animease" "$WORK/y.out" || { echo "FAIL: scenario Y first animease ok marker missing"; exit 1; }
grep -q "^\[se\] ok line=13 op=animease" "$WORK/y.out" || { echo "FAIL: scenario Y second animease ok marker missing"; exit 1; }
grep -q "^\[se\] ok line=14 op=animease" "$WORK/y.out" || { echo "FAIL: scenario Y rot animease ok marker missing"; exit 1; }
# Refusal forms: no key at the exact time / unknown node / unknown clip.
grep -q "^\[se\] refused line=23 op=animease rc=1" "$WORK/y.out" || { echo "FAIL: scenario Y no-key refusal missing"; exit 1; }
grep -q "^\[se\] refused line=24 op=animease rc=1" "$WORK/y.out" || { echo "FAIL: scenario Y unknown-node refusal missing"; exit 1; }
grep -q "^\[se\] refused line=25 op=animease rc=1" "$WORK/y.out" || { echo "FAIL: scenario Y unknown-clip refusal missing"; exit 1; }
# Badline forms: bad channel word / bad mode word / exponent-form number.
grep -q "^\[se\] badline line=27 text=animease Box ride bogus 0 step" "$WORK/y.out" || { echo "FAIL: scenario Y bad-channel badline missing"; exit 1; }
grep -q "^\[se\] badline line=28 text=animease Box ride px 0 bogus" "$WORK/y.out" || { echo "FAIL: scenario Y bad-mode badline missing"; exit 1; }
grep -q "^\[se\] badline line=29 text=animease Box ride px 1e5 step" "$WORK/y.out" || { echo "FAIL: scenario Y exponent badline missing"; exit 1; }
# Play lock: the op refuses mid-play with reason=playing.
grep -q "^\[se\] refused op=animease reason=playing" "$WORK/y.out" || { echo "FAIL: scenario Y play-lock refusal missing"; exit 1; }
# PERSISTENCE (element-wise): the scalar middle key carries "ease":1 (STEP),
# the scalar first key "ease":4 (EASE_IN_OUT), the rot qkey "ease":2 (EASE_IN)
# - exactly THREE 'ease":' occurrences in the post-edit document.
python3 - "$WORK" <<'PYEOF'
import sys
work = sys.argv[1]
text = open(work + "/y_post.json").read()
n = text.count('ease":')
assert n == 3, "expected exactly 3 ease fields in the post-edit doc, got %d" % n
assert '"t":0.0,"v":0.0,"ease":4' in text, "first scalar key ease=4 (EASE_IN_OUT) not persisted"
assert '"t":0.5,"v":1.0,"ease":1' in text, "middle scalar key ease=1 (STEP) not persisted"
assert '"ease":2' in text, "rot qkey ease=2 (EASE_IN) not persisted"
print("scenario Y persistence fragments pinned (3 ease fields)")
PYEOF
Y_RC=$?
set -e
[ "$Y_RC" = "0" ] || { echo "FAIL: scenario Y persistence probe"; exit 1; }
# NEUTRALITY x3: refusals leave no trace (y_ref == y_post); undo/redo
# round-trips byte-exactly (y_final == y_post); explicit-linear editing is
# byte-neutral (y_done == y_post); the never-edited control run matches the
# pre-edit save (y_ctrl == y_pre - the arc does not perturb non-ease docs).
cmp "$WORK/y_ref.json" "$WORK/y_post.json" || { echo "FAIL: scenario Y refusals left a trace in the saved document"; exit 1; }
cmp "$WORK/y_final.json" "$WORK/y_post.json" || { echo "FAIL: scenario Y undo/redo did not round-trip byte-for-byte"; exit 1; }
cmp "$WORK/y_done.json" "$WORK/y_post.json" || { echo "FAIL: scenario Y explicit-linear edit was not byte-neutral"; exit 1; }
cmp "$WORK/y_ctrl.json" "$WORK/y_pre.json" || { echo "FAIL: scenario Y control run != pre-edit save (arc perturbed non-ease authoring?)"; exit 1; }
# Determinism: full rerun; saved JSON + BMP byte-identical.
cp "$WORK/y_post.json" "$WORK/y_post_run1.json"
mkdir -p "$WORK/runY2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/y.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runY2" "$APP" > "$WORK/y2.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/y2.out" || { echo "FAIL: scenario Y determinism rerun not green"; exit 1; }
cmp "$WORK/y_post_run1.json" "$WORK/y_post.json" || { echo "FAIL: scenario Y saved JSON not deterministic across runs"; exit 1; }
cmp "$WORK/runY/scene_editor.bmp" "$WORK/runY2/scene_editor.bmp" || { echo "FAIL: scenario Y BMP not deterministic across runs"; exit 1; }
echo "scenario Y green (animease grammar + ops, persistence fragments, LINEAR byte-neutral, refusals doc-untouched, badlines, play lock, undo/redo byte-exact, neutrality cmp x3, determinism)"

# ---------------------------------------------------------------
# Scenario Y-pixels: the curve view's pixel witnesses (Arc D deepening
# part 10 - the honest visual-gap substitute - cua cannot screenshot the
# live window here, so the probe reads the headless BMP witness, the SAME
# framebuffer the window uploads). The curve view paints the timeline
# pane's LOWER band (x 674..946, y 498..554): one sample per interior
# column through the CORE samplers, each column in its owning segment's
# ease-mode color. Witnesses:
#   yp-a (STEP + LINEAR): the step hold segment paints ~270 magenta pixels
#     along the plot's bottom row; the linear end-column paints cyan;
#   yp-b (LINEAR only): the diagonal paints cyan; ZERO magenta (the
#     before/after differential vs yp-a - the mode genuinely reshapes);
#   yp-c (keyless clip): the whole curve band stays panel background
#     (byte-identical-frame contract - no keys, nothing painted);
#   yp-d (five-mode clip via the animkey ease words): EVERY mode color
#     counts (> 0) - the per-mode countable-region witness;
#   yp-e (rotation lane, EASE_IN): the qw profile paints yellow (the rot
#     convention's visual witness);
#   yp-f (yp-a + animease STEP->LINEAR): the magenta hold ERASES (cyan
#     diagonal replaces it) - the grammar twin reshapes the painted curve
#     live.
# Determinism: yp-a rerun byte-identical.
# ---------------------------------------------------------------
cat > "$WORK/yp_a.script" <<EOF
new
add Box _ 0 0 0
select 0
animadd Box ride 1 0
animkey Box ride px 0 0
animkey Box ride px 1 2
animease Box ride px 0 step
EOF
cat > "$WORK/yp_b.script" <<EOF
new
add Box _ 0 0 0
select 0
animadd Box ride 1 0
animkey Box ride px 0 0
animkey Box ride px 1 2
EOF
cat > "$WORK/yp_c.script" <<EOF
new
add Box _ 0 0 0
select 0
animadd Box ride 1 0
EOF
cat > "$WORK/yp_d.script" <<EOF
new
add Box _ 0 0 0
select 0
animadd Box mix 1 0
animkey Box mix px 0 0 step
animkey Box mix px 0.25 0.5 easein
animkey Box mix px 0.5 1 easeout
animkey Box mix px 0.75 1.25 easeinout
animkey Box mix px 1 2
EOF
cat > "$WORK/yp_e.script" <<EOF
new
add Door _ 0 0 0
select 0
animadd Door spin 1 0
animkey Door spin rot 0 0 0 0 1
animkey Door spin rot 1 0 0.70710678 0 0.70710678
animease Door spin rot 0 easein
EOF
cat > "$WORK/yp_f.script" <<EOF
new
add Box _ 0 0 0
select 0
animadd Box ride 1 0
animkey Box ride px 0 0
animkey Box ride px 1 2
animease Box ride px 0 step
animease Box ride px 0 linear
EOF
mkdir -p "$WORK/runYPa" "$WORK/runYPb" "$WORK/runYPc" "$WORK/runYPd" "$WORK/runYPe" "$WORK/runYPf"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/yp_a.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runYPa" "$APP" > "$WORK/ypa.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/yp_b.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runYPb" "$APP" > "$WORK/ypb.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/yp_c.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runYPc" "$APP" > "$WORK/ypc.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/yp_d.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runYPd" "$APP" > "$WORK/ypd.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/yp_e.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runYPe" "$APP" > "$WORK/ype.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/yp_f.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runYPf" "$APP" > "$WORK/ypf.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/ypa.out" || { echo "FAIL: scenario Y-pixels yp-a not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/ypb.out" || { echo "FAIL: scenario Y-pixels yp-b not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/ypc.out" || { echo "FAIL: scenario Y-pixels yp-c not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/ypd.out" || { echo "FAIL: scenario Y-pixels yp-d not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/ype.out" || { echo "FAIL: scenario Y-pixels yp-e not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/ypf.out" || { echo "FAIL: scenario Y-pixels yp-f not green"; exit 1; }
# Probe failures must surface the friendly message, not an abrupt set -e
# abort (the scenario-D capture pattern).
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def count_color(path, r, g, b, y0=498, y1=555, x0=674, x1=947):
    """Count pixels of the given RGB inside the curve band (the 24-bit BMP
    stores BGR; the comparison flips the channels accordingly)."""
    data, off, w, h, row = read_bmp(path)
    n = 0
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        for x in range(x0, x1):
            i = base + x * 3
            if data[i] == b and data[i + 1] == g and data[i + 2] == r:
                n += 1
    return n
CYAN = (70, 190, 230)     # LINEAR
MAGENTA = (235, 95, 210)  # STEP
YELLOW = (245, 225, 95)   # EASE_IN
RED = (245, 100, 100)     # EASE_OUT
TEAL = (60, 230, 170)     # EASE_IN_OUT
a = work + "/runYPa/scene_editor.bmp"
b = work + "/runYPb/scene_editor.bmp"
c = work + "/runYPc/scene_editor.bmp"
d = work + "/runYPd/scene_editor.bmp"
e = work + "/runYPe/scene_editor.bmp"
f = work + "/runYPf/scene_editor.bmp"
ma = count_color(a, *MAGENTA)
ca = count_color(a, *CYAN)
mb = count_color(b, *MAGENTA)
cb = count_color(b, *CYAN)
mc = count_color(c, *MAGENTA) + count_color(c, *CYAN) + count_color(c, *YELLOW) + count_color(c, *RED) + count_color(c, *TEAL)
md = [count_color(d, *CYAN), count_color(d, *MAGENTA), count_color(d, *YELLOW), count_color(d, *RED), count_color(d, *TEAL)]
ye = count_color(e, *YELLOW)
mf = count_color(f, *MAGENTA)
cf = count_color(f, *CYAN)
print("curve px: a=(mag%d,cyan%d) b=(mag%d,cyan%d) c(all modes)=%d d=(cy%d,mg%d,ye%d,re%d,te%d) e(yellow)=%d f=(mag%d,cyan%d)" % (ma, ca, mb, cb, mc, md[0], md[1], md[2], md[3], md[4], ye, mf, cf))
assert ma > 100, "yp-a STEP hold segment painted too few magenta pixels (%d)" % ma
assert ca > 5, "yp-a linear end-column painted no cyan pixels"
assert mb == 0, "yp-b (all-linear) painted magenta pixels (mode leak?)"
assert cb > 100, "yp-b LINEAR diagonal painted too few cyan pixels (%d)" % cb
assert mc == 0, "yp-c (keyless clip) painted curve pixels (neutrality broken?)"
assert md[0] > 0 and md[1] > 0 and md[2] > 0 and md[3] > 0 and md[4] > 0, "yp-d five-mode clip missing a mode color (%s)" % str(md)
assert ye > 50, "yp-e rotation lane painted too few yellow pixels (%d)" % ye
assert mf == 0, "yp-f (STEP switched to LINEAR) still paints magenta (edit inert?)"
assert cf > 100, "yp-f switched-to-LINEAR diagonal painted too few cyan pixels (%d)" % cf
PYEOF
YP_RC=$?
set -e
[ "$YP_RC" = "0" ] || { echo "FAIL: scenario Y-pixels curve probe"; exit 1; }
# Determinism: yp-a rerun byte-identical.
mkdir -p "$WORK/runYPa2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/yp_a.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runYPa2" "$APP" > "$WORK/ypa2.out" 2>&1
cmp "$WORK/runYPa/scene_editor.bmp" "$WORK/runYPa2/scene_editor.bmp" || { echo "FAIL: scenario Y-pixels BMP not deterministic across runs"; exit 1; }
echo "scenario Y-pixels green (STEP hold + LINEAR diagonal + five-mode countable regions + rot qw lane + keyless clean + live edit flip, deterministic)"

# ---------------------------------------------------------------
# Scenario Z: free-form Bezier handles (Arc D deepening part 11) -
# the animhandle/animhandleclear grammar + core handle ops, headlessly.
# Z drives the scalar and rotation lanes through the FULL pipeline
# (se_parse_command -> se_run_cmd -> se_apply): exact-time targeting
# persists the four offsets (element-wise JSON fragments), refusals
# (no key at the exact time / unknown node / unknown clip) leave the
# document untouched, badline forms fail closed at parse, the play lock
# freezes the op mid-play (reason=playing), clearing ALL handles restores
# the NEVER-HANDLED document byte-for-byte (the strongest omit_empty
# neutrality witness), undo/redo round-trips byte-exactly, the never-
# handled control run saves byte-identically to the pre-edit save (the
# arc does not perturb non-handle authoring), and a full rerun pins
# JSON + BMP determinism.
# ---------------------------------------------------------------
cat > "$WORK/z.script" <<EOF
new
add Box _ 0 0 0
add Door _ 0 0 0
select 0
animadd Box ride 1 0
animkey Box ride px 0 0
animkey Box ride px 0.5 1
animkey Box ride px 1 2
animadd Door spin 1 0
animkey Door spin rot 0 0 0 0 1
animkey Door spin rot 1 0 0.70710678 0 0.70710678
save $WORK/z_pre.json
animhandle Box ride px 0 0 0 0 1
animhandle Box ride px 0.5 -0.25 0.5 0.25 0
animhandle Door spin rot 0 0 0 0 0.5
save $WORK/z_post.json
undo
undo
undo
redo
redo
redo
save $WORK/z_final.json
animhandle Box ride px 0.6 0 0 0 1
animhandle Ghost ride px 0 0 0 0 1
animhandle Box ghost px 0 0 0 0 1
save $WORK/z_ref.json
animhandle Box ride bogus 0 0 0 0 1
animhandle Box ride px 0 0 0 0 1e5
animhandle Box ride px 0 0 0
animhandleclear Box ride px
play
animhandle Box ride px 0 0 0 0 1
stop
animhandleclear Box ride px 0
animhandleclear Box ride px 0.5
animhandleclear Door spin rot 0
save $WORK/z_done.json
EOF
cat > "$WORK/zctrl.script" <<EOF
new
add Box _ 0 0 0
add Door _ 0 0 0
select 0
animadd Box ride 1 0
animkey Box ride px 0 0
animkey Box ride px 0.5 1
animkey Box ride px 1 2
animadd Door spin 1 0
animkey Door spin rot 0 0 0 0 1
animkey Door spin rot 1 0 0.70710678 0 0.70710678
save $WORK/z_ctrl.json
EOF
mkdir -p "$WORK/runZ" "$WORK/runZctrl"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/z.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runZ" "$APP" > "$WORK/z.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/zctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runZctrl" "$APP" > "$WORK/zctrl.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/z.out" || { echo "FAIL: scenario Z not green"; tail -5 "$WORK/z.out"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/zctrl.out" || { echo "FAIL: scenario Z control not green"; exit 1; }
# Accepted-edit markers (lines 12-14: the three animhandle commits; lines
# 34-36: the three animhandleclear commits).
grep -q "^\[se\] ok line=12 op=animhandle" "$WORK/z.out" || { echo "FAIL: scenario Z first animhandle ok marker missing"; exit 1; }
grep -q "^\[se\] ok line=13 op=animhandle" "$WORK/z.out" || { echo "FAIL: scenario Z second animhandle ok marker missing"; exit 1; }
grep -q "^\[se\] ok line=14 op=animhandle" "$WORK/z.out" || { echo "FAIL: scenario Z rot animhandle ok marker missing"; exit 1; }
grep -q "^\[se\] ok line=34 op=animhandleclear" "$WORK/z.out" || { echo "FAIL: scenario Z first animhandleclear ok marker missing"; exit 1; }
grep -q "^\[se\] ok line=35 op=animhandleclear" "$WORK/z.out" || { echo "FAIL: scenario Z second animhandleclear ok marker missing"; exit 1; }
grep -q "^\[se\] ok line=36 op=animhandleclear" "$WORK/z.out" || { echo "FAIL: scenario Z rot animhandleclear ok marker missing"; exit 1; }
# Refusal forms: no key at the exact time / unknown node / unknown clip.
grep -q "^\[se\] refused line=23 op=animhandle rc=1" "$WORK/z.out" || { echo "FAIL: scenario Z no-key refusal missing"; exit 1; }
grep -q "^\[se\] refused line=24 op=animhandle rc=1" "$WORK/z.out" || { echo "FAIL: scenario Z unknown-node refusal missing"; exit 1; }
grep -q "^\[se\] refused line=25 op=animhandle rc=1" "$WORK/z.out" || { echo "FAIL: scenario Z unknown-clip refusal missing"; exit 1; }
# Badline forms: bad channel word / exponent-form number / arity overflow
# (both directions).
grep -q "^\[se\] badline line=27 text=animhandle Box ride bogus 0 0 0 0 1" "$WORK/z.out" || { echo "FAIL: scenario Z bad-channel badline missing"; exit 1; }
grep -q "^\[se\] badline line=28 text=animhandle Box ride px 0 0 0 0 1e5" "$WORK/z.out" || { echo "FAIL: scenario Z exponent badline missing"; exit 1; }
grep -q "^\[se\] badline line=29 text=animhandle Box ride px 0 0 0" "$WORK/z.out" || { echo "FAIL: scenario Z arity-short badline missing"; exit 1; }
grep -q "^\[se\] badline line=30 text=animhandleclear Box ride px" "$WORK/z.out" || { echo "FAIL: scenario Z clear-arity badline missing"; exit 1; }
# Play lock: the op refuses mid-play with reason=playing.
grep -q "^\[se\] refused op=animhandle reason=playing" "$WORK/z.out" || { echo "FAIL: scenario Z play-lock refusal missing"; exit 1; }
# PERSISTENCE (element-wise): exactly THREE 'handles":' occurrences in the
# post-edit document (scalar first key, scalar middle key, rot qkey); the
# four-offset objects ride the text with the measured field order.
python3 - "$WORK" <<'PYEOF'
import sys
work = sys.argv[1]
text = open(work + "/z_post.json").read()
n = text.count('handles":')
assert n == 3, "expected exactly 3 handles fields in the post-edit doc, got %d" % n
assert '"t":0.0,"v":0.0,"handles":{"in_dx":0.0,"in_dy":0.0,"out_dx":0.0,"out_dy":1.0}' in text, "first scalar key handles not persisted (measured fragment)"
assert '"in_dx":-0.25,"in_dy":0.5,"out_dx":0.25,"out_dy":0.0' in text, "middle scalar key handles not persisted"
assert '"w":1.0,"handles":{"in_dx":0.0,"in_dy":0.0,"out_dx":0.0,"out_dy":0.5}' in text, "rot qkey handles not persisted"
print("scenario Z persistence fragments pinned (3 handles fields)")
PYEOF
Z_RC=$?
set -e
[ "$Z_RC" = "0" ] || { echo "FAIL: scenario Z persistence probe"; exit 1; }
# NEUTRALITY x4: refusals leave no trace (z_ref == z_post); undo/redo
# round-trips byte-exactly (z_final == z_post); CLEARING ALL HANDLES restores
# the never-handled document byte-for-byte (z_done == z_pre - the omit_empty
# mechanism at its strongest: a cleared key serializes exactly as it did
# before this arc existed); the never-handled control run matches the pre-edit
# save (z_ctrl == z_pre - the arc does not perturb non-handle authoring).
cmp "$WORK/z_ref.json" "$WORK/z_post.json" || { echo "FAIL: scenario Z refusals left a trace in the saved document"; exit 1; }
cmp "$WORK/z_final.json" "$WORK/z_post.json" || { echo "FAIL: scenario Z undo/redo did not round-trip byte-for-byte"; exit 1; }
cmp "$WORK/z_done.json" "$WORK/z_pre.json" || { echo "FAIL: scenario Z clear-all was not byte-neutral vs the never-handled doc"; exit 1; }
cmp "$WORK/z_ctrl.json" "$WORK/z_pre.json" || { echo "FAIL: scenario Z control run != pre-edit save (arc perturbed non-handle authoring?)"; exit 1; }
# Determinism: full rerun; saved JSON + BMP byte-identical.
cp "$WORK/z_post.json" "$WORK/z_post_run1.json"
mkdir -p "$WORK/runZ2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/z.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runZ2" "$APP" > "$WORK/z2.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/z2.out" || { echo "FAIL: scenario Z determinism rerun not green"; exit 1; }
cmp "$WORK/z_post_run1.json" "$WORK/z_post.json" || { echo "FAIL: scenario Z saved JSON not deterministic across runs"; exit 1; }
cmp "$WORK/runZ/scene_editor.bmp" "$WORK/runZ2/scene_editor.bmp" || { echo "FAIL: scenario Z BMP not deterministic across runs"; exit 1; }
echo "scenario Z green (animhandle grammar + ops, persistence fragments, clear-all byte-neutral vs never-handled, refusals doc-untouched, badlines, play lock, undo/redo byte-exact, neutrality cmp x4, determinism)"

# ---------------------------------------------------------------
# Scenario Z-pixels: the handle language's pixel witnesses (Arc D
# deepening part 11 - the honest visual-gap substitute, same as
# Y-pixels: the probe reads the headless BMP witness, the SAME
# framebuffer the window uploads). The curve view paints handled
# segments in the SIXTH hue (handle blue 30,100,255) automatically BY
# CONSTRUCTION (the core's SE_CURVE_BEZIER attribution rides the
# sampling chain), plus 3x3 control-point glyphs at their mapped
# positions. Witnesses:
#   zp-a (out_dy=+1 handled): the cubic profile matches an INDEPENDENT
#     python re-evaluation of the Bezier basis column-by-column (every
#     interior column's predicted row paints blue), the two glyph blocks
#     paint all 9 pixels each, blue region countable (> 100);
#   zp-b (handle-less control): ZERO blue pixels (byte-identity contract);
#   zp-d (out_dy=-1): the profile RESHAPES - the predicted-row probes
#     differ from zp-a at the sign-flip rows (the painted curve follows
#     the handle value), BMP differs from zp-a;
#   zp-e (rotation lane): the rot qkey's glyphs paint blue too;
#   zp-c (keyless clip): ZERO blue (neutrality contract);
#   white selected-glyph color: ZERO everywhere without hedit state
#     (the window-only path stays inert headlessly).
# Determinism: zp-a rerun byte-identical.
# ---------------------------------------------------------------
cat > "$WORK/zp_a.script" <<EOF
new
add Box _ 0 0 0
select 0
animadd Box ride 1 0
animkey Box ride px 0 0
animkey Box ride px 1 2
animhandle Box ride px 0 0 0 0 1
EOF
cat > "$WORK/zp_b.script" <<EOF
new
add Box _ 0 0 0
select 0
animadd Box ride 1 0
animkey Box ride px 0 0
animkey Box ride px 1 2
EOF
cat > "$WORK/zp_c.script" <<EOF
new
add Box _ 0 0 0
select 0
animadd Box ride 1 0
EOF
cat > "$WORK/zp_d.script" <<EOF
new
add Box _ 0 0 0
select 0
animadd Box ride 1 0
animkey Box ride px 0 0
animkey Box ride px 1 2
animhandle Box ride px 0 0 0 0 -1
EOF
cat > "$WORK/zp_e.script" <<EOF
new
add Door _ 0 0 0
select 0
animadd Door spin 1 0
animkey Door spin rot 0 0 0 0 1
animkey Door spin rot 1 0 0.70710678 0 0.70710678
animhandle Door spin rot 0 0 0 0 0.5
EOF
mkdir -p "$WORK/runZPa" "$WORK/runZPb" "$WORK/runZPc" "$WORK/runZPd" "$WORK/runZPe"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/zp_a.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runZPa" "$APP" > "$WORK/zpa.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/zp_b.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runZPb" "$APP" > "$WORK/zpb.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/zp_c.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runZPc" "$APP" > "$WORK/zpc.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/zp_d.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runZPd" "$APP" > "$WORK/zpd.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/zp_e.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runZPe" "$APP" > "$WORK/zpe.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/zpa.out" || { echo "FAIL: scenario Z-pixels zp-a not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/zpb.out" || { echo "FAIL: scenario Z-pixels zp-b not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/zpc.out" || { echo "FAIL: scenario Z-pixels zp-c not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/zpd.out" || { echo "FAIL: scenario Z-pixels zp-d not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/zpe.out" || { echo "FAIL: scenario Z-pixels zp-e not green"; exit 1; }
# Probe failures must surface the friendly message, not an abrupt set -e
# abort (the scenario-D capture pattern).
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(path, x, y):
    """One pixel as (r, g, b) - the 24-bit BMP stores BGR."""
    data, off, w, h, row = read_bmp(path)
    base = off + (h - 1 - y) * row
    i = base + x * 3
    return data[i + 2], data[i + 1], data[i]
def count_color(path, r, g, b, y0=498, y1=555, x0=674, x1=947):
    data, off, w, h, row = read_bmp(path)
    n = 0
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        for x in range(x0, x1):
            i = base + x * 3
            if data[i] == b and data[i + 1] == g and data[i + 2] == r:
                n += 1
    return n
BLUE = (30, 100, 255)     # handle hue (sixth curve color)
WHITE = (255, 255, 255)   # selected-glyph color (window-only)
a = work + "/runZPa/scene_editor.bmp"
b = work + "/runZPb/scene_editor.bmp"
c = work + "/runZPc/scene_editor.bmp"
d = work + "/runZPd/scene_editor.bmp"
e = work + "/runZPe/scene_editor.bmp"
# INDEPENDENT re-evaluation of the cubic basis (the oracle's hand-computed
# pins, recomputed here in f64): keys (0,0)->(1,2), duration 1, left key's
# OUT handle out_dy; the right key is handle-less (P2 = 2). Column j maps to
# u = j/270; the curve view rounds frac*54 onto rows 499..553.
TL_TX0 = 674
CV_NC = 271
def bezier_row(out_dy, j):
    u = j / (CV_NC - 1.0)
    iu = 1.0 - u
    b0 = iu * iu * iu
    b1 = 3.0 * iu * iu * u
    b2 = 3.0 * iu * u * u
    b3 = u * u * u
    v = 0.0 * b0 + out_dy * b1 + 2.0 * b2 + 2.0 * b3
    frac = v / 2.0
    if frac < 0.0: frac = 0.0
    if frac > 1.0: frac = 1.0
    return 553 - int(frac * 54.0 + 0.5)
ma = count_color(a, *BLUE)
mb = count_color(b, *BLUE)
mc = count_color(c, *BLUE)
md = count_color(d, *BLUE)
me = count_color(e, *BLUE)
wa = count_color(a, *WHITE)
wd = count_color(d, *WHITE)
print("handle px: a(blue%d,white%d) b(blue%d) c(blue%d) d(blue%d,white%d) e(rot blue%d)" % (ma, wa, mb, mc, md, wd, me))
assert ma > 100, "zp-a handled curve painted too few blue pixels (%d)" % ma
assert mb == 0, "zp-b (handle-less control) painted blue pixels (neutrality broken?)"
assert mc == 0, "zp-c (keyless clip) painted blue pixels (neutrality broken?)"
assert wa == 0 and wd == 0, "selected-glyph white painted without hedit state"
# COLUMN-BY-COLUMN profile witness: every INTERIOR column's predicted row
# paints blue in zp-a (the painted curve IS the sampling chain). The trailing
# edge column (u=1) is EXCLUDED on purpose: it sits past the last key, so the
# core's attribution gives it the LAST key's state (handle-less -> LINEAR
# cyan) - the R130 trailing rule, pinned here as a cyan probe below.
bad_rows = 0
for j in range(CV_NC - 1):
    x = TL_TX0 + 1 + j
    yrow = bezier_row(1.0, j)
    if px(a, x, yrow) != BLUE:
        bad_rows += 1
assert bad_rows == 0, "zp-a cubic profile mismatched the independent basis at %d columns" % bad_rows
CYAN = (70, 190, 230)  # LINEAR
assert px(a, TL_TX0 + CV_NC, bezier_row(1.0, CV_NC - 1)) == CYAN, "zp-a trailing column not cyan (R130 trailing attribution?)"
# GLYPH witness: the OUT glyph at (t=0, v=1) -> (675, 526) and the IN glyph
# at (t=0, v=0) -> (675, 553): all 9 pixels of each 3x3 block paint blue.
glyph_ok = True
for gy in (525, 526, 527):
    for gx in (674, 675, 676):
        if px(a, gx, gy) != BLUE:
            glyph_ok = False
for gy in (552, 553, 554):
    for gx in (674, 675, 676):
        if px(a, gx, gy) != BLUE:
            glyph_ok = False
assert glyph_ok, "zp-a handle glyph blocks incomplete (9px each expected)"
# SIGN-FLIP RESHAPE witness: zp-d (out_dy=-1) dips BELOW the linear chord
# early - its predicted rows differ from zp-a's at the flip columns, and the
# painted pixels follow zp-d's OWN prediction (column-by-column).
bad_d = 0
diff_cols = 0
for j in range(CV_NC - 1):
    x = TL_TX0 + 1 + j
    ya = bezier_row(1.0, j)
    yd = bezier_row(-1.0, j)
    if ya != yd:
        diff_cols += 1
    if px(d, x, yd) != BLUE:
        bad_d += 1
assert bad_d == 0, "zp-d profile mismatched its own basis prediction at %d columns" % bad_d
assert diff_cols > 50, "sign-flip handles did not reshape the profile (%d differing columns)" % diff_cols
# The differential probes: zp-a's curve sits ABOVE zp-d's at the flip
# columns - the pixel at zp-a's predicted row is blue there, and zp-d's
# curve does NOT paint zp-a's row (the profiles genuinely differ).
flip_x = TL_TX0 + 1 + 68   # j=68: u ~ 0.252, the early-pull region
ya68 = bezier_row(1.0, 68)
yd68 = bezier_row(-1.0, 68)
assert px(a, flip_x, ya68) == BLUE, "zp-a flip-column probe missed its predicted row"
assert px(d, flip_x, yd68) == BLUE, "zp-d flip-column probe missed its predicted row"
assert px(d, flip_x, ya68) != BLUE, "zp-d painted zp-a's row (profiles identical?)"
# ROTATION lane: the rot qkey's glyphs paint blue (the display proxy).
assert me > 0, "zp-e rotation lane painted no blue glyphs"
PYEOF
ZP_RC=$?
set -e
[ "$ZP_RC" = "0" ] || { echo "FAIL: scenario Z-pixels handle probe"; exit 1; }
# Determinism: zp-a rerun byte-identical.
mkdir -p "$WORK/runZPa2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/zp_a.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runZPa2" "$APP" > "$WORK/zpa2.out" 2>&1
cmp "$WORK/runZPa/scene_editor.bmp" "$WORK/runZPa2/scene_editor.bmp" || { echo "FAIL: scenario Z-pixels BMP not deterministic across runs"; exit 1; }
echo "scenario Z-pixels green (blue handled segments + column-exact cubic profile + 9px glyph blocks + sign-flip reshape + rot glyphs + keyless/handle-less zero-blue + inert white, deterministic)"

# ---------------------------------------------------------------
# Scenario AA (Arc D deepening part 12): the dock/resizable panel layout's
# grammar surface - clamp bounds, width cascade, nodim/play-lock refusals,
# parse refusals under STRICT, document neutrality vs a no-layout control.
# ---------------------------------------------------------------
cat > "$WORK/aa.script" <<'EOF'
new
add Root _ 0 0 0
select 0
animadd Root walk 2 0
animkey Root walk px 0 0
animkey Root walk px 2 4
layoutset timeline h 9999
layoutset timeline h 10
layoutset preview h 200
layoutset tree w 9999
layoutset props w 200
layoutset tree w 400
layoutset tree w 9999
layoutset timeline w 200
layoutset preview w 9999
layoutset tree w 276
layoutset props w 344
layoutset timeline h 236
save SCENE_AA
EOF
sed -i '' "s|SCENE_AA|$WORK/aa.json|" "$WORK/aa.script" 2>/dev/null || sed -i "s|SCENE_AA|$WORK/aa.json|" "$WORK/aa.script"
# Control run: the SAME document edits WITHOUT any layout op - the saved doc
# must be byte-identical (the layout ops never touch the document).
cat > "$WORK/aa_ctrl.script" <<'EOF'
new
add Root _ 0 0 0
select 0
animadd Root walk 2 0
animkey Root walk px 0 0
animkey Root walk px 2 4
save SCENE_AACTRL
EOF
sed -i '' "s|SCENE_AACTRL|$WORK/aactrl.json|" "$WORK/aa_ctrl.script" 2>/dev/null || sed -i "s|SCENE_AACTRL|$WORK/aactrl.json|" "$WORK/aa_ctrl.script"
mkdir -p "$WORK/runAA" "$WORK/runAACtrl"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/aa.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAA" "$APP" > "$WORK/aa.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/aa.out" || { echo "FAIL: scenario AA not green"; tail -5 "$WORK/aa.out"; exit 1; }
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/aa_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAACtrl" "$APP" > "$WORK/aactrl.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/aactrl.out" || { echo "FAIL: scenario AA control run not green"; exit 1; }
# Clamp-bound witnesses (the markers print the APPLIED value - animseek precedent).
grep -q "^\[se\] layout set pane=timeline dim=h from=236 to=412" "$WORK/aa.out" || { echo "FAIL: timeline h ceiling clamp missing"; exit 1; }
grep -q "^\[se\] layout set pane=timeline dim=h from=412 to=120" "$WORK/aa.out" || { echo "FAIL: timeline h floor clamp missing"; exit 1; }
grep -q "^\[se\] layout set pane=preview dim=h from=412 to=200" "$WORK/aa.out" || { echo "FAIL: preview h linked complement missing"; exit 1; }
# The default tree width sits AT the horizontal budget ceiling (936-344-316).
grep -q "^\[se\] layout set pane=tree dim=w from=276 to=276" "$WORK/aa.out" || { echo "FAIL: tree w default-ceiling witness missing"; exit 1; }
# The freed budget lets the tree grow after a props shrink (max 936-200-316=420).
grep -q "^\[se\] layout set pane=tree dim=w from=276 to=400" "$WORK/aa.out" || { echo "FAIL: tree w freed-budget growth missing"; exit 1; }
grep -q "^\[se\] layout set pane=tree dim=w from=400 to=420" "$WORK/aa.out" || { echo "FAIL: tree w dynamic ceiling clamp missing"; exit 1; }
grep -q "^\[se\] layout set pane=timeline dim=w from=316 to=200" "$WORK/aa.out" || { echo "FAIL: right-column width set missing"; exit 1; }
grep -q "^\[se\] layout set pane=preview dim=w from=200 to=316" "$WORK/aa.out" || { echo "FAIL: right-column width dynamic ceiling missing"; exit 1; }
# Document neutrality: the layout ops never touched the saved document.
cmp "$WORK/aa.json" "$WORK/aactrl.json" || { echo "FAIL: layout ops left a trace in the saved document"; exit 1; }
grep -q '"name":"Root"' "$WORK/aa.json" || { echo "FAIL: accepted add missing in AA doc"; exit 1; }
# Refusal run under STRICT: play-lock (reason=playing), nodim, parse refusals.
cat > "$WORK/aa_refuse.script" <<'EOF'
new
add Root _ 0 0 0
select 0
animadd Root walk 2 0
play
layoutset timeline h 300
stop
layoutset tree h 100
layoutset bogus h 100
layoutset timeline x 100
layoutset timeline h -5
layoutset timeline h 1.5
layoutset timeline h
EOF
mkdir -p "$WORK/runAARef"
set +e
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/aa_refuse.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAARef" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aaref.use.out" 2>&1
AA_REF_RC=$?
set -e
[ "$AA_REF_RC" = "1" ] || { echo "FAIL: AA strict refusal run exit=$AA_REF_RC expected 1"; exit 1; }
grep -q "^\[se\] refused op=layoutset reason=playing" "$WORK/aaref.use.out" || { echo "FAIL: layout play-lock refusal missing"; exit 1; }
grep -q "^\[se\] refused op=layoutset pane=tree dim=h reason=nodim" "$WORK/aaref.use.out" || { echo "FAIL: layout nodim refusal missing"; exit 1; }
grep -q "^\[se\] badline line=8" "$WORK/aaref.use.out" || { echo "FAIL: bad-pane badline missing"; exit 1; }
grep -q "^\[se\] badline line=9" "$WORK/aaref.use.out" || { echo "FAIL: bad-dim badline missing"; exit 1; }
grep -q "^\[se\] badline line=10" "$WORK/aaref.use.out" || { echo "FAIL: negative-value badline missing"; exit 1; }
grep -q "^\[se\] badline line=11" "$WORK/aaref.use.out" || { echo "FAIL: fractional-value badline missing"; exit 1; }
grep -q "^\[se\] badline line=12" "$WORK/aaref.use.out" || { echo "FAIL: arity badline missing"; exit 1; }
grep -q "^\[se\] checks failed fails=7" "$WORK/aaref.use.out" || { echo "FAIL: AA strict refusal count wrong"; exit 1; }
echo "scenario AA green (clamp bounds + cascade + nodim/play-lock/parse refusals + doc neutrality)"

# ---------------------------------------------------------------
# Scenario AA-pixels (Arc D deepening part 12): the curve-overlap
# resolution's pixel witnesses on a SEVEN-track document - the R131
# documented limitation's exact shape (rows 5-7 vs the curve frame).
# ---------------------------------------------------------------
python3 - "$WORK" <<'PYEOF'
import json, copy, sys
work = sys.argv[1]
# Build the seven-track seed from the SAME generator shape the scenarios use:
# one node, one clip "walk" (duration 2) with tracks px/py/pz/rot plus
# duplicate px/py/pz entries (legal data - si_validate carries NO uniqueness
# gate; the timeline paints one row per track entry). Written as v3 JSON.
# KEY-COMPLETENESS NOTE (defect witnessed during staging): a hand-written v3
# doc MISSING the "props" key silently LOSES its "anims" on load (the
# decoder's lenient path skips fields past the first missing non-default
# field; props has no declared default). Pre-existing (witnessed on the
# pre-change binary), NOT introduced by this arc - the seed therefore emits
# the FULL key set the editor itself writes (name/notes/props/blends/
# addlayers included), which decodes intact.
def skey(t, v):
    return {"t": t, "v": v}
def qkey(t, x, y, z, w):
    return {"t": t, "x": x, "y": y, "z": z, "w": w}
doc = {
    "version": 3,
    "nodes": [{"name": "Root", "parent": "", "px": 0.0, "py": 0.0, "pz": 0.0, "qx": 0.0, "qy": 0.0, "qz": 0.0, "qw": 1.0, "has_body": False, "body_half": 0.5, "body_grav": 1.0, "body_trigger": False, "lc_flags": 0, "mesh": -1}],
    "statics": [],
    "boxes": [],
    "name": "",
    "notes": "",
    "props": [],
    "anims": [{
        "node": "Root", "name": "walk", "duration": 2.0, "is_loop": False,
        "tracks": [
            {"channel": "px", "keys": [skey(0.0, 0.0), skey(2.0, 4.0)], "qkeys": []},
            {"channel": "py", "keys": [skey(0.0, 1.0), skey(2.0, 1.0)], "qkeys": []},
            {"channel": "pz", "keys": [skey(0.0, 0.0), skey(2.0, 0.0)], "qkeys": []},
            {"channel": "rot", "keys": [], "qkeys": [qkey(0.0, 0.0, 0.0, 0.0, 1.0), qkey(2.0, 0.0, 0.7071, 0.0, 0.7071)]},
            {"channel": "px", "keys": [skey(0.0, 0.0), skey(2.0, 4.0)], "qkeys": []},
            {"channel": "py", "keys": [skey(0.0, 1.0), skey(2.0, 1.0)], "qkeys": []},
            {"channel": "pz", "keys": [skey(0.0, 0.0), skey(2.0, 0.0)], "qkeys": []}
        ]
    }]
}
with open(work + "/seed7_aa.json", "w") as f:
    json.dump(doc, f, separators=(",", ":"))
print("seed7_aa.json written (7 tracks)")
PYEOF
cat > "$WORK/aa_a.script" <<'EOF'
select 0
EOF
cat > "$WORK/aa_b.script" <<'EOF'
select 0
layoutset timeline h 300
EOF
cat > "$WORK/aa_c.script" <<'EOF'
select 0
layoutset timeline h 300
layoutset timeline h 236
EOF
mkdir -p "$WORK/runAAa" "$WORK/runAAb" "$WORK/runAAc"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/aa_a.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAAa" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed7_aa.json" "$APP" > "$WORK/aaa.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/aa_b.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAAb" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed7_aa.json" "$APP" > "$WORK/aab.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/aa_c.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAAc" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed7_aa.json" "$APP" > "$WORK/aac.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/aaa.out" || { echo "FAIL: scenario AA-pixels aa-a not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/aab.out" || { echo "FAIL: scenario AA-pixels aa-b not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/aac.out" || { echo "FAIL: scenario AA-pixels aa-c not green"; exit 1; }
grep -q "^\[se\] layout set pane=timeline dim=h from=236 to=300" "$WORK/aab.out" || { echo "FAIL: aa-b enlarge marker missing"; exit 1; }
grep -q "^\[se\] layout set pane=timeline dim=h from=300 to=236" "$WORK/aac.out" || { echo "FAIL: aa-c revert marker missing"; exit 1; }
# The resize genuinely changed the frame: aa-b differs from aa-a...
cmp -s "$WORK/runAAa/scene_editor.bmp" "$WORK/runAAb/scene_editor.bmp" && { echo "FAIL: aa-b resize changed nothing (witness dead?)"; exit 1; }
# ...and the revert restores the default frame BYTE-IDENTICALLY.
cmp "$WORK/runAAa/scene_editor.bmp" "$WORK/runAAc/scene_editor.bmp" || { echo "FAIL: aa-c revert not byte-identical to default"; exit 1; }
# Probe failures must surface the friendly message, not an abrupt set -e abort.
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(path, x, y):
    """One pixel as (r, g, b) - the 24-bit BMP stores BGR."""
    data, off, w, h, row = read_bmp(path)
    base = off + (h - 1 - y) * row
    i = base + x * 3
    return data[i + 2], data[i + 1], data[i]
def count_color(path, r, g, b, y0, y1, x0, x1):
    data, off, w, h, row = read_bmp(path)
    n = 0
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        for x in range(x0, x1):
            i = base + x * 3
            if data[i] == b and data[i + 1] == g and data[i + 2] == r:
                n += 1
    return n
PANEL = (30, 33, 42)       # timeline pane background
ACCENT = (40, 52, 84)      # active-row background (the intruding rows)
DIM = (130, 136, 150)      # axis lines + the curve frame border
a = work + "/runAAa/scene_editor.bmp"   # default split (tl_h 236)
b = work + "/runAAb/scene_editor.bmp"   # enlarged (tl_h 300)
# GEOMETRY PINS (the core's derived getters at both layouts):
#   default: tl_y 340, row_y 396, rows 4/5/6 bands 484..504/506..526/528..548,
#            curve frame 498..554 -> rows 5-7 INTRUDE (the R131 limitation).
#   enlarged: tl_y 276, row_y 332, row 6 band 464..484 < 498 -> ALL CLEAR;
#            the frame stays ANCHORED at 498..554 (bottom-band anchor).
# OVERLAP WITNESS 1: (800, 490) sits inside the frame region (498..554 is the
# frame; 490 is 8px above its top border - inside ROW 4's default band
# 484..504). Default: row 4's accent-dark background (track 4 duplicates the
# active px channel). Enlarged: the clear gap band -> PANEL.
assert px(a, 800, 490) == ACCENT, "aa-a row-4 intrusion probe missed (got %s)" % (px(a, 800, 490),)
assert px(b, 800, 490) == PANEL, "aa-b gap probe not PANEL (got %s)" % (px(b, 800, 490),)
# OVERLAP WITNESS 2: (800, 494) - row 4's DIM axis line (ry+10 = 494) at the
# default; the clear gap at the enlarged layout.
assert px(a, 800, 494) == DIM, "aa-a row-4 axis probe missed (got %s)" % (px(a, 800, 494),)
assert px(b, 800, 494) == PANEL, "aa-b gap axis probe not PANEL (got %s)" % (px(b, 800, 494),)
# ROW-MOVED-UP WITNESS: (800, 425) - row 4 (the duplicate px track, the
# ACTIVE channel) carries the accent-dark background. Default: row 4 sits at
# 484..504 (intruding the frame - witness 1 above); (800, 425) lands in row
# 1's band (py track, NO background; clear of its axis line at 428) -> PANEL.
# Enlarged: row 4's band moved UP to 420..439 (axis at 430) -> (800, 425)
# paints the accent-dark background above the axis.
assert px(a, 800, 425) == PANEL, "aa-a row-1 probe not PANEL (got %s)" % (px(a, 800, 425),)
assert px(b, 800, 425) == ACCENT, "aa-b row-4 moved-up probe missed (got %s)" % (px(b, 800, 425),)
# ANCHOR WITNESS: the frame top border (700, 498) stays DIM in BOTH layouts
# (the bottom-band anchor - the resolution mechanism).
assert px(a, 700, 498) == DIM, "aa-a frame-top probe missed (got %s)" % (px(a, 700, 498),)
assert px(b, 700, 498) == DIM, "aa-b frame-top anchor probe missed (got %s)" % (px(b, 700, 498),)
# COUNTABLE WITNESS: accent-dark pixels INSIDE the frame rect (x 674..946,
# y 499..553 - between the borders). Default: row 4's background intrudes
# (> 0). Enlarged: every row band ends at 484 -> ZERO (the overlap resolved).
ca = count_color(a, *ACCENT, y0=499, y1=554, x0=674, x1=947)
cb = count_color(b, *ACCENT, y0=499, y1=554, x0=674, x1=947)
print("accent-in-frame px: a(default)=%d b(enlarged)=%d" % (ca, cb))
assert ca > 0, "aa-a painted no accent inside the frame region (overlap witness dead?)"
assert cb == 0, "aa-b painted accent inside the frame region (%d px - overlap NOT resolved?)" % cb
PYEOF
AAP_RC=$?
set -e
[ "$AAP_RC" = "0" ] || { echo "FAIL: scenario AA-pixels layout probe"; exit 1; }
# Determinism: aa-b rerun byte-identical.
mkdir -p "$WORK/runAAb2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/aa_b.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAAb2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed7_aa.json" "$APP" > "$WORK/aab2.out" 2>&1
cmp "$WORK/runAAb/scene_editor.bmp" "$WORK/runAAb2/scene_editor.bmp" || { echo "FAIL: scenario AA-pixels BMP not deterministic across runs"; exit 1; }
echo "scenario AA-pixels green (default rows 5-7 intrude the frame + enlarged clears them + anchored frame + revert byte-identity, deterministic)"

# ---------------------------------------------------------------
# Scenario AB (Arc D deepening part 13): mouse targeting / click
# selection - markers + refusal forms via the headless pointer-injection
# hook. The seed: Root/A/B nodes + one walk clip (duration 2, px/py
# tracks) on Root - the SAME generator shape the AA scenario uses.
# ---------------------------------------------------------------
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
def skey(t, v):
    return {"t": t, "v": v}
def node(name, parent, px, py, pz):
    return {"name": name, "parent": parent, "px": px, "py": py, "pz": pz, "qx": 0.0, "qy": 0.0, "qz": 0.0, "qw": 1.0, "has_body": False, "body_half": 0.5, "body_grav": 1.0, "body_trigger": False, "lc_flags": 0, "mesh": -1}
doc = {
    "version": 3,
    "nodes": [node("Root", "", 0.0, 0.0, 0.0), node("A", "Root", 1.0, 0.0, 0.0), node("B", "Root", -1.0, 2.0, 0.0)],
    "statics": [],
    "boxes": [],
    "name": "",
    "notes": "",
    "props": [],
    "anims": [{
        "node": "Root", "name": "walk", "duration": 2.0, "is_loop": False,
        "tracks": [
            {"channel": "px", "keys": [skey(0.0, 0.0), skey(2.0, 4.0)], "qkeys": []},
            {"channel": "py", "keys": [skey(0.0, 1.0), skey(2.0, 1.0)], "qkeys": []}
        ]
    }]
}
with open(work + "/seed_ab.json", "w") as f:
    json.dump(doc, f, separators=(",", ":"))
print("seed_ab.json written (3 nodes + walk clip)")
PYEOF
cat > "$WORK/ab.script" <<'EOF'
select 0
pointer 810 420
pointer 100 68
pointer 400 110
editcancel
pointer 100 10
pointer 700 100
pointer 283 300
pointer 800 590
pointer 400 90
pointer 800 350
EOF
mkdir -p "$WORK/runAB"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ab.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAB" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/ab.out" 2>&1
grep -v "^\[gd\]" "$WORK/ab.out" | head -30 || true
grep -q "^\[se] checks green" "$WORK/ab.out" || { echo "FAIL: scenario AB not green"; tail -5 "$WORK/ab.out"; exit 1; }
# The three success paths: timeline seek (dyadic-exact t=1 at the half-span),
# tree-row select (row 2 = B), props-row editnum open (row 1 = py).
grep -q "^\[se] click timeline x=810 y=420 t=1" "$WORK/ab.out" || { echo "FAIL: AB timeline-click marker missing"; exit 1; }
grep -q "^\[se] anim seek t=1 from=0" "$WORK/ab.out" || { echo "FAIL: AB inner animseek marker missing"; exit 1; }
grep -q "^\[se] click tree sel=2 row=2" "$WORK/ab.out" || { echo "FAIL: AB tree-click marker missing"; exit 1; }
grep -q "^\[se] click props row=1 field=py" "$WORK/ab.out" || { echo "FAIL: AB props-click marker missing"; exit 1; }
grep -q "^\[se] edit open mode=num node=2 field=py" "$WORK/ab.out" || { echo "FAIL: AB inner editnum marker missing"; exit 1; }
# The five refusal forms (fail-closed, doc untouched).
grep -q "^\[se] refused op=click x=100 y=10 reason=nopane" "$WORK/ab.out" || { echo "FAIL: AB nopane (menubar) refusal missing"; exit 1; }
grep -q "^\[se] refused op=click x=700 y=100 reason=noview" "$WORK/ab.out" || { echo "FAIL: AB noview refusal missing"; exit 1; }
grep -q "^\[se] refused op=click x=283 y=300 reason=nopane" "$WORK/ab.out" || { echo "FAIL: AB column-gap nopane refusal missing"; exit 1; }
grep -q "^\[se] refused op=click x=800 y=590 reason=nopane" "$WORK/ab.out" || { echo "FAIL: AB status-band nopane refusal missing"; exit 1; }
grep -q "^\[se] refused op=click x=400 y=90 reason=norow" "$WORK/ab.out" || { echo "FAIL: AB norow refusal missing"; exit 1; }
grep -q "^\[se] refused op=click x=800 y=350 pane=timeline reason=nozone" "$WORK/ab.out" || { echo "FAIL: AB nozone refusal missing"; exit 1; }
# The final selection state (the tree click's lasting effect).
grep -q "sel=2" "$WORK/ab.out" || { echo "FAIL: AB final sel marker missing"; exit 1; }
test -s "$WORK/runAB/scene_editor.bmp" || { echo "FAIL: scenario AB BMP witness missing"; exit 1; }
echo "scenario AB green (tree/timeline/props click targets + 5 refusal forms, sel=2 final)"

# ---------------------------------------------------------------
# Scenario AC (Arc D deepening part 13): the click-selection MOTION
# pixel witnesses - the tree accent and the scrub cursor move under
# clicks; control-vs-clicked differ, clicked rerun byte-identical.
# ---------------------------------------------------------------
cat > "$WORK/ac_ctrl.script" <<'EOF'
select 0
EOF
cat > "$WORK/ac_tree.script" <<'EOF'
select 0
pointer 100 68
EOF
cat > "$WORK/ac_time.script" <<'EOF'
select 0
pointer 810 420
EOF
mkdir -p "$WORK/runACctrl" "$WORK/runACtree" "$WORK/runACtime" "$WORK/runACtime2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ac_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runACctrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/acc.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ac_tree.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runACtree" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/act.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ac_time.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runACtime" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/acm.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ac_time.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runACtime2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/acm2.out" 2>&1
for f in acc act acm acm2; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario AC $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# MOTION: each clicked frame differs from the control...
cmp -s "$WORK/runACctrl/scene_editor.bmp" "$WORK/runACtree/scene_editor.bmp" && { echo "FAIL: AC tree click changed nothing (witness dead?)"; exit 1; }
cmp -s "$WORK/runACctrl/scene_editor.bmp" "$WORK/runACtime/scene_editor.bmp" && { echo "FAIL: AC timeline click changed nothing (witness dead?)"; exit 1; }
# ...and the timeline-click rerun is BYTE-IDENTICAL (determinism).
cmp "$WORK/runACtime/scene_editor.bmp" "$WORK/runACtime2/scene_editor.bmp" || { echo "FAIL: scenario AC BMP not deterministic across runs"; exit 1; }
# Probe failures must surface the friendly message, not an abrupt set -e abort.
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def count_color(path, r, g, b, y0, y1, x0, x1):
    data, off, w, h, row = read_bmp(path)
    n = 0
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        for x in range(x0, x1):
            i = base + x * 3
            if data[i] == b and data[i + 1] == g and data[i + 2] == r:
                n += 1
    return n
ACCENT = (60, 90, 160)     # tree selection accent (se_r_tree's ACC band)
CURSOR = (250, 250, 250)   # scrub playhead white
ctrl = work + "/runACctrl/scene_editor.bmp"
tree = work + "/runACtree/scene_editor.bmp"
time_run = work + "/runACtime/scene_editor.bmp"
# TREE ACCENT WITNESS: row 0's band (y 44..56) vs row 2's band (y 68..80),
# x inside the panel (tree_x+2 .. tree_x+tree_w-2 = 6..278). Control selects
# Root (row 0): accent countable in row 0's band, ZERO in row 2's. The tree
# click selects B (row 2): the counts SWAP (the accent MOVES - the navigation
# witness; measured: ctrl row0=3206/row2=0, clicked row0=0/row2=3242 - the
# tree kernel paints glyphs over the accent, so the threshold stays well
# above zero).
c_row0 = count_color(ctrl, *ACCENT, y0=44, y1=56, x0=6, x1=278)
c_row2 = count_color(ctrl, *ACCENT, y0=68, y1=80, x0=6, x1=278)
t_row0 = count_color(tree, *ACCENT, y0=44, y1=56, x0=6, x1=278)
t_row2 = count_color(tree, *ACCENT, y0=68, y1=80, x0=6, x1=278)
print("tree accent px: ctrl(row0=%d,row2=%d) treeclick(row0=%d,row2=%d)" % (c_row0, c_row2, t_row0, t_row2))
assert c_row0 > 50, "ctrl painted no accent on row 0 (control witness dead?)"
assert c_row2 == 0, "ctrl painted accent on row 2 (%d px)" % c_row2
assert t_row2 > 50, "tree click painted no accent on row 2 (tree-click motion dead?)"
assert t_row0 == 0, "tree click kept accent on row 0 (%d px - accent did not move?)" % t_row0
# CURSOR WITNESS: the playhead column moves from the axis origin (x=674,
# t=0) to the half-span (x=810, t=1) under the timeline click ALONE (the
# tree-click run would select a clip-less node and degenerate the cursor
# mapping - the runs stay independent). The t=0 key marker (WARN) overlaps
# the origin column's middle rows, but the cursor's remaining rows stay
# countable (measured: ctrl col674=34); the half-span column carries NO
# marker (keys sit at t=0/2 -> x=674/946), so its full cursor height counts.
# Track band y 396..438 (2 tracks * 22px pitch - 2).
c_col674 = count_color(ctrl, *CURSOR, y0=396, y1=438, x0=674, x1=675)
c_col810 = count_color(ctrl, *CURSOR, y0=396, y1=438, x0=810, x1=811)
m_col674 = count_color(time_run, *CURSOR, y0=396, y1=438, x0=674, x1=675)
m_col810 = count_color(time_run, *CURSOR, y0=396, y1=438, x0=810, x1=811)
print("cursor col px: ctrl(674=%d,810=%d) timeclick(674=%d,810=%d)" % (c_col674, c_col810, m_col674, m_col810))
assert c_col674 > 10, "ctrl painted no playhead at the origin column (cursor witness dead?)"
assert c_col810 == 0, "ctrl painted playhead at the half-span column (%d px)" % c_col810
assert m_col810 > 10, "timeline click painted no playhead at the half-span column (timeline-click motion dead?)"
assert m_col674 == 0, "timeline click kept playhead at the origin column (%d px - cursor did not move?)" % m_col674
PYEOF
ACP_RC=$?
set -e
[ "$ACP_RC" = "0" ] || { echo "FAIL: scenario AC pixel probe"; exit 1; }
echo "scenario AC green (tree accent + scrub cursor MOVE under clicks, control clean, deterministic)"

# ---------------------------------------------------------------
# Scenario AD (Arc D deepening part 13): the resize-mode pane indicator
# - the keyboard alternative's visible focus model. `key <scalar>`
# injection drives 'g' (103) / Tab (9) without a display: mode ON paints
# the rose border around the selected pane (timeline default), Tab cycles
# it to the tree, mode OFF restores the control frame byte-identically.
# ---------------------------------------------------------------
cat > "$WORK/ad_ctrl.script" <<'EOF'
select 0
EOF
cat > "$WORK/ad_on.script" <<'EOF'
select 0
key 103
EOF
cat > "$WORK/ad_cyc.script" <<'EOF'
select 0
key 103
key 9
EOF
cat > "$WORK/ad_off.script" <<'EOF'
select 0
key 103
key 9
key 103
EOF
mkdir -p "$WORK/runADctrl" "$WORK/runADon" "$WORK/runADcyc" "$WORK/runADoff" "$WORK/runADon2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ad_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runADctrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/adctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ad_on.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runADon" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/andon.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ad_cyc.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runADcyc" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/adcyc.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ad_off.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runADoff" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/adoff.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ad_on.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runADon2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/andon2.out" 2>&1
for f in adctrl andon adcyc adoff andon2; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario AD $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
grep -q "^\[se] layout mode on pane=timeline" "$WORK/andon.out" || { echo "FAIL: AD mode-on marker missing"; exit 1; }
grep -q "^\[se] layout pane from=timeline to=tree" "$WORK/adcyc.out" || { echo "FAIL: AD pane-cycle marker missing"; exit 1; }
grep -q "^\[se] layout mode off" "$WORK/adoff.out" || { echo "FAIL: AD mode-off marker missing"; exit 1; }
# REVERT: mode OFF restores the control frame BYTE-IDENTICALLY (the inactive
# state paints nothing - the additive-witness contract).
cmp "$WORK/runADctrl/scene_editor.bmp" "$WORK/runADoff/scene_editor.bmp" || { echo "FAIL: AD revert not byte-identical to control"; exit 1; }
# DETERMINISM: the mode-on rerun byte-identical.
cmp "$WORK/runADon/scene_editor.bmp" "$WORK/runADon2/scene_editor.bmp" || { echo "FAIL: scenario AD BMP not deterministic across runs"; exit 1; }
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(path, x, y):
    data, off, w, h, row = read_bmp(path)
    base = off + (h - 1 - y) * row
    i = base + x * 3
    return data[i + 2], data[i + 1], data[i]
def count_color(path, r, g, b, y0, y1, x0, x1):
    data, off, w, h, row = read_bmp(path)
    n = 0
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        for x in range(x0, x1):
            i = base + x * 3
            if data[i] == b and data[i + 1] == g and data[i + 2] == r:
                n += 1
    return n
RSZ = (255, 80, 170)       # resize-indicator rose (render.blood RSZ_*)
ctrl = work + "/runADctrl/scene_editor.bmp"
on = work + "/runADon/scene_editor.bmp"
cyc = work + "/runADcyc/scene_editor.bmp"
# INACTIVE WITNESS: the control paints ZERO rose pixels anywhere (the
# additive-witness contract - every prior frame stays byte-identical).
c_all = count_color(ctrl, *RSZ, y0=0, y1=600, x0=0, x1=960)
print("rsz px: ctrl=%d on=%d cyc=%d" % (c_all, count_color(on, *RSZ, y0=0, y1=600, x0=0, x1=960), count_color(cyc, *RSZ, y0=0, y1=600, x0=0, x1=960)))
assert c_all == 0, "ctrl painted rose pixels with resize mode OFF (%d)" % c_all
# MODE-ON WITNESS: the 2px border wraps the TIMELINE pane (default selection:
# tl rect 640,340 316x236 -> top border y 340..341, left border x 640..641).
assert px(on, 641, 341) == RSZ, "mode-on timeline top-left border probe missed (got %s)" % (px(on, 641, 341),)
assert px(on, 641, 340) == RSZ, "mode-on timeline top border probe missed (got %s)" % (px(on, 641, 340),)
# The border is 2px: the interior starts at x 642 / y 342 (not rose).
assert px(on, 643, 343) != RSZ, "mode-on border too thick (interior probe rose?)"
# CYCLE WITNESS: Tab moves the border to the TREE pane (rect 4,24 276x560 ->
# top border y 24..25, left border x 4..5); the timeline border is GONE.
assert px(cyc, 5, 25) == RSZ, "cycled tree top-left border probe missed (got %s)" % (px(cyc, 5, 25),)
assert px(cyc, 641, 341) != RSZ, "cycled kept the timeline border (border did not move?)"
PYEOF
ADP_RC=$?
set -e
[ "$ADP_RC" = "0" ] || { echo "FAIL: scenario AD pixel probe"; exit 1; }
echo "scenario AD green (rose border paints around the selected pane, Tab moves it, OFF reverts byte-identically, deterministic)"

# ---------------------------------------------------------------
# Scenario AE (Arc D deepening part 14): PANE-RESIZE SPLITTER DRAGGING.
# The `drag` hook synthesizes EV_DOWN+EV_MOVE+EV_UP through the REAL pkg/ui
# routing; the resize mode ('g') arms the splitter surface (the se_ptr_reply
# Pass gate hands splitter-zone presses to the engine's drag-grip machinery;
# View.on_drag delivers the Start/Move/End lifecycle). Witnesses: the tree|props
# drag shrinks the tree LIVE (the boundary moves - probes flip on BOTH sides),
# the preview|timeline drag grows the timeline through the LINKED split (the
# bottom-anchored curve frame stays put while the pane top moves), markers pin
# base/from/to/final, determinism rerun.
# ---------------------------------------------------------------
cat > "$WORK/ae_ctrl.script" <<'EOF'
select 0
key 103
EOF
cat > "$WORK/ae_h.script" <<'EOF'
select 0
key 103
drag 284 300 260 300
EOF
cat > "$WORK/ae_v.script" <<'EOF'
select 0
key 103
drag 800 330 800 350
EOF
mkdir -p "$WORK/runAEctrl" "$WORK/runAEh" "$WORK/runAEv" "$WORK/runAEh2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ae_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAEctrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aectrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ae_h.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAEh" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aeh.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ae_v.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAEv" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aev.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ae_h.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAEh2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aeh2.out" 2>&1
for f in aectrl aeh aev aeh2; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario AE $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# The horizontal-splitter drag: base 276 -> to 252 (delta -24), final committed.
grep -q "^\[se] drag start kind=splitter zone=treeprops pane=tree dim=w base=276" "$WORK/aeh.out" || { echo "FAIL: AE splitter-start marker missing"; exit 1; }
grep -q "^\[se] drag move kind=splitter zone=treeprops pane=tree dim=w from=276 to=252" "$WORK/aeh.out" || { echo "FAIL: AE splitter-move marker missing"; exit 1; }
grep -q "^\[se] drag end kind=splitter zone=treeprops final=252" "$WORK/aeh.out" || { echo "FAIL: AE splitter-end marker missing"; exit 1; }
# The vertical linked-split drag: tl_h 236 -> 256 (delta +20); the marker pins
# the TIMELINE side (the preview takes the VSUM complement - the applier's
# invariant, oracle-pinned at core level).
grep -q "^\[se] drag start kind=splitter zone=previewtl pane=timeline dim=h base=236" "$WORK/aev.out" || { echo "FAIL: AE v-splitter-start marker missing"; exit 1; }
grep -q "^\[se] drag move kind=splitter zone=previewtl pane=timeline dim=h from=236 to=256" "$WORK/aev.out" || { echo "FAIL: AE v-splitter-move marker missing"; exit 1; }
grep -q "^\[se] drag end kind=splitter zone=previewtl final=256" "$WORK/aev.out" || { echo "FAIL: AE v-splitter-end marker missing"; exit 1; }
# FINE-GRAINED FORMS: dragdown/dragmove/dragup run the SAME lifecycle one event
# per line (the grip survives the between-line invalidate - the engine's node
# identity is stable across rebuilds); the absolute-positioning math lands the
# same final geometry as the full form.
cat > "$WORK/ae_fine.script" <<'EOF'
select 0
key 103
dragdown 284 300
dragmove 272 300
dragmove 260 300
dragup 260 300
EOF
mkdir -p "$WORK/runAEfine"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ae_fine.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAEfine" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aefine.out" 2>&1
grep -q "^\[se] checks green" "$WORK/aefine.out" || { echo "FAIL: scenario AE fine not green"; tail -5 "$WORK/aefine.out"; exit 1; }
grep -q "^\[se] drag move kind=splitter zone=treeprops pane=tree dim=w from=276 to=264" "$WORK/aefine.out" || { echo "FAIL: AE fine-move-1 marker missing"; exit 1; }
grep -q "^\[se] drag move kind=splitter zone=treeprops pane=tree dim=w from=264 to=252" "$WORK/aefine.out" || { echo "FAIL: AE fine-move-2 marker missing"; exit 1; }
grep -q "^\[se] drag end kind=splitter zone=treeprops final=252" "$WORK/aefine.out" || { echo "FAIL: AE fine-end marker missing"; exit 1; }
cmp "$WORK/runAEfine/scene_editor.bmp" "$WORK/runAEh/scene_editor.bmp" || { echo "FAIL: AE fine-form geometry differs from full-form"; exit 1; }
# DETERMINISM: the horizontal-drag rerun byte-identical.
cmp "$WORK/runAEh/scene_editor.bmp" "$WORK/runAEh2/scene_editor.bmp" || { echo "FAIL: scenario AE BMP not deterministic across runs"; exit 1; }
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(path, x, y):
    data, off, w, h, row = read_bmp(path)
    base = off + (h - 1 - y) * row
    i = base + x * 3
    return data[i + 2], data[i + 1], data[i]
def count_color(path, r, g, b, y0, y1, x0, x1):
    data, off, w, h, row = read_bmp(path)
    n = 0
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        for x in range(x0, x1):
            i = base + x * 3
            if data[i] == b and data[i + 1] == g and data[i + 2] == r:
                n += 1
    return n
BG = (22, 24, 30)      # frame background (the gaps paint it)
PANEL = (30, 33, 42)   # pane panel fill
DIM = (130, 136, 150)  # header/axis text
ctrl = work + "/runAEctrl/scene_editor.bmp"
hh = work + "/runAEh/scene_editor.bmp"
vv = work + "/runAEv/scene_editor.bmp"
# HORIZONTAL SPLITTER WITNESS: the tree|props gap moved from [280,288) to
# [256,264) (tree_w 276 -> 252). x=260 was TREE PANEL, now GAP BG; x=284 was
# GAP BG, now PROPS PANEL - the boundary moved and both sides flipped.
assert px(ctrl, 260, 300) == PANEL, "ctrl tree-side probe missed (got %s)" % (px(ctrl, 260, 300),)
assert px(hh, 260, 300) == BG, "dragged tree-side probe did not flip to BG (got %s)" % (px(hh, 260, 300),)
assert px(ctrl, 284, 300) == BG, "ctrl gap-side probe missed (got %s)" % (px(ctrl, 284, 300),)
assert px(hh, 284, 300) == PANEL, "dragged gap-side probe did not flip to PANEL (got %s)" % (px(hh, 284, 300),)
# VERTICAL LINKED-SPLIT WITNESS: tl_h 236 -> 256 lifts the timeline top from
# 340 to 320 (the bottom edge stays anchored at COL_BOTTOM). y=330 was GAP BG,
# now TIMELINE PANEL; the header text ("ANIM TIMELINE" at tl_y+4) moved with
# the pane top into the y [320,336) band (DIM-countable there, zero in ctrl).
assert px(ctrl, 800, 330) == BG, "ctrl v-gap probe missed (got %s)" % (px(ctrl, 800, 330),)
assert px(vv, 800, 330) == PANEL, "dragged v-gap probe did not flip to PANEL (got %s)" % (px(vv, 800, 330),)
d_ctrl = count_color(ctrl, *DIM, y0=320, y1=336, x0=642, x1=760)
d_v = count_color(vv, *DIM, y0=320, y1=336, x0=642, x1=760)
print("ae dim px: ctrl=%d v=%d" % (d_ctrl, d_v))
assert d_ctrl == 0, "ctrl painted DIM in the lifted-header band (%d)" % d_ctrl
assert d_v > 0, "dragged frame has no DIM header pixels in the lifted band (%d)" % d_v
# LINKED-SPLIT INVARIANT WITNESS (pixel face): the curve frame anchors to the
# pane BOTTOM band (cv_y0 = tl_y + tl_h - 78 = 498 in BOTH runs) - the frame
# top edge stays put while everything above it moved.
assert px(ctrl, 700, 498) == DIM, "ctrl curve-frame-top probe missed (got %s)" % (px(ctrl, 700, 498),)
assert px(vv, 700, 498) == DIM, "dragged curve-frame-top moved (invariant broken? got %s)" % (px(vv, 700, 498),)
PYEOF
AEP_RC=$?
set -e
[ "$AEP_RC" = "0" ] || { echo "FAIL: scenario AE pixel probe"; exit 1; }
echo "scenario AE green (splitter drags resize panes live, linked split holds, fine forms match, deterministic)"

# ---------------------------------------------------------------
# Scenario AF (Arc D deepening part 14): TIMELINE KEY DRAGGING. The handle-
# edit mode ('h') arms the key surface; dragging a painted 4x4 key marker
# RETIMES it through the core retime op (ONE snapshot per gesture). Witnesses:
# the saved document carries the retimed key element-wise, undo restores the
# prior time byte-exactly, the marker MOVES in the BMP (WARN-count probes at
# the old/new footprints; the untouched py-row markers stay neutral), the
# fine-grained multi-line form retimes identically, determinism rerun.
# ---------------------------------------------------------------
cat > "$WORK/af_ctrl.script" <<'EOF'
select 0
animseek 0
key 104
EOF
cat > "$WORK/af_drag.script" <<'EOF'
select 0
animseek 0
key 104
drag 674 406 810 406
save AF_RETIMED
EOF
cat > "$WORK/af_undo.script" <<'EOF'
select 0
animseek 0
key 104
drag 674 406 810 406
undo
save AF_UNDONE
EOF
cat > "$WORK/af_fine.script" <<'EOF'
select 0
animseek 0
key 104
dragdown 674 406
dragmove 810 406
dragup 810 406
save AF_FINE
EOF
# Placeholder -> absolute path substitution (the scenario A idiom).
sed -i '' "s|AF_RETIMED|$WORK/runAFdrag/AF_RETIMED|" "$WORK/af_drag.script" 2>/dev/null || sed -i "s|AF_RETIMED|$WORK/runAFdrag/AF_RETIMED|" "$WORK/af_drag.script"
sed -i '' "s|AF_UNDONE|$WORK/runAFundo/AF_UNDONE|" "$WORK/af_undo.script" 2>/dev/null || sed -i "s|AF_UNDONE|$WORK/runAFundo/AF_UNDONE|" "$WORK/af_undo.script"
sed -i '' "s|AF_FINE|$WORK/runAFfine/AF_FINE|" "$WORK/af_fine.script" 2>/dev/null || sed -i "s|AF_FINE|$WORK/runAFfine/AF_FINE|" "$WORK/af_fine.script"
mkdir -p "$WORK/runAFctrl" "$WORK/runAFdrag" "$WORK/runAFundo" "$WORK/runAFdrag2" "$WORK/runAFfine"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/af_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAFctrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/afctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/af_drag.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAFdrag" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/afdrag.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/af_undo.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAFundo" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/afundo.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/af_drag.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAFdrag2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/afdrag2.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/af_fine.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAFfine" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/affine.out" 2>&1
for f in afctrl afdrag afundo afdrag2 affine; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario AF $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# The grab resolved the PAINTED marker under the press (row 0 / px track / t=0)
# and the commit retimed it to the pointer-mapped time (dyadic-exact t=1).
grep -q "^\[se] drag start kind=key node=Root clip=walk ch=px t=0" "$WORK/afdrag.out" || { echo "FAIL: AF key-grab marker missing"; exit 1; }
grep -q "^\[se] drag end kind=key node=Root clip=walk ch=px from=0 to=1" "$WORK/afdrag.out" || { echo "FAIL: AF retime-commit marker missing"; exit 1; }
# The retimed key persists ELEMENT-WISE in the saved document (t 0 -> 1; the
# value rides verbatim).
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
d = json.load(open(work + "/runAFdrag/AF_RETIMED"))
ts = [k["t"] for k in d["anims"][0]["tracks"][0]["keys"]]
vs = [k["v"] for k in d["anims"][0]["tracks"][0]["keys"]]
assert ts == [1.0, 2.0], "retimed keys wrong: %s" % (ts,)
assert vs == [0.0, 4.0], "retimed values wrong (value must ride verbatim): %s" % (vs,)
# The py track (row 1) stayed untouched - the drag targeted the px marker only.
ts2 = [k["t"] for k in d["anims"][0]["tracks"][1]["keys"]]
assert ts2 == [0.0, 2.0], "py track drifted: %s" % (ts2,)
# UNDO CASCADE: the pre-retime document restores byte-for-byte.
u = json.load(open(work + "/runAFundo/AF_UNDONE"))
tu = [k["t"] for k in u["anims"][0]["tracks"][0]["keys"]]
assert tu == [0.0, 2.0], "undo did not restore the prior time: %s" % (tu,)
# The fine-grained multi-line form retimes IDENTICALLY (same document shape).
f = json.load(open(work + "/runAFfine/AF_FINE"))
tf = [k["t"] for k in f["anims"][0]["tracks"][0]["keys"]]
assert tf == [1.0, 2.0], "fine-form retime differs: %s" % (tf,)
print("af json witnesses ok (retime [1,2], undo [0,2], fine [1,2], py untouched)")
PYEOF
AFP_RC=$?
set -e
[ "$AFP_RC" = "0" ] || { echo "FAIL: scenario AF json witness"; exit 1; }
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def count_color(path, r, g, b, y0, y1, x0, x1):
    data, off, w, h, row = read_bmp(path)
    n = 0
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        for x in range(x0, x1):
            i = base + x * 3
            if data[i] == b and data[i + 1] == g and data[i + 2] == r:
                n += 1
    return n
WARN = (220, 120, 60)  # key-marker orange (render.blood WARN_*)
ctrl = work + "/runAFctrl/scene_editor.bmp"
dr = work + "/runAFdrag/scene_editor.bmp"
# MARKER-MOVE WITNESS: the t=0 px marker's 4x4 footprint at x [672,676) y
# [404,408) is FULL in the control and EMPTY after the retime; the new
# footprint at x [808,812) is the mirror image. (The white scrub cursor at
# x=674 paints OVER nothing in the dragged run - the marker left; the cursor
# pixel column itself is CUR white, never WARN, so the counts stay clean.)
c_old = count_color(ctrl, *WARN, y0=404, y1=408, x0=672, x1=676)
d_old = count_color(dr, *WARN, y0=404, y1=408, x0=672, x1=676)
c_new = count_color(ctrl, *WARN, y0=404, y1=408, x0=808, x1=812)
d_new = count_color(dr, *WARN, y0=404, y1=408, x0=808, x1=812)
print("af warn px: old ctrl=%d drag=%d | new ctrl=%d drag=%d" % (c_old, d_old, c_new, d_new))
assert c_old == 16, "ctrl marker footprint incomplete (%d)" % c_old
assert d_old == 0, "dragged run kept the old marker (%d)" % d_old
assert c_new == 0, "ctrl painted the new footprint (%d)" % c_new
assert d_new == 16, "dragged run's new marker footprint incomplete (%d)" % d_new
# NEUTRALITY SUB-WITNESS: the py-row (row 1) markers - untouched by the px
# retime - keep their full footprints in BOTH runs.
c_py = count_color(ctrl, *WARN, y0=426, y1=430, x0=672, x1=676)
d_py = count_color(dr, *WARN, y0=426, y1=430, x0=672, x1=676)
assert c_py == 16 and d_py == 16, "py-row markers drifted (ctrl=%d drag=%d)" % (c_py, d_py)
PYEOF
AFQ_RC=$?
set -e
[ "$AFQ_RC" = "0" ] || { echo "FAIL: scenario AF pixel probe"; exit 1; }
# DETERMINISM: the retime rerun byte-identical.
cmp "$WORK/runAFdrag/scene_editor.bmp" "$WORK/runAFdrag2/scene_editor.bmp" || { echo "FAIL: scenario AF BMP not deterministic across runs"; exit 1; }
echo "scenario AF green (key drag retimes via the core op, undo cascade exact, marker moves in BMP, py row neutral, deterministic)"

# ---------------------------------------------------------------
# Scenario AG (Arc D deepening part 14): the drag surface's refusal forms.
# Malformed hook lines fail closed (badline); UNARMED drags degrade to the
# EXACT R133 click behavior (the additive-witness contract at the interaction
# layer); the play lock refuses every drag act mid-play (armed BEFORE play so
# the Pass gate still fires - the uniformity precedent); a clean drag run
# passes STRICT mode (pinned by AE/AF above).
# ---------------------------------------------------------------
cat > "$WORK/ag_bad.script" <<'EOF'
select 0
drag 10 20
drag 1000 300 200 300
drag -5 300 200 300
dragdown 10
EOF
mkdir -p "$WORK/runAGbad"
set +e
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ag_bad.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAGbad" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/agbad.out" 2>&1
AGBAD_RC=$?
set -e
[ "$AGBAD_RC" = "1" ] || { echo "FAIL: scenario AG bad-line run should exit 1 under strict"; tail -5 "$WORK/agbad.out"; exit 1; }
grep -q "^\[se] badline line=1 text=drag 10 20" "$WORK/agbad.out" || { echo "FAIL: AG arity badline missing"; exit 1; }
grep -q "^\[se] badline line=2 text=drag 1000 300 200 300" "$WORK/agbad.out" || { echo "FAIL: AG out-of-window badline missing"; exit 1; }
grep -q "^\[se] badline line=3 text=drag -5 300 200 300" "$WORK/agbad.out" || { echo "FAIL: AG negative-token badline missing"; exit 1; }
grep -q "^\[se] badline line=4 text=dragdown 10" "$WORK/agbad.out" || { echo "FAIL: AG fine-form arity badline missing"; exit 1; }
# UNARMED DEGRADATION: without 'g'/'h' armed, a drag injection behaves exactly
# like the R133 pointer hook - the splitter-zone press refuses nopane (the
# click router owns it), and a timeline press SEEKS (the click resolution).
cat > "$WORK/ag_unarm.script" <<'EOF'
select 0
drag 284 300 260 300
drag 810 420 820 420
EOF
mkdir -p "$WORK/runAGunarm"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ag_unarm.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAGunarm" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/agunarm.out" 2>&1
grep -q "^\[se] checks green" "$WORK/agunarm.out" || { echo "FAIL: scenario AG unarm not green"; tail -5 "$WORK/agunarm.out"; exit 1; }
grep -q "^\[se] refused op=click x=284 y=300 reason=nopane" "$WORK/agunarm.out" || { echo "FAIL: AG unarm splitter-zone click refusal missing"; exit 1; }
grep -q "^\[se] refused line=1 op=drag rc=1" "$WORK/agunarm.out" || { echo "FAIL: AG unarm drag-line refusal count missing"; exit 1; }
grep -q "^\[se] click timeline x=810 y=420 t=1" "$WORK/agunarm.out" || { echo "FAIL: AG unarm timeline seek missing"; exit 1; }
grep -q "^\[se] anim seek t=1 from=0" "$WORK/agunarm.out" || { echo "FAIL: AG unarm inner seek marker missing"; exit 1; }
# PLAY LOCK: arm the splitter surface BEFORE play, then drag mid-play - the
# drag act refuses reason=playing (the blanket pseudo-range lock; the layout
# stays frozen exactly like every other authoring family).
cat > "$WORK/ag_play.script" <<'EOF'
select 0
key 103
play
drag 284 300 260 300
stop
EOF
mkdir -p "$WORK/runAGplay"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ag_play.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAGplay" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/agplay.out" 2>&1
grep -q "^\[se] play started" "$WORK/agplay.out" || { echo "FAIL: AG play-started marker missing"; tail -5 "$WORK/agplay.out"; exit 1; }
grep -q "^\[se] refused op=dragstart reason=playing" "$WORK/agplay.out" || { echo "FAIL: AG play-lock drag refusal missing"; exit 1; }
grep -q "^\[se] refused line=3 op=drag rc=1" "$WORK/agplay.out" || { echo "FAIL: AG play-lock drag-line refusal count missing"; exit 1; }
echo "scenario AG green (badline gates fail closed, unarmed drags degrade to R133 clicks, play lock refuses drag acts)"

# ---------------------------------------------------------------
# Scenario AH (Arc D deepening part 15): MENU-BAR CLICKS - the menu
# chrome becomes pointer-addressable through the app-side click router
# (no pkg/ui kernel change). The `pointer` hook's EV_DOWN now routes
# through .MenuClickAt: a title-band press opens its dropdown (the SAME
# State the keyboard f/e/r sets), an item-band press dispatches the item's
# command through se_menu_apply - the ONE table the keyboard Enter path
# shares - and anything else while open CLOSES the dropdown (the Godot
# outside-click-close convention; the press is consumed). Witnesses:
#   ah_open   - Edit title click opens the dropdown (the dropdown REGION
#               paints - the pm_select close-on-choose defect fix made the
#               list visible for the first time), the Add Node item click
#               dispatches (edit-open marker), strict-clean;
#   ah_save   - File > Save on a path-less session refuses nopath through
#               the click path (the item dispatch converged on the SAVE
#               command); the menu closed (choosing closes it);
#   ah_close  - an outside press (tree row 2's band) closes the open File
#               dropdown AND is consumed: the selection stays 0 (a leaked
#               click would select B / sel=2); ah_close2 pins the CLOSE half
#               (a second identical press only reaches the pane if the first
#               one closed the dropdown);
#   ah_toggle - clicking the same title twice closes it (the keyboard
#               f/e/r toggle shape), then a tree click selects (menu gone);
#   ah_switch - clicking another title while one is open SWITCHES menus
#               (File open -> Edit title -> the Edit item dispatches);
#   ah_run vs ah_kbd - COMMAND CONVERGENCE, element-wise: the Run > Play
#               item clicked vs the keyboard r+Enter produce byte-identical
#               play-started markers AND byte-identical saved documents;
#   determinism rerun + pixel probes (dropdown region counts, control clean).
# Geometry (oracle-pinned in the core suite): cells File [0,23) Edit
# [23,46) Run [46,65) in the bar band y [0,20); dropdowns open UNDER their
# title (the part-15 anchor correction): File x [0,27) y [20,76), Edit x
# [23,90) y [20,90), Run x [46,73) y [20,48); item rows 14px from y=20.
# ---------------------------------------------------------------
cat > "$WORK/ah_open.script" <<'EOF'
select 0
pointer 30 10
pointer 30 27
editcancel
EOF
# The dropdown-open PIXEL WITNESS run: ends with the Edit menu OPEN (the
# ah_open run above closes it again via the item dispatch - choosing an item
# closes the menu, the pm_select semantic).
cat > "$WORK/ah_dd.script" <<'EOF'
select 0
pointer 30 10
EOF
cat > "$WORK/ah_ctrl.script" <<'EOF'
select 0
EOF
cat > "$WORK/ah_save.script" <<'EOF'
new
pointer 10 10
pointer 5 55
EOF
cat > "$WORK/ah_close.script" <<'EOF'
select 0
pointer 10 10
pointer 100 70
EOF
# The CLOSE-half witness: a SECOND identical outside press - it only reaches
# the pane if the FIRST one closed the dropdown (a dropped close would leave
# the menu open and consume both presses; the selection would stay 0).
cat > "$WORK/ah_close2.script" <<'EOF'
select 0
pointer 10 10
pointer 100 70
pointer 100 70
EOF
cat > "$WORK/ah_toggle.script" <<'EOF'
select 0
pointer 10 10
pointer 10 10
pointer 100 70
EOF
cat > "$WORK/ah_switch.script" <<'EOF'
select 0
pointer 10 10
pointer 30 10
pointer 30 27
editcancel
EOF
cat > "$WORK/ah_run.script" <<'EOF'
select 0
pointer 50 10
pointer 55 27
stop
save AH_RUN_JSON
EOF
cat > "$WORK/ah_kbd.script" <<'EOF'
select 0
key 114
key 13
stop
save AH_KBD_JSON
EOF
sed -i '' "s|AH_RUN_JSON|$WORK/ah_run.json|" "$WORK/ah_run.script" 2>/dev/null || sed -i "s|AH_RUN_JSON|$WORK/ah_run.json|" "$WORK/ah_run.script"
sed -i '' "s|AH_KBD_JSON|$WORK/ah_kbd.json|" "$WORK/ah_kbd.script" 2>/dev/null || sed -i "s|AH_KBD_JSON|$WORK/ah_kbd.json|" "$WORK/ah_kbd.script"
mkdir -p "$WORK/runAHopen" "$WORK/runAHctrl" "$WORK/runAHsave" "$WORK/runAHclose" "$WORK/runAHclose2" "$WORK/runAHtoggle" "$WORK/runAHswitch" "$WORK/runAHrun" "$WORK/runAHkbd" "$WORK/runAHopen2" "$WORK/runAHstrict" "$WORK/runAHdd" "$WORK/runAHdd2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ah_open.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAHopen" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/ahopen.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ah_close2.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAHclose2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/ahclose2.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ah_dd.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAHdd" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/ahdd.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ah_dd.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAHdd2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/ahdd2.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ah_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAHctrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/ahctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ah_save.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAHsave" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/ahsave.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ah_close.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAHclose" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/ahclose.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ah_toggle.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAHtoggle" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/ahtoggle.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ah_switch.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAHswitch" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/ahswitch.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ah_run.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAHrun" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/ahrun.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ah_kbd.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAHkbd" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/ahkbd.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ah_open.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAHopen2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/ahopen2.out" 2>&1
# STRICT-clean run: the click flow plus a hover line, zero refusals.
cat > "$WORK/ah_strict.script" <<'EOF'
select 0
pointer 30 10
pointer 30 27
editcancel
hover 10 10
EOF
set +e
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ah_strict.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAHstrict" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/ahstrict.out" 2>&1
AHSTRICT_RC=$?
set -e
[ "$AHSTRICT_RC" = "0" ] || { echo "FAIL: scenario AH strict run should exit 0"; tail -5 "$WORK/ahstrict.out"; exit 1; }
grep -q "^\[se] checks green fails=0 strict=true" "$WORK/ahstrict.out" || { echo "FAIL: AH strict not green"; exit 1; }
for f in ahopen ahdd ahdd2 ahctrl ahsave ahclose ahclose2 ahtoggle ahswitch ahrun ahkbd ahopen2; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario AH $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# TITLE CLICK OPENS: the Edit dropdown region paints (backdrop + border + the
# selected-row accent) where the control paints NOTHING (the pm_select defect
# fix made the list visible; the anchor correction put it under the title).
grep -q "^\[se] edit open mode=add parent_sel=0" "$WORK/ahopen.out" || { echo "FAIL: AH Add-Node item-dispatch marker missing"; exit 1; }
# ITEM DISPATCH REFUSAL FORM: File > Save on the path-less (new) session.
grep -q "^\[se] refused op=save reason=nopath" "$WORK/ahsave.out" || { echo "FAIL: AH Save-item refusal marker missing"; exit 1; }
# OUTSIDE-CLICK-CLOSE + CONSUMPTION: the selection stayed 0 (a leaked tree
# click would have selected B / sel=2)...
grep -q "sel=0" "$WORK/ahclose.out" || { echo "FAIL: AH outside-close consumption missing (selection leaked?)"; tail -3 "$WORK/ahclose.out"; exit 1; }
# ...and the CLOSE half: the second identical press reached the pane (the
# first one closed the dropdown - a dropped close consumes both, sel stays 0).
grep -q "click tree sel=2 row=2" "$WORK/ahclose2.out" || { echo "FAIL: AH outside-close half missing (menu never closed?)"; tail -3 "$WORK/ahclose2.out"; exit 1; }
# TOGGLE: the second title click closed the menu, the tree click selected.
grep -q "click tree sel=2 row=2" "$WORK/ahtoggle.out" || { echo "FAIL: AH toggle-then-tree-click marker missing"; exit 1; }
# SWITCH: File open -> Edit title -> the EDIT item dispatched (under File the
# same point would fall outside and just close).
grep -q "^\[se] edit open mode=add parent_sel=0" "$WORK/ahswitch.out" || { echo "FAIL: AH menu-switch item-dispatch marker missing"; exit 1; }
# COMMAND CONVERGENCE (element-wise): the clicked and keyboard Run > Play
# paths produce byte-identical play-started markers AND saved documents.
grep "^\[se] play started" "$WORK/ahrun.out" > "$WORK/ahrun_play.txt"
grep "^\[se] play started" "$WORK/ahkbd.out" > "$WORK/ahkbd_play.txt"
cmp "$WORK/ahrun_play.txt" "$WORK/ahkbd_play.txt" || { echo "FAIL: AH convergence play markers differ"; exit 1; }
cmp "$WORK/ah_run.json" "$WORK/ah_kbd.json" || { echo "FAIL: AH convergence saved docs differ"; exit 1; }
# DETERMINISM: the dropdown-open rerun byte-identical.
cmp "$WORK/runAHdd/scene_editor.bmp" "$WORK/runAHdd2/scene_editor.bmp" || { echo "FAIL: scenario AH BMP not deterministic across runs"; exit 1; }
# MOTION: the dropdown-open frame differs from the control...
cmp -s "$WORK/runAHctrl/scene_editor.bmp" "$WORK/runAHdd/scene_editor.bmp" && { echo "FAIL: AH dropdown click changed nothing (witness dead?)"; exit 1; }
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def count_color(path, r, g, b, y0, y1, x0, x1):
    data, off, w, h, row = read_bmp(path)
    n = 0
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        for x in range(x0, x1):
            i = base + x * 3
            if data[i] == b and data[i + 1] == g and data[i + 2] == r:
                n += 1
    return n
DROPBG = (24, 26, 32)   # dropdown backdrop (uir_draw_popmenu)
BORDER = (90, 90, 90)   # dropdown border / menubar underline rule
ACCENT = (60, 90, 160)  # selected-row accent
ctrl = work + "/runAHctrl/scene_editor.bmp"
open_ = work + "/runAHdd/scene_editor.bmp"
# CONTROL WITNESS: no dropdown pixels in the Edit dropdown's own window (the
# tree kernel's (90,90,90) indent guides live at x=13 - outside this window;
# the backdrop color appears nowhere else in the frame).
c_bg = count_color(ctrl, *DROPBG, y0=20, y1=90, x0=0, x1=960)
c_bd = count_color(ctrl, *BORDER, y0=21, y1=90, x0=23, x1=90)
print("ctrl dropdown px: bg=%d border=%d" % (c_bg, c_bd))
assert c_bg == 0, "ctrl painted dropdown backdrop (%d px - witness dead?)" % c_bg
assert c_bd == 0, "ctrl painted dropdown borders in the Edit window (%d px)" % c_bd
# OPEN WITNESS: the Edit dropdown rect x [23,90) y [20,90) paints its
# backdrop, its 1px border (perimeter 2*(67+70)-4 = 266 inside the probe
# window below the shared underline row) and the selected-row accent.
o_bg = count_color(open_, *DROPBG, y0=21, y1=90, x0=23, x1=90)
o_bd = count_color(open_, *BORDER, y0=21, y1=90, x0=23, x1=90)
o_ac = count_color(open_, *ACCENT, y0=21, y1=33, x0=24, x1=89)
print("open dropdown px: bg=%d border=%d accent=%d" % (o_bg, o_bd, o_ac))
assert o_bg > 500, "Edit dropdown painted no backdrop (%d px)" % o_bg
assert o_bd > 100, "Edit dropdown painted no border (%d px)" % o_bd
assert o_ac > 100, "Edit dropdown painted no selected-row accent (%d px)" % o_ac
# The dropdown sits UNDER the Edit title (the anchor correction): the File
# cell's own band (x [0,23)) carries NO dropdown backdrop.
f_bg = count_color(open_, *DROPBG, y0=21, y1=90, x0=0, x1=23)
assert f_bg == 0, "dropdown backdrop leaked into the File column (%d px - anchor wrong?)" % f_bg
PYEOF
AHP_RC=$?
set -e
[ "$AHP_RC" = "0" ] || { echo "FAIL: scenario AH pixel probe"; exit 1; }
echo "scenario AH green (title clicks open dropdowns, item clicks converge on the keyboard table, outside-click closes+consumes, toggle/switch shapes, click==keyboard element-wise, deterministic)"

# ---------------------------------------------------------------
# Scenario AI (Arc D deepening part 15): POINTER HOVER STATES - the
# `hover <x> <y>` hook injects EV_MOVE through the REAL routing; the
# Move-masked handler queues .HoverAt and on() records the position into
# the Copy mirrors. The renderer paints ONE slate tint (48,58,78) across
# three surfaces: the menu title cell (skipped while that menu is open -
# the accent fill already marks it), the tree VISIBLE row under the
# pointer, and the property field row (the edit-overlay box geometry).
# Witnesses: title-cell tint (countable, other cells clean); tree-row tint
# with the selection accent intact (selection wins - the hovered+selected
# row keeps its accent); property-row tint; gap hover paints NOTHING
# (fail-closed); open-menu title hover skips the tint; control paints zero
# tint anywhere; determinism rerun.
# ---------------------------------------------------------------
cat > "$WORK/ai_ctrl.script" <<'EOF'
select 0
EOF
cat > "$WORK/ai_title.script" <<'EOF'
select 0
hover 10 10
EOF
cat > "$WORK/ai_tree.script" <<'EOF'
select 0
hover 100 70
EOF
cat > "$WORK/ai_props.script" <<'EOF'
select 0
hover 300 100
EOF
cat > "$WORK/ai_gap.script" <<'EOF'
select 0
hover 284 300
EOF
cat > "$WORK/ai_selhover.script" <<'EOF'
select 0
hover 100 50
EOF
cat > "$WORK/ai_menuopen.script" <<'EOF'
select 0
pointer 30 10
hover 30 10
EOF
mkdir -p "$WORK/runAIctrl" "$WORK/runAItitle" "$WORK/runAItitle2" "$WORK/runAItree" "$WORK/runAIprops" "$WORK/runAIgap" "$WORK/runAIselhover" "$WORK/runAIMenuOpen"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ai_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAIctrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/aictrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ai_title.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAItitle" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/aititle.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ai_title.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAItitle2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/aititle2.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ai_tree.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAItree" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/aitree.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ai_props.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAIprops" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/aiprops.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ai_gap.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAIgap" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/aigap.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ai_selhover.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAIselhover" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/aiselhover.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ai_menuopen.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAIMenuOpen" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/aimenuopen.out" 2>&1
for f in aictrl aititle aititle2 aitree aiprops aigap aiselhover aimenuopen; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario AI $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
grep -q "^\[se] ok line=1 op=hover" "$WORK/aititle.out" || { echo "FAIL: AI hover-hook ok marker missing"; exit 1; }
# DETERMINISM: the title-hover rerun byte-identical.
cmp "$WORK/runAItitle/scene_editor.bmp" "$WORK/runAItitle2/scene_editor.bmp" || { echo "FAIL: scenario AI BMP not deterministic across runs"; exit 1; }
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(path, x, y):
    data, off, w, h, row = read_bmp(path)
    base = off + (h - 1 - y) * row
    i = base + x * 3
    return data[i + 2], data[i + 1], data[i]
def count_color(path, r, g, b, y0, y1, x0, x1):
    data, off, w, h, row = read_bmp(path)
    n = 0
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        for x in range(x0, x1):
            i = base + x * 3
            if data[i] == b and data[i + 1] == g and data[i + 2] == r:
                n += 1
    return n
HOV = (48, 58, 78)      # hover tint (render.blood HOV_*)
ACCENT = (60, 90, 160)  # selection / open-menu accent
ctrl = work + "/runAIctrl/scene_editor.bmp"
# CONTROL WITNESS: zero tint pixels ANYWHERE (hover-off paints nothing - the
# additive-witness contract at the hover layer).
c_all = count_color(ctrl, *HOV, y0=0, y1=600, x0=0, x1=960)
print("ctrl HOV total:", c_all)
assert c_all == 0, "ctrl painted hover tint (%d px - witness dead?)" % c_all
# TITLE TINT: the File cell band [0,23) x [0,20) carries the tint (the glyph
# re-stamp leaves the band mostly countable - measured ~426 of 460); the
# Edit/Run cells stay clean (only the resolved cell tints).
t_file = count_color(work + "/runAItitle/scene_editor.bmp", *HOV, y0=0, y1=20, x0=0, x1=23)
t_edit = count_color(work + "/runAItitle/scene_editor.bmp", *HOV, y0=0, y1=20, x0=23, x1=46)
t_run = count_color(work + "/runAItitle/scene_editor.bmp", *HOV, y0=0, y1=20, x0=46, x1=65)
print("title HOV px: file=%d edit=%d run=%d" % (t_file, t_edit, t_run))
assert t_file > 200, "File title cell painted no hover tint (%d px)" % t_file
assert t_edit == 0, "Edit cell tinted while hovering File (%d px - resolution wrong?)" % t_edit
assert t_run == 0, "Run cell tinted while hovering File (%d px)" % t_run
# TREE ROW TINT: row 2's band (y [68,80), x inside the panel) carries the
# tint; row 0 (the SELECTED row) keeps its accent and carries NO tint over
# it (the selection accent paints over the identical footprint - selection
# wins); the hovered row's own accent stays absent (it is not selected).
tr_row2 = count_color(work + "/runAItree/scene_editor.bmp", *HOV, y0=68, y1=80, x0=6, x1=278)
tr_row0_hov = count_color(work + "/runAItree/scene_editor.bmp", *HOV, y0=44, y1=56, x0=6, x1=278)
tr_row0_acc = count_color(work + "/runAItree/scene_editor.bmp", *ACCENT, y0=44, y1=56, x0=6, x1=278)
tr_row2_acc = count_color(work + "/runAItree/scene_editor.bmp", *ACCENT, y0=68, y1=80, x0=6, x1=278)
print("tree HOV px: row2=%d row0=%d | ACCENT: row0=%d row2=%d" % (tr_row2, tr_row0_hov, tr_row0_acc, tr_row2_acc))
assert tr_row2 > 100, "tree row 2 painted no hover tint (%d px)" % tr_row2
assert tr_row0_hov == 0, "selected row 0 painted hover tint over its accent (%d px)" % tr_row0_hov
assert tr_row0_acc > 50, "selection accent lost while hovering another row (%d px)" % tr_row0_acc
assert tr_row2_acc == 0, "hovered row 2 gained a selection accent (%d px)" % tr_row2_acc
# PROP ROW TINT: the px row's edit-overlay box geometry (x [290,630), y
# [94,106)) carries the tint under the field text.
pr_row0 = count_color(work + "/runAIprops/scene_editor.bmp", *HOV, y0=94, y1=106, x0=290, x1=630)
pr_row1 = count_color(work + "/runAIprops/scene_editor.bmp", *HOV, y0=108, y1=120, x0=290, x1=630)
print("prop HOV px: row0=%d row1=%d" % (pr_row0, pr_row1))
assert pr_row0 > 100, "property row 0 painted no hover tint (%d px)" % pr_row0
assert pr_row1 == 0, "property row 1 tinted while hovering row 0 (%d px)" % pr_row1
# GAP HOVER: the tree|props splitter gap hits NO pane - zero tint anywhere.
g_all = count_color(work + "/runAIgap/scene_editor.bmp", *HOV, y0=0, y1=600, x0=0, x1=960)
print("gap HOV total:", g_all)
assert g_all == 0, "gap hover painted tint (%d px - fail-closed broken?)" % g_all
# SELECTION-WINS: hovering the SELECTED row (row 0, y [44,56)) keeps the
# accent fully readable (the tint covers the identical footprint underneath).
sh_acc = count_color(work + "/runAIselhover/scene_editor.bmp", *ACCENT, y0=44, y1=56, x0=6, x1=278)
sh_hov = count_color(work + "/runAIselhover/scene_editor.bmp", *HOV, y0=44, y1=56, x0=6, x1=278)
print("selhover ACCENT row0=%d HOV row0=%d" % (sh_acc, sh_hov))
assert sh_acc > 50, "hovering the selected row lost the accent (%d px)" % sh_acc
assert sh_hov == 0, "hover tint shows over the selected row's accent (%d px - paint order wrong?)" % sh_hov
# OPEN-MENU SKIP: while the Edit menu is open, hovering its title keeps the
# accent fill (the open marker) and paints NO tint (hover must not
# masquerade as open state).
mo_acc = count_color(work + "/runAIMenuOpen/scene_editor.bmp", *ACCENT, y0=0, y1=20, x0=23, x1=46)
mo_hov = count_color(work + "/runAIMenuOpen/scene_editor.bmp", *HOV, y0=0, y1=20, x0=23, x1=46)
print("menuopen Edit cell ACCENT=%d HOV=%d" % (mo_acc, mo_hov))
assert mo_acc > 50, "open Edit title lost its accent fill (%d px)" % mo_acc
assert mo_hov == 0, "open Edit title painted hover tint (%d px - skip rule broken?)" % mo_hov
PYEOF
AIP_RC=$?
set -e
[ "$AIP_RC" = "0" ] || { echo "FAIL: scenario AI pixel probe"; exit 1; }
echo "scenario AI green (title/tree/prop hover tints countable, selection wins, gap fail-closed, open-menu skip, control clean, deterministic)"

# ---------------------------------------------------------------
# Scenario AJ (Arc D deepening part 16): PREVIEW RAYCAST PICKING -
# a click inside the preview pane unprojects through the preview camera
# and intersects the collision kernel's two-sided ray-triangle machinery
# against every mesh-bearing node's world-space geometry. The seed is the
# SAME hierarchy.glb the F/R scenarios import (4 nodes / 3 mesh records:
# Root, Side, Arm, Leaf in doc order). The tree's DFS pre-order puts the
# nodes at rows [Root=0, Arm=1, Leaf=2, Side=3]. Witnesses (measured-then-
# pinned against the app's own pick map): a preview click on the Side
# pyramid selects it (sel=1, the tree accent MOVES from row 0 to row 3);
# clicks on the Leaf quad and Arm pyramid select those too (rows 2/1); an
# empty-sky click keeps the pre-part-16 noview refusal form EXACTLY; the
# clicked frame differs from the control and the rerun is byte-identical
# (determinism). The pick reads the SAME (doc, meshes) the renderer does,
# so pick and paint agree by construction.
# ---------------------------------------------------------------
GLB="experiments/gltf-demo/assets/hierarchy.glb"
test -s "$GLB" || { echo "FAIL: $GLB missing"; exit 1; }
{ echo "new"; echo "importglb $PWD/$GLB"; echo "select 0"; } > "$WORK/aj_ctrl.script"
{ echo "new"; echo "importglb $PWD/$GLB"; echo "pointer 800 130"; } > "$WORK/aj_side.script"
{ echo "new"; echo "importglb $PWD/$GLB"; echo "pointer 798 68"; } > "$WORK/aj_leaf.script"
{ echo "new"; echo "importglb $PWD/$GLB"; echo "pointer 738 158"; } > "$WORK/aj_arm.script"
{ echo "new"; echo "importglb $PWD/$GLB"; echo "pointer 700 100"; } > "$WORK/aj_miss.script"
mkdir -p "$WORK/runAJctrl" "$WORK/runAJside" "$WORK/runAJleaf" "$WORK/runAJarm" "$WORK/runAJmiss" "$WORK/runAJside2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/aj_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAJctrl" "$APP" > "$WORK/ajc.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/aj_side.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAJside" "$APP" > "$WORK/ajs.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/aj_leaf.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAJleaf" "$APP" > "$WORK/ajl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/aj_arm.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAJarm" "$APP" > "$WORK/aja.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/aj_miss.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAJmiss" "$APP" > "$WORK/ajm.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/aj_side.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAJside2" "$APP" > "$WORK/ajs2.out" 2>&1
for f in ajc ajs ajl aja ajm ajs2; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario AJ $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# Pick markers (element-wise): Side/Leaf/Arm selections + the miss refusal.
grep -q "^\[se] click preview sel=1 x=800 y=130" "$WORK/ajs.out" || { echo "FAIL: AJ side-pick marker missing"; exit 1; }
grep -q "sel=1" "$WORK/ajs.out" || { echo "FAIL: AJ side-pick final sel missing"; exit 1; }
grep -q "^\[se] click preview sel=3 x=798 y=68" "$WORK/ajl.out" || { echo "FAIL: AJ leaf-pick marker missing"; exit 1; }
grep -q "^\[se] click preview sel=2 x=738 y=158" "$WORK/aja.out" || { echo "FAIL: AJ arm-pick marker missing"; exit 1; }
grep -q "^\[se] refused op=click x=700 y=100 reason=noview" "$WORK/ajm.out" || { echo "FAIL: AJ miss noview refusal missing"; exit 1; }
# Motion: each clicked BMP differs from the control...
cmp -s "$WORK/runAJctrl/scene_editor.bmp" "$WORK/runAJside/scene_editor.bmp" && { echo "FAIL: AJ side click changed nothing (witness dead?)"; exit 1; }
cmp -s "$WORK/runAJctrl/scene_editor.bmp" "$WORK/runAJleaf/scene_editor.bmp" && { echo "FAIL: AJ leaf click changed nothing (witness dead?)"; exit 1; }
cmp -s "$WORK/runAJctrl/scene_editor.bmp" "$WORK/runAJarm/scene_editor.bmp" && { echo "FAIL: AJ arm click changed nothing (witness dead?)"; exit 1; }
# ...and the side-click rerun is BYTE-IDENTICAL (determinism).
cmp "$WORK/runAJside/scene_editor.bmp" "$WORK/runAJside2/scene_editor.bmp" || { echo "FAIL: scenario AJ BMP not deterministic across runs"; exit 1; }
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def count_color(path, r, g, b, y0, y1, x0, x1):
    data, off, w, h, row = read_bmp(path)
    n = 0
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        for x in range(x0, x1):
            i = base + x * 3
            if data[i] == b and data[i + 1] == g and data[i + 2] == r:
                n += 1
    return n
ACCENT = (60, 90, 160)     # tree selection accent (se_r_tree's ACC band)
ctrl = work + "/runAJctrl/scene_editor.bmp"
side = work + "/runAJside/scene_editor.bmp"
leaf = work + "/runAJleaf/scene_editor.bmp"
arm  = work + "/runAJarm/scene_editor.bmp"
# TREE ROWS (DFS pre-order): Root=0 (y44-56), Arm=1 (y56-68), Leaf=2
# (y68-80), Side=3 (y80-92). Control selects Root (row 0); the Side pick
# moves the accent to row 3; the Leaf pick to row 2; the Arm pick to row 1.
# Measured: ctrl row0=3206; side row3=3228 (rows 0-2 zero); leaf row2; arm
# row1 - the thresholds stay well above the glyph-overlap floor.
c_row0 = count_color(ctrl, *ACCENT, y0=44, y1=56, x0=6, x1=278)
c_row3 = count_color(ctrl, *ACCENT, y0=80, y1=92, x0=6, x1=278)
s_row0 = count_color(side, *ACCENT, y0=44, y1=56, x0=6, x1=278)
s_row3 = count_color(side, *ACCENT, y0=80, y1=92, x0=6, x1=278)
l_row0 = count_color(leaf, *ACCENT, y0=44, y1=56, x0=6, x1=278)
l_row2 = count_color(leaf, *ACCENT, y0=68, y1=80, x0=6, x1=278)
a_row0 = count_color(arm, *ACCENT, y0=44, y1=56, x0=6, x1=278)
a_row1 = count_color(arm, *ACCENT, y0=56, y1=68, x0=6, x1=278)
print("AJ accent px: ctrl(row0=%d,row3=%d) side(row0=%d,row3=%d) leaf(row0=%d,row2=%d) arm(row0=%d,row1=%d)" % (c_row0, c_row3, s_row0, s_row3, l_row0, l_row2, a_row0, a_row1))
assert c_row0 > 50, "ctrl painted no accent on row 0 (control witness dead?)"
assert c_row3 == 0, "ctrl painted accent on row 3 (%d px)" % c_row3
assert s_row3 > 50, "side pick painted no accent on row 3 (pick motion dead?)"
assert s_row0 == 0, "side pick kept accent on row 0 (%d px - accent did not move?)" % s_row0
assert l_row2 > 50, "leaf pick painted no accent on row 2 (%d px)" % l_row2
assert l_row0 == 0, "leaf pick kept accent on row 0 (%d px)" % l_row0
assert a_row1 > 50, "arm pick painted no accent on row 1 (%d px)" % a_row1
assert a_row0 == 0, "arm pick kept accent on row 0 (%d px)" % a_row0
PYEOF
AJ_RC=$?
set -e
[ "$AJ_RC" = "0" ] || { echo "FAIL: scenario AJ pixel probe"; exit 1; }
echo "scenario AJ green (preview raycast pick selects Side/Leaf/Arm, tree accent moves to the picked row, empty-sky noview refusal preserved, control clean, deterministic)"

# ---------------------------------------------------------------
# Scenario AK (Arc D deepening part 16): WHEEL SCROLL - the editor's
# overflowing lists become navigable. THE WHEEL VERDICT (investigated):
# pkg/ui v0.0.28's mac shell pushes EV_SCROLL (kind 6) from
# NSEventTypeScrollWheel (shell_mac.m:3699) with a preceding EV_MOVE
# position ping, window/core.blood decodes it into InputKind.Wheel
# (viewport sign, +dy = scroll down), and step.blood's wheel probe
# delivers it to on_input_masked handlers covering InputMask.Flag.Wheel -
# so the editor's image-node mask grew the Wheel flag and the `scroll
# <x> <y> <dy16>` hook injects EV_MOVE+EV_SCROLL through the REAL routing
# (the mac shell's own cadence). The seed carries ONE node with an 8-track
# clip (TL_MAX_ROWS=7 -> one row of overflow) and 30 inspector props (the
# property column overflows the panel). Witnesses: a timeline wheel-down
# scrolls the row window (the active-channel row highlight - track 0's "px"
# - leaves the band: countable (40,52,84) px go to ZERO), the clamp holds
# (a second down keeps tl=1), wheel-up restores (tl=0), and the property
# wheel prints the applied offset + cap (props=2 max=8); the scrolled frame
# differs from the control and the rerun is byte-identical.
# ---------------------------------------------------------------
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
def skey(t, v):
    return {"t": t, "v": v}
def node(name, parent, px, py, pz):
    return {"name": name, "parent": parent, "px": px, "py": py, "pz": pz, "qx": 0.0, "qy": 0.0, "qz": 0.0, "qw": 1.0, "has_body": False, "body_half": 0.5, "body_grav": 1.0, "body_trigger": False, "lc_flags": 0, "mesh": -1}
# 8 tracks (one past the painted cap of 7) + 30 inspector props. The channels
# stay inside the scalar whitelist {px,py,pz} so the document VALIDATES (the
# validator gates scalar channels, not duplicates): track 0's "px" is the
# active channel (se_anim_active_chan falls back to tracks[0]) and is UNIQUE
# among the 8, so one wheel-down scrolls it out of the band - the binary
# highlight witness below.
channels = ["px", "py", "pz", "py", "pz", "py", "pz", "py"]
tracks = [{"channel": c, "keys": [skey(0.0, 0.0), skey(2.0, 1.0)], "qkeys": []} for c in channels]
props = [{"node": 0, "key": "p%d" % i, "value": float(i)} for i in range(30)]
doc = {
    "version": 3,
    "nodes": [node("A", "", 0.0, 0.0, 0.0)],
    "statics": [],
    "boxes": [],
    "name": "",
    "notes": "",
    "props": props,
    "anims": [{"node": "A", "name": "walk", "duration": 2.0, "is_loop": False, "tracks": tracks}]
}
with open(work + "/seed_ak.json", "w") as f:
    json.dump(doc, f, separators=(",", ":"))
print("seed_ak.json written (1 node + 8-track clip + 30 props)")
PYEOF
{ echo "select 0"; } > "$WORK/ak_ctrl.script"
{ echo "select 0"; echo "scroll 800 400 640"; } > "$WORK/ak_scroll.script"
{ echo "select 0"; echo "scroll 800 400 640"; echo "scroll 800 400 640"; echo "scroll 800 400 -640"; echo "scroll 400 300 640"; } > "$WORK/ak_clamp.script"
mkdir -p "$WORK/runAKctrl" "$WORK/runAKscroll" "$WORK/runAKclamp" "$WORK/runAKscroll2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ak_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAKctrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ak.json" "$APP" > "$WORK/akc.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ak_scroll.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAKscroll" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ak.json" "$APP" > "$WORK/aks.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ak_clamp.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAKclamp" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ak.json" "$APP" > "$WORK/akcl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ak_scroll.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAKscroll2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ak.json" "$APP" > "$WORK/aks2.out" 2>&1
for f in akc aks akcl aks2; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario AK $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# Scroll markers (element-wise): the timeline window moves, clamps, restores;
# the property window prints the applied offset + cap.
grep -q "^\[se] scroll tl=1 max=1" "$WORK/aks.out" || { echo "FAIL: AK timeline-scroll marker missing"; exit 1; }
grep -q "^\[se] scroll tl=1 max=1" "$WORK/akcl.out" || { echo "FAIL: AK clamp marker missing"; exit 1; }
grep -q "^\[se] scroll tl=0 max=1" "$WORK/akcl.out" || { echo "FAIL: AK scroll-up restore marker missing"; exit 1; }
grep -q "^\[se] scroll props=2 max=8" "$WORK/akcl.out" || { echo "FAIL: AK props-scroll marker missing"; exit 1; }
# Motion: the scrolled frame differs from the control...
cmp -s "$WORK/runAKctrl/scene_editor.bmp" "$WORK/runAKscroll/scene_editor.bmp" && { echo "FAIL: AK scroll changed nothing (witness dead?)"; exit 1; }
# ...and the rerun is BYTE-IDENTICAL (determinism).
cmp "$WORK/runAKscroll/scene_editor.bmp" "$WORK/runAKscroll2/scene_editor.bmp" || { echo "FAIL: scenario AK BMP not deterministic across runs"; exit 1; }
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def count_color(path, r, g, b, y0, y1, x0, x1):
    data, off, w, h, row = read_bmp(path)
    n = 0
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        for x in range(x0, x1):
            i = base + x * 3
            if data[i] == b and data[i + 1] == g and data[i + 2] == r:
                n += 1
    return n
ROWHL = (40, 52, 84)       # timeline active-row highlight (se_r_timeline pass 1)
ctrl = work + "/runAKctrl/scene_editor.bmp"
scroll = work + "/runAKscroll/scene_editor.bmp"
# ACTIVE-ROW HIGHLIGHT WITNESS: the active channel defaults to track 0's "px"
# (se_anim_active_chan falls back to tracks[0]); at scroll=0 the highlight
# paints row 0's band (y 396..418). One wheel-down scrolls the window to
# tracks 1-7, so "px" leaves the band and the highlight DISAPPEARS entirely
# (countable px go to ZERO - the binary motion witness). Row band y 396..548,
# x inside the timeline pane (642..954).
c_hl = count_color(ctrl, *ROWHL, y0=396, y1=548, x0=642, x1=954)
s_hl = count_color(scroll, *ROWHL, y0=396, y1=548, x0=642, x1=954)
print("AK row-highlight px: ctrl=%d scrolled=%d" % (c_hl, s_hl))
assert c_hl > 50, "ctrl painted no active-row highlight (control witness dead?)"
assert s_hl == 0, "scrolled frame kept the active-row highlight (%d px - window did not move?)" % s_hl
PYEOF
AK_RC=$?
set -e
[ "$AK_RC" = "0" ] || { echo "FAIL: scenario AK pixel probe"; exit 1; }
echo "scenario AK green (timeline wheel-scroll moves the row window - active highlight leaves the band, clamp holds, wheel-up restores, props wheel prints offset+cap, control clean, deterministic)"

# ---------------------------------------------------------------
# Scenario AL (Arc D deepening part 17): PREVIEW-HOVER HIGHLIGHT - hovering
# the preview pane overlays the hovered mesh node's wireframe (the R136
# deferral's edge-overlay treatment). Same hierarchy.glb seed as AJ: Side at
# doc index 1 (tree row 3), Arm at doc index 2 (row 1), Leaf at 3 (row 2).
# The hover coordinates are AJ's pick witnesses (800,130 = Side, 738,158 =
# Arm, 700,100 = empty sky), so the highlight resolves to EXACTLY the node a
# click there would select (se_hover_node delegates to se_pick_node verbatim).
# Witnesses: the wireframe appears on the Side hover (countable HGH region +
# the two pinned projection pixels), the sky hover paints NOTHING, the
# hover-off state (Side then sky) reverts BYTE-IDENTICALLY to the sky-only
# frame, the region MOVES between nodes (Side vs Arm bboxes differ), no
# highlight pixel lands outside the sub-buffer rect, the control is clean,
# and the rerun is byte-identical (determinism).
# ---------------------------------------------------------------
GLB="experiments/gltf-demo/assets/hierarchy.glb"
test -s "$GLB" || { echo "FAIL: $GLB missing"; exit 1; }
{ echo "new"; echo "importglb $PWD/$GLB"; echo "select 0"; } > "$WORK/al_ctrl.script"
{ echo "new"; echo "importglb $PWD/$GLB"; echo "select 0"; echo "hover 800 130"; } > "$WORK/al_side.script"
{ echo "new"; echo "importglb $PWD/$GLB"; echo "select 0"; echo "hover 700 100"; } > "$WORK/al_sky.script"
{ echo "new"; echo "importglb $PWD/$GLB"; echo "select 0"; echo "hover 738 158"; } > "$WORK/al_arm.script"
{ echo "new"; echo "importglb $PWD/$GLB"; echo "select 0"; echo "hover 800 130"; echo "hover 700 100"; } > "$WORK/al_off.script"
mkdir -p "$WORK/runALctrl" "$WORK/runALside" "$WORK/runALsky" "$WORK/runALarm" "$WORK/runALoff" "$WORK/runALside2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/al_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runALctrl" "$APP" > "$WORK/alctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/al_side.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runALside" "$APP" > "$WORK/als.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/al_sky.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runALsky" "$APP" > "$WORK/alsky.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/al_arm.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runALarm" "$APP" > "$WORK/ala.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/al_off.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runALoff" "$APP" > "$WORK/alo.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/al_side.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runALside2" "$APP" > "$WORK/als2.out" 2>&1
for f in alctrl als alsky ala alo als2; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario AL $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# Hover-hook markers (element-wise): the Side hover routes ok at line 3; the
# hover-off run routes BOTH hovers ok (lines 3 and 4).
grep -q "^\[se] ok line=3 op=hover" "$WORK/als.out" || { echo "FAIL: AL side-hover ok marker missing"; exit 1; }
grep -q "^\[se] ok line=3 op=hover" "$WORK/alo.out" || { echo "FAIL: AL off-run first-hover marker missing"; exit 1; }
grep -q "^\[se] ok line=4 op=hover" "$WORK/alo.out" || { echo "FAIL: AL off-run second-hover marker missing"; exit 1; }
# Motion: the Side-hover frame differs from the control...
cmp -s "$WORK/runALctrl/scene_editor.bmp" "$WORK/runALside/scene_editor.bmp" && { echo "FAIL: AL side hover changed nothing (witness dead?)"; exit 1; }
# ...the hover-off state reverts BYTE-IDENTICALLY to the sky-only frame (the
# highlight disappears exactly - no residue)...
cmp "$WORK/runALsky/scene_editor.bmp" "$WORK/runALoff/scene_editor.bmp" || { echo "FAIL: AL hover-off did not revert byte-identically to sky-only"; exit 1; }
# ...and the Side-hover rerun is BYTE-IDENTICAL (determinism).
cmp "$WORK/runALside/scene_editor.bmp" "$WORK/runALside2/scene_editor.bmp" || { echo "FAIL: scenario AL BMP not deterministic across runs"; exit 1; }
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def count_color(path, r, g, b, y0, y1, x0, x1):
    data, off, w, h, row = read_bmp(path)
    n = 0
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        for x in range(x0, x1):
            i = base + x * 3
            if data[i] == b and data[i + 1] == g and data[i + 2] == r:
                n += 1
    return n
def px(path, x, y):
    data, off, w, h, row = read_bmp(path)
    base = off + (h - 1 - y) * row
    i = base + x * 3
    return data[i + 2], data[i + 1], data[i]
def bbox_color(path, r, g, b, y0, y1, x0, x1):
    data, off, w, h, row = read_bmp(path)
    xs = []
    ys = []
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        for x in range(x0, x1):
            i = base + x * 3
            if data[i] == b and data[i + 1] == g and data[i + 2] == r:
                xs.append(x)
                ys.append(y)
    if not xs:
        return None
    return (min(xs), min(ys), max(xs), max(ys))
HGH = (0, 255, 0)  # hover-highlight green (render.blood HGH_*)
ctrl = work + "/runALctrl/scene_editor.bmp"
side = work + "/runALside/scene_editor.bmp"
sky  = work + "/runALsky/scene_editor.bmp"
arm  = work + "/runALarm/scene_editor.bmp"
off  = work + "/runALoff/scene_editor.bmp"
# CONTROL WITNESS: zero highlight pixels ANYWHERE (hover-off paints nothing -
# the additive-witness contract at the highlight layer).
c_all = count_color(ctrl, *HGH, y0=0, y1=600, x0=0, x1=960)
print("ctrl HGH total:", c_all)
assert c_all == 0, "ctrl painted highlight (%d px - witness dead?)" % c_all
# SIDE WITNESS: the Side pyramid's wireframe is a countable region inside the
# preview pane (sub-buffer rect x [644,952) y [28,316)); measured 462 px, the
# threshold stays well above the floor. CONTAINMENT: the whole-window count
# equals the in-pane count (no stray pixel outside the canvas region - the
# projection's range-check guarantee at the pixel level).
s_pane = count_color(side, *HGH, y0=28, y1=316, x0=644, x1=952)
s_all = count_color(side, *HGH, y0=0, y1=600, x0=0, x1=960)
print("side HGH px: pane=%d all=%d" % (s_pane, s_all))
assert s_pane > 200, "side hover painted no highlight region (%d px)" % s_pane
assert s_all == s_pane, "highlight pixels outside the sub-buffer rect (%d vs %d)" % (s_all, s_pane)
# PINNED PROJECTION PIXELS (measured-then-pinned; the projection chain is
# independently oracle-pinned by se_preview_proj's tests):
#   (798,172) - the dyadic-exact axis/base pixel: the pyramid's base square
#     lies in the world XZ plane (y=0), which the camera views EDGE-ON, so
#     every base vertex projects to sy = 28 + 0.5*288 = 172 EXACTLY, and the
#     base line spans the screen-center column (798 = 644 + 0.5*308).
#   (768,130) - an apex-edge pixel: the left-front silhouette edge runs from
#     the base corner (741,172) to the apex (798,84); Bresenham at y=130
#     crosses x = 741 + (42/88)*57 ~ 768. Its neighbors (766,130)/(770,130)
#     are scene pixels (preview backdrop / shaded mesh), keeping the pin an
#     isolated 1px witness.
assert px(side, 798, 172) == HGH, "axis/base pin (798,172) not highlighted in side frame"
assert px(side, 768, 130) == HGH, "apex-edge pin (768,130) not highlighted in side frame"
assert px(ctrl, 798, 172) != HGH, "control frame highlights the axis/base pin (leak?)"
assert px(ctrl, 768, 130) != HGH, "control frame highlights the apex-edge pin (leak?)"
# SKY WITNESS: hovering empty sky resolves to no node - zero highlight pixels.
k_all = count_color(sky, *HGH, y0=0, y1=600, x0=0, x1=960)
o_all = count_color(off, *HGH, y0=0, y1=600, x0=0, x1=960)
print("sky HGH total:", k_all, "off HGH total:", o_all)
assert k_all == 0, "sky hover painted highlight (%d px - fail-closed broken?)" % k_all
assert o_all == 0, "hover-off state kept highlight pixels (%d px - revert broken?)" % o_all
# REGION-SHIFT WITNESS: the highlight FOLLOWS THE PICK - the Side and Arm
# frames carry highlight regions with DIFFERENT bounding boxes (the wireframe
# moves between nodes as the hover position moves).
b_side = bbox_color(side, *HGH, y0=28, y1=316, x0=644, x1=952)
b_arm_box = bbox_color(arm, *HGH, y0=28, y1=316, x0=644, x1=952)
a_pane = count_color(arm, *HGH, y0=28, y1=316, x0=644, x1=952)
print("side bbox:", b_side, "arm bbox:", b_arm_box, "arm px:", a_pane)
assert a_pane > 200, "arm hover painted no highlight region (%d px)" % a_pane
assert b_side is not None and b_arm_box is not None, "missing highlight bbox"
assert b_side != b_arm_box, "Side and Arm highlight bboxes identical (%s - highlight did not follow the pick?)" % (b_side,)
PYEOF
AL_RC=$?
set -e
[ "$AL_RC" = "0" ] || { echo "FAIL: scenario AL pixel probe"; exit 1; }
# MID-PLAY PHASE: pin the pose-following choice (the highlight follows the
# DOCUMENT's authored pose, consistent with picking - NOT the instance). The
# seed normalizes Side's stored px to 0 (setfield), adds a move clip driving
# px 0->4 over 2s, plays, and steps 30 ticks (t~0.5s -> the INSTANCE sits
# ~1 world unit right of the authored pose). The hover then resolves against
# the DOCUMENT (se_pick_node reads the stored transform - anim keys never
# touch it), so the wireframe must stay EXACTLY at the static frame's position
# while the instance rendering has visibly diverged. Measured-then-pinned:
# the wireframe is pixel-set-identical to the static frame's (same document
# pose); 290 wireframe px sit left of ALL instance geometry and 4892 instance
# px sit right of the wireframe (thresholds keep a wide margin below both).
{ echo "new"; echo "importglb $PWD/$GLB"; echo "select 0"; echo "setfield 1 px 0"; echo "animadd Side move 2.0 0"; echo "animkey Side move px 0.0 0.0"; echo "animkey Side move px 2.0 4.0"; echo "play"; echo "playstep 30"; echo "hover 770 160"; } > "$WORK/al_play.script"
{ echo "new"; echo "importglb $PWD/$GLB"; echo "select 0"; echo "setfield 1 px 0"; echo "animadd Side move 2.0 0"; echo "animkey Side move px 0.0 0.0"; echo "animkey Side move px 2.0 4.0"; echo "play"; echo "playstep 30"; } > "$WORK/al_playctrl.script"
mkdir -p "$WORK/runALplay" "$WORK/runALplayctrl" "$WORK/runALplay2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/al_play.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runALplay" "$APP" > "$WORK/alplay.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/al_playctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runALplayctrl" "$APP" > "$WORK/alplayctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/al_play.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runALplay2" "$APP" > "$WORK/alplay2.out" 2>&1
for f in alplay alplayctrl alplay2; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario AL mid-play $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# Mid-play markers: play started (mesh-only doc, bodies=0), the step ran, and
# the hover routed ok DURING play (view-only - the R135 no-lock precedent).
grep -q "^\[se] play started nodes=4 bodies=0" "$WORK/alplay.out" || { echo "FAIL: AL mid-play start marker missing"; exit 1; }
grep -q "^\[se] ok line=8 op=playstep" "$WORK/alplay.out" || { echo "FAIL: AL mid-play playstep marker missing"; exit 1; }
grep -q "^\[se] ok line=9 op=hover" "$WORK/alplay.out" || { echo "FAIL: AL mid-play hover marker missing"; exit 1; }
# Motion: the mid-play hovered frame differs from the mid-play no-hover frame
# (the instance rendering is present and the hover adds the wireframe)...
cmp -s "$WORK/runALplayctrl/scene_editor.bmp" "$WORK/runALplay/scene_editor.bmp" && { echo "FAIL: AL mid-play hover changed nothing (witness dead?)"; exit 1; }
# ...and the mid-play rerun is BYTE-IDENTICAL (determinism).
cmp "$WORK/runALplay/scene_editor.bmp" "$WORK/runALplay2/scene_editor.bmp" || { echo "FAIL: scenario AL mid-play BMP not deterministic across runs"; exit 1; }
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def hgh_set(path):
    data, off, w, h, row = read_bmp(path)
    s = set()
    for y in range(28, 316):
        base = off + (h - 1 - y) * row
        for x in range(644, 952):
            i = base + x * 3
            if data[i] == 0 and data[i + 1] == 255 and data[i + 2] == 0:
                s.add((x, y))
    return s
def count_color(path, r, g, b, y0, y1, x0, x1):
    data, off, w, h, row = read_bmp(path)
    n = 0
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        for x in range(x0, x1):
            i = base + x * 3
            if data[i] == b and data[i + 1] == g and data[i + 2] == r:
                n += 1
    return n
side = work + "/runALside/scene_editor.bmp"
play = work + "/runALplay/scene_editor.bmp"
playctrl = work + "/runALplayctrl/scene_editor.bmp"
# POSE-FOLLOWING PIN: the mid-play wireframe is PIXEL-SET-IDENTICAL to the
# static frame's (the document pose is play-invariant - the overlay followed
# the document, not the shifted instance). An instance-following highlight
# would sit on the animated geometry instead (bbox shifted ~+70px right).
hs = hgh_set(side)
hp = hgh_set(play)
print("mid-play HGH set == static HGH set:", hp == hs, "(%d px)" % len(hp))
assert len(hp) > 200, "mid-play hover painted no wireframe (%d px)" % len(hp)
assert hp == hs, "mid-play wireframe diverged from the static document-pose wireframe (instance-following?)"
# NO-HOVER MID-PLAY: zero highlight pixels (the overlay stays hover-gated
# during play - view-only, no lock concern).
pc = count_color(playctrl, 0, 255, 0, y0=0, y1=600, x0=0, x1=960)
print("mid-play no-hover HGH total:", pc)
assert pc == 0, "mid-play no-hover frame painted highlight (%d px)" % pc
# DIVERGENCE WITNESSES (measured: 290 / 4892, thresholds keep margin): wireframe
# pixels left of ALL instance geometry (the overlay occupies space the instance
# has vacated) AND instance pixels right of the wireframe (the instance moved).
BG = (12, 13, 18)
data, off, w, h, row = read_bmp(play)
shaded_xs = []
for y in range(28, 316):
    base = off + (h - 1 - y) * row
    for x in range(644, 952):
        i = base + x * 3
        p = (data[i + 2], data[i + 1], data[i])
        if p != BG and p != (0, 255, 0):
            shaded_xs.append(x)
sx_min = min(shaded_xs)
hx_max = max(x for (x, y) in hp)
doc_side = sum(1 for (x, y) in hp if x < sx_min)
inst_side = sum(1 for x in shaded_xs if x > hx_max)
print("doc-side wireframe px (x < %d): %d | instance px beyond wireframe (x > %d): %d" % (sx_min, doc_side, hx_max, inst_side))
assert doc_side > 100, "wireframe did not extend into instance-free space (%d px - pose-following unproven?)" % doc_side
assert inst_side > 100, "instance rendering did not diverge past the wireframe (%d px)" % inst_side
PYEOF
ALP_RC=$?
set -e
[ "$ALP_RC" = "0" ] || { echo "FAIL: scenario AL mid-play pixel probe"; exit 1; }
echo "scenario AL green (preview-hover wireframe appears on mesh hover with pinned projection pixels, sky paints nothing, hover-off reverts byte-identically, region follows the pick between nodes, containment holds, mid-play wireframe stays at the document pose while the instance diverges, control clean, deterministic)"

# ---------------------------------------------------------------
# Scenario AM (Arc D deepening part 18): BLEND-WINDOW EDGE DRAGGING - the
# violet shade's edges become direct drag targets. The handle-edit mode ('h')
# arms the timeline surface; a press on a shade EDGE BAND grabs that edge
# (nearest-edge-wins, half-open y band); the drag moves the grabbed edge while
# the OTHER edge anchors (the Godot edge convention) and commits at gesture-END
# through se_blend_edit (ONE snapshot per gesture). Witnesses: the saved
# document carries the edited window element-wise, undo restores the prior
# window byte-exactly, the shade region MOVES in the BMP (violet-count probes
# at the old/new edge bands), the END-edge drag shrinks the window the mirrored
# way, the fine-grained multi-line form edits identically, determinism rerun.
# ---------------------------------------------------------------
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
def skey(t, v):
    return {"t": t, "v": v}
def node(name, parent, px, py, pz):
    return {"name": name, "parent": parent, "px": px, "py": py, "pz": pz, "qx": 0.0, "qy": 0.0, "qz": 0.0, "qw": 1.0, "has_body": False, "body_half": 0.5, "body_grav": 1.0, "body_trigger": False, "lc_flags": 0, "mesh": -1}
doc = {
    "version": 3,
    "nodes": [node("Root", "", 0.0, 0.0, 0.0)],
    "statics": [], "boxes": [], "name": "", "notes": "", "props": [],
    "anims": [
        {"node": "Root", "name": "alpha", "duration": 2.0, "is_loop": False,
         "tracks": [{"channel": "px", "keys": [skey(0.0, 0.0), skey(2.0, 4.0)], "qkeys": []},
                    {"channel": "py", "keys": [skey(0.0, 1.0), skey(2.0, 1.0)], "qkeys": []}]},
        {"node": "Root", "name": "beta", "duration": 2.0, "is_loop": False,
         "tracks": [{"channel": "px", "keys": [skey(0.0, 4.0), skey(2.0, 0.0)], "qkeys": []},
                    {"channel": "py", "keys": [skey(0.0, 1.0), skey(2.0, 1.0)], "qkeys": []}]}
    ],
    "blends": [{"node": "Root", "clip_a": "alpha", "clip_b": "beta", "start": 0.5, "duration": 1.0}]
}
with open(work + "/seed_am.json", "w") as f:
    json.dump(doc, f, separators=(",", ":"))
print("seed_am.json written (Root + alpha/beta clips + blend window [0.5, 1.5])")
PYEOF
cat > "$WORK/am_ctrl.script" <<'EOF'
select 0
animseek 0
key 104
EOF
cat > "$WORK/am_drag.script" <<'EOF'
select 0
animseek 0
key 104
drag 742 400 810 400
save AM_EDITED
EOF
cat > "$WORK/am_undo.script" <<'EOF'
select 0
animseek 0
key 104
drag 742 400 810 400
undo
save AM_UNDONE
EOF
cat > "$WORK/am_end.script" <<'EOF'
select 0
animseek 0
key 104
drag 878 400 810 400
save AM_END
EOF
cat > "$WORK/am_fine.script" <<'EOF'
select 0
animseek 0
key 104
dragdown 742 400
dragmove 810 400
dragup 810 400
save AM_FINE
EOF
# Placeholder -> absolute path substitution (the scenario A idiom).
sed -i '' "s|AM_EDITED|$WORK/runAMdrag/AM_EDITED|" "$WORK/am_drag.script" 2>/dev/null || sed -i "s|AM_EDITED|$WORK/runAMdrag/AM_EDITED|" "$WORK/am_drag.script"
sed -i '' "s|AM_UNDONE|$WORK/runAMundo/AM_UNDONE|" "$WORK/am_undo.script" 2>/dev/null || sed -i "s|AM_UNDONE|$WORK/runAMundo/AM_UNDONE|" "$WORK/am_undo.script"
sed -i '' "s|AM_END|$WORK/runAMend/AM_END|" "$WORK/am_end.script" 2>/dev/null || sed -i "s|AM_END|$WORK/runAMend/AM_END|" "$WORK/am_end.script"
sed -i '' "s|AM_FINE|$WORK/runAMfine/AM_FINE|" "$WORK/am_fine.script" 2>/dev/null || sed -i "s|AM_FINE|$WORK/runAMfine/AM_FINE|" "$WORK/am_fine.script"
mkdir -p "$WORK/runAMctrl" "$WORK/runAMdrag" "$WORK/runAMundo" "$WORK/runAMend" "$WORK/runAMdrag2" "$WORK/runAMfine"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/am_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAMctrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_am.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/amctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/am_drag.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAMdrag" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_am.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/amdrag.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/am_undo.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAMundo" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_am.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/amundo.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/am_end.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAMend" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_am.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/amend.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/am_drag.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAMdrag2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_am.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/amdrag2.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/am_fine.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAMfine" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_am.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/amfine.out" 2>&1
for f in amctrl amdrag amundo amend amdrag2 amfine; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario AM $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# The grab resolved the PAINTED shade edge under the press (START edge of the
# alpha->beta window) and the commit moved start 0.5 -> 1 with the end anchored
# at 1.5 (duration 1 -> 0.5).
grep -q "^\[se] drag start kind=blendedge node=Root clips=alpha/beta edge=start" "$WORK/amdrag.out" || { echo "FAIL: AM blend-edge grab marker missing"; exit 1; }
grep -q "^\[se] drag end kind=blendedge node=Root clips=alpha/beta edge=start" "$WORK/amdrag.out" || { echo "FAIL: AM blend-edge commit marker missing"; exit 1; }
# The edited window persists ELEMENT-WISE in the saved document (start 1,
# duration 0.5; the ease rides unchanged - linear emits no ease field).
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
d = json.load(open(work + "/runAMdrag/AM_EDITED"))
bl = d["blends"][0]
assert bl["node"] == "Root" and bl["clip_a"] == "alpha" and bl["clip_b"] == "beta", "blend triple drifted: %s" % (bl,)
assert bl["start"] == 1.0, "START-edge drag did not move start to 1.0: %s" % (bl["start"],)
assert bl["duration"] == 0.5, "START-edge drag did not anchor the end (duration != 0.5): %s" % (bl["duration"],)
assert "ease" not in bl, "linear blend emitted an ease field (omit_empty broken): %s" % (bl,)
# UNDO CASCADE: the pre-drag window restores byte-for-byte.
u = json.load(open(work + "/runAMundo/AM_UNDONE"))
bu = u["blends"][0]
assert bu["start"] == 0.5 and bu["duration"] == 1.0, "undo did not restore the prior window: %s" % (bu,)
# END-edge drag: the END edge moves (start anchors) - window [0.5, 1.0].
e = json.load(open(work + "/runAMend/AM_END"))
be = e["blends"][0]
assert be["start"] == 0.5, "END-edge drag moved the start (should anchor): %s" % (be["start"],)
assert be["duration"] == 0.5, "END-edge drag did not shrink the duration to 0.5: %s" % (be["duration"],)
# The fine-grained multi-line form edits IDENTICALLY (same window shape).
f = json.load(open(work + "/runAMfine/AM_FINE"))
bf = f["blends"][0]
assert bf["start"] == 1.0 and bf["duration"] == 0.5, "fine-form blend edit differs: %s" % (bf,)
print("am json witnesses ok (start-edge [1,0.5], undo [0.5,1], end-edge [0.5,0.5], fine [1,0.5])")
PYEOF
AMP_RC=$?
set -e
[ "$AMP_RC" = "0" ] || { echo "FAIL: scenario AM json witness"; exit 1; }
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def count_color(path, r, g, b, y0, y1, x0, x1):
    data, off, w, h, row = read_bmp(path)
    n = 0
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        for x in range(x0, x1):
            i = base + x * 3
            if data[i] == b and data[i + 1] == g and data[i + 2] == r:
                n += 1
    return n
BLEND = (120, 70, 200)  # blend-window shade violet (render.blood BLEND_*)
ctrl = work + "/runAMctrl/scene_editor.bmp"
dr = work + "/runAMdrag/scene_editor.bmp"
en = work + "/runAMend/scene_editor.bmp"
# SHADE-MOVE WITNESS (START edge): the control shade spans [742, 878); after the
# START-edge drag it spans [810, 878). The left band [742, 810) is FULL in the
# control and EMPTY after; the right band [810, 878) stays shaded in both.
c_left = count_color(ctrl, *BLEND, y0=396, y1=438, x0=742, x1=810)
d_left = count_color(dr, *BLEND, y0=396, y1=438, x0=742, x1=810)
c_right = count_color(ctrl, *BLEND, y0=396, y1=438, x0=810, x1=878)
d_right = count_color(dr, *BLEND, y0=396, y1=438, x0=810, x1=878)
print("am blend px: left ctrl=%d drag=%d | right ctrl=%d drag=%d" % (c_left, d_left, c_right, d_right))
assert c_left > 100, "control shade left band empty (shading inert?)"
assert d_left == 0, "START-edge drag kept the old shade left band (%d)" % d_left
assert c_right > 100 and d_right > 100, "anchored shade right band missing (ctrl=%d drag=%d)" % (c_right, d_right)
# END-edge mirror: the control shade [742, 878) shrinks to [742, 810) - the
# RIGHT band [810, 878) empties, the LEFT band [742, 810) stays.
e_right = count_color(en, *BLEND, y0=396, y1=438, x0=810, x1=878)
e_left = count_color(en, *BLEND, y0=396, y1=438, x0=742, x1=810)
print("am end-edge px: left=%d right=%d" % (e_left, e_right))
assert e_right == 0, "END-edge drag kept the old shade right band (%d)" % e_right
assert e_left > 100, "END-edge drag lost the anchored left band (%d)" % e_left
PYEOF
AMQ_RC=$?
set -e
[ "$AMQ_RC" = "0" ] || { echo "FAIL: scenario AM pixel probe"; exit 1; }
# DETERMINISM: the blend-edge drag rerun byte-identical.
cmp "$WORK/runAMdrag/scene_editor.bmp" "$WORK/runAMdrag2/scene_editor.bmp" || { echo "FAIL: scenario AM BMP not deterministic across runs"; exit 1; }
# PLAY LOCK (Arc D deepening part 18): the blend-edge drag is authoring intent,
# so mid-play it refuses reason=playing uniformly at the top of the dispatch
# (the drag acts sit in the blanket-locked pseudo range WITHOUT a router
# exemption - the layoutset/animseek uniformity precedent). The handle kind
# rides the SAME locked acts (one kind-agnostic lock), so this witness covers
# both new surfaces. Armed BEFORE play so the Pass gate still fires; STRICT
# counts the three drag refusals as fails (exit 1 expected, the AA pattern).
cat > "$WORK/am_playlock.script" <<'EOF'
select 0
animseek 0
key 104
play
drag 742 400 810 400
stop
EOF
mkdir -p "$WORK/runAMplaylock"
set +e
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/am_playlock.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAMplaylock" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_am.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/amplay.out" 2>&1
AMP_L_RC=$?
set -e
[ "$AMP_L_RC" = "1" ] || { echo "FAIL: AM play-lock strict run exit=$AMP_L_RC expected 1"; exit 1; }
grep -q "^\[se] refused op=dragstart reason=playing" "$WORK/amplay.out" || { echo "FAIL: AM play-lock refusal missing"; exit 1; }
echo "scenario AM green (blend shade edges drag via se_blend_edit with the anchored-edge convention, undo cascade exact, shade moves in BMP both edges, fine form identical, play-lock refuses mid-play, deterministic)"

# ---------------------------------------------------------------
# Scenario AN (Arc D deepening part 18): BEZIER-HANDLE DIRECT DRAGGING - the
# curve view's 3x3 control glyphs become direct drag targets. The handle-edit
# mode ('h') arms the surface; a press on a glyph footprint grabs that handle
# (the grab footprint IS the painted square, via the core forward map shared by
# construction); the drag maps the pointer through the curve coordinate bridge
# (se_curve_unproj - pixel -> time/value) to a target offset and commits at
# gesture-END through the core handle op (ONE snapshot per gesture). Witnesses:
# the saved document carries the new offset element-wise (the untouched side
# rides verbatim), undo restores the prior offset byte-exactly, the WHITE
# selected-glyph footprint MOVES in the BMP (old footprint empties, the new one
# fills - the round trip lands the glyph exactly at the drag endpoint), the
# fine-grained multi-line form drags identically, determinism rerun.
# ---------------------------------------------------------------
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
def node(name, parent, px, py, pz):
    return {"name": name, "parent": parent, "px": px, "py": py, "pz": pz, "qx": 0.0, "qy": 0.0, "qz": 0.0, "qw": 1.0, "has_body": False, "body_half": 0.5, "body_grav": 1.0, "body_trigger": False, "lc_flags": 0, "mesh": -1}
doc = {
    "version": 3,
    "nodes": [node("Root", "", 0.0, 0.0, 0.0)],
    "statics": [], "boxes": [], "name": "", "notes": "", "props": [],
    "anims": [
        {"node": "Root", "name": "walk", "duration": 2.0, "is_loop": False,
         "tracks": [
            {"channel": "px", "keys": [
                {"t": 0.0, "v": 0.0, "handles": {"in_dx": -0.25, "in_dy": 0.5, "out_dx": 0.25, "out_dy": 0.5}},
                {"t": 2.0, "v": 4.0}
            ], "qkeys": []}
         ]}
    ]
}
with open(work + "/seed_an.json", "w") as f:
    json.dump(doc, f, separators=(",", ":"))
print("seed_an.json written (Root + walk clip, t=0 key handled out(0.25,0.5)/in(-0.25,0.5))")
PYEOF
cat > "$WORK/an_ctrl.script" <<'EOF'
select 0
animseek 0
key 104
EOF
cat > "$WORK/an_drag.script" <<'EOF'
select 0
animseek 0
key 104
drag 709 546 810 526
save AN_HANDLED
EOF
cat > "$WORK/an_undo.script" <<'EOF'
select 0
animseek 0
key 104
drag 709 546 810 526
undo
save AN_UNDONE
EOF
cat > "$WORK/an_fine.script" <<'EOF'
select 0
animseek 0
key 104
dragdown 709 546
dragmove 810 526
dragup 810 526
save AN_FINE
EOF
sed -i '' "s|AN_HANDLED|$WORK/runANdrag/AN_HANDLED|" "$WORK/an_drag.script" 2>/dev/null || sed -i "s|AN_HANDLED|$WORK/runANdrag/AN_HANDLED|" "$WORK/an_drag.script"
sed -i '' "s|AN_UNDONE|$WORK/runANundo/AN_UNDONE|" "$WORK/an_undo.script" 2>/dev/null || sed -i "s|AN_UNDONE|$WORK/runANundo/AN_UNDONE|" "$WORK/an_undo.script"
sed -i '' "s|AN_FINE|$WORK/runANfine/AN_FINE|" "$WORK/an_fine.script" 2>/dev/null || sed -i "s|AN_FINE|$WORK/runANfine/AN_FINE|" "$WORK/an_fine.script"
mkdir -p "$WORK/runANctrl" "$WORK/runANdrag" "$WORK/runANundo" "$WORK/runANdrag2" "$WORK/runANfine"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/an_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runANctrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_an.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/ancrtl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/an_drag.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runANdrag" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_an.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/andr.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/an_undo.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runANundo" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_an.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/anu.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/an_drag.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runANdrag2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_an.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/andr2.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/an_fine.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runANfine" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_an.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/anf.out" 2>&1
for f in ancrtl andr anu andr2 anf; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario AN $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# The grab resolved the PAINTED OUT glyph under the press (t=0 key / OUT side)
# and the commit moved the OUT offset to the unprojected pointer target.
grep -q "^\[se] drag start kind=handle node=Root clip=walk ch=px t=0 side=out" "$WORK/andr.out" || { echo "FAIL: AN handle-grab marker missing"; exit 1; }
grep -q "^\[se] drag end kind=handle node=Root clip=walk ch=px t=0 side=out" "$WORK/andr.out" || { echo "FAIL: AN handle-commit marker missing"; exit 1; }
# The new offset persists ELEMENT-WISE (OUT -> (1, 2); the IN side rides
# verbatim from the START capture).
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
d = json.load(open(work + "/runANdrag/AN_HANDLED"))
h = d["anims"][0]["tracks"][0]["keys"][0]["handles"]
assert h["out_dx"] == 1.0, "OUT dx did not commit to 1.0: %s" % (h,)
assert h["out_dy"] == 2.0, "OUT dy did not commit to 2.0: %s" % (h,)
assert h["in_dx"] == -0.25 and h["in_dy"] == 0.5, "IN side drifted (must ride verbatim): %s" % (h,)
# UNDO CASCADE: the pre-drag handles restore byte-for-byte.
u = json.load(open(work + "/runANundo/AN_UNDONE"))
hu = u["anims"][0]["tracks"][0]["keys"][0]["handles"]
assert hu["out_dx"] == 0.25 and hu["out_dy"] == 0.5, "undo did not restore the prior OUT offset: %s" % (hu,)
assert hu["in_dx"] == -0.25 and hu["in_dy"] == 0.5, "undo IN side wrong: %s" % (hu,)
# The fine-grained multi-line form drags IDENTICALLY.
f = json.load(open(work + "/runANfine/AN_FINE"))
hf = f["anims"][0]["tracks"][0]["keys"][0]["handles"]
assert hf["out_dx"] == 1.0 and hf["out_dy"] == 2.0, "fine-form handle drag differs: %s" % (hf,)
print("an json witnesses ok (OUT->(1,2), IN verbatim (-0.25,0.5), undo (0.25,0.5), fine (1,2))")
PYEOF
ANP_RC=$?
set -e
[ "$ANP_RC" = "0" ] || { echo "FAIL: scenario AN json witness"; exit 1; }
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def count_color(path, r, g, b, y0, y1, x0, x1):
    data, off, w, h, row = read_bmp(path)
    n = 0
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        for x in range(x0, x1):
            i = base + x * 3
            if data[i] == b and data[i + 1] == g and data[i + 2] == r:
                n += 1
    return n
SEL = (255, 255, 255)  # selected-glyph white (render.blood SEL_*; distinct from
                       # the cursor 250,250,250 / INK 225,228,235 / handle blue)
ctrl = work + "/runANctrl/scene_editor.bmp"
dr = work + "/runANdrag/scene_editor.bmp"
# GLYPH-MOVE WITNESS: the hedit-selected OUT glyph (t=0 key, OUT side, white)
# paints at (709, 546) in the control; after the drag the round trip lands it
# exactly at the drag endpoint (810, 526). Old footprint [708,711)x[545,548)
# FULL -> EMPTY; new footprint [809,812)x[525,528) EMPTY -> FULL (9px each).
c_old = count_color(ctrl, *SEL, y0=545, y1=548, x0=708, x1=711)
d_old = count_color(dr, *SEL, y0=545, y1=548, x0=708, x1=711)
c_new = count_color(ctrl, *SEL, y0=525, y1=528, x0=809, x1=812)
d_new = count_color(dr, *SEL, y0=525, y1=528, x0=809, x1=812)
print("an sel-white px: old ctrl=%d drag=%d | new ctrl=%d drag=%d" % (c_old, d_old, c_new, d_new))
assert c_old == 9, "control glyph footprint incomplete (%d)" % c_old
assert d_old == 0, "dragged run kept the old glyph (%d)" % d_old
assert c_new == 0, "control painted the new footprint (%d)" % c_new
assert d_new == 9, "dragged run's new glyph footprint incomplete (%d)" % d_new
PYEOF
ANQ_RC=$?
set -e
[ "$ANQ_RC" = "0" ] || { echo "FAIL: scenario AN pixel probe"; exit 1; }
# DETERMINISM: the handle drag rerun byte-identical.
cmp "$WORK/runANdrag/scene_editor.bmp" "$WORK/runANdrag2/scene_editor.bmp" || { echo "FAIL: scenario AN BMP not deterministic across runs"; exit 1; }
echo "scenario AN green (handle glyph drags via the curve coordinate bridge + core handle op, IN side verbatim, undo cascade exact, white glyph moves to the drag endpoint in BMP, fine form identical, deterministic)"

# Scenario AO (Arc D deepening part 19): WINDOW-BODY DRAG + LIVE PREVIEW - the
# violet shade's INTERIOR becomes a third drag target (the R138 edge-only
# surface's documented follow-up). Grabbing the body TRANSLATES the whole window
# (the Godot clip-move idiom: start follows the pointer delta, duration FIXED);
# edges beat interior in the hit priority (se_blend_body_at refuses any pixel
# inside an edge grab zone). The drag rides the part-19 provisional DragState:
# MOVE parks the translated window (the renderer paints the shade at it THIS
# frame - LIVE PREVIEW), END commits it through se_blend_edit (ONE snapshot per
# gesture). Witnesses: the saved document carries the translated window
# element-wise (duration fixed), undo restores the prior window byte-exactly,
# the DOC IS UNTOUCHED MID-DRAG (the fine form saves before dragup -> the
# original window persists - session neutrality), the shade region MOVES in the
# BMP mid-drag (the CONTINUITY witness: the mid-drag frame differs from the
# no-drag control - the element is at the provisional position DURING the drag,
# not parked until release), the END frame's shade bands equal the mid-drag
# bands (the SEAMLESS pin: provisional == committed at END by construction), the
# fine-grained multi-line form edits identically, determinism rerun, play-lock
# refuses mid-play.
# ---------------------------------------------------------------
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
def skey(t, v):
    return {"t": t, "v": v}
def node(name, parent, px, py, pz):
    return {"name": name, "parent": parent, "px": px, "py": py, "pz": pz, "qx": 0.0, "qy": 0.0, "qz": 0.0, "qw": 1.0, "has_body": False, "body_half": 0.5, "body_grav": 1.0, "body_trigger": False, "lc_flags": 0, "mesh": -1}
doc = {
    "version": 3,
    "nodes": [node("Root", "", 0.0, 0.0, 0.0)],
    "statics": [], "boxes": [], "name": "", "notes": "", "props": [],
    "anims": [
        {"node": "Root", "name": "alpha", "duration": 2.0, "is_loop": False,
         "tracks": [{"channel": "px", "keys": [skey(0.0, 0.0), skey(2.0, 4.0)], "qkeys": []},
                    {"channel": "py", "keys": [skey(0.0, 1.0), skey(2.0, 1.0)], "qkeys": []}]},
        {"node": "Root", "name": "beta", "duration": 2.0, "is_loop": False,
         "tracks": [{"channel": "px", "keys": [skey(0.0, 4.0), skey(2.0, 0.0)], "qkeys": []},
                    {"channel": "py", "keys": [skey(0.0, 1.0), skey(2.0, 1.0)], "qkeys": []}]}
    ],
    "blends": [{"node": "Root", "clip_a": "alpha", "clip_b": "beta", "start": 0.5, "duration": 1.0}]
}
with open(work + "/seed_ao.json", "w") as f:
    json.dump(doc, f, separators=(",", ":"))
print("seed_ao.json written (Root + alpha/beta clips + blend window [0.5, 1.5])")
PYEOF
cat > "$WORK/ao_ctrl.script" <<'EOF'
select 0
animseek 0
key 104
EOF
# Mid-drag: the fine form stops BEFORE dragup, so the final BMP is the LIVE
# PREVIEW frame (the shade at the provisional position) and the save witnesses
# the doc-untouched neutrality (the window is still the original [0.5, 1.0]).
# Grab the body interior at x=780 (body band [746, 874]), slide to x=848:
# dt = time(848) - time(780) = 0.5s dyadic-exact -> start 0.5 -> 1.0, dur fixed.
cat > "$WORK/ao_mid.script" <<'EOF'
select 0
animseek 0
key 104
dragdown 780 400
dragmove 848 400
save AO_MID
EOF
cat > "$WORK/ao_drag.script" <<'EOF'
select 0
animseek 0
key 104
drag 780 400 848 400
save AO_EDITED
EOF
cat > "$WORK/ao_undo.script" <<'EOF'
select 0
animseek 0
key 104
drag 780 400 848 400
undo
save AO_UNDONE
EOF
cat > "$WORK/ao_fine.script" <<'EOF'
select 0
animseek 0
key 104
dragdown 780 400
dragmove 848 400
dragup 848 400
save AO_FINE
EOF
# Placeholder -> absolute path substitution (the scenario A idiom).
sed -i '' "s|AO_MID|$WORK/runAomid/AO_MID|" "$WORK/ao_mid.script" 2>/dev/null || sed -i "s|AO_MID|$WORK/runAomid/AO_MID|" "$WORK/ao_mid.script"
sed -i '' "s|AO_EDITED|$WORK/runAodrag/AO_EDITED|" "$WORK/ao_drag.script" 2>/dev/null || sed -i "s|AO_EDITED|$WORK/runAodrag/AO_EDITED|" "$WORK/ao_drag.script"
sed -i '' "s|AO_UNDONE|$WORK/runAoundo/AO_UNDONE|" "$WORK/ao_undo.script" 2>/dev/null || sed -i "s|AO_UNDONE|$WORK/runAoundo/AO_UNDONE|" "$WORK/ao_undo.script"
sed -i '' "s|AO_FINE|$WORK/runAofine/AO_FINE|" "$WORK/ao_fine.script" 2>/dev/null || sed -i "s|AO_FINE|$WORK/runAofine/AO_FINE|" "$WORK/ao_fine.script"
mkdir -p "$WORK/runAoctrl" "$WORK/runAomid" "$WORK/runAodrag" "$WORK/runAoundo" "$WORK/runAodrag2" "$WORK/runAofine"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ao_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAoctrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ao.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aoctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ao_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAomid" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ao.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aomid.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ao_drag.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAodrag" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ao.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aodrag.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ao_undo.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAoundo" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ao.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aoundo.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ao_drag.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAodrag2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ao.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aodrag2.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ao_fine.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAofine" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ao.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aofine.out" 2>&1
for f in aoctrl aomid aodrag aoundo aodrag2 aofine; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario AO $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# The grab resolved the PAINTED shade INTERIOR under the press (the body kind,
# not an edge) and the commit TRANSLATED the window (start 0.5 -> 1, duration
# FIXED at 1 - the Godot clip-move idiom).
grep -q "^\[se] drag start kind=blendbody node=Root clips=alpha/beta edge=none start=0.5 dur=1" "$WORK/aodrag.out" || { echo "FAIL: AO body-grab marker missing"; exit 1; }
grep -q "^\[se] drag move kind=blendbody node=Root clips=alpha/beta x=848 y=400 pending start=1 dur=1" "$WORK/aodrag.out" || { echo "FAIL: AO body-move pending marker missing"; exit 1; }
grep -q "^\[se] drag end kind=blendbody node=Root clips=alpha/beta edge=none from start=0.5 dur=1 to start=1 dur=1" "$WORK/aodrag.out" || { echo "FAIL: AO body-commit marker missing"; exit 1; }
# The edited window persists ELEMENT-WISE (start 1, duration 1 FIXED; ease
# rides unchanged). The MID-DRAG save proves the doc was UNTOUCHED mid-gesture
# (session neutrality: the provisional state lives in DragState, not the doc).
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
d = json.load(open(work + "/runAodrag/AO_EDITED"))
bl = d["blends"][0]
assert bl["node"] == "Root" and bl["clip_a"] == "alpha" and bl["clip_b"] == "beta", "blend triple drifted: %s" % (bl,)
assert bl["start"] == 1.0, "BODY drag did not translate start to 1.0: %s" % (bl["start"],)
assert bl["duration"] == 1.0, "BODY drag changed the duration (must stay FIXED at 1.0): %s" % (bl["duration"],)
assert "ease" not in bl, "linear blend emitted an ease field (omit_empty broken): %s" % (bl,)
# DOC-UNTOUCHED-MID-DRAG: the save before dragup carries the ORIGINAL window.
m = json.load(open(work + "/runAomid/AO_MID"))
bm = m["blends"][0]
assert bm["start"] == 0.5 and bm["duration"] == 1.0, "doc mutated mid-drag (neutrality broken): %s" % (bm,)
# UNDO CASCADE: the pre-drag window restores byte-for-byte.
u = json.load(open(work + "/runAoundo/AO_UNDONE"))
bu = u["blends"][0]
assert bu["start"] == 0.5 and bu["duration"] == 1.0, "undo did not restore the prior window: %s" % (bu,)
# The fine-grained multi-line form edits IDENTICALLY.
f = json.load(open(work + "/runAofine/AO_FINE"))
bf = f["blends"][0]
assert bf["start"] == 1.0 and bf["duration"] == 1.0, "fine-form body drag differs: %s" % (bf,)
print("ao json witnesses ok (translate [1,1], mid-untouched [0.5,1], undo [0.5,1], fine [1,1])")
PYEOF
AOP_RC=$?
set -e
[ "$AOP_RC" = "0" ] || { echo "FAIL: scenario AO json witness"; exit 1; }
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def count_color(path, r, g, b, y0, y1, x0, x1):
    data, off, w, h, row = read_bmp(path)
    n = 0
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        for x in range(x0, x1):
            i = base + x * 3
            if data[i] == b and data[i + 1] == g and data[i + 2] == r:
                n += 1
    return n
BLEND = (120, 70, 200)  # blend-window shade violet (render.blood BLEND_*)
ctrl = work + "/runAoctrl/scene_editor.bmp"
mid = work + "/runAomid/scene_editor.bmp"
end = work + "/runAodrag/scene_editor.bmp"
# CONTINUITY WITNESS: the control shade spans [742, 878); the body drag slides
# it to [810, 946). The LEFT band [742, 810) is FULL in the control and EMPTY
# mid-drag (the element MOVED during the gesture - live preview, not parked
# until release); the RIGHT band [878, 946) is EMPTY in the control and FULL
# mid-drag (the provisional position). This is the witness against the R138
# "parks until END, snaps at release" defect.
c_left = count_color(ctrl, *BLEND, y0=396, y1=438, x0=742, x1=810)
m_left = count_color(mid, *BLEND, y0=396, y1=438, x0=742, x1=810)
c_right = count_color(ctrl, *BLEND, y0=396, y1=438, x0=878, x1=946)
m_right = count_color(mid, *BLEND, y0=396, y1=438, x0=878, x1=946)
print("ao continuity px: left ctrl=%d mid=%d | right ctrl=%d mid=%d" % (c_left, m_left, c_right, m_right))
assert c_left > 100, "control shade left band empty (shading inert?)"
assert m_left == 0, "MID-DRAG kept the old shade left band (%d) - live preview NOT firing (parks-until-release defect?)" % m_left
assert c_right == 0, "control painted the provisional right band (%d)" % c_right
assert m_right > 100, "mid-drag shade right band empty (provisional position not painted?)"
# SEAMLESS PIN: the END frame's shade bands EQUAL the mid-drag bands (the
# committed position == the provisional position - no snap at release). With a
# seamless commit mid == end by construction; the OLD park-until-END shape would
# have mid == ctrl and end != ctrl instead.
e_left = count_color(end, *BLEND, y0=396, y1=438, x0=742, x1=810)
e_right = count_color(end, *BLEND, y0=396, y1=438, x0=878, x1=946)
print("ao seamless px: left end=%d right end=%d (mid left=%d right=%d)" % (e_left, e_right, m_left, m_right))
assert e_left == m_left and e_right == m_right, "END frame shade bands differ from mid-drag (snap at release?)"
assert e_right > 100, "END frame lost the translated shade (%d)" % e_right
PYEOF
AOQ_RC=$?
set -e
[ "$AOQ_RC" = "0" ] || { echo "FAIL: scenario AO pixel probe"; exit 1; }
# DETERMINISM: the body drag rerun byte-identical.
cmp "$WORK/runAodrag/scene_editor.bmp" "$WORK/runAodrag2/scene_editor.bmp" || { echo "FAIL: scenario AO BMP not deterministic across runs"; exit 1; }
# PLAY LOCK: the body drag is authoring intent, so mid-play it refuses
# reason=playing uniformly at the top of the dispatch (the kind-agnostic locked
# acts cover the new body kind automatically - kind rides the opcode). Armed
# BEFORE play so the Pass gate still fires; STRICT counts the refusal as a fail
# (exit 1 expected, the AM pattern).
cat > "$WORK/ao_playlock.script" <<'EOF'
select 0
animseek 0
key 104
play
drag 780 400 848 400
stop
EOF
mkdir -p "$WORK/runAoplaylock"
set +e
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ao_playlock.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAoplaylock" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ao.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aoplay.out" 2>&1
AOP_L_RC=$?
set -e
[ "$AOP_L_RC" = "1" ] || { echo "FAIL: AO play-lock strict run exit=$AOP_L_RC expected 1"; exit 1; }
grep -q "^\[se] refused op=dragstart reason=playing" "$WORK/aoplay.out" || { echo "FAIL: AO play-lock refusal missing"; exit 1; }
echo "scenario AO green (window-body drag translates via se_blend_edit with duration fixed, doc untouched mid-drag, shade moves in BMP mid-drag (continuity), END bands == mid-drag bands (seamless), undo cascade exact, fine form identical, play-lock refuses mid-play, deterministic)"

# Scenario AP (Arc D deepening part 19): LIVE-PREVIEW NEUTRALITY - the part-19
# provisional-render mechanism is INERT without a live drag, and fires for ALL
# THREE authoring kinds (blend-edge, blend-body, handle). The no-drag control
# frames paint the COMMITTED document values exactly (every pre-part-19 frame
# stays byte-identical - the additive-witness contract); a mid-drag frame paints
# the PROVISIONAL position instead. Witnesses: the blend control's shade sits at
# the committed window while the edge-drag mid-drag frame shows it at the
# provisional window (and the doc is untouched mid-drag); the handle control's
# white glyph sits at the committed offset while the handle-drag mid-drag frame
# shows it at the provisional offset (doc untouched). Together with AO's body
# kind this pins the uniformity claim: all three kinds ride the SAME DragState
# provisional mechanism.
# ---------------------------------------------------------------
cat > "$WORK/ap_blendctrl.script" <<'EOF'
select 0
animseek 0
key 104
EOF
cat > "$WORK/ap_edgemid.script" <<'EOF'
select 0
animseek 0
key 104
dragdown 742 400
dragmove 810 400
save AP_EDGEMID
EOF
sed -i '' "s|AP_EDGEMID|$WORK/runApedgemid/AP_EDGEMID|" "$WORK/ap_edgemid.script" 2>/dev/null || sed -i "s|AP_EDGEMID|$WORK/runApedgemid/AP_EDGEMID|" "$WORK/ap_edgemid.script"
mkdir -p "$WORK/runApblendctrl" "$WORK/runApedgemid"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ap_blendctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runApblendctrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ao.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/apblendctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ap_edgemid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runApedgemid" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ao.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/apedgemid.out" 2>&1
for f in apblendctrl apedgemid; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario AP $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# Handle seed (a handled key so the glyph paints): Root + walk clip, t=0 key
# handled out(0.25,0.5)/in(-0.25,0.5).
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
def node(name, parent, px, py, pz):
    return {"name": name, "parent": parent, "px": px, "py": py, "pz": pz, "qx": 0.0, "qy": 0.0, "qz": 0.0, "qw": 1.0, "has_body": False, "body_half": 0.5, "body_grav": 1.0, "body_trigger": False, "lc_flags": 0, "mesh": -1}
doc = {
    "version": 3,
    "nodes": [node("Root", "", 0.0, 0.0, 0.0)],
    "statics": [], "boxes": [], "name": "", "notes": "", "props": [],
    "anims": [
        {"node": "Root", "name": "walk", "duration": 2.0, "is_loop": False,
         "tracks": [
            {"channel": "px", "keys": [
                {"t": 0.0, "v": 0.0, "handles": {"in_dx": -0.25, "in_dy": 0.5, "out_dx": 0.25, "out_dy": 0.5}},
                {"t": 2.0, "v": 4.0}
            ], "qkeys": []}
         ]}
    ]
}
with open(work + "/seed_ap.json", "w") as f:
    json.dump(doc, f, separators=(",", ":"))
print("seed_ap.json written (Root + walk clip, t=0 key handled)")
PYEOF
cat > "$WORK/ap_handctrl.script" <<'EOF'
select 0
animseek 0
key 104
EOF
cat > "$WORK/ap_handmid.script" <<'EOF'
select 0
animseek 0
key 104
dragdown 709 546
dragmove 810 526
save AP_HANDMID
EOF
sed -i '' "s|AP_HANDMID|$WORK/runAphandmid/AP_HANDMID|" "$WORK/ap_handmid.script" 2>/dev/null || sed -i "s|AP_HANDMID|$WORK/runAphandmid/AP_HANDMID|" "$WORK/ap_handmid.script"
mkdir -p "$WORK/runAphandctrl" "$WORK/runAphandmid"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ap_handctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAphandctrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ap.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aphandctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ap_handmid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAphandmid" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ap.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aphandmid.out" 2>&1
for f in aphandctrl aphandmid; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario AP $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
grep -q "^\[se] drag move kind=blendedge node=Root edge=start x=810 y=400 pending start=1 dur=0.5" "$WORK/apedgemid.out" || { echo "FAIL: AP edge-move pending marker missing"; exit 1; }
grep -q "^\[se] drag move kind=handle node=Root side=out x=810 y=526 pending dx=1 dy=2" "$WORK/aphandmid.out" || { echo "FAIL: AP handle-move pending marker missing"; exit 1; }
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
# Edge-drag mid-drag: the doc is UNTOUCHED (the window is still [0.5, 1.0]).
m = json.load(open(work + "/runApedgemid/AP_EDGEMID"))
bm = m["blends"][0]
assert bm["start"] == 0.5 and bm["duration"] == 1.0, "edge drag mutated the doc mid-gesture: %s" % (bm,)
# Handle-drag mid-drag: the doc is UNTOUCHED (the OUT offset is still 0.25).
h = json.load(open(work + "/runAphandmid/AP_HANDMID"))
hh = h["anims"][0]["tracks"][0]["keys"][0]["handles"]
assert hh["out_dx"] == 0.25 and hh["out_dy"] == 0.5, "handle drag mutated the doc mid-gesture: %s" % (hh,)
print("ap json witnesses ok (edge-mid doc untouched [0.5,1], handle-mid doc untouched out(0.25,0.5))")
PYEOF
APP_RC=$?
set -e
[ "$APP_RC" = "0" ] || { echo "FAIL: scenario AP json witness"; exit 1; }
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def count_color(path, r, g, b, y0, y1, x0, x1):
    data, off, w, h, row = read_bmp(path)
    n = 0
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        for x in range(x0, x1):
            i = base + x * 3
            if data[i] == b and data[i + 1] == g and data[i + 2] == r:
                n += 1
    return n
BLEND = (120, 70, 200)
SEL = (255, 255, 255)
# EDGE live preview: the control shade spans [742, 878); the edge drag's
# provisional window [1.0, 1.5] paints [810, 878). The LEFT band [742, 810) is
# FULL in the control and EMPTY mid-drag; the provisional band [810, 878) stays
# shaded in both. (The control's [810,878) is part of its committed shade.)
bc = work + "/runApblendctrl/scene_editor.bmp"
em = work + "/runApedgemid/scene_editor.bmp"
c_left = count_color(bc, *BLEND, y0=396, y1=438, x0=742, x1=810)
e_left = count_color(em, *BLEND, y0=396, y1=438, x0=742, x1=810)
e_prov = count_color(em, *BLEND, y0=396, y1=438, x0=810, x1=878)
print("ap edge px: ctrl-left=%d mid-left=%d mid-provisional=%d" % (c_left, e_left, e_prov))
assert c_left > 100, "control shade left band empty (preview inert control broken?)"
assert e_left == 0, "EDGE mid-drag kept the old shade left band (%d) - live preview NOT firing" % e_left
assert e_prov > 100, "edge mid-drag provisional band empty"
# HANDLE live preview: the control's white glyph paints at (709, 546); the
# handle drag's provisional offset (1, 2) lands it at (810, 526). Old footprint
# [708,711)x[545,548) FULL in control -> EMPTY mid-drag; new footprint
# [809,812)x[525,528) EMPTY in control -> FULL mid-drag (9px each).
hc = work + "/runAphandctrl/scene_editor.bmp"
hm = work + "/runAphandmid/scene_editor.bmp"
c_old = count_color(hc, *SEL, y0=545, y1=548, x0=708, x1=711)
m_old = count_color(hm, *SEL, y0=545, y1=548, x0=708, x1=711)
c_new = count_color(hc, *SEL, y0=525, y1=528, x0=809, x1=812)
m_new = count_color(hm, *SEL, y0=525, y1=528, x0=809, x1=812)
print("ap handle px: old ctrl=%d mid=%d | new ctrl=%d mid=%d" % (c_old, m_old, c_new, m_new))
assert c_old == 9, "control glyph footprint incomplete (%d)" % c_old
assert m_old == 0, "HANDLE mid-drag kept the old glyph (%d) - live preview NOT firing" % m_old
assert c_new == 0, "control painted the provisional footprint (%d)" % c_new
assert m_new == 9, "handle mid-drag provisional footprint incomplete (%d)" % m_new
PYEOF
APQ_RC=$?
set -e
[ "$APQ_RC" = "0" ] || { echo "FAIL: scenario AP pixel probe"; exit 1; }
echo "scenario AP green (live preview inert without a drag - control frames paint committed values; edge + handle mid-drag frames paint provisional positions; docs untouched mid-drag - uniformity across all three kinds pinned)"

# ---------------------------------------------------------------
# Scenario AQ (Arc D deepening part 20): CURVE RESHAPE LIVE PREVIEW - the R139
# gap's follow-up. Part 19 moved the GLYPHS mid-gesture but the curve POLYLINE
# still sampled the committed doc (the curve lagged, reshaping only at release).
# The polyline now samples the PROVISIONAL handle offset while a handle drag is
# live (SeCurveOvr riding SeDragPreview's clip_i/trk_i identity pair), so the
# curve reshapes WITH the glyph - and lands EXACTLY where it was painted
# mid-drag at END (provisional == committed by construction). Seed: Root + walk
# clip (dur 2.0), px track, t=0 key handled out(0.25,0.5)/in(-0.25,0.5), t=2
# key v=4 (the AN/AP shape). The drag grabs the committed OUT glyph at (709,
# 546) and moves to (810, 526) -> pending offset (1, 2) (the AP witness).
# WITNESSES:
#   - CONTINUITY: the committed curve paints at the hand-computed rows (f32-
#     emulated cubic pins: x=720 row 547, x=704 row 550); mid-drag the SAME
#     columns paint at the PROVISIONAL rows (540 / 544) and the committed rows
#     go clean - the curve reshapes mid-gesture, not at release.
#   - SEAMLESS: the mid-drag curve band (y 498..554, x 674..946) is BYTE-
#     IDENTICAL to the post-END curve band (the commit lands exactly where the
#     provisional painted - no snap at release).
#   - DOC UNTOUCHED mid-drag (JSON: the OUT offset still 0.25/0.5); END commits
#     out(1.0, 2.0) with the IN side riding verbatim.
#   - NEUTRALITY: the no-drag control frame paints the committed curve at the
#     hand-computed rows (the delegation path is the pre-part-20 sampler).
#   - DETERMINISM: the mid-drag rerun byte-identical.
# ---------------------------------------------------------------
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
def node(name, parent, px, py, pz):
    return {"name": name, "parent": parent, "px": px, "py": py, "pz": pz, "qx": 0.0, "qy": 0.0, "qz": 0.0, "qw": 1.0, "has_body": False, "body_half": 0.5, "body_grav": 1.0, "body_trigger": False, "lc_flags": 0, "mesh": -1}
doc = {
    "version": 3,
    "nodes": [node("Root", "", 0.0, 0.0, 0.0)],
    "statics": [], "boxes": [], "name": "", "notes": "", "props": [],
    "anims": [
        {"node": "Root", "name": "walk", "duration": 2.0, "is_loop": False,
         "tracks": [
             {"channel": "px", "keys": [
                 {"t": 0.0, "v": 0.0, "handles": {"in_dx": -0.25, "in_dy": 0.5, "out_dx": 0.25, "out_dy": 0.5}},
                 {"t": 2.0, "v": 4.0}
             ], "qkeys": []}
          ]}
    ]
}
with open(work + "/seed_aq.json", "w") as f:
    json.dump(doc, f, separators=(",", ":"))
print("seed_aq.json written (Root + walk clip, t=0 key handled)")
PYEOF
cat > "$WORK/aq_ctrl.script" <<'EOF'
select 0
animseek 0
key 104
EOF
cat > "$WORK/aq_mid.script" <<'EOF'
select 0
animseek 0
key 104
dragdown 709 546
dragmove 810 526
save AQ_MID
EOF
cat > "$WORK/aq_end.script" <<'EOF'
select 0
animseek 0
key 104
dragdown 709 546
dragmove 810 526
dragup 810 526
save AQ_END
EOF
sed -i '' "s|AQ_MID|$WORK/runAQmid/AQ_MID|" "$WORK/aq_mid.script" 2>/dev/null || sed -i "s|AQ_MID|$WORK/runAQmid/AQ_MID|" "$WORK/aq_mid.script"
sed -i '' "s|AQ_END|$WORK/runAQend/AQ_END|" "$WORK/aq_end.script" 2>/dev/null || sed -i "s|AQ_END|$WORK/runAQend/AQ_END|" "$WORK/aq_end.script"
mkdir -p "$WORK/runAQctrl" "$WORK/runAQmid" "$WORK/runAQend" "$WORK/runAQmid2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/aq_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAQctrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_aq.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aqctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/aq_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAQmid" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_aq.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aqmid.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/aq_end.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAQend" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_aq.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aqend.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/aq_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAQmid2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_aq.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aqmid2.out" 2>&1
for f in aqctrl aqmid aqend aqmid2; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario AQ $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
grep -q "^\[se] drag move kind=handle node=Root side=out x=810 y=526 pending dx=1 dy=2" "$WORK/aqmid.out" || { echo "FAIL: AQ handle-move pending marker missing"; exit 1; }
grep -q "^\[se] drag end kind=handle node=Root clip=walk ch=px t=0 side=out dx=1 dy=2" "$WORK/aqend.out" || { echo "FAIL: AQ handle-end commit marker missing"; exit 1; }
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
# MID-DRAG: the doc is UNTOUCHED (the OUT offset is still 0.25/0.5 - the
# provisional lives in DragState, never the doc).
m = json.load(open(work + "/runAQmid/AQ_MID"))
hh = m["anims"][0]["tracks"][0]["keys"][0]["handles"]
assert hh["out_dx"] == 0.25 and hh["out_dy"] == 0.5, "curve-drag mutated the doc mid-gesture: %s" % (hh,)
assert hh["in_dx"] == -0.25 and hh["in_dy"] == 0.5, "IN side drifted mid-gesture: %s" % (hh,)
# END: the provisional committed (out -> (1.0, 2.0)); the IN side rides verbatim.
e = json.load(open(work + "/runAQend/AQ_END"))
he = e["anims"][0]["tracks"][0]["keys"][0]["handles"]
assert he["out_dx"] == 1.0 and he["out_dy"] == 2.0, "END did not commit the provisional offset: %s" % (he,)
assert he["in_dx"] == -0.25 and he["in_dy"] == 0.5, "END IN side drifted (must ride verbatim): %s" % (he,)
print("aq json witnesses ok (mid doc untouched out(0.25,0.5), END out(1,2) IN verbatim)")
PYEOF
AQJ_RC=$?
set -e
[ "$AQJ_RC" = "0" ] || { echo "FAIL: scenario AQ json witness"; exit 1; }
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def at(tup, x, y):
    data, off, w, h, row = tup
    base = off + (h - 1 - y) * row
    i = base + x * 3
    return (data[i + 2], data[i + 1], data[i])
BZ = (30, 100, 255)  # handle blue (render.blood CV_BZ_*; the bezier-attributed
                     # curve columns paint it - distinct from every chrome color)
ctrl = read_bmp(work + "/runAQctrl/scene_editor.bmp")
mid = read_bmp(work + "/runAQmid/scene_editor.bmp")
end = read_bmp(work + "/runAQend/scene_editor.bmp")
# CONTINUITY (the hand-computed f32-emulated cubic pins, MEASURED then pinned):
# the committed curve (out_dy=0.5) paints x=720 at row 547 and x=704 at row
# 550; the provisional curve (out_dy=2.0) paints the SAME columns at rows 540
# / 544. Mid-drag the curve pixels MOVED to the provisional rows and the
# committed rows went clean - the polyline reshapes WITH the glyph.
assert at(ctrl, 720, 547) == BZ, "control curve row 547 @x=720 missing (committed sampling broken?)"
assert at(mid, 720, 540) == BZ, "MID-DRAG curve row 540 @x=720 missing - curve NOT reshaping live (lag defect?)"
assert at(mid, 720, 547) != BZ, "MID-DRAG kept the committed curve row 547 @x=720"
assert at(ctrl, 720, 540) != BZ, "control painted the provisional curve row 540 @x=720"
assert at(ctrl, 704, 550) == BZ, "control curve row 550 @x=704 missing"
assert at(mid, 704, 544) == BZ, "MID-DRAG curve row 544 @x=704 missing"
assert at(mid, 704, 550) != BZ, "MID-DRAG kept the committed curve row 550 @x=704"
assert at(ctrl, 704, 544) != BZ, "control painted the provisional curve row 544 @x=704"
print("aq continuity px ok (x=720: 547->540, x=704: 550->544 mid-drag)")
# SEAMLESS PIN: the mid-drag curve band equals the post-END curve band BYTE-
# FOR-BYTE (the commit lands exactly where the provisional painted - no snap
# at release; the status-bar flags differ outside the band, so the comparison
# is region-limited to the curve frame).
def band(tup):
    data, off, w, h, row = tup
    out = bytearray()
    for y in range(498, 555):
        base = off + (h - 1 - y) * row
        out += data[base + 674 * 3 : base + 947 * 3]
    return bytes(out)
bm, be = band(mid), band(end)
assert bm == be, "END curve band differs from mid-drag (snap at release?)"
assert at(end, 720, 540) == BZ and at(end, 720, 547) != BZ, "END frame lost the reshaped curve"
print("aq seamless px ok (mid curve band == end curve band byte-identical)")
PYEOF
AQK_RC=$?
set -e
[ "$AQK_RC" = "0" ] || { echo "FAIL: scenario AQ pixel probe"; exit 1; }
# DETERMINISM: the mid-drag rerun byte-identical.
cmp "$WORK/runAQmid/scene_editor.bmp" "$WORK/runAQmid2/scene_editor.bmp" || { echo "FAIL: scenario AQ BMP not deterministic across runs"; exit 1; }
echo "scenario AQ green (curve polyline reshapes live mid-drag at the hand-computed provisional rows, committed rows go clean, END curve band == mid-drag band byte-identical (seamless), doc untouched mid-drag, control paints the committed curve, deterministic)"

# ---------------------------------------------------------------
# Scenario AR (Arc D deepening part 21): KEY-MARKER LIVE PREVIEW. The dragged
# key's marker dot paints at its PROVISIONAL time mid-gesture (the DragState
# p_key_t the MOVE parked through se_timeline_time_at), the doc stays untouched
# until END commits the STORED provisional through se_anim_key_retime. Witnesses:
# the CONTINUITY claim (mid-drag BMP: the marker footprint LEFT the committed
# column and FILLED the provisional one - the dot moves WITH the pointer), the
# sibling-isolation claim (the px t=2 same-track sibling AND the py duplicate-
# time cross-track sibling keep their committed footprints mid-drag), the
# doc-untouched-mid-drag claim (a save between dragmove and dragup carries the
# ORIGINAL times), the SEAMLESS pin (the mid-drag marker band == the post-END
# marker band BYTE-FOR-BYTE - no snap at release), the fine-form equivalence,
# determinism rerun.
# ---------------------------------------------------------------
cat > "$WORK/ar_ctrl.script" <<'EOF'
select 0
animseek 0
key 104
EOF
cat > "$WORK/ar_mid.script" <<'EOF'
select 0
animseek 0
key 104
dragdown 674 406
dragmove 810 406
save AR_MID
EOF
cat > "$WORK/ar_drag.script" <<'EOF'
select 0
animseek 0
key 104
dragdown 674 406
dragmove 810 406
dragup 810 406
save AR_END
EOF
cat > "$WORK/ar_fine.script" <<'EOF'
select 0
animseek 0
key 104
dragdown 674 406
dragmove 810 406
dragup 810 406
save AR_FINE
EOF
# Placeholder -> absolute path substitution (the scenario A idiom).
sed -i '' "s|AR_MID|$WORK/runARmid/AR_MID|" "$WORK/ar_mid.script" 2>/dev/null || sed -i "s|AR_MID|$WORK/runARmid/AR_MID|" "$WORK/ar_mid.script"
sed -i '' "s|AR_END|$WORK/runARdrag/AR_END|" "$WORK/ar_drag.script" 2>/dev/null || sed -i "s|AR_END|$WORK/runARdrag/AR_END|" "$WORK/ar_drag.script"
sed -i '' "s|AR_FINE|$WORK/runARfine/AR_FINE|" "$WORK/ar_fine.script" 2>/dev/null || sed -i "s|AR_FINE|$WORK/runARfine/AR_FINE|" "$WORK/ar_fine.script"
mkdir -p "$WORK/runARctrl" "$WORK/runARmid" "$WORK/runARmid2" "$WORK/runARdrag" "$WORK/runARdrag2" "$WORK/runARfine"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ar_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runARctrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/arctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ar_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runARmid" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/armid.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ar_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runARmid2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/armid2.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ar_drag.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runARdrag" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/ardrag.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ar_drag.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runARdrag2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/ardrag2.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ar_fine.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runARfine" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/arfine.out" 2>&1
for f in arctrl armid armid2 ardrag ardrag2 arfine; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario AR $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# The MOVE parked the provisional time (x=810 -> t=1 dyadic-exact) and the END
# committed the STORED provisional (from=0 to=1 - the seamless shape).
grep -q "^\[se] drag start kind=key node=Root clip=walk ch=px t=0" "$WORK/ardrag.out" || { echo "FAIL: AR key-grab marker missing"; exit 1; }
grep -q "^\[se] drag move kind=key node=Root x=810 y=406 pending t=1" "$WORK/armid.out" || { echo "FAIL: AR provisional-park marker missing"; exit 1; }
grep -q "^\[se] drag end kind=key node=Root clip=walk ch=px from=0 to=1" "$WORK/ardrag.out" || { echo "FAIL: AR retime-commit marker missing"; exit 1; }
# DOC WITNESSES: the mid-drag save carries the ORIGINAL times (neutrality);
# the post-END save carries the retimed key element-wise; the fine form matches.
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
m = json.load(open(work + "/runARmid/AR_MID"))
ts_m = [k["t"] for k in m["anims"][0]["tracks"][0]["keys"]]
assert ts_m == [0.0, 2.0], "doc mutated mid-drag (neutrality broken): %s" % (ts_m,)
ts_py_m = [k["t"] for k in m["anims"][0]["tracks"][1]["keys"]]
assert ts_py_m == [0.0, 2.0], "py track drifted mid-drag: %s" % (ts_py_m,)
d = json.load(open(work + "/runARdrag/AR_END"))
ts = [k["t"] for k in d["anims"][0]["tracks"][0]["keys"]]
vs = [k["v"] for k in d["anims"][0]["tracks"][0]["keys"]]
assert ts == [1.0, 2.0], "END commit did not land the provisional time: %s" % (ts,)
assert vs == [0.0, 4.0], "retimed values wrong (value must ride verbatim): %s" % (vs,)
ts2 = [k["t"] for k in d["anims"][0]["tracks"][1]["keys"]]
assert ts2 == [0.0, 2.0], "py track drifted at END: %s" % (ts2,)
f = json.load(open(work + "/runARfine/AR_FINE"))
tf = [k["t"] for k in f["anims"][0]["tracks"][0]["keys"]]
assert tf == [1.0, 2.0], "fine-form retime differs: %s" % (tf,)
print("ar json witnesses ok (mid-untouched [0,2], END [1,2], fine [1,2], py untouched)")
PYEOF
ARP_RC=$?
set -e
[ "$ARP_RC" = "0" ] || { echo "FAIL: scenario AR json witness"; exit 1; }
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def count_color(path, r, g, b, y0, y1, x0, x1):
    data, off, w, h, row = read_bmp(path)
    n = 0
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        for x in range(x0, x1):
            i = base + x * 3
            if data[i] == b and data[i + 1] == g and data[i + 2] == r:
                n += 1
    return n
WARN = (220, 120, 60)  # key-marker orange (render.blood WARN_*)
ctrl = work + "/runARctrl/scene_editor.bmp"
mid = work + "/runARmid/scene_editor.bmp"
end = work + "/runARdrag/scene_editor.bmp"
# CONTROL: the committed marker sits at the origin column [672,676) and NOT at
# the provisional column [808,812).
c_old = count_color(ctrl, *WARN, y0=404, y1=408, x0=672, x1=676)
c_new = count_color(ctrl, *WARN, y0=404, y1=408, x0=808, x1=812)
assert c_old == 16 and c_new == 0, "control markers wrong (old=%d new=%d)" % (c_old, c_new)
# CONTINUITY WITNESS: MID-DRAG the marker footprint LEFT the committed column
# (0 WARN - the white scrub cursor at x=674 paints CUR, never WARN) and FILLED
# the provisional column (16) - the dot moves WITH the pointer, not at release.
m_old = count_color(mid, *WARN, y0=404, y1=408, x0=672, x1=676)
m_new = count_color(mid, *WARN, y0=404, y1=408, x0=808, x1=812)
assert m_old == 0, "MID-DRAG kept the committed marker (%d) - preview inert?" % m_old
assert m_new == 16, "MID-DRAG provisional marker footprint incomplete (%d)" % m_new
# SIBLING ISOLATION: the px t=2 same-track sibling (column [944,948)) and the
# py duplicate-time CROSS-track sibling (row 1, column [672,676)) keep their
# committed footprints in BOTH the control and the mid-drag frame.
c_px2 = count_color(ctrl, *WARN, y0=404, y1=408, x0=944, x1=948)
m_px2 = count_color(mid, *WARN, y0=404, y1=408, x0=944, x1=948)
c_py = count_color(ctrl, *WARN, y0=426, y1=430, x0=672, x1=676)
m_py = count_color(mid, *WARN, y0=426, y1=430, x0=672, x1=676)
m_py_new = count_color(mid, *WARN, y0=426, y1=430, x0=808, x1=812)
assert c_px2 == 16 and m_px2 == 16, "px t=2 sibling drifted (ctrl=%d mid=%d)" % (c_px2, m_px2)
assert c_py == 16 and m_py == 16, "py duplicate-time sibling drifted (ctrl=%d mid=%d)" % (c_py, m_py)
assert m_py_new == 0, "py row painted the provisional column (isolation broken: %d)" % m_py_new
# SEAMLESS PIN: the mid-drag marker band EQUALS the post-END marker band
# BYTE-FOR-BYTE (the commit lands exactly where the provisional painted - no
# snap at release; the status-bar flags differ outside the band, so the
# comparison is region-limited to the px marker row band).
def band(path, y0, y1, x0, x1):
    data, off, w, h, row = read_bmp(path)
    out = bytearray()
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        out += data[base + x0 * 3 : base + x1 * 3]
    return bytes(out)
bm = band(mid, 404, 408, 672, 948)
be = band(end, 404, 408, 672, 948)
assert bm == be, "END marker band differs from mid-drag (snap at release?)"
e_old = count_color(end, *WARN, y0=404, y1=408, x0=672, x1=676)
e_new = count_color(end, *WARN, y0=404, y1=408, x0=808, x1=812)
assert e_old == 0 and e_new == 16, "END markers wrong (old=%d new=%d)" % (e_old, e_new)
print("ar continuity px ok (mid: 674->0 / 810->16; siblings isolated; mid band == end band)")
PYEOF
ARQ_RC=$?
set -e
[ "$ARQ_RC" = "0" ] || { echo "FAIL: scenario AR pixel probe"; exit 1; }
# DETERMINISM: the mid-drag rerun byte-identical (the provisional frame carries
# the live state - the interesting rerun).
cmp "$WORK/runARmid/scene_editor.bmp" "$WORK/runARmid2/scene_editor.bmp" || { echo "FAIL: scenario AR mid BMP not deterministic across runs"; exit 1; }
cmp "$WORK/runARdrag/scene_editor.bmp" "$WORK/runARdrag2/scene_editor.bmp" || { echo "FAIL: scenario AR BMP not deterministic across runs"; exit 1; }
echo "scenario AR green (key marker previews provisional time mid-drag - dot moves with pointer, siblings isolated element-wise, doc untouched mid-drag, END band == mid band byte-identical (seamless), fine form identical, deterministic)"

# ---------------------------------------------------------------
# Scenario AS (Arc D deepening part 21): the MULTI-STEP continuity chain and
# the tap inertness. Each dragmove parks a NEW provisional (the chain witnesses
# the marker tracking the pointer through INTERMEDIATE columns - 742 first,
# then 810 - not just the endpoint), the END lands the last provisional, and a
# zero-move tap on the marker commits NOTHING (the click-router fallback keeps
# its semantics with the preview present).
# ---------------------------------------------------------------
cat > "$WORK/as_s1.script" <<'EOF'
select 0
animseek 0
key 104
dragdown 674 406
dragmove 742 406
EOF
cat > "$WORK/as_s2.script" <<'EOF'
select 0
animseek 0
key 104
dragdown 674 406
dragmove 742 406
dragmove 810 406
EOF
cat > "$WORK/as_end.script" <<'EOF'
select 0
animseek 0
key 104
dragdown 674 406
dragmove 742 406
dragmove 810 406
dragup 810 406
save AS_END
EOF
cat > "$WORK/as_tap.script" <<'EOF'
select 0
animseek 0
key 104
dragdown 674 406
dragup 674 406
save AS_TAP
EOF
sed -i '' "s|AS_END|$WORK/runArend/AS_END|" "$WORK/as_end.script" 2>/dev/null || sed -i "s|AS_END|$WORK/runArend/AS_END|" "$WORK/as_end.script"
sed -i '' "s|AS_TAP|$WORK/runAtap/AS_TAP|" "$WORK/as_tap.script" 2>/dev/null || sed -i "s|AS_TAP|$WORK/runAtap/AS_TAP|" "$WORK/as_tap.script"
mkdir -p "$WORK/runAs1" "$WORK/runAs1b" "$WORK/runAs2" "$WORK/runArend" "$WORK/runAtap"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/as_s1.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAs1" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/as1.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/as_s1.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAs1b" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/as1b.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/as_s2.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAs2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/as2.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/as_end.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runArend" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/arend.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/as_tap.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAtap" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/atao.out" 2>&1
for f in as1 as1b as2 arend atao; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario AS $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# The chain parks BOTH provisionals (t=0.5 at x=742, then t=1 at x=810) and the
# END commits the LAST one; the tap commits nothing (the click-router fallback).
grep -q "^\[se] drag move kind=key node=Root x=742 y=406 pending t=0.5" "$WORK/as2.out" || { echo "FAIL: AS intermediate-provisional marker missing"; exit 1; }
grep -q "^\[se] drag move kind=key node=Root x=810 y=406 pending t=1" "$WORK/as2.out" || { echo "FAIL: AS final-provisional marker missing"; exit 1; }
grep -q "^\[se] drag end kind=key node=Root clip=walk ch=px from=0 to=1" "$WORK/arend.out" || { echo "FAIL: AS end-commit marker missing"; exit 1; }
grep -q "^\[se] drag end kind=key tap node=Root t=0" "$WORK/atao.out" || { echo "FAIL: AS tap marker missing"; exit 1; }
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
d = json.load(open(work + "/runArend/AS_END"))
ts = [k["t"] for k in d["anims"][0]["tracks"][0]["keys"]]
assert ts == [1.0, 2.0], "chain END did not land the last provisional: %s" % (ts,)
t = json.load(open(work + "/runAtap/AS_TAP"))
tt = [k["t"] for k in t["anims"][0]["tracks"][0]["keys"]]
assert tt == [0.0, 2.0], "TAP committed a retime (must fall back to the click router): %s" % (tt,)
print("as json witnesses ok (chain END [1,2], tap untouched [0,2])")
PYEOF
ASP_RC=$?
set -e
[ "$ASP_RC" = "0" ] || { echo "FAIL: scenario AS json witness"; exit 1; }
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def count_color(path, r, g, b, y0, y1, x0, x1):
    data, off, w, h, row = read_bmp(path)
    n = 0
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        for x in range(x0, x1):
            i = base + x * 3
            if data[i] == b and data[i + 1] == g and data[i + 2] == r:
                n += 1
    return n
WARN = (220, 120, 60)
s1 = work + "/runAs1/scene_editor.bmp"
s2 = work + "/runAs2/scene_editor.bmp"
end = work + "/runArend/scene_editor.bmp"
tap = work + "/runAtap/scene_editor.bmp"
# STEP 1: the marker sits at the FIRST provisional column [740,744) - neither
# the committed column nor the endpoint column.
a = count_color(s1, *WARN, y0=404, y1=408, x0=672, x1=676)
b = count_color(s1, *WARN, y0=404, y1=408, x0=740, x1=744)
c = count_color(s1, *WARN, y0=404, y1=408, x0=808, x1=812)
assert a == 0 and b == 16 and c == 0, "step 1 marker wrong (commit=%d mid742=%d end810=%d)" % (a, b, c)
# STEP 2: the SECOND provisional REPLACES the first - the marker moved again
# (742 column empty, 810 column full): continuous tracking through the chain.
a2 = count_color(s2, *WARN, y0=404, y1=408, x0=672, x1=676)
b2 = count_color(s2, *WARN, y0=404, y1=408, x0=740, x1=744)
c2 = count_color(s2, *WARN, y0=404, y1=408, x0=808, x1=812)
assert a2 == 0 and b2 == 0 and c2 == 16, "step 2 marker wrong (commit=%d mid742=%d end810=%d)" % (a2, b2, c2)
# SEAMLESS: the END marker band equals the step-2 band byte-for-byte.
def band(path, y0, y1, x0, x1):
    data, off, w, h, row = read_bmp(path)
    out = bytearray()
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        out += data[base + x0 * 3 : base + x1 * 3]
    return bytes(out)
assert band(s2, 404, 408, 672, 948) == band(end, 404, 408, 672, 948), "END band differs from step-2 (snap at release?)"
# TAP INERTNESS: the zero-move tap leaves the marker at its committed column.
t_old = count_color(tap, *WARN, y0=404, y1=408, x0=672, x1=676)
t_new = count_color(tap, *WARN, y0=404, y1=408, x0=808, x1=812)
assert t_old == 16 and t_new == 0, "tap moved the marker (old=%d new=%d)" % (t_old, t_new)
print("as chain px ok (742->810 tracking, END band == step-2 band, tap inert)")
PYEOF
ASS_RC=$?
set -e
[ "$ASS_RC" = "0" ] || { echo "FAIL: scenario AS pixel probe"; exit 1; }
# DETERMINISM: the step-1 rerun byte-identical.
cmp "$WORK/runAs1/scene_editor.bmp" "$WORK/runAs1b/scene_editor.bmp" || { echo "FAIL: scenario AS BMP not deterministic across runs"; exit 1; }
echo "scenario AS green (multi-step chain tracks the pointer through intermediate columns 742 then 810, END band == last step band byte-identical (seamless), zero-move tap commits nothing (click-router fallback intact), deterministic)"

echo "scene-editor check: all stages green (core oracles + 49 headless scenarios)"
# ---------------------------------------------------------------
# Scenario AT (Arc D deepening part 22): CURVE/GLYPH/READOUT LIVE PREVIEW under
# a key-marker drag - the R141 gap list's item. Part 21 moved the marker DOT
# mid-drag but the curve POLYLINE, the handle GLYPHS and the CUR VALUE READOUT
# still sampled the COMMITTED doc (they lagged until END). The core now threads
# the provisional key time (SeKeyOvr) through the samplers' time axis
# (se_anim_curve_at_tov / se_anim_sample_at_tov / se_anim_qsample_at_tov + the
# _ovr interpolators' ktov slot), and the renderer routes all three surfaces
# through it while a KEY drag is live. Seed: Root + walk clip (dur 2.0), px
# track t=0 key handled out(0.25,0.5)/in(-0.25,0.5) + t=2 key v=4 (the AQ
# shape - the handled key witnesses the glyphs), py track [(0,1),(2,3)] (the
# isolation sibling). Drag: the px t=0 marker (674,406) -> (810,406) parks
# p_key_t=1 (dyadic-exact); cursor seeks to t=1 so the readout sits where the
# clamp extension changes the value (committed V:2.1875 -> provisional V:0).
# WITNESSES:
#   - CONTINUITY (curve): the committed curve paints row 507 at x=877 and row
#     549 at x=709 (f32-emulated pins, MEASURED then pinned); mid-drag the SAME
#     columns paint the PROVISIONAL rows (524 / 553) and the committed rows go
#     clean - the polyline reshapes WITH the marker, not at release.
#   - GLYPHS: the IN glyph's blue footprint LEAVES the committed column
#     ([674,677)x[545,548): 9 -> 0) and FILLS the provisional one
#     ([775,778)x[545,548): 0 -> 9); the OUT glyph (hedit-selected -> pure
#     white SEL) moves the same way ([708,711) -> [843,846)). At END the OUT
#     glyph recolors white -> blue (the selection identity keys on the EXACT
#     stored time - the retime breaks the match; documented interaction, the
#     seamless pin accounts for it pixel-exactly below).
#   - READOUT: the CUR line's ink count drops (V:2.1875 -> V:0) mid-drag and
#     the post-END readout equals the mid-drag one byte-for-byte.
#   - MARKER anchor (R141 regression): the dot previews exactly as before
#     (committed column 16 -> 0, provisional 0 -> 16).
#   - DOC UNTOUCHED mid-drag (JSON: times AND handles original); END commits
#     [1,2] with v/handles riding verbatim; the py sibling stays committed in
#     BOTH frames; the fine form matches element-wise.
#   - SEAMLESS: the row band and the readout row are BYTE-IDENTICAL mid vs END;
#     the curve band differs ONLY at the 9-pixel OUT-glyph footprint (the SEL->
#     BZ recolor above) - every other pixel byte-equal.
#   - NEUTRALITY: the no-drag control paints the committed curve/glyphs/readout
#     at the hand-computed positions (the delegation path is the pre-part-22
#     sampler). DETERMINISM: the mid-drag rerun byte-identical.
# ---------------------------------------------------------------
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
def node(name, parent, px, py, pz):
    return {"name": name, "parent": parent, "px": px, "py": py, "pz": pz, "qx": 0.0, "qy": 0.0, "qz": 0.0, "qw": 1.0, "has_body": False, "body_half": 0.5, "body_grav": 1.0, "body_trigger": False, "lc_flags": 0, "mesh": -1}
doc = {
    "version": 3,
    "nodes": [node("Root", "", 0.0, 0.0, 0.0)],
    "statics": [], "boxes": [], "name": "", "notes": "", "props": [],
    "anims": [
        {"node": "Root", "name": "walk", "duration": 2.0, "is_loop": False,
         "tracks": [
             {"channel": "px", "keys": [
                 {"t": 0.0, "v": 0.0, "handles": {"in_dx": -0.25, "in_dy": 0.5, "out_dx": 0.25, "out_dy": 0.5}},
                 {"t": 2.0, "v": 4.0}
             ], "qkeys": []},
             {"channel": "py", "keys": [{"t": 0.0, "v": 1.0}, {"t": 2.0, "v": 3.0}], "qkeys": []}
         ]}
    ]
}
with open(work + "/seed_at.json", "w") as f:
    json.dump(doc, f, separators=(",", ":"))
print("seed_at.json written (Root + walk clip, px handled t=0, py sibling)")
PYEOF
cat > "$WORK/at_ctrl.script" <<'EOF'
select 0
animseek 1
key 104
EOF
cat > "$WORK/at_mid.script" <<'EOF'
select 0
animseek 1
key 104
dragdown 674 406
dragmove 810 406
save AT_MID
EOF
cat > "$WORK/at_end.script" <<'EOF'
select 0
animseek 1
key 104
dragdown 674 406
dragmove 810 406
dragup 810 406
save AT_END
EOF
cat > "$WORK/at_fine.script" <<'EOF'
select 0
animseek 1
key 104
dragdown 674 406
dragmove 810 406
dragup 810 406
save AT_FINE
EOF
sed -i '' "s|AT_MID|$WORK/runAtmid/AT_MID|" "$WORK/at_mid.script" 2>/dev/null || sed -i "s|AT_MID|$WORK/runAtmid/AT_MID|" "$WORK/at_mid.script"
sed -i '' "s|AT_END|$WORK/runAtend/AT_END|" "$WORK/at_end.script" 2>/dev/null || sed -i "s|AT_END|$WORK/runAtend/AT_END|" "$WORK/at_end.script"
sed -i '' "s|AT_FINE|$WORK/runAtfine/AT_FINE|" "$WORK/at_fine.script" 2>/dev/null || sed -i "s|AT_FINE|$WORK/runAtfine/AT_FINE|" "$WORK/at_fine.script"
mkdir -p "$WORK/runAtctrl" "$WORK/runAtmid" "$WORK/runAtmid2" "$WORK/runAtend" "$WORK/runAtend2" "$WORK/runAtfine"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/at_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAtctrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_at.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/atctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/at_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAtmid" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_at.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/atmid.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/at_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAtmid2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_at.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/atmid2.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/at_end.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAtend" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_at.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/atend.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/at_end.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAtend2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_at.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/atend2.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/at_fine.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAtfine" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_at.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/arfine22.out" 2>&1
for f in atctrl atmid atmid2 atend atend2 arfine22; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario AT $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
grep -q "^\[se] drag start kind=key node=Root clip=walk ch=px t=0" "$WORK/atend.out" || { echo "FAIL: AT key-grab marker missing"; exit 1; }
grep -q "^\[se] drag move kind=key node=Root x=810 y=406 pending t=1" "$WORK/atmid.out" || { echo "FAIL: AT provisional-park marker missing"; exit 1; }
grep -q "^\[se] drag end kind=key node=Root clip=walk ch=px from=0 to=1" "$WORK/atend.out" || { echo "FAIL: AT retime-commit marker missing"; exit 1; }
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
m = json.load(open(work + "/runAtmid/AT_MID"))
ts_m = [k["t"] for k in m["anims"][0]["tracks"][0]["keys"]]
assert ts_m == [0.0, 2.0], "doc mutated mid-drag (neutrality broken): %s" % (ts_m,)
hh = m["anims"][0]["tracks"][0]["keys"][0]["handles"]
assert hh["out_dx"] == 0.25 and hh["out_dy"] == 0.5 and hh["in_dx"] == -0.25 and hh["in_dy"] == 0.5, "handles drifted mid-drag: %s" % (hh,)
ts_py_m = [k["t"] for k in m["anims"][0]["tracks"][1]["keys"]]
assert ts_py_m == [0.0, 2.0], "py track drifted mid-drag: %s" % (ts_py_m,)
d = json.load(open(work + "/runAtend/AT_END"))
ts = [k["t"] for k in d["anims"][0]["tracks"][0]["keys"]]
vs = [k["v"] for k in d["anims"][0]["tracks"][0]["keys"]]
assert ts == [1.0, 2.0], "END commit did not land the provisional time: %s" % (ts,)
assert vs == [0.0, 4.0], "retimed values wrong (value must ride verbatim): %s" % (vs,)
he = d["anims"][0]["tracks"][0]["keys"][0]["handles"]
assert he["out_dx"] == 0.25 and he["out_dy"] == 0.5 and he["in_dx"] == -0.25 and he["in_dy"] == 0.5, "END handles must ride verbatim: %s" % (he,)
ts2 = [k["t"] for k in d["anims"][0]["tracks"][1]["keys"]]
assert ts2 == [0.0, 2.0], "py track drifted at END: %s" % (ts2,)
f = json.load(open(work + "/runAtfine/AT_FINE"))
tf = [k["t"] for k in f["anims"][0]["tracks"][0]["keys"]]
vf = [k["v"] for k in f["anims"][0]["tracks"][0]["keys"]]
assert tf == [1.0, 2.0] and vf == [0.0, 4.0], "fine-form retime differs: %s %s" % (tf, vf)
print("at json witnesses ok (mid-untouched [0,2]+handles, END [1,2] v[0,4] handles verbatim, fine == end, py untouched)")
PYEOF
ATJ_RC=$?
set -e
[ "$ATJ_RC" = "0" ] || { echo "FAIL: scenario AT json witness"; exit 1; }
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def at(tup, x, y):
    data, off, w, h, row = tup
    base = off + (h - 1 - y) * row
    i = base + x * 3
    return (data[i + 2], data[i + 1], data[i])
def count(tup, r, g, b, y0, y1, x0, x1):
    n = 0
    for y in range(y0, y1):
        for x in range(x0, x1):
            if at(tup, x, y) == (r, g, b): n += 1
    return n
BZ = (30, 100, 255)    # bezier-attributed curve + unselected glyph blue
SEL = (255, 255, 255)  # hedit-selected glyph pure white (distinct from CUR 250)
INK = (225, 228, 235)
WARN = (220, 120, 60)
ctrl = read_bmp(work + "/runAtctrl/scene_editor.bmp")
mid = read_bmp(work + "/runAtmid/scene_editor.bmp")
end = read_bmp(work + "/runAtend/scene_editor.bmp")
# CONTINUITY (the hand-computed f32-emulated cubic pins, MEASURED then pinned):
# the committed curve paints x=877 at row 507 and x=709 at row 549; the
# provisional curve (p_key_t=1: the clamp region extends to t=1, the segment
# [1,2] re-parameterizes) paints the SAME columns at rows 524 / 553. Mid-drag
# the curve pixels MOVED to the provisional rows and the committed rows went
# clean - the polyline reshapes WITH the marker.
assert at(ctrl, 877, 507) == BZ, "control curve row 507 @x=877 missing (committed sampling broken?)"
assert at(mid, 877, 524) == BZ, "MID-DRAG curve row 524 @x=877 missing - curve NOT reshaping live (lag defect?)"
assert at(mid, 877, 507) != BZ, "MID-DRAG kept the committed curve row 507 @x=877"
assert at(ctrl, 877, 524) != BZ, "control painted the provisional curve row 524 @x=877"
assert at(ctrl, 709, 549) == BZ, "control curve row 549 @x=709 missing"
assert at(mid, 709, 553) == BZ, "MID-DRAG curve row 553 @x=709 missing (clamp extension?)"
assert at(mid, 709, 549) != BZ, "MID-DRAG kept the committed curve row 549 @x=709"
assert at(ctrl, 709, 553) != BZ, "control painted the provisional curve row 553 @x=709"
# GLYPHS: the IN glyph's blue footprint leaves the committed column and fills
# the provisional one (t_g = p_key_t + in_dx = 0.75 -> x 776); the OUT glyph
# (hedit-selected -> SEL white) moves the same way (t_g = 1.25 -> x 844).
assert count(ctrl, *BZ, 545, 548, 674, 677) == 9, "control IN glyph footprint incomplete"
assert count(mid, *BZ, 545, 548, 674, 677) == 0, "MID-DRAG kept the committed IN glyph"
assert count(mid, *BZ, 545, 548, 775, 778) == 9, "MID-DRAG provisional IN glyph footprint incomplete"
assert count(end, *BZ, 545, 548, 775, 778) == 9, "END IN glyph lost the provisional position"
assert count(ctrl, *SEL, 545, 548, 708, 711) == 9, "control OUT glyph (selected) footprint incomplete"
assert count(mid, *SEL, 545, 548, 708, 711) == 0, "MID-DRAG kept the committed OUT glyph"
assert count(mid, *SEL, 545, 548, 843, 846) == 9, "MID-DRAG provisional OUT glyph footprint incomplete"
assert count(ctrl, *SEL, 545, 548, 843, 846) == 0, "control painted the provisional OUT glyph"
# The END recolor: the selection identity keys on the EXACT stored time, so
# the retime breaks the match - the OUT glyph paints BLUE at the SAME position
# (the geometry landed; only the selection color follows the committed identity).
assert count(end, *BZ, 545, 548, 843, 846) == 9, "END OUT glyph blue footprint incomplete"
assert count(end, *SEL, 545, 548, 843, 846) == 0, "END kept the stale selection color"
# READOUT: the CUR line's ink drops mid-drag (V:2.1875 -> V:0 - the clamp
# extension at the cursor's t=1) and the post-END readout equals mid-drag.
ink_c = count(ctrl, *INK, 378, 390, 680, 940)
ink_m = count(mid, *INK, 378, 390, 680, 940)
ink_e = count(end, *INK, 378, 390, 680, 940)
assert ink_c == 167 and ink_m == 113 and ink_e == 113, "readout ink wrong (ctrl=%d mid=%d end=%d)" % (ink_c, ink_m, ink_e)
# MARKER anchor (R141 regression): the dot previews exactly as before.
assert count(ctrl, *WARN, 404, 408, 672, 676) == 16 and count(mid, *WARN, 404, 408, 672, 676) == 0, "marker committed column wrong"
assert count(mid, *WARN, 404, 408, 808, 812) == 16 and count(end, *WARN, 404, 408, 808, 812) == 16, "marker provisional column wrong"
# SEAMLESS: the row band and the readout row are BYTE-IDENTICAL mid vs END.
def band(tup, y0, y1, x0, x1):
    data, off, w, h, row = tup
    out = bytearray()
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        out += data[base + x0 * 3 : base + x1 * 3]
    return bytes(out)
assert band(mid, 396, 440, 672, 948) == band(end, 396, 440, 672, 948), "END row band differs from mid-drag (snap at release?)"
assert band(mid, 378, 390, 674, 946) == band(end, 378, 390, 674, 946), "END readout row differs from mid-drag"
# The curve band differs ONLY at the 9-pixel OUT-glyph footprint (the documented
# SEL->BZ recolor): every OTHER pixel byte-equal, and the footprint itself holds
# SEL mid / BZ at END (the geometry landed identically).
bm = band(mid, 498, 555, 674, 947)
be = band(end, 498, 555, 674, 947)
diffs = [i for i in range(len(bm)) if bm[i] != be[i]]
pts = set()
for i in diffs:
    px = i // 3
    pts.add((674 + px % 273, 498 + px // 273))
expected_pts = set((x, y) for x in range(843, 846) for y in range(545, 548))
assert pts == expected_pts, "curve band mid/end diff outside the OUT-glyph footprint: %s" % (sorted(pts),)
print("at continuity px ok (x=877: 507->524, x=709: 549->553; IN glyph 674->775; OUT SEL 708->843; readout 167->113; seamless bands exact)")
PYEOF
ATP_RC=$?
set -e
[ "$ATP_RC" = "0" ] || { echo "FAIL: scenario AT pixel probe"; exit 1; }
# DETERMINISM: the mid-drag and END reruns byte-identical.
cmp "$WORK/runAtmid/scene_editor.bmp" "$WORK/runAtmid2/scene_editor.bmp" || { echo "FAIL: scenario AT mid BMP not deterministic across runs"; exit 1; }
cmp "$WORK/runAtend/scene_editor.bmp" "$WORK/runAtend2/scene_editor.bmp" || { echo "FAIL: scenario AT end BMP not deterministic across runs"; exit 1; }
echo "scenario AT green (curve polyline + glyphs + CUR readout reshape live mid-drag at the hand-computed provisional positions, marker anchor intact, doc untouched mid-drag, END bands == mid bands byte-identical except the documented selection recolor (seamless), py sibling isolated, fine form identical, deterministic)"
# ---------------------------------------------------------------
# Scenario AU (Arc D deepening part 22): the time-override's ISOLATION, the
# MULTI-STEP continuity chain, the TAP inertness and the START-only neutrality -
# the part-21 AS shape extended to the sampled surfaces. Seed: seed_at.json
# (the AT shape: px handled t=0 + t=2 v=4; py [(0,1),(2,3)]). Witnesses:
#   - CHAIN: two dragmoves park t=0.5 then t=1; the curve at x=877 paints THREE
#     distinct rows across ctrl / step1 / step2 (507 / 512 / 524 - the polyline
#     tracks the pointer through the INTERMEDIATE provisional, not just the
#     endpoint), and the docs stay untouched through both steps.
#   - PY-LANE ISOLATION: cycling the active channel to py ('t' = 116 BEFORE the
#     hedit arm - the hedit-mode binding switch leaves 't' unbound by design)
#     and dragging the py t=0 marker reshapes the PY curve mid-drag (cyan rows
#     513 -> 526 at x=877, 533 -> 553 at x=775 - position-pinned probes: the
#     cyan COUNTS are identical ctrl vs mid because the spans shift, the R140
#     measurement lesson), while the px track stays committed in the JSON
#     (times AND handles) and the px row's marker keeps its committed footprint
#     (the trk_i gate's pixel witness). The py readout ink changes too.
#   - TAP INERTNESS: a zero-move tap on the marker commits nothing (the
#     click-router fallback keeps its semantics with the preview present).
#   - START-ONLY NEUTRALITY: a dragdown WITHOUT a MOVE paints frames BYTE-
#     IDENTICAL to the control (START seeds p_key_t with the baseline - the
#     first painted frame equals the committed one on every surface).
#   - DETERMINISM: the step-2 rerun byte-identical.
# ---------------------------------------------------------------
cat > "$WORK/au_ctrl.script" <<'EOF'
select 0
animseek 1
key 104
EOF
cat > "$WORK/au_s1.script" <<'EOF'
select 0
animseek 1
key 104
dragdown 674 406
dragmove 742 406
save AU_S1
EOF
cat > "$WORK/au_s2.script" <<'EOF'
select 0
animseek 1
key 104
dragdown 674 406
dragmove 742 406
dragmove 810 406
save AU_S2
EOF
cat > "$WORK/au_py.script" <<'EOF'
select 0
animseek 1
key 116
key 104
dragdown 674 428
dragmove 810 428
save AU_PY
dragup 810 428
save AU_PE
EOF
cat > "$WORK/au_pyctrl.script" <<'EOF'
select 0
animseek 1
key 116
key 104
EOF
# The MID-DRAG py frame: the script ENDS at the dragmove (no dragup), so the
# final painted frame carries the LIVE gesture state (the AR idiom) - the
# marker-isolation probe below witnesses the mid-drag instant, not the
# post-commit one.
cat > "$WORK/au_pymid.script" <<'EOF'
select 0
animseek 1
key 116
key 104
dragdown 674 428
dragmove 810 428
EOF
cat > "$WORK/au_tap.script" <<'EOF'
select 0
animseek 1
key 104
dragdown 674 406
dragup 674 406
save AU_TAP
EOF
cat > "$WORK/au_start.script" <<'EOF'
select 0
animseek 1
key 104
dragdown 674 406
EOF
sed -i '' "s|AU_S1|$WORK/runAus1/AU_S1|" "$WORK/au_s1.script" 2>/dev/null || sed -i "s|AU_S1|$WORK/runAus1/AU_S1|" "$WORK/au_s1.script"
sed -i '' "s|AU_S2|$WORK/runAus2/AU_S2|" "$WORK/au_s2.script" 2>/dev/null || sed -i "s|AU_S2|$WORK/runAus2/AU_S2|" "$WORK/au_s2.script"
sed -i '' "s|AU_PY|$WORK/runAupy/AU_PY|" "$WORK/au_py.script" 2>/dev/null || sed -i "s|AU_PY|$WORK/runAupy/AU_PY|" "$WORK/au_py.script"
sed -i '' "s|AU_PE|$WORK/runAupy/AU_PE|" "$WORK/au_py.script" 2>/dev/null || sed -i "s|AU_PE|$WORK/runAupy/AU_PE|" "$WORK/au_py.script"
sed -i '' "s|AU_TAP|$WORK/runAutap/AU_TAP|" "$WORK/au_tap.script" 2>/dev/null || sed -i "s|AU_TAP|$WORK/runAutap/AU_TAP|" "$WORK/au_tap.script"
mkdir -p "$WORK/runAuctrl" "$WORK/runAus1" "$WORK/runAus2" "$WORK/runAus2b" "$WORK/runAupy" "$WORK/runAupyctrl" "$WORK/runAupymid" "$WORK/runAutap" "$WORK/runAustart"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/au_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAuctrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_at.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/auctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/au_s1.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAus1" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_at.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aus1.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/au_s2.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAus2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_at.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aus2.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/au_s2.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAus2b" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_at.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aus2b.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/au_py.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAupy" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_at.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aupy.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/au_pyctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAupyctrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_at.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aupyctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/au_pymid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAupymid" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_at.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aupymid.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/au_tap.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAutap" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_at.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/autap.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/au_start.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAustart" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_at.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/austart.out" 2>&1
for f in auctrl aus1 aus2 aus2b aupy aupyctrl aupymid autap austart; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario AU $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
grep -q "^\[se] drag move kind=key node=Root x=742 y=406 pending t=0.5" "$WORK/aus2.out" || { echo "FAIL: AU intermediate-provisional marker missing"; exit 1; }
grep -q "^\[se] drag move kind=key node=Root x=810 y=406 pending t=1" "$WORK/aus2.out" || { echo "FAIL: AU final-provisional marker missing"; exit 1; }
grep -q "^\[se] anim trackcycle from=px to=py" "$WORK/aupy.out" || { echo "FAIL: AU channel-cycle marker missing"; exit 1; }
grep -q "^\[se] drag end kind=key node=Root clip=walk ch=py from=0 to=1" "$WORK/aupy.out" || { echo "FAIL: AU py retime-commit marker missing"; exit 1; }
grep -q "^\[se] drag end kind=key tap node=Root t=0" "$WORK/autap.out" || { echo "FAIL: AU tap marker missing"; exit 1; }
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
s1 = json.load(open(work + "/runAus1/AU_S1"))
s2 = json.load(open(work + "/runAus2/AU_S2"))
ts1 = [k["t"] for k in s1["anims"][0]["tracks"][0]["keys"]]
ts2 = [k["t"] for k in s2["anims"][0]["tracks"][0]["keys"]]
assert ts1 == [0.0, 2.0] and ts2 == [0.0, 2.0], "chain mutated the doc mid-drag: %s %s" % (ts1, ts2)
py = json.load(open(work + "/runAupy/AU_PY"))
pe = json.load(open(work + "/runAupy/AU_PE"))
px_mid = [k["t"] for k in py["anims"][0]["tracks"][0]["keys"]]
hh = py["anims"][0]["tracks"][0]["keys"][0]["handles"]
assert px_mid == [0.0, 2.0], "px track drifted during the py drag: %s" % (px_mid,)
assert hh["out_dx"] == 0.25 and hh["out_dy"] == 0.5 and hh["in_dx"] == -0.25 and hh["in_dy"] == 0.5, "px handles drifted: %s" % (hh,)
py_mid = [k["t"] for k in py["anims"][0]["tracks"][1]["keys"]]
assert py_mid == [0.0, 2.0], "py doc mutated mid-drag: %s" % (py_mid,)
px_end = [k["t"] for k in pe["anims"][0]["tracks"][0]["keys"]]
py_end = [k["t"] for k in pe["anims"][0]["tracks"][1]["keys"]]
pv_end = [k["v"] for k in pe["anims"][0]["tracks"][1]["keys"]]
assert px_end == [0.0, 2.0], "px track drifted at END (isolation broken): %s" % (px_end,)
assert py_end == [1.0, 2.0] and pv_end == [1.0, 3.0], "py END commit wrong: %s %s" % (py_end, pv_end)
tap = json.load(open(work + "/runAutap/AU_TAP"))
tt = [k["t"] for k in tap["anims"][0]["tracks"][0]["keys"]]
assert tt == [0.0, 2.0], "TAP committed a retime (must fall back to the click router): %s" % (tt,)
print("au json witnesses ok (chain untouched, py-drag px isolated +handles verbatim, py END [1,2] v[1,3], tap untouched)")
PYEOF
AUJ_RC=$?
set -e
[ "$AUJ_RC" = "0" ] || { echo "FAIL: scenario AU json witness"; exit 1; }
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def at(tup, x, y):
    data, off, w, h, row = tup
    base = off + (h - 1 - y) * row
    i = base + x * 3
    return (data[i + 2], data[i + 1], data[i])
def count(tup, r, g, b, y0, y1, x0, x1):
    n = 0
    for y in range(y0, y1):
        for x in range(x0, x1):
            if at(tup, x, y) == (r, g, b): n += 1
    return n
def band(tup, y0, y1, x0, x1):
    data, off, w, h, row = tup
    out = bytearray()
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        out += data[base + x0 * 3 : base + x1 * 3]
    return bytes(out)
BZ = (30, 100, 255)
CY = (70, 190, 230)   # LINEAR cyan (the py track's attribution hue)
INK = (225, 228, 235)
WARN = (220, 120, 60)
ctrl = read_bmp(work + "/runAuctrl/scene_editor.bmp")
s1 = read_bmp(work + "/runAus1/scene_editor.bmp")
s2 = read_bmp(work + "/runAus2/scene_editor.bmp")
pyc = read_bmp(work + "/runAupyctrl/scene_editor.bmp")
pyf = read_bmp(work + "/runAupy/scene_editor.bmp")
pymid = read_bmp(work + "/runAupymid/scene_editor.bmp")
start = read_bmp(work + "/runAustart/scene_editor.bmp")
# CHAIN: three distinct rows at x=877 across ctrl / step1 / step2 (507 / 512 /
# 524 - the MEASURED pins): the polyline tracks the INTERMEDIATE provisional.
assert at(ctrl, 877, 507) == BZ and at(s1, 877, 512) == BZ and at(s2, 877, 524) == BZ, "chain curve rows wrong"
assert at(s1, 877, 507) != BZ and at(s1, 877, 524) != BZ, "step 1 kept a non-intermediate row"
assert at(s2, 877, 512) != BZ, "step 2 kept the step-1 row"
# PY-LANE: the committed py curve paints row 513 at x=877 and 533 at x=775;
# mid-drag (p_key_t=1) the SAME columns paint 526 / 553. POSITION-PINNED probes
# only - the cyan COUNTS are identical ctrl vs mid (the spans shift, the R140
# measurement lesson: counts can lie, pinned rows cannot).
assert at(pyc, 877, 513) == CY, "control py curve row 513 @x=877 missing"
assert at(pyf, 877, 526) == CY, "MID-DRAG py curve row 526 @x=877 missing - py lane NOT reshaping?"
assert at(pyf, 877, 513) != CY, "MID-DRAG kept the committed py curve row 513"
assert at(pyc, 775, 533) == CY, "control py curve row 533 @x=775 missing"
assert at(pyf, 775, 553) == CY, "MID-DRAG py curve row 553 @x=775 missing (clamp extension?)"
assert at(pyf, 775, 533) != CY, "MID-DRAG kept the committed py curve row 533"
# The py readout ink changes (V:2 -> V:1 - the clamp extension at the cursor).
ink_c = count(pyc, *INK, 378, 390, 680, 940)
ink_m = count(pyf, *INK, 378, 390, 680, 940)
assert ink_c == 105 and ink_m == 101, "py readout ink wrong (ctrl=%d mid=%d)" % (ink_c, ink_m)
# MARKER isolation: the py row's marker previews (committed column 16 -> 0,
# provisional 0 -> 16) while the px row's marker KEEPS its committed footprint
# (the trk_i gate's pixel witness - a drag on one track never touches another).
assert count(pyc, *WARN, 426, 430, 672, 676) == 16 and count(pyf, *WARN, 426, 430, 672, 676) == 0, "py marker committed column wrong"
assert count(pyc, *WARN, 426, 430, 808, 812) == 0 and count(pyf, *WARN, 426, 430, 808, 812) == 16, "py marker provisional column wrong"
assert count(pyc, *WARN, 404, 408, 672, 676) == 16 and count(pyf, *WARN, 404, 408, 672, 676) == 16, "px marker drifted during the py drag (isolation broken)"
# MID-DRAG marker isolation (the live-gesture frame - the script ends at the
# dragmove): the py marker previews at the provisional column WHILE the px
# marker keeps its committed footprint (the trk_i gate's mid-drag pixel
# witness - the tooth-2 mutation target: dropping the gate drifts the px
# marker here).
assert count(pymid, *WARN, 426, 430, 808, 812) == 16, "MID-DRAG py marker not at the provisional column"
assert count(pymid, *WARN, 404, 408, 672, 676) == 16, "MID-DRAG px marker drifted (isolation broken)"
assert count(pymid, *WARN, 404, 408, 808, 812) == 0, "MID-DRAG px marker painted the provisional column"
# START-ONLY NEUTRALITY: a dragdown without a MOVE paints frames BYTE-IDENTICAL
# to the control on every sampled surface (the START baseline seed).
assert band(start, 378, 390, 674, 946) == band(ctrl, 378, 390, 674, 946), "start-only readout differs from control"
assert band(start, 396, 440, 672, 948) == band(ctrl, 396, 440, 672, 948), "start-only row band differs from control"
assert band(start, 498, 555, 674, 947) == band(ctrl, 498, 555, 674, 947), "start-only curve band differs from control"
print("au px ok (chain 507/512/524, py lane 513->526 + 533->553, readout 105->101, markers isolated, start-only byte-identical)")
PYEOF
AUP_RC=$?
set -e
[ "$AUP_RC" = "0" ] || { echo "FAIL: scenario AU pixel probe"; exit 1; }
# DETERMINISM: the step-2 rerun byte-identical.
cmp "$WORK/runAus2/scene_editor.bmp" "$WORK/runAus2b/scene_editor.bmp" || { echo "FAIL: scenario AU BMP not deterministic across runs"; exit 1; }
echo "scenario AU green (multi-step chain tracks intermediate provisionals 507/512/524, py-lane drag isolates px element-wise (JSON + mid-drag AND post-commit markers), py curve/readout reshape live, tap commits nothing, start-only frames byte-identical to control, deterministic)"

# ---------------------------------------------------------------
# Scenario AV (Arc D deepening part 23): BLEND-WEIGHT READOUT LIVE PREVIEW -
# the R142 gap-list item ("blend-weight readout preview (blend/additive
# readout overrides stay committed mid-drag)"). Part 22 moved the CUR VALUE
# readout under a KEY drag, but the BLEND-AWARE readout override kept its
# COMMITTED window mid-drag: while a blend-edge/body drag slid the window,
# the blended value lagged until END. The core now carries a SeBlendOvr POD
# (active + blend_idx + p_start/p_dur) whose element-wise identity gate rides
# inside se_blend_ovr_win + the se_anim_*_blend_at_ovr twins; the renderer
# hoists ONE bovr construction (the kind gate, the R142 kovr precedent) and
# routes the grabbed blend's INSIDE test + weight through it. Seed: Root +
# alpha (px 0->4) + beta (px 8->0, the AO shape with the endpoints swapped so
# the two clips DIVERGE at the cursor: alpha(1)=2, beta(1)=4) + blend
# alpha->beta [0.5, 1.0]. Cursor seeks to t=1 (INSIDE the committed window:
# w=0.5 -> V:3). Drag: the body interior (780,400) -> (814,400) parks
# p_start=0.75 (dyadic-exact: the f32 pixel-time round trip lands on 0.25 at
# THIS press position - MEASURED) -> provisional window [0.75, 1.75], w=0.25
# -> V:2.5. WITNESSES:
#   - CONTINUITY (position-pinned, the R140/R142 lesson - counts can lie):
#     the digit cell [742,747) swaps its "3" pattern for the "2" pattern
#     (pinned pixels (742,380) ctrl-ink/mid-clean and (742,386) mid-ink/
#     ctrl-clean - MEASURED then pinned); the NEW text cells light up (the
#     "." dot [749,751): 0 -> 4 ink; the "5" [754,759): 0 -> 17); the readout
#     ink count moves 108 -> 129 (secondary - the pinned cells are
#     load-bearing). The shade continuity anchor holds (R139: left band
#     [742,776) 1428 -> 0, right band [878,912) 0 -> 1428).
#   - SEAMLESS: the readout row band, the row/shade band and the curve band
#     are BYTE-IDENTICAL mid vs END (the post-END committed window == the
#     provisional window by construction - no snap at release). The FULL-FRAME
#     diff is pinned to the STATUS BAND ONLY (y >= 588): the dirty/undo flag
#     chrome ([*] UNDO:U vs [-] UNDO:-) is the expected commit-state change,
#     nothing else moves.
#   - DOC UNTOUCHED mid-drag (the fine-form save before dragup keeps [0.5,
#     1.0]); END commits [0.75, 1.0] EXACTLY (duration fixed); undo restores
#     byte-exactly; the fine multi-line form edits identically.
#   - NEUTRALITY: the no-drag control paints the committed readout (V:3) at
#     the hand-computed position; the pre-part-23 frames stay byte-identical
#     (the full suite re-proves it - every prior scenario pins exact ink
#     counts/positions). DETERMINISM: the mid-drag and END reruns
#     byte-identical. PLAY-LOCK: the body drag refuses mid-play uniformly.
# ---------------------------------------------------------------
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
def skey(t, v):
    return {"t": t, "v": v}
def node(name, parent, px, py, pz):
    return {"name": name, "parent": parent, "px": px, "py": py, "pz": pz, "qx": 0.0, "qy": 0.0, "qz": 0.0, "qw": 1.0, "has_body": False, "body_half": 0.5, "body_grav": 1.0, "body_trigger": False, "lc_flags": 0, "mesh": -1}
doc = {
    "version": 3,
    "nodes": [node("Root", "", 0.0, 0.0, 0.0)],
    "statics": [], "boxes": [], "name": "", "notes": "", "props": [],
    "anims": [
        {"node": "Root", "name": "alpha", "duration": 2.0, "is_loop": False,
         "tracks": [{"channel": "px", "keys": [skey(0.0, 0.0), skey(2.0, 4.0)], "qkeys": []},
                    {"channel": "py", "keys": [skey(0.0, 1.0), skey(2.0, 1.0)], "qkeys": []}]},
        {"node": "Root", "name": "beta", "duration": 2.0, "is_loop": False,
         "tracks": [{"channel": "px", "keys": [skey(0.0, 8.0), skey(2.0, 0.0)], "qkeys": []},
                    {"channel": "py", "keys": [skey(0.0, 1.0), skey(2.0, 1.0)], "qkeys": []}]}
    ],
    "blends": [{"node": "Root", "clip_a": "alpha", "clip_b": "beta", "start": 0.5, "duration": 1.0}]
}
with open(work + "/seed_av.json", "w") as f:
    json.dump(doc, f, separators=(",", ":"))
print("seed_av.json written (Root + alpha/beta diverging px + blend window [0.5, 1.5])")
PYEOF
cat > "$WORK/av_ctrl.script" <<'EOF'
select 0
key 104
animseek 1
EOF
# Mid-drag: the fine form stops BEFORE dragup, so the final BMP is the LIVE
# PREVIEW frame (the readout at V:2.5, the shade at the provisional window)
# and the save witnesses the doc-untouched neutrality ([0.5, 1.0] persists).
cat > "$WORK/av_mid.script" <<'EOF'
select 0
key 104
animseek 1
dragdown 780 400
dragmove 814 400
save AV_MID
EOF
cat > "$WORK/av_drag.script" <<'EOF'
select 0
key 104
animseek 1
drag 780 400 814 400
save AV_EDITED
EOF
cat > "$WORK/av_undo.script" <<'EOF'
select 0
key 104
animseek 1
drag 780 400 814 400
undo
save AV_UNDONE
EOF
cat > "$WORK/av_fine.script" <<'EOF'
select 0
key 104
animseek 1
dragdown 780 400
dragmove 814 400
dragup 814 400
save AV_FINE
EOF
# Placeholder -> absolute path substitution (the scenario A idiom).
sed -i '' "s|AV_MID|$WORK/runAvmid/AV_MID|" "$WORK/av_mid.script" 2>/dev/null || sed -i "s|AV_MID|$WORK/runAvmid/AV_MID|" "$WORK/av_mid.script"
sed -i '' "s|AV_EDITED|$WORK/runAvdrag/AV_EDITED|" "$WORK/av_drag.script" 2>/dev/null || sed -i "s|AV_EDITED|$WORK/runAvdrag/AV_EDITED|" "$WORK/av_drag.script"
sed -i '' "s|AV_UNDONE|$WORK/runAvundo/AV_UNDONE|" "$WORK/av_undo.script" 2>/dev/null || sed -i "s|AV_UNDONE|$WORK/runAvundo/AV_UNDONE|" "$WORK/av_undo.script"
sed -i '' "s|AV_FINE|$WORK/runAvfine/AV_FINE|" "$WORK/av_fine.script" 2>/dev/null || sed -i "s|AV_FINE|$WORK/runAvfine/AV_FINE|" "$WORK/av_fine.script"
mkdir -p "$WORK/runAvctrl" "$WORK/runAvmid" "$WORK/runAvmid2" "$WORK/runAvdrag" "$WORK/runAvdrag2" "$WORK/runAvundo" "$WORK/runAvfine"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/av_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAvctrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_av.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/avctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/av_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAvmid" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_av.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/avmid.out" 2>&1
# Part 46 (binding/render audit): the rerun leg re-executes av_mid.script
# itself (the AQ/AR/AT/CJ same-script idiom) instead of a paired av_mid2
# script with a DIFFERENT save path. The status bar paints the session save
# path (render.blood se_r_status, x=560), so cross-path reruns compared BMPs
# whose path label differed - latent non-determinism whenever WORK is short
# enough for the label to fit the pane (mktemp's long path clips it away,
# which masked the artifact in production; MEASURED: 474 differing bytes on
# rows 588-594 under a 6-char WORK dir, byte-identical under the long one).
# Same script -> same save path -> the label stays identical at ANY WORK
# length. The rerun overwrites runAvmid/AV_MID with byte-identical content
# (the doc is deterministic across runs - the JSON witness below still reads
# the original absolute path).
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/av_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAvmid2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_av.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/avmid2.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/av_drag.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAvdrag" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_av.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/avdrag.out" 2>&1
# Same-script rerun (the part-46 determinism idiom - see the av_mid leg above).
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/av_drag.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAvdrag2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_av.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/avdrag2.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/av_undo.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAvundo" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_av.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/avundo.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/av_fine.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAvfine" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_av.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/avfine.out" 2>&1
for f in avctrl avmid avmid2 avdrag avdrag2 avundo avfine; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario AV $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# The grab resolved the PAINTED shade INTERIOR (the body kind) and the MOVE
# parked the translated window (start 0.5 -> 0.75, duration FIXED at 1).
grep -q "^\[se] drag start kind=blendbody node=Root clips=alpha/beta edge=none start=0.5 dur=1" "$WORK/avdrag.out" || { echo "FAIL: AV body-grab marker missing"; exit 1; }
grep -q "^\[se] drag move kind=blendbody node=Root clips=alpha/beta x=814 y=400 pending start=0.75 dur=1" "$WORK/avmid.out" || { echo "FAIL: AV body-move pending marker missing"; exit 1; }
grep -q "^\[se] drag end kind=blendbody node=Root clips=alpha/beta edge=none from start=0.5 dur=1 to start=0.75 dur=1" "$WORK/avdrag.out" || { echo "FAIL: AV body-commit marker missing"; exit 1; }
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
# DOC-UNTOUCHED-MID-DRAG: the save before dragup carries the ORIGINAL window.
m = json.load(open(work + "/runAvmid/AV_MID"))
bm = m["blends"][0]
assert bm["node"] == "Root" and bm["clip_a"] == "alpha" and bm["clip_b"] == "beta", "blend triple drifted: %s" % (bm,)
assert bm["start"] == 0.5 and bm["duration"] == 1.0, "doc mutated mid-drag (neutrality broken): %s" % (bm,)
# END commits the STORED provisional EXACTLY (start 0.75 - the f32 pixel-time
# round trip at THIS press position is dyadic-exact, MEASURED; duration fixed).
d = json.load(open(work + "/runAvdrag/AV_EDITED"))
bd = d["blends"][0]
assert bd["start"] == 0.75, "END commit did not land the provisional start exactly: %s" % (bd["start"],)
assert bd["duration"] == 1.0, "BODY drag changed the duration (must stay FIXED at 1.0): %s" % (bd["duration"],)
assert "ease" not in bd, "linear blend emitted an ease field (omit_empty broken): %s" % (bd,)
# UNDO cascade: the pre-drag window restores byte-for-byte.
u = json.load(open(work + "/runAvundo/AV_UNDONE"))
bu = u["blends"][0]
assert bu["start"] == 0.5 and bu["duration"] == 1.0, "undo did not restore the prior window: %s" % (bu,)
# The fine-grained multi-line form edits IDENTICALLY.
f = json.load(open(work + "/runAvfine/AV_FINE"))
bf = f["blends"][0]
assert bf["start"] == 0.75 and bf["duration"] == 1.0, "fine-form body drag differs: %s" % (bf,)
print("av json witnesses ok (mid-untouched [0.5,1], END [0.75,1] exact, undo [0.5,1], fine [0.75,1])")
PYEOF
AVJ_RC=$?
set -e
[ "$AVJ_RC" = "0" ] || { echo "FAIL: scenario AV json witness"; exit 1; }
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def at(tup, x, y):
    data, off, w, h, row = tup
    base = off + (h - 1 - y) * row
    i = base + x * 3
    return (data[i + 2], data[i + 1], data[i])
def count(tup, r, g, b, y0, y1, x0, x1):
    n = 0
    for y in range(y0, y1):
        for x in range(x0, x1):
            if at(tup, x, y) == (r, g, b): n += 1
    return n
def band(tup, y0, y1, x0, x1):
    data, off, w, h, row = tup
    out = bytearray()
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        out += data[base + x0 * 3 : base + x1 * 3]
    return bytes(out)
INK = (225, 228, 235)
BLEND = (120, 70, 200)
ctrl = read_bmp(work + "/runAvctrl/scene_editor.bmp")
mid = read_bmp(work + "/runAvmid/scene_editor.bmp")
end = read_bmp(work + "/runAvdrag/scene_editor.bmp")
# SHADE CONTINUITY ANCHOR (R139): the committed shade [742, 878) slides to
# the provisional [776, 912) mid-drag.
c_left = count(ctrl, *BLEND, 396, 438, 742, 776)
m_left = count(mid, *BLEND, 396, 438, 742, 776)
c_right = count(ctrl, *BLEND, 396, 438, 878, 912)
m_right = count(mid, *BLEND, 396, 438, 878, 912)
assert c_left == 1428 and m_left == 0, "shade left band wrong (ctrl=%d mid=%d)" % (c_left, m_left)
assert c_right == 0 and m_right == 1428, "shade right band wrong (ctrl=%d mid=%d)" % (c_right, m_right)
assert count(mid, *BLEND, 396, 438, 776, 912) == 5670, "provisional shade band incomplete"
assert count(end, *BLEND, 396, 438, 776, 912) == 5670, "END shade band lost the provisional position"
# READOUT CONTINUITY (POSITION-PINNED - the R140/R142 lesson: the ink COUNTS
# can be identical ctrl vs mid when digits shift; the pinned cells cannot
# lie). The digit cell [742,747) swaps the "3" pattern (committed V:3) for
# the "2" pattern (provisional V:2.5) at the SAME cell: (742,380) carries
# ctrl-only ink, (742,386) carries mid-only ink (MEASURED then pinned).
assert at(ctrl, 742, 380) == INK, "control digit-cell top-left ink missing (committed V:3 broken?)"
assert at(mid, 742, 380) != INK, "MID-DRAG kept the committed digit pattern at (742,380) - readout NOT previewing (lag defect?)"
assert at(mid, 742, 386) == INK, "MID-DRAG provisional digit-cell bottom ink missing at (742,386)"
assert at(ctrl, 742, 386) != INK, "control painted the provisional digit pattern at (742,386)"
# The NEW text cells light up: the "." dot and the "5" of V:2.5.
assert count(ctrl, *INK, 378, 390, 749, 751) == 0, "control painted the provisional dot"
assert count(mid, *INK, 378, 390, 749, 751) == 4, "MID-DRAG provisional dot cell incomplete"
assert count(ctrl, *INK, 378, 390, 754, 759) == 0, "control painted the provisional five"
assert count(mid, *INK, 378, 390, 754, 759) == 17, "MID-DRAG provisional five cell incomplete"
# The END readout lands at the committed value == the provisional text
# (seamless): the readout row band is BYTE-IDENTICAL mid vs END.
assert band(mid, 378, 390, 674, 946) == band(end, 378, 390, 674, 946), "END readout row differs from mid-drag (snap at release?)"
assert band(mid, 396, 440, 672, 948) == band(end, 396, 440, 672, 948), "END row band differs from mid-drag"
assert band(mid, 498, 555, 674, 947) == band(end, 498, 555, 674, 947), "END curve band differs from mid-drag"
# The FULL-FRAME mid/end diff is pinned to the STATUS BAND ONLY (y >= 588):
# the dirty/undo flag chrome is the expected commit-state change; no preview
# surface moves at release.
w = mid[2]
h = mid[3]
diff_pts = [(x, y) for y in range(h) for x in range(w) if at(mid, x, y) != at(end, x, y)]
bad = [p for p in diff_pts if p[1] < 588]
assert len(diff_pts) > 0, "expected the commit chrome (dirty/undo flags) to differ"
assert len(bad) == 0, "mid/end diff outside the status band: %s" % (bad[:8],)
# Secondary: the readout ink count moves (V:3 -> V:2.5 lengthens the line).
ink_c = count(ctrl, *INK, 378, 390, 674, 946)
ink_m = count(mid, *INK, 378, 390, 674, 946)
ink_e = count(end, *INK, 378, 390, 674, 946)
assert ink_c == 108 and ink_m == 129 and ink_e == 129, "readout ink wrong (ctrl=%d mid=%d end=%d)" % (ink_c, ink_m, ink_e)
print("av px ok (shade 1428/0 + 0/1428, digit cell 3->2 pinned, dot 0->4, five 0->17, ink 108->129, mid==end bands, diff confined to status chrome)")
PYEOF
AVP_RC=$?
set -e
[ "$AVP_RC" = "0" ] || { echo "FAIL: scenario AV pixel probe"; exit 1; }
# DETERMINISM: the mid-drag and END reruns byte-identical (part 46: the rerun
# legs re-execute the SAME script files - same save path -> the status-bar
# path label stays identical at any WORK length; the paired-script form this
# replaces compared cross-path BMPs, latent non-deterministic under short
# WORK dirs).
cmp "$WORK/runAvmid/scene_editor.bmp" "$WORK/runAvmid2/scene_editor.bmp" || { echo "FAIL: scenario AV mid BMP not deterministic across runs"; exit 1; }
cmp "$WORK/runAvdrag/scene_editor.bmp" "$WORK/runAvdrag2/scene_editor.bmp" || { echo "FAIL: scenario AV end BMP not deterministic across runs"; exit 1; }
# PLAY LOCK: the body drag is authoring intent - mid-play it refuses
# reason=playing uniformly at the top of the dispatch (the kind-agnostic
# locked acts cover the family; part 23 adds NO act or payload). Armed
# BEFORE play so the lock still fires; STRICT counts the refusal as a fail
# (exit 1 expected, the AO pattern).
cat > "$WORK/av_playlock.script" <<'EOF'
select 0
key 104
animseek 1
play
drag 780 400 814 400
stop
EOF
mkdir -p "$WORK/runAvplaylock"
set +e
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/av_playlock.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAvplaylock" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_av.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/avplay.out" 2>&1
AVP_L_RC=$?
set -e
[ "$AVP_L_RC" = "1" ] || { echo "FAIL: AV play-lock strict run exit=$AVP_L_RC expected 1"; exit 1; }
grep -q "^\[se] refused op=dragstart reason=playing" "$WORK/avplay.out" || { echo "FAIL: AV play-lock refusal missing"; exit 1; }
echo "scenario AV green (blend-weight readout previews the provisional window mid-drag - digit cell 3->2 position-pinned, dot/five cells light, shade continuity intact, doc untouched mid-drag, END [0.75,1] exact with mid==end bands (seamless), full-frame diff confined to the status chrome, undo cascade exact, fine form identical, play-lock refuses, deterministic via SAME-SCRIPT reruns - part 46 cross-save-path determinism fix)"

# ---------------------------------------------------------------
# Scenario AW (Arc D deepening part 23): the readout override's ISOLATION -
# the sibling-blend discipline on the readout axis. Same diverging-px clips
# as AV, PLUS a SECOND blend descriptor (beta->alpha [1.75, 2.25] - the
# reversed triple stays legal: the duplicate gate compares (clip_a, clip_b)
# element-wise). The cursor seeks to t=2: the DRAGGED blend [0.5, 1.5] does
# NOT contain the cursor even before the drag, so the readout displays the
# SIBLING at its committed window (w=0.5 -> V:2) in EVERY frame. Dragging
# the first blend's body (+0.25 -> provisional [0.75, 1.75], still not
# containing t=2) must leave the readout BYTE-IDENTICAL: the grabbed blend's
# provisional window never leaks into the sibling's display (the element-wise
# blend_idx gate inside se_blend_ovr_win + the _ovr twins - dropping either
# gate flips the mid-drag readout to V:4, the teeth-mutation target).
# WITNESSES: the readout row band ctrl == mid == END byte-identical (the
# isolation pin); the dragged shade MOVES (left band [742,776) 1428 -> 0,
# middle band [878,912) 0 -> 1428 - the continuity anchor) WHILE the
# sibling's shade band [912,946) stays violet in all three frames (1412 -
# position-pinned); the doc witnesses (mid: BOTH blends untouched; END:
# blend0 [0.75, 1.0] exact, blend1 byte-unchanged; undo restores); the
# determinism rerun. The ADDITIVE readout's committed scope is documented
# in render.blood (constant weight, no window, no drag kind targets it).
# ---------------------------------------------------------------
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
def skey(t, v):
    return {"t": t, "v": v}
def node(name, parent, px, py, pz):
    return {"name": name, "parent": parent, "px": px, "py": py, "pz": pz, "qx": 0.0, "qy": 0.0, "qz": 0.0, "qw": 1.0, "has_body": False, "body_half": 0.5, "body_grav": 1.0, "body_trigger": False, "lc_flags": 0, "mesh": -1}
doc = {
    "version": 3,
    "nodes": [node("Root", "", 0.0, 0.0, 0.0)],
    "statics": [], "boxes": [], "name": "", "notes": "", "props": [],
    "anims": [
        {"node": "Root", "name": "alpha", "duration": 2.0, "is_loop": False,
         "tracks": [{"channel": "px", "keys": [skey(0.0, 0.0), skey(2.0, 4.0)], "qkeys": []},
                    {"channel": "py", "keys": [skey(0.0, 1.0), skey(2.0, 1.0)], "qkeys": []}]},
        {"node": "Root", "name": "beta", "duration": 2.0, "is_loop": False,
         "tracks": [{"channel": "px", "keys": [skey(0.0, 8.0), skey(2.0, 0.0)], "qkeys": []},
                    {"channel": "py", "keys": [skey(0.0, 1.0), skey(2.0, 1.0)], "qkeys": []}]}
    ],
    "blends": [
        {"node": "Root", "clip_a": "alpha", "clip_b": "beta", "start": 0.5, "duration": 1.0},
        {"node": "Root", "clip_a": "beta", "clip_b": "alpha", "start": 1.75, "duration": 0.5}
    ]
}
with open(work + "/seed_aw.json", "w") as f:
    json.dump(doc, f, separators=(",", ":"))
print("seed_aw.json written (two blends: dragged alpha->beta [0.5,1.5] + sibling beta->alpha [1.75,2.25])")
PYEOF
cat > "$WORK/aw_ctrl.script" <<'EOF'
select 0
key 104
animseek 2
EOF
cat > "$WORK/aw_mid.script" <<'EOF'
select 0
key 104
animseek 2
dragdown 780 400
dragmove 814 400
save AW_MID
EOF
cat > "$WORK/aw_drag.script" <<'EOF'
select 0
key 104
animseek 2
drag 780 400 814 400
save AW_EDITED
EOF
cat > "$WORK/aw_undo.script" <<'EOF'
select 0
key 104
animseek 2
drag 780 400 814 400
undo
save AW_UNDONE
EOF
sed -i '' "s|AW_MID|$WORK/runAwmid/AW_MID|" "$WORK/aw_mid.script" 2>/dev/null || sed -i "s|AW_MID|$WORK/runAwmid/AW_MID|" "$WORK/aw_mid.script"
sed -i '' "s|AW_EDITED|$WORK/runAwdrag/AW_EDITED|" "$WORK/aw_drag.script" 2>/dev/null || sed -i "s|AW_EDITED|$WORK/runAwdrag/AW_EDITED|" "$WORK/aw_drag.script"
sed -i '' "s|AW_UNDONE|$WORK/runAwundo/AW_UNDONE|" "$WORK/aw_undo.script" 2>/dev/null || sed -i "s|AW_UNDONE|$WORK/runAwundo/AW_UNDONE|" "$WORK/aw_undo.script"
mkdir -p "$WORK/runAwctrl" "$WORK/runAwmid" "$WORK/runAwmid2" "$WORK/runAwdrag" "$WORK/runAwundo"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/aw_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAwctrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_aw.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/awctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/aw_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAwmid" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_aw.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/awmid.out" 2>&1
# Part 46 (binding/render audit): same-script rerun (the AV leg's determinism
# idiom) - the paired aw_mid2 script carried a DIFFERENT save path, and the
# status bar paints it, so the cross-path BMP comparison was latent
# non-deterministic under short WORK dirs.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/aw_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAwmid2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_aw.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/awmid2.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/aw_drag.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAwdrag" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_aw.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/awdrag.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/aw_undo.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAwundo" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_aw.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/awundo.out" 2>&1
for f in awctrl awmid awmid2 awdrag awundo; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario AW $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
grep -q "^\[se] drag start kind=blendbody node=Root clips=alpha/beta edge=none start=0.5 dur=1" "$WORK/awdrag.out" || { echo "FAIL: AW body-grab marker missing"; exit 1; }
grep -q "^\[se] drag move kind=blendbody node=Root clips=alpha/beta x=814 y=400 pending start=0.75 dur=1" "$WORK/awmid.out" || { echo "FAIL: AW body-move pending marker missing"; exit 1; }
grep -q "^\[se] drag end kind=blendbody node=Root clips=alpha/beta edge=none from start=0.5 dur=1 to start=0.75 dur=1" "$WORK/awdrag.out" || { echo "FAIL: AW body-commit marker missing"; exit 1; }
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
# DOC-UNTOUCHED-MID-DRAG: BOTH blends keep their committed windows.
m = json.load(open(work + "/runAwmid/AW_MID"))
assert len(m["blends"]) == 2, "blend count drifted: %s" % (m["blends"],)
b0 = m["blends"][0]
b1 = m["blends"][1]
assert b0["clip_a"] == "alpha" and b0["clip_b"] == "beta" and b0["start"] == 0.5 and b0["duration"] == 1.0, "dragged blend drifted mid-drag: %s" % (b0,)
assert b1["clip_a"] == "beta" and b1["clip_b"] == "alpha" and b1["start"] == 1.75 and b1["duration"] == 0.5, "sibling blend drifted mid-drag: %s" % (b1,)
# END: blend0 lands the provisional window EXACTLY; blend1 stays byte-unchanged.
d = json.load(open(work + "/runAwdrag/AW_EDITED"))
d0 = d["blends"][0]
d1 = d["blends"][1]
assert d0["start"] == 0.75 and d0["duration"] == 1.0, "AW END commit wrong: %s" % (d0,)
assert d1["clip_a"] == "beta" and d1["clip_b"] == "alpha" and d1["start"] == 1.75 and d1["duration"] == 0.5, "sibling blend changed at END: %s" % (d1,)
# UNDO cascade: the pre-drag window restores byte-for-byte.
u = json.load(open(work + "/runAwundo/AW_UNDONE"))
u0 = u["blends"][0]
assert u0["start"] == 0.5 and u0["duration"] == 1.0, "undo did not restore the prior window: %s" % (u0,)
print("aw json witnesses ok (mid both untouched, END [0.75,1]+sibling verbatim, undo [0.5,1])")
PYEOF
AWJ_RC=$?
set -e
[ "$AWJ_RC" = "0" ] || { echo "FAIL: scenario AW json witness"; exit 1; }
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def at(tup, x, y):
    data, off, w, h, row = tup
    base = off + (h - 1 - y) * row
    i = base + x * 3
    return (data[i + 2], data[i + 1], data[i])
def count(tup, r, g, b, y0, y1, x0, x1):
    n = 0
    for y in range(y0, y1):
        for x in range(x0, x1):
            if at(tup, x, y) == (r, g, b): n += 1
    return n
def band(tup, y0, y1, x0, x1):
    data, off, w, h, row = tup
    out = bytearray()
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        out += data[base + x0 * 3 : base + x1 * 3]
    return bytes(out)
BLEND = (120, 70, 200)
ctrl = read_bmp(work + "/runAwctrl/scene_editor.bmp")
mid = read_bmp(work + "/runAwmid/scene_editor.bmp")
end = read_bmp(work + "/runAwdrag/scene_editor.bmp")
# ISOLATION PIN: the readout row band is BYTE-IDENTICAL in all three frames -
# the dragged blend's provisional window never leaks into the sibling's
# displayed value (the readout shows the sibling at its committed window in
# every frame: V:2). Dropping either gate (the win resolver's or the sampler
# twin's) flips the mid-drag readout to V:4 - the teeth-mutation target.
rc = band(ctrl, 378, 390, 674, 946)
rm = band(mid, 378, 390, 674, 946)
re = band(end, 378, 390, 674, 946)
assert rc == rm, "MID-DRAG readout differs from control - the provisional window LEAKED into the sibling display (isolation broken?)"
assert rm == re, "END readout differs from mid-drag"
# The row/shade band mid == END (the seamless commit of blend0).
assert band(mid, 396, 440, 672, 948) == band(end, 396, 440, 672, 948), "END row band differs from mid-drag"
# SHADE: the dragged blend's shade MOVES (continuity anchor) WHILE the
# sibling's band stays violet in all three frames (position-pinned isolation).
c_left = count(ctrl, *BLEND, 396, 438, 742, 776)
m_left = count(mid, *BLEND, 396, 438, 742, 776)
c_mid = count(ctrl, *BLEND, 396, 438, 878, 912)
m_mid = count(mid, *BLEND, 396, 438, 878, 912)
c_right = count(ctrl, *BLEND, 396, 438, 912, 946)
m_right = count(mid, *BLEND, 396, 438, 912, 946)
e_right = count(end, *BLEND, 396, 438, 912, 946)
assert c_left == 1428 and m_left == 0, "AW shade left band wrong (ctrl=%d mid=%d)" % (c_left, m_left)
assert c_mid == 0 and m_mid == 1428, "AW shade middle band wrong (ctrl=%d mid=%d)" % (c_mid, m_mid)
assert c_right == 1412 and m_right == 1412 and e_right == 1412, "AW sibling shade band drifted (ctrl=%d mid=%d end=%d)" % (c_right, m_right, e_right)
print("aw px ok (readout ctrl==mid==end byte-identical (isolation), shade 1428->0 + 0->1428, sibling band 1412 pinned x3)")
PYEOF
AWP_RC=$?
set -e
[ "$AWP_RC" = "0" ] || { echo "FAIL: scenario AW pixel probe"; exit 1; }
# DETERMINISM: the mid-drag rerun byte-identical (part 46: SAME-script rerun -
# the status-bar path label stays identical at any WORK length).
cmp "$WORK/runAwmid/scene_editor.bmp" "$WORK/runAwmid2/scene_editor.bmp" || { echo "FAIL: scenario AW BMP not deterministic across runs"; exit 1; }
echo "scenario AW green (sibling-blend readout isolation: dragged blend's provisional window never leaks (readout band byte-identical ctrl==mid==end), dragged shade moves while sibling band stays pinned, doc untouched mid-drag, END [0.75,1] exact + sibling verbatim, undo cascade exact, deterministic)"

# ---------------------------------------------------------------
# Scenario AX (Arc D deepening part 24): ADDITIVE-READOUT LIVE PREVIEW under
# a KEY-MARKER drag - the R143 documented gap ("additive-under-KEY-drag
# readout staleness"). Part 22 moved the CUR VALUE readout under a KEY drag
# and part 23 moved the BLEND-AWARE readout under blend drags, but the
# ADDITIVE composed readout stayed COMMITTED mid-drag: retiming a key changes
# the composed value (the additive composition samples base/layer/reference
# through KEY INTERPOLATION, so a key retime re-parameterizes the segments the
# composition reads), yet the readout lagged until END. The core now carries
# the se_anim_*_add_at_ovr twins (the per-side track-identity gate
# se_add_ovr_eff rides inside them); the renderer routes the composed readout
# through the SAME hoisted kovr. Seed: Root + idle (base: px 1->3) + wave
# (layer: px 0->4) + calm (reference: px 0->2, ref_time 1) composed by one
# add-layer (weight 1). Cursor seeks to t=1: committed composed = idle(1) +
# (wave(1) - calm(1)) = 2 + (2 - 1) = 3 -> V:3. Drag: the idle px t=0 marker
# (674,406) -> (810,406) parks p_key_t=1 (dyadic-exact) -> provisional idle
# keys [(1,1),(2,3)], the interpolator's FIRST end clamp fires (t=1 <= 1) ->
# base reads 1 -> composed = 1 + (2 - 1) = 2 -> V:2. WITNESSES:
#   - CONTINUITY (position-pinned, the R140/R142 lesson - counts CAN LIE):
#     the ink COUNT is IDENTICAL ctrl vs mid (108 == 108: "3" and "2" share
#     the glyph footprint - the digit cell carries 14 ink px either way), so
#     the pinned cells are load-bearing: (742,380) ctrl-ink/mid-clean and
#     (742,386) mid-ink/ctrl-clean (MEASURED then pinned - the AV 3->2 swap
#     geometry, the text prefix "CUR T:1 CH:px V:" identical).
#   - MARKER CONTINUITY (the R141 anchor holds under the additive readout):
#     the dragged marker leaves the committed column [672,676) (16 -> 0) and
#     fills the provisional one [808,812) (0 -> 16); the t=2 sibling stays
#     (16 x3).
#   - PIP PERSISTENCE: the amber add-layer pip (16 px at [948,952)x[397,401))
#     paints in ALL THREE frames (the descriptor is untouched until END).
#   - SEAMLESS: the readout row band, the row/shade band and the curve band
#     are BYTE-IDENTICAL mid vs END (the post-END committed composed value ==
#     the provisional by construction - no snap at release). The FULL-FRAME
#     diff is pinned to the STATUS BAND ONLY (y >= 588): the dirty/undo flag
#     chrome is the expected commit-state change, nothing else moves.
#   - DOC UNTOUCHED mid-drag (the fine-form save before dragup keeps idle px
#     [(0,1),(2,3)]); END commits [(1,1),(2,3)] EXACTLY (values ride verbatim);
#     undo restores byte-exactly; the fine multi-line form edits identically.
#   - NEUTRALITY: the no-drag control paints the committed composed readout
#     (V:3) at the hand-computed position; the pre-part-24 frames stay
#     byte-identical (the full suite re-proves it - every prior scenario pins
#     exact ink counts/positions). DETERMINISM: the mid-drag and END reruns
#     byte-identical. PLAY-LOCK: the key drag refuses mid-play uniformly (the
#     blanket lock covers the family - part 24 adds NO act or payload).
#   - THE ADDITIVE-vs-BLEND DISTINCTION (documented, render.blood): additive
#     layers carry NO time window, so BLEND drags (bovr's axis) never reach
#     the composition - this scenario previews the TIME axis (p_key_t) only.
# ---------------------------------------------------------------
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
def skey(t, v):
    return {"t": t, "v": v}
def node(name, parent, px, py, pz):
    return {"name": name, "parent": parent, "px": px, "py": py, "pz": pz, "qx": 0.0, "qy": 0.0, "qz": 0.0, "qw": 1.0, "has_body": False, "body_half": 0.5, "body_grav": 1.0, "body_trigger": False, "lc_flags": 0, "mesh": -1}
doc = {
    "version": 3,
    "nodes": [node("Root", "", 0.0, 0.0, 0.0)],
    "statics": [], "boxes": [], "name": "", "notes": "", "props": [],
    "anims": [
        {"node": "Root", "name": "idle", "duration": 2.0, "is_loop": False,
         "tracks": [{"channel": "px", "keys": [skey(0.0, 1.0), skey(2.0, 3.0)], "qkeys": []}]},
        {"node": "Root", "name": "wave", "duration": 2.0, "is_loop": False,
         "tracks": [{"channel": "px", "keys": [skey(0.0, 0.0), skey(2.0, 4.0)], "qkeys": []}]},
        {"node": "Root", "name": "calm", "duration": 2.0, "is_loop": False,
         "tracks": [{"channel": "px", "keys": [skey(0.0, 0.0), skey(2.0, 2.0)], "qkeys": []}]}
    ],
    "addlayers": [{"node": "Root", "base": "idle", "layer": "wave", "reference": "calm", "ref_time": 1.0, "weight": 1.0}]
}
with open(work + "/seed_ax.json", "w") as f:
    json.dump(doc, f, separators=(",", ":"))
print("seed_ax.json written (Root + idle/wave/calm px + addlayer idle<-wave ref calm@1 w=1)")
PYEOF
cat > "$WORK/ax_ctrl.script" <<'EOF'
select 0
animseek 1
key 104
EOF
# Mid-drag: the fine form stops BEFORE dragup, so the final BMP is the LIVE
# PREVIEW frame (the composed readout at V:2, the marker at the provisional
# column) and the save witnesses the doc-untouched neutrality (idle px
# [(0,1),(2,3)] persists).
cat > "$WORK/ax_mid.script" <<'EOF'
select 0
animseek 1
key 104
dragdown 674 406
dragmove 810 406
save AX_MID
EOF
cat > "$WORK/ax_drag.script" <<'EOF'
select 0
animseek 1
key 104
dragdown 674 406
dragmove 810 406
dragup 810 406
save AX_EDITED
EOF
cat > "$WORK/ax_undo.script" <<'EOF'
select 0
animseek 1
key 104
dragdown 674 406
dragmove 810 406
dragup 810 406
undo
save AX_UNDONE
EOF
cat > "$WORK/ax_fine.script" <<'EOF'
select 0
animseek 1
key 104
dragdown 674 406
dragmove 810 406
dragup 810 406
save AX_FINE
EOF
# Placeholder -> absolute path substitution (the scenario A idiom).
sed -i '' "s|AX_MID|$WORK/runAxmid/AX_MID|" "$WORK/ax_mid.script" 2>/dev/null || sed -i "s|AX_MID|$WORK/runAxmid/AX_MID|" "$WORK/ax_mid.script"
sed -i '' "s|AX_EDITED|$WORK/runAxdrag/AX_EDITED|" "$WORK/ax_drag.script" 2>/dev/null || sed -i "s|AX_EDITED|$WORK/runAxdrag/AX_EDITED|" "$WORK/ax_drag.script"
sed -i '' "s|AX_UNDONE|$WORK/runAxundo/AX_UNDONE|" "$WORK/ax_undo.script" 2>/dev/null || sed -i "s|AX_UNDONE|$WORK/runAxundo/AX_UNDONE|" "$WORK/ax_undo.script"
sed -i '' "s|AX_FINE|$WORK/runAxfine/AX_FINE|" "$WORK/ax_fine.script" 2>/dev/null || sed -i "s|AX_FINE|$WORK/runAxfine/AX_FINE|" "$WORK/ax_fine.script"
mkdir -p "$WORK/runAxctrl" "$WORK/runAxmid" "$WORK/runAxmid2" "$WORK/runAxdrag" "$WORK/runAxdrag2" "$WORK/runAxundo" "$WORK/runAxfine"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ax_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAxctrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ax.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/axctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ax_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAxmid" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ax.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/axmid.out" 2>&1
# Part 46 (binding/render audit): same-script rerun (the AV leg's determinism
# idiom) - the paired ax_mid2/ax_drag2 scripts carried DIFFERENT save paths,
# and the status bar paints them, so the cross-path BMP comparisons were
# latent non-deterministic under short WORK dirs.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ax_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAxmid2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ax.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/axmid2.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ax_drag.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAxdrag" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ax.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/axdrag.out" 2>&1
# Same-script rerun (the part-46 determinism idiom - see the ax_mid leg above).
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ax_drag.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAxdrag2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ax.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/axdrag2.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ax_undo.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAxundo" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ax.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/axundo.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ax_fine.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAxfine" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ax.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/axfine.out" 2>&1
for f in axctrl axmid axmid2 axdrag axdrag2 axundo axfine; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario AX $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# The grab resolved the PAINTED idle px marker (row 0, t=0) and the MOVE parked
# the provisional time (x=810 -> t=1 dyadic-exact).
grep -q "^\[se] drag start kind=key node=Root clip=idle ch=px t=0" "$WORK/axdrag.out" || { echo "FAIL: AX key-grab marker missing"; exit 1; }
grep -q "^\[se] drag move kind=key node=Root x=810 y=406 pending t=1" "$WORK/axmid.out" || { echo "FAIL: AX provisional-park marker missing"; exit 1; }
grep -q "^\[se] drag end kind=key node=Root clip=idle ch=px from=0 to=1" "$WORK/axdrag.out" || { echo "FAIL: AX retime-commit marker missing"; exit 1; }
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
# DOC-UNTOUCHED-MID-DRAG: the save before dragup carries the ORIGINAL times.
m = json.load(open(work + "/runAxmid/AX_MID"))
ts_m = [k["t"] for k in m["anims"][0]["tracks"][0]["keys"]]
vs_m = [k["v"] for k in m["anims"][0]["tracks"][0]["keys"]]
assert ts_m == [0.0, 2.0] and vs_m == [1.0, 3.0], "doc mutated mid-drag (neutrality broken): %s %s" % (ts_m, vs_m)
# The sibling clips stay untouched mid-drag too.
ts_w = [k["t"] for k in m["anims"][1]["tracks"][0]["keys"]]
ts_c = [k["t"] for k in m["anims"][2]["tracks"][0]["keys"]]
assert ts_w == [0.0, 2.0] and ts_c == [0.0, 2.0], "sibling clip drifted mid-drag: %s %s" % (ts_w, ts_c)
# END commits the STORED provisional EXACTLY (times [1,2]; values ride verbatim).
d = json.load(open(work + "/runAxdrag/AX_EDITED"))
ts = [k["t"] for k in d["anims"][0]["tracks"][0]["keys"]]
vs = [k["v"] for k in d["anims"][0]["tracks"][0]["keys"]]
assert ts == [1.0, 2.0], "END commit did not land the provisional time: %s" % (ts,)
assert vs == [1.0, 3.0], "retimed values wrong (value must ride verbatim): %s" % (vs,)
# The additive descriptor persists verbatim through the whole cycle.
al = d["addlayers"][0]
assert al["node"] == "Root" and al["base"] == "idle" and al["layer"] == "wave" and al["reference"] == "calm", "addlayer triple drifted: %s" % (al,)
assert al["ref_time"] == 1.0 and al["weight"] == 1.0, "addlayer fields drifted: %s" % (al,)
# UNDO cascade: the pre-drag times restore byte-for-byte.
u = json.load(open(work + "/runAxundo/AX_UNDONE"))
ts_u = [k["t"] for k in u["anims"][0]["tracks"][0]["keys"]]
assert ts_u == [0.0, 2.0], "undo did not restore the prior time: %s" % (ts_u,)
# The fine-grained multi-line form edits IDENTICALLY.
f = json.load(open(work + "/runAxfine/AX_FINE"))
ts_f = [k["t"] for k in f["anims"][0]["tracks"][0]["keys"]]
assert ts_f == [1.0, 2.0], "fine-form retime differs: %s" % (ts_f,)
print("ax json witnesses ok (mid-untouched [0,2]/[1,3], END [1,2]/[1,3] exact, addlayer verbatim, undo [0,2], fine [1,2])")
PYEOF
AXJ_RC=$?
set -e
[ "$AXJ_RC" = "0" ] || { echo "FAIL: scenario AX json witness"; exit 1; }
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def at(tup, x, y):
    data, off, w, h, row = tup
    base = off + (h - 1 - y) * row
    i = base + x * 3
    return (data[i + 2], data[i + 1], data[i])
def count(tup, r, g, b, y0, y1, x0, x1):
    n = 0
    for y in range(y0, y1):
        for x in range(x0, x1):
            if at(tup, x, y) == (r, g, b): n += 1
    return n
def band(tup, y0, y1, x0, x1):
    data, off, w, h, row = tup
    out = bytearray()
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        out += data[base + x0 * 3 : base + x1 * 3]
    return bytes(out)
INK = (225, 228, 235)
WARN = (220, 120, 60)
ADDL = (230, 180, 60)
ctrl = read_bmp(work + "/runAxctrl/scene_editor.bmp")
mid = read_bmp(work + "/runAxmid/scene_editor.bmp")
end = read_bmp(work + "/runAxdrag/scene_editor.bmp")
# READOUT CONTINUITY (POSITION-PINNED - the R140/R142 lesson: the ink COUNTS
# are IDENTICAL here (108 == 108: "3" and "2" share the glyph footprint, the
# digit cell carries 14 ink px either way) - counts CAN LIE when digits shift;
# the pinned cells cannot. The digit cell [742,747) swaps the "3" pattern
# (committed V:3) for the "2" pattern (provisional V:2) at the SAME cell:
# (742,380) carries ctrl-only ink, (742,386) carries mid-only ink (MEASURED
# then pinned - the AV 3->2 swap geometry, the text prefix identical).
assert at(ctrl, 742, 380) == INK, "control digit-cell top-left ink missing (committed V:3 broken?)"
assert at(mid, 742, 380) != INK, "MID-DRAG kept the committed digit pattern at (742,380) - additive readout NOT previewing (lag defect?)"
assert at(mid, 742, 386) == INK, "MID-DRAG provisional digit-cell bottom ink missing at (742,386)"
assert at(ctrl, 742, 386) != INK, "control painted the provisional digit pattern at (742,386)"
# Secondary: the ink counts (identical - documented, NOT the load-bearing claim).
ink_c = count(ctrl, *INK, 378, 390, 674, 946)
ink_m = count(mid, *INK, 378, 390, 674, 946)
ink_e = count(end, *INK, 378, 390, 674, 946)
assert ink_c == 108 and ink_m == 108 and ink_e == 108, "readout ink wrong (ctrl=%d mid=%d end=%d)" % (ink_c, ink_m, ink_e)
# MARKER CONTINUITY (the R141 anchor holds under the additive readout): the
# dragged marker LEFT the committed column and FILLED the provisional one.
c_old = count(ctrl, *WARN, 404, 408, 672, 676)
m_old = count(mid, *WARN, 404, 408, 672, 676)
e_old = count(end, *WARN, 404, 408, 672, 676)
c_new = count(ctrl, *WARN, 404, 408, 808, 812)
m_new = count(mid, *WARN, 404, 408, 808, 812)
e_new = count(end, *WARN, 404, 408, 808, 812)
c_t2 = count(ctrl, *WARN, 404, 408, 944, 948)
m_t2 = count(mid, *WARN, 404, 408, 944, 948)
e_t2 = count(end, *WARN, 404, 408, 944, 948)
assert c_old == 16 and m_old == 0 and e_old == 0, "marker old column wrong (ctrl=%d mid=%d end=%d)" % (c_old, m_old, e_old)
assert c_new == 0 and m_new == 16 and e_new == 16, "marker new column wrong (ctrl=%d mid=%d end=%d)" % (c_new, m_new, e_new)
assert c_t2 == 16 and m_t2 == 16 and e_t2 == 16, "t=2 sibling marker drifted (ctrl=%d mid=%d end=%d)" % (c_t2, m_t2, e_t2)
# PIP PERSISTENCE: the amber add-layer pip paints in ALL THREE frames (the
# descriptor is untouched until END).
p_c = count(ctrl, *ADDL, 397, 401, 948, 952)
p_m = count(mid, *ADDL, 397, 401, 948, 952)
p_e = count(end, *ADDL, 397, 401, 948, 952)
assert p_c == 16 and p_m == 16 and p_e == 16, "additive pip drifted (ctrl=%d mid=%d end=%d)" % (p_c, p_m, p_e)
# SEAMLESS PIN: the readout row band, the row/shade band and the curve band
# are BYTE-IDENTICAL mid vs END (the commit lands exactly where the provisional
# painted - no snap at release).
assert band(mid, 378, 390, 674, 946) == band(end, 378, 390, 674, 946), "END readout row differs from mid-drag (snap at release?)"
assert band(mid, 396, 440, 672, 948) == band(end, 396, 440, 672, 948), "END row band differs from mid-drag"
assert band(mid, 498, 555, 674, 947) == band(end, 498, 555, 674, 947), "END curve band differs from mid-drag"
# The FULL-FRAME mid/end diff is pinned to the STATUS BAND ONLY (y >= 588):
# the dirty/undo flag chrome is the expected commit-state change; no preview
# surface moves at release.
w = mid[2]
h = mid[3]
diff_pts = [(x, y) for y in range(h) for x in range(w) if at(mid, x, y) != at(end, x, y)]
bad = [p for p in diff_pts if p[1] < 588]
assert len(diff_pts) > 0, "expected the commit chrome (dirty/undo flags) to differ"
assert len(bad) == 0, "mid/end diff outside the status band: %s" % (bad[:8],)
print("ax px ok (digit cell 3->2 pinned, ink 108x3 identical (counts lie - pinned cells load-bearing), marker 16->0 + 0->16 + sibling 16x3, pip 16x3, mid==end bands, diff confined to status chrome)")
PYEOF
AXP_RC=$?
set -e
[ "$AXP_RC" = "0" ] || { echo "FAIL: scenario AX pixel probe"; exit 1; }
# DETERMINISM: the mid-drag and END reruns byte-identical (part 46: SAME-script
# reruns - the status-bar path label stays identical at any WORK length).
cmp "$WORK/runAxmid/scene_editor.bmp" "$WORK/runAxmid2/scene_editor.bmp" || { echo "FAIL: scenario AX mid BMP not deterministic across runs"; exit 1; }
cmp "$WORK/runAxdrag/scene_editor.bmp" "$WORK/runAxdrag2/scene_editor.bmp" || { echo "FAIL: scenario AX end BMP not deterministic across runs"; exit 1; }
# PLAY LOCK: the key drag is authoring intent - mid-play it refuses
# reason=playing uniformly at the top of the dispatch (the kind-agnostic
# locked acts cover the family; part 24 adds NO act or payload). Armed
# BEFORE play so the lock still fires; STRICT counts the refusal as a fail
# (exit 1 expected, the AO pattern).
cat > "$WORK/ax_playlock.script" <<'EOF'
select 0
animseek 1
key 104
play
drag 674 406 810 406
stop
EOF
mkdir -p "$WORK/runAxplaylock"
set +e
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ax_playlock.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAxplaylock" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ax.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/axplay.out" 2>&1
AXP_L_RC=$?
set -e
[ "$AXP_L_RC" = "1" ] || { echo "FAIL: AX play-lock strict run exit=$AXP_L_RC expected 1"; exit 1; }
grep -q "^\[se] refused op=dragstart reason=playing" "$WORK/axplay.out" || { echo "FAIL: AX play-lock refusal missing"; exit 1; }
echo "scenario AX green (additive composed readout previews the provisional value under a key drag - digit cell 3->2 position-pinned (ink counts identical 108x3 - the R140/R142 lesson), marker continuity intact, pip persistent, doc untouched mid-drag, END [1,2]/[1,3] exact with mid==end bands (seamless), full-frame diff confined to the status chrome, undo cascade exact, fine form identical, play-lock refuses, deterministic)"

# ---------------------------------------------------------------
# Scenario AY (Arc D deepening part 24): the additive override's ISOLATION -
# the sibling-TRACK discipline on the composed-readout axis. Same idle/wave/
# calm clips as AX, PLUS a py track on idle (the NON-participating channel -
# the add-layer covers px only: wave/calm carry no py track, so se_add_covers_
# chan refuses py and the composition never touches it). The cursor seeks to
# t=1: the readout shows the px composition (V:3) in EVERY frame. Dragging
# idle's PY t=0 marker (674,428 -> 810,428, +1.0 -> provisional t=1) must
# leave the readout BYTE-IDENTICAL: the dragged key's provisional time never
# leaks into a composition whose constituent sides do not include its track
# (the element-wise per-side gate se_add_ovr_eff inside the _ovr twins -
# dropping the trk_i comparison flips the mid-drag readout to V:2, the teeth-
# mutation target: the base side (clip 0, track 0) would match on clip_i alone
# and the px interpolator would substitute the t=0 key the py drag names).
# WITNESSES:
#   - ISOLATION PIN: the readout row band ctrl == mid == END byte-identical
#     (V:3 committed in every frame - the non-participating-track drag never
#     leaks into the composed display).
#   - LIVENESS (the neutrality is NOT vacuous): the dragged py marker MOVES
#     (old column [672,676) 16 -> 0, provisional [808,812) 0 -> 16; the py
#     t=2 sibling stays 16 x3) WHILE the px row markers stay pinned (16 x3 -
#     same-track sibling isolation).
#   - CURVE NEUTRALITY: the curve band (plots the ACTIVE channel px) is
#     byte-identical ctrl vs mid (the px curve never sees the py retime).
#   - DOC witnesses: mid untouched (py [(0,0),(2,2)] AND px [(0,1),(2,3)]);
#     END retimes ONLY py ([(1,0),(2,2)], values verbatim; px byte-unchanged);
#     undo restores py byte-exactly; the add-layer persists verbatim.
#   - SEAMLESS TRIVIALITY: the mid/end diff is pinned to the STATUS BAND ONLY
#     (y >= 588 - the commit chrome; the readout never moved, so nothing else
#     can). DETERMINISM: the mid-drag rerun byte-identical.
#   - SCOPE NOTE (documented): the additive readout is GLOBAL per (node,
#     active channel) - ONE composed value; the isolation axis is the DRAGGED
#     TRACK (per-side gate), not a per-track readout. A drag on a participating
#     track previews (AX); a drag outside the composition stays committed (AY).
# ---------------------------------------------------------------
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
def skey(t, v):
    return {"t": t, "v": v}
def node(name, parent, px, py, pz):
    return {"name": name, "parent": parent, "px": px, "py": py, "pz": pz, "qx": 0.0, "qy": 0.0, "qz": 0.0, "qw": 1.0, "has_body": False, "body_half": 0.5, "body_grav": 1.0, "body_trigger": False, "lc_flags": 0, "mesh": -1}
doc = {
    "version": 3,
    "nodes": [node("Root", "", 0.0, 0.0, 0.0)],
    "statics": [], "boxes": [], "name": "", "notes": "", "props": [],
    "anims": [
        {"node": "Root", "name": "idle", "duration": 2.0, "is_loop": False,
         "tracks": [{"channel": "px", "keys": [skey(0.0, 1.0), skey(2.0, 3.0)], "qkeys": []},
                    {"channel": "py", "keys": [skey(0.0, 0.0), skey(2.0, 2.0)], "qkeys": []}]},
        {"node": "Root", "name": "wave", "duration": 2.0, "is_loop": False,
         "tracks": [{"channel": "px", "keys": [skey(0.0, 0.0), skey(2.0, 4.0)], "qkeys": []}]},
        {"node": "Root", "name": "calm", "duration": 2.0, "is_loop": False,
         "tracks": [{"channel": "px", "keys": [skey(0.0, 0.0), skey(2.0, 2.0)], "qkeys": []}]}
    ],
    "addlayers": [{"node": "Root", "base": "idle", "layer": "wave", "reference": "calm", "ref_time": 1.0, "weight": 1.0}]
}
with open(work + "/seed_ay.json", "w") as f:
    json.dump(doc, f, separators=(",", ":"))
print("seed_ay.json written (AX shape + idle py track - the non-participating channel)")
PYEOF
cat > "$WORK/ay_ctrl.script" <<'EOF'
select 0
animseek 1
key 104
EOF
# Mid-drag: the fine form stops BEFORE dragup - the final BMP carries the LIVE
# gesture (the py marker at the provisional column) and the save witnesses the
# doc-untouched neutrality (BOTH tracks keep their committed times).
cat > "$WORK/ay_mid.script" <<'EOF'
select 0
animseek 1
key 104
dragdown 674 428
dragmove 810 428
save AY_MID
EOF
cat > "$WORK/ay_drag.script" <<'EOF'
select 0
animseek 1
key 104
dragdown 674 428
dragmove 810 428
dragup 810 428
save AY_EDITED
EOF
cat > "$WORK/ay_undo.script" <<'EOF'
select 0
animseek 1
key 104
dragdown 674 428
dragmove 810 428
dragup 810 428
undo
save AY_UNDONE
EOF
# Placeholder -> absolute path substitution (the scenario A idiom).
sed -i '' "s|AY_MID|$WORK/runAyMid/AY_MID|" "$WORK/ay_mid.script" 2>/dev/null || sed -i "s|AY_MID|$WORK/runAyMid/AY_MID|" "$WORK/ay_mid.script"
sed -i '' "s|AY_EDITED|$WORK/runAyDrag/AY_EDITED|" "$WORK/ay_drag.script" 2>/dev/null || sed -i "s|AY_EDITED|$WORK/runAyDrag/AY_EDITED|" "$WORK/ay_drag.script"
sed -i '' "s|AY_UNDONE|$WORK/runAyUndo/AY_UNDONE|" "$WORK/ay_undo.script" 2>/dev/null || sed -i "s|AY_UNDONE|$WORK/runAyUndo/AY_UNDONE|" "$WORK/ay_undo.script"
mkdir -p "$WORK/runAyCtrl" "$WORK/runAyMid" "$WORK/runAyMid2" "$WORK/runAyDrag" "$WORK/runAyUndo"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ay_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAyCtrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ay.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/ayctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ay_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAyMid" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ay.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aymid.out" 2>&1
# Part 46 (binding/render audit): same-script rerun (the AV leg's determinism
# idiom) - the paired ay_mid2 script carried a DIFFERENT save path, and the
# status bar paints it, so the cross-path BMP comparison was latent
# non-deterministic under short WORK dirs.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ay_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAyMid2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ay.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aymid2.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ay_drag.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAyDrag" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ay.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aydrag.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ay_undo.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAyUndo" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ay.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/ayundo.out" 2>&1
for f in ayctrl aymid aymid2 aydrag ayundo; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario AY $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# The grab resolved the PAINTED idle py marker (row 1, t=0) - the ch=py word
# pins the track identity the per-side gate consumes.
grep -q "^\[se] drag start kind=key node=Root clip=idle ch=py t=0" "$WORK/aydrag.out" || { echo "FAIL: AY py-grab marker missing"; exit 1; }
grep -q "^\[se] drag move kind=key node=Root x=810 y=428 pending t=1" "$WORK/aymid.out" || { echo "FAIL: AY provisional-park marker missing"; exit 1; }
grep -q "^\[se] drag end kind=key node=Root clip=idle ch=py from=0 to=1" "$WORK/aydrag.out" || { echo "FAIL: AY retime-commit marker missing"; exit 1; }
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
# DOC-UNTOUCHED-MID-DRAG: BOTH tracks keep their committed times.
m = json.load(open(work + "/runAyMid/AY_MID"))
ts_py_m = [k["t"] for k in m["anims"][0]["tracks"][1]["keys"]]
vs_py_m = [k["v"] for k in m["anims"][0]["tracks"][1]["keys"]]
ts_px_m = [k["t"] for k in m["anims"][0]["tracks"][0]["keys"]]
assert ts_py_m == [0.0, 2.0] and vs_py_m == [0.0, 2.0], "py mutated mid-drag (neutrality broken): %s %s" % (ts_py_m, vs_py_m)
assert ts_px_m == [0.0, 2.0], "px drifted mid-drag: %s" % (ts_px_m,)
# END retimes ONLY py (values ride verbatim); px stays byte-unchanged.
d = json.load(open(work + "/runAyDrag/AY_EDITED"))
ts_py = [k["t"] for k in d["anims"][0]["tracks"][1]["keys"]]
vs_py = [k["v"] for k in d["anims"][0]["tracks"][1]["keys"]]
ts_px = [k["t"] for k in d["anims"][0]["tracks"][0]["keys"]]
vs_px = [k["v"] for k in d["anims"][0]["tracks"][0]["keys"]]
assert ts_py == [1.0, 2.0], "AY END commit did not land the provisional py time: %s" % (ts_py,)
assert vs_py == [0.0, 2.0], "retimed py values wrong: %s" % (vs_py,)
assert ts_px == [0.0, 2.0] and vs_px == [1.0, 3.0], "px track changed at END (must stay verbatim): %s %s" % (ts_px, vs_px)
# The additive descriptor persists verbatim.
al = d["addlayers"][0]
assert al["node"] == "Root" and al["base"] == "idle" and al["layer"] == "wave" and al["reference"] == "calm", "addlayer triple drifted: %s" % (al,)
# UNDO cascade: the pre-drag py times restore byte-for-byte.
u = json.load(open(work + "/runAyUndo/AY_UNDONE"))
ts_py_u = [k["t"] for k in u["anims"][0]["tracks"][1]["keys"]]
assert ts_py_u == [0.0, 2.0], "undo did not restore the prior py time: %s" % (ts_py_u,)
print("ay json witnesses ok (mid both untouched, END py [1,2]/[0,2] + px verbatim, addlayer verbatim, undo py [0,2])")
PYEOF
AYJ_RC=$?
set -e
[ "$AYJ_RC" = "0" ] || { echo "FAIL: scenario AY json witness"; exit 1; }
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def at(tup, x, y):
    data, off, w, h, row = tup
    base = off + (h - 1 - y) * row
    i = base + x * 3
    return (data[i + 2], data[i + 1], data[i])
def count(tup, r, g, b, y0, y1, x0, x1):
    n = 0
    for y in range(y0, y1):
        for x in range(x0, x1):
            if at(tup, x, y) == (r, g, b): n += 1
    return n
def band(tup, y0, y1, x0, x1):
    data, off, w, h, row = tup
    out = bytearray()
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        out += data[base + x0 * 3 : base + x1 * 3]
    return bytes(out)
INK = (225, 228, 235)
WARN = (220, 120, 60)
ctrl = read_bmp(work + "/runAyCtrl/scene_editor.bmp")
mid = read_bmp(work + "/runAyMid/scene_editor.bmp")
end = read_bmp(work + "/runAyDrag/scene_editor.bmp")
# ISOLATION PIN: the readout row band is BYTE-IDENTICAL in all three frames -
# the dragged py key's provisional time never leaks into the px composition's
# displayed value (V:3 committed in every frame). Dropping the trk_i
# comparison in se_add_ovr_eff flips the mid-drag readout to V:2 - the
# teeth-mutation target.
rc = band(ctrl, 378, 390, 674, 946)
rm = band(mid, 378, 390, 674, 946)
re = band(end, 378, 390, 674, 946)
assert rc == rm, "MID-DRAG readout differs from control - the non-participating drag LEAKED into the composed display (isolation broken?)"
assert rm == re, "END readout differs from mid-drag"
ink_c = count(ctrl, *INK, 378, 390, 674, 946)
ink_m = count(mid, *INK, 378, 390, 674, 946)
ink_e = count(end, *INK, 378, 390, 674, 946)
assert ink_c == 108 and ink_m == 108 and ink_e == 108, "readout ink wrong (ctrl=%d mid=%d end=%d)" % (ink_c, ink_m, ink_e)
# LIVENESS: the dragged py marker MOVES (the gesture was live - the neutrality
# is NOT vacuous) WHILE the py t=2 sibling and BOTH px markers stay pinned.
c_py_old = count(ctrl, *WARN, 426, 430, 672, 676)
m_py_old = count(mid, *WARN, 426, 430, 672, 676)
e_py_old = count(end, *WARN, 426, 430, 672, 676)
c_py_new = count(ctrl, *WARN, 426, 430, 808, 812)
m_py_new = count(mid, *WARN, 426, 430, 808, 812)
e_py_new = count(end, *WARN, 426, 430, 808, 812)
c_py_t2 = count(ctrl, *WARN, 426, 430, 944, 948)
m_py_t2 = count(mid, *WARN, 426, 430, 944, 948)
e_py_t2 = count(end, *WARN, 426, 430, 944, 948)
assert c_py_old == 16 and m_py_old == 0 and e_py_old == 0, "py old column wrong (ctrl=%d mid=%d end=%d)" % (c_py_old, m_py_old, e_py_old)
assert c_py_new == 0 and m_py_new == 16 and e_py_new == 16, "py new column wrong (ctrl=%d mid=%d end=%d)" % (c_py_new, m_py_new, e_py_new)
assert c_py_t2 == 16 and m_py_t2 == 16 and e_py_t2 == 16, "py t=2 sibling drifted (ctrl=%d mid=%d end=%d)" % (c_py_t2, m_py_t2, e_py_t2)
c_px_old = count(ctrl, *WARN, 404, 408, 672, 676)
m_px_old = count(mid, *WARN, 404, 408, 672, 676)
e_px_old = count(end, *WARN, 404, 408, 672, 676)
c_px_t2 = count(ctrl, *WARN, 404, 408, 944, 948)
m_px_t2 = count(mid, *WARN, 404, 408, 944, 948)
e_px_t2 = count(end, *WARN, 404, 408, 944, 948)
assert c_px_old == 16 and m_px_old == 16 and e_px_old == 16, "px t=0 marker drifted (ctrl=%d mid=%d end=%d)" % (c_px_old, m_px_old, e_px_old)
assert c_px_t2 == 16 and m_px_t2 == 16 and e_px_t2 == 16, "px t=2 marker drifted (ctrl=%d mid=%d end=%d)" % (c_px_t2, m_px_t2, e_px_t2)
# CURVE NEUTRALITY: the curve band (plots the ACTIVE channel px) is
# byte-identical ctrl vs mid - the px curve never sees the py retime.
assert band(ctrl, 498, 555, 674, 947) == band(mid, 498, 555, 674, 947), "curve band differs ctrl vs mid (px curve saw the py retime?)"
# SEAMLESS TRIVIALITY: the mid/end diff is pinned to the STATUS BAND ONLY
# (y >= 588 - the commit chrome; the readout never moved).
w = mid[2]
h = mid[3]
diff_pts = [(x, y) for y in range(h) for x in range(w) if at(mid, x, y) != at(end, x, y)]
bad = [p for p in diff_pts if p[1] < 588]
assert len(diff_pts) > 0, "expected the commit chrome (dirty/undo flags) to differ"
assert len(bad) == 0, "mid/end diff outside the status band: %s" % (bad[:8],)
print("ay px ok (readout ctrl==mid==end byte-identical (isolation), py marker 16->0 + 0->16 liveness, py/px siblings + px row pinned 16x3, curve band identical, diff confined to status chrome)")
PYEOF
AYP_RC=$?
set -e
[ "$AYP_RC" = "0" ] || { echo "FAIL: scenario AY pixel probe"; exit 1; }
# DETERMINISM: the mid-drag rerun byte-identical (the provisional frame carries
# the live state - the interesting rerun). Part 46: SAME-script rerun - the
# status-bar path label stays identical at any WORK length.
cmp "$WORK/runAyMid/scene_editor.bmp" "$WORK/runAyMid2/scene_editor.bmp" || { echo "FAIL: scenario AY mid BMP not deterministic across runs"; exit 1; }
echo "scenario AY green (non-participating-track drag isolation: readout band byte-identical ctrl==mid==end while the py marker moves (liveness - neutrality not vacuous), px row + siblings pinned, curve band identical, doc untouched mid-drag, END retimes ONLY py with px verbatim, undo cascade exact, deterministic)"

# ---------------------------------------------------------------
# Scenario AZ (Arc D deepening part 25): ROT-LANE TIMELINE MARKERS -
# the R142 deferral's closing move. The timeline's key-marker walk was
# SCALAR-ONLY (the qkeys lane painted no dots and grabbed nothing); this
# arc extends the marker PAINT (render.blood pass 3's lane split), the
# drag START's grab walk (the SAME painted footprint - se_tl_marker_x/y0/
# hit are lane-agnostic row geometry) and the END retime commit (the
# se_anim_qkey_retime quaternion twin) together, so rot keys render
# markers, grab them and retime them exactly like their scalar siblings.
# The seed: Door + one spin clip (duration 2) carrying a rot track (row 0:
# qkeys at t=0 identity and t=1 90deg-Y) AND a px sibling track (row 1:
# keys at t=0/t=1) - the mixed-lane document makes the ISOLATION witnesses
# load-bearing. Runs: az_ctrl (the rendering witness - two rot dots + two
# px dots, position-pinned), az_mid (fine-form dragdown/dragmove: the
# grabbed t=0 rot marker previews at the provisional t=0.5 column 742 while
# the original column vacates to the cursor, the sibling rot key AND the
# px row stay pinned, the doc stays untouched mid-drag, the curve band -
# plotting the ACTIVE channel (rot here) - RESHAPES live (the R141-R144
# preview stack on the rot lane)), az_end (dragup: the commit lands the
# marker at the provisional column - the row band AND the curve band are
# byte-identical mid vs end (the seamless pin), the saved doc retimes ONLY
# the rot key element-wise with the px track verbatim), az_undo (the undo
# cascade restores the control doc byte-for-byte), az_full (the full `drag`
# form converges on the fine form's doc), az_tap (the zero-move tap commits
# NOTHING - the click-router fallback intact), and the determinism rerun.
# ---------------------------------------------------------------
cat > "$WORK/az_ctrl.script" <<EOF
new
add Door _ 0 0 0
select 0
animadd Door spin 2 0
animkey Door spin rot 0 0 0 0 1
animkey Door spin rot 1 0 0.70710678 0 0.70710678
animkey Door spin px 0 0
animkey Door spin px 1 2
key 104
save AZ_CTRL
EOF
cat > "$WORK/az_mid.script" <<EOF
new
add Door _ 0 0 0
select 0
animadd Door spin 2 0
animkey Door spin rot 0 0 0 0 1
animkey Door spin rot 1 0 0.70710678 0 0.70710678
animkey Door spin px 0 0
animkey Door spin px 1 2
key 104
dragdown 674 406
dragmove 742 406
save AZ_MID
EOF
cat > "$WORK/az_end.script" <<EOF
new
add Door _ 0 0 0
select 0
animadd Door spin 2 0
animkey Door spin rot 0 0 0 0 1
animkey Door spin rot 1 0 0.70710678 0 0.70710678
animkey Door spin px 0 0
animkey Door spin px 1 2
key 104
dragdown 674 406
dragmove 742 406
dragup 742 406
save AZ_END
EOF
cat > "$WORK/az_undo.script" <<EOF
new
add Door _ 0 0 0
select 0
animadd Door spin 2 0
animkey Door spin rot 0 0 0 0 1
animkey Door spin rot 1 0 0.70710678 0 0.70710678
animkey Door spin px 0 0
animkey Door spin px 1 2
key 104
dragdown 674 406
dragmove 742 406
dragup 742 406
undo
save AZ_UNDO
EOF
cat > "$WORK/az_full.script" <<EOF
new
add Door _ 0 0 0
select 0
animadd Door spin 2 0
animkey Door spin rot 0 0 0 0 1
animkey Door spin rot 1 0 0.70710678 0 0.70710678
animkey Door spin px 0 0
animkey Door spin px 1 2
key 104
drag 674 406 742 406
save AZ_FULL
EOF
cat > "$WORK/az_tap.script" <<EOF
new
add Door _ 0 0 0
select 0
animadd Door spin 2 0
animkey Door spin rot 0 0 0 0 1
animkey Door spin rot 1 0 0.70710678 0 0.70710678
animkey Door spin px 0 0
animkey Door spin px 1 2
key 104
dragdown 674 406
dragup 674 406
save AZ_TAP
EOF
# Placeholder -> absolute path substitution (the AF scenario idiom).
sed -i '' "s|AZ_CTRL|$WORK/runAzCtrl/AZ_CTRL|" "$WORK/az_ctrl.script" 2>/dev/null || sed -i "s|AZ_CTRL|$WORK/runAzCtrl/AZ_CTRL|" "$WORK/az_ctrl.script"
sed -i '' "s|AZ_MID|$WORK/runAzMid/AZ_MID|" "$WORK/az_mid.script" 2>/dev/null || sed -i "s|AZ_MID|$WORK/runAzMid/AZ_MID|" "$WORK/az_mid.script"
sed -i '' "s|AZ_END|$WORK/runAzEnd/AZ_END|" "$WORK/az_end.script" 2>/dev/null || sed -i "s|AZ_END|$WORK/runAzEnd/AZ_END|" "$WORK/az_end.script"
sed -i '' "s|AZ_UNDO|$WORK/runAzUndo/AZ_UNDO|" "$WORK/az_undo.script" 2>/dev/null || sed -i "s|AZ_UNDO|$WORK/runAzUndo/AZ_UNDO|" "$WORK/az_undo.script"
sed -i '' "s|AZ_FULL|$WORK/runAzFull/AZ_FULL|" "$WORK/az_full.script" 2>/dev/null || sed -i "s|AZ_FULL|$WORK/runAzFull/AZ_FULL|" "$WORK/az_full.script"
sed -i '' "s|AZ_TAP|$WORK/runAzTap/AZ_TAP|" "$WORK/az_tap.script" 2>/dev/null || sed -i "s|AZ_TAP|$WORK/runAzTap/AZ_TAP|" "$WORK/az_tap.script"
mkdir -p "$WORK/runAzCtrl" "$WORK/runAzMid" "$WORK/runAzEnd" "$WORK/runAzUndo" "$WORK/runAzFull" "$WORK/runAzTap" "$WORK/runAzCtrl2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/az_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAzCtrl" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/azctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/az_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAzMid" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/azmid.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/az_end.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAzEnd" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/azend.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/az_undo.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAzUndo" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/azundo.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/az_full.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAzFull" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/azfull.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/az_tap.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAzTap" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/aztap.out" 2>&1
for f in azctrl azmid azend azundo azfull aztap; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario AZ $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# The grab resolved the PAINTED rot marker under the press (row 0 / rot track
# / t=0) and the MOVE parked the provisional t=0.5; the END committed it
# through the qkey twin (ch=rot on BOTH marker lines - the lane routing).
grep -q "^\[se] drag start kind=key node=Door clip=spin ch=rot t=0" "$WORK/azmid.out" || { echo "FAIL: AZ rot-grab marker missing"; grep "drag" "$WORK/azmid.out"; exit 1; }
grep -q "^\[se] drag move kind=key node=Door x=742 y=406 pending t=0.5" "$WORK/azmid.out" || { echo "FAIL: AZ provisional-move marker missing"; exit 1; }
grep -q "^\[se] drag end kind=key node=Door clip=spin ch=rot from=0 to=0.5" "$WORK/azend.out" || { echo "FAIL: AZ retime-commit marker missing"; grep "drag" "$WORK/azend.out"; exit 1; }
# The tap commits NOTHING (the click-router fallback - the AS precedent).
grep -q "^\[se] drag end kind=key tap node=Door t=0" "$WORK/aztap.out" || { echo "FAIL: AZ tap marker missing"; exit 1; }
# Doc witnesses: mid == ctrl (untouched mid-drag), undo == ctrl (cascade),
# full == end (form convergence), tap == ctrl (no commit).
cmp "$WORK/runAzMid/AZ_MID" "$WORK/runAzCtrl/AZ_CTRL" || { echo "FAIL: AZ mid-drag mutated the doc"; exit 1; }
cmp "$WORK/runAzUndo/AZ_UNDO" "$WORK/runAzCtrl/AZ_CTRL" || { echo "FAIL: AZ undo did not restore the control doc"; exit 1; }
cmp "$WORK/runAzFull/AZ_FULL" "$WORK/runAzEnd/AZ_END" || { echo "FAIL: AZ full-form doc != fine-form doc"; exit 1; }
cmp "$WORK/runAzTap/AZ_TAP" "$WORK/runAzCtrl/AZ_CTRL" || { echo "FAIL: AZ tap committed a change"; exit 1; }
# Element-wise JSON witness: the rot track retimed t 0 -> 0.5 with the
# quaternion components verbatim; the px sibling track verbatim.
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
d = json.load(open(work + "/runAzEnd/AZ_END"))
tr0 = d["anims"][0]["tracks"][0]
assert tr0["channel"] == "rot", "track 0 is not rot"
qs = tr0["qkeys"]
assert len(qs) == 2, "expected 2 qkeys, got %d" % len(qs)
assert qs[0]["t"] == 0.5 and qs[0]["x"] == 0.0 and qs[0]["w"] == 1.0, "moved qkey wrong: %s" % (qs[0],)
assert abs(qs[1]["t"] - 1.0) < 1e-7 and abs(qs[1]["y"] - 0.70710678) < 1e-7, "sibling qkey moved: %s" % (qs[1],)
tr1 = d["anims"][0]["tracks"][1]
assert tr1["channel"] == "px", "track 1 is not px"
assert [k["t"] for k in tr1["keys"]] == [0.0, 1.0], "px times changed"
assert [k["v"] for k in tr1["keys"]] == [0.0, 2.0], "px values changed"
print("az json ok (rot qkey [0.5 identity, 1 yrot], px verbatim)")
PYEOF
AZJ_RC=$?
set -e
[ "$AZJ_RC" = "0" ] || { echo "FAIL: scenario AZ json witness"; exit 1; }
# Pixel witnesses (position-pinned - the R140/R142 lesson: counts alone can
# hide span shifts, so every claim pins a coordinate).
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def at(path, x, y):
    data, off, w, h, row = read_bmp(path)
    base = off + (h - 1 - y) * row
    i = base + x * 3
    return (data[i + 2], data[i + 1], data[i])
def count_color(path, r, g, b, y0, y1, x0, x1):
    data, off, w, h, row = read_bmp(path)
    n = 0
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        for x in range(x0, x1):
            i = base + x * 3
            if data[i] == b and data[i + 1] == g and data[i + 2] == r:
                n += 1
    return n
def band(path, y0, y1, x0, x1):
    data, off, w, h, row = read_bmp(path)
    out = bytearray()
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        out += data[base + x0*3 : base + x1*3]
    return bytes(out)
WARN = (220, 120, 60)   # key-marker orange (render.blood WARN_*)
ctrl = work + "/runAzCtrl/scene_editor.bmp"
mid  = work + "/runAzMid/scene_editor.bmp"
end  = work + "/runAzEnd/scene_editor.bmp"
# --- CONTROL: the rot lane paints its markers (the part-25 rendering
# witness). Row 0 (rot): two 4x4 dots at t=0 (col 674) and t=1 (col 810);
# row 1 (px sibling): the same columns. No dot at t=0.5 (col 742).
assert at(ctrl, 674, 406) == WARN, "az ctrl: rot marker at t=0 missing (got %s)" % (at(ctrl, 674, 406),)
assert at(ctrl, 810, 406) == WARN, "az ctrl: rot marker at t=1 missing"
assert at(ctrl, 742, 406) != WARN, "az ctrl: spurious rot marker at t=0.5"
n_rot = count_color(ctrl, *WARN, 404, 408, 670, 950)
assert n_rot == 32, "az ctrl: rot row WARN px %d != 32 (two 4x4 dots)" % n_rot
assert at(ctrl, 674, 428) == WARN and at(ctrl, 810, 428) == WARN, "az ctrl: px row markers missing"
n_px = count_color(ctrl, *WARN, 426, 430, 670, 950)
assert n_px == 32, "az ctrl: px row WARN px %d != 32" % n_px
# --- MID-DRAG (continuity): the dragged rot marker previews at the
# provisional t=0.5 column; the original column VACATES (the scrub cursor
# shows through - markers paint over it only when present); the sibling rot
# key AND the px row stay pinned (isolation).
assert at(mid, 742, 406) == WARN, "az mid: provisional rot marker not at t=0.5"
assert at(mid, 674, 406) != WARN, "az mid: vacated rot marker still painted"
assert at(mid, 810, 406) == WARN, "az mid: sibling rot key moved (isolation broken)"
assert at(mid, 674, 428) == WARN and at(mid, 810, 428) == WARN, "az mid: px row moved"
n_mid = count_color(mid, *WARN, 404, 408, 670, 950)
assert n_mid == 32, "az mid: rot row WARN px %d != 32 (dot moved, not duplicated)" % n_mid
# --- END (seamless): the committed marker lands at the provisional column;
# the row band AND the curve band are byte-identical mid vs end.
assert at(end, 742, 406) == WARN, "az end: committed rot marker not at t=0.5"
assert at(end, 674, 406) != WARN, "az end: old position still painted"
assert at(end, 810, 406) == WARN, "az end: sibling rot key moved"
assert band(mid, 396, 442, 640, 956) == band(end, 396, 442, 640, 956), "az: row band mid != end (snap at release?)"
# --- LIVE PREVIEW (the R141-R144 stack on the rot lane): the curve band
# plots the ACTIVE channel (rot - the first track) and RESHAPES mid-drag
# (liveness - the provisional structure differs from committed), then equals
# the mid band at END (seamless).
assert band(ctrl, 498, 555, 674, 947) != band(mid, 498, 555, 674, 947), "az: curve band ctrl==mid (rot preview inert?)"
assert band(mid, 498, 555, 674, 947) == band(end, 498, 555, 674, 947), "az: curve band mid != end (snap?)"
print("az px ok (rot dots 2x16 ctrl, provisional move 674->742 + vacate, sibling rot + px row pinned 32x2, row band + curve band mid==end seamless, curve ctrl!=mid live)")
PYEOF
AZP_RC=$?
set -e
[ "$AZP_RC" = "0" ] || { echo "FAIL: scenario AZ pixel probe"; exit 1; }
# DETERMINISM: the control rerun byte-identical.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/az_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runAzCtrl2" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/azctrl2.out" 2>&1
cmp "$WORK/runAzCtrl/scene_editor.bmp" "$WORK/runAzCtrl2/scene_editor.bmp" || { echo "FAIL: scenario AZ BMP not deterministic across runs"; exit 1; }
echo "scenario AZ green (rot-lane markers render at the rot-key times, grab + fine/full drag retime via the qkey twin, mid-drag continuity + sibling rot/px isolation, doc untouched mid-drag, curve band live + mid==end seamless, tap inert, undo cascade exact, deterministic)"

# ---------------------------------------------------------------
# Scenario BA (Arc D deepening part 25): the rot-lane marker's EASE PIP +
# the pip's sibling isolation under a drag. The eased rot key (t=0, easein)
# paints the SAME 2x2 green pip the scalar lane uses (mx+3, ry+5 - the
# shared-dot choice's pip convention); dragging the OTHER rot key (t=1 ->
# 0.5) moves its dot while the pip stays pinned at the eased key's column
# (the key_t gate's lane-composed isolation), the moved dot's original
# column vacates, and the END commit carries the ease mode verbatim on the
# surviving key (JSON witness: "ease":2 on the t=0 qkey). The linear rot
# key paints NO pip (the declared-default neutrality). Determinism rerun.
# ---------------------------------------------------------------
cat > "$WORK/ba_ctrl.script" <<EOF
new
add Door _ 0 0 0
select 0
animadd Door spin 2 0
animkey Door spin rot 0 0 0 0 1 easein
animkey Door spin rot 1 0 0.70710678 0 0.70710678
key 104
save BA_CTRL
EOF
cat > "$WORK/ba_mid.script" <<EOF
new
add Door _ 0 0 0
select 0
animadd Door spin 2 0
animkey Door spin rot 0 0 0 0 1 easein
animkey Door spin rot 1 0 0.70710678 0 0.70710678
key 104
dragdown 810 406
dragmove 742 406
save BA_MID
EOF
cat > "$WORK/ba_end.script" <<EOF
new
add Door _ 0 0 0
select 0
animadd Door spin 2 0
animkey Door spin rot 0 0 0 0 1 easein
animkey Door spin rot 1 0 0.70710678 0 0.70710678
key 104
dragdown 810 406
dragmove 742 406
dragup 742 406
save BA_END
EOF
sed -i '' "s|BA_CTRL|$WORK/runBaCtrl/BA_CTRL|" "$WORK/ba_ctrl.script" 2>/dev/null || sed -i "s|BA_CTRL|$WORK/runBaCtrl/BA_CTRL|" "$WORK/ba_ctrl.script"
sed -i '' "s|BA_MID|$WORK/runBaMid/BA_MID|" "$WORK/ba_mid.script" 2>/dev/null || sed -i "s|BA_MID|$WORK/runBaMid/BA_MID|" "$WORK/ba_mid.script"
sed -i '' "s|BA_END|$WORK/runBaEnd/BA_END|" "$WORK/ba_end.script" 2>/dev/null || sed -i "s|BA_END|$WORK/runBaEnd/BA_END|" "$WORK/ba_end.script"
mkdir -p "$WORK/runBaCtrl" "$WORK/runBaMid" "$WORK/runBaEnd" "$WORK/runBaCtrl2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ba_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBaCtrl" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bactrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ba_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBaMid" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bamid.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ba_end.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBaEnd" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/baend.out" 2>&1
for f in bactrl bamid baend; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario BA $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# The grab resolved the t=1 rot marker (the SECOND qkey - the walk's first
# match on the painted footprint) and the END committed t=1 -> 0.5.
grep -q "^\[se] drag start kind=key node=Door clip=spin ch=rot t=1" "$WORK/bamid.out" || { echo "FAIL: BA rot-grab marker missing"; grep "drag" "$WORK/bamid.out"; exit 1; }
grep -q "^\[se] drag end kind=key node=Door clip=spin ch=rot from=1 to=0.5" "$WORK/baend.out" || { echo "FAIL: BA retime-commit marker missing"; exit 1; }
cmp "$WORK/runBaMid/BA_MID" "$WORK/runBaCtrl/BA_CTRL" || { echo "FAIL: BA mid-drag mutated the doc"; exit 1; }
# Element-wise JSON witness: the ease mode rides the SURVIVING t=0 qkey
# verbatim ("ease":2 = SE_EASE_IN); the moved key lands at t=0.5 with its
# quaternion verbatim.
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
d = json.load(open(work + "/runBaEnd/BA_END"))
qs = d["anims"][0]["tracks"][0]["qkeys"]
assert len(qs) == 2, "expected 2 qkeys, got %d" % len(qs)
assert qs[0]["t"] == 0.0 and qs[0].get("ease") == 2, "ease lost on the surviving key: %s" % (qs[0],)
assert qs[0]["w"] == 1.0, "identity component lost: %s" % (qs[0],)
assert abs(qs[1]["t"] - 0.5) < 1e-7 and abs(qs[1]["y"] - 0.70710678) < 1e-7, "moved qkey wrong: %s" % (qs[1],)
assert "ease" not in qs[1], "linear key gained an ease field: %s" % (qs[1],)
print("ba json ok (ease=2 verbatim on t=0, moved key [0.5 yrot] linear)")
PYEOF
BAJ_RC=$?
set -e
[ "$BAJ_RC" = "0" ] || { echo "FAIL: scenario BA json witness"; exit 1; }
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def at(path, x, y):
    data, off, w, h, row = read_bmp(path)
    base = off + (h - 1 - y) * row
    i = base + x * 3
    return (data[i + 2], data[i + 1], data[i])
def count_color(path, r, g, b, y0, y1, x0, x1):
    data, off, w, h, row = read_bmp(path)
    n = 0
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        for x in range(x0, x1):
            i = base + x * 3
            if data[i] == b and data[i + 1] == g and data[i + 2] == r:
                n += 1
    return n
def band(path, y0, y1, x0, x1):
    data, off, w, h, row = read_bmp(path)
    out = bytearray()
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        out += data[base + x0*3 : base + x1*3]
    return bytes(out)
WARN = (220, 120, 60)
EASE = (90, 210, 130)
ctrl = work + "/runBaCtrl/scene_editor.bmp"
mid  = work + "/runBaMid/scene_editor.bmp"
end  = work + "/runBaEnd/scene_editor.bmp"
# --- CONTROL: the eased rot key (t=0, col 674) paints the 2x2 pip at
# (677..679, 401..403); the linear rot key (t=1, col 810) paints NO pip.
assert at(ctrl, 677, 402) == EASE, "ba ctrl: ease pip missing at the eased key (got %s)" % (at(ctrl, 677, 402),)
assert at(ctrl, 678, 401) == EASE, "ba ctrl: ease pip second pixel missing"
assert at(ctrl, 813, 402) != EASE, "ba ctrl: linear key gained a pip"
n_pip = count_color(ctrl, *EASE, 396, 418, 670, 950)
assert n_pip == 4, "ba ctrl: pip px %d != 4 (one 2x2 pip)" % n_pip
n_rot = count_color(ctrl, *WARN, 404, 408, 670, 950)
assert n_rot == 32, "ba ctrl: rot row WARN px %d != 32" % n_rot
# --- MID-DRAG: the dragged t=1 marker moves to 742; its original column
# vacates; the pip stays pinned at the eased key's column (the key_t gate's
# isolation - the pip belongs to the NON-dragged key).
assert at(mid, 742, 406) == WARN, "ba mid: provisional marker not at t=0.5"
assert at(mid, 810, 406) != WARN, "ba mid: vacated marker still painted"
assert at(mid, 677, 402) == EASE, "ba mid: pip moved with the drag (isolation broken)"
n_pip_mid = count_color(mid, *EASE, 396, 418, 670, 950)
assert n_pip_mid == 4, "ba mid: pip px %d != 4 (pip duplicated or lost)" % n_pip_mid
# --- END (seamless): the row band mid == end byte-identical.
assert at(end, 742, 406) == WARN, "ba end: committed marker not at t=0.5"
assert at(end, 677, 402) == EASE, "ba end: pip lost after commit"
assert band(mid, 396, 442, 640, 956) == band(end, 396, 442, 640, 956), "ba: row band mid != end (snap at release?)"
print("ba px ok (eased pip 4px at 677, linear no pip, mid move 810->742 + vacate, pip pinned mid+end, row band mid==end seamless)")
PYEOF
BAP_RC=$?
set -e
[ "$BAP_RC" = "0" ] || { echo "FAIL: scenario BA pixel probe"; exit 1; }
# DETERMINISM: the control rerun byte-identical.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ba_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBaCtrl2" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bactrl2.out" 2>&1
cmp "$WORK/runBaCtrl/scene_editor.bmp" "$WORK/runBaCtrl2/scene_editor.bmp" || { echo "FAIL: scenario BA BMP not deterministic across runs"; exit 1; }
echo "scenario BA green (rot ease pip renders at the eased key, linear key pip-free, pip sibling-isolated under a drag, moved dot vacates + lands seamlessly, ease verbatim in the saved doc, deterministic)"

# ---------------------------------------------------------------
# Scenario BB (Arc D deepening part 26): BUTTON DISCRIMINATION - the
# editor gap list's carried item ("button discrimination": distinguishing
# left/right/middle mouse buttons in the editor's click/drag handling).
# THE INPUT-MODEL INVESTIGATION VERDICT: pkg/ui DOES carry button identity -
# EV_DOWN/EV_UP `mods` bits 16..17 (the package's BUTTON_SHIFT/BUTTON_MASK
# wire contract: 0 = Left, 1 = Right, 2 = Middle) decode into
# InputKind.Down { button } for every on_input handler, and the routing
# itself never clicks or drags a control on a non-left press (non-left Downs
# route to the nearest Flag.Down input handler; right presses continue past
# .Pass to on_right_click). The GAP was editor-side: se_ptr_reply stayed
# button-blind (its own R134 defect-#2 note documented it), so right/middle
# presses fired the LEFT-click family (MenuClickAt -> CLICK act -> seek/
# select). This arc lands the discrimination in the editor layer ONLY (no
# pkg/ui change needed): se_ptr_reply binds the Down's button - LEFT keeps
# the legacy path byte-for-byte, RIGHT/MIDDLE take a distinct branch ahead
# of the zone gates and queue .BtnAt -> SE_APP_BTN_RIGHT/MIDDLE pseudo-ops,
# which resolve the pane and print "[se] btn <word> x=.. y=.. pane=..
# unbound" (the documented hook point for context menus / panning; NO
# seek/select/drag conflation). The injection hooks grew the optional
# trailing btn word (pointer/drag/dragdown/dragup; dragmove REFUSES it -
# EV_MOVE carries no button bits, its mods bits 16+ are the wheel-phase
# space). Play-lock: the btn acts sit under the blanket pseudo-op lock (no
# router exemption - terminal recognizers, not routers).
# WITNESSES:
#   - LIVENESS (the left path responds where right/middle do not): bb_ctrl's
#     left pointer at (810,420) prints click-timeline + anim-seek and MOVES
#     the content band vs the no-press baseline; bb_right/bb_mid at the SAME
#     point print the btn marker with NO click/seek marker and the content
#     band BYTE-IDENTICAL to the baseline (zero visual conflation).
#   - EXPLICIT-LEFT NEUTRALITY: `pointer 810 420 left` converges on bb_ctrl
#     (the word path itself is behavior-neutral for the declared default).
#   - NO-GRIP UNDER HEDIT (the strongest contrast): bb_dragr's
#     `dragdown 674 406 right` sits at the EXACT coordinate AZ proves grabs
#     a key marker with the LEFT button - the right press prints the btn
#     marker, ZERO drag-start/move/end markers appear across the full
#     down+move+up sequence (pkg/ui never forms a grip for a non-left
#     press), and the doc + content band stay byte-identical to the hedit
#     baseline (the right press adds nothing).
#   - FAIL-CLOSED GRAMMAR: an unknown button word (pointer ... bogus) and
#     the button word on dragmove both refuse at PARSE (badline; strict mode
#     exits 1) - the move form's refusal pins the EV_MOVE no-button-bits
#     contract.
#   - DOC NEUTRALITY: every right/middle run saves a document byte-identical
#     to its baseline (the acts mutate nothing).
#   - STATUS-BAND NOTE (MEASURED): the right/middle runs save under
#     DIFFERENT names than their baselines, so the status band's plabel is
#     path-dependent - but under long mktemp paths the visible plabel span
#     is the shared $WORK prefix and the differing suffix clips past the
#     window's right edge (IDENTICAL bands; short paths differ - both shapes
#     observed). The status comparison is therefore INFORMATIONAL; the
#     content band (y < 588) is the load-bearing equality pin.
#   PART-48 UPDATE: the short-WORK lane (NIUBEE_SE_WORK, R167) promotes the
#     status comparison from INFORMATIONAL to a POSITIVE WITNESS under the
#     SHORT regime only: the label MUST fit the band there, so the pixel
#     probe now asserts (1) the base/right status-band diff is NONZERO (the
#     masking detector - a clipped-identical band under a short WORK means
#     silent degradation toward the masked regime) and (2) the diff reaches
#     the LAST-CHAR CELL of the longer save path (the end-of-label pin - a
#     clip point that moved INTO the label keeps the diff nonzero while the
#     tail goes blank; this tier fires there). Both tiers are INERT under
#     the long lane (the clipped-identical shape is the EXPECTED
#     measurement there). The witness is pure harness - zero product change.
#   - PLAY-LOCK: a mid-play right/middle press refuses reason=playing (the
#     blanket pseudo-op lock covers the new acts - no router exemption; the
#     J-scenario idiom witnesses it non-strict).
#   - TEETH (mutation targets, verified red-then-reverted): (1) drop the
#     bcode != LEFT branch in se_ptr_reply -> right/middle queue MenuClickAt
#     -> bb_right fails (btn marker absent + click/seek markers present +
#     content band drifts); (2) map .BtnAt onto SE_APP_CLICK in on() -> same
#     failure shape (the recognition collapses into the left router).
#   - DETERMINISM: the bb_right rerun is byte-identical.
# PART-27 UPDATE (Arc D deepening part 27 - the context menu landed ON this
# hook point): the RIGHT press is no longer an unbound recognizer - it opens
# the context menu-at-point through the FOURTH menu slot (SE_MENU_CTX). Three
# JUSTIFIED FLIPS, counted precisely:
#   FLIP 1 (markers): bb_right/bb_dragr's "[se] btn right ... unbound" becomes
#     "[se] ctx open x=.. y=.. pane=timeline items=2" (the real menu-open
#     action). MIDDLE is UNCHANGED (still the unbound recognizer - pan is the
#     future arc), so bb_mid's marker + neutrality stand as landed.
#   FLIP 2 (pixels): bb_right/bb_dragr's content band is NO LONGER
#     byte-identical to the no-press baseline - the ctx menu OVERLAYS the
#     timeline at the anchor. The equality pin is REPLACED by the stronger
#     box-containment probe: EVERY content-band diff pixel falls INSIDE the
#     menu rect ([810,861)x[420,448) / [674,725)x[406,434)), the rect carries
#     the menu's own border/backdrop/accent pixels, and the pixels just
#     outside the rect stay byte-identical (zero conflation OUTSIDE the menu -
#     the position-pinned discipline the R140/R142-R146 lesson demands).
#   FLIP 3 (play-lock): the mid-play right press OPENS the menu instead of
#     refusing (the menu-open rides the CLICK-router exemption - pure
#     navigation state; the routed items carry their OWN family locks one
#     level down, witnessed in scenario BC). MIDDLE stays under the blanket
#     lock (bb_playlock's btnmiddle refusal stands).
# UNCHANGED: every left-path run (bb_base/bb_ctrl/bb_lword/bbdbase), the
# middle-button runs (bb_mid), ALL doc-neutrality cmps (the menu-open mutates
# NOTHING - doc-untouched-until-select), the fail-closed grammar badlines, and
# the determinism rerun. The right-press NEVER activates a bar-menu item (the
# R146 "no MENU-state resolution" shape keeps its meaning for bar menus).
# PART-28 UPDATE (Arc D deepening part 28 - the middle-button pan landed ON
# this hook point): MIDDLE is no longer the unbound terminal recognizer - it
# is the pan-ARM recognizer. TWO JUSTIFIED FLIPS, counted precisely:
#   FLIP 1 (markers): bb_mid's "[se] btn middle ... pane=timeline unbound"
#     becomes "[se] btn middle ... pane=timeline nopan" - the press on the
#     TIMELINE pane is still recognized distinctly (no seek/select/grip
#     conflation), but the form now says WHY nothing pans: the timeline has no
#     pan binding (its scroll stays wheel-driven, R136). The bb_mid CONTENT
#     BAND stays byte-identical to the baseline (nopan = zero visual change -
#     the equality pin stands) and the doc neutrality stands (nopan mutates
#     NOTHING). A middle press on the PREVIEW pane would print "pan arm"
#     instead - witnessed in scenario BE, not here.
#   FLIP 2 (play-lock): the mid-play middle press NO LONGER refuses
#     reason=playing - BTN_MIDDLE joined the CLICK/SCROLL router exemption
#     with the pan design (panning is PURE view state, the SCROLL family
#     contract), so bb_playlock's mid-play middle press dispatches to the same
#     "nopan" marker as its editing-mode twin. The mid-play RIGHT press is
#     UNCHANGED (ctx open, part 27).
# UNCHANGED BY PART 28: every left-path run, the bb_mid content-band equality
# pin (nopan = zero visual change), ALL doc-neutrality cmps, the no-grip-under-
# hedit witnesses (pkg/ui still never forms a grip for a non-left press), the
# fail-closed grammar badlines (the dragmove word refusal pins the EV_MOVE
# no-button-bits contract - unchanged), and the determinism rerun. The UP
# delivery the pan needs (the .Up mask flag) leaves the left/right paths
# byte-identical: their releases queue NOTHING (on() ignores non-MIDDLE
# BtnUp) - the bb_ctrl/bb_right pixels and markers stand exactly as landed.
# ---------------------------------------------------------------
# Shared document builder (grammar-built; the AB-proven timeline-click
# geometry: Door selected + spin clip with TWO tracks -> the row band holds
# y=420, x=810 -> t=1 dyadic-exact). Each run saves under its OWN name (the
# placeholder -> absolute-path substitution idiom); the per-run save names
# are the documented plabel path-dependence the pixel probe accounts for.
bb_build() {
    cat <<EOF
new
add Door _ 0 0 0
select 0
animadd Door spin 2 0
animkey Door spin px 0 0
animkey Door spin px 1 2
animkey Door spin py 0 1
animkey Door spin py 1 1
EOF
}
{ bb_build; echo "save BB_BASE"; } > "$WORK/bb_base.script"
{ bb_build; echo "pointer 810 420"; echo "save BB_CTRL"; } > "$WORK/bb_ctrl.script"
{ bb_build; echo "pointer 810 420 right"; echo "save BB_RIGHT"; } > "$WORK/bb_right.script"
{ bb_build; echo "pointer 810 420 middle"; echo "save BB_MID"; } > "$WORK/bb_mid.script"
{ bb_build; echo "pointer 810 420 left"; echo "save BB_LWORD"; } > "$WORK/bb_lword.script"
{ bb_build; echo "key 104"; echo "save BB_DBASE"; } > "$WORK/bb_dbase.script"
{ bb_build; echo "key 104"; echo "dragdown 674 406 right"; echo "save BB_DRAGR"; } > "$WORK/bb_dragr.script"
{ bb_build; echo "key 104"; echo "dragdown 674 406 right"; echo "dragmove 742 406"; echo "dragup 742 406"; echo "save BB_DFILL"; } > "$WORK/bb_dfull.script"
# Play-lock witness (the J-scenario idiom - non-strict): part 28 FLIP 2 - the
# mid-play RIGHT press opens the ctx menu (part 27 exemption) and the mid-play
# MIDDLE press dispatches to the "nopan" marker (BTN_MIDDLE joined the
# CLICK/SCROLL exemption with the pan design - pure view state); NEITHER
# refuses reason=playing any more.
{ bb_build; echo "play"; echo "pointer 810 420 right"; echo "pointer 810 420 middle"; } > "$WORK/bb_playlock.script"
cat > "$WORK/bb_bad.script" <<'EOF'
new
pointer 810 420 bogus
dragmove 674 406 right
EOF
# Placeholder -> absolute path substitution (the scenario A idiom).
sed -i '' "s|BB_BASE|$WORK/runBbBase/BB_BASE|" "$WORK/bb_base.script" 2>/dev/null || sed -i "s|BB_BASE|$WORK/runBbBase/BB_BASE|" "$WORK/bb_base.script"
sed -i '' "s|BB_CTRL|$WORK/runBbCtrl/BB_CTRL|" "$WORK/bb_ctrl.script" 2>/dev/null || sed -i "s|BB_CTRL|$WORK/runBbCtrl/BB_CTRL|" "$WORK/bb_ctrl.script"
sed -i '' "s|BB_RIGHT|$WORK/runBbRight/BB_RIGHT|" "$WORK/bb_right.script" 2>/dev/null || sed -i "s|BB_RIGHT|$WORK/runBbRight/BB_RIGHT|" "$WORK/bb_right.script"
sed -i '' "s|BB_MID|$WORK/runBbMid/BB_MID|" "$WORK/bb_mid.script" 2>/dev/null || sed -i "s|BB_MID|$WORK/runBbMid/BB_MID|" "$WORK/bb_mid.script"
sed -i '' "s|BB_LWORD|$WORK/runBbLword/BB_LWORD|" "$WORK/bb_lword.script" 2>/dev/null || sed -i "s|BB_LWORD|$WORK/runBbLword/BB_LWORD|" "$WORK/bb_lword.script"
sed -i '' "s|BB_DBASE|$WORK/runBbDbase/BB_DBASE|" "$WORK/bb_dbase.script" 2>/dev/null || sed -i "s|BB_DBASE|$WORK/runBbDbase/BB_DBASE|" "$WORK/bb_dbase.script"
sed -i '' "s|BB_DRAGR|$WORK/runBbDragr/BB_DRAGR|" "$WORK/bb_dragr.script" 2>/dev/null || sed -i "s|BB_DRAGR|$WORK/runBbDragr/BB_DRAGR|" "$WORK/bb_dragr.script"
sed -i '' "s|BB_DFILL|$WORK/runBbDfull/BB_DFILL|" "$WORK/bb_dfull.script" 2>/dev/null || sed -i "s|BB_DFILL|$WORK/runBbDfull/BB_DFILL|" "$WORK/bb_dfull.script"
mkdir -p "$WORK/runBbBase" "$WORK/runBbCtrl" "$WORK/runBbRight" "$WORK/runBbMid" "$WORK/runBbLword" "$WORK/runBbDbase" "$WORK/runBbDragr" "$WORK/runBbDfull" "$WORK/runBbPlaylock" "$WORK/runBbBad" "$WORK/runBbRight2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bb_base.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBbBase" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bbbase.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bb_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBbCtrl" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bbctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bb_right.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBbRight" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bbright.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bb_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBbMid" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bbmid.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bb_lword.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBbLword" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bblword.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bb_dbase.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBbDbase" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bbdbase.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bb_dragr.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBbDragr" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bbdragr.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bb_dfull.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBbDfull" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bbdfull.out" 2>&1
# The play-lock run is NON-STRICT (the J idiom): the mid-play refusals are
# the witnesses; strict mode would fail them by design.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bb_playlock.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBbPlaylock" "$APP" > "$WORK/bbplaylock.out" 2>&1
for f in bbbase bbctrl bbright bbmid bblword bbdbase bbdragr bbdfull; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario BB $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# --- MARKER WITNESSES ---
# LIVENESS: the left pointer at (810,420) resolves the timeline click + seek.
grep -q "^\[se] click timeline x=810 y=420 t=1" "$WORK/bbctrl.out" || { echo "FAIL: BB left-click timeline marker missing"; exit 1; }
grep -q "^\[se] anim seek t=1 from=0" "$WORK/bbctrl.out" || { echo "FAIL: BB inner animseek marker missing"; exit 1; }
# DISCRIMINATION: right opens the context menu (part 27 - the R146 unbound
# recognizer became the real menu-open action), middle prints the btn marker
# with pane resolution (part 28 FLIP 1: the "nopan" form - the timeline pane
# carries no pan binding; the press is still recognized distinctly)...
grep -q "^\[se] ctx open x=810 y=420 pane=timeline items=2" "$WORK/bbright.out" || { echo "FAIL: BB right-btn ctx-open marker missing"; exit 1; }
grep -q "^\[se] btn middle x=810 y=420 pane=timeline nopan" "$WORK/bbmid.out" || { echo "FAIL: BB middle-btn marker missing"; exit 1; }
# ...and NEVER the left-click family (no conflation).
for f in bbright bbmid; do
    grep -q "click timeline" "$WORK/$f.out" && { echo "FAIL: scenario BB $f conflated the right/middle press with the timeline click"; exit 1; }
    grep -q "anim seek" "$WORK/$f.out" && { echo "FAIL: scenario BB $f conflated the press with animseek"; exit 1; }
done
# EXPLICIT-LEFT NEUTRALITY: the word path prints the legacy markers.
grep -q "^\[se] click timeline x=810 y=420 t=1" "$WORK/bblword.out" || { echo "FAIL: BB explicit-left click marker missing"; exit 1; }
# NO-GRIP UNDER HEDIT: the right dragdown at AZ's key-marker coordinate opens
# the ctx menu (part 27) and ZERO drag-lifecycle markers appear across
# down+move+up.
grep -q "^\[se] ctx open x=674 y=406 pane=timeline items=2" "$WORK/bbdragr.out" || { echo "FAIL: BB right-dragdown ctx-open marker missing"; exit 1; }
for f in bbdragr bbdfull; do
    grep -q "drag start" "$WORK/$f.out" && { echo "FAIL: scenario BB $f formed a drag grip on a right press"; exit 1; }
    grep -q "drag move" "$WORK/$f.out" && { echo "FAIL: scenario BB $f delivered a drag move on a right press"; exit 1; }
    grep -q "drag end" "$WORK/$f.out" && { echo "FAIL: scenario BB $f delivered a drag end on a right press"; exit 1; }
done
# PLAY-LOCK (part 27 FLIP 3): the mid-play RIGHT press OPENS the ctx menu (the
# menu-open rides the CLICK-router exemption - pure navigation state; the
# routed items carry their OWN family locks one level down, witnessed in
# scenario BC), while MIDDLE stays under the blanket lock and refuses
# reason=playing. Neither press reaches the old unbound form for its button.
grep -q "^\[se] ctx open x=810 y=420 pane=timeline items=2" "$WORK/bbplaylock.out" || { echo "FAIL: BB play-lock ctx-open marker missing (mid-play open exempted?)"; exit 1; }
grep -q "^\[se] btn middle x=810 y=420 pane=timeline nopan" "$WORK/bbplaylock.out" || { echo "FAIL: BB play-lock btnmiddle nopan marker missing (part 28 FLIP 2: mid-play middle dispatches under the exemption?)"; exit 1; }
grep -q "refused op=btnmiddle" "$WORK/bbplaylock.out" && { echo "FAIL: scenario BB play-lock run still refuses btnmiddle (part 28 FLIP 2 stale?)"; exit 1; }
grep -q "btn right" "$WORK/bbplaylock.out" && { echo "FAIL: scenario BB play-lock run reached the old unbound right recognizer"; exit 1; }
grep -q "^\[se] checks green" "$WORK/bbplaylock.out" || { echo "FAIL: scenario BB playlock run not green"; tail -5 "$WORK/bbplaylock.out"; exit 1; }
# DOC NEUTRALITY: every right/middle run saves byte-identically to its baseline.
cmp "$WORK/runBbRight/BB_RIGHT" "$WORK/runBbBase/BB_BASE" || { echo "FAIL: BB right press mutated the doc"; exit 1; }
cmp "$WORK/runBbMid/BB_MID" "$WORK/runBbBase/BB_BASE" || { echo "FAIL: BB middle press mutated the doc"; exit 1; }
cmp "$WORK/runBbLword/BB_LWORD" "$WORK/runBbCtrl/BB_CTRL" || { echo "FAIL: BB explicit-left doc != left control doc"; exit 1; }
cmp "$WORK/runBbDragr/BB_DRAGR" "$WORK/runBbDbase/BB_DBASE" || { echo "FAIL: BB right dragdown mutated the doc"; exit 1; }
cmp "$WORK/runBbDfull/BB_DFILL" "$WORK/runBbDbase/BB_DBASE" || { echo "FAIL: BB right full-drag mutated the doc"; exit 1; }
# FAIL-CLOSED GRAMMAR: unknown word + the word on dragmove refuse at parse.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bb_bad.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBbBad" "$APP" > "$WORK/bbbad.out" 2>&1
grep -q "^\[se] badline line=[0-9]* text=pointer 810 420 bogus" "$WORK/bbbad.out" || { echo "FAIL: BB unknown-button-word badline missing"; exit 1; }
grep -q "^\[se] badline line=[0-9]* text=dragmove 674 406 right" "$WORK/bbbad.out" || { echo "FAIL: BB dragmove-button-word badline missing"; exit 1; }
set +e
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bb_bad.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBbBad" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bbbadstrict.out" 2>&1
BBBAD_RC=$?
set -e
[ "$BBBAD_RC" = "1" ] || { echo "FAIL: scenario BB strict badline exit=$BBBAD_RC expected 1"; exit 1; }
grep -q "^\[se] checks failed" "$WORK/bbbadstrict.out" || { echo "FAIL: scenario BB strict summary missing"; exit 1; }
# --- PIXEL WITNESSES (content band y < 588; the status band carries the
# documented plabel path-dependence - the save names differ per run) ---
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys, os
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def band(tup, y0, y1, x0, x1):
    data, off, w, h, row = tup
    out = bytearray()
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        out += data[base + x0 * 3 : base + x1 * 3]
    return bytes(out)
CONTENT = (0, 588, 0, 960)   # y < 588 = content; y >= 588 = status band
base = read_bmp(work + "/runBbBase/scene_editor.bmp")
ctrl = read_bmp(work + "/runBbCtrl/scene_editor.bmp")
right = read_bmp(work + "/runBbRight/scene_editor.bmp")
mid = read_bmp(work + "/runBbMid/scene_editor.bmp")
lword = read_bmp(work + "/runBbLword/scene_editor.bmp")
dbase = read_bmp(work + "/runBbDbase/scene_editor.bmp")
dragr = read_bmp(work + "/runBbDragr/scene_editor.bmp")
y0, y1, x0, x1 = CONTENT
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    return tuple(data[b + x*3 : b + x*3 + 3])
def contained_diffs(a, b, rx0, ry0, rx1, ry1):
    # EVERY content-band pixel that differs between frames a and b must fall
    # inside the menu rect [rx0,rx1) x [ry0,ry1) - the position-pinned
    # containment probe (the R140/R142-R146 lesson: counts can lie, positions
    # cannot). Returns the diff count.
    n = 0
    for y in range(y0, y1):
        for x in range(x0, x1):
            if px(a, x, y) != px(b, x, y):
                assert rx0 <= x < rx1 and ry0 <= y < ry1, \
                    "BB: content diff at (%d,%d) OUTSIDE the menu rect (conflation?)" % (x, y)
                n += 1
    return n
# LIVENESS: the left pointer MOVES the content band (the playhead seeks to
# t=1) - the test point responds to the LEFT button (the neutrality of the
# right/middle runs below is NOT vacuous).
assert band(base, y0, y1, x0, x1) != band(ctrl, y0, y1, x0, x1), "BB: left pointer did not move the content band (liveness broken?)"
# MIDDLE NEUTRAL ON THE TIMELINE (part 28 FLIP 1 keeps the pin): the middle
# press leaves the content band BYTE-IDENTICAL to the no-press baseline - the
# timeline pane carries no pan binding ("nopan"), so the recognizer prints its
# marker and the view does not move (zero visual conflation, the R146 shape
# stands under the new form).
assert band(base, y0, y1, x0, x1) == band(mid, y0, y1, x0, x1), "BB: middle press changed the content band (conflation?)"
# RIGHT OPENS THE CTX MENU (part 27 FLIP 2): the content band is NO LONGER
# byte-identical (the menu overlays the timeline at the anchor) - the equality
# pin becomes BOX CONTAINMENT: every diff pixel falls inside the menu rect
# [810,861) x [420,448) (anchor 810,420; timeline 2 items: w=51 =
# uitext_width("Insert Key")+12, h=28 = 2*SE_MENU_ITEM_H - both MEASURED), the
# rect's top border row carries the kernel's border color across its full
# width, the selected row 0 carries the accent fill (BGR file order: the
# kernel's (60,90,160) accent reads (160,90,60)), and the menu really paints
# (diff count > 0 - liveness, not vacuity).
nd = contained_diffs(base, right, 810, 420, 861, 448)
assert nd > 0, "BB: right press painted NOTHING (ctx menu missing?)"
for bx in range(810, 861):
    assert px(right, bx, 420) == (90, 90, 90), "BB: ctx menu top border incomplete at x=%d" % bx
acc = sum(1 for yy in range(421, 433) for xx in range(811, 860) if px(right, xx, yy) == (160, 90, 60))
assert acc > 200, "BB: ctx menu row-0 accent fill missing (%d px)" % acc
# EXPLICIT-LEFT NEUTRALITY: the word path converges on the bare left control.
assert band(ctrl, y0, y1, x0, x1) == band(lword, y0, y1, x0, x1), "BB: explicit-left word changed the content band vs bare left"
# NO-GRIP UNDER HEDIT (part 27 FLIP 2): the right dragdown opens the ctx menu
# at (674,406) - the hedit baseline gains ONLY the menu rect [674,725) x
# [406,434) (containment probe) and NO drag-grip preview anywhere else (the
# grip leak the old equality pin guarded stays impossible: every diff is the
# menu's own pixels).
nd2 = contained_diffs(dbase, dragr, 674, 406, 725, 434)
assert nd2 > 0, "BB: right dragdown painted NOTHING (ctx menu missing?)"
for bx in range(674, 725):
    assert px(dragr, bx, 406) == (90, 90, 90), "BB: dragr ctx menu top border incomplete at x=%d" % bx
acc2 = sum(1 for yy in range(407, 419) for xx in range(675, 724) if px(dragr, xx, yy) == (160, 90, 60))
assert acc2 > 200, "BB: dragr ctx menu row-0 accent fill missing (%d px)" % acc2
# STATUS BAND: under the LONG lane this comparison stays INFORMATIONAL - the
# plabel path-dependence MAY be visible (short paths: the save names differ
# -> the band differs) or CLIPPED IDENTICAL (long mktemp paths: the visible
# plabel span is the shared $WORK prefix and the differing suffix falls past
# the window's right edge - the MEASURED behavior this scenario pinned).
# Neither shape affects the long-lane claim: the content band (y < 588) is
# the load-bearing equality pin, and the doc witnesses above prove the acts
# mutate nothing. Under the SHORT-WORK lane the same comparison becomes a
# POSITIVE WITNESS (part 48 below) - there the clipped-identical shape is a
# FAILURE, not an observation.
STATUS = (588, 600, 0, 960)
sb = band(base, *STATUS)
sr = band(right, *STATUS)
ndiff = sum(1 for i in range(len(sb)) if sb[i] != sr[i])
print("bb status band: %d bytes differing (plabel path-dependence; clipped-identical under long temp paths)" % ndiff)
# BRACKET GLYPH WITNESS (Arc D deepening part 50 - the charset-gap closure):
# the status label's leading '[' cell (x=560..564, y=588..594) carries the DIM
# glyph pixels now that '[' is IN the charset (it rendered BLANK before while
# the pen still advanced); the base frame is post-save-clean (flags=""), so
# ']' sits in cell 1 (x=566..570) with the same 11-pixel footprint ('[' =
# 0x0E/0x08.../0x0E = 3+1*5+3 px; BMP BGR of DIM RGB (130,136,150)). ACTIVE
# IN BOTH LANES - the bracket cells sit at the label's start, left of any
# plabel clip point. TEETH: drop '[' from CHARSET (or zero its FONT_ROWS) and
# these counts fall to 0 - the mutation fires here.
DIM_BGR = (150, 136, 130)  # se_r_status DIM RGB (130,136,150), BMP BGR order
def cell_ink(t, cx0, cy0):
    n = 0
    for yy in range(cy0, cy0 + 7):
        for xx in range(cx0, cx0 + 5):
            if px(t, xx, yy) == DIM_BGR:
                n += 1
    return n
ob = cell_ink(base, 560, 588)
cb = cell_ink(base, 566, 588)
assert ob == 11 and cb == 11, ("BB: status-label bracket glyphs missing (part-50 charset gap reopened? "
    "'[' cell ink=%d, ']' cell ink=%d, expected 11 each)" % (ob, cb))
print("bb bracket witness ok ('[' cell 11 px, ']' cell 11 px - charset gap closed)")
print("bb px ok (left liveness moves content band; middle band byte-identical to baseline; right/dragr diffs CONTAINED in their ctx-menu rects with border+accent painted; explicit-left == bare left)")
# POSITIVE "LABEL FITS THE BAND" WITNESS (Arc D deepening part 48): the
# short-WORK lane exists BECAUSE the status-bar save-path label FITS the
# band there (render.blood se_r_status paints "[flags] UNDO:U REDO:R ${plabel}"
# at x=560 y=588; window 960 wide). If a future pane/font change moves the
# clip point left, the lane would SILENTLY degrade toward the masked regime
# (the long-mktemp clipped-identical shape) with no signal at all. Two-tier
# assertion, ACTIVE ONLY under NIUBEE_SE_WORK (inert under the long lane,
# where diff==0 is the EXPECTED measurement, not a failure):
#   tier 1 (masking detector): the base/right status bands must DIFFER.
#     Both runs save under different names and carry IDENTICAL flag/undo/redo
#     state (both post-save; the long-lane measurement of 0 differing bytes
#     proves every non-plabel status pixel matches between them), so any
#     nonzero diff can only come from the VISIBLE plabel glyphs.
#   tier 2 (end-of-label pin, MEASURED geometry): the diff must reach the
#     LAST-CHAR CELL of the longer save path. The 5x7 font advances 6px per
#     char at scale 1 (FONT_W=5 + 1, runtime/font.blood fb_draw_text), the
#     label starts at x=560 (se_r_status), and the fixed prefix
#     "[] UNDO:U REDO:- " is 17 chars: the pen advance is 6px per char
#     REGARDLESS of charset coverage (part 50 added '[' ']' '_' to the
#     charset - they paint now - but this tier's cell geometry never depended
#     on coverage), and both runs carry identical flags/undo/redo state
#     (post-save: "", "U",
#     "-" - the same fact that makes the long-lane diff 0). A clip point
#     that moved INTO the label keeps tier 1 nonzero while the tail goes
#     blank - this tier fires there.
lane = os.environ.get("NIUBEE_SE_WORK", "")
if lane != "":
    assert ndiff > 0, ("BB: short-WORK lane status band is CLIPPED-IDENTICAL - the "
        "save-path label does NOT fit the band (silent degradation toward the "
        "masked regime? a pane/font change moved the clip point?)")
    pa = work + "/runBbBase/BB_BASE"
    pb = work + "/runBbRight/BB_RIGHT"
    cp = os.path.commonprefix([pa, pb])
    mlen = len(pa)
    if len(pb) > mlen:
        mlen = len(pb)
    xcell = 560 + (17 + mlen - 1) * 6
    hit = 0
    gmin = 9999
    gmax = -1
    for yy in range(588, 595):
        for xx in range(0, 960):
            if px(base, xx, yy) != px(right, xx, yy):
                if xx < gmin:
                    gmin = xx
                if xx > gmax:
                    gmax = xx
                if xx >= xcell and xx < xcell + 5:
                    hit += 1
    assert hit > 0, ("BB: short-WORK lane status-band diff has NO pixel in the label's "
        "last-char cell x=%d..%d (observed diff span x=%d..%d) - the save-path label "
        "tail is NOT fully visible (clip point moved into the label; silent "
        "degradation toward the masked regime)" % (xcell, xcell + 5, gmin, gmax))
    print("bb label-fits witness ok (short lane WORK=%s: status diff %d bytes, diff span x=%d..%d, last-char cell x=%d painted; common prefix %d chars)" % (lane, ndiff, gmin, gmax, xcell, len(cp)))
else:
    print("bb label-fits witness inert (long lane: label clips past the pane edge - clipped-identical is the EXPECTED shape)")
PYEOF
BBP_RC=$?
set -e
[ "$BBP_RC" = "0" ] || { echo "FAIL: scenario BB pixel probe"; exit 1; }
# DETERMINISM: the bb_right rerun byte-identical.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bb_right.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBbRight2" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bbright2.out" 2>&1
cmp "$WORK/runBbRight/scene_editor.bmp" "$WORK/runBbRight2/scene_editor.bmp" || { echo "FAIL: scenario BB BMP not deterministic across runs"; exit 1; }
echo "scenario BB green (button discrimination: right press opens the ctx menu (part 27: ctx-open marker + menu rect painted, diffs CONTAINED in the rect), middle is the pan-arm recognizer with the timeline nopan form (part 28 FLIP 1: marker + byte-identical band - no pan binding there), mid-play middle dispatches under the exemption (part 28 FLIP 2: nopan marker, no refusal), zero left-click conflation (no seek/select/grip), doc-neutral on every right/middle run, left path unchanged (liveness + explicit-left neutral; the .Up mask flag leaves their releases silent), no-grip under hedit at AZ's key coordinate, fail-closed grammar (unknown word + dragmove word badline, strict exit 1), deterministic, part-48 label-fits witness: short lane asserts the status band DIFFERS (masking detector) and reaches the save path's last-char cell (end-of-label pin); inert under the long lane)"

# ---------------------------------------------------------------
# Scenario BC (Arc D deepening part 27): RIGHT-BUTTON CONTEXT MENU - the
# editor gap list item post-R146 ("right-button context menu ... needs
# menu-at-point state + item routing"). THE DESIGN (documented in main.blood's
# header): the context menu joins the EXISTING R135 menu state machine as the
# FOURTH slot (SE_MENU_CTX = 3 in the SAME menu_open/menu_sel State) - NOT a
# parallel system: outside-click-close, Escape-close, keyboard navigation and
# the choose-closes semantic all serve it unchanged; only the ANCHOR (the
# clamped pointer point instead of a title cell) and the ITEM SOURCE (the
# core's pane-parameterized se_ctx_* vocabulary instead of the fixed bar
# lists) differ. Every item ROUTES to an EXISTING act through se_menu_apply
# (the ONE dispatch table the keyboard Enter path shares); opening mutates
# NOTHING (doc-untouched-until-select witnessed below).
# WITNESSES:
#   - OPEN STATE (bc_open): a right press on the tree pane opens the menu at
#     the pointer - "[se] ctx open x=100 y=300 pane=tree items=4" - and the
#     BMP shows the menu box at the anchor: the position-pinned CONTAINMENT
#     probe (EVERY content diff falls inside [100,167)x[300,356) - w=67 =
#     uitext_width("Delete Subtree")+12, h=56 = 4*SE_MENU_ITEM_H, both
#     MEASURED), the full-width top border, the row-0 accent fill (menu_sel=0)
#     and the item glyphs (ink pixels). DOC UNTOUCHED-UNTIL-SELECT: the saved
#     document is byte-identical to the baseline (opening is pure navigation).
#   - ITEM ROUTING (bc_route): selecting "Delete" (row 2) routes to the
#     EXISTING SE_OP_REMOVE act - the save drops to nodes=0, and UNDO restores
#     the baseline BYTE-EXACTLY (the routed edit goes through the existing
#     act's SNAP history - the menu adds no undo layer of its own).
#   - CLOSE/DISMISS SEMANTICS (three runs, each restoring the content band
#     BYTE-IDENTICALLY to the no-menu baseline): left-click anywhere else
#     consumes + closes (the Godot outside-click convention - no pane action
#     leaks through); ESC closes WITHOUT quitting (strict green proves the
#     .Quit arm took the menu-close branch); a second right press toggles it
#     shut (exactly ONE ctx-open marker across the run).
#   - KEYBOARD ROUTE (bc_menuenter): Enter (.MenuEnter) routes the ctx item
#     through the SAME se_menu_apply table the click path uses - "Add Node"
#     opens the inline add field (parent_sel=0), doc untouched.
#   - FAIL-CLOSED REFUSALS (bc_refuse, non-strict): the preview pane refuses
#     reason=noctx (no context vocabulary - raycast picking owns its left-
#     click) and the tree/props gap refuses reason=nopane (the click-router's
#     own forms); neither opens a menu (content band byte-identical, doc
#     identical).
#   - PLAY-LOCK POLICY (bc_playlock, non-strict): mid-play the menu OPENS (the
#     R146 "revisit with the context-menu design" note landed: the open is
#     pure navigation state riding the CLICK-router exemption) but the routed
#     Delete item refuses reason=playing through its OWN family lock one level
#     down (the Run menu's visible-but-refused precedent); the whole play
#     cycle leaves the document byte-identical to the baseline (J idiom
#     neutrality).
#   - TEETH (mutation targets, verified red-then-reverted): (1) force
#     se_ctx_item_count(tree) to 0 -> bc_open fails (refusal marker instead of
#     ctx-open + no menu pixels); (2) drop the tree item-2 push in
#     se_menu_apply's CTX branch -> bc_route fails (no removal, doc unchanged);
#     (3) drop the right-press toggle in on()'s BtnAt arm -> bc_dismissr fails
#     (the menu stays open, content band drifts); (4) remove BTN_RIGHT from
#     the play-lock exemption -> bc_playlock fails (refusal instead of
#     ctx-open).
#   - DETERMINISM: the bc_open rerun is byte-identical.
# ---------------------------------------------------------------
bc_build() {
    cat <<EOF
new
add Door _ 0 0 0
select 0
animadd Door spin 2 0
animkey Door spin px 0 0
animkey Door spin px 1 2
animkey Door spin py 0 1
animkey Door spin py 1 1
EOF
}
{ bc_build; echo "save BC_BASE"; } > "$WORK/bc_base.script"
{ bc_build; echo "pointer 100 300 right"; echo "save BC_OPEN"; } > "$WORK/bc_open.script"
{ bc_build; echo "pointer 100 300 right"; echo "pointer 110 330 left"; echo "save BC_DEL"; echo "undo"; echo "save BC_UNDO"; } > "$WORK/bc_route.script"
{ bc_build; echo "pointer 100 300 right"; echo "pointer 500 100 left"; echo "save BC_DISL"; } > "$WORK/bc_dismissl.script"
{ bc_build; echo "pointer 100 300 right"; echo "key 27"; echo "save BC_DISE"; } > "$WORK/bc_dismise.script"
{ bc_build; echo "pointer 100 300 right"; echo "pointer 120 310 right"; echo "save BC_DISR"; } > "$WORK/bc_dismissr.script"
{ bc_build; echo "pointer 800 100 right"; echo "pointer 284 300 right"; echo "save BC_REF"; } > "$WORK/bc_refuse.script"
{ bc_build; echo "play"; echo "pointer 100 300 right"; echo "pointer 110 330 left"; echo "stop"; echo "save BC_PLAY"; } > "$WORK/bc_playlock.script"
{ bc_build; echo "pointer 100 300 right"; echo "key 13"; echo "save BC_ENTER"; } > "$WORK/bc_menuenter.script"
# Placeholder -> absolute path substitution (the scenario A idiom).
sed -i '' "s|BC_BASE|$WORK/runBcBase/BC_BASE|" "$WORK/bc_base.script" 2>/dev/null || sed -i "s|BC_BASE|$WORK/runBcBase/BC_BASE|" "$WORK/bc_base.script"
sed -i '' "s|BC_OPEN|$WORK/runBcOpen/BC_OPEN|" "$WORK/bc_open.script" 2>/dev/null || sed -i "s|BC_OPEN|$WORK/runBcOpen/BC_OPEN|" "$WORK/bc_open.script"
sed -i '' "s|BC_DEL|$WORK/runBcRoute/BC_DEL|" "$WORK/bc_route.script" 2>/dev/null || sed -i "s|BC_DEL|$WORK/runBcRoute/BC_DEL|" "$WORK/bc_route.script"
sed -i '' "s|BC_UNDO|$WORK/runBcRoute/BC_UNDO|" "$WORK/bc_route.script" 2>/dev/null || sed -i "s|BC_UNDO|$WORK/runBcRoute/BC_UNDO|" "$WORK/bc_route.script"
sed -i '' "s|BC_DISL|$WORK/runBcDismissl/BC_DISL|" "$WORK/bc_dismissl.script" 2>/dev/null || sed -i "s|BC_DISL|$WORK/runBcDismissl/BC_DISL|" "$WORK/bc_dismissl.script"
sed -i '' "s|BC_DISE|$WORK/runBcDismise/BC_DISE|" "$WORK/bc_dismise.script" 2>/dev/null || sed -i "s|BC_DISE|$WORK/runBcDismise/BC_DISE|" "$WORK/bc_dismise.script"
sed -i '' "s|BC_DISR|$WORK/runBcDismissr/BC_DISR|" "$WORK/bc_dismissr.script" 2>/dev/null || sed -i "s|BC_DISR|$WORK/runBcDismissr/BC_DISR|" "$WORK/bc_dismissr.script"
sed -i '' "s|BC_REF|$WORK/runBcRefuse/BC_REF|" "$WORK/bc_refuse.script" 2>/dev/null || sed -i "s|BC_REF|$WORK/runBcRefuse/BC_REF|" "$WORK/bc_refuse.script"
sed -i '' "s|BC_PLAY|$WORK/runBcPlaylock/BC_PLAY|" "$WORK/bc_playlock.script" 2>/dev/null || sed -i "s|BC_PLAY|$WORK/runBcPlaylock/BC_PLAY|" "$WORK/bc_playlock.script"
sed -i '' "s|BC_ENTER|$WORK/runBcMenuenter/BC_ENTER|" "$WORK/bc_menuenter.script" 2>/dev/null || sed -i "s|BC_ENTER|$WORK/runBcMenuenter/BC_ENTER|" "$WORK/bc_menuenter.script"
mkdir -p "$WORK/runBcBase" "$WORK/runBcOpen" "$WORK/runBcRoute" "$WORK/runBcDismissl" "$WORK/runBcDismise" "$WORK/runBcDismissr" "$WORK/runBcRefuse" "$WORK/runBcPlaylock" "$WORK/runBcMenuenter" "$WORK/runBcOpen2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bc_base.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBcBase" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bcb.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bc_open.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBcOpen" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bco.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bc_route.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBcRoute" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bcr.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bc_dismissl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBcDismissl" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bcdl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bc_dismise.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBcDismise" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bcde.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bc_dismissr.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBcDismissr" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bcdr.out" 2>&1
# The refusal + play-lock runs are NON-STRICT (the J/BB idiom): the refusals
# are the witnesses; strict mode would fail them by design.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bc_refuse.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBcRefuse" "$APP" > "$WORK/bcref.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bc_playlock.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBcPlaylock" "$APP" > "$WORK/bcpl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bc_menuenter.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBcMenuenter" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bcme.out" 2>&1
for f in bcb bco bcr bcdl bcde bcdr bcme; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario BC $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
grep -q "^\[se] checks green" "$WORK/bcref.out" || { echo "FAIL: scenario BC bcref not green"; tail -5 "$WORK/bcref.out"; exit 1; }
grep -q "^\[se] checks green" "$WORK/bcpl.out" || { echo "FAIL: scenario BC bcpl not green"; tail -5 "$WORK/bcpl.out"; exit 1; }
# --- MARKER WITNESSES ---
# OPEN STATE: the ctx-open marker carries the pane + item count.
grep -q "^\[se] ctx open x=100 y=300 pane=tree items=4" "$WORK/bco.out" || { echo "FAIL: BC ctx-open marker missing"; exit 1; }
# ITEM ROUTING: the Delete item routes to SE_OP_REMOVE (save drops to nodes=0)
# and undo restores nodes=1; the journal carries the removal entry.
grep -q "saved path=.* nodes=0 props=0" "$WORK/bcr.out" || { echo "FAIL: BC routed-delete did not drop the doc"; exit 1; }
grep -q "saved path=.* nodes=1 props=0" "$WORK/bcr.out" || { echo "FAIL: BC undo did not restore the doc"; exit 1; }
grep -q '"kind":1' "$WORK/bcr.out" || { echo "FAIL: BC removal journal entry missing"; exit 1; }
# DISMISS: left-outside / ESC / right-toggle each leave exactly the baseline
# doc; the right-toggle run opens the menu EXACTLY ONCE (toggle, not re-open).
cmp "$WORK/runBcDismissl/BC_DISL" "$WORK/runBcBase/BC_BASE" || { echo "FAIL: BC left-outside dismiss mutated the doc"; exit 1; }
cmp "$WORK/runBcDismise/BC_DISE" "$WORK/runBcBase/BC_BASE" || { echo "FAIL: BC ESC dismiss mutated the doc"; exit 1; }
cmp "$WORK/runBcDismissr/BC_DISR" "$WORK/runBcBase/BC_BASE" || { echo "FAIL: BC right-toggle dismiss mutated the doc"; exit 1; }
CNT=$(grep -c "ctx open" "$WORK/bcdr.out")
[ "$CNT" = "1" ] || { echo "FAIL: BC right-toggle run printed $CNT ctx-open markers (expected 1)"; exit 1; }
# KEYBOARD ROUTE: Enter routes ctx item 0 through the shared table.
grep -q "^\[se] edit open mode=add parent_sel=0" "$WORK/bcme.out" || { echo "FAIL: BC MenuEnter ctx route missing"; exit 1; }
cmp "$WORK/runBcMenuenter/BC_ENTER" "$WORK/runBcBase/BC_BASE" || { echo "FAIL: BC MenuEnter route mutated the doc (open is not a commit)"; exit 1; }
# REFUSALS: preview noctx + gap nopane, both fail-closed forms.
grep -q "^\[se] refused op=btnright x=800 y=100 pane=preview reason=noctx" "$WORK/bcref.out" || { echo "FAIL: BC preview noctx refusal missing"; exit 1; }
grep -q "^\[se] refused op=btnright x=284 y=300 reason=nopane" "$WORK/bcref.out" || { echo "FAIL: BC gap nopane refusal missing"; exit 1; }
cmp "$WORK/runBcRefuse/BC_REF" "$WORK/runBcBase/BC_BASE" || { echo "FAIL: BC refusal run mutated the doc"; exit 1; }
# PLAY-LOCK: mid-play open WORKS (the exemption) and the routed Delete item
# refuses reason=playing through its OWN lock; the old btnright refusal form
# is gone; the whole cycle is doc-neutral.
grep -q "^\[se] ctx open x=100 y=300 pane=tree items=4" "$WORK/bcpl.out" || { echo "FAIL: BC mid-play ctx-open missing (exemption regressed?)"; exit 1; }
grep -q "^\[se] refused op=remove reason=playing" "$WORK/bcpl.out" || { echo "FAIL: BC mid-play item refusal missing"; exit 1; }
grep -q "op=btnright reason=playing" "$WORK/bcpl.out" && { echo "FAIL: BC play-lock run reached the old blanket btnright refusal"; exit 1; }
cmp "$WORK/runBcPlaylock/BC_PLAY" "$WORK/runBcBase/BC_BASE" || { echo "FAIL: BC play cycle mutated the doc"; exit 1; }
# DOC UNTOUCHED-UNTIL-SELECT: the open run itself saves byte-identically.
cmp "$WORK/runBcOpen/BC_OPEN" "$WORK/runBcBase/BC_BASE" || { echo "FAIL: BC open mutated the doc"; exit 1; }
# --- PIXEL WITNESSES (content band y < 588; the status band carries the
# documented plabel path-dependence - the save names differ per run) ---
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def band(tup, y0, y1, x0, x1):
    data, off, w, h, row = tup
    out = bytearray()
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        out += data[base + x0 * 3 : base + x1 * 3]
    return bytes(out)
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    return tuple(data[b + x*3 : b + x*3 + 3])
CONTENT = (0, 588, 0, 960)
y0, y1, x0, x1 = CONTENT
base = read_bmp(work + "/runBcBase/scene_editor.bmp")
openm = read_bmp(work + "/runBcOpen/scene_editor.bmp")
disl = read_bmp(work + "/runBcDismissl/scene_editor.bmp")
dise = read_bmp(work + "/runBcDismise/scene_editor.bmp")
disr = read_bmp(work + "/runBcDismissr/scene_editor.bmp")
refu = read_bmp(work + "/runBcRefuse/scene_editor.bmp")
# OPEN: the menu box at the anchor (100,300), tree 4 items: w=67 (MEASURED:
# uitext_width("Delete Subtree")+12), h=56 = 4*SE_MENU_ITEM_H. Containment:
# every content diff falls inside [100,167)x[300,356); the top border row is
# complete; row 0 carries the accent (menu_sel=0; BGR file order: the kernel's
# (60,90,160) reads (160,90,60)); the item glyphs paint (ink 235).
nd = 0
for y in range(y0, y1):
    for x in range(x0, x1):
        if px(base, x, y) != px(openm, x, y):
            assert 100 <= x < 167 and 300 <= y < 356, "BC: content diff at (%d,%d) OUTSIDE the menu rect" % (x, y)
            nd += 1
assert nd > 0, "BC: open painted NOTHING (ctx menu missing?)"
for bx in range(100, 167):
    assert px(openm, bx, 300) == (90, 90, 90), "BC: ctx menu top border incomplete at x=%d" % bx
acc = sum(1 for yy in range(301, 313) for xx in range(101, 166) if px(openm, xx, yy) == (160, 90, 60))
assert acc > 200, "BC: ctx menu row-0 accent fill missing (%d px)" % acc
ink = sum(1 for yy in range(300, 356) for xx in range(100, 167) if px(openm, xx, yy) == (235, 235, 235))
assert ink > 100, "BC: ctx menu item glyphs missing (%d ink px)" % ink
# DISMISS RESTORES BYTE-IDENTITY: left-outside / ESC / right-toggle each end
# with the menu CLOSED - the content band equals the no-menu baseline exactly
# (the status band is informational: the save names differ per run).
assert band(base, y0, y1, x0, x1) == band(disl, y0, y1, x0, x1), "BC: left-outside dismiss did not restore the content band"
assert band(base, y0, y1, x0, x1) == band(dise, y0, y1, x0, x1), "BC: ESC dismiss did not restore the content band"
assert band(base, y0, y1, x0, x1) == band(disr, y0, y1, x0, x1), "BC: right-toggle dismiss did not restore the content band"
# REFUSALS OPEN NOTHING: the refusal run's content band equals the baseline.
assert band(base, y0, y1, x0, x1) == band(refu, y0, y1, x0, x1), "BC: refusal run changed the content band (a menu opened?)"
print("bc px ok (open menu contained in [100,167)x[300,356) with border+accent+glyphs; three dismiss paths restore byte-identity; refusals open nothing)")
PYEOF
BCP_RC=$?
set -e
[ "$BCP_RC" = "0" ] || { echo "FAIL: scenario BC pixel probe"; exit 1; }
# DETERMINISM: the bc_open rerun byte-identical.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bc_open.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBcOpen2" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bco2.out" 2>&1
cmp "$WORK/runBcOpen/scene_editor.bmp" "$WORK/runBcOpen2/scene_editor.bmp" || { echo "FAIL: scenario BC BMP not deterministic across runs"; exit 1; }
echo "scenario BC green (context menu: right-click opens menu-at-point with the tree item set (marker + contained box pixels + accent + glyphs), Delete item routes to the existing REMOVE act with undo fidelity (SNAP history), dismiss restores byte-identity via left-outside/ESC/right-toggle, Enter routes through the shared table, preview noctx + gap nopane refusals fail closed, mid-play open exempted with the item refusing reason=playing downstream, doc untouched until select, deterministic)"

# ---------------------------------------------------------------
# Scenario BD (Arc D deepening part 27): CONTEXT-MENU ITEM ROUTING ACROSS
# PANES - the per-pane item sets routing to their EXISTING acts, witnessed
# pane by pane (the menu is a NAVIGATION surface over existing functionality;
# every witness below is an act that already had a keyboard/click twin).
# THE PER-PANE ITEM SETS (the core's se_ctx_* vocabulary, rationale in its
# section header): tree 4 (Add Node/Rename/Delete/Delete Subtree - the Edit
# menu's node-action subset + rename, the Godot tree right-click shape);
# props 1 (Edit Field - the numeric inline-field opener, 'p'/Tab keyboard
# form; field targeting from the anchor row needs the loop-owned scroll
# bridge and stays a follow-up); timeline 2 (Insert Key/Seek Home - the 'k'
# and Home twins); preview 0 (refuses noctx - BC witnesses it).
# WITNESSES:
#   - TREE RENAME (bd_rename): the Rename item routes to SE_APP_EDIT_OPEN_
#     RENAME ("edit open mode=rename node=0"); the inline overlay paints over
#     the tree row ONLY (diffs contained in the tree pane x < 280); the doc is
#     untouched (opening an edit field is not a commit).
#   - PROPS EDIT FIELD (bd_props): the Edit Field item routes to
#     SE_APP_EDIT_OPEN_NUM with the field-0 payload ("edit open mode=num
#     node=0 field=px"); the numeric overlay paints over the props panel ONLY
#     (diffs contained in x [288,632)); doc untouched.
#   - TIMELINE INSERT KEY (bd_tkey): seek away first (the left click at
#     (900,420) moves the scrub cursor - eui state, doc-neutral), then the
#     Insert Key item routes to SE_APP_ANIM_KEYAT at the cursor ("anim keyat
#     node=Door clip=spin"); the doc GROWS (a new key) and UNDO restores the
#     baseline byte-exactly (SNAP fidelity through the routed act).
#   - TIMELINE SEEK HOME (bd_shome): the Seek Home item routes to
#     SE_APP_ANIM_SEEK payload 2 ("anim seek t=0 from="); the cursor is eui
#     state - the doc stays byte-identical.
#   - NO-SELECTION GATE (bd_nosel, non-strict): on an EMPTY document (nothing
#     selected - the `add` grammar auto-selects its node, so the run starts
#     from a bare `new`), the Rename item routes to the dispatch's OWN
#     fail-closed refusal ("refused op=editopen reason=noselection") - the
#     menu does not invent a guard the act lacks; the doc stays empty.
#   - TEETH (mutation targets, verified red-then-reverted): (1) route the
#     props item onto SE_APP_EDIT_OPEN_RENAME instead of SE_APP_EDIT_OPEN_NUM
#     -> bd_props fails (wrong-mode marker + the overlay lands on the tree
#     pane, breaking the props containment probe); (2) drop the timeline
#     item-0 push -> bd_tkey fails (no animkeyat marker, doc unchanged).
#   - DETERMINISM: the bd_tkey rerun is byte-identical.
# ---------------------------------------------------------------
bd_build() {
    cat <<EOF
new
add Door _ 0 0 0
select 0
animadd Door spin 2 0
animkey Door spin px 0 0
animkey Door spin px 1 2
animkey Door spin py 0 1
animkey Door spin py 1 1
EOF
}
{ bd_build; echo "save BD_BASE"; } > "$WORK/bd_base.script"
{ bd_build; echo "pointer 100 300 right"; echo "pointer 110 316 left"; echo "save BD_REN"; } > "$WORK/bd_rename.script"
{ bd_build; echo "pointer 400 150 right"; echo "pointer 410 155 left"; echo "save BD_PRO"; } > "$WORK/bd_props.script"
{ bd_build; echo "pointer 900 420"; echo "pointer 810 420 right"; echo "pointer 820 425 left"; echo "save BD_INSERT"; echo "undo"; echo "save BD_UNDOKEY"; } > "$WORK/bd_tkey.script"
{ bd_build; echo "pointer 900 420"; echo "pointer 810 420 right"; echo "pointer 820 439 left"; echo "save BD_SH"; } > "$WORK/bd_shome.script"
cat > "$WORK/bd_nosel.script" <<EOF
new
pointer 100 300 right
pointer 110 316 left
save $WORK/runBdNoSel/BD_NS
EOF
# Placeholder -> absolute path substitution (the scenario A idiom).
sed -i '' "s|BD_BASE|$WORK/runBdBase/BD_BASE|" "$WORK/bd_base.script" 2>/dev/null || sed -i "s|BD_BASE|$WORK/runBdBase/BD_BASE|" "$WORK/bd_base.script"
sed -i '' "s|BD_REN|$WORK/runBdRename/BD_REN|" "$WORK/bd_rename.script" 2>/dev/null || sed -i "s|BD_REN|$WORK/runBdRename/BD_REN|" "$WORK/bd_rename.script"
sed -i '' "s|BD_PRO|$WORK/runBdProps/BD_PRO|" "$WORK/bd_props.script" 2>/dev/null || sed -i "s|BD_PRO|$WORK/runBdProps/BD_PRO|" "$WORK/bd_props.script"
sed -i '' "s|BD_INSERT|$WORK/runBdTkey/BD_INSERT|" "$WORK/bd_tkey.script" 2>/dev/null || sed -i "s|BD_INSERT|$WORK/runBdTkey/BD_INSERT|" "$WORK/bd_tkey.script"
sed -i '' "s|BD_UNDOKEY|$WORK/runBdTkey/BD_UNDOKEY|" "$WORK/bd_tkey.script" 2>/dev/null || sed -i "s|BD_UNDOKEY|$WORK/runBdTkey/BD_UNDOKEY|" "$WORK/bd_tkey.script"
sed -i '' "s|BD_SH|$WORK/runBdShome/BD_SH|" "$WORK/bd_shome.script" 2>/dev/null || sed -i "s|BD_SH|$WORK/runBdShome/BD_SH|" "$WORK/bd_shome.script"
mkdir -p "$WORK/runBdBase" "$WORK/runBdRename" "$WORK/runBdProps" "$WORK/runBdTkey" "$WORK/runBdShome" "$WORK/runBdNoSel" "$WORK/runBdTkey2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bd_base.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBdBase" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bdb.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bd_rename.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBdRename" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bdrn.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bd_props.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBdProps" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bdpr.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bd_tkey.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBdTkey" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bdtk.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bd_shome.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBdShome" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bdsh.out" 2>&1
# The no-selection run is NON-STRICT: the noselection refusal is the witness.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bd_nosel.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBdNoSel" "$APP" > "$WORK/bdns.out" 2>&1
for f in bdb bdrn bdpr bdtk bdsh; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario BD $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
grep -q "^\[se] checks green" "$WORK/bdns.out" || { echo "FAIL: scenario BD bdns not green"; tail -5 "$WORK/bdns.out"; exit 1; }
# --- MARKER WITNESSES ---
grep -q "^\[se] ctx open x=100 y=300 pane=tree items=4" "$WORK/bdrn.out" || { echo "FAIL: BD tree ctx-open missing"; exit 1; }
grep -q "^\[se] edit open mode=rename node=0" "$WORK/bdrn.out" || { echo "FAIL: BD rename route missing"; exit 1; }
cmp "$WORK/runBdRename/BD_REN" "$WORK/runBdBase/BD_BASE" || { echo "FAIL: BD rename-open mutated the doc (open is not a commit)"; exit 1; }
grep -q "^\[se] ctx open x=400 y=150 pane=props items=1" "$WORK/bdpr.out" || { echo "FAIL: BD props ctx-open missing"; exit 1; }
grep -q "^\[se] edit open mode=num node=0 field=px" "$WORK/bdpr.out" || { echo "FAIL: BD edit-field route missing"; exit 1; }
cmp "$WORK/runBdProps/BD_PRO" "$WORK/runBdBase/BD_BASE" || { echo "FAIL: BD edit-open mutated the doc"; exit 1; }
grep -q "^\[se] ctx open x=810 y=420 pane=timeline items=2" "$WORK/bdtk.out" || { echo "FAIL: BD timeline ctx-open missing"; exit 1; }
grep -q "^\[se] anim keyat node=Door clip=spin" "$WORK/bdtk.out" || { echo "FAIL: BD insert-key route missing"; exit 1; }
cmp "$WORK/runBdTkey/BD_INSERT" "$WORK/runBdBase/BD_BASE" >/dev/null 2>&1 && { echo "FAIL: BD insert-key did not grow the doc"; exit 1; }
cmp "$WORK/runBdTkey/BD_UNDOKEY" "$WORK/runBdBase/BD_BASE" || { echo "FAIL: BD insert-key undo did not restore the baseline"; exit 1; }
grep -q "^\[se] anim seek t=0 from=" "$WORK/bdsh.out" || { echo "FAIL: BD seek-home route missing"; exit 1; }
cmp "$WORK/runBdShome/BD_SH" "$WORK/runBdBase/BD_BASE" || { echo "FAIL: BD seek-home mutated the doc (cursor is eui state)"; exit 1; }
grep -q "^\[se] refused op=editopen reason=noselection" "$WORK/bdns.out" || { echo "FAIL: BD no-selection gate refusal missing"; exit 1; }
grep -q "saved path=.* nodes=0 props=0" "$WORK/bdns.out" || { echo "FAIL: BD no-selection run mutated the doc (refusal must not add)"; exit 1; }
# --- PIXEL WITNESSES (overlay containment; the status band carries the
# documented plabel path-dependence - the save names differ per run) ---
set +e
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    return tuple(data[b + x*3 : b + x*3 + 3])
CONTENT = (0, 588, 0, 960)
y0, y1, x0, x1 = CONTENT
base = read_bmp(work + "/runBdBase/scene_editor.bmp")
ren = read_bmp(work + "/runBdRename/scene_editor.bmp")
pro = read_bmp(work + "/runBdProps/scene_editor.bmp")
# TREE RENAME: the inline overlay paints over the tree row ONLY - every diff
# falls inside the tree pane (x < 280; the menu itself closed on select).
nd = 0
for y in range(y0, y1):
    for x in range(x0, x1):
        if px(base, x, y) != px(ren, x, y):
            assert x < 280, "BD: rename-overlay diff at (%d,%d) outside the tree pane" % (x, y)
            nd += 1
assert nd > 0, "BD: rename overlay painted NOTHING"
# PROPS EDIT FIELD: the numeric overlay paints over the props panel ONLY
# (x [288,632)).
nd2 = 0
for y in range(y0, y1):
    for x in range(x0, x1):
        if px(base, x, y) != px(pro, x, y):
            assert 288 <= x < 632, "BD: edit-field overlay diff at (%d,%d) outside the props pane" % (x, y)
            nd2 += 1
assert nd2 > 0, "BD: edit-field overlay painted NOTHING"
print("bd px ok (rename overlay contained in the tree pane; edit-field overlay contained in the props pane)")
PYEOF
BDP_RC=$?
set -e
[ "$BDP_RC" = "0" ] || { echo "FAIL: scenario BD pixel probe"; exit 1; }
# DETERMINISM: the bd_tkey rerun byte-identical.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bd_tkey.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBdTkey2" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bdtk2.out" 2>&1
cmp "$WORK/runBdTkey/scene_editor.bmp" "$WORK/runBdTkey2/scene_editor.bmp" || { echo "FAIL: scenario BD BMP not deterministic across runs"; exit 1; }
echo "scenario BD green (context-menu routing across panes: tree Rename + props Edit Field + timeline Insert Key/Seek Home all route to their EXISTING acts with the documented markers, overlays contained in their panes, doc untouched until a routed edit commits (Insert Key grows the doc, undo restores byte-exactly), the no-selection gate refuses through the dispatch's own form, deterministic)"

# ---------------------------------------------------------------
# Scenario BE (Arc D deepening part 28): MIDDLE-BUTTON PAN - the editor gap
# list's carried item ("middle-button pan (hook point exists, still
# unbound+locked)"). THE PAN-TARGET INVESTIGATION VERDICT: the PREVIEW camera
# pans - the Godot-class canonical middle-drag gesture (the 3D viewport pan);
# the timeline/hierarchy scroll stays wheel-driven (R136) and the tree pane
# carries NO scroll state at all (the separate tree-scroll gap - assessed
# DISTINCT from pan: pan translates a camera through 3D, tree-scroll would be
# a row-window over a list; landing both poorly would serve neither). The
# GESTURE MODEL: a dedicated BtnAt/HoverAt/BtnUp lifecycle, NOT the DragEvent
# drag stack - pkg/ui never forms a grip for a non-left press (the R146
# finding), so the pan rides the input-handler stream: the mask grew the .Up
# flag (the R135 Move / R16 Wheel precedent; spike-verified that the .Send'd
# Down's grip delivers InputKind.Up { button } to the handler), on() arms at
# ROUTE time (the R147 ctx-open shape - acts drain only after every event
# routes, so an act-queued arm would go stale for the same batch's moves -
# the R134 batch-shape lesson), the moves ride .HoverAt LIVE, and the release
# disarms + books the PAN_END marker with the FINAL clamped offset packed.
# PAN MECHANICS: the offset translates BOTH the camera eye AND target along
# the camera's own plane (pure translation - se_pan_world's content-follows-
# pointer inversion), clamps into +/-SE_PAN_MAX_PX (499 - the payload-slot
# sizing), PERSISTS across gestures (the Godot convention; no reset gesture
# yet - the cap is the only bound), and mutates NOTHING (doc-untouched
# witnessed; view-only chrome state - the SCROLL family contract). The PICKER
# rides the SAME se_preview_cam_pan offset (se_pick_node_pan/se_hover_node_
# pan - the se_preview_cam ONE-source-of-truth invariant extended: paint and
# pick can never diverge under pan). PLAY-LOCK: BTN_MIDDLE + PAN_END join the
# CLICK/SCROLL exemption (pure view state) - mid-play they arm/disarm; the
# play pane renders through the plan's OWN vp, so a mid-play pan reaches the
# STATIC raster only after STOP (documented caveat). PARALLAX NOTE (measured,
# not a defect): a 3D camera translation shifts content by depth-dependent
# pixel amounts - only the TARGET-PLANE (z=0) content shifts by EXACTLY the
# pointer delta; nearer content (the fixture's Side node at z=3) shifts more
# (the centroid moves ~70px for a 40px drag). The witnesses pin the target-
# plane exactness (position-pinned probes - the R140/R142-R147 lesson) plus
# liveness/isolation/direction, never a uniform-shift assumption.
# WITNESSES:
#   - LIVENESS + CONTINUITY (be_pan): the fine-grained middle drag
#     (dragdown/dragmove/dragup middle) prints "pan arm" + "pan end x=40 y=0";
#     the preview band's target-plane content shifts EXACTLY (+40,0) - pinned
#     interior pixels satisfy panned(x+40,y)==base(x,y), the bulk match count
#     stays in its measured band, and the mesh centroid moves right (the
#     parallax-averaged direction). Sibling isolation: the tree/props columns
#     and the timeline band stay BYTE-IDENTICAL (panning the preview touches
#     nothing else). The final hover parks on the TREE pane (disarmed -> the
#     hover overlay is neutral in both frames - no wireframe contaminates the
#     continuity probes).
#   - TAP INERT (be_tap): a zero-move middle tap on the preview books the full
#     lifecycle ("pan arm" + "pan end x=0 y=0") and changes NOTHING (BMP ==
#     the no-press baseline; the BB zero-move shape extended to the pan pane).
#   - NOPAN RECOGNITION (be_nopan): middle presses on the TREE and TIMELINE
#     panes print the "nopan" form (recognized distinctly, no pan target -
#     the fail-closed recognition, SE_OK) and change NOTHING (BMP == baseline;
#     doc == baseline).
#   - CLAMP + PERSISTENCE (be_clamp): TWO gestures accumulate across the cap
#     (+299 then +299 -> 598 clamped to 499) - the "pan end x=499" marker
#     witnesses BOTH the persistence (gesture 2 sees gesture 1's offset; a
#     per-gesture reset would print x=299) AND the clamp (a broken clamp would
#     print x=598 - the teeth mutation fires THIS marker).
#   - FULL-GESTURE FORM (be_full): `drag <sx> <sy> <ex> <ey> middle` (one
#     line: DOWN+MOVE+UP through the real routing, one drain) pans both axes
#     ("pan end x=40 y=40") - the windowed cadence's single-event shape.
#   - PLAY-LOCK (be_playlock): a mid-play middle drag ARMS and DISARMS under
#     the exemption ("pan arm" + "pan end", ZERO "refused op=btnmiddle/
#     panend" markers - the R147 menu-open policy's sibling).
#   - DOC NEUTRALITY: every run saves byte-identical to the no-pan baseline
#     (the pan is a view op - the witnessed claim).
#   - DETERMINISM: the be_pan rerun is byte-identical.
# TEETH (mutation targets, verified red-then-reverted): (1) drop the on()
#   .BtnAt MIDDLE arm branch -> be_pan fails (no "pan arm" marker + the
#   continuity probes see no shift); (2) make se_pan_clamp the identity ->
#   be_clamp fails ("pan end x=598" instead of x=499) AND the oracle clamp
#   test fires; restore -> green.
# ---------------------------------------------------------------
GLB_BE="experiments/gltf-demo/assets/hierarchy.glb"
test -s "$GLB_BE" || { echo "FAIL: $GLB_BE missing"; exit 1; }
be_build() {
    cat <<EOF
new
importglb $PWD/$GLB_BE
EOF
}
{ be_build; echo "save BE_BASE"; } > "$WORK/be_base.script"
{ be_build; echo "dragdown 700 100 middle"; echo "dragmove 740 100"; echo "dragup 740 100 middle"; echo "hover 100 300"; echo "save BE_PAN"; } > "$WORK/be_pan.script"
{ be_build; echo "pointer 700 100 middle"; echo "save BE_TAP"; } > "$WORK/be_tap.script"
{ be_build; echo "pointer 100 300 middle"; echo "pointer 810 420 middle"; echo "save BE_NOPAN"; } > "$WORK/be_nopan.script"
{ be_build; echo "dragdown 660 100 middle"; echo "dragmove 959 100"; echo "dragup 959 100 middle"; echo "dragdown 660 120 middle"; echo "dragmove 959 120"; echo "dragup 959 120 middle"; echo "save BE_CLAMP"; } > "$WORK/be_clamp.script"
{ be_build; echo "drag 700 100 740 140 middle"; echo "hover 100 300"; echo "save BE_FULL"; } > "$WORK/be_full.script"
{ be_build; echo "play"; echo "dragdown 700 100 middle"; echo "dragmove 740 100"; echo "dragup 740 100 middle"; echo "stop"; } > "$WORK/be_playlock.script"
# Placeholder -> absolute path substitution (the scenario A idiom).
sed -i '' "s|BE_BASE|$WORK/runBeBase/BE_BASE|" "$WORK/be_base.script" 2>/dev/null || sed -i "s|BE_BASE|$WORK/runBeBase/BE_BASE|" "$WORK/be_base.script"
sed -i '' "s|BE_PAN|$WORK/runBePan/BE_PAN|" "$WORK/be_pan.script" 2>/dev/null || sed -i "s|BE_PAN|$WORK/runBePan/BE_PAN|" "$WORK/be_pan.script"
sed -i '' "s|BE_TAP|$WORK/runBeTap/BE_TAP|" "$WORK/be_tap.script" 2>/dev/null || sed -i "s|BE_TAP|$WORK/runBeTap/BE_TAP|" "$WORK/be_tap.script"
sed -i '' "s|BE_NOPAN|$WORK/runBeNopan/BE_NOPAN|" "$WORK/be_nopan.script" 2>/dev/null || sed -i "s|BE_NOPAN|$WORK/runBeNopan/BE_NOPAN|" "$WORK/be_nopan.script"
sed -i '' "s|BE_CLAMP|$WORK/runBeClamp/BE_CLAMP|" "$WORK/be_clamp.script" 2>/dev/null || sed -i "s|BE_CLAMP|$WORK/runBeClamp/BE_CLAMP|" "$WORK/be_clamp.script"
sed -i '' "s|BE_FULL|$WORK/runBeFull/BE_FULL|" "$WORK/be_full.script" 2>/dev/null || sed -i "s|BE_FULL|$WORK/runBeFull/BE_FULL|" "$WORK/be_full.script"
mkdir -p "$WORK/runBeBase" "$WORK/runBePan" "$WORK/runBeTap" "$WORK/runBeNopan" "$WORK/runBeClamp" "$WORK/runBeFull" "$WORK/runBePlaylock" "$WORK/runBePan2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/be_base.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBeBase" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bebase.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/be_pan.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBePan" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bepan.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/be_tap.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBeTap" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/betap.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/be_nopan.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBeNopan" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/benopan.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/be_clamp.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBeClamp" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/beclamp.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/be_full.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBeFull" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/befull.out" 2>&1
# The play-lock run is NON-STRICT (the J idiom): mid-play exemptions are the
# witnesses; strict mode would fail any unexpected refusal by design.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/be_playlock.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBePlaylock" "$APP" > "$WORK/beplaylock.out" 2>&1
for f in bebase bepan betap benopan beclamp befull; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario BE $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
grep -q "^\[se] checks green" "$WORK/beplaylock.out" || { echo "FAIL: scenario BE playlock not green"; tail -5 "$WORK/beplaylock.out"; exit 1; }
# --- MARKER WITNESSES ---
# LIVENESS: the fine-grained middle drag books the full lifecycle with the
# applied offset (the +40,0 drag).
grep -q "^\[se] pan arm x=700 y=100 pane=preview" "$WORK/bepan.out" || { echo "FAIL: BE pan-arm marker missing"; exit 1; }
grep -q "^\[se] pan end x=40 y=0" "$WORK/bepan.out" || { echo "FAIL: BE pan-end marker missing"; exit 1; }
grep -q "click\|anim seek\|drag start" "$WORK/bepan.out" && { echo "FAIL: BE pan conflated with the click/drag families"; exit 1; }
# TAP INERT: the zero-move tap books the lifecycle with a ZERO offset.
grep -q "^\[se] pan arm x=700 y=100 pane=preview" "$WORK/betap.out" || { echo "FAIL: BE tap pan-arm marker missing"; exit 1; }
grep -q "^\[se] pan end x=0 y=0" "$WORK/betap.out" || { echo "FAIL: BE tap pan-end marker missing"; exit 1; }
# NOPAN: tree + timeline middle presses print the nopan form, never pan arm/end.
grep -q "^\[se] btn middle x=100 y=300 pane=tree nopan" "$WORK/benopan.out" || { echo "FAIL: BE tree-nopan marker missing"; exit 1; }
grep -q "^\[se] btn middle x=810 y=420 pane=timeline nopan" "$WORK/benopan.out" || { echo "FAIL: BE timeline-nopan marker missing"; exit 1; }
grep -q "pan arm\|pan end" "$WORK/benopan.out" && { echo "FAIL: BE nopan run armed a pan"; exit 1; }
# CLAMP + PERSISTENCE: two gestures accumulate across the cap (598 -> 499).
grep -q "^\[se] pan end x=499 y=0" "$WORK/beclamp.out" || { echo "FAIL: BE clamp/persistence marker missing (x=499 expected)"; exit 1; }
# FULL-GESTURE FORM: one-line drag pans both axes.
grep -q "^\[se] pan arm x=700 y=100 pane=preview" "$WORK/befull.out" || { echo "FAIL: BE full-form pan-arm marker missing"; exit 1; }
grep -q "^\[se] pan end x=40 y=40" "$WORK/befull.out" || { echo "FAIL: BE full-form pan-end marker missing"; exit 1; }
# PLAY-LOCK: mid-play the drag arms/disarms under the exemption, zero refusals.
grep -q "^\[se] pan arm x=700 y=100 pane=preview" "$WORK/beplaylock.out" || { echo "FAIL: BE play-lock pan-arm marker missing (mid-play exempted?)"; exit 1; }
grep -q "^\[se] pan end x=40 y=0" "$WORK/beplaylock.out" || { echo "FAIL: BE play-lock pan-end marker missing"; exit 1; }
grep -q "refused op=btnmiddle\|refused op=panend" "$WORK/beplaylock.out" && { echo "FAIL: BE play-lock run refused a pan act"; exit 1; }
# --- DOC NEUTRALITY (the pan is a view op) ---
cmp "$WORK/runBeBase/BE_BASE" "$WORK/runBePan/BE_PAN" || { echo "FAIL: BE pan mutated the doc"; exit 1; }
cmp "$WORK/runBeBase/BE_BASE" "$WORK/runBeTap/BE_TAP" || { echo "FAIL: BE tap mutated the doc"; exit 1; }
cmp "$WORK/runBeBase/BE_BASE" "$WORK/runBeNopan/BE_NOPAN" || { echo "FAIL: BE nopan mutated the doc"; exit 1; }
cmp "$WORK/runBeBase/BE_BASE" "$WORK/runBeClamp/BE_CLAMP" || { echo "FAIL: BE clamp mutated the doc"; exit 1; }
cmp "$WORK/runBeBase/BE_BASE" "$WORK/runBeFull/BE_FULL" || { echo "FAIL: BE full-form mutated the doc"; exit 1; }
# --- PIXEL PROBES ---
cat > "$WORK/be_px.py" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    return tuple(data[b + x*3 : b + x*3 + 3])
BG = (18, 13, 12)   # the preview sub-buffer's clear color (BGR file order)
base = read_bmp(work + "/runBeBase/scene_editor.bmp")
pan = read_bmp(work + "/runBePan/scene_editor.bmp")
tap = read_bmp(work + "/runBeTap/scene_editor.bmp")
nopan = read_bmp(work + "/runBeNopan/scene_editor.bmp")
# LIVENESS: the preview band moved (the pan really rasterized).
PREV = (28, 316, 648, 952)
y0, y1, x0, x1 = PREV
ndiff = sum(1 for y in range(y0, y1) for x in range(x0, x1) if px(base, x, y) != px(pan, x, y))
assert ndiff > 1000, "BE: preview band barely moved (%d px - pan inert?)" % ndiff
# TARGET-PLANE CONTINUITY (position-pinned - the R140/R142-R147 lesson):
# the z=0 content shifts EXACTLY (+40,0). The pinned interior pixels (MEASURED
# on this deterministic fixture: 3x3-interior mesh pixels whose +40 relation
# holds) must satisfy panned(x+40,y)==base(x,y) individually.
PINS = [(738, 170), (750, 170), (800, 170), (850, 170)]
for (x, y) in PINS:
    assert px(pan, x + 40, y) == px(base, x, y), \
        "BE: pinned continuity pixel (%d,%d) broke the +40 shift" % (x, y)
    assert px(base, x, y) != BG, "BE: pinned pixel (%d,%d) is background (stale pin?)" % (x, y)
# BULK continuity: the interior +40-exact match count stays in its measured
# band (4123 measured; the band guards against a uniform-shift regression
# without pinning the fragile exact count).
bulk = 0
for y in range(30, 314):
    for x in range(650, 910):
        if not all(px(base, x+dx, y+dy) != BG for dx in (-1, 0, 1) for dy in (-1, 0, 1)):
            continue
        if px(pan, x + 40, y) == px(base, x, y):
            bulk += 1
assert 3500 <= bulk <= 4700, "BE: bulk +40 match count out of band (%d)" % bulk
# DIRECTION (parallax-averaged): the mesh centroid moves RIGHT (every depth
# shifts right under a +x pan; the magnitude exceeds 40 because nearer content
# parallaxes further - the documented 3D behavior, not a defect).
def centroid(t):
    xs = [x for y in range(28, 316) for x in range(644, 952) if px(t, x, y) != BG]
    return sum(xs) / len(xs)
ca = centroid(base)
cb = centroid(pan)
assert 55.0 <= cb - ca <= 85.0, "BE: centroid shift %.1f out of the parallax band" % (cb - ca)
# SIBLING ISOLATION: tree/props columns + the timeline band byte-identical.
iso = sum(1 for y in range(24, 588) for x in range(0, 640) if px(base, x, y) != px(pan, x, y))
assert iso == 0, "BE: pan leaked outside the preview (%d px in the left columns)" % iso
iso2 = sum(1 for y in range(340, 576) for x in range(640, 956) if px(base, x, y) != px(pan, x, y))
assert iso2 == 0, "BE: pan leaked into the timeline (%d px)" % iso2
# TAP INERT + NOPAN NEUTRAL: both runs' CONTENT band (y < 588 - the status
# band's plabel is path-dependent per the BB note) equals the baseline.
for yy in range(0, 588):
    for xx in range(0, 960):
        assert px(tap, xx, yy) == px(base, xx, yy), \
            "BE: zero-move tap changed the content frame at (%d,%d)" % (xx, yy)
        assert px(nopan, xx, yy) == px(base, xx, yy), \
            "BE: nopan presses changed the content frame at (%d,%d)" % (xx, yy)
print("be px ok (preview shifted %d px; pinned +40 continuity holds; bulk=%d in band; centroid +%.1f right; siblings isolated; tap/nopan frames identical to baseline)" % (ndiff, bulk, cb - ca))
PYEOF
python3 "$WORK/be_px.py" "$WORK"
BEP_RC=$?
set -e
[ "$BEP_RC" = "0" ] || { echo "FAIL: scenario BE pixel probe"; exit 1; }
# DETERMINISM: the be_pan rerun byte-identical.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/be_pan.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBePan2" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bepan2.out" 2>&1
cmp "$WORK/runBePan/scene_editor.bmp" "$WORK/runBePan2/scene_editor.bmp" || { echo "FAIL: scenario BE BMP not deterministic across runs"; exit 1; }
echo "scenario BE green (middle-button pan: preview-camera pan with route-time arming + hover-stream live moves + Up-flag disarm, target-plane +40 continuity pinned + bulk band + centroid direction, clamp+cross-gesture persistence (x=499 marker), full-gesture two-axis form, tap inert, tree/timeline nopan recognition, mid-play exemption (zero refusals), doc-neutral on every run, siblings isolated, deterministic)"

# ---------------------------------------------------------------
# Scenario BF (Arc D deepening part 29): TREE-PANE SCROLL - the editor gap
# list's post-R148 item ("TREE-PANE SCROLL - assessed DISTINCT from pan ...
# its own arc"). THE MECHANISM VERDICT (investigated): WHEEL-ONLY. The R136
# timeline scroll + the props scroll are the template (scroll state + clamp +
# wheel handling through the EXISTING `scroll <x> <y> <dy16>` hook - no new
# injection grammar); the middle-button drag stays PREVIEW-only per R148 (a
# tree-scroll drag gesture would need new State fields + HoverAt machinery
# AND would flip the tree pane's "nopan" recognition marker - the wheel path
# is byte-neutral for every prior frame by construction). THE SCROLL STATE:
# tree_scroll (first visible tree row, u64) + tree_acc (fractional
# accumulator) on EditorUi - the ROW-INDEX unit mirroring tl_scroll/
# prop_scroll (the wheel delta in points converts to rows at SE_TREE_ROW_H;
# the clamped accumulator keeps the window non-sticky after a collapse
# shrinks the row list). THE CAP: se_tree_scroll_max counts WHOLE rows past
# the pane's painted band ([SE_TREE_ROWS_Y0, SE_LAYOUT_STATUS_Y)); the pane
# fits SE_TREE_ROWS_CAP = 45 whole rows exactly, so small trees (<= 45 rows)
# keep max = 0 and the offset stays 0 (the byte-neutrality contract -
# witnessed below against a small seed). THE WINDOW: the renderer paints
# absolute rows [soff, soff + CAP) at display pitch (the retired TreeView
# kernel's geometry replicated through the PUBLIC primitives - indent
# guides, expand markers, labels; uir_draw_tree has no window vocabulary and
# ui_render.blood is outside this arc's file set). HIT-TESTING rides the SAME
# offset through se_tree_row_at_scrolled (the R136/R148 ONE-source-of-truth
# invariant: paint and pick can never diverge under scroll) - the click
# router's mapper is the scroll-aware core form (at scroll = 0 it reproduces
# se_tree_row_at EXACTLY). PLAY-LOCK: SCROLL_TREE joins the CLICK/SCROLL
# exemption (pure view state - mutates NOTHING; mid-play scrolling is allowed
# like the R147 menu-open + R148 pan). DOC NEUTRALITY: scroll is a view op -
# every run saves byte-identically to the no-scroll baseline. Auto-scroll-to-
# reveal (arrow nav walking the selection off-window) stays DEFERRED (the
# gap list's related item).
# SEED: 60 flat roots (capacity 45 -> max_scroll 15; pre-part-29 the last 15
# nodes painted BELOW the status line - unreachable, measured: 58 ink px in
# the tree column under y=584). The small seed (5 roots) witnesses the
# byte-neutrality.
# WITNESSES:
#   - LIVENESS + CONTINUITY (bf_scroll): one wheel-down (dy16=192 -> exactly
#     one row at the 12px pitch) prints "scroll tree=1 max=15" and node N30's
#     glyph band shifts UP EXACTLY 12px - the position-pinned byte-band
#     equality probe (the R140/R142-R148 lesson: counts can be identical when
#     rows shift; the band bytes cannot lie).
#   - CLAMP BOTH ENDS (bf_clamp): 20 wheel-downs hold tree=15 max=15 (the
#     cap witness - a broken cap would print a larger max or an overshooting
#     offset); 20 wheel-ups restore tree=0 max=15 (the floor witness).
#   - PICK UNDER SCROLL (bf_pick): after one row of scroll, clicking DISPLAY
#     row 5 (y=110) selects ABSOLUTE row 6 (node 6) - "click tree sel=6
#     row=6" (the unscrolled mapper would print sel=5 row=5 - the teeth
#     mutation fires THIS marker).
#   - SMALL-TREE BYTE-NEUTRALITY (bf_small_ctrl vs bf_small_scroll): the
#     content band (y < 588 - the status band's plabel is path-dependent per
#     the BB note) is BYTE-IDENTICAL with and without wheel events on a
#     5-node tree (max=0 markers; the offset never engages).
#   - PLAY-LOCK (bf_playlock): a mid-play wheel-down scrolls under the
#     exemption (zero "refused op=scrolltree" markers - the J/BE idiom).
#   - DOC NEUTRALITY: every run saves byte-identical to the no-scroll
#     baseline (the scroll is a view op - the witnessed claim).
#   - DETERMINISM: the bf_scroll rerun is byte-identical.
# TEETH (mutation targets, verified red-then-reverted): (1) force
#   eui.tree_scroll = 0 in the dispatch (disable the scroll application) ->
#   the continuity probe fires (node N30's band does NOT shift) AND the
#   tree=1 marker disappears; (2) make se_tree_row_at_scrolled ignore the
#   scroll (return the display index) -> bf_pick fires (sel=5 instead of
#   sel=6); (3) make se_tree_scroll_max return nrows (no cap) -> the clamp
#   witness fires (max=60, offset overshoots 15). Restore -> green.
# ---------------------------------------------------------------
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
def node(name, parent):
    return {"name": name, "parent": parent, "px": 0.0, "py": 0.0, "pz": 0.0, "qx": 0.0, "qy": 0.0, "qz": 0.0, "qw": 1.0, "has_body": False, "body_half": 0.5, "body_grav": 1.0, "body_trigger": False, "lc_flags": 0, "mesh": -1}
# Large: 60 flat roots (capacity 45 -> max_scroll 15). Small: 5 roots.
large = {"version": 3, "nodes": [node("N%02d" % i, "") for i in range(60)], "statics": [], "boxes": [], "name": "", "notes": "", "props": [], "anims": []}
with open(work + "/seed_bf.json", "w") as f:
    json.dump(large, f, separators=(",", ":"))
small = {"version": 3, "nodes": [node("N%02d" % i, "") for i in range(5)], "statics": [], "boxes": [], "name": "", "notes": "", "props": [], "anims": []}
with open(work + "/seed_bfs.json", "w") as f:
    json.dump(small, f, separators=(",", ":"))
print("seed_bf.json (60 roots) + seed_bfs.json (5 roots) written")
PYEOF
{ echo "save $WORK/runBfBase/BF_BASE"; } > "$WORK/bf_base.script"
{ echo "scroll 100 300 192"; echo "save $WORK/runBfScroll/BF_SCROLL"; } > "$WORK/bf_scroll.script"
{ echo "scroll 100 300 192"; echo "scroll 100 300 192"; echo "scroll 100 300 192"; echo "scroll 100 300 192"; echo "scroll 100 300 192"; echo "scroll 100 300 192"; echo "scroll 100 300 192"; echo "scroll 100 300 192"; echo "scroll 100 300 192"; echo "scroll 100 300 192"; echo "scroll 100 300 192"; echo "scroll 100 300 192"; echo "scroll 100 300 192"; echo "scroll 100 300 192"; echo "scroll 100 300 192"; echo "scroll 100 300 192"; echo "scroll 100 300 -192"; echo "scroll 100 300 -192"; echo "scroll 100 300 -192"; echo "scroll 100 300 -192"; echo "scroll 100 300 -192"; echo "scroll 100 300 -192"; echo "scroll 100 300 -192"; echo "scroll 100 300 -192"; echo "scroll 100 300 -192"; echo "scroll 100 300 -192"; echo "scroll 100 300 -192"; echo "scroll 100 300 -192"; echo "scroll 100 300 -192"; echo "scroll 100 300 -192"; echo "scroll 100 300 -192"; echo "scroll 100 300 -192"; echo "scroll 100 300 -192"; echo "scroll 100 300 -192"; echo "save $WORK/runBfClamp/BF_CLAMP"; } > "$WORK/bf_clamp.script"
{ echo "scroll 100 300 192"; echo "pointer 100 110"; echo "save $WORK/runBfPick/BF_PICK"; } > "$WORK/bf_pick.script"
{ echo "play"; echo "scroll 100 300 192"; echo "stop"; } > "$WORK/bf_playlock.script"
{ echo "save $WORK/runBfSmallCtrl/BF_SCTRL"; } > "$WORK/bf_small_ctrl.script"
{ echo "scroll 100 300 192"; echo "scroll 100 300 192"; echo "save $WORK/runBfSmallScroll/BF_SSCROLL"; } > "$WORK/bf_small_scroll.script"
mkdir -p "$WORK/runBfBase" "$WORK/runBfScroll" "$WORK/runBfClamp" "$WORK/runBfPick" "$WORK/runBfPlaylock" "$WORK/runBfSmallCtrl" "$WORK/runBfSmallScroll" "$WORK/runBfScroll2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bf_base.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBfBase" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bf.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bfbase.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bf_scroll.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBfScroll" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bf.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bfscroll.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bf_clamp.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBfClamp" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bf.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bfclamp.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bf_pick.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBfPick" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bf.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bfpick.out" 2>&1
# The play-lock run is NON-STRICT (the J/BE idiom): mid-play exemptions are the
# witnesses; strict mode would fail any unexpected refusal by design.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bf_playlock.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBfPlaylock" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bf.json" "$APP" > "$WORK/bfplaylock.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bf_small_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBfSmallCtrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bfs.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bfsmallctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bf_small_scroll.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBfSmallScroll" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bfs.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bfsmallscroll.out" 2>&1
for f in bfbase bfscroll bfclamp bfpick bfsmallctrl bfsmallscroll; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario BF $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
grep -q "^\[se] checks green" "$WORK/bfplaylock.out" || { echo "FAIL: scenario BF playlock not green"; tail -5 "$WORK/bfplaylock.out"; exit 1; }
# --- MARKER WITNESSES ---
# LIVENESS: one wheel-down scrolls exactly one row (dy16=192 -> 12 points ->
# one row at the 12px pitch) with the cap printed.
grep -q "^\[se] scroll tree=1 max=15" "$WORK/bfscroll.out" || { echo "FAIL: BF scroll marker missing"; exit 1; }
# CLAMP BOTH ENDS: 16 wheel-downs hold the cap; 16 wheel-ups restore the floor.
grep -q "^\[se] scroll tree=15 max=15" "$WORK/bfclamp.out" || { echo "FAIL: BF cap marker missing"; exit 1; }
grep -q "^\[se] scroll tree=0 max=15" "$WORK/bfclamp.out" || { echo "FAIL: BF floor marker missing"; exit 1; }
# PICK UNDER SCROLL: display row 5 + scroll 1 = absolute row 6 (node 6).
grep -q "^\[se] click tree sel=6 row=6" "$WORK/bfpick.out" || { echo "FAIL: BF pick-under-scroll marker missing"; exit 1; }
# SMALL-TREE NEUTRALITY: the wheel events engage NOTHING (max=0, offset 0).
grep -q "^\[se] scroll tree=0 max=0" "$WORK/bfsmallscroll.out" || { echo "FAIL: BF small-tree max=0 marker missing"; exit 1; }
# PLAY-LOCK: mid-play the wheel scrolls under the exemption, zero refusals.
grep -q "^\[se] scroll tree=" "$WORK/bfplaylock.out" || { echo "FAIL: BF play-lock scroll marker missing (mid-play exempted?)"; exit 1; }
grep -q "refused op=scrolltree" "$WORK/bfplaylock.out" && { echo "FAIL: BF play-lock run refused a scroll act"; exit 1; }
# --- DOC NEUTRALITY (the scroll is a view op) ---
cmp "$WORK/runBfBase/BF_BASE" "$WORK/runBfScroll/BF_SCROLL" || { echo "FAIL: BF scroll mutated the doc"; exit 1; }
cmp "$WORK/runBfBase/BF_BASE" "$WORK/runBfClamp/BF_CLAMP" || { echo "FAIL: BF clamp run mutated the doc"; exit 1; }
cmp "$WORK/runBfBase/BF_BASE" "$WORK/runBfPick/BF_PICK" || { echo "FAIL: BF pick run mutated the doc"; exit 1; }
cmp "$WORK/runBfSmallCtrl/BF_SCTRL" "$WORK/runBfSmallScroll/BF_SSCROLL" || { echo "FAIL: BF small-scroll mutated the doc"; exit 1; }
# --- PIXEL PROBES ---
cat > "$WORK/bf_px.py" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    return tuple(data[b + x*3 : b + x*3 + 3])
ctrl = read_bmp(work + "/runBfBase/scene_editor.bmp")
scroll = read_bmp(work + "/runBfScroll/scene_editor.bmp")
small_ctrl = read_bmp(work + "/runBfSmallCtrl/scene_editor.bmp")
small_scroll = read_bmp(work + "/runBfSmallScroll/scene_editor.bmp")
# LIVENESS: the tree column moved (the scroll really repainted).
ndiff = sum(1 for y in range(44, 584) for x in range(4, 280) if px(ctrl, x, y) != px(scroll, x, y))
assert ndiff > 50, "BF: tree column barely moved (%d px - scroll inert?)" % ndiff
# CONTINUITY (position-pinned - the R140/R142-R148 lesson): node N30's label
# band (ctrl: y 406..414 - row 30 at 44 + 30*12, glyphs at +2) shifts UP
# EXACTLY one row (12px) under scroll=1: the scrolled frame's y 394..402 band
# equals the ctrl frame's y 406..414 band BYTE-FOR-BYTE (the background is
# the uniform panel fill + the glyphs are the only content; the hover tint
# from the hook's position ping lands at display row 21 - y 296..308 - clear
# of both bands).
ok = True
ink = 0
for y in range(406, 414):
    for x in range(14, 44):
        if px(ctrl, x, y) != px(scroll, x, y - 12):
            ok = False
        if all(c > 200 for c in px(ctrl, x, y)):
            ink += 1
assert ink > 5, "BF: node N30's ctrl band carries no glyphs (stale pin? ink=%d)" % ink
assert ok, "BF: node N30's band did not shift up exactly 12px (continuity broken)"
# SMALL-TREE BYTE-NEUTRALITY: the content band (y < 588 - the status band's
# plabel is path-dependent per the BB note) is IDENTICAL with and without the
# wheel events on the 5-node tree (max=0: the offset never engages).
for yy in range(0, 588):
    for xx in range(0, 960):
        assert px(small_ctrl, xx, yy) == px(small_scroll, xx, yy), \
            "BF: small-tree wheel changed the content frame at (%d,%d)" % (xx, yy)
print("bf px ok (tree column shifted %d px; node N30 band shifted up exactly 12px (ink=%d pinned); small-tree frames identical to control)" % (ndiff, ink))
PYEOF
python3 "$WORK/bf_px.py" "$WORK"
BFP_RC=$?
set -e
[ "$BFP_RC" = "0" ] || { echo "FAIL: scenario BF pixel probe"; exit 1; }
# DETERMINISM: the bf_scroll rerun byte-identical.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bf_scroll.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBfScroll2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bf.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bfscroll2.out" 2>&1
cmp "$WORK/runBfScroll/scene_editor.bmp" "$WORK/runBfScroll2/scene_editor.bmp" || { echo "FAIL: scenario BF BMP not deterministic across runs"; exit 1; }
echo "scenario BF green (tree-pane wheel scroll: one-row continuity pinned byte-exact (+12px band shift), clamp both ends (tree=15/floor=0 markers), pick-under-scroll resolves the absolute row (sel=6 row=6), small-tree byte-neutral (max=0, identical frames), mid-play exemption (zero refusals), doc-neutral on every run, deterministic)"

# ---------------------------------------------------------------
# Scenario BG (Arc D deepening part 30): TREE-PANE SCROLLBAR AFFORDANCE -
# the editor gap list's post-R149 item ("tree-pane scrollbar/thumb
# affordance (wheel-only; no visible position indicator)"). THE DESIGN
# (documented decisions): (a) OVERFLOW-GATED, not always-visible - the track
# + thumb paint ONLY when the tree overflows the painted band (visible rows >
# SE_TREE_ROWS_CAP = 45, equivalently se_tree_scroll_max > 0): an always-on
# track would repaint EVERY small-tree frame (the additive-witness contract
# forbids it; Godot's own docks show the bar when needed). (b) PASSIVE
# indicator - the wheel stays the ONLY scroll input: a left-button thumb drag
# would collide with the click router's tree-row select AND need the
# visible-row count mirrored into the Copy State (the se_ptr_reply gate could
# not carve the thumb band cheaply); the middle button stays preview-only per
# R148. (c) Geometry: 6px-wide track at the pane's RIGHT edge minus the 2px
# margin every tree band uses (x = tree_x + tree_w - 8 = 272 at the default
# layout), spanning [SE_TREE_ROWS_Y0, SE_LAYOUT_STATUS_Y) = 540px = CAP *
# ROW_H exactly; thumb height proportional to visible/capacity (floor
# division, 1px fail-safe floor), thumb position proportional to
# scroll/max_scroll (floor division; scroll = 0 pins the thumb to the band
# top, scroll = smax pins its bottom flush with the status line). The core's
# se_tree_sb_x / se_tree_thumb_h / se_tree_thumb_y getters carry the math
# (oracle-pinned element-wise; the R138 lesson: integer floor math, never a
# float round trip). The bar paints LAST inside the pane (countable on top,
# covering the hover tint's right margin) and changes NO row mapping - paint
# and pick ride the SAME se_tree_row_at_scrolled offset (the R148/R149
# picker-threading invariant holds by construction). PLAY-LOCK: pure view
# (renders from existing state). DOC NEUTRALITY: every run saves
# byte-identically.
# SEED: 60 flat roots (capacity 45 -> max_scroll 15; thumb_h = 540*45/60 =
# 405 at every scroll). Small seed (5 roots) witnesses the overflow gate.
# WITNESSES:
#   - TOP POSITION (bg_base): at scroll = 0 the thumb occupies y 44..448
#     (405px) and the track the rest (135px) - position-pinned column probes
#     + exact pixel counts (the continuity witness's geometric half).
#   - CONTINUITY (bg_scroll): one 5-row scroll (dy16=960) moves the thumb top
#     from y=44 to y=89 EXACTLY (44 + 135*5/15) - the pinned pixel above the
#     new top is TRACK, the one at the new top is THUMB, and the old top
#     (y=44) is now TRACK (the thumb left it).
#   - BOTTOM FLUSH (bg_cap): a single 15-row event (dy16=2880) pins the thumb
#     bottom flush with the status line (y 179..583; px(275,583) = THUMB,
#     px(275,178) = TRACK).
#   - OVERFLOW GATE (bg_small_ctrl vs bg_small_scroll): the 5-node tree paints
#     NO bar - the whole sb band (x 272..277, y 44..583) is PANEL fill in
#     BOTH runs, and zero THUMB/TRACK pixels exist anywhere in the content
#     band (the wheel events engage nothing: max = 0).
#   - DOC NEUTRALITY + DETERMINISM: every run saves byte-identically; the
#     bg_scroll rerun is byte-identical.
# TEETH (mutation targets, verified red-then-reverted): (1) disable the
#   scrollbar render gate in se_r_tree -> the bg_base/bg_scroll/bg_cap probes
#   fire (no THUMB/TRACK pixels); (2) make se_tree_thumb_y ignore the scroll
#   (return the band top) -> the continuity probe fires (the thumb never
#   moves); (3) make se_tree_thumb_h return the full track height -> the
#   bottom-flush + count probes fire (no track visible). Restore -> green.
# ---------------------------------------------------------------
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
def node(name, parent):
    return {"name": name, "parent": parent, "px": 0.0, "py": 0.0, "pz": 0.0, "qx": 0.0, "qy": 0.0, "qz": 0.0, "qw": 1.0, "has_body": False, "body_half": 0.5, "body_grav": 1.0, "body_trigger": False, "lc_flags": 0, "mesh": -1}
large = {"version": 3, "nodes": [node("N%02d" % i, "") for i in range(60)], "statics": [], "boxes": [], "name": "", "notes": "", "props": [], "anims": []}
with open(work + "/seed_bg.json", "w") as f:
    json.dump(large, f, separators=(",", ":"))
small = {"version": 3, "nodes": [node("N%02d" % i, "") for i in range(5)], "statics": [], "boxes": [], "name": "", "notes": "", "props": [], "anims": []}
with open(work + "/seed_bgs30.json", "w") as f:
    json.dump(small, f, separators=(",", ":"))
print("seed_bg.json (60 roots) + seed_bgs30.json (5 roots) written")
PYEOF
{ echo "save $WORK/runBgBase/BG_BASE"; } > "$WORK/bg_base.script"
{ echo "scroll 100 300 960"; echo "save $WORK/runBgScroll/BG_SCROLL"; } > "$WORK/bg_scroll.script"
{ echo "scroll 100 300 2880"; echo "save $WORK/runBgCap/BG_CAP"; } > "$WORK/bg_cap.script"
{ echo "save $WORK/runBgSmallCtrl/BG_SCTRL"; } > "$WORK/bg_small_ctrl.script"
{ echo "scroll 100 300 192"; echo "scroll 100 300 192"; echo "save $WORK/runBgSmallScroll/BG_SSCROLL"; } > "$WORK/bg_small_scroll.script"
mkdir -p "$WORK/runBgBase" "$WORK/runBgScroll" "$WORK/runBgCap" "$WORK/runBgSmallCtrl" "$WORK/runBgSmallScroll" "$WORK/runBgScroll2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bg_base.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBgBase" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bg.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bgbasE.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bg_scroll.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBgScroll" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bg.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bgscroll.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bg_cap.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBgCap" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bg.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bgcap.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bg_small_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBgSmallCtrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bgs30.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bgsmallctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bg_small_scroll.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBgSmallScroll" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bgs30.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bgsmallscroll.out" 2>&1
for f in bgbasE bgscroll bgcap bgsmallctrl bgsmallscroll; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario BG $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# --- MARKER WITNESSES ---
grep -q "^\[se] scroll tree=5 max=15" "$WORK/bgscroll.out" || { echo "FAIL: BG scroll marker missing"; exit 1; }
grep -q "^\[se] scroll tree=15 max=15" "$WORK/bgcap.out" || { echo "FAIL: BG cap marker missing"; exit 1; }
# --- DOC NEUTRALITY (the bar is a view op) ---
cmp "$WORK/runBgBase/BG_BASE" "$WORK/runBgScroll/BG_SCROLL" || { echo "FAIL: BG scroll mutated the doc"; exit 1; }
cmp "$WORK/runBgBase/BG_BASE" "$WORK/runBgCap/BG_CAP" || { echo "FAIL: BG cap run mutated the doc"; exit 1; }
cmp "$WORK/runBgSmallCtrl/BG_SCTRL" "$WORK/runBgSmallScroll/BG_SSCROLL" || { echo "FAIL: BG small-scroll mutated the doc"; exit 1; }
# --- PIXEL PROBES ---
cat > "$WORK/bg_px.py" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    i = b + x * 3
    return (data[i + 2], data[i + 1], data[i])
THUMB = (95, 105, 125)
TRACK = (16, 17, 22)
PANEL = (30, 33, 42)
base = read_bmp(work + "/runBgBase/scene_editor.bmp")
scroll = read_bmp(work + "/runBgScroll/scene_editor.bmp")
cap = read_bmp(work + "/runBgCap/scene_editor.bmp")
sctrl = read_bmp(work + "/runBgSmallCtrl/scene_editor.bmp")
sscroll = read_bmp(work + "/runBgSmallScroll/scene_editor.bmp")
# TOP POSITION (scroll = 0): thumb y 44..448 (405px), track y 449..583 (135px).
assert px(base, 275, 44) == THUMB, "BG: thumb missing at the band top (scroll=0)"
assert px(base, 275, 449) == TRACK, "BG: track missing below the thumb (scroll=0)"
assert px(base, 275, 583) == TRACK, "BG: track missing at the band bottom (scroll=0)"
nthb = sum(1 for y in range(44, 584) if px(base, 275, y) == THUMB)
ntrk = sum(1 for y in range(44, 584) if px(base, 275, y) == TRACK)
assert nthb == 405, "BG: thumb height wrong at scroll=0 (%d != 405)" % nthb
assert ntrk == 135, "BG: track height wrong at scroll=0 (%d != 135)" % ntrk
# CONTINUITY (scroll = 5): the thumb top moves 44 -> 89 EXACTLY (44 + 135*5/15).
assert px(scroll, 275, 89) == THUMB, "BG: thumb did not land at y=89 (scroll=5)"
assert px(scroll, 275, 88) == TRACK, "BG: track missing above the moved thumb"
assert px(scroll, 275, 44) == TRACK, "BG: the old thumb top did not become track"
# BOTTOM FLUSH (scroll = 15): thumb y 179..583, bottom flush with the status line.
assert px(cap, 275, 179) == THUMB, "BG: thumb did not land at y=179 (scroll=15)"
assert px(cap, 275, 178) == TRACK, "BG: track missing above the bottom-flush thumb"
assert px(cap, 275, 583) == THUMB, "BG: thumb not flush with the status line"
# OVERFLOW GATE: the 5-node tree paints NO bar in either run - the whole sb
# band is PANEL fill, and zero THUMB/TRACK pixels exist in the content band
# (the wheel events engage nothing: max = 0, the offset never leaves 0).
for tag, t in (("ctrl", sctrl), ("scroll", sscroll)):
    for yy in range(44, 584):
        for xx in range(272, 278):
            assert px(t, xx, yy) == PANEL, "BG: small-tree %s painted the sb band at (%d,%d)" % (tag, xx, yy)
    for yy in range(0, 588):
        for xx in range(0, 960):
            p = px(t, xx, yy)
            assert p != THUMB and p != TRACK, "BG: small-tree %s painted bar colors at (%d,%d)" % (tag, xx, yy)
print("bg px ok (thumb 405px top-pinned at scroll=0, moved to y=89 at scroll=5, bottom-flush at y=583 at scroll=15; small-tree bar-free in both runs)")
PYEOF
python3 "$WORK/bg_px.py" "$WORK"
BGP_RC=$?
set -e
[ "$BGP_RC" = "0" ] || { echo "FAIL: scenario BG pixel probe"; exit 1; }
# DETERMINISM: the bg_scroll rerun byte-identical.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bg_scroll.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBgScroll2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bg.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bgscroll2.out" 2>&1
cmp "$WORK/runBgScroll/scene_editor.bmp" "$WORK/runBgScroll2/scene_editor.bmp" || { echo "FAIL: scenario BG BMP not deterministic across runs"; exit 1; }
echo "scenario BG green (tree-pane scrollbar affordance: overflow-gated track+thumb, thumb 405px top-pinned at scroll=0, continuity to y=89 at scroll=5, bottom-flush at scroll=15, small-tree bar-free, doc-neutral, deterministic)"

# ---------------------------------------------------------------
# Scenario BH (Arc D deepening part 30): AUTO-SCROLL-TO-REVEAL - the gap
# list's companion item ("auto-scroll-to-reveal (arrow nav / pick off-
# window)"). THE MECHANISM: ui_reveal_sel runs after every successful
# selection change - arrow nav (vertical + child/parent jumps) and
# SE_OP_SELECT (the CONVERGENCE POINT of tree clicks, preview raycast picks
# and the `select` grammar) - and adjusts tree_scroll MINIMALLY so the
# selected row is visible (the core's se_tree_reveal_of: rows above the
# window scroll up to it; rows below scroll down minimally to the bottom
# slot CAP-1; visible rows keep the offset; clamp [0, smax]). The wheel
# accumulator MIRRORS the revealed offset (no snap-back on the next wheel
# event). The marker prints ONLY on actual movement - small trees (max = 0)
# never move -> zero extra markers -> every prior scenario's output stays
# byte-identical (the neutrality contract). ARROW NAV EXISTS (stage 3: the
# Up/Down bindings queue SE_OP_NAV_UP/DOWN over the visible rows) - the gap
# note's "arrow nav can walk the selection off-window" is now witnessed
# END-TO-END: 51 navdowns walk the selection from row 0 to row 50 with the
# window tracking it (six reveal markers tree=1..6). PLAY-LOCK: reveal rides
# the select/nav ops' EXISTING exemption structurally (view-only families;
# mid-play select stays live and reveals). DOC NEUTRALITY: select + reveal
# mutate NOTHING document-side.
# SEED: 60 flat roots (capacity 45 -> max_scroll 15).
# WITNESSES:
#   - DOWNWARD REVEAL (bh_sel): `select 50` from scroll = 0 prints "reveal
#     tree=6" (50 - 44, the minimal down-scroll landing the row at the
#     bottom slot) and the selection accent (ACC) appears at the bottom
#     display row (y 572..583) - position-pinned px(200,572) = ACC,
#     px(200,571) != ACC, and the no-selection control paints ZERO accent
#     pixels in the tree band.
#   - UPWARD REVEAL (bh_up): scroll to 5, then `select 2` prints "reveal
#     tree=2" (the row above the window scrolls UP minimally) and the accent
#     lands at the TOP display row (y 44..55; px(200,44) = ACC).
#   - NAV WALK (bh_nav): 51 navdowns print exactly SIX reveal markers
#     (tree=1..6 - the window tracks the walking selection one row at a
#     time) and the FINAL frame's content band (y < 588) is BYTE-IDENTICAL
#     to bh_sel's (the two paths converge on the same view state: sel =
#     row 50, scroll = 6).
#   - SMALL-TREE SILENCE (bh_small): selecting the last row of a 5-node
#     tree prints ZERO reveal markers (max = 0: the offset never moves).
#   - PLAY-LOCK (bh_playlock): mid-play `select 50` reveals under the
#     existing exemption (the reveal marker appears; zero "refused
#     op=select" markers).
#   - DOC NEUTRALITY: every run saves byte-identically to the no-selection
#     baseline. DETERMINISM: the bh_sel rerun is byte-identical.
# TEETH (mutation targets, verified red-then-reverted): (1) disable the
#   SE_OP_SELECT fall-through reveal gate in se_run_cmd -> bh_sel fires (no
#   "reveal tree=6" marker; the bottom-band accent probe fails - the
#   selection stays off-window and paints NOTHING); (2) make se_tree_reveal
#   return the input for the below-window branch -> bh_sel/bh_nav fire (the
#   markers vanish; the accent never appears); (3) make ui_reveal_sel skip
#   the accumulator mirror -> the post-reveal wheel snap-back returns (the
#   BF-style continuity witness would catch it). Restore -> green.
# ---------------------------------------------------------------
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
def node(name, parent):
    return {"name": name, "parent": parent, "px": 0.0, "py": 0.0, "pz": 0.0, "qx": 0.0, "qy": 0.0, "qz": 0.0, "qw": 1.0, "has_body": False, "body_half": 0.5, "body_grav": 1.0, "body_trigger": False, "lc_flags": 0, "mesh": -1}
large = {"version": 3, "nodes": [node("N%02d" % i, "") for i in range(60)], "statics": [], "boxes": [], "name": "", "notes": "", "props": [], "anims": []}
with open(work + "/seed_bh.json", "w") as f:
    json.dump(large, f, separators=(",", ":"))
small = {"version": 3, "nodes": [node("N%02d" % i, "") for i in range(5)], "statics": [], "boxes": [], "name": "", "notes": "", "props": [], "anims": []}
with open(work + "/seed_bhs30.json", "w") as f:
    json.dump(small, f, separators=(",", ":"))
print("seed_bh.json (60 roots) + seed_bhs30.json (5 roots) written")
PYEOF
{ echo "save $WORK/runBhBase/BH_BASE"; } > "$WORK/bh_base.script"
{ echo "select 50"; echo "save $WORK/runBhSel/BH_SEL"; } > "$WORK/bh_sel.script"
{ echo "scroll 100 300 960"; echo "select 2"; echo "save $WORK/runBhUp/BH_UP"; } > "$WORK/bh_up.script"
{ for i in $(seq 1 51); do echo "navdown"; done; echo "save $WORK/runBhNav/BH_NAV"; } > "$WORK/bh_nav.script"
{ echo "play"; echo "select 50"; echo "stop"; } > "$WORK/bh_playlock.script"
{ echo "save $WORK/runBhSmallBase/BH_SBASE"; } > "$WORK/bh_small_base.script"
{ echo "select 4"; echo "save $WORK/runBhSmall/BH_SMALL"; } > "$WORK/bh_small.script"
mkdir -p "$WORK/runBhBase" "$WORK/runBhSel" "$WORK/runBhUp" "$WORK/runBhNav" "$WORK/runBhPlaylock" "$WORK/runBhSmallBase" "$WORK/runBhSmall" "$WORK/runBhSel2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bh_base.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBhBase" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bh.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bhbase.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bh_sel.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBhSel" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bh.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bhsel.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bh_up.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBhUp" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bh.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bhup.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bh_nav.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBhNav" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bh.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bhnav.out" 2>&1
# The play-lock run is NON-STRICT (the J/BE/BF idiom): mid-play exemptions are
# the witnesses; strict mode would fail any unexpected refusal by design.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bh_playlock.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBhPlaylock" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bh.json" "$APP" > "$WORK/bhplaylock.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bh_small_base.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBhSmallBase" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bhs30.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bhsmallbase.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bh_small.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBhSmall" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bhs30.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bhsmall.out" 2>&1
for f in bhbase bhsel bhup bhnav bhsmallbase bhsmall; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario BH $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
grep -q "^\[se] checks green" "$WORK/bhplaylock.out" || { echo "FAIL: scenario BH playlock not green"; tail -5 "$WORK/bhplaylock.out"; exit 1; }
# --- MARKER WITNESSES ---
# DOWNWARD REVEAL: the minimal down-scroll lands row 50 at the bottom slot.
grep -q "^\[se] reveal tree=6" "$WORK/bhsel.out" || { echo "FAIL: BH downward reveal marker missing"; exit 1; }
# UPWARD REVEAL: scroll to 5 first, then the row above the window scrolls up.
grep -q "^\[se] scroll tree=5 max=15" "$WORK/bhup.out" || { echo "FAIL: BH up-run scroll marker missing"; exit 1; }
grep -q "^\[se] reveal tree=2" "$WORK/bhup.out" || { echo "FAIL: BH upward reveal marker missing"; exit 1; }
# NAV WALK: exactly six reveal markers (tree=1..6) over 51 navdowns.
NRV=$(grep -c "^\[se] reveal tree=" "$WORK/bhnav.out")
[ "$NRV" = "6" ] || { echo "FAIL: BH nav walk expected 6 reveal markers, got $NRV"; exit 1; }
for k in 1 2 3 4 5 6; do
    grep -q "^\[se] reveal tree=$k$" "$WORK/bhnav.out" || { echo "FAIL: BH nav walk missing reveal tree=$k"; exit 1; }
done
# SMALL-TREE SILENCE: zero reveal markers on the 5-node tree.
grep -q "reveal tree=" "$WORK/bhsmall.out" && { echo "FAIL: BH small tree printed a reveal marker"; exit 1; }
# PLAY-LOCK: mid-play select reveals under the existing exemption.
grep -q "^\[se] reveal tree=6" "$WORK/bhplaylock.out" || { echo "FAIL: BH play-lock reveal marker missing"; exit 1; }
grep -q "refused op=select" "$WORK/bhplaylock.out" && { echo "FAIL: BH play-lock run refused a select"; exit 1; }
# --- DOC NEUTRALITY (select + reveal are view ops) ---
cmp "$WORK/runBhBase/BH_BASE" "$WORK/runBhSel/BH_SEL" || { echo "FAIL: BH select mutated the doc"; exit 1; }
cmp "$WORK/runBhBase/BH_BASE" "$WORK/runBhUp/BH_UP" || { echo "FAIL: BH up run mutated the doc"; exit 1; }
cmp "$WORK/runBhBase/BH_BASE" "$WORK/runBhNav/BH_NAV" || { echo "FAIL: BH nav run mutated the doc"; exit 1; }
# The small run compares against its OWN small-seed baseline (a different
# scene document - the 60-root baseline would differ by construction).
cmp "$WORK/runBhSmallBase/BH_SBASE" "$WORK/runBhSmall/BH_SMALL" || { echo "FAIL: BH small run mutated the doc"; exit 1; }
# --- PIXEL PROBES ---
cat > "$WORK/bh_px.py" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    i = b + x * 3
    return (data[i + 2], data[i + 1], data[i])
ACC = (60, 90, 160)
base = read_bmp(work + "/runBhBase/scene_editor.bmp")
sel = read_bmp(work + "/runBhSel/scene_editor.bmp")
up = read_bmp(work + "/runBhUp/scene_editor.bmp")
nav = read_bmp(work + "/runBhNav/scene_editor.bmp")
def acc_count(t, y0, y1):
    n = 0
    for yy in range(y0, y1):
        for xx in range(6, 272):
            if px(t, xx, yy) == ACC:
                n += 1
    return n
# CONTROL: the no-selection frame paints ZERO accent pixels in the tree band.
assert acc_count(base, 44, 584) == 0, "BH: control frame carries accent pixels"
# DOWNWARD REVEAL: row 50 visible at the BOTTOM display slot (y 572..583).
assert px(sel, 200, 572) == ACC, "BH: selection accent missing at the bottom slot (reveal inert?)"
assert px(sel, 200, 571) != ACC, "BH: accent leaked above the bottom slot"
nb = acc_count(sel, 572, 584)
assert nb > 2000, "BH: bottom-slot accent band too small (%d px)" % nb
# UPWARD REVEAL: row 2 visible at the TOP display slot (y 44..55).
assert px(up, 200, 44) == ACC, "BH: selection accent missing at the top slot (up-reveal inert?)"
assert px(up, 200, 56) != ACC, "BH: accent leaked below the top slot"
nt = acc_count(up, 44, 56)
assert nt > 2000, "BH: top-slot accent band too small (%d px)" % nt
# NAV WALK convergence: the 51-navdown final frame's CONTENT band (y < 588 -
# the status band carries the path-dependent plabel per the BB note) is
# BYTE-IDENTICAL to the direct-select frame (both paths converge on sel =
# row 50, scroll = 6).
for yy in range(0, 588):
    for xx in range(0, 960):
        assert px(nav, xx, yy) == px(sel, xx, yy), \
            "BH: nav-walk and direct-select frames diverge at (%d,%d)" % (xx, yy)
print("bh px ok (bottom-slot accent revealed by select 50 (+6), top-slot by the up-reveal (+2), nav walk converges byte-exact with the direct select, control clean)")
PYEOF
python3 "$WORK/bh_px.py" "$WORK"
BHP_RC=$?
set -e
[ "$BHP_RC" = "0" ] || { echo "FAIL: scenario BH pixel probe"; exit 1; }
# DETERMINISM: the bh_sel rerun byte-identical.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bh_sel.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBhSel2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bh.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bhsel2.out" 2>&1
cmp "$WORK/runBhSel/scene_editor.bmp" "$WORK/runBhSel2/scene_editor.bmp" || { echo "FAIL: scenario BH BMP not deterministic across runs"; exit 1; }
echo "scenario BH green (auto-scroll-to-reveal: select 50 reveals +6 minimal (bottom-slot accent pinned), up-reveal +2 (top-slot pinned), 51-navdown walk tracks with exactly 6 reveal markers and converges byte-exact with the direct select, small-tree silent, mid-play exemption, doc-neutral, deterministic)"

# ---------------------------------------------------------------
# Scenario BI (Arc D deepening part 31 - DOUBLE-CLICK ACTIONS): the
# editor discriminates double-clicks through pkg/ui's EXISTING multi-click
# counter and lands the Godot-class direct-manipulation gesture on the
# hierarchy pane. THE INVESTIGATION VERDICT: InputKind.Down { button, clicks }
# carries the running count of same-button presses on the same node within
# 400ms and 4pt (InputClickTracker.record); se_ptr_reply received the field
# all along and ignored it - the fix is EDITOR-SIDE ONLY (no pkg/ui change,
# exactly as the R146/R147 notes predicted). MECHANISM: se_ptr_reply carries
# the count through MenuClickAt's cl slot; on()'s PAIR GATE (State.dbl_pair)
# fires SE_APP_DBLCLICK only when the FIRST press of the pair also degraded
# to a pane click (a menu-path/title resolution consumes its press and ends
# the pair - pkg/ui counts pairs per node+position+button and knows nothing
# about menu state, so the gate is load-bearing for the AH ah_close2 shape).
# ACTION SET (feasibility verdict): tree-row double-click routes to SELECT
# (idempotent) + the EXISTING rename-field applier (SE_APP_EDIT_OPEN_RENAME -
# the F2 / ctx-menu item's opener; overlay opens on the node's row, doc
# untouched until a commit confirms, commit routes through the plain RENAME
# grammar with SNAP history). PART 38 RE-BASE (the deliberate kind): the
# timeline pane gained its double-click action in scenario CB (empty space
# inserts a key at the clicked time; an on-marker press snaps the cursor to
# the key's exact time), so this scenario's timeline leg moved OFF the live
# zone onto the DEAD band, where the pair now refuses reason=nozone through
# BOTH dispatches - the old "unbound" pin at (810,420) was the live-zone
# placeholder this arc replaced. Timeline-key VALUE editing and blend-window
# properties still have NO edit affordance -> the props/preview "unbound"
# markers remain + documented follow-ups (scenario CC pins the props side).
# SINGLE-CLICK PRESERVATION: cl == 1 takes the byte-identical SE_APP_CLICK
# path; the audit found ZERO same-target LEFT down-event pairs across A..BH
# except bb_playlock's right+middle (different buttons - pkg/ui's button
# keying separates them), so no prior scenario can accidentally double-fire.
# PLAY-LOCK: DBLCLICK sits under the blanket pseudo-range lock WITHOUT the
# CLICK router's exemption (the landed action is edit-family): mid-play it
# refuses reason=playing uniformly (the drag-act precedent); single-click
# select stays live mid-play unchanged. HEADLESS INJECTION NEEDS NO CHANGE:
# two `pointer X Y` lines at the same coordinates ride the REAL pkg/ui
# routing with synthetic wire times 2ns apart - the tracker counts the pair
# naturally (the spike witnessed clicks=2 end-to-end before staging).
# SEED: seed_ab.json (Root/A/B + walk clip; row 2 = node B, band y 68..79).
# WITNESSES:
#   - DOUBLE-CLICK OPENS THE OVERLAY (bi_dbl): two identical presses print
#     "click tree sel=2 row=2" THEN "dblclick tree sel=2 row=2" + "edit open
#     mode=rename node=2"; the rename overlay renders AT THE NODE'S ROW
#     (position-pinned continuity probes: row-center px(150,74) = the dark
#     field fill (40,52,84), the 1px accent borders pin at y=68/y=79, the
#     caret column px(17,75) = (250,250,250), dark-band count > 2000) - the
#     SAME position that paints the plain selection accent under a single
#     click (the single-vs-double contrast IS the continuity witness).
#   - SINGLE-CLICK PRESERVATION (bi_single): one press prints the click
#     marker ONLY (zero dblclick/edit-open markers); the row-center stays
#     the selection accent and the band carries ZERO dark-fill pixels.
#   - PAIR-GUARD (bi_pairguard): the AH ah_close2 shape (title press opens
#     the File dropdown, then TWO identical tree presses) prints exactly ONE
#     click-tree marker and ZERO dblclick/edit-open markers - the menu-
#     consumed first press ends the pair (the gate's whole point; AH's own
#     marker grep would NOT catch a gate regression - "dblclick tree sel=2"
#     substring-matches "click tree sel=2" - so THIS witness is load-bearing).
#   - CONFIRM ROUTES TO THE EXISTING APPLIER (bi_confirm): backspace + 'Z' +
#     Enter through the REAL key bindings print "edit commit mode=0 rc=0
#     text=Z"; the saved doc grows the rename element-wise (node 2 = "Z")
#     and undo restores the baseline save BYTE-EXACTLY (SNAP history).
#   - DEAD-BAND FAIL-CLOSED (bi_unbound, NON-STRICT per the part-38 re-base):
#     a timeline dead-band double-click refuses reason=nozone through BOTH
#     the click and the dblclick dispatch ("refused op=click/dblclick
#     x=810 y=360 pane=timeline reason=nozone"); the pre-part-38 leg pinned
#     the "unbound" marker at (810,420) - the live-zone placeholder CB owns.
#   - FAIL-CLOSED FORMS (bi_norow, NON-STRICT): a header-band double-click
#     refuses reason=norow through BOTH the click and the dblclick dispatch.
#   - PLAY-LOCK (bi_playlock, NON-STRICT): mid-play the first press still
#     selects (exemption intact) and the second refuses
#     "op=dblclick reason=playing" with ZERO edit-open markers.
#   - DOC NEUTRALITY: bi_dbl/bi_single/bi_pairguard/bi_unbound saves are
#     byte-identical to the no-click baseline (open is not a commit).
#   - DETERMINISM: the bi_dbl rerun is byte-identical (BMP).
# TEETH (mutation targets, verified red-then-reverted): (1) force cl=1 in
#   se_ptr_reply (disable discrimination) -> bi_dbl fires (no dblclick
#   marker; the dark-fill probes fail - single-click only); (2) drop the
#   EDIT_OPEN_RENAME recursion from the DBLCLICK tree branch -> bi_dbl/
#   bi_confirm fire (no "edit open mode=rename" marker; the commit chain
#   never reaches the buffer); (3) remove the pair gate (fire DBLCLICK on
#   cl>=2 alone) -> bi_pairguard fires (the menu-closing press + identical
#   pane press misfires as a double-click: a dblclick marker appears and the
#   overlay opens). Restore -> green.
# ---------------------------------------------------------------
{ echo "save $WORK/runBiBase/BI_BASE"; } > "$WORK/bi_base.script"
{ echo "pointer 100 70"; echo "pointer 100 70"; echo "save $WORK/runBiDbl/BI_DBL"; } > "$WORK/bi_dbl.script"
{ echo "pointer 100 70"; echo "save $WORK/runBiSingle/BI_SINGLE"; } > "$WORK/bi_single.script"
{ echo "select 0"; echo "pointer 10 10"; echo "pointer 100 70"; echo "pointer 100 70"; echo "save $WORK/runBiPairguard/BI_PAIR"; } > "$WORK/bi_pairguard.script"
{ echo "pointer 100 70"; echo "pointer 100 70"; echo "key 127"; echo "key 90"; echo "key 13"; echo "save $WORK/runBiConfirm/BI_CONFIRM"; echo "undo"; echo "save $WORK/runBiConfirm/BI_UNDO"; } > "$WORK/bi_confirm.script"
{ echo "select 0"; echo "pointer 810 360"; echo "pointer 810 360"; echo "save $WORK/runBiUnbound/BI_UNB"; } > "$WORK/bi_unbound.script"
{ echo "pointer 100 30"; echo "pointer 100 30"; } > "$WORK/bi_norow.script"
{ echo "play"; echo "pointer 100 70"; echo "pointer 100 70"; echo "stop"; } > "$WORK/bi_playlock.script"
mkdir -p "$WORK/runBiBase" "$WORK/runBiDbl" "$WORK/runBiSingle" "$WORK/runBiPairguard" "$WORK/runBiConfirm" "$WORK/runBiUnbound" "$WORK/runBiNorow" "$WORK/runBiPlaylock" "$WORK/runBiDbl2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bi_base.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBiBase" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bibase.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bi_dbl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBiDbl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bidbl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bi_single.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBiSingle" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bisingle.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bi_pairguard.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBiPairguard" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bipair.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bi_confirm.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBiConfirm" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/biconfirm.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bi_unbound.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBiUnbound" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/biunbound.out" 2>&1
# The unbound (part-38 re-base: dead-band nozone), norow and play-lock runs
# are NON-STRICT (the J/BB idiom): the refusal
# forms are the witnesses; strict mode would fail them by design.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bi_norow.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBiNorow" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/binorow.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bi_playlock.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBiPlaylock" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/biplaylock.out" 2>&1
for f in bibase bidbl bisingle bipair biconfirm biunbound; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario BI $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
grep -q "^\[se] checks green" "$WORK/binorow.out" || { echo "FAIL: scenario BI norow not green"; tail -5 "$WORK/binorow.out"; exit 1; }
grep -q "^\[se] checks green" "$WORK/biplaylock.out" || { echo "FAIL: scenario BI playlock not green"; tail -5 "$WORK/biplaylock.out"; exit 1; }
# --- MARKER WITNESSES ---
# DOUBLE-CLICK: the first press clicks, the second doubles + opens the field.
NCLK=$(grep -c "^\[se] click tree sel=2 row=2$" "$WORK/bidbl.out")
[ "$NCLK" = "1" ] || { echo "FAIL: BI dbl run expected exactly 1 click-tree marker, got $NCLK"; exit 1; }
grep -q "^\[se] dblclick tree sel=2 row=2$" "$WORK/bidbl.out" || { echo "FAIL: BI dblclick-tree marker missing"; exit 1; }
grep -q "^\[se] edit open mode=rename node=2$" "$WORK/bidbl.out" || { echo "FAIL: BI rename-open route missing"; exit 1; }
# SINGLE-CLICK PRESERVATION: the click marker only - never the double family.
grep -q "^\[se] click tree sel=2 row=2$" "$WORK/bisingle.out" || { echo "FAIL: BI single-run click marker missing"; exit 1; }
grep -Eq "dblclick|edit open" "$WORK/bisingle.out" && { echo "FAIL: BI single run fired the double-click family"; exit 1; }
# PAIR-GUARD: the menu-closing press ends the pair - exactly one click, zero doubles.
NPG=$(grep -c "^\[se] click tree sel=2 row=2$" "$WORK/bipair.out")
[ "$NPG" = "1" ] || { echo "FAIL: BI pair-guard expected exactly 1 click-tree marker, got $NPG"; exit 1; }
grep -Eq "dblclick|edit open" "$WORK/bipair.out" && { echo "FAIL: BI pair-guard misfired a double-click (the gate regressed?)"; exit 1; }
# CONFIRM: the commit routes through the existing rename applier.
grep -q "^\[se] edit commit mode=0 rc=0 text=Z$" "$WORK/biconfirm.out" || { echo "FAIL: BI confirm commit marker missing"; exit 1; }
# DEAD-BAND (part-38 re-base): the timeline dead band refuses through BOTH
# dispatches (the live-zone action set lives in scenario CB now).
grep -q "^\[se] refused op=click x=810 y=360 pane=timeline reason=nozone$" "$WORK/biunbound.out" || { echo "FAIL: BI unbound-run click nozone refusal missing"; exit 1; }
grep -q "^\[se] refused op=dblclick x=810 y=360 pane=timeline reason=nozone$" "$WORK/biunbound.out" || { echo "FAIL: BI unbound-run dblclick nozone refusal missing"; exit 1; }
# FAIL-CLOSED: the header band refuses through BOTH dispatches.
grep -q "^\[se] refused op=click x=100 y=30 reason=norow$" "$WORK/binorow.out" || { echo "FAIL: BI norow click refusal missing"; exit 1; }
grep -q "^\[se] refused op=dblclick x=100 y=30 reason=norow$" "$WORK/binorow.out" || { echo "FAIL: BI norow dblclick refusal missing"; exit 1; }
# PLAY-LOCK: mid-play select stays live; the double-click refuses uniformly.
grep -q "^\[se] click tree sel=2 row=2$" "$WORK/biplaylock.out" || { echo "FAIL: BI play-lock run lost the mid-play select exemption"; exit 1; }
grep -q "^\[se] refused op=dblclick reason=playing$" "$WORK/biplaylock.out" || { echo "FAIL: BI play-lock dblclick refusal missing"; exit 1; }
grep -q "edit open" "$WORK/biplaylock.out" && { echo "FAIL: BI play-lock run opened the rename field"; exit 1; }
# --- DOC NEUTRALITY (open is not a commit) ---
cmp "$WORK/runBiBase/BI_BASE" "$WORK/runBiDbl/BI_DBL" || { echo "FAIL: BI dbl run mutated the doc (open is not a commit)"; exit 1; }
cmp "$WORK/runBiBase/BI_BASE" "$WORK/runBiSingle/BI_SINGLE" || { echo "FAIL: BI single run mutated the doc"; exit 1; }
cmp "$WORK/runBiBase/BI_BASE" "$WORK/runBiPairguard/BI_PAIR" || { echo "FAIL: BI pair-guard run mutated the doc"; exit 1; }
cmp "$WORK/runBiBase/BI_BASE" "$WORK/runBiUnbound/BI_UNB" || { echo "FAIL: BI unbound run mutated the doc"; exit 1; }
# CONFIRM mutates (the rename applied) and UNDO restores byte-exactly.
cmp "$WORK/runBiBase/BI_BASE" "$WORK/runBiConfirm/BI_CONFIRM" >/dev/null 2>&1 && { echo "FAIL: BI confirm did not mutate the doc"; exit 1; }
cmp "$WORK/runBiBase/BI_BASE" "$WORK/runBiConfirm/BI_UNDO" || { echo "FAIL: BI confirm undo did not restore the baseline"; exit 1; }
# Element-wise: the confirmed doc renames node 2 to Z; the undone doc verbatim-restores.
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
conf = json.load(open(work + "/runBiConfirm/BI_CONFIRM"))
undo = json.load(open(work + "/runBiConfirm/BI_UNDO"))
names = [n["name"] for n in conf["nodes"]]
assert names == ["Root", "A", "Z"], "BI: confirmed names %r" % (names,)
unames = [n["name"] for n in undo["nodes"]]
assert unames == ["Root", "A", "B"], "BI: undone names %r" % (unames,)
print("bi doc ok (confirm renames node 2 to Z element-wise, undo restores verbatim)")
PYEOF
BID_RC=$?
set -e
[ "$BID_RC" = "0" ] || { echo "FAIL: scenario BI doc probe"; exit 1; }
# --- PIXEL PROBES (position-pinned; the R140/R142 lesson) ---
cat > "$WORK/bi_px.py" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    i = b + x * 3
    return (data[i + 2], data[i + 1], data[i])
ACC = (60, 90, 160)    # selection accent / overlay border (render.blood ACC_*)
DARK = (40, 52, 84)    # rename-overlay field fill (se_r_edit_field)
CARET = (250, 250, 250)
base = read_bmp(work + "/runBiBase/scene_editor.bmp")
dbl = read_bmp(work + "/runBiDbl/scene_editor.bmp")
sgl = read_bmp(work + "/runBiSingle/scene_editor.bmp")
pair = read_bmp(work + "/runBiPairguard/scene_editor.bmp")
def dark_count(t, y0, y1):
    n = 0
    for yy in range(y0, y1):
        for xx in range(6, 272):
            if px(t, xx, yy) == DARK:
                n += 1
    return n
# CONTROL: the no-click frame carries ZERO overlay-fill pixels in row 2's band.
assert dark_count(base, 68, 80) == 0, "BI: control frame carries overlay pixels"
# SINGLE-CLICK PRESERVATION: the row-center is the selection accent; no overlay.
assert px(sgl, 150, 74) == ACC, "BI: single-click lost the selection accent"
assert dark_count(sgl, 68, 80) == 0, "BI: single-click opened the overlay"
# DOUBLE-CLICK: the overlay renders AT THE NODE'S ROW (continuity witness -
# the SAME position that pins the selection accent under a single click).
assert px(dbl, 150, 74) == DARK, "BI: overlay fill missing at the row center"
assert px(dbl, 150, 68) == ACC, "BI: overlay top border missing at y=68"
assert px(dbl, 150, 79) == ACC, "BI: overlay bottom border missing at y=79"
assert px(dbl, 17, 75) == CARET, "BI: caret missing at the prefill cursor column"
nd = dark_count(dbl, 68, 80)
assert nd > 2000, "BI: overlay dark band too small (%d px)" % nd
# PAIR-GUARD: no overlay after the menu-consumed press + identical pane press.
assert px(pair, 150, 74) == ACC, "BI: pair-guard lost the selection accent"
assert dark_count(pair, 68, 80) == 0, "BI: pair-guard misfired the overlay"
print("bi px ok (overlay opens at the node's row: dark fill + accent borders + caret pinned; single-click preserves the accent with zero overlay; pair-guard clean; control clean)")
PYEOF
python3 "$WORK/bi_px.py" "$WORK"
BIP_RC=$?
set -e
[ "$BIP_RC" = "0" ] || { echo "FAIL: scenario BI pixel probe"; exit 1; }
# DETERMINISM: the bi_dbl rerun byte-identical.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bi_dbl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBiDbl2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bidbl2.out" 2>&1
cmp "$WORK/runBiDbl/scene_editor.bmp" "$WORK/runBiDbl2/scene_editor.bmp" || { echo "FAIL: scenario BI BMP not deterministic across runs"; exit 1; }
echo "scenario BI green (double-click: clicks-counter discrimination via the pair gate, tree double-click opens the rename overlay at the node's row (dark fill + borders + caret pinned), single-click byte-preserves the select-only frame, pair-guard keeps the ah_close2 shape exact, confirm routes to the existing rename applier with undo byte-fidelity, timeline dead-band refuses nozone through both dispatches (part-38 re-base of the unbound placeholder), norow + play-lock refuse fail-closed, doc-neutral until confirm, deterministic)"

# ---------------------------------------------------------------
# Scenario BJ (Arc D deepening part 32): TIMELINE-PANE SCROLLBAR AFFORDANCE -
# the editor gap list's carried post-R151 item ("timeline/props scrollbar
# affordance (tree-only here - R136/R16 scrolls stay wheel-only without
# indicators)"). THE DESIGN (documented decisions, mirroring R150's tree
# affordance verbatim where the geometry allows): (a) VERTICAL bar, NOT
# horizontal - the task brief's "timeline scrollbar is HORIZONTAL (time axis)"
# premise is FALSIFIED by the code: tl_scroll (R136) names the first visible
# track ROW (the renderer walks a.tracks[soff + r]; se_tl_scroll_max counts
# rows past SE_TL_MAX_ROWS = 7) while the time axis stays FIXED at tx0..tx1
# (se_timeline_time_at maps the WHOLE duration onto that span - nothing
# scrolls horizontally). A horizontal bar would misreport the scroll state;
# the vertical bar mirrors the tree/props indicator exactly. (b) OVERFLOW-
# GATED - track + thumb paint ONLY when the clip overflows the painted band
# (tracks > SE_TL_MAX_ROWS, equivalently se_tl_scroll_max > 0): clips at or
# below the cap paint NOTHING (every pre-part-32 frame stays byte-identical -
# the additive-witness contract; the small-seed probe pins it). (c) PASSIVE
# indicator - the wheel stays the ONLY scroll input (no thumb-drag gesture,
# the R150 tree decision extended verbatim). (d) Geometry: a 4px-wide track
# FLUSH WITH THE PANE'S RIGHT EDGE (x = tl_x + tl_w - 4 = 952 at the default
# layout) - the documented deviation from the tree's 6px/2px-margin form: the
# additive-pip column (pass 3b, x = tx1+2 .. tx1+6) occupies the tree-style
# margin column, so the remaining 4px gap is the only collision-free band
# (markers/cursor/blend shades all end at tx1 or below). The track spans the
# painted row band [row_y, row_y + track_h) with track_h = min(CAP * ROW_H,
# pane_bottom - row_y) = 154 at the default layout (the clamp rides pane
# resizes; MIN_PANE = 120 keeps it >= 64). Thumb height proportional to
# visible/capacity (track_h * CAP / nrows, floor division, 1px fail-safe
# floor), thumb position proportional to scroll/max_scroll (floor division;
# scroll = 0 pins the thumb to the band top, scroll = smax pins its bottom
# flush with the band bottom). The core's se_tl_sb_x / se_tl_sb_track_h /
# se_tl_thumb_h / se_tl_thumb_y getters carry the math (oracle-pinned
# element-wise; the R138 lesson: integer floor math, never a float round
# trip). The bar paints LAST inside the pane (countable on top) and changes NO
# row mapping - the row walks read tracks[soff + r] unchanged (the R148/R149
# picker-threading invariant holds by construction). PLAY-LOCK: pure view
# (renders from existing scroll state; the BF/BG/BH exemption family already
# pins mid-play scrolling). DOC NEUTRALITY: every run saves byte-identically.
# KNOWN FLIP (the ONE prior scenario whose frames change - assessed,
# justified, counted): scenario AK's seed carries an 8-track clip (ONE row of
# overflow) + 30 props, so AK's four BMPs now paint BOTH bars: the timeline
# bar adds pixels at x 952..955, y 396..549 (thumb 134px at scroll 0, moving
# to y 416..549 at scroll 1) and the props bar at x 624..629, y 96..583.
# AK's assertions survive ANALYZED + EMPIRICALLY: its ROWHL probe counts
# (40,52,84) at x 642..953 - the bar covers the highlight's right 2px column
# (x 952..953, ~40px at scroll 0) but c_hl stays in the thousands (>> 50) and
# the scrolled frame's s_hl == 0 is untouched (the bar never paints ROWHL);
# the motion cmp + determinism rerun hold (both sides carry the bar). Every
# OTHER prior scenario uses small panes (grammar channels cap at {px,py,pz}
# <= 3 tracks; setprop uses one key; the AA seed's 7 tracks fit the cap
# EXACTLY) - their frames stay byte-identical (the small-seed probes below
# pin the gate from the inside).
# SEED: 20 tracks (px/py/pz cycling - duplicates legal, si_validate carries
# NO uniqueness gate; smax 13 -> thumb_h = floor(154*7/20) = 53) + 5 props
# (the props pane must NOT overflow - the cross-pane gate witness). Small
# seed (3 tracks + 2 props) witnesses the overflow gate.
# WITNESSES:
#   - TOP POSITION (bj_base): at scroll = 0 the thumb occupies y 396..448
#     (53px) and the track the rest (101px) - position-pinned column probes
#     + exact pixel counts across ALL FOUR bar columns (the continuity
#     witness's geometric half).
#   - CONTINUITY (bj_scroll): one 22-point event (dy16=352 -> exactly one row
#     at the 22px pitch) moves the thumb top from y=396 to y=403 EXACTLY
#     (396 + 101*1/13) - the pinned pixel above the new top is TRACK, the one
#     at the new top is THUMB, and the old top (y=396) is now TRACK (the
#     thumb left it).
#   - BOTTOM FLUSH (bj_cap): a single 286-point event (dy16=4576 -> 13 rows,
#     clamped to smax) pins the thumb bottom flush with the band bottom
#     (y 497..549; px(953,549) = THUMB, px(953,496) = TRACK).
#   - CROSS-PANE GATE: the props band (x 624..629) and the tree band
#     (x 272..277) carry ZERO bar pixels in every overflow frame (the 5-prop
#     column + 1-node tree do not overflow - one pane's bar never leaks into
#     another).
#   - OVERFLOW GATE (bj_small_ctrl vs bj_small_scroll): the 3-track clip
#     paints NO bar - zero THUMB/TRACK pixels exist ANYWHERE in the content
#     band (y < 588 - the status band's plabel is path-dependent per the BB
#     note) in BOTH runs, and the two frames are BYTE-IDENTICAL there (the
#     wheel events engage nothing: max = 0 on both panes).
#   - DOC NEUTRALITY + DETERMINISM: every run saves byte-identically; the
#     bj_scroll rerun is byte-identical.
# TEETH (mutation targets, verified red-then-reverted): (1) disable the
#   timeline scrollbar render gate in se_r_timeline -> the bj_base/bj_scroll/
#   bj_cap probes fire (no THUMB pixels); (2) make se_tl_thumb_y ignore the
#   scroll (return the band top) -> the continuity probe fires (the thumb
#   never moves); (3) drop the overflow gate (paint always) -> the small-seed
#   byte-neutrality probe fires (bar pixels in the non-overflowing frame).
#   Restore -> green.
# ---------------------------------------------------------------
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
def skey(t, v):
    return {"t": t, "v": v}
def node(name, parent):
    return {"name": name, "parent": parent, "px": 0.0, "py": 0.0, "pz": 0.0, "qx": 0.0, "qy": 0.0, "qz": 0.0, "qw": 1.0, "has_body": False, "body_half": 0.5, "body_grav": 1.0, "body_trigger": False, "lc_flags": 0, "mesh": -1}
# 20 tracks (px/py/pz cycling; smax 13) + 5 props (the props pane must NOT
# overflow - the cross-pane gate witness). The channels stay inside the scalar
# whitelist so the document VALIDATES (duplicate channels are legal data -
# si_validate carries NO uniqueness gate; the timeline paints one row per
# track entry, the AK seed's shape).
channels = ["px", "py", "pz"]
tracks = [{"channel": channels[i % 3], "keys": [skey(0.0, 0.0), skey(2.0, float(i))], "qkeys": []} for i in range(20)]
props = [{"node": 0, "key": "p%d" % i, "value": float(i)} for i in range(5)]
doc = {"version": 3, "nodes": [node("A", "")], "statics": [], "boxes": [], "name": "", "notes": "", "props": props,
       "anims": [{"node": "A", "name": "walk", "duration": 2.0, "is_loop": False, "tracks": tracks}]}
with open(work + "/seed_bj.json", "w") as f:
    json.dump(doc, f, separators=(",", ":"))
# Small seed: 3 tracks (at the cap: smax = 0) + 2 props (no overflow).
stracks = [{"channel": c, "keys": [skey(0.0, 0.0)], "qkeys": []} for c in channels]
sprops = [{"node": 0, "key": "p%d" % i, "value": float(i)} for i in range(2)]
sdoc = {"version": 3, "nodes": [node("A", "")], "statics": [], "boxes": [], "name": "", "notes": "", "props": sprops,
        "anims": [{"node": "A", "name": "walk", "duration": 2.0, "is_loop": False, "tracks": stracks}]}
with open(work + "/seed_bjs30.json", "w") as f:
    json.dump(sdoc, f, separators=(",", ":"))
print("seed_bj.json (20-track clip + 5 props) + seed_bjs30.json (3 tracks + 2 props) written")
PYEOF
{ echo "select 0"; echo "save $WORK/runBjBase/BJ_BASE"; } > "$WORK/bj_base.script"
{ echo "select 0"; echo "scroll 800 400 352"; echo "save $WORK/runBjScroll/BJ_SCROLL"; } > "$WORK/bj_scroll.script"
{ echo "select 0"; echo "scroll 800 400 4576"; echo "save $WORK/runBjCap/BJ_CAP"; } > "$WORK/bj_cap.script"
{ echo "select 0"; echo "save $WORK/runBjSmallCtrl/BJ_SCTRL"; } > "$WORK/bj_small_ctrl.script"
{ echo "select 0"; echo "scroll 800 400 352"; echo "scroll 400 300 448"; echo "save $WORK/runBjSmallScroll/BJ_SSCROLL"; } > "$WORK/bj_small_scroll.script"
mkdir -p "$WORK/runBjBase" "$WORK/runBjScroll" "$WORK/runBjCap" "$WORK/runBjSmallCtrl" "$WORK/runBjSmallScroll" "$WORK/runBjScroll2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bj_base.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBjBase" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bj.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bjbase.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bj_scroll.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBjScroll" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bj.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bjscroll.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bj_cap.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBjCap" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bj.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bjcap.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bj_small_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBjSmallCtrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bjs30.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bjsmallctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bj_small_scroll.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBjSmallScroll" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bjs30.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bjsmallscroll.out" 2>&1
for f in bjbase bjscroll bjcap bjsmallctrl bjsmallscroll; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario BJ $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# --- MARKER WITNESSES ---
grep -q "^\[se] scroll tl=1 max=13" "$WORK/bjscroll.out" || { echo "FAIL: BJ scroll marker missing"; exit 1; }
grep -q "^\[se] scroll tl=13 max=13" "$WORK/bjcap.out" || { echo "FAIL: BJ cap marker missing"; exit 1; }
grep -q "^\[se] scroll tl=0 max=0" "$WORK/bjsmallscroll.out" || { echo "FAIL: BJ small-run tl max=0 marker missing"; exit 1; }
grep -q "^\[se] scroll props=0 max=0" "$WORK/bjsmallscroll.out" || { echo "FAIL: BJ small-run props max=0 marker missing"; exit 1; }
# --- DOC NEUTRALITY (the bar is a view op; the scroll is a view op) ---
cmp "$WORK/runBjBase/BJ_BASE" "$WORK/runBjScroll/BJ_SCROLL" || { echo "FAIL: BJ scroll mutated the doc"; exit 1; }
cmp "$WORK/runBjBase/BJ_BASE" "$WORK/runBjCap/BJ_CAP" || { echo "FAIL: BJ cap run mutated the doc"; exit 1; }
cmp "$WORK/runBjSmallCtrl/BJ_SCTRL" "$WORK/runBjSmallScroll/BJ_SSCROLL" || { echo "FAIL: BJ small-scroll mutated the doc"; exit 1; }
# --- PIXEL PROBES ---
cat > "$WORK/bj_px.py" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    i = b + x * 3
    return (data[i + 2], data[i + 1], data[i])
THUMB = (95, 105, 125)
TRACK = (16, 17, 22)
PANEL = (30, 33, 42)
base = read_bmp(work + "/runBjBase/scene_editor.bmp")
scroll = read_bmp(work + "/runBjScroll/scene_editor.bmp")
cap = read_bmp(work + "/runBjCap/scene_editor.bmp")
sctrl = read_bmp(work + "/runBjSmallCtrl/scene_editor.bmp")
sscroll = read_bmp(work + "/runBjSmallScroll/scene_editor.bmp")
# TOP POSITION (scroll = 0): thumb y 396..448 (53px), track y 449..549 (101px).
assert px(base, 953, 396) == THUMB, "BJ: thumb missing at the band top (scroll=0)"
assert px(base, 953, 448) == THUMB, "BJ: thumb bottom missing at y=448"
assert px(base, 953, 449) == TRACK, "BJ: track missing below the thumb (scroll=0)"
assert px(base, 953, 549) == TRACK, "BJ: track missing at the band bottom (scroll=0)"
assert px(base, 953, 550) == PANEL, "BJ: bar leaked below the row band"
nthb = sum(1 for y in range(396, 550) if px(base, 953, y) == THUMB)
ntrk = sum(1 for y in range(396, 550) if px(base, 953, y) == TRACK)
assert nthb == 53, "BJ: thumb height wrong at scroll=0 (%d != 53)" % nthb
assert ntrk == 101, "BJ: track height wrong at scroll=0 (%d != 101)" % ntrk
# FULL-COLUMN consistency: all four bar columns (952..955) carry the same thumb.
for xx in (952, 953, 954, 955):
    c = sum(1 for y in range(396, 550) if px(base, xx, y) == THUMB)
    assert c == 53, "BJ: bar column %d thumb count %d != 53" % (xx, c)
# CONTINUITY (scroll = 1): the thumb top moves 396 -> 403 EXACTLY (396 + 101*1/13).
assert px(scroll, 953, 403) == THUMB, "BJ: thumb did not land at y=403 (scroll=1)"
assert px(scroll, 953, 402) == TRACK, "BJ: track missing above the moved thumb"
assert px(scroll, 953, 396) == TRACK, "BJ: the old thumb top did not become track"
# BOTTOM FLUSH (scroll = 13): thumb y 497..549, bottom flush with the band bottom.
assert px(cap, 953, 497) == THUMB, "BJ: thumb did not land at y=497 (scroll=13)"
assert px(cap, 953, 496) == TRACK, "BJ: track missing above the bottom-flush thumb"
assert px(cap, 953, 549) == THUMB, "BJ: thumb not flush with the band bottom"
assert px(cap, 953, 550) == PANEL, "BJ: bar leaked below the row band at cap"
# CROSS-PANE GATE: the props band + the tree band carry ZERO bar pixels in
# every overflow frame (the 5-prop column + 1-node tree do not overflow).
for tag, t in (("base", base), ("scroll", scroll), ("cap", cap)):
    for yy in range(96, 584):
        for xx in range(624, 630):
            p = px(t, xx, yy)
            assert p != THUMB and p != TRACK, "BJ: %s props band painted bar at (%d,%d)" % (tag, xx, yy)
    for yy in range(44, 584):
        for xx in range(272, 278):
            p = px(t, xx, yy)
            assert p != THUMB and p != TRACK, "BJ: %s tree band painted bar at (%d,%d)" % (tag, xx, yy)
# OVERFLOW GATE: the 3-track clip paints NO bar in either small run - zero
# THUMB/TRACK pixels ANYWHERE in the content band (y < 588 - the status
# band's plabel is path-dependent per the BB note), and the two frames are
# BYTE-IDENTICAL there (the wheel events engage nothing: max = 0).
for tag, t in (("ctrl", sctrl), ("scroll", sscroll)):
    for yy in range(0, 588):
        for xx in range(0, 960):
            p = px(t, xx, yy)
            assert p != THUMB and p != TRACK, "BJ: small %s painted bar colors at (%d,%d)" % (tag, xx, yy)
for yy in range(0, 588):
    for xx in range(0, 960):
        assert px(sctrl, xx, yy) == px(sscroll, xx, yy), \
            "BJ: small-run wheel changed the content frame at (%d,%d)" % (xx, yy)
print("bj px ok (thumb 53px top-pinned at scroll=0 across all 4 columns, moved to y=403 at scroll=1, bottom-flush at y=549 at scroll=13; props+tree bands bar-free; small-seed bar-free + content frames identical)")
PYEOF
python3 "$WORK/bj_px.py" "$WORK"
BJP_RC=$?
set -e
[ "$BJP_RC" = "0" ] || { echo "FAIL: scenario BJ pixel probe"; exit 1; }
# DETERMINISM: the bj_scroll rerun byte-identical.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bj_scroll.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBjScroll2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bj.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bjscroll2.out" 2>&1
cmp "$WORK/runBjScroll/scene_editor.bmp" "$WORK/runBjScroll2/scene_editor.bmp" || { echo "FAIL: scenario BJ BMP not deterministic across runs"; exit 1; }
echo "scenario BJ green (timeline-pane scrollbar affordance: overflow-gated vertical track+thumb, thumb 53px top-pinned at scroll=0 across all 4 columns, continuity to y=403 at scroll=1, bottom-flush at scroll=13, props+tree bands bar-free (cross-pane gate), small-seed bar-free + content frames byte-identical, doc-neutral on every run, deterministic)"

# ---------------------------------------------------------------
# Scenario BK (Arc D deepening part 32): PROPS-PANE SCROLLBAR AFFORDANCE -
# the gap list's carried post-R151 item's second pane (R16 landed prop_scroll
# wheel-only with NO visible indicator). THE DESIGN mirrors R150's tree
# affordance VERBATIM here (the props scroll IS vertical - the content column
# shifts up by scroll * PROP_ROW_H as ONE column, R16): (a) OVERFLOW-GATED -
# track + thumb paint ONLY when the content column exceeds the painted band
# (se_prop_scroll_max > 0; NOTE the partial-row corner: 22 props overflow by
# 10px yet smax floors to 0, so NO bar paints - the wheel cannot move the
# offset either, there is no position to indicate): few props paint NOTHING
# (every pre-part-32 frame stays byte-identical - the additive-witness
# contract; the small-seed probe pins it). (b) PASSIVE indicator - the wheel
# stays the ONLY scroll input (no thumb-drag gesture, the R150 decision
# extended verbatim). (c) Geometry: a 6px-wide track at the pane's RIGHT edge
# minus the 2px margin every property band uses (x = prop_x + prop_w - 8 =
# 624 at the default layout - the se_tree_sb_x form VERBATIM; unlike the
# timeline, this margin carries no occupant column), spanning
# [SE_PROP_ROWS_Y0, SE_LAYOUT_STATUS_Y) = 488px (the fixed painted band).
# Thumb height proportional to the visible/content PIXEL ratio (track_h^2 /
# content_h, floor division, 1px fail-safe floor - the se_tree_thumb_h
# GENERALIZATION: CAP = track_h / ROW_H and content_h = vis * ROW_H make both
# panes share ONE proportionality law), thumb position proportional to
# scroll/max_scroll (floor division; scroll = 0 pins the thumb to the band
# top, scroll = smax pins its bottom flush with the status line). The core's
# se_props_sb_x / se_props_sb_track_h / se_props_content_h / se_props_thumb_h /
# se_props_thumb_y getters carry the math (oracle-pinned element-wise; the
# R138 lesson: integer floor math, never a float round trip; se_props_content_h
# is ALSO se_prop_scroll_max's denominator now - the clamp and the indicator
# can never diverge). The bar paints LAST inside the pane (countable on top,
# over the field glyphs and the hover tint's right margin; the numeric-edit
# overlay transiently covers it while a field edit is open - the same
# layering the tree pane's bar accepts) and changes NO row mapping - paint and
# pick ride the SAME se_prop_row_at_scrolled offset (a press over the bar
# resolves the field behind it exactly as before). PLAY-LOCK: pure view
# (renders from existing scroll state; the BF/BG/BH exemption family already
# pins mid-play scrolling). DOC NEUTRALITY: every run saves byte-identically.
# AK FLIP NOTE: scenario AK's 30-prop seed is the SAME overflow shape this
# scenario witnesses (thumb 390px, smax 8) - AK's props-band pixels now carry
# the bar (justified flip, quantified on BJ's header; AK's assertions survive
# analyzed + empirically - its probes count ROWHL in the TIMELINE band only).
# SEED: 3 tracks (at the cap: the timeline pane must NOT overflow - the
# cross-pane gate witness) + 30 props (smax 8 -> thumb_h = floor(488^2/610) =
# 390). Small seed (3 tracks + 2 props) witnesses the overflow gate.
# WITNESSES:
#   - TOP POSITION (bk_base): at scroll = 0 the thumb occupies y 96..485
#     (390px) and the track the rest (98px) - position-pinned column probes
#     + exact pixel counts across ALL SIX bar columns (the continuity
#     witness's geometric half).
#   - CONTINUITY (bk_scroll): one 28-point event (dy16=448 -> exactly two rows
#     at the 14px pitch) moves the thumb top from y=96 to y=120 EXACTLY
#     (96 + 98*2/8) - the pinned pixel above the new top is TRACK, the one at
#     the new top is THUMB, and the old top (y=96) is now TRACK (the thumb
#     left it).
#   - BOTTOM FLUSH (bk_cap): a single 112-point event (dy16=1792 -> 8 rows,
#     clamped to smax) pins the thumb bottom flush with the status line
#     (y 194..583; px(626,583) = THUMB, px(626,193) = TRACK).
#   - CROSS-PANE GATE: the timeline band (x 952..955) carries ZERO bar pixels
#     in every overflow frame (the 3-track clip does not overflow - one pane's
#     bar never leaks into another).
#   - OVERFLOW GATE (bk_small_ctrl vs bk_small_scroll): the 2-prop column
#     paints NO bar - zero THUMB/TRACK pixels exist ANYWHERE in the content
#     band (y < 588) in BOTH runs, and the two frames are BYTE-IDENTICAL there
#     (the wheel events engage nothing: max = 0 on both panes).
#   - DOC NEUTRALITY + DETERMINISM: every run saves byte-identically; the
#     bk_scroll rerun is byte-identical.
# TEETH (mutation targets, verified red-then-reverted): (1) disable the props
#   scrollbar render gate in se_r_props -> the bk_base/bk_scroll/bk_cap probes
#   fire (no THUMB pixels); (2) make se_props_thumb_y ignore the scroll
#   (return the band top) -> the continuity probe fires (the thumb never
#   moves); (3) break the thumb geometry (track_h instead of track_h^2/
#   content_h) -> the count probes fire (thumb fills the whole track, no
#   track visible). Restore -> green.
# ---------------------------------------------------------------
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
def skey(t, v):
    return {"t": t, "v": v}
def node(name, parent):
    return {"name": name, "parent": parent, "px": 0.0, "py": 0.0, "pz": 0.0, "qx": 0.0, "qy": 0.0, "qz": 0.0, "qw": 1.0, "has_body": False, "body_half": 0.5, "body_grav": 1.0, "body_trigger": False, "lc_flags": 0, "mesh": -1}
# 3 tracks (at the cap: the timeline pane must NOT overflow - the cross-pane
# gate witness) + 30 props (smax 8; the AK seed's prop shape).
channels = ["px", "py", "pz"]
tracks = [{"channel": c, "keys": [skey(0.0, 0.0)], "qkeys": []} for c in channels]
props = [{"node": 0, "key": "p%d" % i, "value": float(i)} for i in range(30)]
doc = {"version": 3, "nodes": [node("A", "")], "statics": [], "boxes": [], "name": "", "notes": "", "props": props,
       "anims": [{"node": "A", "name": "walk", "duration": 2.0, "is_loop": False, "tracks": tracks}]}
with open(work + "/seed_bk.json", "w") as f:
    json.dump(doc, f, separators=(",", ":"))
# Small seed: 3 tracks + 2 props (no overflow on either pane).
sprops = [{"node": 0, "key": "p%d" % i, "value": float(i)} for i in range(2)]
sdoc = {"version": 3, "nodes": [node("A", "")], "statics": [], "boxes": [], "name": "", "notes": "", "props": sprops,
        "anims": [{"node": "A", "name": "walk", "duration": 2.0, "is_loop": False, "tracks": tracks}]}
with open(work + "/seed_bks30.json", "w") as f:
    json.dump(sdoc, f, separators=(",", ":"))
print("seed_bk.json (3-track clip + 30 props) + seed_bks30.json (3 tracks + 2 props) written")
PYEOF
{ echo "select 0"; echo "save $WORK/runBkBase/BK_BASE"; } > "$WORK/bk_base.script"
{ echo "select 0"; echo "scroll 400 300 448"; echo "save $WORK/runBkScroll/BK_SCROLL"; } > "$WORK/bk_scroll.script"
{ echo "select 0"; echo "scroll 400 300 1792"; echo "save $WORK/runBkCap/BK_CAP"; } > "$WORK/bk_cap.script"
{ echo "select 0"; echo "save $WORK/runBkSmallCtrl/BK_SCTRL"; } > "$WORK/bk_small_ctrl.script"
{ echo "select 0"; echo "scroll 400 300 448"; echo "scroll 800 400 352"; echo "save $WORK/runBkSmallScroll/BK_SSCROLL"; } > "$WORK/bk_small_scroll.script"
mkdir -p "$WORK/runBkBase" "$WORK/runBkScroll" "$WORK/runBkCap" "$WORK/runBkSmallCtrl" "$WORK/runBkSmallScroll" "$WORK/runBkScroll2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bk_base.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBkBase" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bk.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bkbase.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bk_scroll.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBkScroll" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bk.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bkscroll.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bk_cap.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBkCap" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bk.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bkcap.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bk_small_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBkSmallCtrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bks30.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bksmallctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bk_small_scroll.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBkSmallScroll" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bks30.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bksmallscroll.out" 2>&1
for f in bkbase bkscroll bkcap bksmallctrl bksmallscroll; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario BK $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# --- MARKER WITNESSES ---
grep -q "^\[se] scroll props=2 max=8" "$WORK/bkscroll.out" || { echo "FAIL: BK scroll marker missing"; exit 1; }
grep -q "^\[se] scroll props=8 max=8" "$WORK/bkcap.out" || { echo "FAIL: BK cap marker missing"; exit 1; }
grep -q "^\[se] scroll props=0 max=0" "$WORK/bksmallscroll.out" || { echo "FAIL: BK small-run props max=0 marker missing"; exit 1; }
grep -q "^\[se] scroll tl=0 max=0" "$WORK/bksmallscroll.out" || { echo "FAIL: BK small-run tl max=0 marker missing"; exit 1; }
# --- DOC NEUTRALITY (the bar is a view op; the scroll is a view op) ---
cmp "$WORK/runBkBase/BK_BASE" "$WORK/runBkScroll/BK_SCROLL" || { echo "FAIL: BK scroll mutated the doc"; exit 1; }
cmp "$WORK/runBkBase/BK_BASE" "$WORK/runBkCap/BK_CAP" || { echo "FAIL: BK cap run mutated the doc"; exit 1; }
cmp "$WORK/runBkSmallCtrl/BK_SCTRL" "$WORK/runBkSmallScroll/BK_SSCROLL" || { echo "FAIL: BK small-scroll mutated the doc"; exit 1; }
# --- PIXEL PROBES ---
cat > "$WORK/bk_px.py" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    i = b + x * 3
    return (data[i + 2], data[i + 1], data[i])
THUMB = (95, 105, 125)
TRACK = (16, 17, 22)
PANEL = (30, 33, 42)
base = read_bmp(work + "/runBkBase/scene_editor.bmp")
scroll = read_bmp(work + "/runBkScroll/scene_editor.bmp")
cap = read_bmp(work + "/runBkCap/scene_editor.bmp")
sctrl = read_bmp(work + "/runBkSmallCtrl/scene_editor.bmp")
sscroll = read_bmp(work + "/runBkSmallScroll/scene_editor.bmp")
# TOP POSITION (scroll = 0): thumb y 96..485 (390px), track y 486..583 (98px).
assert px(base, 626, 96) == THUMB, "BK: thumb missing at the band top (scroll=0)"
assert px(base, 626, 485) == THUMB, "BK: thumb bottom missing at y=485"
assert px(base, 626, 486) == TRACK, "BK: track missing below the thumb (scroll=0)"
assert px(base, 626, 583) == TRACK, "BK: track missing at the band bottom (scroll=0)"
nthb = sum(1 for y in range(96, 584) if px(base, 626, y) == THUMB)
ntrk = sum(1 for y in range(96, 584) if px(base, 626, y) == TRACK)
assert nthb == 390, "BK: thumb height wrong at scroll=0 (%d != 390)" % nthb
assert ntrk == 98, "BK: track height wrong at scroll=0 (%d != 98)" % ntrk
# FULL-COLUMN consistency: all six bar columns (624..629) carry the same thumb.
for xx in range(624, 630):
    c = sum(1 for y in range(96, 584) if px(base, xx, y) == THUMB)
    assert c == 390, "BK: bar column %d thumb count %d != 390" % (xx, c)
# CONTINUITY (scroll = 2): the thumb top moves 96 -> 120 EXACTLY (96 + 98*2/8).
assert px(scroll, 626, 120) == THUMB, "BK: thumb did not land at y=120 (scroll=2)"
assert px(scroll, 626, 119) == TRACK, "BK: track missing above the moved thumb"
assert px(scroll, 626, 96) == TRACK, "BK: the old thumb top did not become track"
# BOTTOM FLUSH (scroll = 8): thumb y 194..583, bottom flush with the status line.
assert px(cap, 626, 194) == THUMB, "BK: thumb did not land at y=194 (scroll=8)"
assert px(cap, 626, 193) == TRACK, "BK: track missing above the bottom-flush thumb"
assert px(cap, 626, 583) == THUMB, "BK: thumb not flush with the status line"
# CROSS-PANE GATE: the timeline band carries ZERO bar pixels in every overflow
# frame (the 3-track clip does not overflow).
for tag, t in (("base", base), ("scroll", scroll), ("cap", cap)):
    for yy in range(396, 550):
        for xx in range(952, 956):
            p = px(t, xx, yy)
            assert p != THUMB and p != TRACK, "BK: %s timeline band painted bar at (%d,%d)" % (tag, xx, yy)
# OVERFLOW GATE: the 2-prop column paints NO bar in either small run - zero
# THUMB/TRACK pixels ANYWHERE in the content band (y < 588 - the status
# band's plabel is path-dependent per the BB note), and the two frames are
# BYTE-IDENTICAL there (the wheel events engage nothing: max = 0).
for tag, t in (("ctrl", sctrl), ("scroll", sscroll)):
    for yy in range(0, 588):
        for xx in range(0, 960):
            p = px(t, xx, yy)
            assert p != THUMB and p != TRACK, "BK: small %s painted bar colors at (%d,%d)" % (tag, xx, yy)
for yy in range(0, 588):
    for xx in range(0, 960):
        assert px(sctrl, xx, yy) == px(sscroll, xx, yy), \
            "BK: small-run wheel changed the content frame at (%d,%d)" % (xx, yy)
print("bk px ok (thumb 390px top-pinned at scroll=0 across all 6 columns, moved to y=120 at scroll=2, bottom-flush at y=583 at scroll=8; timeline band bar-free (cross-pane gate); small-seed bar-free + content frames identical)")
PYEOF
python3 "$WORK/bk_px.py" "$WORK"
BKP_RC=$?
set -e
[ "$BKP_RC" = "0" ] || { echo "FAIL: scenario BK pixel probe"; exit 1; }
# DETERMINISM: the bk_scroll rerun byte-identical.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bk_scroll.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBkScroll2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bk.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bkscroll2.out" 2>&1
cmp "$WORK/runBkScroll/scene_editor.bmp" "$WORK/runBkScroll2/scene_editor.bmp" || { echo "FAIL: scenario BK BMP not deterministic across runs"; exit 1; }
echo "scenario BK green (props-pane scrollbar affordance: overflow-gated vertical track+thumb, thumb 390px top-pinned at scroll=0 across all 6 columns, continuity to y=120 at scroll=2, bottom-flush at scroll=8, timeline band bar-free (cross-pane gate), small-seed bar-free + content frames byte-identical, doc-neutral on every run, deterministic)"

# ---------------------------------------------------------------
# Scenario BL (Arc D deepening part 33): TREE-PANE TRACK-BAND PAGE-STEP -
# the editor gap list's post-R152 candidate ("scrollbar track-band click
# (page-step) gesture") lands on the tree pane first. THE DESIGN (documented
# decisions): (a) HIT GEOMETRY - the core's se_tree_sb_band_at classifier
# (the generic se_sb_band_at composed over the SAME se_tree_sb_x /
# se_tree_thumb_h / se_tree_thumb_y getters the R150 paint rides, MIRRORING
# the paint gate exactly: visible rows > SE_TREE_ROWS_CAP AND tree_w >=
# SE_TREE_SB_W + 2) splits the painted track [44, 584) into ABOVE-thumb /
# THUMB / BELOW-thumb half-open bands (the pixel just under the thumb is
# BELOW; the bands tile the track with no gaps). (b) PAGE-STEP SIZE = one
# viewport = se_sb_page_rows(540, 12) = 45 rows - EXACTLY the paint cap
# (the standard scrollbar page-step convention; the floor division keeps the
# props pane's step a conservative whole-row count). (c) THUMB FALLS THROUGH
# - a press over the thumb keeps selecting the row behind it byte-identically
# (R150/R152 made the thumb passive; thumb-drag is the natural future gesture
# but collides with row-select until then - the documented decision). (d)
# INTERCEPTION - the CLICK router checks the band BEFORE the row mapper (the
# R152 note "a press over the thumb currently selects the row behind it": the
# TRACK band now pages instead; non-overflowing trees classify NONE, so every
# prior scenario's tree clicks stay put byte-identically). (e) ACT SHAPE -
# SE_APP_PAGE_TREE (the pane rides the opcode per the SCROLL_* family
# precedent), the direction rides the payload (0 = up, 1 = down); the dispatch
# jumps the offset through the ONE core path (se_sb_page_offset, clamped into
# [0, smax], stale-offset clamp included) and MIRRORS the wheel accumulator
# (a paged window must not snap back on the next wheel event - the R150
# reveal precedent verbatim; the bl_acc run witnesses it). PLAY-LOCK: pure
# view state (mutates eui.tree_scroll/tree_acc, never the doc) - joins the
# exemption with the scroll twins (the bl_playlock run pins mid-play paging).
# DOC NEUTRALITY: every run saves byte-identically. SEED: 100 flat roots
# (smax 55 -> thumb 243px; step 45 < smax: clean pages AND clamps both
# witness). Small seed (5 roots) witnesses the overflow gate. WITNESSES:
#   - TOP POSITION (bl_base): at scroll = 0 the thumb occupies y 44..286
#     (243px) and the track the rest (297px) - position-pinned column probes
#     + exact pixel counts across ALL SIX bar columns (272..277).
#   - PAGE-DOWN (bl_pagedown): one track-band click below the thumb (y=500)
#     pages DOWN by one viewport: "page tree=45 max=55" and the thumb top
#     jumps 44 -> 287 EXACTLY (44 + 297*45/55) - the pinned pixel above the
#     new top is TRACK, the one at the new top is THUMB (the continuity
#     witness's geometric half).
#   - CAP CLAMP (bl_cap): a second click below the moved thumb (y=560) pages
#     again and CLAMPS at smax: "page tree=55 max=55", thumb bottom flush
#     with the status line (y 341..583).
#   - PAGE-UP PARTIAL (bl_pageup): from the cap, a click ABOVE the thumb
#     (y=100) pages UP by one viewport: "page tree=10 max=55" (55 - 45 = 10,
#     the partial-page remainder), thumb top 341 -> 98 (44 + 297*10/55).
#   - FLOOR CLAMP + RETURN-TO-TOP (bl_floor): a third click above the moved
#     thumb (y=60) floors at 0: "page tree=0 max=55", the frame returns to
#     the top-pinned thumb (y=44 THUMB again).
#   - ACCUMULATOR MIRROR (bl_acc): page down to 45 THEN one wheel-down:
#     "scroll tree=46 max=55" (NOT 1 - the paged offset rides the accumulator;
#     the teeth mutation "drop the mirror" fires THIS marker), thumb top 292
#     (44 + 297*46/55).
#   - THUMB FALL-THROUGH (bl_thumb): a click ON the thumb (y=150, scroll=0)
#     falls through to the row mapper: "click tree sel=8 row=8" (the passive-
#     indicator decision stands - the press resolves the row behind it).
#   - DBLCLICK-TRACK (bl_dbl): the SECOND press of a same-position pair on the
#     track band (y=560, BELOW at both scroll=0 and scroll=45) pages AGAIN
#     through the DBLCLICK router's own interception: "page tree=45" then
#     "page tree=55" (no select+rename mix - the pair gate's track-band
#     coherence; the timeline/props siblings need no gate - their dblclick
#     form resolves no row, the inert "unbound" marker).
#   - OVERFLOW GATE (bl_small_ctrl vs bl_small_page): the 5-root tree paints
#     NO bar - zero THUMB/TRACK pixels ANYWHERE in the content band (y < 588)
#     in BOTH runs, and the two frames are BYTE-IDENTICAL there (the small-run
#     click at the bar-x position misses every row: "refused ... reason=norow"
#     - the fall-through to the row mapper, unchanged by part 33).
#   - CROSS-PANE GATE: the props band (x 624..629) + the timeline band
#     (x 952..955) carry ZERO bar pixels in every overflow frame (the
#     no-selection props/timeline panes paint no bar - one pane's bar never
#     leaks into another).
#   - PLAY-LOCK (bl_playlock): a mid-play track-band click pages under the
#     exemption (zero "refused op=pagetree" markers - the J/BE idiom).
#   - DOC NEUTRALITY + DETERMINISM: every run saves byte-identically; the
#     bl_pagedown rerun is byte-identical.
# TEETH (mutation targets, verified red-then-reverted): (1) disable the tree
#   track-band interception (force the band check to NONE) -> bl_pagedown
#   fires (NO "page tree=45" marker; the click falls through to row-select
#   "click tree sel=38 row=38" and the thumb never moves - the pixel probe
#   fires); (2) break the page-step size (se_sb_page_rows returns track_h
#   instead of floor(track_h/row_h)) -> bl_pagedown fires ("page tree=55"
#   instead of 45 - the clamp swallows the whole page); (3) drop the
#   accumulator mirror (eui.tree_acc = ns.to_f32()) -> bl_acc fires
#   ("scroll tree=1" instead of 46 - the wheel snaps back). Restore -> green.
# ---------------------------------------------------------------
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
def node(name, parent):
    return {"name": name, "parent": parent, "px": 0.0, "py": 0.0, "pz": 0.0, "qx": 0.0, "qy": 0.0, "qz": 0.0, "qw": 1.0, "has_body": False, "body_half": 0.5, "body_grav": 1.0, "body_trigger": False, "lc_flags": 0, "mesh": -1}
# Large: 100 flat roots (capacity 45 -> smax 55; thumb floor(540*45/100) = 243;
# page step 45 < smax: clean pages AND clamps both witness). Small: 5 roots.
large = {"version": 3, "nodes": [node("N%03d" % i, "") for i in range(100)], "statics": [], "boxes": [], "name": "", "notes": "", "props": [], "anims": []}
with open(work + "/seed_bl.json", "w") as f:
    json.dump(large, f, separators=(",", ":"))
small = {"version": 3, "nodes": [node("N%02d" % i, "") for i in range(5)], "statics": [], "boxes": [], "name": "", "notes": "", "props": [], "anims": []}
with open(work + "/seed_bls.json", "w") as f:
    json.dump(small, f, separators=(",", ":"))
print("seed_bl.json (100 roots) + seed_bls.json (5 roots) written")
PYEOF
{ echo "save $WORK/runBlBase/BL_BASE"; } > "$WORK/bl_base.script"
{ echo "pointer 274 500"; echo "save $WORK/runBlPagedown/BL_PAGEDOWN"; } > "$WORK/bl_pagedown.script"
{ echo "pointer 274 500"; echo "pointer 274 560"; echo "save $WORK/runBlCap/BL_CAP"; } > "$WORK/bl_cap.script"
{ echo "pointer 274 500"; echo "pointer 274 560"; echo "pointer 274 100"; echo "save $WORK/runBlPageup/BL_PAGEUP"; } > "$WORK/bl_pageup.script"
{ echo "pointer 274 500"; echo "pointer 274 560"; echo "pointer 274 100"; echo "pointer 274 60"; echo "save $WORK/runBlFloor/BL_FLOOR"; } > "$WORK/bl_floor.script"
{ echo "pointer 274 500"; echo "scroll 100 300 192"; echo "save $WORK/runBlAcc/BL_ACC"; } > "$WORK/bl_acc.script"
{ echo "pointer 274 150"; echo "save $WORK/runBlThumb/BL_THUMB"; } > "$WORK/bl_thumb.script"
{ echo "pointer 274 560"; echo "pointer 274 560"; echo "save $WORK/runBlDbl/BL_DBL"; } > "$WORK/bl_dbl.script"
{ echo "save $WORK/runBlSmallCtrl/BL_SCTRL"; } > "$WORK/bl_small_ctrl.script"
{ echo "pointer 274 570"; echo "save $WORK/runBlSmallScroll/BL_SSCROLL"; } > "$WORK/bl_small_page.script"
{ echo "play"; echo "pointer 274 500"; echo "stop"; } > "$WORK/bl_playlock.script"
mkdir -p "$WORK/runBlBase" "$WORK/runBlPagedown" "$WORK/runBlCap" "$WORK/runBlPageup" "$WORK/runBlFloor" "$WORK/runBlAcc" "$WORK/runBlThumb" "$WORK/runBlDbl" "$WORK/runBlSmallCtrl" "$WORK/runBlSmallScroll" "$WORK/runBlPlaylock" "$WORK/runBlPagedown2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bl_base.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBlBase" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/blbase.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bl_pagedown.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBlPagedown" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/blpagedown.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bl_cap.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBlCap" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/blcap.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bl_pageup.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBlPageup" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/blpageup.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bl_floor.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBlFloor" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/blfloor.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bl_acc.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBlAcc" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/blacc.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bl_thumb.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBlThumb" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/blthumb.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bl_dbl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBlDbl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bldbl.out" 2>&1
# The small-page run EXPECTS the norow refusal (the fall-through witness) -
# non-strict (the J/BE idiom: expected refusals are the witnesses).
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bl_small_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBlSmallCtrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bls.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/blsmallctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bl_small_page.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBlSmallScroll" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bls.json" "$APP" > "$WORK/blsmallpage.out" 2>&1
# The play-lock run is NON-STRICT (the J/BE idiom): mid-play exemptions are the
# witnesses; strict mode would fail any unexpected refusal by design.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bl_playlock.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBlPlaylock" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" "$APP" > "$WORK/blplaylock.out" 2>&1
for f in blbase blpagedown blcap blpageup blfloor blacc blthumb bldbl blsmallctrl; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario BL $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
grep -q "^\[se] checks green" "$WORK/blsmallpage.out" || { echo "FAIL: scenario BL small-page not green"; tail -5 "$WORK/blsmallpage.out"; exit 1; }
grep -q "^\[se] checks green" "$WORK/blplaylock.out" || { echo "FAIL: scenario BL playlock not green"; tail -5 "$WORK/blplaylock.out"; exit 1; }
# --- MARKER WITNESSES ---
# PAGE-DOWN: one viewport (45 rows) from the top, cap printed.
grep -q "^\[se] page tree=45 max=55" "$WORK/blpagedown.out" || { echo "FAIL: BL page-down marker missing"; exit 1; }
# CAP CLAMP: the second page clamps at smax.
grep -q "^\[se] page tree=45 max=55" "$WORK/blcap.out" || { echo "FAIL: BL cap first-page marker missing"; exit 1; }
grep -q "^\[se] page tree=55 max=55" "$WORK/blcap.out" || { echo "FAIL: BL cap marker missing"; exit 1; }
# PAGE-UP PARTIAL: 55 - 45 = 10 (the partial-page remainder).
grep -q "^\[se] page tree=10 max=55" "$WORK/blpageup.out" || { echo "FAIL: BL page-up partial marker missing"; exit 1; }
# FLOOR CLAMP: 10 - 45 floors at 0.
grep -q "^\[se] page tree=0 max=55" "$WORK/blfloor.out" || { echo "FAIL: BL floor marker missing"; exit 1; }
# ACCUMULATOR MIRROR: the wheel continues from the PAGED offset (46, not 1).
grep -q "^\[se] page tree=45 max=55" "$WORK/blacc.out" || { echo "FAIL: BL acc page marker missing"; exit 1; }
grep -q "^\[se] scroll tree=46 max=55" "$WORK/blacc.out" || { echo "FAIL: BL acc mirror marker missing (wheel snapped back?)"; exit 1; }
# THUMB FALL-THROUGH: the press over the thumb selects the row behind it.
grep -q "^\[se] click tree sel=8 row=8" "$WORK/blthumb.out" || { echo "FAIL: BL thumb fall-through marker missing"; exit 1; }
# DBLCLICK-TRACK: the pair's second press pages again (both presses intercepted).
grep -q "^\[se] page tree=45 max=55" "$WORK/bldbl.out" || { echo "FAIL: BL dblclick first-page marker missing"; exit 1; }
grep -q "^\[se] page tree=55 max=55" "$WORK/bldbl.out" || { echo "FAIL: BL dblclick second-page marker missing"; exit 1; }
grep -q "click tree sel=" "$WORK/bldbl.out" && { echo "FAIL: BL dblclick run leaked a row-select"; exit 1; }
# OVERFLOW GATE: the small-run click at the bar-x position misses every row
# (the fall-through to the row mapper, unchanged by part 33).
grep -q "refused op=click x=274 y=570 reason=norow" "$WORK/blsmallpage.out" || { echo "FAIL: BL small-page norow marker missing"; exit 1; }
# PLAY-LOCK: mid-play the track-band click pages under the exemption.
grep -q "^\[se] page tree=45 max=55" "$WORK/blplaylock.out" || { echo "FAIL: BL play-lock page marker missing (mid-play exempted?)"; exit 1; }
grep -q "refused op=pagetree" "$WORK/blplaylock.out" && { echo "FAIL: BL play-lock run refused a page act"; exit 1; }
# --- DOC NEUTRALITY (the page-step is a view op) ---
cmp "$WORK/runBlBase/BL_BASE" "$WORK/runBlPagedown/BL_PAGEDOWN" || { echo "FAIL: BL page-down mutated the doc"; exit 1; }
cmp "$WORK/runBlBase/BL_BASE" "$WORK/runBlCap/BL_CAP" || { echo "FAIL: BL cap run mutated the doc"; exit 1; }
cmp "$WORK/runBlBase/BL_BASE" "$WORK/runBlPageup/BL_PAGEUP" || { echo "FAIL: BL page-up run mutated the doc"; exit 1; }
cmp "$WORK/runBlBase/BL_BASE" "$WORK/runBlFloor/BL_FLOOR" || { echo "FAIL: BL floor run mutated the doc"; exit 1; }
cmp "$WORK/runBlBase/BL_BASE" "$WORK/runBlAcc/BL_ACC" || { echo "FAIL: BL acc run mutated the doc"; exit 1; }
cmp "$WORK/runBlBase/BL_BASE" "$WORK/runBlThumb/BL_THUMB" || { echo "FAIL: BL thumb run mutated the doc"; exit 1; }
cmp "$WORK/runBlBase/BL_BASE" "$WORK/runBlDbl/BL_DBL" || { echo "FAIL: BL dblclick run mutated the doc"; exit 1; }
cmp "$WORK/runBlSmallCtrl/BL_SCTRL" "$WORK/runBlSmallScroll/BL_SSCROLL" || { echo "FAIL: BL small-page mutated the doc"; exit 1; }
# --- PIXEL PROBES ---
cat > "$WORK/bl_px.py" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    i = b + x * 3
    return (data[i + 2], data[i + 1], data[i])
THUMB = (95, 105, 125)
TRACK = (16, 17, 22)
base = read_bmp(work + "/runBlBase/scene_editor.bmp")
pagedown = read_bmp(work + "/runBlPagedown/scene_editor.bmp")
cap = read_bmp(work + "/runBlCap/scene_editor.bmp")
pageup = read_bmp(work + "/runBlPageup/scene_editor.bmp")
floor = read_bmp(work + "/runBlFloor/scene_editor.bmp")
acc = read_bmp(work + "/runBlAcc/scene_editor.bmp")
sctrl = read_bmp(work + "/runBlSmallCtrl/scene_editor.bmp")
sscroll = read_bmp(work + "/runBlSmallScroll/scene_editor.bmp")
# TOP POSITION (scroll = 0): thumb y 44..286 (243px), track y 287..583 (297px).
assert px(base, 274, 44) == THUMB, "BL: thumb missing at the band top (scroll=0)"
assert px(base, 274, 286) == THUMB, "BL: thumb bottom missing at y=286"
assert px(base, 274, 287) == TRACK, "BL: track missing below the thumb (scroll=0)"
assert px(base, 274, 583) == TRACK, "BL: track missing at the band bottom (scroll=0)"
nthb = sum(1 for y in range(44, 584) if px(base, 274, y) == THUMB)
ntrk = sum(1 for y in range(44, 584) if px(base, 274, y) == TRACK)
assert nthb == 243, "BL: thumb height wrong at scroll=0 (%d != 243)" % nthb
assert ntrk == 297, "BL: track height wrong at scroll=0 (%d != 297)" % ntrk
# FULL-COLUMN consistency: all six bar columns (272..277) carry the same thumb.
for xx in range(272, 278):
    c = sum(1 for y in range(44, 584) if px(base, xx, y) == THUMB)
    assert c == 243, "BL: bar column %d thumb count %d != 243" % (xx, c)
# PAGE-DOWN CONTINUITY (scroll = 45): the thumb top jumps 44 -> 287 EXACTLY
# (44 + 297*45/55) - the position-pinned probes (the R140/R142-R152 lesson).
assert px(pagedown, 274, 287) == THUMB, "BL: thumb did not land at y=287 (scroll=45)"
assert px(pagedown, 274, 286) == TRACK, "BL: track missing above the moved thumb"
assert px(pagedown, 274, 529) == THUMB, "BL: thumb bottom missing at y=529"
assert px(pagedown, 274, 530) == TRACK, "BL: track missing below the moved thumb"
# CAP CLAMP (scroll = 55): thumb bottom flush with the status line.
assert px(cap, 274, 341) == THUMB, "BL: thumb did not land at y=341 (scroll=55)"
assert px(cap, 274, 340) == TRACK, "BL: track missing above the bottom-flush thumb"
assert px(cap, 274, 583) == THUMB, "BL: thumb not flush with the status line"
# PAGE-UP PARTIAL (scroll = 10): thumb top 341 -> 98 (44 + 297*10/55).
assert px(pageup, 274, 98) == THUMB, "BL: thumb did not land at y=98 (scroll=10)"
assert px(pageup, 274, 97) == TRACK, "BL: track missing above the partial-page thumb"
assert px(pageup, 274, 340) == THUMB, "BL: thumb bottom missing at y=340"
assert px(pageup, 274, 341) == TRACK, "BL: track missing below the partial-page thumb"
# FLOOR CLAMP + RETURN-TO-TOP (scroll = 0): the top-pinned thumb is back.
assert px(floor, 274, 44) == THUMB, "BL: thumb did not return to the band top"
assert px(floor, 274, 286) == THUMB, "BL: returned thumb bottom missing at y=286"
assert px(floor, 274, 287) == TRACK, "BL: track missing below the returned thumb"
# ACCUMULATOR MIRROR (scroll = 46): thumb top 292 (44 + 297*46/55) - the wheel
# continued from the PAGED offset (the mirror witness's pixel half).
assert px(acc, 274, 292) == THUMB, "BL: thumb did not land at y=292 (scroll=46)"
assert px(acc, 274, 291) == TRACK, "BL: track missing above the acc thumb"
assert px(acc, 274, 534) == THUMB, "BL: acc thumb bottom missing at y=534"
assert px(acc, 274, 535) == TRACK, "BL: track missing below the acc thumb"
# CROSS-PANE GATE: the props band + the timeline band carry ZERO bar pixels in
# every overflow frame (the no-selection panes paint no bar).
for tag, t in (("base", base), ("pagedown", pagedown), ("cap", cap), ("pageup", pageup), ("floor", floor), ("acc", acc)):
    for yy in range(96, 584):
        for xx in range(624, 630):
            p = px(t, xx, yy)
            assert p != THUMB and p != TRACK, "BL: %s props band painted bar at (%d,%d)" % (tag, xx, yy)
    for yy in range(396, 550):
        for xx in range(952, 956):
            p = px(t, xx, yy)
            assert p != THUMB and p != TRACK, "BL: %s timeline band painted bar at (%d,%d)" % (tag, xx, yy)
# OVERFLOW GATE: the 5-root tree paints NO bar in either small run - zero
# THUMB/TRACK pixels ANYWHERE in the content band (y < 588 - the status
# band's plabel is path-dependent per the BB note), and the two frames are
# BYTE-IDENTICAL there (the small-run click refuses: max = 0 engages nothing).
for tag, t in (("ctrl", sctrl), ("page", sscroll)):
    for yy in range(0, 588):
        for xx in range(0, 960):
            p = px(t, xx, yy)
            assert p != THUMB and p != TRACK, "BL: small %s painted bar colors at (%d,%d)" % (tag, xx, yy)
for yy in range(0, 588):
    for xx in range(0, 960):
        assert px(sctrl, xx, yy) == px(sscroll, xx, yy), \
            "BL: small-run click changed the content frame at (%d,%d)" % (xx, yy)
print("bl px ok (thumb 243px top-pinned at scroll=0 across all 6 columns, page-down to y=287, cap-flush y=341, partial-page-up y=98, return-to-top y=44, acc-mirror y=292; props+timeline bands bar-free (cross-pane gate); small-seed bar-free + content frames identical)")
PYEOF
python3 "$WORK/bl_px.py" "$WORK"
BLP_RC=$?
set -e
[ "$BLP_RC" = "0" ] || { echo "FAIL: scenario BL pixel probe"; exit 1; }
# DETERMINISM: the bl_pagedown rerun byte-identical.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bl_pagedown.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBlPagedown2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/blpagedown2.out" 2>&1
cmp "$WORK/runBlPagedown/scene_editor.bmp" "$WORK/runBlPagedown2/scene_editor.bmp" || { echo "FAIL: scenario BL BMP not deterministic across runs"; exit 1; }
echo "scenario BL green (tree-pane track-band page-step: page-down one viewport (thumb 44->287), cap clamp (y=341 bottom-flush), partial page-up (y=98), floor clamp + return-to-top, accumulator mirror (wheel continues 45->46), thumb fall-through (sel=8 row=8), dblclick-track pages twice (45->55, no select leak), small-seed bar-free + content frames identical (norow fall-through), cross-pane gates, mid-play exemption, doc-neutral on every run, deterministic)"

# ---------------------------------------------------------------
# Scenario BM (Arc D deepening part 33): TIMELINE-PANE TRACK-BAND PAGE-STEP -
# the gap list's post-R152 candidate's second pane. THE DESIGN mirrors BL's
# tree decisions verbatim (R152's falsified-horizontal finding stands: the
# timeline scroll IS vertical - tl_scroll names the first visible track ROW):
# (a) HIT GEOMETRY - se_tl_sb_band_at (the generic se_sb_band_at over the
# SAME se_tl_sb_x / se_tl_thumb_h / se_tl_thumb_y getters the R152 paint
# rides, MIRRORING the paint gate: tracks > SE_TL_MAX_ROWS AND tl_w >=
# SE_TL_SB_W + 2 AND track_h > 0; the UNCAPPED track count - the scroll-
# dispatch's measure) splits the painted track [396, 550) into ABOVE/THUMB/
# BELOW half-open bands. (b) PAGE-STEP = se_sb_page_rows(154, 22) = 7 rows -
# EXACTLY the paint cap. (c) THUMB FALLS THROUGH - a press over the thumb
# keeps seeking the timeline behind it byte-identically (the R152 passive
# decision; the bm_thumb run pins it). (d) INTERCEPTION - the CLICK router
# checks the band BEFORE the zone resolver (a track-band press pages instead
# of resolving the zone behind it; non-overflowing clips classify NONE - the
# bm_small_page run pins the nozone fall-through byte-identically). (e) ACT
# SHAPE - SE_APP_PAGE_TL, direction payload (0 = up, 1 = down); the dispatch
# jumps the offset through se_sb_page_offset and MIRRORS tl_acc (the bm_acc
# run witnesses it). PLAY-LOCK: pure view state - joins the exemption (the
# bm_playlock run pins mid-play paging). DOC NEUTRALITY: every run saves
# byte-identically (the seek/edit sub-actions of the fall-through are view
# state too). SEED: the BJ shape - 20-track clip (smax 13 -> thumb 53px;
# step 7 < smax: clean pages AND clamps both witness) + 5 props (the props
# pane must NOT overflow - the cross-pane gate witness). Small seed (3 tracks
# + 2 props) witnesses the overflow gate. WITNESSES:
#   - TOP POSITION (bm_base): at scroll = 0 the thumb occupies y 396..448
#     (53px) and the track the rest (101px) - position-pinned column probes
#     + exact pixel counts across ALL FOUR bar columns (952..955).
#   - PAGE-DOWN (bm_pagedown): one track-band click below the thumb (y=500)
#     pages DOWN: "page tl=7 max=13", thumb top 396 -> 450 EXACTLY
#     (396 + 101*7/13).
#   - CAP CLAMP (bm_cap): a second click below the moved thumb (y=540) pages
#     again and CLAMPS: "page tl=13 max=13", thumb bottom flush with the band
#     bottom (y 497..549).
#   - PAGE-UP PARTIAL (bm_pageup): from the cap, a click ABOVE the thumb
#     (y=400) pages UP: "page tl=6 max=13" (13 - 7 = 6), thumb top 497 ->
#     442 (396 + 101*6/13).
#   - FLOOR CLAMP + RETURN-TO-TOP (bm_floor): a fourth click above the moved
#     thumb (y=420, still ABOVE at scroll=6: thumb [442, 495)) floors at 0:
#     "page tl=0 max=13", the frame returns to the top-pinned thumb.
#   - ACCUMULATOR MIRROR (bm_acc): page down to 7 THEN one wheel-down:
#     "scroll tl=8 max=13" (NOT 1), thumb top 458 (396 + 101*8/13).
#   - THUMB FALL-THROUGH (bm_thumb): a click ON the thumb (y=420, scroll=0)
#     falls through to the zone resolver: "click timeline x=953 y=420 t=2"
#     (the seek behind the bar - the passive decision stands).
#   - OVERFLOW GATE (bm_small_ctrl vs bm_small_page): the 3-track clip paints
#     NO bar - zero THUMB/TRACK pixels ANYWHERE in the content band (y < 588)
#     in BOTH runs, and the two frames are BYTE-IDENTICAL there (the small-run
#     click at the bar-x position refuses nozone - the fall-through to the
#     zone resolver, unchanged by part 33).
#   - CROSS-PANE GATE: the tree band (x 272..277) + the props band
#     (x 624..629) carry ZERO bar pixels in every overflow frame (the 1-node
#     tree + 5-prop column do not overflow).
#   - PLAY-LOCK (bm_playlock): a mid-play track-band click pages under the
#     exemption (zero "refused op=pagetl" markers).
#   - DOC NEUTRALITY + DETERMINISM: every run saves byte-identically; the
#     bm_pagedown rerun is byte-identical.
# TEETH (mutation targets, verified red-then-reverted): (1) disable the
#   timeline interception -> bm_pagedown fires (NO "page tl=7" marker; the
#   click falls through to the zone resolver - a seek at x=953 - and the
#   thumb never moves); (2) break the page-step size (step = track_h instead
#   of floor(track_h/row_h)) -> bm_pagedown fires ("page tl=13" instead of 7
#   - the clamp swallows the whole page); (3) drop the tl_acc mirror ->
#   bm_acc fires ("scroll tl=1" instead of 8). Restore -> green.
# ---------------------------------------------------------------
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
def skey(t, v):
    return {"t": t, "v": v}
def node(name, parent):
    return {"name": name, "parent": parent, "px": 0.0, "py": 0.0, "pz": 0.0, "qx": 0.0, "qy": 0.0, "qz": 0.0, "qw": 1.0, "has_body": False, "body_half": 0.5, "body_grav": 1.0, "body_trigger": False, "lc_flags": 0, "mesh": -1}
# The BJ shape: 20 tracks (smax 13; thumb floor(154*7/20) = 53; step 7 < smax)
# + 5 props (the props pane must NOT overflow - the cross-pane gate witness).
channels = ["px", "py", "pz"]
tracks = [{"channel": channels[i % 3], "keys": [skey(0.0, 0.0), skey(2.0, float(i))], "qkeys": []} for i in range(20)]
props = [{"node": 0, "key": "p%d" % i, "value": float(i)} for i in range(5)]
doc = {"version": 3, "nodes": [node("A", "")], "statics": [], "boxes": [], "name": "", "notes": "", "props": props,
       "anims": [{"node": "A", "name": "walk", "duration": 2.0, "is_loop": False, "tracks": tracks}]}
with open(work + "/seed_bm.json", "w") as f:
    json.dump(doc, f, separators=(",", ":"))
# Small seed: 3 tracks (at the cap: smax = 0) + 2 props (no overflow).
stracks = [{"channel": c, "keys": [skey(0.0, 0.0)], "qkeys": []} for c in channels]
sprops = [{"node": 0, "key": "p%d" % i, "value": float(i)} for i in range(2)]
sdoc = {"version": 3, "nodes": [node("A", "")], "statics": [], "boxes": [], "name": "", "notes": "", "props": sprops,
        "anims": [{"node": "A", "name": "walk", "duration": 2.0, "is_loop": False, "tracks": stracks}]}
with open(work + "/seed_bms30.json", "w") as f:
    json.dump(sdoc, f, separators=(",", ":"))
print("seed_bm.json (20-track clip + 5 props) + seed_bms30.json (3 tracks + 2 props) written")
PYEOF
{ echo "select 0"; echo "save $WORK/runBmBase/BM_BASE"; } > "$WORK/bm_base.script"
{ echo "select 0"; echo "pointer 953 500"; echo "save $WORK/runBmPagedown/BM_PAGEDOWN"; } > "$WORK/bm_pagedown.script"
{ echo "select 0"; echo "pointer 953 500"; echo "pointer 953 540"; echo "save $WORK/runBmCap/BM_CAP"; } > "$WORK/bm_cap.script"
{ echo "select 0"; echo "pointer 953 500"; echo "pointer 953 540"; echo "pointer 953 400"; echo "save $WORK/runBmPageup/BM_PAGEUP"; } > "$WORK/bm_pageup.script"
{ echo "select 0"; echo "pointer 953 500"; echo "pointer 953 540"; echo "pointer 953 400"; echo "pointer 953 420"; echo "save $WORK/runBmFloor/BM_FLOOR"; } > "$WORK/bm_floor.script"
{ echo "select 0"; echo "pointer 953 500"; echo "scroll 800 400 352"; echo "save $WORK/runBmAcc/BM_ACC"; } > "$WORK/bm_acc.script"
{ echo "select 0"; echo "pointer 953 420"; echo "save $WORK/runBmThumb/BM_THUMB"; } > "$WORK/bm_thumb.script"
{ echo "select 0"; echo "save $WORK/runBmSmallCtrl/BM_SCTRL"; } > "$WORK/bm_small_ctrl.script"
{ echo "select 0"; echo "pointer 953 380"; echo "save $WORK/runBmSmallScroll/BM_SSCROLL"; } > "$WORK/bm_small_page.script"
{ echo "select 0"; echo "play"; echo "pointer 953 500"; echo "stop"; } > "$WORK/bm_playlock.script"
mkdir -p "$WORK/runBmBase" "$WORK/runBmPagedown" "$WORK/runBmCap" "$WORK/runBmPageup" "$WORK/runBmFloor" "$WORK/runBmAcc" "$WORK/runBmThumb" "$WORK/runBmSmallCtrl" "$WORK/runBmSmallScroll" "$WORK/runBmPlaylock" "$WORK/runBmPagedown2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bm_base.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBmBase" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bm.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bmbase.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bm_pagedown.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBmPagedown" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bm.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bmpagedown.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bm_cap.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBmCap" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bm.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bmcappage.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bm_pageup.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBmPageup" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bm.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bmpageup.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bm_floor.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBmFloor" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bm.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bmfloor.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bm_acc.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBmAcc" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bm.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bmacc.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bm_thumb.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBmThumb" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bm.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bmthumb.out" 2>&1
# The small-page run EXPECTS the nozone refusal (the fall-through witness) -
# non-strict (the J/BE idiom: expected refusals are the witnesses).
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bm_small_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBmSmallCtrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bms30.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bmsmallctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bm_small_page.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBmSmallScroll" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bms30.json" "$APP" > "$WORK/bmsmallpage.out" 2>&1
# The play-lock run is NON-STRICT (the J/BE idiom).
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bm_playlock.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBmPlaylock" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bm.json" "$APP" > "$WORK/bmplaylock.out" 2>&1
for f in bmbase bmpagedown bmcappage bmpageup bmfloor bmacc bmthumb bmsmallctrl; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario BM $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
grep -q "^\[se] checks green" "$WORK/bmsmallpage.out" || { echo "FAIL: scenario BM small-page not green"; tail -5 "$WORK/bmsmallpage.out"; exit 1; }
grep -q "^\[se] checks green" "$WORK/bmplaylock.out" || { echo "FAIL: scenario BM playlock not green"; tail -5 "$WORK/bmplaylock.out"; exit 1; }
# --- MARKER WITNESSES ---
# PAGE-DOWN: one viewport (7 rows) from the top, cap printed.
grep -q "^\[se] page tl=7 max=13" "$WORK/bmpagedown.out" || { echo "FAIL: BM page-down marker missing"; exit 1; }
# CAP CLAMP: the second page clamps at smax.
grep -q "^\[se] page tl=7 max=13" "$WORK/bmcappage.out" || { echo "FAIL: BM cap first-page marker missing"; exit 1; }
grep -q "^\[se] page tl=13 max=13" "$WORK/bmcappage.out" || { echo "FAIL: BM cap marker missing"; exit 1; }
# PAGE-UP PARTIAL: 13 - 7 = 6 (the partial-page remainder).
grep -q "^\[se] page tl=6 max=13" "$WORK/bmpageup.out" || { echo "FAIL: BM page-up partial marker missing"; exit 1; }
# FLOOR CLAMP: 6 - 7 floors at 0.
grep -q "^\[se] page tl=0 max=13" "$WORK/bmfloor.out" || { echo "FAIL: BM floor marker missing"; exit 1; }
# ACCUMULATOR MIRROR: the wheel continues from the PAGED offset (8, not 1).
grep -q "^\[se] page tl=7 max=13" "$WORK/bmacc.out" || { echo "FAIL: BM acc page marker missing"; exit 1; }
grep -q "^\[se] scroll tl=8 max=13" "$WORK/bmacc.out" || { echo "FAIL: BM acc mirror marker missing (wheel snapped back?)"; exit 1; }
# THUMB FALL-THROUGH: the press over the thumb seeks the timeline behind it.
grep -q "^\[se] click timeline x=953 y=420" "$WORK/bmthumb.out" || { echo "FAIL: BM thumb fall-through marker missing"; exit 1; }
# OVERFLOW GATE: the small-run click at the bar-x position refuses nozone
# (the fall-through to the zone resolver, unchanged by part 33).
grep -q "refused op=click x=953 y=380 pane=timeline reason=nozone" "$WORK/bmsmallpage.out" || { echo "FAIL: BM small-page nozone marker missing"; exit 1; }
# PLAY-LOCK: mid-play the track-band click pages under the exemption.
grep -q "^\[se] page tl=7 max=13" "$WORK/bmplaylock.out" || { echo "FAIL: BM play-lock page marker missing (mid-play exempted?)"; exit 1; }
grep -q "refused op=pagetl" "$WORK/bmplaylock.out" && { echo "FAIL: BM play-lock run refused a page act"; exit 1; }
# --- DOC NEUTRALITY (the page-step is a view op; the seek is view state) ---
cmp "$WORK/runBmBase/BM_BASE" "$WORK/runBmPagedown/BM_PAGEDOWN" || { echo "FAIL: BM page-down mutated the doc"; exit 1; }
cmp "$WORK/runBmBase/BM_BASE" "$WORK/runBmCap/BM_CAP" || { echo "FAIL: BM cap run mutated the doc"; exit 1; }
cmp "$WORK/runBmBase/BM_BASE" "$WORK/runBmPageup/BM_PAGEUP" || { echo "FAIL: BM page-up run mutated the doc"; exit 1; }
cmp "$WORK/runBmBase/BM_BASE" "$WORK/runBmFloor/BM_FLOOR" || { echo "FAIL: BM floor run mutated the doc"; exit 1; }
cmp "$WORK/runBmBase/BM_BASE" "$WORK/runBmAcc/BM_ACC" || { echo "FAIL: BM acc run mutated the doc"; exit 1; }
cmp "$WORK/runBmBase/BM_BASE" "$WORK/runBmThumb/BM_THUMB" || { echo "FAIL: BM thumb run mutated the doc"; exit 1; }
cmp "$WORK/runBmSmallCtrl/BM_SCTRL" "$WORK/runBmSmallScroll/BM_SSCROLL" || { echo "FAIL: BM small-page mutated the doc"; exit 1; }
# --- PIXEL PROBES ---
cat > "$WORK/bm_px.py" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    i = b + x * 3
    return (data[i + 2], data[i + 1], data[i])
THUMB = (95, 105, 125)
TRACK = (16, 17, 22)
base = read_bmp(work + "/runBmBase/scene_editor.bmp")
pagedown = read_bmp(work + "/runBmPagedown/scene_editor.bmp")
cap = read_bmp(work + "/runBmCap/scene_editor.bmp")
pageup = read_bmp(work + "/runBmPageup/scene_editor.bmp")
floor = read_bmp(work + "/runBmFloor/scene_editor.bmp")
acc = read_bmp(work + "/runBmAcc/scene_editor.bmp")
sctrl = read_bmp(work + "/runBmSmallCtrl/scene_editor.bmp")
sscroll = read_bmp(work + "/runBmSmallScroll/scene_editor.bmp")
# TOP POSITION (scroll = 0): thumb y 396..448 (53px), track y 449..549 (101px).
assert px(base, 953, 396) == THUMB, "BM: thumb missing at the band top (scroll=0)"
assert px(base, 953, 448) == THUMB, "BM: thumb bottom missing at y=448"
assert px(base, 953, 449) == TRACK, "BM: track missing below the thumb (scroll=0)"
assert px(base, 953, 549) == TRACK, "BM: track missing at the band bottom (scroll=0)"
nthb = sum(1 for y in range(396, 550) if px(base, 953, y) == THUMB)
ntrk = sum(1 for y in range(396, 550) if px(base, 953, y) == TRACK)
assert nthb == 53, "BM: thumb height wrong at scroll=0 (%d != 53)" % nthb
assert ntrk == 101, "BM: track height wrong at scroll=0 (%d != 101)" % ntrk
# FULL-COLUMN consistency: all four bar columns (952..955) carry the same thumb.
for xx in range(952, 956):
    c = sum(1 for y in range(396, 550) if px(base, xx, y) == THUMB)
    assert c == 53, "BM: bar column %d thumb count %d != 53" % (xx, c)
# PAGE-DOWN CONTINUITY (scroll = 7): the thumb top jumps 396 -> 450 EXACTLY
# (396 + 101*7/13) - the position-pinned probes (the R140/R142-R152 lesson).
assert px(pagedown, 953, 450) == THUMB, "BM: thumb did not land at y=450 (scroll=7)"
assert px(pagedown, 953, 449) == TRACK, "BM: track missing above the moved thumb"
assert px(pagedown, 953, 502) == THUMB, "BM: thumb bottom missing at y=502"
assert px(pagedown, 953, 503) == TRACK, "BM: track missing below the moved thumb"
# CAP CLAMP (scroll = 13): thumb bottom flush with the band bottom.
assert px(cap, 953, 497) == THUMB, "BM: thumb did not land at y=497 (scroll=13)"
assert px(cap, 953, 496) == TRACK, "BM: track missing above the bottom-flush thumb"
assert px(cap, 953, 549) == THUMB, "BM: thumb not flush with the band bottom"
# PAGE-UP PARTIAL (scroll = 6): thumb top 497 -> 442 (396 + 101*6/13).
assert px(pageup, 953, 442) == THUMB, "BM: thumb did not land at y=442 (scroll=6)"
assert px(pageup, 953, 441) == TRACK, "BM: track missing above the partial-page thumb"
assert px(pageup, 953, 494) == THUMB, "BM: thumb bottom missing at y=494"
assert px(pageup, 953, 495) == TRACK, "BM: track missing below the partial-page thumb"
# FLOOR CLAMP + RETURN-TO-TOP (scroll = 0): the top-pinned thumb is back.
assert px(floor, 953, 396) == THUMB, "BM: thumb did not return to the band top"
assert px(floor, 953, 448) == THUMB, "BM: returned thumb bottom missing at y=448"
assert px(floor, 953, 449) == TRACK, "BM: track missing below the returned thumb"
# ACCUMULATOR MIRROR (scroll = 8): thumb top 458 (396 + 101*8/13) - the wheel
# continued from the PAGED offset (the mirror witness's pixel half).
assert px(acc, 953, 458) == THUMB, "BM: thumb did not land at y=458 (scroll=8)"
assert px(acc, 953, 457) == TRACK, "BM: track missing above the acc thumb"
assert px(acc, 953, 510) == THUMB, "BM: acc thumb bottom missing at y=510"
assert px(acc, 953, 511) == TRACK, "BM: track missing below the acc thumb"
# CROSS-PANE GATE: the tree band + the props band carry ZERO bar pixels in
# every overflow frame (the 1-node tree + 5-prop column do not overflow).
for tag, t in (("base", base), ("pagedown", pagedown), ("cap", cap), ("pageup", pageup), ("floor", floor), ("acc", acc)):
    for yy in range(44, 584):
        for xx in range(272, 278):
            p = px(t, xx, yy)
            assert p != THUMB and p != TRACK, "BM: %s tree band painted bar at (%d,%d)" % (tag, xx, yy)
    for yy in range(96, 584):
        for xx in range(624, 630):
            p = px(t, xx, yy)
            assert p != THUMB and p != TRACK, "BM: %s props band painted bar at (%d,%d)" % (tag, xx, yy)
# OVERFLOW GATE: the 3-track clip paints NO bar in either small run - zero
# THUMB/TRACK pixels ANYWHERE in the content band (y < 588 - the status
# band's plabel is path-dependent per the BB note), and the two frames are
# BYTE-IDENTICAL there (the small-run click refuses: max = 0 engages nothing).
for tag, t in (("ctrl", sctrl), ("page", sscroll)):
    for yy in range(0, 588):
        for xx in range(0, 960):
            p = px(t, xx, yy)
            assert p != THUMB and p != TRACK, "BM: small %s painted bar colors at (%d,%d)" % (tag, xx, yy)
for yy in range(0, 588):
    for xx in range(0, 960):
        assert px(sctrl, xx, yy) == px(sscroll, xx, yy), \
            "BM: small-run click changed the content frame at (%d,%d)" % (xx, yy)
print("bm px ok (thumb 53px top-pinned at scroll=0 across all 4 columns, page-down to y=450, cap-flush y=497, partial-page-up y=442, return-to-top y=396, acc-mirror y=458; tree+props bands bar-free (cross-pane gate); small-seed bar-free + content frames identical)")
PYEOF
python3 "$WORK/bm_px.py" "$WORK"
BMP_RC=$?
set -e
[ "$BMP_RC" = "0" ] || { echo "FAIL: scenario BM pixel probe"; exit 1; }
# DETERMINISM: the bm_pagedown rerun byte-identical.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bm_pagedown.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBmPagedown2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bm.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bmpagedown2.out" 2>&1
cmp "$WORK/runBmPagedown/scene_editor.bmp" "$WORK/runBmPagedown2/scene_editor.bmp" || { echo "FAIL: scenario BM BMP not deterministic across runs"; exit 1; }
echo "scenario BM green (timeline-pane track-band page-step: page-down one viewport (thumb 396->450), cap clamp (y=497 bottom-flush), partial page-up (y=442), floor clamp + return-to-top, accumulator mirror (wheel continues 7->8), thumb fall-through (seek t=2), small-seed bar-free + content frames identical (nozone fall-through), cross-pane gates, mid-play exemption, doc-neutral on every run, deterministic)"

# ---------------------------------------------------------------
# Scenario BN (Arc D deepening part 33): PROPS-PANE TRACK-BAND PAGE-STEP -
# the gap list's post-R152 candidate's third pane. THE DESIGN mirrors BL/BM's
# decisions verbatim (R152 established the props scroll IS vertical - the
# content column shifts up by scroll * PROP_ROW_H as ONE column): (a) HIT
# GEOMETRY - se_props_sb_band_at (the generic se_sb_band_at over the SAME
# se_props_sb_x / se_props_thumb_h / se_props_thumb_y getters the R152 paint
# rides, MIRRORING the paint gate: se_prop_scroll_max > 0 - the partial-row
# corner included - AND prop_w >= SE_TREE_SB_W + 2) splits the painted track
# [96, 584) into ABOVE/THUMB/BELOW half-open bands. (b) PAGE-STEP =
# se_sb_page_rows(488, 14) = 34 rows - the conservative whole-row floor
# (34.857; the 12px partial-row remainder stays unstepped). (c) THUMB FALLS
# THROUGH - a press over the thumb keeps opening the field editor behind it
# byte-identically (the R152 passive decision; the bn_thumb run pins it).
# (d) INTERCEPTION - the CLICK router checks the band BEFORE the field mapper
# (a track-band press pages instead of opening the editor; non-overflowing
# columns classify NONE - the bn_small_page run pins the norow fall-through
# byte-identically). (e) ACT SHAPE - SE_APP_PAGE_PROPS, direction payload
# (0 = up, 1 = down); the dispatch jumps the offset through se_sb_page_offset
# and MIRRORS prop_acc (the bn_acc run witnesses it). PLAY-LOCK: pure view
# state - joins the exemption (the bn_playlock run pins mid-play paging).
# DOC NEUTRALITY: every run saves byte-identically (the edit-open sub-action
# of the fall-through mutates nothing until a commit). SEED: the BK shape
# extended - 3 tracks (at the cap: the timeline pane must NOT overflow - the
# cross-pane gate witness) + 60 props (smax 38 -> thumb 231px; step 34 < smax:
# clean pages AND clamps both witness). Small seed (3 tracks + 2 props)
# witnesses the overflow gate. WITNESSES:
#   - TOP POSITION (bn_base): at scroll = 0 the thumb occupies y 96..326
#     (231px) and the track the rest (257px) - position-pinned column probes
#     + exact pixel counts across ALL SIX bar columns (624..629).
#   - PAGE-DOWN (bn_pagedown): one track-band click below the thumb (y=400)
#     pages DOWN: "page props=34 max=38", thumb top 96 -> 325 EXACTLY
#     (96 + 257*34/38).
#   - CAP CLAMP (bn_cap): a second click below the moved thumb (y=570) pages
#     again and CLAMPS: "page props=38 max=38", thumb bottom flush with the
#     status line (y 353..583).
#   - PAGE-UP PARTIAL (bn_pageup): from the cap, a click ABOVE the thumb
#     (y=200) pages UP: "page props=4 max=38" (38 - 34 = 4, the partial-page
#     remainder), thumb top 353 -> 123 (96 + 257*4/38).
#   - FLOOR CLAMP + RETURN-TO-TOP (bn_floor): a fourth click above the moved
#     thumb (y=100, still ABOVE at scroll=4: thumb [123, 354)) floors at 0:
#     "page props=0 max=38", the frame returns to the top-pinned thumb.
#   - ACCUMULATOR MIRROR (bn_acc): page down to 34 THEN one wheel-down:
#     "scroll props=35 max=38" (NOT 1), thumb top 332 (96 + 257*35/38).
#   - THUMB FALL-THROUGH (bn_thumb): a click ON the thumb (y=200, scroll=0)
#     falls through to the field mapper: "click props row=7 field=body_half"
#     (the edit-open behind the bar - the passive decision stands).
#   - OVERFLOW GATE (bn_small_ctrl vs bn_small_page): the 2-prop column paints
#     NO bar - zero THUMB/TRACK pixels ANYWHERE in the content band (y < 588)
#     in BOTH runs, and the two frames are BYTE-IDENTICAL there (the small-run
#     click at the bar-x position misses every field row: "refused ...
#     reason=norow" - the fall-through to the field mapper, unchanged).
#   - CROSS-PANE GATE: the timeline band (x 952..955) + the tree band
#     (x 272..277) carry ZERO bar pixels in every overflow frame (the 3-track
#     clip + 1-node tree do not overflow).
#   - PLAY-LOCK (bn_playlock): a mid-play track-band click pages under the
#     exemption (zero "refused op=pageprops" markers).
#   - DOC NEUTRALITY + DETERMINISM: every run saves byte-identically; the
#     bn_pagedown rerun is byte-identical.
# TEETH (mutation targets, verified red-then-reverted): (1) disable the props
#   interception -> bn_pagedown fires (NO "page props=34" marker; the click
#   falls through to the field mapper - row 21 opens the editor - and the
#   thumb never moves); (2) break the page-step size (step = track_h instead
#   of floor(track_h/row_h)) -> bn_pagedown fires ("page props=38" instead of
#   34 - the clamp swallows the whole page); (3) drop the prop_acc mirror ->
#   bn_acc fires ("scroll props=1" instead of 35). Restore -> green.
# ---------------------------------------------------------------
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
def skey(t, v):
    return {"t": t, "v": v}
def node(name, parent):
    return {"name": name, "parent": parent, "px": 0.0, "py": 0.0, "pz": 0.0, "qx": 0.0, "qy": 0.0, "qz": 0.0, "qw": 1.0, "has_body": False, "body_half": 0.5, "body_grav": 1.0, "body_trigger": False, "lc_flags": 0, "mesh": -1}
# The BK shape extended: 3 tracks (at the cap: the timeline pane must NOT
# overflow - the cross-pane gate witness) + 60 props (smax 38; thumb
# floor(488^2/1030) = 231; step 34 < smax: clean pages AND clamps witness).
channels = ["px", "py", "pz"]
tracks = [{"channel": c, "keys": [skey(0.0, 0.0)], "qkeys": []} for c in channels]
props = [{"node": 0, "key": "p%d" % i, "value": float(i)} for i in range(60)]
doc = {"version": 3, "nodes": [node("A", "")], "statics": [], "boxes": [], "name": "", "notes": "", "props": props,
       "anims": [{"node": "A", "name": "walk", "duration": 2.0, "is_loop": False, "tracks": tracks}]}
with open(work + "/seed_bn.json", "w") as f:
    json.dump(doc, f, separators=(",", ":"))
# Small seed: 3 tracks + 2 props (no overflow on either pane - the BK shape).
sprops = [{"node": 0, "key": "p%d" % i, "value": float(i)} for i in range(2)]
sdoc = {"version": 3, "nodes": [node("A", "")], "statics": [], "boxes": [], "name": "", "notes": "", "props": sprops,
        "anims": [{"node": "A", "name": "walk", "duration": 2.0, "is_loop": False, "tracks": tracks}]}
with open(work + "/seed_bns30.json", "w") as f:
    json.dump(sdoc, f, separators=(",", ":"))
print("seed_bn.json (3-track clip + 60 props) + seed_bns30.json (3 tracks + 2 props) written")
PYEOF
{ echo "select 0"; echo "save $WORK/runBnBase/BN_BASE"; } > "$WORK/bn_base.script"
{ echo "select 0"; echo "pointer 626 400"; echo "save $WORK/runBnPagedown/BN_PAGEDOWN"; } > "$WORK/bn_pagedown.script"
{ echo "select 0"; echo "pointer 626 400"; echo "pointer 626 570"; echo "save $WORK/runBnCap/BN_CAP"; } > "$WORK/bn_cap.script"
{ echo "select 0"; echo "pointer 626 400"; echo "pointer 626 570"; echo "pointer 626 200"; echo "save $WORK/runBnPageup/BN_PAGEUP"; } > "$WORK/bn_pageup.script"
{ echo "select 0"; echo "pointer 626 400"; echo "pointer 626 570"; echo "pointer 626 200"; echo "pointer 626 100"; echo "save $WORK/runBnFloor/BN_FLOOR"; } > "$WORK/bn_floor.script"
{ echo "select 0"; echo "pointer 626 400"; echo "scroll 400 300 224"; echo "save $WORK/runBnAcc/BN_ACC"; } > "$WORK/bn_acc.script"
{ echo "select 0"; echo "pointer 626 200"; echo "save $WORK/runBnThumb/BN_THUMB"; } > "$WORK/bn_thumb.script"
{ echo "select 0"; echo "save $WORK/runBnSmallCtrl/BN_SCTRL"; } > "$WORK/bn_small_ctrl.script"
{ echo "select 0"; echo "pointer 626 500"; echo "save $WORK/runBnSmallScroll/BN_SSCROLL"; } > "$WORK/bn_small_page.script"
{ echo "select 0"; echo "play"; echo "pointer 626 400"; echo "stop"; } > "$WORK/bn_playlock.script"
mkdir -p "$WORK/runBnBase" "$WORK/runBnPagedown" "$WORK/runBnCap" "$WORK/runBnPageup" "$WORK/runBnFloor" "$WORK/runBnAcc" "$WORK/runBnThumb" "$WORK/runBnSmallCtrl" "$WORK/runBnSmallScroll" "$WORK/runBnPlaylock" "$WORK/runBnPagedown2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bn_base.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBnBase" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bn.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bnbase.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bn_pagedown.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBnPagedown" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bn.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bnpagedown.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bn_cap.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBnCap" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bn.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bncap.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bn_pageup.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBnPageup" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bn.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bnpageup.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bn_floor.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBnFloor" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bn.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bnfloor.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bn_acc.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBnAcc" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bn.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bnacc.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bn_thumb.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBnThumb" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bn.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bnthumb.out" 2>&1
# The small-page run EXPECTS the norow refusal (the fall-through witness) -
# non-strict (the J/BE idiom: expected refusals are the witnesses).
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bn_small_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBnSmallCtrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bns30.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bnsmallctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bn_small_page.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBnSmallScroll" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bns30.json" "$APP" > "$WORK/bnsmallpage.out" 2>&1
# The play-lock run is NON-STRICT (the J/BE idiom).
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bn_playlock.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBnPlaylock" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bn.json" "$APP" > "$WORK/bnplaylock.out" 2>&1
for f in bnbase bnpagedown bncap bnpageup bnfloor bnacc bnthumb bnsmallctrl; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario BN $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
grep -q "^\[se] checks green" "$WORK/bnsmallpage.out" || { echo "FAIL: scenario BN small-page not green"; tail -5 "$WORK/bnsmallpage.out"; exit 1; }
grep -q "^\[se] checks green" "$WORK/bnplaylock.out" || { echo "FAIL: scenario BN playlock not green"; tail -5 "$WORK/bnplaylock.out"; exit 1; }
# --- MARKER WITNESSES ---
# PAGE-DOWN: one viewport (34 rows) from the top, cap printed.
grep -q "^\[se] page props=34 max=38" "$WORK/bnpagedown.out" || { echo "FAIL: BN page-down marker missing"; exit 1; }
# CAP CLAMP: the second page clamps at smax.
grep -q "^\[se] page props=34 max=38" "$WORK/bncap.out" || { echo "FAIL: BN cap first-page marker missing"; exit 1; }
grep -q "^\[se] page props=38 max=38" "$WORK/bncap.out" || { echo "FAIL: BN cap marker missing"; exit 1; }
# PAGE-UP PARTIAL: 38 - 34 = 4 (the partial-page remainder).
grep -q "^\[se] page props=4 max=38" "$WORK/bnpageup.out" || { echo "FAIL: BN page-up partial marker missing"; exit 1; }
# FLOOR CLAMP: 4 - 34 floors at 0.
grep -q "^\[se] page props=0 max=38" "$WORK/bnfloor.out" || { echo "FAIL: BN floor marker missing"; exit 1; }
# ACCUMULATOR MIRROR: the wheel continues from the PAGED offset (35, not 1).
grep -q "^\[se] page props=34 max=38" "$WORK/bnacc.out" || { echo "FAIL: BN acc page marker missing"; exit 1; }
grep -q "^\[se] scroll props=35 max=38" "$WORK/bnacc.out" || { echo "FAIL: BN acc mirror marker missing (wheel snapped back?)"; exit 1; }
# THUMB FALL-THROUGH: the press over the thumb opens the field editor behind it.
grep -q "^\[se] click props row=7 field=body_half" "$WORK/bnthumb.out" || { echo "FAIL: BN thumb fall-through marker missing"; exit 1; }
# OVERFLOW GATE: the small-run click at the bar-x position misses every field
# row (the fall-through to the field mapper, unchanged by part 33).
grep -q "refused op=click x=626 y=500 reason=norow" "$WORK/bnsmallpage.out" || { echo "FAIL: BN small-page norow marker missing"; exit 1; }
# PLAY-LOCK: mid-play the track-band click pages under the exemption.
grep -q "^\[se] page props=34 max=38" "$WORK/bnplaylock.out" || { echo "FAIL: BN play-lock page marker missing (mid-play exempted?)"; exit 1; }
grep -q "refused op=pageprops" "$WORK/bnplaylock.out" && { echo "FAIL: BN play-lock run refused a page act"; exit 1; }
# --- DOC NEUTRALITY (the page-step is a view op; the edit-open mutates nothing) ---
cmp "$WORK/runBnBase/BN_BASE" "$WORK/runBnPagedown/BN_PAGEDOWN" || { echo "FAIL: BN page-down mutated the doc"; exit 1; }
cmp "$WORK/runBnBase/BN_BASE" "$WORK/runBnCap/BN_CAP" || { echo "FAIL: BN cap run mutated the doc"; exit 1; }
cmp "$WORK/runBnBase/BN_BASE" "$WORK/runBnPageup/BN_PAGEUP" || { echo "FAIL: BN page-up run mutated the doc"; exit 1; }
cmp "$WORK/runBnBase/BN_BASE" "$WORK/runBnFloor/BN_FLOOR" || { echo "FAIL: BN floor run mutated the doc"; exit 1; }
cmp "$WORK/runBnBase/BN_BASE" "$WORK/runBnAcc/BN_ACC" || { echo "FAIL: BN acc run mutated the doc"; exit 1; }
cmp "$WORK/runBnBase/BN_BASE" "$WORK/runBnThumb/BN_THUMB" || { echo "FAIL: BN thumb run mutated the doc"; exit 1; }
cmp "$WORK/runBnSmallCtrl/BN_SCTRL" "$WORK/runBnSmallScroll/BN_SSCROLL" || { echo "FAIL: BN small-page mutated the doc"; exit 1; }
# --- PIXEL PROBES ---
cat > "$WORK/bn_px.py" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    i = b + x * 3
    return (data[i + 2], data[i + 1], data[i])
THUMB = (95, 105, 125)
TRACK = (16, 17, 22)
base = read_bmp(work + "/runBnBase/scene_editor.bmp")
pagedown = read_bmp(work + "/runBnPagedown/scene_editor.bmp")
cap = read_bmp(work + "/runBnCap/scene_editor.bmp")
pageup = read_bmp(work + "/runBnPageup/scene_editor.bmp")
floor = read_bmp(work + "/runBnFloor/scene_editor.bmp")
acc = read_bmp(work + "/runBnAcc/scene_editor.bmp")
sctrl = read_bmp(work + "/runBnSmallCtrl/scene_editor.bmp")
sscroll = read_bmp(work + "/runBnSmallScroll/scene_editor.bmp")
# TOP POSITION (scroll = 0): thumb y 96..326 (231px), track y 327..583 (257px).
assert px(base, 626, 96) == THUMB, "BN: thumb missing at the band top (scroll=0)"
assert px(base, 626, 326) == THUMB, "BN: thumb bottom missing at y=326"
assert px(base, 626, 327) == TRACK, "BN: track missing below the thumb (scroll=0)"
assert px(base, 626, 583) == TRACK, "BN: track missing at the band bottom (scroll=0)"
nthb = sum(1 for y in range(96, 584) if px(base, 626, y) == THUMB)
ntrk = sum(1 for y in range(96, 584) if px(base, 626, y) == TRACK)
assert nthb == 231, "BN: thumb height wrong at scroll=0 (%d != 231)" % nthb
assert ntrk == 257, "BN: track height wrong at scroll=0 (%d != 257)" % ntrk
# FULL-COLUMN consistency: all six bar columns (624..629) carry the same thumb.
for xx in range(624, 630):
    c = sum(1 for y in range(96, 584) if px(base, xx, y) == THUMB)
    assert c == 231, "BN: bar column %d thumb count %d != 231" % (xx, c)
# PAGE-DOWN CONTINUITY (scroll = 34): the thumb top jumps 96 -> 325 EXACTLY
# (96 + 257*34/38) - the position-pinned probes (the R140/R142-R152 lesson).
assert px(pagedown, 626, 325) == THUMB, "BN: thumb did not land at y=325 (scroll=34)"
assert px(pagedown, 626, 324) == TRACK, "BN: track missing above the moved thumb"
assert px(pagedown, 626, 555) == THUMB, "BN: thumb bottom missing at y=555"
assert px(pagedown, 626, 556) == TRACK, "BN: track missing below the moved thumb"
# CAP CLAMP (scroll = 38): thumb bottom flush with the status line.
assert px(cap, 626, 353) == THUMB, "BN: thumb did not land at y=353 (scroll=38)"
assert px(cap, 626, 352) == TRACK, "BN: track missing above the bottom-flush thumb"
assert px(cap, 626, 583) == THUMB, "BN: thumb not flush with the status line"
# PAGE-UP PARTIAL (scroll = 4): thumb top 353 -> 123 (96 + 257*4/38).
assert px(pageup, 626, 123) == THUMB, "BN: thumb did not land at y=123 (scroll=4)"
assert px(pageup, 626, 122) == TRACK, "BN: track missing above the partial-page thumb"
assert px(pageup, 626, 353) == THUMB, "BN: thumb bottom missing at y=353"
assert px(pageup, 626, 354) == TRACK, "BN: track missing below the partial-page thumb"
# FLOOR CLAMP + RETURN-TO-TOP (scroll = 0): the top-pinned thumb is back.
assert px(floor, 626, 96) == THUMB, "BN: thumb did not return to the band top"
assert px(floor, 626, 326) == THUMB, "BN: returned thumb bottom missing at y=326"
assert px(floor, 626, 327) == TRACK, "BN: track missing below the returned thumb"
# ACCUMULATOR MIRROR (scroll = 35): thumb top 332 (96 + 257*35/38) - the wheel
# continued from the PAGED offset (the mirror witness's pixel half).
assert px(acc, 626, 332) == THUMB, "BN: thumb did not land at y=332 (scroll=35)"
assert px(acc, 626, 331) == TRACK, "BN: track missing above the acc thumb"
assert px(acc, 626, 562) == THUMB, "BN: acc thumb bottom missing at y=562"
assert px(acc, 626, 563) == TRACK, "BN: track missing below the acc thumb"
# CROSS-PANE GATE: the timeline band + the tree band carry ZERO bar pixels in
# every overflow frame (the 3-track clip + 1-node tree do not overflow).
for tag, t in (("base", base), ("pagedown", pagedown), ("cap", cap), ("pageup", pageup), ("floor", floor), ("acc", acc)):
    for yy in range(396, 550):
        for xx in range(952, 956):
            p = px(t, xx, yy)
            assert p != THUMB and p != TRACK, "BN: %s timeline band painted bar at (%d,%d)" % (tag, xx, yy)
    for yy in range(44, 584):
        for xx in range(272, 278):
            p = px(t, xx, yy)
            assert p != THUMB and p != TRACK, "BN: %s tree band painted bar at (%d,%d)" % (tag, xx, yy)
# OVERFLOW GATE: the 2-prop column paints NO bar in either small run - zero
# THUMB/TRACK pixels ANYWHERE in the content band (y < 588 - the status
# band's plabel is path-dependent per the BB note), and the two frames are
# BYTE-IDENTICAL there (the small-run click refuses: max = 0 engages nothing).
for tag, t in (("ctrl", sctrl), ("page", sscroll)):
    for yy in range(0, 588):
        for xx in range(0, 960):
            p = px(t, xx, yy)
            assert p != THUMB and p != TRACK, "BN: small %s painted bar colors at (%d,%d)" % (tag, xx, yy)
for yy in range(0, 588):
    for xx in range(0, 960):
        assert px(sctrl, xx, yy) == px(sscroll, xx, yy), \
            "BN: small-run click changed the content frame at (%d,%d)" % (xx, yy)
print("bn px ok (thumb 231px top-pinned at scroll=0 across all 6 columns, page-down to y=325, cap-flush y=353, partial-page-up y=123, return-to-top y=96, acc-mirror y=332; timeline+tree bands bar-free (cross-pane gate); small-seed bar-free + content frames identical)")
PYEOF
python3 "$WORK/bn_px.py" "$WORK"
BNP_RC=$?
set -e
[ "$BNP_RC" = "0" ] || { echo "FAIL: scenario BN pixel probe"; exit 1; }
# DETERMINISM: the bn_pagedown rerun byte-identical.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bn_pagedown.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBnPagedown2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bn.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bnpagedown2.out" 2>&1
cmp "$WORK/runBnPagedown/scene_editor.bmp" "$WORK/runBnPagedown2/scene_editor.bmp" || { echo "FAIL: scenario BN BMP not deterministic across runs"; exit 1; }
echo "scenario BN green (props-pane track-band page-step: page-down one viewport (thumb 96->325), cap clamp (y=353 bottom-flush), partial page-up (y=123), floor clamp + return-to-top, accumulator mirror (wheel continues 34->35), thumb fall-through (edit-open body_half), small-seed bar-free + content frames identical (norow fall-through), cross-pane gates, mid-play exemption, doc-neutral on every run, deterministic)"

# ---------------------------------------------------------------
# Scenario BO (Arc D deepening part 34): TREE-PANE KEYBOARD PAGE-STEP -
# the editor gap list's post-R153 item ("keyboard PageUp/PageDown - the
# page-step math is landed, keyboard twin is a dispatch alias away") lands
# on the tree pane first. THE DESIGN (documented decisions): (a) INPUT PATH
# - pkg/ui v0.0.28 already carries the full key pipeline (the mac shell
# pushes EV_KEY with HOST_KEY_PAGE_UP = 63276 / HOST_KEY_PAGE_DOWN = 63277;
# window/core.blood decodes them through mac_key into ui.KeyIn.PageUp/
# PageDown - variants the enum carried all along); the two keys bind in
# draw()'s DEFAULT branch and queue .KbdPageUp/.KbdPageDown through the SAME
# route_event path every other key rides - NO new plumbing (the headless
# `key <scalar>` hook drives them through the REAL routing). (b) FOCUS MODEL
# - State.kbd_pane: the LAST pane the pointer EXPLICITLY interacted with (a
# click-degrade or a wheel event; on() owns it at route time, the R147
# batch-shape owner), default TREE (arrow-key tree nav is the established
# keyboard target); only the three row-window panes are ever adopted (the
# core's se_kbd_scrollable gate - preview/gap/chrome fail closed); hover does
# NOT move the focus (pass-through mouse motion must not steal it). (c) ACT
# SHAPE - SE_APP_KBD_PAGE_TREE (136; the pane rides the opcode per the PAGE_*
# family precedent), the direction rides the payload (0 = up, 1 = down - the
# same bare-direction slot); the dispatch prints the RECOGNITION marker
# ("[se] kbd page tree dir=..." - specific, never substring-matching the
# inner "page tree=" form) and recurses DIRECTLY into SE_APP_PAGE_TREE (never
# re-queues - the R153 click router's shape), so the page size, the clamp,
# the stale-offset guard and the accumulator mirror all stay on the ONE core
# path (se_sb_page_rows / se_sb_page_offset + acc = ns.to_f32() - the R148-
# R153 one-page-step-source-of-truth invariant). (d) HOME/END SIBLINGS
# DEFERRED - both keys already carry the anim-seek family's clip-bound jumps
# (part 5, witnessed); the scroll top/bottom jump would steal an established
# binding, so repeated PageUp/PageDown reach both ends through the clamp
# instead (the bo_floor witness pins the return-to-top). (e) BINDING SWITCH -
# the two keys bind in the DEFAULT branch only (editing/hedit/lmode own every
# key; the bo_edit witness pins the drop in BOTH modes). PLAY-LOCK: pure view
# state - joins the exemption with the click twins (scenario BQ pins mid-play
# paging). DOC NEUTRALITY: every run saves byte-identically. SEED: 100 flat
# roots (the BL shape: smax 55 -> thumb 243px; step 45 < smax: clean pages
# AND clamps both witness). Small seed (5 roots) witnesses the zero-cap
# no-op. WITNESSES:
#   - TOP POSITION (bo_base): at scroll = 0 the thumb occupies y 44..286
#     (243px) and the track the rest (297px) - position-pinned column probes
#     + exact pixel counts across ALL SIX bar columns (272..277).
#   - PAGE-DOWN (bo_pagedown): one PageDown pages DOWN by one viewport:
#     "kbd page tree dir=1" + "page tree=45 max=55" and the thumb top jumps
#     44 -> 287 EXACTLY (44 + 297*45/55) - the pinned pixel above the new
#     top is TRACK, the one at the new top is THUMB.
#   - CAP CLAMP (bo_cap): a second PageDown pages again and CLAMPS at smax:
#     "page tree=55 max=55", thumb bottom flush with the status line
#     (y 341..583).
#   - PAGE-UP PARTIAL (bo_pageup): from the cap, a PageUp pages UP by one
#     viewport: "kbd page tree dir=0" + "page tree=10 max=55" (55 - 45 = 10,
#     the partial-page remainder), thumb top 341 -> 98 (44 + 297*10/55).
#   - FLOOR CLAMP + RETURN-TO-TOP (bo_floor): a second PageUp floors at 0:
#     "page tree=0 max=55", the frame returns to the top-pinned thumb
#     (y 44 THUMB again) - the deferred Home/End siblings' reachable end.
#   - ACCUMULATOR MIRROR (bo_acc): PageDown to 45 THEN one wheel-down:
#     "scroll tree=46 max=55" (NOT 1 - the paged offset rides the
#     accumulator; the teeth mutation "drop the mirror" fires THIS marker),
#     thumb top 292 (44 + 297*46/55).
#   - ZERO-CAP NO-OP (bo_small_ctrl vs bo_small_key): the 5-root tree keeps
#     max = 0 - the PageDown is a clean no-op with BOTH markers ("kbd page
#     tree dir=1" + "page tree=0 max=0", fail-safe, never a refusal), zero
#     THUMB/TRACK pixels ANYWHERE in the content band (y < 588) in BOTH
#     runs, and the two frames are BYTE-IDENTICAL there.
#   - BINDING SWITCH (bo_edit): with the numeric field OPEN ('p') and inside
#     the resize mode ('g'), PageDown is UNBOUND (those branches own every
#     key) - ZERO "kbd page" markers in the run, the tree stays top-pinned,
#     and the document saves byte-identically (the edit cancel + layout
#     toggle mutate nothing).
#   - DOC NEUTRALITY + DETERMINISM: every run saves byte-identically; the
#     bo_pagedown rerun is byte-identical.
# TEETH (mutation targets, verified red-then-reverted): (1) disable the
#   keyboard dispatch (drop the .KbdPageDown on() arm) -> bo_pagedown fires
#   (NO "kbd page tree" marker; the thumb never moves - the pixel probe
#   fires); (2) invert the KBD handler's direction decode (dir always 1) ->
#   bo_pageup fires ("page tree=55" instead of 10 - the up-page from the cap
#   clamps back onto 55); (3) drop the accumulator mirror (the inner
#   PAGE_TREE handler's acc assignment) -> bo_acc fires ("scroll tree=1"
#   instead of 46 - the wheel snaps back). Restore -> green.
# ---------------------------------------------------------------
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
def node(name, parent):
    return {"name": name, "parent": parent, "px": 0.0, "py": 0.0, "pz": 0.0, "qx": 0.0, "qy": 0.0, "qz": 0.0, "qw": 1.0, "has_body": False, "body_half": 0.5, "body_grav": 1.0, "body_trigger": False, "lc_flags": 0, "mesh": -1}
# Large: 100 flat roots (the BL shape: capacity 45 -> smax 55; thumb
# floor(540*45/100) = 243; page step 45 < smax: clean pages AND clamps both
# witness). Small: 5 roots (zero cap - the no-op witness).
large = {"version": 3, "nodes": [node("N%03d" % i, "") for i in range(100)], "statics": [], "boxes": [], "name": "", "notes": "", "props": [], "anims": []}
with open(work + "/seed_bo.json", "w") as f:
    json.dump(large, f, separators=(",", ":"))
small = {"version": 3, "nodes": [node("N%02d" % i, "") for i in range(5)], "statics": [], "boxes": [], "name": "", "notes": "", "props": [], "anims": []}
with open(work + "/seed_bos.json", "w") as f:
    json.dump(small, f, separators=(",", ":"))
print("seed_bo.json (100 roots) + seed_bos.json (5 roots) written")
PYEOF
{ echo "save $WORK/runBoBase/BO_BASE"; } > "$WORK/bo_base.script"
{ echo "key 63277"; echo "save $WORK/runBoPagedown/BO_PAGEDOWN"; } > "$WORK/bo_pagedown.script"
{ echo "key 63277"; echo "key 63277"; echo "save $WORK/runBoCap/BO_CAP"; } > "$WORK/bo_cap.script"
{ echo "key 63277"; echo "key 63277"; echo "key 63276"; echo "save $WORK/runBoPageup/BO_PAGEUP"; } > "$WORK/bo_pageup.script"
{ echo "key 63277"; echo "key 63277"; echo "key 63276"; echo "key 63276"; echo "save $WORK/runBoFloor/BO_FLOOR"; } > "$WORK/bo_floor.script"
{ echo "key 63277"; echo "scroll 100 300 192"; echo "save $WORK/runBoAcc/BO_ACC"; } > "$WORK/bo_acc.script"
{ echo "save $WORK/runBoSmallCtrl/BO_SCTRL"; } > "$WORK/bo_small_ctrl.script"
{ echo "key 63277"; echo "save $WORK/runBoSmallKey/BO_SKEY"; } > "$WORK/bo_small_key.script"
{ echo "select 0"; echo "key 112"; echo "key 63277"; echo "key 27"; echo "key 103"; echo "key 63277"; echo "key 103"; echo "save $WORK/runBoEdit/BO_EDIT"; } > "$WORK/bo_edit.script"
mkdir -p "$WORK/runBoBase" "$WORK/runBoPagedown" "$WORK/runBoCap" "$WORK/runBoPageup" "$WORK/runBoFloor" "$WORK/runBoAcc" "$WORK/runBoSmallCtrl" "$WORK/runBoSmallKey" "$WORK/runBoEdit" "$WORK/runBoPagedown2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bo_base.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBoBase" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bo.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bobase.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bo_pagedown.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBoPagedown" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bo.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bopagedown.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bo_cap.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBoCap" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bo.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bocap.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bo_pageup.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBoPageup" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bo.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bopageup.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bo_floor.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBoFloor" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bo.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bofloor.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bo_acc.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBoAcc" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bo.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/boacc.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bo_small_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBoSmallCtrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bos.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bosmallctrl.out" 2>&1
# The small-page run is STRICT too: the zero-cap page is a clean no-op with
# the markers (fail-safe, never a refusal - the PAGE_* discipline).
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bo_small_key.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBoSmallKey" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bos.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bosmallkey.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bo_edit.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBoEdit" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bo.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/boedit.out" 2>&1
for f in bobase bopagedown bocap bopageup bofloor boacc bosmallctrl bosmallkey boedit; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario BO $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# --- MARKER WITNESSES ---
# PAGE-DOWN: recognition marker + the applied value (one viewport, 45 rows).
grep -q "^\[se] kbd page tree dir=1" "$WORK/bopagedown.out" || { echo "FAIL: BO kbd page-down recognition marker missing"; exit 1; }
grep -q "^\[se] page tree=45 max=55" "$WORK/bopagedown.out" || { echo "FAIL: BO page-down marker missing"; exit 1; }
# CAP CLAMP: the second page clamps at smax.
grep -q "^\[se] page tree=55 max=55" "$WORK/bocap.out" || { echo "FAIL: BO cap marker missing"; exit 1; }
# PAGE-UP PARTIAL: 55 - 45 = 10 (the partial-page remainder) + dir=0 form.
grep -q "^\[se] kbd page tree dir=0" "$WORK/bopageup.out" || { echo "FAIL: BO kbd page-up recognition marker missing"; exit 1; }
grep -q "^\[se] page tree=10 max=55" "$WORK/bopageup.out" || { echo "FAIL: BO page-up partial marker missing"; exit 1; }
# FLOOR CLAMP: 10 - 45 floors at 0 (the return-to-top - the deferred
# Home/End siblings' reachable end).
grep -q "^\[se] page tree=0 max=55" "$WORK/bofloor.out" || { echo "FAIL: BO floor marker missing"; exit 1; }
# ACCUMULATOR MIRROR: the wheel continues from the PAGED offset (46, not 1).
grep -q "^\[se] page tree=45 max=55" "$WORK/boacc.out" || { echo "FAIL: BO acc page marker missing"; exit 1; }
grep -q "^\[se] scroll tree=46 max=55" "$WORK/boacc.out" || { echo "FAIL: BO acc mirror marker missing (wheel snapped back?)"; exit 1; }
# ZERO-CAP NO-OP: BOTH markers fire, the offset stays 0 (fail-safe shape).
grep -q "^\[se] kbd page tree dir=1" "$WORK/bosmallkey.out" || { echo "FAIL: BO small kbd marker missing"; exit 1; }
grep -q "^\[se] page tree=0 max=0" "$WORK/bosmallkey.out" || { echo "FAIL: BO small zero-cap marker missing"; exit 1; }
# BINDING SWITCH: editing + lmode own every key - PageDown drops in BOTH.
grep -q "kbd page" "$WORK/boedit.out" && { echo "FAIL: BO edit run leaked a kbd page marker (binding switch regressed?)"; exit 1; }
grep -q "^\[se] edit open mode=num node=0 field=px" "$WORK/boedit.out" || { echo "FAIL: BO edit-open marker missing"; exit 1; }
grep -q "^\[se] layout mode on pane=timeline" "$WORK/boedit.out" || { echo "FAIL: BO lmode-on marker missing"; exit 1; }
# --- DOC NEUTRALITY (the keyboard page is a view op) ---
cmp "$WORK/runBoBase/BO_BASE" "$WORK/runBoPagedown/BO_PAGEDOWN" || { echo "FAIL: BO page-down mutated the doc"; exit 1; }
cmp "$WORK/runBoBase/BO_BASE" "$WORK/runBoCap/BO_CAP" || { echo "FAIL: BO cap run mutated the doc"; exit 1; }
cmp "$WORK/runBoBase/BO_BASE" "$WORK/runBoPageup/BO_PAGEUP" || { echo "FAIL: BO page-up run mutated the doc"; exit 1; }
cmp "$WORK/runBoBase/BO_BASE" "$WORK/runBoFloor/BO_FLOOR" || { echo "FAIL: BO floor run mutated the doc"; exit 1; }
cmp "$WORK/runBoBase/BO_BASE" "$WORK/runBoAcc/BO_ACC" || { echo "FAIL: BO acc run mutated the doc"; exit 1; }
cmp "$WORK/runBoBase/BO_BASE" "$WORK/runBoEdit/BO_EDIT" || { echo "FAIL: BO edit run mutated the doc"; exit 1; }
cmp "$WORK/runBoSmallCtrl/BO_SCTRL" "$WORK/runBoSmallKey/BO_SKEY" || { echo "FAIL: BO small-key mutated the doc"; exit 1; }
# --- PIXEL PROBES ---
cat > "$WORK/bo_px.py" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    i = b + x * 3
    return (data[i + 2], data[i + 1], data[i])
THUMB = (95, 105, 125)
TRACK = (16, 17, 22)
base = read_bmp(work + "/runBoBase/scene_editor.bmp")
pagedown = read_bmp(work + "/runBoPagedown/scene_editor.bmp")
cap = read_bmp(work + "/runBoCap/scene_editor.bmp")
pageup = read_bmp(work + "/runBoPageup/scene_editor.bmp")
floor = read_bmp(work + "/runBoFloor/scene_editor.bmp")
acc = read_bmp(work + "/runBoAcc/scene_editor.bmp")
edit = read_bmp(work + "/runBoEdit/scene_editor.bmp")
sctrl = read_bmp(work + "/runBoSmallCtrl/scene_editor.bmp")
skey = read_bmp(work + "/runBoSmallKey/scene_editor.bmp")
# TOP POSITION (scroll = 0): thumb y 44..286 (243px), track y 287..583 (297px).
assert px(base, 274, 44) == THUMB, "BO: thumb missing at the band top (scroll=0)"
assert px(base, 274, 286) == THUMB, "BO: thumb bottom missing at y=286"
assert px(base, 274, 287) == TRACK, "BO: track missing below the thumb (scroll=0)"
assert px(base, 274, 583) == TRACK, "BO: track missing at the band bottom (scroll=0)"
nthb = sum(1 for y in range(44, 584) if px(base, 274, y) == THUMB)
ntrk = sum(1 for y in range(44, 584) if px(base, 274, y) == TRACK)
assert nthb == 243, "BO: thumb height wrong at scroll=0 (%d != 243)" % nthb
assert ntrk == 297, "BO: track height wrong at scroll=0 (%d != 297)" % ntrk
# FULL-COLUMN consistency: all six bar columns (272..277) carry the same thumb.
for xx in range(272, 278):
    c = sum(1 for y in range(44, 584) if px(base, xx, y) == THUMB)
    assert c == 243, "BO: bar column %d thumb count %d != 243" % (xx, c)
# PAGE-DOWN CONTINUITY (scroll = 45): the thumb top jumps 44 -> 287 EXACTLY.
assert px(pagedown, 274, 287) == THUMB, "BO: thumb did not land at y=287 (scroll=45)"
assert px(pagedown, 274, 286) == TRACK, "BO: track missing above the moved thumb"
assert px(pagedown, 274, 529) == THUMB, "BO: thumb bottom missing at y=529"
assert px(pagedown, 274, 530) == TRACK, "BO: track missing below the moved thumb"
# CAP CLAMP (scroll = 55): thumb bottom flush with the status line.
assert px(cap, 274, 341) == THUMB, "BO: thumb did not land at y=341 (scroll=55)"
assert px(cap, 274, 340) == TRACK, "BO: track missing above the bottom-flush thumb"
assert px(cap, 274, 583) == THUMB, "BO: thumb not flush with the status line"
# PAGE-UP PARTIAL (scroll = 10): thumb top 341 -> 98 (44 + 297*10/55).
assert px(pageup, 274, 98) == THUMB, "BO: thumb did not land at y=98 (scroll=10)"
assert px(pageup, 274, 97) == TRACK, "BO: track missing above the partial-page thumb"
assert px(pageup, 274, 340) == THUMB, "BO: thumb bottom missing at y=340"
assert px(pageup, 274, 341) == TRACK, "BO: track missing below the partial-page thumb"
# FLOOR CLAMP + RETURN-TO-TOP (scroll = 0): the top-pinned thumb is back.
assert px(floor, 274, 44) == THUMB, "BO: thumb did not return to the band top"
assert px(floor, 274, 286) == THUMB, "BO: returned thumb bottom missing at y=286"
assert px(floor, 274, 287) == TRACK, "BO: track missing below the returned thumb"
# ACCUMULATOR MIRROR (scroll = 46): thumb top 292 (44 + 297*46/55).
assert px(acc, 274, 292) == THUMB, "BO: thumb did not land at y=292 (scroll=46)"
assert px(acc, 274, 291) == TRACK, "BO: track missing above the acc thumb"
assert px(acc, 274, 534) == THUMB, "BO: acc thumb bottom missing at y=534"
assert px(acc, 274, 535) == TRACK, "BO: track missing below the acc thumb"
# BINDING SWITCH: the edit/lmode run leaves the tree top-pinned (no scroll).
assert px(edit, 274, 44) == THUMB, "BO: edit run moved the thumb (binding leak?)"
assert px(edit, 274, 287) == TRACK, "BO: edit run track missing below the top thumb"
# OVERFLOW GATE: the 5-root tree paints NO bar in either small run - zero
# THUMB/TRACK pixels ANYWHERE in the content band (y < 588), and the two
# frames are BYTE-IDENTICAL there (the zero-cap page engages nothing).
for tag, t in (("ctrl", sctrl), ("key", skey)):
    for yy in range(0, 588):
        for xx in range(0, 960):
            p = px(t, xx, yy)
            assert p != THUMB and p != TRACK, "BO: small %s painted bar colors at (%d,%d)" % (tag, xx, yy)
for yy in range(0, 588):
    for xx in range(0, 960):
        assert px(sctrl, xx, yy) == px(skey, xx, yy), \
            "BO: small-run PageDown changed the content frame at (%d,%d)" % (xx, yy)
print("bo px ok (thumb 243px top-pinned at scroll=0 across all 6 columns, page-down to y=287, cap-flush y=341, partial-page-up y=98, return-to-top y=44, acc-mirror y=292; edit run top-pinned; small-seed bar-free + content frames identical)")
PYEOF
python3 "$WORK/bo_px.py" "$WORK"
BOP_RC=$?
set -e
[ "$BOP_RC" = "0" ] || { echo "FAIL: scenario BO pixel probe"; exit 1; }
# DETERMINISM: the bo_pagedown rerun byte-identical.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bo_pagedown.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBoPagedown2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bo.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bopagedown2.out" 2>&1
cmp "$WORK/runBoPagedown/scene_editor.bmp" "$WORK/runBoPagedown2/scene_editor.bmp" || { echo "FAIL: scenario BO BMP not deterministic across runs"; exit 1; }
echo "scenario BO green (tree-pane keyboard page-step: page-down one viewport (thumb 44->287), cap clamp (y=341 bottom-flush), partial page-up (y=98), floor clamp + return-to-top, accumulator mirror (wheel continues 45->46), zero-cap no-op with both markers (small seed), binding-switch drop in edit+lmode modes, doc-neutral on every run, deterministic)"

# ---------------------------------------------------------------
# Scenario BP (Arc D deepening part 34): THE FOCUS MODEL - keyboard paging
# follows the pointer's EXPLICIT pane interactions across all three panes.
# THE MODEL (documented decision): State.kbd_pane names the pane PageUp/
# PageDown pages; on() owns it at ROUTE time (the R147 batch-shape owner) at
# exactly TWO adoption sites - a LEFT press that degrades to a pane click
# (MenuClickAt's degrade path; BOTH the single-click and the pair's second
# press adopt) and a wheel event (WheelAt). Default TREE (arrow-key tree nav
# is the established keyboard target). The core's se_kbd_scrollable gate
# admits ONLY the three row-window panes (preview/gap/chrome fail closed);
# HOVER does NOT move the focus (pass-through mouse motion must not steal
# it - documented decision). WITNESSES (each run is a fresh process, so the
# default focus is provable per run):
#   - BASE (bp_base): all THREE bars paint at scroll = 0 in the combined
#     seed - tree thumb y 44..286 (243px, cols 272..277), props thumb
#     y 96..326 (231px, cols 624..629), timeline thumb y 396..448 (53px,
#     cols 952..955). Position-pinned column probes + exact counts.
#   - WHEEL-SET FOCUS, PROPS (bp_wheelprops): one wheel-down over the props
#     pane ("scroll props=1 max=38") adopts the focus, then PageDown pages
#     PROPS from the wheel offset: "kbd page props dir=1" + "page props=35
#     max=38" (1 + 34 = 35 - the page rides the ONE core path from a NONZERO
#     offset), props thumb top 96 -> 332 (96 + 257*35/38); the tree +
#     timeline thumbs stay TOP-PINNED (single-pane paging - the focused pane
#     alone moves).
#   - WHEEL-SET FOCUS, TIMELINE (bp_wheeltl): one wheel-down over the
#     timeline pane ("scroll tl=1 max=13"), then PageDown: "kbd page tl
#     dir=1" + "page tl=8 max=13" (1 + 7 = 8), timeline thumb top 396 -> 458
#     (396 + 101*8/13); tree + props stay top-pinned.
#   - CLICK-SET FOCUS OVERRIDES (bp_clicktree): the wheel adopts PROPS
#     first ("scroll props=1 max=38"), then a tree-row click (row 1: "click
#     tree sel=1 row=1") re-adopts the focus to TREE, then PageDown pages
#     TREE: "kbd page tree dir=1" + "page tree=45 max=55", tree thumb top
#     287 - and the props thumb sits at 102 (scroll 1 - the WHEEL offset the
#     selection change preserved; NOT 332, the page target: props did NOT
#     page). The timeline band paints NO bar (node 1 carries no clip - the
#     selection change emptied it). This run is the DISCRIMINATING witness:
#     if the click failed to re-adopt, the same keypress would page props
#     (thumb 332) instead of tree.
#   - PREVIEW/GAP NEVER ADOPT (bp_preview): wheels over the preview pane AND
#     over the menu-bar gap queue NOTHING (no scroll marker) and leave the
#     focus at the default TREE - PageDown pages tree ("kbd page tree dir=1"
#     + "page tree=45 max=55", thumb 287); props + timeline stay top-pinned.
#   - HOME/END COLLISION DECISION (bp_home): Home (63273) still routes to the
#     anim-seek family ("anim seek t=0 from=0" - the part-5 binding intact)
#     with ZERO "kbd page" markers (the scroll jump did NOT steal the key -
#     the documented deferral's empirical proof).
#   - ZERO-CAP NO-OPS (bp_small_ctrl vs bp_small_key): the small seed (5
#     roots + 2 props + 3 tracks) overflows NOTHING - wheels adopt the focus
#     anyway (focus is interaction-based, overflow-independent) and both
#     PageDowns are clean no-ops with BOTH markers ("page props=0 max=0" +
#     "page tl=0 max=0", fail-safe, never refusals), zero THUMB/TRACK pixels
#     ANYWHERE in the content band (y < 588) in BOTH runs, frames BYTE-
#     IDENTICAL there.
#   - DOC NEUTRALITY + DETERMINISM: every run saves byte-identically; the
#     bp_wheelprops rerun is byte-identical.
# TEETH (mutation targets, verified red-then-reverted): (1) drop the
#   WheelAt focus adoption -> bp_wheelprops fires ("kbd page tree" instead
#   of "kbd page props" - the wheel-set focus never moved); (2) drop the
#   click-degrade focus adoption -> bp_clicktree fires (the keypress pages
#   PROPS - thumb 332 - instead of tree); (3) make the gate admit PREVIEW
#   (se_kbd_scrollable returns true for preview) -> the oracle test fires
#   (element-wise pin) AND bp_preview's focus would move off tree. Restore
#   -> green.
# ---------------------------------------------------------------
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
def node(name, parent):
    return {"name": name, "parent": parent, "px": 0.0, "py": 0.0, "pz": 0.0, "qx": 0.0, "qy": 0.0, "qz": 0.0, "qw": 1.0, "has_body": False, "body_half": 0.5, "body_grav": 1.0, "body_trigger": False, "lc_flags": 0, "mesh": -1}
def skey(t, v):
    return {"t": t, "v": v}
# Combined seed: 100 flat roots (tree smax 55) + nodes 0 AND 1 carrying 60
# props each (props smax 38 for either selection - the clicktree witness
# needs the clicked row's node to KEEP the props overflow) + node 0 owning a
# 20-track clip (timeline smax 13 - the BM shape). Small seed: 5 roots + 2
# props + 3 tracks (zero cap everywhere).
channels = ["px", "py", "pz"]
tracks = [{"channel": channels[i % 3], "keys": [skey(0.0, 0.0), skey(2.0, float(i))], "qkeys": []} for i in range(20)]
props = []
for ni in (0, 1):
    for i in range(60):
        props.append({"node": ni, "key": "p%d" % i, "value": float(i)})
nodes = [node("N%03d" % i, "") for i in range(100)]
doc = {"version": 3, "nodes": nodes, "statics": [], "boxes": [], "name": "", "notes": "", "props": props,
       "anims": [{"node": "N000", "name": "walk", "duration": 2.0, "is_loop": False, "tracks": tracks}]}
with open(work + "/seed_bp.json", "w") as f:
    json.dump(doc, f, separators=(",", ":"))
stracks = [{"channel": c, "keys": [skey(0.0, 0.0)], "qkeys": []} for c in channels]
sprops = [{"node": 0, "key": "p%d" % i, "value": float(i)} for i in range(2)]
snodes = [node("N%02d" % i, "") for i in range(5)]
sdoc = {"version": 3, "nodes": snodes, "statics": [], "boxes": [], "name": "", "notes": "", "props": sprops,
        "anims": [{"node": "N00", "name": "walk", "duration": 2.0, "is_loop": False, "tracks": stracks}]}
with open(work + "/seed_bps.json", "w") as f:
    json.dump(sdoc, f, separators=(",", ":"))
print("seed_bp.json (100 roots + 2x60 props + 20-track clip) + seed_bps.json (small) written")
PYEOF
{ echo "select 0"; echo "save $WORK/runBpBase/BP_BASE"; } > "$WORK/bp_base.script"
{ echo "select 0"; echo "scroll 400 300 224"; echo "key 63277"; echo "save $WORK/runBpWheelProps/BP_WHEELPROPS"; } > "$WORK/bp_wheelprops.script"
{ echo "select 0"; echo "scroll 800 400 352"; echo "key 63277"; echo "save $WORK/runBpWheelTl/BP_WHEELTL"; } > "$WORK/bp_wheeltl.script"
{ echo "select 0"; echo "scroll 400 300 224"; echo "pointer 274 66"; echo "key 63277"; echo "save $WORK/runBpClickTree/BP_CLICKTREE"; } > "$WORK/bp_clicktree.script"
{ echo "select 0"; echo "scroll 800 200 224"; echo "scroll 480 20 224"; echo "key 63277"; echo "save $WORK/runBpPreview/BP_PREVIEW"; } > "$WORK/bp_preview.script"
{ echo "select 0"; echo "key 63273"; echo "save $WORK/runBpHome/BP_HOME"; } > "$WORK/bp_home.script"
{ echo "select 0"; echo "save $WORK/runBpSmallCtrl/BP_SCTRL"; } > "$WORK/bp_small_ctrl.script"
{ echo "select 0"; echo "scroll 400 300 224"; echo "key 63277"; echo "scroll 800 400 352"; echo "key 63277"; echo "save $WORK/runBpSmallKey/BP_SKEY"; } > "$WORK/bp_small_key.script"
mkdir -p "$WORK/runBpBase" "$WORK/runBpWheelProps" "$WORK/runBpWheelTl" "$WORK/runBpClickTree" "$WORK/runBpPreview" "$WORK/runBpHome" "$WORK/runBpSmallCtrl" "$WORK/runBpSmallKey" "$WORK/runBpWheelProps2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bp_base.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBpBase" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bpbase.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bp_wheelprops.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBpWheelProps" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bpwheelprops.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bp_wheeltl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBpWheelTl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bpwheeltl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bp_clicktree.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBpClickTree" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bpclicktree.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bp_preview.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBpPreview" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bppreview.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bp_home.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBpHome" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bphome.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bp_small_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBpSmallCtrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bps.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bpsmallctrl.out" 2>&1
# The small-key run is STRICT too: the zero-cap pages are clean no-ops with
# the markers (fail-safe, never refusals - the PAGE_* discipline).
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bp_small_key.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBpSmallKey" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bps.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bpsmallkey.out" 2>&1
for f in bpbase bpwheelprops bpwheeltl bpclicktree bppreview bphome bpsmallctrl bpsmallkey; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario BP $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# --- MARKER WITNESSES ---
# WHEEL-SET FOCUS, PROPS: the wheel adopts, the PageDown pages PROPS from
# the wheel offset (1 + 34 = 35).
grep -q "^\[se] scroll props=1 max=38" "$WORK/bpwheelprops.out" || { echo "FAIL: BP wheelprops pre-marker missing"; exit 1; }
grep -q "^\[se] kbd page props dir=1" "$WORK/bpwheelprops.out" || { echo "FAIL: BP wheelprops kbd marker missing"; exit 1; }
grep -q "^\[se] page props=35 max=38" "$WORK/bpwheelprops.out" || { echo "FAIL: BP wheelprops page marker missing"; exit 1; }
# WHEEL-SET FOCUS, TIMELINE: 1 + 7 = 8.
grep -q "^\[se] scroll tl=1 max=13" "$WORK/bpwheeltl.out" || { echo "FAIL: BP wheeltl pre-marker missing"; exit 1; }
grep -q "^\[se] kbd page tl dir=1" "$WORK/bpwheeltl.out" || { echo "FAIL: BP wheeltl kbd marker missing"; exit 1; }
grep -q "^\[se] page tl=8 max=13" "$WORK/bpwheeltl.out" || { echo "FAIL: BP wheeltl page marker missing"; exit 1; }
# CLICK-SET FOCUS OVERRIDES: the tree click re-adopts; the keypress pages
# TREE (not props - the discriminating half).
grep -q "^\[se] click tree sel=1 row=1" "$WORK/bpclicktree.out" || { echo "FAIL: BP clicktree select marker missing"; exit 1; }
grep -q "^\[se] kbd page tree dir=1" "$WORK/bpclicktree.out" || { echo "FAIL: BP clicktree kbd marker missing"; exit 1; }
grep -q "^\[se] page tree=45 max=55" "$WORK/bpclicktree.out" || { echo "FAIL: BP clicktree page marker missing"; exit 1; }
grep -q "^\[se] page props=" "$WORK/bpclicktree.out" && { echo "FAIL: BP clicktree leaked a props page (focus override regressed?)"; exit 1; }
# PREVIEW/GAP NEVER ADOPT: zero scroll markers (both wheels consumed), the
# focus stays at the default tree.
grep -q "^\[se] scroll " "$WORK/bppreview.out" && { echo "FAIL: BP preview run queued a scroll act (preview/gap adopted?)"; exit 1; }
grep -q "^\[se] kbd page tree dir=1" "$WORK/bppreview.out" || { echo "FAIL: BP preview kbd marker missing"; exit 1; }
grep -q "^\[se] page tree=45 max=55" "$WORK/bppreview.out" || { echo "FAIL: BP preview page marker missing"; exit 1; }
# HOME/END COLLISION: Home still anim-seeks; zero kbd markers.
grep -q "^\[se] anim seek t=0 from=0" "$WORK/bphome.out" || { echo "FAIL: BP home anim-seek marker missing"; exit 1; }
grep -q "kbd page" "$WORK/bphome.out" && { echo "FAIL: BP home run leaked a kbd page marker (Home stole the scroll jump?)"; exit 1; }
# ZERO-CAP NO-OPS: BOTH markers fire on the small seed (props + timeline).
grep -q "^\[se] kbd page props dir=1" "$WORK/bpsmallkey.out" || { echo "FAIL: BP small props kbd marker missing"; exit 1; }
grep -q "^\[se] page props=0 max=0" "$WORK/bpsmallkey.out" || { echo "FAIL: BP small props zero-cap marker missing"; exit 1; }
grep -q "^\[se] kbd page tl dir=1" "$WORK/bpsmallkey.out" || { echo "FAIL: BP small tl kbd marker missing"; exit 1; }
grep -q "^\[se] page tl=0 max=0" "$WORK/bpsmallkey.out" || { echo "FAIL: BP small tl zero-cap marker missing"; exit 1; }
# --- DOC NEUTRALITY (the focus model + keyboard page are view ops) ---
cmp "$WORK/runBpBase/BP_BASE" "$WORK/runBpWheelProps/BP_WHEELPROPS" || { echo "FAIL: BP wheelprops mutated the doc"; exit 1; }
cmp "$WORK/runBpBase/BP_BASE" "$WORK/runBpWheelTl/BP_WHEELTL" || { echo "FAIL: BP wheeltl mutated the doc"; exit 1; }
cmp "$WORK/runBpBase/BP_BASE" "$WORK/runBpClickTree/BP_CLICKTREE" || { echo "FAIL: BP clicktree mutated the doc"; exit 1; }
cmp "$WORK/runBpBase/BP_BASE" "$WORK/runBpPreview/BP_PREVIEW" || { echo "FAIL: BP preview mutated the doc"; exit 1; }
cmp "$WORK/runBpBase/BP_BASE" "$WORK/runBpHome/BP_HOME" || { echo "FAIL: BP home mutated the doc"; exit 1; }
cmp "$WORK/runBpSmallCtrl/BP_SCTRL" "$WORK/runBpSmallKey/BP_SKEY" || { echo "FAIL: BP small-key mutated the doc"; exit 1; }
# --- PIXEL PROBES ---
cat > "$WORK/bp_px.py" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    i = b + x * 3
    return (data[i + 2], data[i + 1], data[i])
THUMB = (95, 105, 125)
TRACK = (16, 17, 22)
base = read_bmp(work + "/runBpBase/scene_editor.bmp")
wprops = read_bmp(work + "/runBpWheelProps/scene_editor.bmp")
wtl = read_bmp(work + "/runBpWheelTl/scene_editor.bmp")
ctree = read_bmp(work + "/runBpClickTree/scene_editor.bmp")
prev = read_bmp(work + "/runBpPreview/scene_editor.bmp")
home = read_bmp(work + "/runBpHome/scene_editor.bmp")
sctrl = read_bmp(work + "/runBpSmallCtrl/scene_editor.bmp")
skey = read_bmp(work + "/runBpSmallKey/scene_editor.bmp")
# BASE: all THREE bars paint at scroll = 0 - position-pinned + exact counts.
assert px(base, 274, 44) == THUMB and px(base, 274, 286) == THUMB and px(base, 274, 287) == TRACK, "BP: tree thumb wrong at scroll=0"
assert px(base, 626, 96) == THUMB and px(base, 626, 326) == THUMB and px(base, 626, 327) == TRACK, "BP: props thumb wrong at scroll=0"
assert px(base, 953, 396) == THUMB and px(base, 953, 448) == THUMB and px(base, 953, 449) == TRACK, "BP: timeline thumb wrong at scroll=0"
for xx in range(272, 278):
    assert sum(1 for y in range(44, 584) if px(base, xx, y) == THUMB) == 243, "BP: tree column %d count wrong" % xx
for xx in range(624, 630):
    assert sum(1 for y in range(96, 584) if px(base, xx, y) == THUMB) == 231, "BP: props column %d count wrong" % xx
for xx in range(952, 956):
    assert sum(1 for y in range(396, 550) if px(base, xx, y) == THUMB) == 53, "BP: tl column %d count wrong" % xx
# WHEEL-SET FOCUS, PROPS (scroll = 35): props thumb top 332 (96 + 257*35/38);
# tree + timeline stay TOP-PINNED (single-pane paging).
assert px(wprops, 626, 332) == THUMB, "BP: props thumb did not land at y=332 (scroll=35)"
assert px(wprops, 626, 331) == TRACK, "BP: track missing above the props page thumb"
assert px(wprops, 626, 562) == THUMB, "BP: props thumb bottom missing at y=562"
assert px(wprops, 626, 563) == TRACK, "BP: track missing below the props page thumb"
assert px(wprops, 274, 44) == THUMB and px(wprops, 274, 287) == TRACK, "BP: tree thumb moved during a props page"
assert px(wprops, 953, 396) == THUMB and px(wprops, 953, 449) == TRACK, "BP: timeline thumb moved during a props page"
# WHEEL-SET FOCUS, TIMELINE (scroll = 8): tl thumb top 458 (396 + 101*8/13);
# tree + props stay top-pinned.
assert px(wtl, 953, 458) == THUMB, "BP: tl thumb did not land at y=458 (scroll=8)"
assert px(wtl, 953, 457) == TRACK, "BP: track missing above the tl page thumb"
assert px(wtl, 953, 510) == THUMB, "BP: tl thumb bottom missing at y=510"
assert px(wtl, 953, 511) == TRACK, "BP: track missing below the tl page thumb"
assert px(wtl, 274, 44) == THUMB and px(wtl, 274, 287) == TRACK, "BP: tree thumb moved during a tl page"
assert px(wtl, 626, 96) == THUMB and px(wtl, 626, 327) == TRACK, "BP: props thumb moved during a tl page"
# CLICK-SET FOCUS OVERRIDES: tree paged to 45 (thumb 287); props keeps the
# WHEEL offset 1 (thumb 102 - NOT 332, the page target: props did NOT page);
# the timeline band paints NO bar (node 1 carries no clip).
assert px(ctree, 274, 287) == THUMB, "BP: tree thumb did not land at y=287 (scroll=45)"
assert px(ctree, 274, 286) == TRACK, "BP: track missing above the tree page thumb"
assert px(ctree, 626, 102) == THUMB, "BP: props thumb not at the wheel offset y=102 (scroll=1)"
assert px(ctree, 626, 101) == TRACK, "BP: track missing above the wheel-offset props thumb"
assert px(ctree, 626, 333) == TRACK, "BP: props thumb reached the page target y=332 (focus override regressed?)"
for yy in range(396, 550):
    for xx in range(952, 956):
        p = px(ctree, xx, yy)
        assert p != THUMB and p != TRACK, "BP: clicktree tl band painted bar at (%d,%d)" % (xx, yy)
# PREVIEW/GAP NEVER ADOPT: tree paged to 45; props + timeline top-pinned.
assert px(prev, 274, 287) == THUMB, "BP: preview run did not page the default-focus tree"
assert px(prev, 626, 96) == THUMB and px(prev, 626, 327) == TRACK, "BP: preview run moved the props thumb"
assert px(prev, 953, 396) == THUMB and px(prev, 953, 449) == TRACK, "BP: preview run moved the tl thumb"
# HOME/END COLLISION: every bar stays top-pinned (the anim seek scrolls nothing).
assert px(home, 274, 44) == THUMB and px(home, 274, 287) == TRACK, "BP: home run moved the tree thumb"
assert px(home, 626, 96) == THUMB and px(home, 626, 327) == TRACK, "BP: home run moved the props thumb"
assert px(home, 953, 396) == THUMB and px(home, 953, 449) == TRACK, "BP: home run moved the tl thumb"
# ZERO-CAP: the small seed paints NO bar in either run - zero THUMB/TRACK
# pixels ANYWHERE in the content band (y < 588), frames BYTE-IDENTICAL.
for tag, t in (("ctrl", sctrl), ("key", skey)):
    for yy in range(0, 588):
        for xx in range(0, 960):
            p = px(t, xx, yy)
            assert p != THUMB and p != TRACK, "BP: small %s painted bar colors at (%d,%d)" % (tag, xx, yy)
for yy in range(0, 588):
    for xx in range(0, 960):
        assert px(sctrl, xx, yy) == px(skey, xx, yy), \
            "BP: small-run PageDown changed the content frame at (%d,%d)" % (xx, yy)
print("bp px ok (three bars base-pinned 44/96/396; wheel-props to y=332 with tree+tl pinned; wheel-tl to y=458 with tree+props pinned; clicktree tree y=287 + props wheel-offset y=102 + tl bar-free; preview tree y=287 + props/tl pinned; home all pinned; small-seed bar-free + frames identical)")
PYEOF
python3 "$WORK/bp_px.py" "$WORK"
BPP_RC=$?
set -e
[ "$BPP_RC" = "0" ] || { echo "FAIL: scenario BP pixel probe"; exit 1; }
# DETERMINISM: the bp_wheelprops rerun byte-identical.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bp_wheelprops.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBpWheelProps2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bpwheelprops2.out" 2>&1
cmp "$WORK/runBpWheelProps/scene_editor.bmp" "$WORK/runBpWheelProps2/scene_editor.bmp" || { echo "FAIL: scenario BP BMP not deterministic across runs"; exit 1; }
echo "scenario BP green (focus model: wheel-set focus pages props 1->35 (thumb 96->332, tree+tl pinned), wheel-set focus pages tl 1->8 (thumb 396->458), click-set focus overrides the wheel (tree pages 45, props keeps wheel offset 1 - thumb 102 not 332, tl bar-free), preview+gap never adopt (default tree pages), Home stays anim-seek (zero kbd markers), small-seed zero-cap no-ops on props+tl (bar-free, frames identical), doc-neutral on every run, deterministic)"

# ---------------------------------------------------------------
# Scenario BQ (Arc D deepening part 34): MID-PLAY KEYBOARD PAGING - the
# play-lock exemption witness for the KBD_PAGE family. The keyboard page-step
# is PURE view state (it mutates eui.*_scroll/*_acc through the inner PAGE_*
# dispatch, never the doc - the SCROLL_*/PAGE_* exemption family contract per
# R147/R148): the three KBD_PAGE ops join the exemption list beside their
# click twins, so mid-play paging works exactly like mid-play wheel scrolling
# and track-band clicks. THE RUN (bq_play, NON-STRICT per the J/BE idiom -
# mid-play exemptions are the witnesses; strict mode would fail any
# unexpected refusal by design): select node 0, PLAY, PageDown (pages the
# default-focus TREE: "kbd page tree dir=1" + "page tree=45 max=55"), one
# wheel-down over the timeline pane (adopts the focus mid-play + scrolls:
# "scroll tl=1 max=13"), PageDown again (pages the TIMELINE: "kbd page tl
# dir=1" + "page tl=8 max=13"), STOP, save. WITNESSES:
#   - ZERO "refused op=kbdpage*" markers (the exemption holds on BOTH opcodes
#     witnessed - tree + timeline; the props twin shares the identical
#     dispatch shape).
#   - PIXELS: the tree thumb lands at y 287..529 (scroll 45) and the timeline
#     thumb at y 458..510 (scroll 8) INSIDE the play frame (the chrome bars
#     render identically mid-play - the play plan owns only the preview
#     pane's raster); the props thumb stays top-pinned (y 96..326 - the wheel
#     rode the timeline, not props).
#   - DOC NEUTRALITY: the post-play save is BYTE-IDENTICAL to bp_base's save
#     (the load-bearing J/BE idiom: the play instance captured the doc by
#     clone; the keyboard pages touched nothing but the scroll state).
# TEETH (mutation targets, verified red-then-reverted): remove the three
#   KBD_PAGE ops from the play-lock exemption -> bq_play fires ("refused
#   op=kbdpagetree reason=playing" + NO page markers; the thumbs never move -
#   the pixel probe fires). Restore -> green.
# ---------------------------------------------------------------
{ echo "select 0"; echo "play"; echo "key 63277"; echo "scroll 800 400 352"; echo "key 63277"; echo "stop"; echo "save $WORK/runBqPlay/BQ_PLAY"; } > "$WORK/bq_play.script"
mkdir -p "$WORK/runBqPlay"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bq_play.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBqPlay" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" "$APP" > "$WORK/bqplay.out" 2>&1
grep -q "^\[se] checks green" "$WORK/bqplay.out" || { echo "FAIL: scenario BQ not green"; tail -5 "$WORK/bqplay.out"; exit 1; }
# --- MARKER WITNESSES ---
grep -q "^\[se] play started" "$WORK/bqplay.out" || { echo "FAIL: BQ play marker missing"; exit 1; }
grep -q "^\[se] kbd page tree dir=1" "$WORK/bqplay.out" || { echo "FAIL: BQ mid-play tree kbd marker missing"; exit 1; }
grep -q "^\[se] page tree=45 max=55" "$WORK/bqplay.out" || { echo "FAIL: BQ mid-play tree page marker missing"; exit 1; }
grep -q "^\[se] scroll tl=1 max=13" "$WORK/bqplay.out" || { echo "FAIL: BQ mid-play wheel marker missing"; exit 1; }
grep -q "^\[se] kbd page tl dir=1" "$WORK/bqplay.out" || { echo "FAIL: BQ mid-play tl kbd marker missing"; exit 1; }
grep -q "^\[se] page tl=8 max=13" "$WORK/bqplay.out" || { echo "FAIL: BQ mid-play tl page marker missing"; exit 1; }
grep -q "^\[se] stopped ticks=" "$WORK/bqplay.out" || { echo "FAIL: BQ stop marker missing"; exit 1; }
# The exemption holds: ZERO kbd-page refusals mid-play.
grep -q "refused op=kbdpage" "$WORK/bqplay.out" && { echo "FAIL: BQ mid-play run refused a kbd page act (exemption regressed?)"; exit 1; }
# --- DOC NEUTRALITY (the J/BE idiom: post-play save == pre-play save) ---
cmp "$WORK/runBpBase/BP_BASE" "$WORK/runBqPlay/BQ_PLAY" || { echo "FAIL: BQ mid-play paging mutated the doc"; exit 1; }
# --- PIXEL PROBES ---
cat > "$WORK/bq_px.py" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    i = b + x * 3
    return (data[i + 2], data[i + 1], data[i])
THUMB = (95, 105, 125)
TRACK = (16, 17, 22)
play = read_bmp(work + "/runBqPlay/scene_editor.bmp")
# MID-PLAY PAGING PIXELS: tree thumb at scroll 45 (y 287..529), timeline
# thumb at scroll 8 (y 458..510), props top-pinned (y 96..326).
assert px(play, 274, 287) == THUMB, "BQ: tree thumb did not land at y=287 mid-play (scroll=45)"
assert px(play, 274, 286) == TRACK, "BQ: track missing above the mid-play tree thumb"
assert px(play, 274, 529) == THUMB, "BQ: tree thumb bottom missing at y=529"
assert px(play, 953, 458) == THUMB, "BQ: tl thumb did not land at y=458 mid-play (scroll=8)"
assert px(play, 953, 457) == TRACK, "BQ: track missing above the mid-play tl thumb"
assert px(play, 953, 510) == THUMB, "BQ: tl thumb bottom missing at y=510"
assert px(play, 626, 96) == THUMB and px(play, 626, 327) == TRACK, "BQ: props thumb moved mid-play (wheel rode the timeline)"
print("bq px ok (mid-play: tree thumb y=287..529, tl thumb y=458..510, props top-pinned)")
PYEOF
python3 "$WORK/bq_px.py" "$WORK"
BQP_RC=$?
set -e
[ "$BQP_RC" = "0" ] || { echo "FAIL: scenario BQ pixel probe"; exit 1; }
echo "scenario BQ green (mid-play keyboard paging: tree pages 45 + timeline pages 8 under the exemption (zero refused markers), props top-pinned, post-play save byte-identical to the pre-play base (doc-neutral), pixels pinned in the play frame)"

# ---------------------------------------------------------------
# Scenario BR (Arc D deepening part 35): TREE-PANE THUMB-DRAG GESTURE -
# the editor gap list's LAST missing scrollbar interaction (post-R154:
# wheel R16 + reveal R30 + affordances R150/R152 + track-band page-step
# R153 + keyboard page-step R154 + thumb-drag R155). THE DESIGN (documented
# decisions): (a) THUMB-BAND INTERCEPTION - the R153 PASSIVE-indicator
# decision ("a press over the thumb keeps resolving the row behind it") is
# CARVED for the DRAG path: se_ptr_reply's Pass gate classifies the press
# through the core's se_sb_thumb_pane (the composite classifier over the
# THREE per-pane band getters - ONE geometry source) and PASSES a LEFT press
# on a painted THUMB band, so the engine's drag-grip machinery owns it and
# the on_drag lifecycle delivers Start/Move/End. The TRACK bands keep
# Send-ing to the click router's page-step (the gate is thumb-exact - R153's
# witnessed page-steps stay byte-identical). (b) CLICK-VS-DRAG
# DISAMBIGUATION - a ZERO-MOVE press+release on the thumb falls back to the
# CLICK router at the release point (the drag-END tap recursion, the key
# family's part-14 precedent verbatim), whose THUMB band resolves the row
# behind it EXACTLY as pre-part-35 (the bl_thumb shape preserved: "click
# tree sel=8 row=8" - the passive-indicator TAP decision stands; only
# MOVEMENT activates the drag). (c) DRAG MECHANICS - the gesture rides the
# EXISTING DragEv act family (120-123) with a new gesture KIND
# (SE_DRAG_KIND_SBTHUMB) resolved at dispatch (no new opcodes: the kind
# discriminates at the play-lock gate + the dispatch switch); START captures
# the pane + the baseline scroll offset + the grab point (DragState's
# existing pane/base/start_x/start_y fields - no new fields); every MOVE
# applies LIVE (the splitter family's live-geometry shape - scroll is
# view-only chrome state, no commit-at-END granularity); END closes.
# (d) SCROLL MAPPING - grab-offset-relative (the native convention: the
# grab point stays under the cursor, no jump): offset = base + dy*smax/span
# through the core's se_sb_drag_offset (span = se_sb_drag_span(track_h,
# thumb_h), clamped both ends, stale-base clamp included; integer division
# truncates toward zero - oracle-pinned). The wheel accumulator MIRRORS the
# new offset (a dragged window must not snap back - the R153 acc-mirror
# precedent verbatim; the br_acc run witnesses it). (e) FOCUS - a thumb
# drag IS an explicit pane interaction: on()'s DragEv START arm adopts
# kbd_pane through the core se_kbd_scrollable gate (the R154 focus model
# extended; the bs_focus run witnesses the props adoption). (f) PLAY-LOCK -
# pure view state: the lock gate discriminates the gesture kind (a START
# over a thumb band + the MOVE/END/CANCEL twins of an armed SBTHUMB join
# the exemption; splitter/key/handle/blend drags stay authoring-intent
# refusals); the br_playlock run pins mid-play dragging under the exemption
# (the J/BE idiom). SEED: seed_bl.json (100 flat roots - smax 55, thumb
# 243px, span 297; dy=+27 moves EXACTLY +5 rows - 27*55/297 = 5, the
# exact-division witness). Small seed (seed_bls.json, 5 roots) witnesses
# the overflow gate (no bar -> no interception -> the norow fall-through).
# WITNESSES:
#   - CONTINUOUS DRAG-DOWN (br_down): two dragmove lines (+27 then +27 px)
#     move the window 0 -> 5 -> 10 CONTINUOUSLY ("drag move ... from=0
#     to=5" then "from=5 to=10" - the live per-MOVE application), the thumb
#     top lands at y=98 (44 + 297*10/55) with the continuity pins above/
#     below; GRAB-OFFSET PRESERVATION: the grab at y=150 sits 106px below
#     the thumb top (44); the pointer ends at y=204 (+54) and the thumb top
#     moved +54 (44 -> 98) - the grab point stays under the cursor (the
#     marker arithmetic witnesses the exact mapping).
#   - MID-GESTURE STATE (br_mid): the script ends between dragmove and
#     dragup - the fine-grained form's purpose: the frame shows the thumb
#     at the parked offset (y=71, scroll 5) with the gesture still armed.
#     PART 36 FLIP: the armed gesture now paints the grab-highlight (the
#     thumb band flips THUMB->GRAB, 1458 px - the ONLY pre-existing probe
#     the feature flips; every post-drag/non-drag frame stays byte-
#     identical - the BU/BV/BW scenarios + the neutrality battery pin it).
#   - DRAG-UP (br_up): from a paged scroll 45, dragging the thumb UP (-27px)
#     moves 45 -> 40 ("from=45 to=40"), the thumb top lands at y=260.
#   - CLAMPS BOTH ENDS (br_clamptop / br_clampbot): a far-up drag from 45
#     floors at 0 ("from=45 to=0", the thumb returns top-pinned y=44); a
#     far-down drag from 0 caps at 55 ("from=0 to=55", the thumb bottom
#     flush y=583 - the BL cap shape).
#   - TAP FALL-THROUGH (br_tap): "pointer 274 150" (zero-move press ON the
#     thumb) prints the drag lifecycle recognition markers AROUND the
#     byte-identical click outcome ("drag end kind=sbthumb tap pane=tree"
#     + "click tree sel=8 row=8" - the bl_thumb selection preserved).
#   - ACCUMULATOR MIRROR (br_acc): drag to 10 THEN one wheel-down: "scroll
#     tree=11 max=55" (NOT 1 - the dragged offset rides the accumulator;
#     the teeth mutation "drop the mirror" fires THIS marker).
#   - MID-PLAY EXEMPTION (br_playlock): a thumb drag mid-play works under
#     the exemption (ZERO "refused op=drag*" markers), the thumb lands at
#     y=71 inside the play frame, the post-play save is BYTE-IDENTICAL to
#     br_base's (doc-neutral - the J/BE idiom).
#   - OVERFLOW GATE (br_small_ctrl vs br_small_drag): the 5-root tree paints
#     NO bar - the drag hooks take the pre-part-35 path (ZERO sbthumb
#     markers; the dragdown degrades to the norow refusal exactly like
#     bl_small_page) and the two content frames are BYTE-IDENTICAL.
#   - DOC NEUTRALITY + DETERMINISM: every run saves byte-identically; the
#     br_down rerun is byte-identical.
# TEETH (mutation targets, verified red-then-reverted): (1) disable the
#   route-time thumb interception (force the Pass gate to never fire) ->
#   br_down fires (NO "drag start kind=sbthumb" marker; the press degrades
#   to the click router's THUMB fall-through - row-select, the thumb never
#   moves - the pixel probe fires); (2) break the scroll mapping (se_sb_
#   drag_offset returns base instead of base + dy*smax/span) -> br_down
#   fires ("to=0" instead of "to=5" - the thumb stays pinned); (3) drop the
#   play-lock exemption -> br_playlock fires ("refused op=dragstart
#   reason=playing" + NO drag markers; the pixel probe fires). Restore ->
#   green.
# ---------------------------------------------------------------
{ echo "save $WORK/runBrBase/BR_BASE"; } > "$WORK/br_base.script"
{ echo "dragdown 274 150"; echo "dragmove 274 177"; echo "dragmove 274 204"; echo "dragup 274 204"; echo "save $WORK/runBrDown/BR_DOWN"; } > "$WORK/br_down.script"
{ echo "dragdown 274 150"; echo "dragmove 274 177"; } > "$WORK/br_mid.script"
{ echo "pointer 274 500"; echo "dragdown 274 400"; echo "dragmove 274 373"; echo "dragup 274 373"; echo "save $WORK/runBrUp/BR_UP"; } > "$WORK/br_up.script"
{ echo "pointer 274 500"; echo "dragdown 274 400"; echo "dragmove 274 44"; echo "dragup 274 44"; echo "save $WORK/runBrClampTop/BR_CTOP"; } > "$WORK/br_clamptop.script"
{ echo "dragdown 274 150"; echo "dragmove 274 583"; echo "dragup 274 583"; echo "save $WORK/runBrClampBot/BR_CBOT"; } > "$WORK/br_clampbot.script"
{ echo "pointer 274 150"; echo "save $WORK/runBrTap/BR_TAP"; } > "$WORK/br_tap.script"
{ echo "dragdown 274 150"; echo "dragmove 274 177"; echo "dragmove 274 204"; echo "dragup 274 204"; echo "scroll 100 300 192"; echo "save $WORK/runBrAcc/BR_ACC"; } > "$WORK/br_acc.script"
{ echo "play"; echo "dragdown 274 150"; echo "dragmove 274 177"; echo "dragup 274 177"; echo "stop"; echo "save $WORK/runBrPlaylock/BR_PLAYLOCK"; } > "$WORK/br_playlock.script"
{ echo "save $WORK/runBrSmallCtrl/BR_SCTRL"; } > "$WORK/br_small_ctrl.script"
{ echo "dragdown 274 150"; echo "dragmove 274 300"; echo "dragup 274 300"; echo "save $WORK/runBrSmallDrag/BR_SDRAG"; } > "$WORK/br_small_drag.script"
mkdir -p "$WORK/runBrBase" "$WORK/runBrDown" "$WORK/runBrMid" "$WORK/runBrUp" "$WORK/runBrClampTop" "$WORK/runBrClampBot" "$WORK/runBrTap" "$WORK/runBrAcc" "$WORK/runBrPlaylock" "$WORK/runBrSmallCtrl" "$WORK/runBrSmallDrag" "$WORK/runBrDown2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/br_base.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBrBase" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/brbase.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/br_down.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBrDown" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/brdown.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/br_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBrMid" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/brmid.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/br_up.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBrUp" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/brup.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/br_clamptop.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBrClampTop" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/brclamptop.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/br_clampbot.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBrClampBot" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/brclampbot.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/br_tap.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBrTap" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/brtap.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/br_acc.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBrAcc" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bracc.out" 2>&1
# The mid-play run is NON-STRICT per the J/BE/BQ idiom (the exemption is
# the witness; strict mode would fail any unexpected refusal by design).
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/br_playlock.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBrPlaylock" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" "$APP" > "$WORK/brplaylock.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/br_small_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBrSmallCtrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bls.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/brsmallctrl.out" 2>&1
# The small-drag run EXPECTS the norow refusal (the fall-through witness -
# the bl_small_page shape): NON-STRICT, the refusal is the pin.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/br_small_drag.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBrSmallDrag" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bls.json" "$APP" > "$WORK/brsmalldrag.out" 2>&1
grep -q "^\[se] checks green" "$WORK/brbase.out" || { echo "FAIL: scenario BR base not green"; tail -5 "$WORK/brbase.out"; exit 1; }
for f in brdown brmid brup brclamptop brclampbot brtap bracc; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario BR $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# --- MARKER WITNESSES: the drag lifecycle + the exact mapping ---
grep -q "^\[se] drag start kind=sbthumb pane=tree base=0" "$WORK/brdown.out" || { echo "FAIL: BR drag-start marker missing"; exit 1; }
grep -q "^\[se] drag move kind=sbthumb pane=tree from=0 to=5 max=55" "$WORK/brdown.out" || { echo "FAIL: BR first-move marker missing (continuous scroll?)"; exit 1; }
grep -q "^\[se] drag move kind=sbthumb pane=tree from=5 to=10 max=55" "$WORK/brdown.out" || { echo "FAIL: BR second-move marker missing"; exit 1; }
grep -q "^\[se] drag end kind=sbthumb pane=tree final=10" "$WORK/brdown.out" || { echo "FAIL: BR end marker missing"; exit 1; }
grep -q "^\[se] drag move kind=sbthumb pane=tree from=0 to=5 max=55" "$WORK/brmid.out" || { echo "FAIL: BR mid-gesture marker missing"; exit 1; }
grep -q "^\[se] drag end" "$WORK/brmid.out" && { echo "FAIL: BR mid-gesture run ended the gesture (fine-form contract broken?)"; exit 1; }
grep -q "^\[se] page tree=45 max=55" "$WORK/brup.out" || { echo "FAIL: BR page-setup marker missing"; exit 1; }
grep -q "^\[se] drag start kind=sbthumb pane=tree base=45" "$WORK/brup.out" || { echo "FAIL: BR drag-up start marker missing (baseline capture?)"; exit 1; }
grep -q "^\[se] drag move kind=sbthumb pane=tree from=45 to=40 max=55" "$WORK/brup.out" || { echo "FAIL: BR drag-up marker missing"; exit 1; }
grep -q "^\[se] drag end kind=sbthumb pane=tree final=40" "$WORK/brup.out" || { echo "FAIL: BR drag-up end marker missing"; exit 1; }
grep -q "^\[se] drag move kind=sbthumb pane=tree from=45 to=0 max=55" "$WORK/brclamptop.out" || { echo "FAIL: BR top-clamp marker missing"; exit 1; }
grep -q "^\[se] drag move kind=sbthumb pane=tree from=0 to=55 max=55" "$WORK/brclampbot.out" || { echo "FAIL: BR bottom-clamp marker missing"; exit 1; }
# The TAP carve: the drag lifecycle recognition markers AROUND the
# byte-identical click outcome (the bl_thumb selection preserved).
grep -q "^\[se] drag start kind=sbthumb pane=tree base=0" "$WORK/brtap.out" || { echo "FAIL: BR tap drag-start marker missing"; exit 1; }
grep -q "^\[se] drag end kind=sbthumb tap pane=tree" "$WORK/brtap.out" || { echo "FAIL: BR tap marker missing"; exit 1; }
grep -q "^\[se] click tree sel=8 row=8" "$WORK/brtap.out" || { echo "FAIL: BR tap fall-through click marker missing (R153 regression?)"; exit 1; }
# The accumulator mirror: the wheel continues from the DRAGGED offset.
grep -q "^\[se] scroll tree=11 max=55" "$WORK/bracc.out" || { echo "FAIL: BR acc marker missing (mirror dropped?)"; exit 1; }
# The mid-play exemption: ZERO drag refusals + the lifecycle markers present.
grep -q "refused op=drag" "$WORK/brplaylock.out" && { echo "FAIL: BR mid-play run refused a drag act (exemption regressed?)"; exit 1; }
grep -q "^\[se] drag move kind=sbthumb pane=tree from=0 to=5 max=55" "$WORK/brplaylock.out" || { echo "FAIL: BR mid-play drag marker missing"; exit 1; }
grep -q "^\[se] play started" "$WORK/brplaylock.out" || { echo "FAIL: BR play marker missing"; exit 1; }
# DOC NEUTRALITY: the post-play save == the pre-play base save.
cmp "$WORK/runBrBase/BR_BASE" "$WORK/runBrPlaylock/BR_PLAYLOCK" || { echo "FAIL: BR mid-play drag mutated the doc"; exit 1; }
# The small-seed fail-closed: ZERO sbthumb markers + the norow refusal.
grep -q "sbthumb" "$WORK/brsmalldrag.out" && { echo "FAIL: BR small-seed run intercepted a thumb (overflow gate regressed?)"; exit 1; }
grep -q "reason=norow" "$WORK/brsmalldrag.out" || { echo "FAIL: BR small-seed norow refusal missing"; exit 1; }
grep -q "^\[se] checks green" "$WORK/brsmallctrl.out" || { echo "FAIL: BR small control not green"; exit 1; }
# --- PIXEL PROBES ---
cat > "$WORK/br_px.py" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    i = b + x * 3
    return (data[i + 2], data[i + 1], data[i])
THUMB = (95, 105, 125)
TRACK = (16, 17, 22)
GRAB = (140, 155, 185)
down = read_bmp(work + "/runBrDown/scene_editor.bmp")
# CONTINUOUS DRAG-DOWN: scroll 10 -> thumb top 98 (44 + 297*10/55), bottom
# 340 (98 + 243 - 1); the continuity pins above/below. GRAB-OFFSET
# PRESERVATION: grab 150 = thumb_top(44) + 106; end pointer 204 =
# thumb_top(98) + 106 - the grab point stayed under the cursor (the marker
# arithmetic to=5/to=10 witnesses the exact mapping; the pixels pin the
# landed geometry).
assert px(down, 274, 98) == THUMB, "BR: tree thumb did not land at y=98 (scroll=10)"
assert px(down, 274, 97) == TRACK, "BR: track missing above the dragged tree thumb"
assert px(down, 274, 340) == THUMB, "BR: tree thumb bottom missing at y=340"
assert px(down, 274, 341) == TRACK, "BR: track missing below the dragged tree thumb"
# MID-GESTURE: the parked offset (scroll 5) -> thumb top 71 (44 + 297*5/55).
# PART 36: the gesture is LIVE at the final frame, so the thumb paints the
# grab-highlight tint (SBGRB) instead of the resting SBTHB - the deliberate
# feature flip (the BU scenario witnesses the full lifecycle).
mid = read_bmp(work + "/runBrMid/scene_editor.bmp")
assert px(mid, 274, 71) == GRAB, "BR: mid-gesture thumb did not park at y=71 (scroll=5)"
assert px(mid, 274, 70) == TRACK, "BR: track missing above the mid-gesture thumb"
assert px(mid, 274, 313) == GRAB, "BR: mid-gesture thumb bottom missing at y=313"
assert px(mid, 274, 314) == TRACK, "BR: track missing below the mid-gesture thumb"
# DRAG-UP: from scroll 45, -27px -> 40; thumb top 260 (44 + 297*40/55).
up = read_bmp(work + "/runBrUp/scene_editor.bmp")
assert px(up, 274, 260) == THUMB, "BR: drag-up thumb did not land at y=260 (scroll=40)"
assert px(up, 274, 259) == TRACK, "BR: track missing above the drag-up thumb"
assert px(up, 274, 502) == THUMB, "BR: drag-up thumb bottom missing at y=502"
assert px(up, 274, 503) == TRACK, "BR: track missing below the drag-up thumb"
# TOP CLAMP: the far-up drag floors at 0 -> the thumb returns top-pinned
# (y 44..286 - the BL base shape).
ct = read_bmp(work + "/runBrClampTop/scene_editor.bmp")
assert px(ct, 274, 44) == THUMB, "BR: top-clamp thumb did not return to y=44"
assert px(ct, 274, 286) == THUMB, "BR: top-clamp thumb bottom missing at y=286"
assert px(ct, 274, 287) == TRACK, "BR: track missing below the top-clamp thumb"
# BOTTOM CLAMP: the far-down drag caps at 55 -> bottom-flush (y 341..583 -
# the BL cap shape); y=584 is the status band (NOT thumb).
cb = read_bmp(work + "/runBrClampBot/scene_editor.bmp")
assert px(cb, 274, 341) == THUMB, "BR: bottom-clamp thumb did not land at y=341"
assert px(cb, 274, 583) == THUMB, "BR: bottom-clamp thumb missing at y=583"
assert px(cb, 274, 584) != THUMB, "BR: thumb painted past the track bottom (y=584)"
# MID-PLAY: the dragged thumb (scroll 5 -> y=71) renders inside the play
# frame (the chrome bars paint identically mid-play - the BQ precedent).
play = read_bmp(work + "/runBrPlaylock/scene_editor.bmp")
assert px(play, 274, 71) == THUMB, "BR: mid-play thumb did not land at y=71"
assert px(play, 274, 70) == TRACK, "BR: track missing above the mid-play thumb"
# SMALL-SEED FAIL-CLOSED: NO bar pixels ANYWHERE in the content band in
# EITHER run, and the two frames are BYTE-IDENTICAL there (the norow
# refusal changed nothing).
for tag, t in (("ctrl", read_bmp(work + "/runBrSmallCtrl/scene_editor.bmp")), ("drag", read_bmp(work + "/runBrSmallDrag/scene_editor.bmp"))):
    for yy in range(0, 588):
        for xx in range(0, 960):
            p = px(t, xx, yy)
            assert p != THUMB and p != TRACK, "BR: small %s painted bar colors at (%d,%d)" % (tag, xx, yy)
sctrl = read_bmp(work + "/runBrSmallCtrl/scene_editor.bmp")
sdrag = read_bmp(work + "/runBrSmallDrag/scene_editor.bmp")
for yy in range(0, 588):
    for xx in range(0, 960):
        assert px(sctrl, xx, yy) == px(sdrag, xx, yy), "BR: small-run drag changed the content frame at (%d,%d)" % (xx, yy)
print("br px ok (drag-down 0->5->10 thumb y=98..340 + grab-offset preserved; mid-gesture y=71..313 GRAB-tinted (part 36); drag-up 45->40 y=260..502; top clamp y=44..286; bottom clamp y=341..583; mid-play y=71; small-seed bar-free + frames identical)")
PYEOF
python3 "$WORK/br_px.py" "$WORK"
BRR_RC=$?
set -e
[ "$BRR_RC" = "0" ] || { echo "FAIL: scenario BR pixel probe"; exit 1; }
# DETERMINISM: the br_down rerun byte-identical.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/br_down.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBrDown2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/brdown2.out" 2>&1
cmp "$WORK/runBrDown/scene_editor.bmp" "$WORK/runBrDown2/scene_editor.bmp" || { echo "FAIL: scenario BR BMP not deterministic across runs"; exit 1; }
echo "scenario BR green (tree thumb-drag: continuous drag-down 0->5->10 with grab-offset preservation (thumb y=98..340), mid-gesture park y=71 grab-highlight-tinted (part 36), drag-up 45->40 (y=260..502), clamps both ends (y=44 top / y=583 bottom-flush), tap fall-through (sel=8 row=8 byte-identical), accumulator mirror (wheel continues 10->11), mid-play exemption (zero refusals, doc-neutral save), small-seed fail-closed (norow + bar-free + frames identical), deterministic)"

# ---------------------------------------------------------------
# Scenario BS (Arc D deepening part 35): PROPS-PANE THUMB-DRAG + the
# FOCUS-ADOPTION witness. The props bar (seed_bp.json: node 0 carries 60
# props - smax 38, thumb 231px at y 96..326, span 257) gets the same drag
# treatment, plus the two witnesses the tree-only seed cannot carry:
#   - PARTIAL MAPPING (bs_partial): dy=+128 -> 128*38/257 = 18.92 -> 18
#     (the TRUNCATION-toward-zero pin the oracle suite carries - floor
#     would give 19), thumb top y=217 (96 + 257*18/38); CROSS-PANE
#     ISOLATION: the tree + timeline thumbs stay top-pinned through the
#     props drag (one pane's bar never leaks into another).
#   - CAP (bs_cap): dy=+257 (= the full span) reaches smax EXACTLY
#     (257*38/257 = 38), thumb bottom-flush y=353..583.
#   - TAP (bs_tap): the zero-move press on the props thumb falls through
#     to the field editor behind it ("click props row=7 field=body_half" -
#     the bn_thumb outcome preserved byte-identically).
#   - FOCUS ADOPTION (bs_focus): the drag IS an explicit pane interaction -
#     on()'s DragEv START arm adopts kbd_pane=PROPS (the R154 focus model
#     extended to the gesture; the click-degrade + wheel adoption sites
#     never see a Passed press), so the FOLLOWING PageDown pages PROPS
#     ("kbd page props dir=1" + "page props=38 max=38" - 18 + 34 = 52
#     clamps at the cap; the tree stays pinned - the adoption moved).
#   - MID-PLAY (bs_playlock) + SMALL-SEED (bs_small: seed_bps - 12 fields
#     + 2 props overflow NOTHING, the props column paints no bar, ZERO
#     sbthumb markers) + DETERMINISM (bs_partial rerun).
# TEETH: (1) drop the DragEv START focus adoption -> bs_focus fires ("kbd
#   page tree" instead of "kbd page props" - the default focus never moved);
#   (2) drop the props branch of the START resolver -> bs_partial fires
#   (reason=nograb - the press grabs nothing); (3) break the props span
#   (se_sb_drag_span returns track_h) -> bs_partial fires ("to=2" instead
#   of 18 - the wrong denominator). Restore -> green.
# ---------------------------------------------------------------
{ echo "select 0"; echo "save $WORK/runBsBase/BS_BASE"; } > "$WORK/bs_base.script"
{ echo "select 0"; echo "dragdown 626 200"; echo "dragmove 626 328"; echo "dragup 626 328"; echo "save $WORK/runBsPartial/BS_PARTIAL"; } > "$WORK/bs_partial.script"
{ echo "select 0"; echo "dragdown 626 200"; echo "dragmove 626 457"; echo "dragup 626 457"; echo "save $WORK/runBsCap/BS_CAP"; } > "$WORK/bs_cap.script"
{ echo "select 0"; echo "pointer 626 200"; echo "save $WORK/runBsTap/BS_TAP"; } > "$WORK/bs_tap.script"
{ echo "select 0"; echo "dragdown 626 200"; echo "dragmove 626 328"; echo "dragup 626 328"; echo "key 63277"; echo "save $WORK/runBsFocus/BS_FOCUS"; } > "$WORK/bs_focus.script"
{ echo "select 0"; echo "play"; echo "dragdown 626 200"; echo "dragmove 626 328"; echo "dragup 626 328"; echo "stop"; echo "save $WORK/runBsPlaylock/BS_PLAYLOCK"; } > "$WORK/bs_playlock.script"
{ echo "select 0"; echo "dragdown 626 200"; echo "dragmove 626 328"; echo "dragup 626 328"; echo "save $WORK/runBsSmall/BS_SMALL"; } > "$WORK/bs_small.script"
mkdir -p "$WORK/runBsBase" "$WORK/runBsPartial" "$WORK/runBsCap" "$WORK/runBsTap" "$WORK/runBsFocus" "$WORK/runBsPlaylock" "$WORK/runBsSmall" "$WORK/runBsPartial2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bs_base.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBsBase" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bsbase.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bs_partial.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBsPartial" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bspartial.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bs_cap.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBsCap" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bscap.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bs_tap.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBsTap" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bstap.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bs_focus.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBsFocus" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bsfocus.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bs_playlock.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBsPlaylock" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" "$APP" > "$WORK/bsplaylock.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bs_small.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBsSmall" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bps.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bsmall.out" 2>&1
for f in bsbase bspartial bscap bstap bsfocus bsmall; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario BS $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
grep -q "^\[se] drag start kind=sbthumb pane=props base=0" "$WORK/bspartial.out" || { echo "FAIL: BS drag-start marker missing"; exit 1; }
grep -q "^\[se] drag move kind=sbthumb pane=props from=0 to=18 max=38" "$WORK/bspartial.out" || { echo "FAIL: BS partial-move marker missing (truncation pin?)"; exit 1; }
grep -q "^\[se] drag end kind=sbthumb pane=props final=18" "$WORK/bspartial.out" || { echo "FAIL: BS end marker missing"; exit 1; }
grep -q "^\[se] drag move kind=sbthumb pane=props from=0 to=38 max=38" "$WORK/bscap.out" || { echo "FAIL: BS cap marker missing"; exit 1; }
grep -q "^\[se] drag end kind=sbthumb tap pane=props" "$WORK/bstap.out" || { echo "FAIL: BS tap marker missing"; exit 1; }
grep -q "^\[se] click props row=7 field=body_half" "$WORK/bstap.out" || { echo "FAIL: BS tap fall-through marker missing (R153 regression?)"; exit 1; }
# The focus adoption: the PageDown AFTER the drag pages PROPS (not the
# default tree) - the drag-set focus is the THIRD setter beside the
# click-degrade + wheel (BP's witnesses).
grep -q "^\[se] kbd page props dir=1" "$WORK/bsfocus.out" || { echo "FAIL: BS focus marker missing (drag-set focus regressed?)"; exit 1; }
grep -q "^\[se] page props=38 max=38" "$WORK/bsfocus.out" || { echo "FAIL: BS focus page marker missing"; exit 1; }
grep -q "^\[se] kbd page tree" "$WORK/bsfocus.out" && { echo "FAIL: BS focus run paged the tree (adoption regressed?)"; exit 1; }
# Mid-play: zero drag refusals + the lifecycle present.
grep -q "refused op=drag" "$WORK/bsplaylock.out" && { echo "FAIL: BS mid-play run refused a drag act"; exit 1; }
grep -q "^\[se] drag move kind=sbthumb pane=props from=0 to=18 max=38" "$WORK/bsplaylock.out" || { echo "FAIL: BS mid-play drag marker missing"; exit 1; }
# DOC NEUTRALITY: the post-play save == the pre-play base save.
cmp "$WORK/runBsBase/BS_BASE" "$WORK/runBsPlaylock/BS_PLAYLOCK" || { echo "FAIL: BS mid-play drag mutated the doc"; exit 1; }
# Small-seed fail-closed: ZERO sbthumb markers (no bar -> no interception).
grep -q "sbthumb" "$WORK/bsmall.out" && { echo "FAIL: BS small-seed run intercepted a thumb"; exit 1; }
# --- PIXEL PROBES ---
cat > "$WORK/bs_px.py" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    i = b + x * 3
    return (data[i + 2], data[i + 1], data[i])
THUMB = (95, 105, 125)
TRACK = (16, 17, 22)
part = read_bmp(work + "/runBsPartial/scene_editor.bmp")
# PARTIAL: scroll 18 -> props thumb top 217 (96 + 257*18/38 = 121.7 -> 121),
# bottom 447 (217 + 231 - 1). CROSS-PANE ISOLATION: tree + timeline pinned.
assert px(part, 626, 217) == THUMB, "BS: props thumb did not land at y=217 (scroll=18)"
assert px(part, 626, 216) == TRACK, "BS: track missing above the props thumb"
assert px(part, 626, 447) == THUMB, "BS: props thumb bottom missing at y=447"
assert px(part, 626, 448) == TRACK, "BS: track missing below the props thumb"
assert px(part, 274, 44) == THUMB and px(part, 274, 287) == TRACK, "BS: tree thumb moved during a props drag"
assert px(part, 953, 396) == THUMB and px(part, 953, 449) == TRACK, "BS: tl thumb moved during a props drag"
# CAP: scroll 38 -> bottom-flush (y 353..583); y=584 is the status band.
cap = read_bmp(work + "/runBsCap/scene_editor.bmp")
assert px(cap, 626, 353) == THUMB, "BS: cap thumb did not land at y=353"
assert px(cap, 626, 352) == TRACK, "BS: track missing above the cap thumb"
assert px(cap, 626, 583) == THUMB, "BS: cap thumb missing at y=583"
assert px(cap, 626, 584) != THUMB, "BS: thumb painted past the track bottom (y=584)"
# FOCUS: the page clamped props at 38 -> bottom-flush; tree pinned (the
# adoption moved the focus OFF the tree).
focus = read_bmp(work + "/runBsFocus/scene_editor.bmp")
assert px(focus, 626, 353) == THUMB, "BS: focus-run props thumb did not land at y=353 (page clamped at 38?)"
assert px(focus, 626, 583) == THUMB, "BS: focus-run props thumb bottom missing at y=583"
assert px(focus, 274, 44) == THUMB and px(focus, 274, 287) == TRACK, "BS: focus-run tree thumb moved (adoption regressed?)"
# MID-PLAY: the dragged thumb (scroll 18 -> y=217) inside the play frame.
play = read_bmp(work + "/runBsPlaylock/scene_editor.bmp")
assert px(play, 626, 217) == THUMB, "BS: mid-play props thumb did not land at y=217"
# SMALL-SEED: the fail-closed witness is MARKER-LEVEL (zero sbthumb markers
# - asserted above); the bar-free GEOMETRY is pinned by BP's small-seed
# probe (zero THUMB/TRACK pixels across the whole content band), so this
# run adds no pixel assertion (its tap opened the field-editor overlay,
# whose paint colors are outside the scrollbar palette's witness scope).
print("bs px ok (partial 0->18 thumb y=217..447 + tree/tl pinned; cap y=353..583 bottom-flush; focus page clamps y=353 + tree pinned; mid-play y=217)")
PYEOF
python3 "$WORK/bs_px.py" "$WORK"
BSS_RC=$?
set -e
[ "$BSS_RC" = "0" ] || { echo "FAIL: scenario BS pixel probe"; exit 1; }
# DETERMINISM: the bs_partial rerun byte-identical.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bs_partial.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBsPartial2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bspartial2.out" 2>&1
cmp "$WORK/runBsPartial/scene_editor.bmp" "$WORK/runBsPartial2/scene_editor.bmp" || { echo "FAIL: scenario BS BMP not deterministic across runs"; exit 1; }
echo "scenario BS green (props thumb-drag: partial 0->18 truncation pin (thumb y=217..447, tree+tl pinned), cap y=353..583 bottom-flush, tap fall-through (row=7 body_half), focus adoption (PageDown pages props 18->38 clamp, tree pinned), mid-play exemption (doc-neutral save), small-seed fail-closed (zero sbthumb markers), deterministic)"

# ---------------------------------------------------------------
# Scenario BT (Arc D deepening part 35): TIMELINE-PANE THUMB-DRAG - the
# third bar's drag treatment (seed_bp.json: node 0's 20-track clip - smax
# 13, thumb 53px at y 396..448, span 101). THE WITNESSES:
#   - PARTIAL (bt_partial): dy=+50 -> 50*13/101 = 6.43 -> 6, thumb top
#     y=442 (396 + 101*6/13 = 46.6 -> 46); CROSS-PANE ISOLATION: tree +
#     props pinned.
#   - CAP (bt_cap): dy=+101 (= the full span) reaches smax EXACTLY, thumb
#     bottom-flush y=497..549 (the BM cap shape). GRAB-OFFSET: the grab at
#     y=420 sits 24px below the thumb top (396); the pointer ends at 521
#     (+101) and the thumb top moved +101 (396 -> 497) - preserved.
#   - TAP (bt_tap): the zero-move press on the timeline thumb falls through
#     to the zone resolution behind it ("click timeline x=953 y=420 t=2" -
#     the bm_thumb seek outcome preserved byte-identically).
#   - MID-PLAY (bt_playlock) + DETERMINISM (bt_partial rerun).
# TEETH: (1) drop the timeline branch of the START resolver -> bt_partial
#   fires (reason=nograb); (2) drop the route-time thumb Pass gate ->
#   bt_partial fires (the press degrades to the BM thumb fall-through -
#   seek, the thumb never moves - the pixel probe fires); (3) drop the
#   play-lock exemption -> bt_playlock fires (reason=playing). Restore ->
#   green.
# ---------------------------------------------------------------
{ echo "select 0"; echo "save $WORK/runBtBase/BT_BASE"; } > "$WORK/bt_base.script"
{ echo "select 0"; echo "dragdown 953 420"; echo "dragmove 953 470"; echo "dragup 953 470"; echo "save $WORK/runBtPartial/BT_PARTIAL"; } > "$WORK/bt_partial.script"
{ echo "select 0"; echo "dragdown 953 420"; echo "dragmove 953 521"; echo "dragup 953 521"; echo "save $WORK/runBtCap/BT_CAP"; } > "$WORK/bt_cap.script"
{ echo "select 0"; echo "pointer 953 420"; echo "save $WORK/runBtTap/BT_TAP"; } > "$WORK/bt_tap.script"
{ echo "select 0"; echo "play"; echo "dragdown 953 420"; echo "dragmove 953 470"; echo "dragup 953 470"; echo "stop"; echo "save $WORK/runBtPlaylock/BT_PLAYLOCK"; } > "$WORK/bt_playlock.script"
mkdir -p "$WORK/runBtBase" "$WORK/runBtPartial" "$WORK/runBtCap" "$WORK/runBtTap" "$WORK/runBtPlaylock" "$WORK/runBtPartial2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bt_base.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBtBase" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/btbase.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bt_partial.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBtPartial" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/btpartial.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bt_cap.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBtCap" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/btcap.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bt_tap.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBtTap" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bttap.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bt_playlock.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBtPlaylock" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" "$APP" > "$WORK/btplaylock.out" 2>&1
for f in btbase btpartial btcap bttap; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario BT $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
grep -q "^\[se] drag start kind=sbthumb pane=timeline base=0" "$WORK/btpartial.out" || { echo "FAIL: BT drag-start marker missing"; exit 1; }
grep -q "^\[se] drag move kind=sbthumb pane=timeline from=0 to=6 max=13" "$WORK/btpartial.out" || { echo "FAIL: BT partial-move marker missing"; exit 1; }
grep -q "^\[se] drag end kind=sbthumb pane=timeline final=6" "$WORK/btpartial.out" || { echo "FAIL: BT end marker missing"; exit 1; }
grep -q "^\[se] drag move kind=sbthumb pane=timeline from=0 to=13 max=13" "$WORK/btcap.out" || { echo "FAIL: BT cap marker missing"; exit 1; }
grep -q "^\[se] drag end kind=sbthumb tap pane=timeline" "$WORK/bttap.out" || { echo "FAIL: BT tap marker missing"; exit 1; }
grep -q "^\[se] click timeline x=953 y=420 t=2" "$WORK/bttap.out" || { echo "FAIL: BT tap fall-through marker missing (R153 regression?)"; exit 1; }
grep -q "refused op=drag" "$WORK/btplaylock.out" && { echo "FAIL: BT mid-play run refused a drag act"; exit 1; }
grep -q "^\[se] drag move kind=sbthumb pane=timeline from=0 to=6 max=13" "$WORK/btplaylock.out" || { echo "FAIL: BT mid-play drag marker missing"; exit 1; }
# DOC NEUTRALITY: the post-play save == the pre-play base save.
cmp "$WORK/runBtBase/BT_BASE" "$WORK/runBtPlaylock/BT_PLAYLOCK" || { echo "FAIL: BT mid-play drag mutated the doc"; exit 1; }
# --- PIXEL PROBES ---
cat > "$WORK/bt_px.py" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    i = b + x * 3
    return (data[i + 2], data[i + 1], data[i])
THUMB = (95, 105, 125)
TRACK = (16, 17, 22)
part = read_bmp(work + "/runBtPartial/scene_editor.bmp")
# PARTIAL: scroll 6 -> tl thumb top 442 (396 + 101*6/13 = 46.6 -> 46),
# bottom 494 (442 + 53 - 1). CROSS-PANE ISOLATION: tree + props pinned.
assert px(part, 953, 442) == THUMB, "BT: tl thumb did not land at y=442 (scroll=6)"
assert px(part, 953, 441) == TRACK, "BT: track missing above the tl thumb"
assert px(part, 953, 494) == THUMB, "BT: tl thumb bottom missing at y=494"
assert px(part, 953, 495) == TRACK, "BT: track missing below the tl thumb"
assert px(part, 274, 44) == THUMB and px(part, 274, 287) == TRACK, "BT: tree thumb moved during a tl drag"
assert px(part, 626, 96) == THUMB and px(part, 626, 327) == TRACK, "BT: props thumb moved during a tl drag"
# CAP: scroll 13 -> bottom-flush (y 497..549 - the BM cap shape); y=550 is
# below the track (NOT thumb).
cap = read_bmp(work + "/runBtCap/scene_editor.bmp")
assert px(cap, 953, 497) == THUMB, "BT: cap thumb did not land at y=497"
assert px(cap, 953, 496) == TRACK, "BT: track missing above the cap thumb"
assert px(cap, 953, 549) == THUMB, "BT: cap thumb missing at y=549"
assert px(cap, 953, 550) != THUMB, "BT: thumb painted past the track bottom (y=550)"
# MID-PLAY: the dragged thumb (scroll 6 -> y=442) inside the play frame.
play = read_bmp(work + "/runBtPlaylock/scene_editor.bmp")
assert px(play, 953, 442) == THUMB, "BT: mid-play tl thumb did not land at y=442"
assert px(play, 953, 441) == TRACK, "BT: track missing above the mid-play tl thumb"
print("bt px ok (partial 0->6 thumb y=442..494 + tree/props pinned; cap y=497..549 bottom-flush; mid-play y=442)")
PYEOF
python3 "$WORK/bt_px.py" "$WORK"
BTT_RC=$?
set -e
[ "$BTT_RC" = "0" ] || { echo "FAIL: scenario BT pixel probe"; exit 1; }
# DETERMINISM: the bt_partial rerun byte-identical.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bt_partial.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBtPartial2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/btpartial2.out" 2>&1
cmp "$WORK/runBtPartial/scene_editor.bmp" "$WORK/runBtPartial2/scene_editor.bmp" || { echo "FAIL: scenario BT BMP not deterministic across runs"; exit 1; }
echo "scenario BT green (timeline thumb-drag: partial 0->6 (thumb y=442..494, tree+props pinned), cap y=497..549 bottom-flush with grab-offset preserved, tap fall-through (seek t=2), mid-play exemption, deterministic)"

# ---------------------------------------------------------------
# Scenario BU (Arc D deepening part 36): TREE-PANE GRAB-HIGHLIGHT LIFECYCLE
# - the R155 gesture's deferred visual affordance ("mid-drag thumb tint",
# the gap-list #1 post-R155). While an SBTHUMB drag is LIVE on the tree
# pane, the thumb paints the brighter SBGRB slate (140,155,185 - a
# luminance lift of the resting SBTHB 95,105,125) instead of SBTHB; the
# gesture ending removes it on the very next frame. THE WIRING (the arc's
# paint-layer change): SeDragPreview gains ONE field (`pane`) and
# se_drg_preview carries the SBTHUMB kind through it (active + kind + pane -
# the whole signal; the scroll offset rides the app's mirrors, NOT the
# preview struct); se_r_tree/se_r_props gain the dprev parameter (the
# timeline already carried it) and each bar paint gates its thumb color
# through render.blood's se_sb_grabbed triple predicate (active AND kind ==
# SE_DRAG_KIND_SBTHUMB AND pane match - nested ifs, fail-closed). DESIGN
# DECISION (documented): THUMB TINT, not a ghost track marker - the standard
# scrollbar idiom, the cleanest fit for the paint layer (one color swap at
# the existing thumb rect, no new geometry), and the tint FOLLOWS the moving
# thumb (the R155 grab-offset feedback reads as one coherent gesture).
# SEED: seed_bl.json (100 flat roots - smax 55, thumb 243px cols 272..277,
# span 297; dy=+27 moves EXACTLY +5 rows). RUNS:
#   - START-SHOWS (bu_start): the script ends AT the drag START (zero-move
#     press held) - the thumb at the BASELINE offset (y 44..286) paints
#     GRAB (the highlight appears the instant the gesture arms, before any
#     movement); ZERO SBTHB pixels remain in the bar column (the tint REPLACES
#     the resting color, never stacks over it).
#   - MID-PERSISTS (bu_mid): after one MOVE (scroll 5) the tint FOLLOWS the
#     thumb to its parked position (y 71..313) - the highlight tracks the
#     live geometry (the R155 feedback + the part-36 affordance as ONE
#     gesture); track visible above (y 44..70) and below (y 314..583).
#   - END-REMOVES (bu_end): the dragup closes the gesture - the final frame
#     carries ZERO GRAB pixels ANYWHERE in the frame and the thumb rests at
#     the parked offset (y 71..313) in SBTHB (the highlight dies with the
#     gesture; the saved doc is untouched).
#   - NON-DRAG CONTROL (bu_ctrl): a plain save frame (no gesture ever) -
#     ZERO GRAB pixels ANYWHERE and the thumb at the baseline (y 44..286) in
#     SBTHB (the neutrality contract INSIDE the scenario: the highlight is
#     drag-only by construction - se_sb_grabbed's active gate).
#   - DETERMINISM: the bu_mid rerun is byte-identical.
# NEUTRALITY (the AK-flip battery, run OUT-OF-BAND against the HEAD binary):
#   every non-drag frame is BYTE-IDENTICAL HEAD-vs-current (the six-scenario
#   battery: base/page/all-bars/wheel+kbd-page/mid-play/post-drag frames);
#   the ONLY differing frame shape is the SBTHUMB-live one, quantified here
#   and in BV/BW (tree: EXACTLY 1458 flipped pixels, ALL thumb->grab, ALL
#   inside the y 71..313 x 272..277 band - zero other pixels move).
# TEETH (mutation targets, verified red-then-reverted): (1) disable the
#   highlight paint (force se_sb_grabbed to return false) -> bu_start/bu_mid
#   fire (ZERO GRAB pixels; the thumb stays SBTHB mid-drag - the pixel probe
#   fires); (2) break the pane gate (se_sb_grabbed returns true on active +
#   kind without the pane match) -> BV's isolation probe fires (the tree +
#   timeline thumbs tint during a props drag - one pane's drag leaks into
#   another's thumb). Restore -> green.
# ---------------------------------------------------------------
{ echo "dragdown 274 150"; } > "$WORK/bu_start.script"
{ echo "dragdown 274 150"; echo "dragmove 274 177"; } > "$WORK/bu_mid.script"
{ echo "dragdown 274 150"; echo "dragmove 274 177"; echo "dragup 274 177"; echo "save $WORK/runBuEnd/BU_END"; } > "$WORK/bu_end.script"
{ echo "save $WORK/runBuCtrl/BU_CTRL"; } > "$WORK/bu_ctrl.script"
mkdir -p "$WORK/runBuStart" "$WORK/runBuMid" "$WORK/runBuEnd" "$WORK/runBuCtrl" "$WORK/runBuMid2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bu_start.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBuStart" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bustart.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bu_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBuMid" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bumid.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bu_end.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBuEnd" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/buend.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bu_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBuCtrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/buctrl.out" 2>&1
for f in bustart bumid buend buctrl; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario BU $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
grep -q "^\[se] drag start kind=sbthumb pane=tree base=0" "$WORK/bustart.out" || { echo "FAIL: BU start marker missing"; exit 1; }
grep -q "^\[se] drag move kind=sbthumb pane=tree from=0 to=5 max=55" "$WORK/bumid.out" || { echo "FAIL: BU mid marker missing"; exit 1; }
grep -q "^\[se] drag end kind=sbthumb pane=tree final=5" "$WORK/buend.out" || { echo "FAIL: BU end marker missing"; exit 1; }
# --- PIXEL PROBES ---
cat > "$WORK/bu_px.py" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    i = b + x * 3
    return (data[i + 2], data[i + 1], data[i])
GRAB = (140, 155, 185)
THUMB = (95, 105, 125)
TRACK = (16, 17, 22)
BAR_X = range(272, 278)
def grab_pixels(t):
    out = []
    for y in range(t[3]):
        for x in range(t[2]):
            if px(t, x, y) == GRAB:
                out.append((x, y))
    return out
def band_ok(pixels, xlo, xhi, ylo, yhi):
    for (x, y) in pixels:
        if not (xlo <= x < xhi and ylo <= y < yhi):
            return False
    return True
# START-SHOWS: the armed gesture tints the BASELINE thumb (y 44..286, the
# 243px thumb at scroll 0) - EXACTLY the band, zero SBTHB left in the column.
start = read_bmp(work + "/runBuStart/scene_editor.bmp")
gp = grab_pixels(start)
assert len(gp) == 1458, "BU: start GRAB count %d != 1458 (243 x 6)" % len(gp)
assert band_ok(gp, 272, 278, 44, 287), "BU: start GRAB leaked outside the baseline thumb band"
assert px(start, 274, 44) == GRAB and px(start, 274, 286) == GRAB, "BU: start thumb edges not tinted"
assert px(start, 274, 287) == TRACK, "BU: track missing below the start thumb"
for xx in BAR_X:
    assert sum(1 for y in range(44, 584) if px(start, xx, y) == THUMB) == 0, "BU: start column %d kept SBTHB" % xx
# MID-PERSISTS: after the MOVE the tint FOLLOWS the thumb (scroll 5 ->
# y 71..313); track above (44..70) + below (314..583).
mid = read_bmp(work + "/runBuMid/scene_editor.bmp")
gp = grab_pixels(mid)
assert len(gp) == 1458, "BU: mid GRAB count %d != 1458" % len(gp)
assert band_ok(gp, 272, 278, 71, 314), "BU: mid GRAB leaked outside the parked thumb band"
assert px(mid, 274, 71) == GRAB and px(mid, 274, 313) == GRAB, "BU: mid thumb edges not tinted"
assert px(mid, 274, 70) == TRACK and px(mid, 274, 314) == TRACK, "BU: track missing around the mid thumb"
# END-REMOVES: the closed gesture leaves ZERO GRAB pixels ANYWHERE and the
# thumb rests at the parked offset in SBTHB.
end = read_bmp(work + "/runBuEnd/scene_editor.bmp")
assert len(grab_pixels(end)) == 0, "BU: end frame kept GRAB pixels (highlight outlived the gesture?)"
assert px(end, 274, 71) == THUMB and px(end, 274, 313) == THUMB, "BU: end thumb not resting at y=71..313"
# NON-DRAG CONTROL: ZERO GRAB pixels ANYWHERE; baseline thumb in SBTHB.
ctrl = read_bmp(work + "/runBuCtrl/scene_editor.bmp")
assert len(grab_pixels(ctrl)) == 0, "BU: non-drag control frame painted GRAB (neutrality regressed?)"
assert px(ctrl, 274, 44) == THUMB and px(ctrl, 274, 286) == THUMB and px(ctrl, 274, 287) == TRACK, "BU: control thumb wrong at baseline"
print("bu px ok (start tint y=44..286 1458px zero SBTHB in column; mid follows to y=71..313; end zero GRAB + thumb rests SBTHB; control zero GRAB + baseline thumb)")
PYEOF
python3 "$WORK/bu_px.py" "$WORK"
BUU_RC=$?
set -e
[ "$BUU_RC" = "0" ] || { echo "FAIL: scenario BU pixel probe"; exit 1; }
# DETERMINISM: the bu_mid rerun byte-identical.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bu_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBuMid2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bumid2.out" 2>&1
cmp "$WORK/runBuMid/scene_editor.bmp" "$WORK/runBuMid2/scene_editor.bmp" || { echo "FAIL: scenario BU BMP not deterministic across runs"; exit 1; }
echo "scenario BU green (tree grab-highlight: start-shows (baseline thumb y=44..286 tinted, 1458px, zero SBTHB in column), mid-persists (tint follows to y=71..313), end-removes (zero GRAB + thumb rests SBTHB), non-drag control (zero GRAB anywhere), deterministic)"

# ---------------------------------------------------------------
# Scenario BV (Arc D deepening part 36): PROPS-PANE GRAB-HIGHLIGHT + the
# CROSS-PANE ISOLATION witness. The props bar (seed_bp.json: node 0 carries
# 60 props - smax 38, thumb 231px cols 624..629, span 257) gets the same
# tint treatment, plus the witness the tree-only seed cannot carry: the
# element-wise pane gate tints ONLY the dragged bar - the tree + timeline
# thumbs keep their resting SBTHB through a props drag (one pane's drag
# never leaks into another's thumb - the BS/BT isolation shape extended to
# the highlight). RUNS:
#   - MID + ISOLATION (bv_mid): dy=+128 -> scroll 18 (the truncation pin),
#     props thumb y 217..447 GRAB (1386px = 231 x 6); the tree thumb
#     (y 44..286) + the timeline thumb (y 396..448) stay SBTHB with ZERO
#     GRAB pixels in THEIR columns.
#   - END-REMOVES (bv_end): the dragup closes the gesture - ZERO GRAB
#     pixels ANYWHERE; the props thumb rests at y 217..447 in SBTHB.
#   - NON-DRAG CONTROL (bv_ctrl): the plain selected frame - ZERO GRAB
#     pixels ANYWHERE; the props thumb at the baseline (y 96..326) in SBTHB.
# TEETH: see BU's block (the pane-gate mutation fires THIS scenario's
# isolation probe - the tree/timeline thumbs tint during a props drag).
# ---------------------------------------------------------------
{ echo "select 0"; echo "dragdown 626 200"; echo "dragmove 626 328"; } > "$WORK/bv_mid.script"
{ echo "select 0"; echo "dragdown 626 200"; echo "dragmove 626 328"; echo "dragup 626 328"; echo "save $WORK/runBvEnd/BV_END"; } > "$WORK/bv_end.script"
{ echo "select 0"; echo "save $WORK/runBvCtrl/BV_CTRL"; } > "$WORK/bv_ctrl.script"
mkdir -p "$WORK/runBvMid" "$WORK/runBvEnd" "$WORK/runBvCtrl"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bv_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBvMid" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bvmid.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bv_end.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBvEnd" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bvend.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bv_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBvCtrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bvctrl.out" 2>&1
for f in bvmid bvend bvctrl; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario BV $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
grep -q "^\[se] drag start kind=sbthumb pane=props base=0" "$WORK/bvmid.out" || { echo "FAIL: BV mid marker missing"; exit 1; }
grep -q "^\[se] drag move kind=sbthumb pane=props from=0 to=18 max=38" "$WORK/bvmid.out" || { echo "FAIL: BV move marker missing"; exit 1; }
grep -q "^\[se] drag end kind=sbthumb pane=props final=18" "$WORK/bvend.out" || { echo "FAIL: BV end marker missing"; exit 1; }
# --- PIXEL PROBES ---
cat > "$WORK/bv_px.py" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    i = b + x * 3
    return (data[i + 2], data[i + 1], data[i])
GRAB = (140, 155, 185)
THUMB = (95, 105, 125)
TRACK = (16, 17, 22)
def grab_pixels(t):
    out = []
    for y in range(t[3]):
        for x in range(t[2]):
            if px(t, x, y) == GRAB:
                out.append((x, y))
    return out
def band_ok(pixels, xlo, xhi, ylo, yhi):
    for (x, y) in pixels:
        if not (xlo <= x < xhi and ylo <= y < yhi):
            return False
    return True
def col_has(t, xlo, xhi, color):
    for y in range(t[3]):
        for x in range(xlo, xhi):
            if px(t, x, y) == color:
                return True
    return False
# MID + ISOLATION: the props thumb (scroll 18 -> y 217..447) tints; the
# tree + timeline thumbs keep SBTHB with ZERO GRAB in THEIR columns.
mid = read_bmp(work + "/runBvMid/scene_editor.bmp")
gp = grab_pixels(mid)
assert len(gp) == 1386, "BV: mid GRAB count %d != 1386 (231 x 6)" % len(gp)
assert band_ok(gp, 624, 630, 217, 448), "BV: mid GRAB leaked outside the props thumb band"
assert px(mid, 626, 217) == GRAB and px(mid, 626, 447) == GRAB, "BV: mid props thumb edges not tinted"
assert px(mid, 626, 216) == TRACK and px(mid, 626, 448) == TRACK, "BV: track missing around the mid props thumb"
assert not col_has(mid, 272, 278, GRAB), "BV: tree column tinted during a props drag (isolation regressed?)"
assert not col_has(mid, 952, 956, GRAB), "BV: tl column tinted during a props drag (isolation regressed?)"
assert px(mid, 274, 44) == THUMB and px(mid, 274, 286) == THUMB, "BV: tree thumb not resting SBTHB during a props drag"
assert px(mid, 953, 396) == THUMB and px(mid, 953, 448) == THUMB, "BV: tl thumb not resting SBTHB during a props drag"
# END-REMOVES: ZERO GRAB pixels ANYWHERE; the props thumb rests SBTHB.
end = read_bmp(work + "/runBvEnd/scene_editor.bmp")
assert len(grab_pixels(end)) == 0, "BV: end frame kept GRAB pixels"
assert px(end, 626, 217) == THUMB and px(end, 626, 447) == THUMB, "BV: end props thumb not resting at y=217..447"
# NON-DRAG CONTROL: ZERO GRAB pixels ANYWHERE; baseline props thumb SBTHB.
ctrl = read_bmp(work + "/runBvCtrl/scene_editor.bmp")
assert len(grab_pixels(ctrl)) == 0, "BV: non-drag control frame painted GRAB"
assert px(ctrl, 626, 96) == THUMB and px(ctrl, 626, 326) == THUMB and px(ctrl, 626, 327) == TRACK, "BV: control props thumb wrong at baseline"
print("bv px ok (mid props tint y=217..447 1386px + tree/tl columns GRAB-free and SBTHB; end zero GRAB + thumb rests; control zero GRAB + baseline thumb)")
PYEOF
python3 "$WORK/bv_px.py" "$WORK"
BVV_RC=$?
set -e
[ "$BVV_RC" = "0" ] || { echo "FAIL: scenario BV pixel probe"; exit 1; }
echo "scenario BV green (props grab-highlight: mid tints y=217..447 (1386px) with tree+tl columns GRAB-free and SBTHB (cross-pane isolation), end-removes (zero GRAB + thumb rests), non-drag control (zero GRAB anywhere))"

# ---------------------------------------------------------------
# Scenario BW (Arc D deepening part 36): TIMELINE-PANE GRAB-HIGHLIGHT + the
# MID-PLAY witness. The timeline bar (seed_bp.json: node 0's 20-track clip -
# smax 13, thumb 53px cols 952..955, span 101) gets the same tint treatment,
# plus the mid-play witness: the drag is PURE view state (the R155 lock
# exemption covers it) and the highlight is pure view state TOO, so it
# paints identically mid-play. RUNS:
#   - MID (bw_mid): dy=+50 -> scroll 6, tl thumb y 442..494 GRAB (212px =
#     53 x 4); tree + props thumbs stay SBTHB with ZERO GRAB in THEIR
#     columns (isolation).
#   - MID-PLAY (bw_playmid, NON-STRICT per the J/BE idiom): play, then the
#     drag arms + moves and the script ENDS MID-GESTURE mid-play - the
#     play frame carries the tinted tl thumb (y 442..494) with ZERO
#     "refused op=drag" markers (the exemption + the highlight together).
#   - DOC NEUTRALITY (bw_neutral): play, full drag, stop, save - the
#     post-play save is BYTE-IDENTICAL to bw_base's save (the J/BE idiom:
#     the highlight touched nothing but view state).
#   - DETERMINISM: the bw_mid rerun is byte-identical.
# TEETH: see BU's block (the paint-disable mutation fires THIS scenario's
# mid probe - the tl thumb stays SBTHB mid-drag).
# ---------------------------------------------------------------
{ echo "select 0"; echo "save $WORK/runBwBase/BW_BASE"; } > "$WORK/bw_base.script"
{ echo "select 0"; echo "dragdown 953 420"; echo "dragmove 953 470"; } > "$WORK/bw_mid.script"
{ echo "select 0"; echo "play"; echo "dragdown 953 420"; echo "dragmove 953 470"; } > "$WORK/bw_playmid.script"
{ echo "select 0"; echo "play"; echo "dragdown 953 420"; echo "dragmove 953 470"; echo "dragup 953 470"; echo "stop"; echo "save $WORK/runBwNeutral/BW_NEUTRAL"; } > "$WORK/bw_neutral.script"
mkdir -p "$WORK/runBwBase" "$WORK/runBwMid" "$WORK/runBwPlaymid" "$WORK/runBwNeutral" "$WORK/runBwMid2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bw_base.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBwBase" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bwbase.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bw_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBwMid" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bwmid.out" 2>&1
# The mid-play run is NON-STRICT per the J/BE idiom (the exemption is the
# witness; strict mode would fail any unexpected refusal by design).
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bw_playmid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBwPlaymid" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" "$APP" > "$WORK/bwplaymid.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bw_neutral.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBwNeutral" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" "$APP" > "$WORK/bwneutral.out" 2>&1
for f in bwbase bwmid; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario BW $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
grep -q "^\[se] drag start kind=sbthumb pane=timeline base=0" "$WORK/bwmid.out" || { echo "FAIL: BW mid marker missing"; exit 1; }
grep -q "^\[se] drag move kind=sbthumb pane=timeline from=0 to=6 max=13" "$WORK/bwmid.out" || { echo "FAIL: BW move marker missing"; exit 1; }
# MID-PLAY: the exemption holds (ZERO drag refusals) + the lifecycle present.
grep -q "refused op=drag" "$WORK/bwplaymid.out" && { echo "FAIL: BW mid-play run refused a drag act"; exit 1; }
grep -q "^\[se] play started" "$WORK/bwplaymid.out" || { echo "FAIL: BW play marker missing"; exit 1; }
grep -q "^\[se] drag move kind=sbthumb pane=timeline from=0 to=6 max=13" "$WORK/bwplaymid.out" || { echo "FAIL: BW mid-play move marker missing"; exit 1; }
# DOC NEUTRALITY: the post-play save == the pre-play base save.
cmp "$WORK/runBwBase/BW_BASE" "$WORK/runBwNeutral/BW_NEUTRAL" || { echo "FAIL: BW mid-play drag mutated the doc"; exit 1; }
# --- PIXEL PROBES ---
cat > "$WORK/bw_px.py" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    i = b + x * 3
    return (data[i + 2], data[i + 1], data[i])
GRAB = (140, 155, 185)
THUMB = (95, 105, 125)
TRACK = (16, 17, 22)
def grab_pixels(t):
    out = []
    for y in range(t[3]):
        for x in range(t[2]):
            if px(t, x, y) == GRAB:
                out.append((x, y))
    return out
def band_ok(pixels, xlo, xhi, ylo, yhi):
    for (x, y) in pixels:
        if not (xlo <= x < xhi and ylo <= y < yhi):
            return False
    return True
def col_has(t, xlo, xhi, color):
    for y in range(t[3]):
        for x in range(xlo, xhi):
            if px(t, x, y) == color:
                return True
    return False
# MID: the tl thumb (scroll 6 -> y 442..494) tints; tree + props stay SBTHB
# with ZERO GRAB in THEIR columns.
mid = read_bmp(work + "/runBwMid/scene_editor.bmp")
gp = grab_pixels(mid)
assert len(gp) == 212, "BW: mid GRAB count %d != 212 (53 x 4)" % len(gp)
assert band_ok(gp, 952, 956, 442, 495), "BW: mid GRAB leaked outside the tl thumb band"
assert px(mid, 953, 442) == GRAB and px(mid, 953, 494) == GRAB, "BW: mid tl thumb edges not tinted"
assert px(mid, 953, 441) == TRACK and px(mid, 953, 495) == TRACK, "BW: track missing around the mid tl thumb"
assert not col_has(mid, 272, 278, GRAB), "BW: tree column tinted during a tl drag (isolation regressed?)"
assert not col_has(mid, 624, 630, GRAB), "BW: props column tinted during a tl drag (isolation regressed?)"
assert px(mid, 274, 44) == THUMB and px(mid, 274, 286) == THUMB, "BW: tree thumb not resting SBTHB during a tl drag"
assert px(mid, 626, 96) == THUMB and px(mid, 626, 326) == THUMB, "BW: props thumb not resting SBTHB during a tl drag"
# MID-PLAY: the tinted tl thumb renders inside the PLAY frame (the chrome
# bars paint identically mid-play - the BQ precedent; the highlight is pure
# view state like the drag itself).
play = read_bmp(work + "/runBwPlaymid/scene_editor.bmp")
gp = grab_pixels(play)
assert len(gp) == 212, "BW: mid-play GRAB count %d != 212" % len(gp)
assert band_ok(gp, 952, 956, 442, 495), "BW: mid-play GRAB leaked outside the tl thumb band"
assert px(play, 953, 442) == GRAB and px(play, 953, 494) == GRAB, "BW: mid-play tl thumb not tinted"
print("bw px ok (mid tl tint y=442..494 212px + tree/props columns GRAB-free and SBTHB; mid-play same band inside the play frame)")
PYEOF
python3 "$WORK/bw_px.py" "$WORK"
BWW_RC=$?
set -e
[ "$BWW_RC" = "0" ] || { echo "FAIL: scenario BW pixel probe"; exit 1; }
# DETERMINISM: the bw_mid rerun byte-identical.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bw_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBwMid2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bwmid2.out" 2>&1
cmp "$WORK/runBwMid/scene_editor.bmp" "$WORK/runBwMid2/scene_editor.bmp" || { echo "FAIL: scenario BW BMP not deterministic across runs"; exit 1; }
echo "scenario BW green (timeline grab-highlight: mid tints y=442..494 (212px) with tree+props columns GRAB-free and SBTHB (isolation), mid-play tint inside the play frame (zero refusals), doc-neutral save (post-play == base), deterministic)"

# ---------------------------------------------------------------
# Scenario BX (Arc D deepening part 37): TREE-PANE GHOST TRACK MARKER
# lifecycle - the R155 gesture's deferred "ghost track marker (design
# option b)" gap-list follow-up, landing ALONGSIDE the R156 thumb tint.
# While an SBTHUMB drag is LIVE on the tree pane, a FAINT SBGH tick
# (58,64,80 - a deliberate luminance DIP below the resting SBTHB thumb,
# distinct from the SBTRK track and the SBGRB grab tint by exact RGB)
# paints across the bar at the GRAB-ORIGIN thumb position - the baseline
# offset (DragState.base) fed through the core se_tree_thumb_y getter.
# It COMPLEMENTS the tint: the tint marks WHICH thumb moves, the ghost
# marks WHERE it was grabbed from. THE WIRING: SeDragPreview gains ONE
# field (sb_base) and se_drg_preview carries DragState.base through it;
# the three bar paints place the ghost through their OWN core thumb-y
# getter gated by the SAME se_sb_grabbed triple predicate (active AND
# kind == SBTHUMB AND pane match). The ghost paints AFTER the thumb rect
# (ON TOP), so it stays visible for the WHOLE gesture: at drag-start it
# caps the thumb's origin edge, and as the thumb moves away it is left
# behind in the track (the origin-relative displacement read). NO new
# core getter - the grab-origin thumb-y IS the existing per-pane thumb-y
# getter evaluated at the captured base (the oracle suite already pins
# those getters element-wise). SEED: seed_bl.json (100 flat roots -
# smax 55, thumb 243px cols 272..277, span 297; dy=+27 = +5 rows).
# RUNS:
#   - START-ARMS (bx_start): the script ends AT the drag START (zero-move
#     press held) - the thumb at the BASELINE offset (y 44..286) paints
#     GRAB (1458px, the R156 tint witness intact) and the ghost is ARMED
#     but CONCEALED: it paints UNDER the thumb at the origin (the thumb
#     still sits AT the grab-origin), so ZERO ghost pixels show. This pins
#     the under-thumb paint order (the ghost never caps the tinted thumb -
#     the R156 BU witness stays byte-identical).
#   - MID-REVEALS (bx_mid): after one MOVE (scroll 5) the tint FOLLOWS
#     the thumb to y 71..313 (1458px) while the ghost STAYS at the origin
#     (y 44..45, 12px) - now REVEALED in the track above the moved thumb
#     (the origin-relative displacement read).
#   - END-REMOVES (bx_end): the dragup closes the gesture - ZERO ghost
#     and ZERO tint pixels ANYWHERE; the thumb rests at y 71..313 SBTHB.
#   - NON-DRAG CONTROL (bx_ctrl): a plain save frame - ZERO ghost pixels
#     ANYWHERE (the neutrality contract INSIDE the scenario).
#   - DETERMINISM: the bx_mid rerun is byte-identical.
# NEUTRALITY (AK-flip, OUT-OF-BAND vs the HEAD binary): every NON-DRAG
# and POST-DRAG frame is BYTE-IDENTICAL HEAD-vs-current (the plain-save
# control + the bx_end post-drag frame - the ghost dies with the gesture);
# the ONLY differing frame shape is the SBTHUMB-live one, quantified here.
# TEETH: see the CA block (the paint-disable + grab-origin mutations fire
# THIS scenario's start/mid probes).
# ---------------------------------------------------------------
{ echo "dragdown 274 150"; } > "$WORK/bx_start.script"
{ echo "dragdown 274 150"; echo "dragmove 274 177"; } > "$WORK/bx_mid.script"
{ echo "dragdown 274 150"; echo "dragmove 274 177"; echo "dragup 274 177"; echo "save $WORK/runBxEnd/BX_END"; } > "$WORK/bx_end.script"
{ echo "save $WORK/runBxCtrl/BX_CTRL"; } > "$WORK/bx_ctrl.script"
mkdir -p "$WORK/runBxStart" "$WORK/runBxMid" "$WORK/runBxEnd" "$WORK/runBxCtrl" "$WORK/runBxMid2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bx_start.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBxStart" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bxstart.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bx_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBxMid" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bxmid.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bx_end.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBxEnd" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bxend.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bx_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBxCtrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bxctrl.out" 2>&1
for f in bxstart bxmid bxend bxctrl; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario BX $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
grep -q "^\[se] drag start kind=sbthumb pane=tree base=0" "$WORK/bxstart.out" || { echo "FAIL: BX start marker missing"; exit 1; }
grep -q "^\[se] drag move kind=sbthumb pane=tree from=0 to=5 max=55" "$WORK/bxmid.out" || { echo "FAIL: BX mid marker missing"; exit 1; }
grep -q "^\[se] drag end kind=sbthumb pane=tree final=5" "$WORK/bxend.out" || { echo "FAIL: BX end marker missing"; exit 1; }
# --- PIXEL PROBES ---
cat > "$WORK/bx_px.py" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    i = b + x * 3
    return (data[i + 2], data[i + 1], data[i])
GRAB = (140, 155, 185)
THUMB = (95, 105, 125)
TRACK = (16, 17, 22)
GHOST = (58, 64, 80)
BAR_X = range(272, 278)
def count(t, color):
    return sum(1 for y in range(t[3]) for x in range(t[2]) if px(t, x, y) == color)
def band_ok(t, color, xlo, xhi, ylo, yhi):
    for y in range(t[3]):
        for x in range(t[2]):
            if px(t, x, y) == color and not (xlo <= x < xhi and ylo <= y < yhi):
                return False
    return True
# START-ARMS: the armed gesture tints the BASELINE thumb (y 44..286, 1458px -
# the R156 tint witness intact) and the ghost is ARMED but CONCEALED (it
# paints UNDER the thumb at the origin, so ZERO ghost pixels show).
start = read_bmp(work + "/runBxStart/scene_editor.bmp")
assert count(start, GHOST) == 0, "BX: start GHOST count %d != 0 (ghost must stay concealed under the origin thumb)" % count(start, GHOST)
assert count(start, GRAB) == 1458, "BX: start GRAB count %d != 1458 (243 x 6, ghost must not cap it)" % count(start, GRAB)
assert px(start, 274, 44) == GRAB and px(start, 274, 286) == GRAB, "BX: start thumb edges not tinted"
assert px(start, 274, 287) == TRACK, "BX: track missing below the start thumb"
# MID-REVEALS: after the MOVE the tint FOLLOWS the thumb (scroll 5 ->
# y 71..313, 1458px) while the ghost STAYS at the origin (y 44..45), now
# REVEALED in the track above the moved thumb.
mid = read_bmp(work + "/runBxMid/scene_editor.bmp")
assert count(mid, GHOST) == 12, "BX: mid GHOST count %d != 12" % count(mid, GHOST)
assert band_ok(mid, GHOST, 272, 278, 44, 46), "BX: mid GHOST leaked outside the origin band"
assert count(mid, GRAB) == 1458, "BX: mid GRAB count %d != 1458 (243 x 6)" % count(mid, GRAB)
assert band_ok(mid, GRAB, 272, 278, 71, 314), "BX: mid GRAB leaked outside the parked thumb band"
assert px(mid, 274, 44) == GHOST, "BX: mid ghost abandoned the origin"
assert px(mid, 274, 70) == TRACK and px(mid, 274, 71) == GRAB, "BX: mid thumb not at y=71"
assert px(mid, 274, 313) == GRAB and px(mid, 274, 314) == TRACK, "BX: mid thumb bottom not at y=313"
# END-REMOVES: the closed gesture leaves ZERO ghost + ZERO tint ANYWHERE
# and the thumb rests at the parked offset in SBTHB.
end = read_bmp(work + "/runBxEnd/scene_editor.bmp")
assert count(end, GHOST) == 0, "BX: end frame kept GHOST pixels (ghost outlived the gesture?)"
assert count(end, GRAB) == 0, "BX: end frame kept GRAB pixels (tint outlived the gesture?)"
assert px(end, 274, 71) == THUMB and px(end, 274, 313) == THUMB, "BX: end thumb not resting at y=71..313"
# NON-DRAG CONTROL: ZERO ghost pixels ANYWHERE; baseline thumb in SBTHB.
ctrl = read_bmp(work + "/runBxCtrl/scene_editor.bmp")
assert count(ctrl, GHOST) == 0, "BX: non-drag control frame painted GHOST (neutrality regressed?)"
assert px(ctrl, 274, 44) == THUMB and px(ctrl, 274, 286) == THUMB, "BX: control thumb wrong at baseline"
print("bx px ok (start arms: tint 1458 + ghost concealed 0 under the origin thumb; mid reveals: ghost y=44..45 12px + tint follows y=71..313 1458px; end zero ghost+tint + thumb rests SBTHB; control zero ghost)")
PYEOF
python3 "$WORK/bx_px.py" "$WORK"
BXX_RC=$?
set -e
[ "$BXX_RC" = "0" ] || { echo "FAIL: scenario BX pixel probe"; exit 1; }
# DETERMINISM: the bx_mid rerun byte-identical.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bx_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBxMid2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bxmid2.out" 2>&1
cmp "$WORK/runBxMid/scene_editor.bmp" "$WORK/runBxMid2/scene_editor.bmp" || { echo "FAIL: scenario BX BMP not deterministic across runs"; exit 1; }
echo "scenario BX green (tree ghost track marker: start-arms (tint 1458 + ghost concealed under the origin thumb), mid-reveals (ghost y=44..45 12px + tint follows y=71..313 1458px), end-removes (zero ghost+tint + thumb rests SBTHB), non-drag control (zero ghost), deterministic)"

# ---------------------------------------------------------------
# Scenario BY (Arc D deepening part 37): PROPS-PANE GHOST TRACK MARKER +
# the CROSS-PANE ISOLATION witness. The props bar (seed_bp.json: node 0
# carries 60 props - smax 38, thumb 231px cols 624..629, span 257) gets
# the same ghost treatment as the tree, plus the witness the tree-only
# seed cannot carry: the element-wise pane gate places the ghost ONLY on
# the dragged bar - the tree + timeline columns keep ZERO ghost AND ZERO
# tint through a props drag (one pane's drag never leaks into another's
# bar - the BV isolation shape extended to the ghost). RUNS:
#   - START-ARMS (by_start): zero-move press held - the props thumb at
#     the baseline (y 96..326) paints GRAB (1386px, the R156 tint intact)
#     and the ghost is ARMED but CONCEALED under it (ZERO ghost pixels).
#   - MID + ISOLATION (by_mid): dy=+128 -> scroll 18, props thumb
#     y 217..447 GRAB (1386px = 231 x 6) with the ghost pinned at the
#     origin (y 96..97, 12px); the tree column (272..277) + the timeline
#     column (952..955) carry ZERO ghost AND ZERO tint pixels.
#   - END-REMOVES (by_end): the dragup closes the gesture - ZERO ghost +
#     ZERO tint ANYWHERE; the props thumb rests at y 217..447 in SBTHB.
#   - NON-DRAG CONTROL (by_ctrl): the plain selected frame - ZERO ghost
#     pixels ANYWHERE.
# TEETH: see the CA block (the pane-gate mutation fires THIS scenario's
# isolation probe - the tree/timeline columns ghost during a props drag).
# ---------------------------------------------------------------
{ echo "select 0"; echo "dragdown 626 200"; } > "$WORK/by_start.script"
{ echo "select 0"; echo "dragdown 626 200"; echo "dragmove 626 328"; } > "$WORK/by_mid.script"
{ echo "select 0"; echo "dragdown 626 200"; echo "dragmove 626 328"; echo "dragup 626 328"; echo "save $WORK/runByEnd/BY_END"; } > "$WORK/by_end.script"
{ echo "select 0"; echo "save $WORK/runByCtrl/BY_CTRL"; } > "$WORK/by_ctrl.script"
mkdir -p "$WORK/runByStart" "$WORK/runByMid" "$WORK/runByEnd" "$WORK/runByCtrl"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/by_start.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runByStart" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bystart.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/by_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runByMid" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bymid.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/by_end.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runByEnd" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/byend.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/by_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runByCtrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/byctrl.out" 2>&1
for f in bystart bymid byend byctrl; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario BY $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
grep -q "^\[se] drag start kind=sbthumb pane=props base=0" "$WORK/bymid.out" || { echo "FAIL: BY mid marker missing"; exit 1; }
grep -q "^\[se] drag move kind=sbthumb pane=props from=0 to=18 max=38" "$WORK/bymid.out" || { echo "FAIL: BY move marker missing"; exit 1; }
grep -q "^\[se] drag end kind=sbthumb pane=props final=18" "$WORK/byend.out" || { echo "FAIL: BY end marker missing"; exit 1; }
# --- PIXEL PROBES ---
cat > "$WORK/by_px.py" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    i = b + x * 3
    return (data[i + 2], data[i + 1], data[i])
GRAB = (140, 155, 185)
THUMB = (95, 105, 125)
GHOST = (58, 64, 80)
def count(t, color):
    return sum(1 for y in range(t[3]) for x in range(t[2]) if px(t, x, y) == color)
def colcount(t, xlo, xhi, color):
    return sum(1 for y in range(t[3]) for x in range(xlo, xhi) if px(t, x, y) == color)
def band_ok(t, color, xlo, xhi, ylo, yhi):
    for y in range(t[3]):
        for x in range(t[2]):
            if px(t, x, y) == color and not (xlo <= x < xhi and ylo <= y < yhi):
                return False
    return True
# START-ARMS: the armed gesture tints the baseline props thumb (y 96..326,
# 1386px - the R156 tint intact); the ghost is ARMED but CONCEALED under it.
start = read_bmp(work + "/runByStart/scene_editor.bmp")
assert count(start, GHOST) == 0, "BY: start GHOST count %d != 0 (ghost must stay concealed under the origin thumb)" % count(start, GHOST)
assert count(start, GRAB) == 1386, "BY: start GRAB count %d != 1386 (231 x 6, ghost must not cap it)" % count(start, GRAB)
assert px(start, 626, 96) == GRAB and px(start, 626, 326) == GRAB, "BY: start thumb edges not tinted"
# MID + ISOLATION: the props thumb moves to y 217..447 (1386px) with the
# ghost pinned at the origin (y 96..97); tree + timeline columns clean.
mid = read_bmp(work + "/runByMid/scene_editor.bmp")
assert count(mid, GHOST) == 12, "BY: mid GHOST count %d != 12" % count(mid, GHOST)
assert band_ok(mid, GHOST, 624, 630, 96, 98), "BY: mid GHOST leaked outside the origin band"
assert count(mid, GRAB) == 1386, "BY: mid GRAB count %d != 1386 (231 x 6)" % count(mid, GRAB)
assert band_ok(mid, GRAB, 624, 630, 217, 448), "BY: mid GRAB leaked outside the parked thumb band"
assert px(mid, 626, 96) == GHOST, "BY: mid ghost abandoned the origin"
# ISOLATION: the tree column (272..277) + timeline column (952..955) carry
# ZERO ghost AND ZERO tint through the props drag (pane-gate discipline).
assert colcount(mid, 272, 278, GHOST) == 0, "BY: tree column ghosted during a props drag (pane gate leaked?)"
assert colcount(mid, 272, 278, GRAB) == 0, "BY: tree column tinted during a props drag (pane gate leaked?)"
assert colcount(mid, 952, 956, GHOST) == 0, "BY: timeline column ghosted during a props drag (pane gate leaked?)"
assert colcount(mid, 952, 956, GRAB) == 0, "BY: timeline column tinted during a props drag (pane gate leaked?)"
# END-REMOVES: ZERO ghost + ZERO tint ANYWHERE; thumb rests y 217..447 SBTHB.
end = read_bmp(work + "/runByEnd/scene_editor.bmp")
assert count(end, GHOST) == 0, "BY: end frame kept GHOST pixels"
assert count(end, GRAB) == 0, "BY: end frame kept GRAB pixels"
assert px(end, 626, 217) == THUMB and px(end, 626, 447) == THUMB, "BY: end thumb not resting at y=217..447"
# NON-DRAG CONTROL: ZERO ghost pixels ANYWHERE.
ctrl = read_bmp(work + "/runByCtrl/scene_editor.bmp")
assert count(ctrl, GHOST) == 0, "BY: non-drag control frame painted GHOST (neutrality regressed?)"
print("by px ok (start arms: tint 1386 + ghost concealed 0; mid reveals: ghost pinned y=96..97 12px + tint y=217..447 1386px with tree+tl columns ghost/tint-free (isolation); end zero ghost+tint; control zero ghost)")
PYEOF
python3 "$WORK/by_px.py" "$WORK"
BYV_RC=$?
set -e
[ "$BYV_RC" = "0" ] || { echo "FAIL: scenario BY pixel probe"; exit 1; }
echo "scenario BY green (props ghost track marker: start-arms (tint 1386 + ghost concealed under the origin thumb), mid+isolation (ghost revealed y=96..97 + tint y=217..447 1386px, tree+timeline columns ghost/tint-free), end-removes (zero ghost+tint), non-drag control (zero ghost))"

# ---------------------------------------------------------------
# Scenario BZ (Arc D deepening part 37): TIMELINE-PANE GHOST TRACK MARKER
# + the MID-PLAY witness. The timeline bar (seed_bp.json: node 0's 20-track
# clip - smax 13, thumb 53px cols 952..955, span 101) gets the same ghost
# treatment, plus the mid-play witness: the drag is PURE view state (the
# R155 lock exemption covers it) and the ghost is pure view state TOO, so
# it paints identically mid-play. RUNS:
#   - START-ARMS (bz_start): zero-move press held - the tl thumb at the
#     baseline (y 396..448) paints GRAB (212px, the R156 tint intact) and
#     the ghost is ARMED but CONCEALED under it (ZERO ghost pixels).
#   - MID + ISOLATION (bz_mid): dy=+50 -> scroll 6, tl thumb y 442..494
#     GRAB (212px = 53 x 4) with the ghost pinned at the origin (y 396..397,
#     8px); the tree column (272..277) + the props column (624..629) carry
#     ZERO ghost AND ZERO tint pixels.
#   - MID-PLAY (bz_playmid, NON-STRICT per the J/BE idiom): play, then the
#     drag arms + moves and the script ENDS MID-GESTURE mid-play - the play
#     frame carries the ghosted tl thumb (y 396..397) with ZERO "refused
#     op=drag" markers (the exemption + the ghost together).
#   - DOC NEUTRALITY (bz_neutral): play, full drag, stop, save - the
#     post-play save is BYTE-IDENTICAL to bz_base's save (the J/BE idiom:
#     the ghost touched nothing but view state).
#   - END-REMOVES + CONTROL + DETERMINISM: the dragup clears the ghost; the
#     plain selected frame carries ZERO ghost; the bz_mid rerun is
#     byte-identical.
# TEETH: see the CA block (the paint-disable mutation fires THIS scenario's
# mid probe - the tl ghost absent mid-drag).
# ---------------------------------------------------------------
{ echo "select 0"; echo "save $WORK/runBzBase/BZ_BASE"; } > "$WORK/bz_base.script"
{ echo "select 0"; echo "dragdown 953 420"; } > "$WORK/bz_start.script"
{ echo "select 0"; echo "dragdown 953 420"; echo "dragmove 953 470"; } > "$WORK/bz_mid.script"
{ echo "select 0"; echo "play"; echo "dragdown 953 420"; echo "dragmove 953 470"; } > "$WORK/bz_playmid.script"
{ echo "select 0"; echo "play"; echo "dragdown 953 420"; echo "dragmove 953 470"; echo "dragup 953 470"; echo "stop"; echo "save $WORK/runBzNeutral/BZ_NEUTRAL"; } > "$WORK/bz_neutral.script"
{ echo "select 0"; echo "save $WORK/runBzCtrl/BZ_CTRL"; } > "$WORK/bz_ctrl.script"
mkdir -p "$WORK/runBzBase" "$WORK/runBzStart" "$WORK/runBzMid" "$WORK/runBzPlaymid" "$WORK/runBzNeutral" "$WORK/runBzCtrl" "$WORK/runBzMid2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bz_base.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBzBase" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bzbase.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bz_start.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBzStart" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bzstart.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bz_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBzMid" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bzmid.out" 2>&1
# The mid-play run is NON-STRICT per the J/BE idiom (the exemption is the
# witness; strict mode would fail any unexpected refusal by design).
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bz_playmid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBzPlaymid" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" "$APP" > "$WORK/bzplaymid.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bz_neutral.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBzNeutral" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" "$APP" > "$WORK/bzneutral.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bz_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBzCtrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bzctrl.out" 2>&1
for f in bzbase bzstart bzmid; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario BZ $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
grep -q "^\[se] drag start kind=sbthumb pane=timeline base=0" "$WORK/bzmid.out" || { echo "FAIL: BZ mid marker missing"; exit 1; }
grep -q "^\[se] drag move kind=sbthumb pane=timeline from=0 to=6 max=13" "$WORK/bzmid.out" || { echo "FAIL: BZ move marker missing"; exit 1; }
# MID-PLAY: the exemption holds (ZERO drag refusals) + the lifecycle present.
grep -q "refused op=drag" "$WORK/bzplaymid.out" && { echo "FAIL: BZ mid-play run refused a drag act"; exit 1; }
grep -q "^\[se] play started" "$WORK/bzplaymid.out" || { echo "FAIL: BZ play marker missing"; exit 1; }
grep -q "^\[se] drag move kind=sbthumb pane=timeline from=0 to=6 max=13" "$WORK/bzplaymid.out" || { echo "FAIL: BZ mid-play move marker missing"; exit 1; }
# DOC NEUTRALITY: the post-play save == the pre-play base save.
cmp "$WORK/runBzBase/BZ_BASE" "$WORK/runBzNeutral/BZ_NEUTRAL" || { echo "FAIL: BZ mid-play drag mutated the doc"; exit 1; }
# --- PIXEL PROBES ---
cat > "$WORK/bz_px.py" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    i = b + x * 3
    return (data[i + 2], data[i + 1], data[i])
GRAB = (140, 155, 185)
THUMB = (95, 105, 125)
GHOST = (58, 64, 80)
def count(t, color):
    return sum(1 for y in range(t[3]) for x in range(t[2]) if px(t, x, y) == color)
def colcount(t, xlo, xhi, color):
    return sum(1 for y in range(t[3]) for x in range(xlo, xhi) if px(t, x, y) == color)
def band_ok(t, color, xlo, xhi, ylo, yhi):
    for y in range(t[3]):
        for x in range(t[2]):
            if px(t, x, y) == color and not (xlo <= x < xhi and ylo <= y < yhi):
                return False
    return True
# START-ARMS: the armed gesture tints the baseline tl thumb (y 396..448,
# 212px - the R156 tint intact); the ghost is ARMED but CONCEALED under it.
start = read_bmp(work + "/runBzStart/scene_editor.bmp")
assert count(start, GHOST) == 0, "BZ: start GHOST count %d != 0 (ghost must stay concealed under the origin thumb)" % count(start, GHOST)
assert count(start, GRAB) == 212, "BZ: start GRAB count %d != 212 (53 x 4, ghost must not cap it)" % count(start, GRAB)
assert px(start, 953, 396) == GRAB and px(start, 953, 448) == GRAB, "BZ: start thumb edges not tinted"
# MID + ISOLATION: the tl thumb moves to y 442..494 (212px) with the ghost
# pinned at the origin (y 396..397); tree + props columns clean.
mid = read_bmp(work + "/runBzMid/scene_editor.bmp")
assert count(mid, GHOST) == 8, "BZ: mid GHOST count %d != 8" % count(mid, GHOST)
assert band_ok(mid, GHOST, 952, 956, 396, 398), "BZ: mid GHOST leaked outside the origin band"
assert count(mid, GRAB) == 212, "BZ: mid GRAB count %d != 212 (53 x 4)" % count(mid, GRAB)
assert band_ok(mid, GRAB, 952, 956, 442, 495), "BZ: mid GRAB leaked outside the parked thumb band"
assert px(mid, 953, 396) == GHOST, "BZ: mid ghost abandoned the origin"
assert colcount(mid, 272, 278, GHOST) == 0, "BZ: tree column ghosted during a timeline drag (pane gate leaked?)"
assert colcount(mid, 272, 278, GRAB) == 0, "BZ: tree column tinted during a timeline drag (pane gate leaked?)"
assert colcount(mid, 624, 630, GHOST) == 0, "BZ: props column ghosted during a timeline drag (pane gate leaked?)"
assert colcount(mid, 624, 630, GRAB) == 0, "BZ: props column tinted during a timeline drag (pane gate leaked?)"
# MID-PLAY: the ghost paints inside the play frame (pure view state).
playmid = read_bmp(work + "/runBzPlaymid/scene_editor.bmp")
assert count(playmid, GHOST) == 8, "BZ: mid-play GHOST count %d != 8 (ghost inert mid-play?)" % count(playmid, GHOST)
assert count(playmid, GRAB) == 212, "BZ: mid-play GRAB count %d != 212" % count(playmid, GRAB)
# NON-DRAG CONTROL: ZERO ghost pixels ANYWHERE.
ctrl = read_bmp(work + "/runBzCtrl/scene_editor.bmp")
assert count(ctrl, GHOST) == 0, "BZ: non-drag control frame painted GHOST (neutrality regressed?)"
print("bz px ok (start arms: tint 212 + ghost concealed 0; mid reveals: ghost pinned y=396..397 8px + tint y=442..494 212px with tree+props columns ghost/tint-free (isolation); mid-play ghost present (zero refusals); control zero ghost)")
PYEOF
python3 "$WORK/bz_px.py" "$WORK"
BZZ_RC=$?
set -e
[ "$BZZ_RC" = "0" ] || { echo "FAIL: scenario BZ pixel probe"; exit 1; }
# DETERMINISM: the bz_mid rerun byte-identical.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/bz_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runBzMid2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/bzmid2.out" 2>&1
cmp "$WORK/runBzMid/scene_editor.bmp" "$WORK/runBzMid2/scene_editor.bmp" || { echo "FAIL: scenario BZ BMP not deterministic across runs"; exit 1; }
echo "scenario BZ green (timeline ghost track marker: start-arms (tint 212 + ghost concealed under the origin thumb), mid+isolation (ghost revealed y=396..397 + tint y=442..494 212px, tree+props columns ghost/tint-free), mid-play ghost present (zero refusals), doc-neutral save (post-play == base), deterministic)"

# ---------------------------------------------------------------
# Scenario CA (Arc D deepening part 37): DRAG CANCEL LIFECYCLE - the
# headless witness for the drag-lifecycle CANCEL path that R155 landed
# structurally (drg_reset, identical to END) but never separately
# witnessed. THE CHANNEL FINDING (recorded in main.blood's hook doc):
# pkg/ui's DragKind.Cancel arises INSIDE the compiled drag-grip machinery
# (a grip epoch/window revocation); there is NO EV_CANCEL HostEvent (the
# wire vocabulary stops at EV_KEY_UP = 18) and NO input sequence the
# injection hooks can synthesize to make the engine emit it. So the new
# `dragcancel <x> <y>` hook injects at the DISPATCH boundary: it calls
# se_run_cmd with op = SE_APP_DRAG_CANCEL - the EXACT arm the real Cancel
# reaches through st_push_act -> drain_acts -> se_run_cmd (the act plumbing
# above it is mechanical; the dispatch arm is the witnessed layer). The
# CANCEL of an SBTHUMB gesture is play-lock exempt (it follows the armed
# kind, the R155 MOVE/END/CANCEL twin shape). RUNS:
#   - BEFORE (ca_tree_mid): dragdown + dragmove - the tree thumb tinted
#     (y 71..313, 1458px) with the ghost pinned at the origin (y 44..45,
#     12px): the gesture is LIVE and its affordances are up.
#   - CANCEL-REMOVES (ca_tree_cancel): the dragcancel closes the gesture -
#     the "[se] drag cancel kind=sbthumb" marker fires and ZERO ghost +
#     ZERO tint pixels remain ANYWHERE; the thumb rests at the dragged
#     offset (y 71..313) in SBTHB (the CANCEL does NOT revert the scroll -
#     structurally identical to END, the documented policy).
#   - PROPS / TIMELINE CANCEL (ca_props_cancel / ca_tl_cancel): the same
#     cancel-clears-everything witness on the other two panes (the dispatch
#     arm is pane-agnostic - drg_reset clears whatever kind was armed).
# TEETH (mutation targets, verified red-then-reverted): (1) disable the
#   ghost paint (force the grabbed gate false in the bar paints) -> BX's
#   start/mid probes fire (ZERO ghost pixels; the tint stays but the origin
#   cap vanishes) AND this scenario's ca_tree_mid probe fires (the before
#   frame loses its 12px ghost); (2) break the grab-origin computation
#   (feed the LIVE scroll instead of dprev.sb_base into the ghost getter)
#   -> BX's mid probe fires (the ghost rides the MOVING thumb instead of
#   staying pinned at the origin - the y 44..45 band empties as the thumb
#   leaves it). Restore -> green.
# ---------------------------------------------------------------
{ echo "dragdown 274 150"; echo "dragmove 274 177"; } > "$WORK/ca_tree_mid.script"
{ echo "dragdown 274 150"; echo "dragmove 274 177"; echo "dragcancel 274 177"; } > "$WORK/ca_tree_cancel.script"
{ echo "select 0"; echo "dragdown 626 200"; echo "dragmove 626 328"; echo "dragcancel 626 328"; } > "$WORK/ca_props_cancel.script"
{ echo "select 0"; echo "dragdown 953 420"; echo "dragmove 953 470"; echo "dragcancel 953 470"; } > "$WORK/ca_tl_cancel.script"
mkdir -p "$WORK/runCaTreeMid" "$WORK/runCaTreeCancel" "$WORK/runCaPropsCancel" "$WORK/runCaTlCancel"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ca_tree_mid.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCaTreeMid" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/catreemid.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ca_tree_cancel.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCaTreeCancel" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bl.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/catreecancel.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ca_props_cancel.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCaPropsCancel" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/capropscancel.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ca_tl_cancel.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCaTlCancel" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/catlcancel.out" 2>&1
for f in catreemid catreecancel capropscancel catlcancel; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario CA $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# The CANCEL marker fires on every cancelled run (the dispatch arm executed).
grep -q "^\[se] drag cancel kind=sbthumb" "$WORK/catreecancel.out" || { echo "FAIL: CA tree cancel marker missing"; exit 1; }
grep -q "^\[se] drag cancel kind=sbthumb" "$WORK/capropscancel.out" || { echo "FAIL: CA props cancel marker missing"; exit 1; }
grep -q "^\[se] drag cancel kind=sbthumb" "$WORK/catlcancel.out" || { echo "FAIL: CA timeline cancel marker missing"; exit 1; }
# The BEFORE frame carried the live gesture's affordances (tint + ghost).
grep -q "^\[se] drag move kind=sbthumb pane=tree from=0 to=5 max=55" "$WORK/catreemid.out" || { echo "FAIL: CA before-frame move marker missing"; exit 1; }
# --- PIXEL PROBES ---
cat > "$WORK/ca_px.py" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    i = b + x * 3
    return (data[i + 2], data[i + 1], data[i])
GRAB = (140, 155, 185)
THUMB = (95, 105, 125)
GHOST = (58, 64, 80)
def count(t, color):
    return sum(1 for y in range(t[3]) for x in range(t[2]) if px(t, x, y) == color)
# BEFORE (ca_tree_mid): the live gesture's tint (y 71..313, 1458px) + ghost
# (origin cap y 44..45, 12px) are BOTH up.
mid = read_bmp(work + "/runCaTreeMid/scene_editor.bmp")
assert count(mid, GHOST) == 12, "CA: before-frame GHOST count %d != 12" % count(mid, GHOST)
assert count(mid, GRAB) == 1458, "CA: before-frame GRAB count %d != 1458" % count(mid, GRAB)
# CANCEL-REMOVES (tree): ZERO ghost + ZERO tint ANYWHERE; thumb rests at the
# dragged offset (y 71..313) in SBTHB (no scroll revert - the END shape).
tcan = read_bmp(work + "/runCaTreeCancel/scene_editor.bmp")
assert count(tcan, GHOST) == 0, "CA: tree cancel frame kept GHOST pixels (cancel did not clear the ghost?)"
assert count(tcan, GRAB) == 0, "CA: tree cancel frame kept GRAB pixels (cancel did not clear the tint?)"
assert px(tcan, 274, 71) == THUMB and px(tcan, 274, 313) == THUMB, "CA: tree cancel thumb not resting at y=71..313"
# PROPS CANCEL: ZERO ghost + ZERO tint ANYWHERE.
pcan = read_bmp(work + "/runCaPropsCancel/scene_editor.bmp")
assert count(pcan, GHOST) == 0, "CA: props cancel frame kept GHOST pixels"
assert count(pcan, GRAB) == 0, "CA: props cancel frame kept GRAB pixels"
# TIMELINE CANCEL: ZERO ghost + ZERO tint ANYWHERE.
tln = read_bmp(work + "/runCaTlCancel/scene_editor.bmp")
assert count(tln, GHOST) == 0, "CA: timeline cancel frame kept GHOST pixels"
assert count(tln, GRAB) == 0, "CA: timeline cancel frame kept GRAB pixels"
print("ca px ok (before: tint 1458 + ghost 12; tree/props/timeline cancel: zero ghost + zero tint everywhere, thumb rests SBTHB at the dragged offset)")
PYEOF
python3 "$WORK/ca_px.py" "$WORK"
CAC_RC=$?
set -e
[ "$CAC_RC" = "0" ] || { echo "FAIL: scenario CA pixel probe"; exit 1; }
echo "scenario CA green (drag CANCEL lifecycle: before-frame tint+ghost live, cancel clears tint+ghost on tree/props/timeline (zero anywhere + cancel marker), thumb rests SBTHB at the dragged offset (no revert - the END shape))"

# ---------------------------------------------------------------
# Scenario CB (Arc D deepening part 38): TIMELINE-PANE DOUBLE-CLICK - the
# R157 gap-list item "timeline key double-click" lands its action set on the
# timeline pane (the tree pane's R31 precedent extended: the pair routes to
# EXISTING appliers only - no new editing machinery). THE ACTION SET:
#   - EMPTY space in the track-row band or the curve frame -> SEEK to the
#     clicked time (self-contained - the act does NOT trust the first press's
#     cursor state, the tree branch's select-redo shape) THEN INSERT a key
#     there through the 'k' / ctx-menu "Key At" applier (SE_APP_ANIM_KEYAT -
#     sampled value on existing tracks, first-key capture otherwise; SNAP
#     history makes the insert undoable). The equal-times-before insert policy
#     means a press NEAR a marker still lands its own key - the on-marker case
#     below owns the footprint, so the pair never mints a near-duplicate
#     silently.
#   - ON a painted key marker -> SNAP the scrub cursor to the key's EXACT
#     time (SE_OP_ANIM_SEEK - the precision affordance: single-click seeks the
#     raw x, the pair pins the owning key's time so 'm'/'h' target it exactly).
#     Doc-neutral (the cursor is view state). The hit walk mirrors the
#     drag-start resolver EXACTLY (same lane split "rot"->qkeys, same scroll
#     window, same painted footprint se_tl_marker_x/y0/hit) minus the hedit
#     gate - markers paint unconditionally, so the classifier must too.
#   - DEAD bands (the header band and everything between the row band and the
#     curve frame) -> refused reason=nozone through BOTH dispatches (the BI
#     norow shape extended; the click router's own form).
#   - the bar's TRACK band -> the SECOND press pages (the R33 tree gate
#     mirrored - without it the pair would mix a page-step with an uninvited
#     key insert at the clamped axis end, the bar column overlapping the row
#     band's y span). The THUMB band falls through to the snap/add pair
#     (the R152 passive decision stands).
# PLAY-LOCK: the DBLCLICK act sits under the blanket pseudo-range lock WITHOUT
# exemption (the landed actions are edit-family), so mid-play it refuses
# reason=playing uniformly BEFORE the router runs (the BI playlock shape);
# the first press's CLICK stays exempt at the act level and its inner animseek
# refuses reason=playing one level down (the established visible-but-refused
# chain). SEEDS: seed_ab.json (AB's - Root + walk clip, px/py tracks, duration
# 2; geometry tx0=674 tx1=946 ry=396 row pitch 22, markers 4x4 WARN at the
# key times) + seed_bp.json (BP's - node 0's 20-track clip, timeline smax 13,
# thumb 53px cols 952..955) + seed_cbrot.json (CB's own - Root + a px track +
# a rot qkey track, the lane-split witness). RUNS:
#   - INSERT (cb_ins, STRICT): two presses at (810,420) - empty row-band space
#     at t=1 - print the press-1 click seek, then "dblclick timeline add", the
#     self-contained seek redo (from=1, idempotent) and the keyat marker
#     (ch=px t=1 v=2 - the sampled midpoint of 0->4 over 2s); the saved doc
#     grows the px track element-wise ({0,0},{1,2},{2,4}) with py untouched.
#   - UNDO (cb_undo): the insert is one SNAP entry - undo restores the
#     baseline save BYTE-EXACTLY.
#   - SINGLE PRESERVATION (cb_sgl, STRICT): one press prints the click seek
#     ONLY (zero dblclick/keyat markers); the point keeps the playhead white
#     (250,250,250) where the pair paints the marker - the single-vs-double
#     contrast IS the continuity witness; doc-neutral.
#   - SNAP scalar (cb_snap, STRICT): two presses at (675,406) - 1px right of
#     the px track's t=0 marker footprint [672,676)x[404,408) - print the
#     press-1 seek (t=0.007352, the raw x) then the snap marker (t=0 EXACT)
#     and the seek redo (from=0.007352 - the movement IS the witness);
#     doc-neutral (WARN total stays 64).
#   - SNAP rot-lane (cb_rot, STRICT, seed_cbrot): the SAME off-by-one press on
#     the rot track's t=0 qkey marker (row 1, band [426,430)) snaps ch=rot
#     t=0 - the lane split (qkeys vs keys) resolves through the shared walk.
#   - NOZONE (cb_nozone, NON-STRICT per the J/BB idiom): the dead-band pair
#     refuses reason=nozone through BOTH dispatches.
#   - TRACK-BAND (cb_tbl, STRICT, seed_bp): two presses at (953,540) - the
#     BELOW band at scroll 0 (thumb [396,449)) AND at scroll 7 (thumb
#     [450,503), post-first-page) - page twice (tl=7 then tl=13, the cap
#     clamp), ZERO click-timeline/dblclick/keyat markers, doc-neutral. The
#     point choice is load-bearing: a point the first page moves the thumb
#     UNDER turns the second press into a thumb tap (the drag Pass gate owns
#     it before the pair gate ever sees it - the moving-thumb interaction is
#     recorded as an observation, not chased).
#   - PLAY-LOCK (cb_playlock, NON-STRICT): select, play, the pair - the first
#     press prints the click marker then its inner animseek refuses
#     reason=playing; the second refuses op=dblclick reason=playing at the act
#     gate; ZERO keyat markers; the post-stop save is byte-identical to the
#     baseline (the J/BE idiom).
#   - DOC NEUTRALITY: cb_sgl/cb_snap/cb_rot/cb_playstop saves are
#     byte-identical to cb_base; cb_tbl's is byte-identical to cb_tblbase.
#   - DETERMINISM: the cb_ins rerun is byte-identical (save + BMP).
# PIXEL PROBES (position-pinned, measured on the binary first): the insert
#   frame carries 80 WARN pixels total / 48 in the row-0 band (three 4x4
#   markers: the two baseline keys + the new one AT the clicked x - px(810,406)
#   = WARN), the single frame keeps 64 (two markers) with px(810,406) = the
#   playhead white, the snap frame keeps 64 (no insert).
# TEETH (mutation targets, verified red-then-reverted): (1) drop the ADD
#   path's KEYAT recursion (return SE_OK after the seek) -> cb_ins fires (no
#   keyat marker; the doc cmp fails - the gesture recognizes but never edits);
#   (2) shift the hit classifier off the painted footprint (se_tl_marker_hit
#   fed x+100) -> cb_snap/cb_rot fire (no snap marker; the ADD path mints a
#   near-duplicate key at the off-marker time instead - the classifier is
#   load-bearing for BOTH branches). Restore -> green.
# ---------------------------------------------------------------
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
def skey(t, v): return {"t": t, "v": v}
def qkey(t, x, y, z, w): return {"t": t, "qx": x, "qy": y, "qz": z, "qw": w}
def node(name):
    return {"name": name, "parent": "", "px": 0.0, "py": 0.0, "pz": 0.0, "qx": 0.0, "qy": 0.0, "qz": 0.0, "qw": 1.0, "has_body": False, "body_half": 0.5, "body_grav": 1.0, "body_trigger": False, "lc_flags": 0, "mesh": -1}
doc = {"version": 3, "nodes": [node("Root")], "statics": [], "boxes": [], "name": "", "notes": "", "props": [],
       "anims": [{"node": "Root", "name": "walk", "duration": 2.0, "is_loop": False,
        "tracks": [{"channel": "px", "keys": [skey(0.0, 0.0), skey(2.0, 4.0)], "qkeys": []},
                   {"channel": "rot", "keys": [], "qkeys": [qkey(0.0, 0.0, 0.0, 0.0, 1.0), qkey(2.0, 0.0, 0.7071, 0.0, 0.7071)]}]}]}
with open(work + "/seed_cbrot.json", "w") as f:
    json.dump(doc, f, separators=(",", ":"))
print("seed_cbrot.json written (Root + px track + rot qkey track)")
PYEOF
{ echo "select 0"; echo "save $WORK/runCbBase/CB_BASE"; } > "$WORK/cb_base.script"
{ echo "select 0"; echo "pointer 810 420"; echo "pointer 810 420"; echo "save $WORK/runCbIns/CB_INS"; } > "$WORK/cb_ins.script"
{ echo "select 0"; echo "pointer 810 420"; echo "pointer 810 420"; echo "save $WORK/runCbUndo/CB_INS3"; echo "undo"; echo "save $WORK/runCbUndo/CB_UNDO"; } > "$WORK/cb_undo.script"
{ echo "select 0"; echo "pointer 810 420"; echo "save $WORK/runCbSgl/CB_SGL"; } > "$WORK/cb_sgl.script"
{ echo "select 0"; echo "pointer 675 406"; echo "pointer 675 406"; echo "save $WORK/runCbSnap/CB_SNAP"; } > "$WORK/cb_snap.script"
{ echo "select 0"; echo "pointer 675 428"; echo "pointer 675 428"; echo "save $WORK/runCbRot/CB_ROT"; } > "$WORK/cb_rot.script"
{ echo "select 0"; echo "pointer 810 360"; echo "pointer 810 360"; } > "$WORK/cb_nozone.script"
{ echo "select 0"; echo "save $WORK/runCbTblBase/CB_TBLBASE"; } > "$WORK/cb_tblbase.script"
{ echo "select 0"; echo "pointer 953 540"; echo "pointer 953 540"; echo "save $WORK/runCbTbl/CB_TBL"; } > "$WORK/cb_tbl.script"
{ echo "select 0"; echo "play"; echo "pointer 810 420"; echo "pointer 810 420"; echo "stop"; echo "save $WORK/runCbPlaylock/CB_PLAYSTOP"; } > "$WORK/cb_playlock.script"
mkdir -p "$WORK/runCbBase" "$WORK/runCbIns" "$WORK/runCbIns2" "$WORK/runCbUndo" "$WORK/runCbSgl" "$WORK/runCbSnap" "$WORK/runCbRot" "$WORK/runCbNozone" "$WORK/runCbTblBase" "$WORK/runCbTbl" "$WORK/runCbPlaylock"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cb_base.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCbBase" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/cbbase.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cb_ins.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCbIns" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/cbins.out" 2>&1
# Part 46 (binding/render audit): the rerun leg re-executes cb_ins.script
# itself (the CJ snapshot idiom) instead of a paired cb_ins2 script with a
# DIFFERENT save path - the status bar paints the session save path, so the
# cross-path BMP comparison was latent non-deterministic under short WORK
# dirs (MEASURED: the suite fails here under a 6-char WORK dir). The snapshot
# preserves the first run's save bytes for the save-determinism claim; the
# rerun overwrites runCbIns/CB_INS with byte-identical content.
cp "$WORK/runCbIns/CB_INS" "$WORK/runCbIns/CB_INS_RUN1"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cb_ins.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCbIns2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/cbins2.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cb_undo.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCbUndo" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/cbundo.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cb_sgl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCbSgl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/cbsgl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cb_snap.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCbSnap" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/cbsnap.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cb_rot.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCbRot" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_cbrot.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/cbrot.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cb_nozone.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCbNozone" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/cbnozone.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cb_tblbase.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCbTblBase" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/cbtblbase.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cb_tbl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCbTbl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_bp.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/cbtbl.out" 2>&1
# The nozone and play-lock runs are NON-STRICT (the J/BB idiom): the refusal
# forms are the witnesses; strict mode would fail them by design.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cb_playlock.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCbPlaylock" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/cbplaylock.out" 2>&1
for f in cbbase cbins cbins2 cbundo cbsgl cbsnap cbrot cbtblbase cbtbl; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario CB $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
grep -q "^\[se] checks green" "$WORK/cbnozone.out" || { echo "FAIL: scenario CB nozone not green"; tail -5 "$WORK/cbnozone.out"; exit 1; }
grep -q "^\[se] checks green" "$WORK/cbplaylock.out" || { echo "FAIL: scenario CB playlock not green"; tail -5 "$WORK/cbplaylock.out"; exit 1; }
# --- MARKER WITNESSES ---
# INSERT: press-1 seek, the add marker, the self-contained seek redo, the keyat.
grep -q "^\[se] click timeline x=810 y=420 t=1$" "$WORK/cbins.out" || { echo "FAIL: CB insert-run press-1 seek missing"; exit 1; }
grep -q "^\[se] dblclick timeline add x=810 y=420 t=1$" "$WORK/cbins.out" || { echo "FAIL: CB add marker missing"; exit 1; }
grep -q "^\[se] anim seek t=1 from=1$" "$WORK/cbins.out" || { echo "FAIL: CB self-contained seek redo missing"; exit 1; }
grep -q "^\[se] anim keyat node=Root clip=walk ch=px t=1 v=2$" "$WORK/cbins.out" || { echo "FAIL: CB keyat marker missing"; exit 1; }
# SINGLE PRESERVATION: the click seek only - never the double family.
grep -q "^\[se] click timeline x=810 y=420 t=1$" "$WORK/cbsgl.out" || { echo "FAIL: CB single-run click marker missing"; exit 1; }
grep -Eq "dblclick timeline|anim keyat" "$WORK/cbsgl.out" && { echo "FAIL: CB single run fired the double-click family"; exit 1; }
# SNAP scalar: the raw-x seek then the exact-time snap (the from= proves movement).
grep -q "^\[se] click timeline x=675 y=406 t=0.007352$" "$WORK/cbsnap.out" || { echo "FAIL: CB snap-run press-1 seek missing"; exit 1; }
grep -q "^\[se] dblclick timeline snap node=Root clip=walk ch=px t=0$" "$WORK/cbsnap.out" || { echo "FAIL: CB snap marker missing"; exit 1; }
grep -q "^\[se] anim seek t=0 from=0.007352$" "$WORK/cbsnap.out" || { echo "FAIL: CB snap seek-redo missing (cursor did not move?)"; exit 1; }
# SNAP rot-lane: the qkeys lane resolves through the shared walk.
grep -q "^\[se] dblclick timeline snap node=Root clip=walk ch=rot t=0$" "$WORK/cbrot.out" || { echo "FAIL: CB rot-snap marker missing"; exit 1; }
grep -q "^\[se] anim seek t=0 from=0.007352$" "$WORK/cbrot.out" || { echo "FAIL: CB rot-snap seek-redo missing"; exit 1; }
# NOZONE: the dead band refuses through BOTH dispatches.
grep -q "^\[se] refused op=click x=810 y=360 pane=timeline reason=nozone$" "$WORK/cbnozone.out" || { echo "FAIL: CB nozone click refusal missing"; exit 1; }
grep -q "^\[se] refused op=dblclick x=810 y=360 pane=timeline reason=nozone$" "$WORK/cbnozone.out" || { echo "FAIL: CB nozone dblclick refusal missing"; exit 1; }
# TRACK-BAND: pages twice (the R33 gate mirrored), zero zone resolution.
grep -q "^\[se] page tl=7 max=13$" "$WORK/cbtbl.out" || { echo "FAIL: CB trackband first-page marker missing"; exit 1; }
grep -q "^\[se] page tl=13 max=13$" "$WORK/cbtbl.out" || { echo "FAIL: CB trackband second-page marker missing"; exit 1; }
grep -Eq "click timeline|dblclick timeline|anim keyat" "$WORK/cbtbl.out" && { echo "FAIL: CB trackband run leaked a zone resolution"; exit 1; }
# PLAY-LOCK: the act-level refusal + the inner family refusal; zero inserts.
grep -q "^\[se] click timeline x=810 y=420 t=1$" "$WORK/cbplaylock.out" || { echo "FAIL: CB playlock press-1 click marker missing"; exit 1; }
grep -q "^\[se] refused op=animseek reason=playing$" "$WORK/cbplaylock.out" || { echo "FAIL: CB playlock inner animseek refusal missing"; exit 1; }
grep -q "^\[se] refused op=dblclick reason=playing$" "$WORK/cbplaylock.out" || { echo "FAIL: CB playlock act-level refusal missing"; exit 1; }
grep -q "anim keyat" "$WORK/cbplaylock.out" && { echo "FAIL: CB playlock run inserted a key mid-play"; exit 1; }
# --- DOC NEUTRALITY (the view-only legs never commit) ---
cmp "$WORK/runCbBase/CB_BASE" "$WORK/runCbSgl/CB_SGL" || { echo "FAIL: CB single run mutated the doc"; exit 1; }
cmp "$WORK/runCbBase/CB_BASE" "$WORK/runCbSnap/CB_SNAP" || { echo "FAIL: CB snap run mutated the doc"; exit 1; }
cmp "$WORK/runCbBase/CB_BASE" "$WORK/runCbPlaylock/CB_PLAYSTOP" || { echo "FAIL: CB playlock run mutated the doc"; exit 1; }
cmp "$WORK/runCbTblBase/CB_TBLBASE" "$WORK/runCbTbl/CB_TBL" || { echo "FAIL: CB trackband run mutated the doc"; exit 1; }
# INSERT mutates and UNDO restores byte-exactly (the SNAP history).
cmp "$WORK/runCbBase/CB_BASE" "$WORK/runCbIns/CB_INS" >/dev/null 2>&1 && { echo "FAIL: CB insert did not mutate the doc"; exit 1; }
cmp "$WORK/runCbBase/CB_BASE" "$WORK/runCbUndo/CB_UNDO" || { echo "FAIL: CB insert undo did not restore the baseline"; exit 1; }
# DETERMINISM: the insert rerun is byte-identical (save + BMP). Part 46: the
# save claim compares the pre-rerun SNAPSHOT against the rerun's overwrite
# (same-script rerun - the status-bar path label stays identical at any WORK
# length); the BMP claim compares the two OUT dirs' frames.
cmp "$WORK/runCbIns/CB_INS_RUN1" "$WORK/runCbIns/CB_INS" || { echo "FAIL: CB insert rerun save differs"; exit 1; }
cmp "$WORK/runCbIns/scene_editor.bmp" "$WORK/runCbIns2/scene_editor.bmp" || { echo "FAIL: CB insert rerun BMP differs"; exit 1; }
# Element-wise: the insert grows the px track only; the undone doc verbatim-restores.
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
ins = json.load(open(work + "/runCbIns/CB_INS"))
undo = json.load(open(work + "/runCbUndo/CB_UNDO"))
def trk(doc, ch):
    for t in doc["anims"][0]["tracks"]:
        if t["channel"] == ch:
            return t
    raise AssertionError("CB: track %s missing" % ch)
px = [(k["t"], k["v"]) for k in trk(ins, "px")["keys"]]
assert px == [(0.0, 0.0), (1.0, 2.0), (2.0, 4.0)], "CB: inserted px keys %r" % (px,)
py = [(k["t"], k["v"]) for k in trk(ins, "py")["keys"]]
assert py == [(0.0, 1.0), (2.0, 1.0)], "CB: py track churned %r" % (py,)
upx = [(k["t"], k["v"]) for k in trk(undo, "px")["keys"]]
assert upx == [(0.0, 0.0), (2.0, 4.0)], "CB: undone px keys %r" % (upx,)
print("cb doc ok (insert grows px element-wise {0,0},{1,2},{2,4}; py untouched; undo restores)")
PYEOF
CBC_RC=$?
set -e
[ "$CBC_RC" = "0" ] || { echo "FAIL: scenario CB doc probe"; exit 1; }
# --- PIXEL PROBES (position-pinned; the R140/R142 lesson) ---
cat > "$WORK/cb_px.py" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    i = b + x * 3
    return (data[i + 2], data[i + 1], data[i])
WARN = (220, 120, 60)   # key-marker orange (render.blood WARN_*)
PLAYHEAD = (250, 250, 250)  # cursor white
def count(t, color, y0, y1, x0, x1):
    return sum(1 for y in range(y0, y1) for x in range(x0, x1) if px(t, x, y) == color)
ins = read_bmp(work + "/runCbIns/scene_editor.bmp")
sgl = read_bmp(work + "/runCbSgl/scene_editor.bmp")
snap = read_bmp(work + "/runCbSnap/scene_editor.bmp")
# INSERT: three markers on row 0 (the two baseline keys + the new one AT the
# clicked x), py row unchanged, total WARN 64 -> 80.
assert count(ins, WARN, 396, 418, 640, 956) == 48, "CB: insert row-0 WARN %d != 48" % count(ins, WARN, 396, 418, 640, 956)
assert count(ins, WARN, 0, 600, 0, 960) == 80, "CB: insert total WARN %d != 80" % count(ins, WARN, 0, 600, 0, 960)
assert px(ins, 810, 406) == WARN, "CB: insert px(810,406) %r != WARN (new marker at the clicked x?)" % (px(ins, 810, 406),)
assert px(ins, 674, 406) == WARN and px(ins, 946, 406) == WARN, "CB: insert lost a baseline marker"
# SINGLE: two markers only; the clicked point keeps the playhead white.
assert count(sgl, WARN, 0, 600, 0, 960) == 64, "CB: single total WARN %d != 64" % count(sgl, WARN, 0, 600, 0, 960)
assert px(sgl, 810, 406) == PLAYHEAD, "CB: single px(810,406) %r != playhead white" % (px(sgl, 810, 406),)
# SNAP: doc-neutral - the marker total stays 64.
assert count(snap, WARN, 0, 600, 0, 960) == 64, "CB: snap total WARN %d != 64" % count(snap, WARN, 0, 600, 0, 960)
print("cb px ok (insert: row-0 48 + total 80 WARN, new marker at px(810,406); single: 64 WARN + playhead white at the clicked point; snap: 64 WARN)")
PYEOF
python3 "$WORK/cb_px.py" "$WORK"
CBP_RC=$?
set -e
[ "$CBP_RC" = "0" ] || { echo "FAIL: scenario CB pixel probe"; exit 1; }
echo "scenario CB green (timeline double-click: empty-space pair seeks+inserts a key at the clicked time through the 'k' applier (element-wise doc growth + undo byte-fidelity + determinism), on-marker pair snaps the cursor to the key's exact time (scalar + rot-lane, doc-neutral), dead-band pair refuses nozone through both dispatches, track-band pair pages twice (R33 gate mirrored, zero zone leak), single-click preserves the seek-only frame (playhead-white contrast pinned), mid-play refuses at both the act gate and the inner family (zero inserts, doc-neutral), position-pinned pixel witnesses)"

# ---------------------------------------------------------------
# Scenario CC (Arc D deepening part 38): PROPS-PANE DOUBLE-CLICK - the
# DEFERRAL GUARD. The props field rows already open the numeric editor on the
# FIRST press (the click router's EDIT_OPEN_NUM route - the pair has no
# distinct second target), so the props dblclick form STAYS the "unbound"
# recognition marker (SE_OK, the btn family's fail-closed discipline). This
# scenario pins that contract so a future accidental binding change fires
# HERE, and its nosel leg witnesses the part-39 no-selection gate (RE-BASED:
# the pre-part-39 R153 quirk - the props click router resolving field rows
# with NO selection, the paint/pick divergence - is FIXED; the leg now pins
# the consistent refusal). RUNS:
#   - PAIRED FIELD (cc_props, STRICT): select 0, two presses at (400,110) -
#     props row 1 (py): press 1 opens the numeric editor ("edit open mode=num
#     node=0 field=py"), press 2 prints "dblclick x=400 y=110 pane=props
#     unbound"; the open is not a commit - the save is byte-identical to the
#     CB baseline (same seed).
#   - NO-SELECTION GATE (cc_nosel, NON-STRICT, RE-BASED in part 39): the SAME
#     pair with NO selection: press 1 REFUSES norow through the selection-
#     presence gate (part 39 - the pick side now mirrors se_r_props' early-
#     return; the pre-part-39 divergent markers "click props row=..." and
#     "editnum reason=noselection" are ABSENT by construction - the R158-era
#     leg documented that divergence consciously, this re-base witnesses the
#     fixed consistent behavior), press 2 keeps the unbound recognition (the
#     pair gate is click-count based, router-independent). The fix is
#     MARKER-ONLY: neither the old nor the new behavior opens anything, so
#     this run's BMP/save stay byte-identical pre/post (scenario CD pins the
#     consistency claim directly).
# ---------------------------------------------------------------
{ echo "select 0"; echo "pointer 400 110"; echo "pointer 400 110"; echo "save $WORK/runCcProps/CC_PROPS"; } > "$WORK/cc_props.script"
{ echo "pointer 400 110"; echo "pointer 400 110"; } > "$WORK/cc_nosel.script"
mkdir -p "$WORK/runCcProps" "$WORK/runCcNosel"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cc_props.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCcProps" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/ccprops.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cc_nosel.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCcNosel" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/ccnosel.out" 2>&1
grep -q "^\[se] checks green" "$WORK/ccprops.out" || { echo "FAIL: scenario CC props not green"; tail -5 "$WORK/ccprops.out"; exit 1; }
grep -q "^\[se] checks green" "$WORK/ccnosel.out" || { echo "FAIL: scenario CC nosel not green"; tail -5 "$WORK/ccnosel.out"; exit 1; }
# PAIRED FIELD: the first press opens the editor; the second stays unbound.
grep -q "^\[se] click props row=1 field=py$" "$WORK/ccprops.out" || { echo "FAIL: CC props-run click marker missing"; exit 1; }
grep -q "^\[se] edit open mode=num node=0 field=py$" "$WORK/ccprops.out" || { echo "FAIL: CC props-run edit-open marker missing"; exit 1; }
grep -q "^\[se] dblclick x=400 y=110 pane=props unbound$" "$WORK/ccprops.out" || { echo "FAIL: CC props-run unbound marker missing"; exit 1; }
# NO-SELECTION GATE (re-based, part 39): press 1 refuses norow through the
# selection-presence gate; the old divergent markers are absent (the gate
# fires before any row resolution / editnum recursion).
grep -q "^\[se] refused op=click x=400 y=110 reason=norow$" "$WORK/ccnosel.out" || { echo "FAIL: CC nosel gate refusal missing (the part-39 selection gate regressed?)"; exit 1; }
grep -q "^\[se] click props row=" "$WORK/ccnosel.out" && { echo "FAIL: CC nosel run resolved a field row without a selection (the part-39 gate regressed?)"; exit 1; }
grep -q "^\[se] refused op=editnum reason=noselection$" "$WORK/ccnosel.out" && { echo "FAIL: CC nosel run reached editnum's noselection gate (norow must refuse first)"; exit 1; }
grep -q "^\[se] dblclick x=400 y=110 pane=props unbound$" "$WORK/ccnosel.out" || { echo "FAIL: CC nosel unbound marker missing"; exit 1; }
# DOC NEUTRALITY: the open is not a commit.
cmp "$WORK/runCbBase/CB_BASE" "$WORK/runCcProps/CC_PROPS" || { echo "FAIL: CC props run mutated the doc"; exit 1; }
echo "scenario CC green (props double-click deferral guard: the paired field press opens the numeric editor on press 1 and stays the unbound recognizer on press 2 (open is not a commit, doc-neutral), the no-selection leg RE-BASED in part 39 (press 1 refuses norow through the selection-presence gate - pick matches paint; the old divergent row-resolution + editnum-noselection markers absent; press 2 keeps the unbound recognition))"

# ---------------------------------------------------------------
# Scenario CD (Arc D deepening part 39): PROPS-PANE NO-SELECTION CLICK GATE -
# the paint/pick CONSISTENCY fix. Pre-part-39, the props click router resolved
# field rows through the STATIC field list with NO selection gate, while
# se_r_props early-returned on no selection (the paint/pick divergence the
# R158 editdblclk arc located: a no-selection press printed "click props
# row=1 field=py" then refused one level down at editnum's noselection gate).
# The fix gates the row resolution on selection presence (mirroring
# se_r_props' early-return + the tree's norow refusal), so a no-selection
# press refuses norow like the tree does. The fix is MARKER-ONLY: neither the
# old nor the new behavior opens anything, so every frame stays byte-identical
# pre/post (witnessed by the neutrality diff outside this scenario; inside,
# the nosel frame's props field band paints ZERO INK pixels - the paint half
# of the consistency claim - while the with-selection control paints the rows
# the pick resolves). RUNS:
#   - BASE (cd_base, STRICT control): load the seed, save - the doc-neutral
#     baseline for both legs.
#   - NO-SELECTION (cd_nosel, NON-STRICT): ONE press at (400,110) with NO
#     selection: refuses norow through the gate; the row-resolution marker
#     and the editnum noselection refusal are ABSENT (the gate fires before
#     any row resolution / recursion); the save is byte-identical to the base
#     (a refusal commits nothing); the props field band [96,264) x [290,630)
#     paints ZERO INK pixels; determinism rerun byte-identical (save + BMP).
#   - WITH-SELECTION CONTROL (cd_sel, STRICT): the SAME press after `select
#     0`: the row resolves + the numeric editor opens (byte-identical to the
#     pre-fix with-selection behavior - the gate does not over-fire); the
#     field band paints INK glyphs (the rows the pick resolves exist); the
#     open is not a commit (save byte-identical to the base).
#   - TEETH (mutations verified red-then-reverted, byte-exact restores):
#     (1) DROP the selection gate -> the re-based CC nosel leg fires ("FAIL:
#     CC nosel gate refusal missing" - the norow refusal vanishes; the HEAD
#     binary's neutrality diff shows the old divergent markers returning:
#     "click props row=1 field=py" + "editnum reason=noselection"); the suite
#     exits at CC before CD, and cd_nosel pins the same contract. (2) INVERT
#     the gate (refuse WHEN a selection IS present) -> the selected-props
#     witnesses fire starting at AB ("FAIL: AB props-click marker missing" -
#     the row resolution vanishes); cd_sel pins the same contract. Restore ->
#     green (86 scenarios).
# ---------------------------------------------------------------
{ echo "save $WORK/runCdBase/CD_BASE"; } > "$WORK/cd_base.script"
{ echo "pointer 400 110"; echo "save $WORK/runCdNosel/CD_NOSSEL"; } > "$WORK/cd_nosel.script"
{ echo "select 0"; echo "pointer 400 110"; echo "save $WORK/runCdSel/CD_SEL"; } > "$WORK/cd_sel.script"
mkdir -p "$WORK/runCdBase" "$WORK/runCdNosel" "$WORK/runCdSel" "$WORK/runCdNosel2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cd_base.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCdBase" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/cdb.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cd_nosel.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCdNosel" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/cdns.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cd_sel.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCdSel" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/cdsl.out" 2>&1
grep -q "^\[se] checks green" "$WORK/cdb.out" || { echo "FAIL: scenario CD base not green"; tail -5 "$WORK/cdb.out"; exit 1; }
grep -q "^\[se] checks green" "$WORK/cdns.out" || { echo "FAIL: scenario CD nosel not green"; tail -5 "$WORK/cdns.out"; exit 1; }
grep -q "^\[se] checks green" "$WORK/cdsl.out" || { echo "FAIL: scenario CD sel not green"; tail -5 "$WORK/cdsl.out"; exit 1; }
# --- MARKER WITNESSES ---
# NO-SELECTION: the gate refuses norow; NO row resolution, NO editnum recursion.
grep -q "^\[se] refused op=click x=400 y=110 reason=norow$" "$WORK/cdns.out" || { echo "FAIL: CD nosel gate refusal missing"; exit 1; }
grep -q "^\[se] click props row=" "$WORK/cdns.out" && { echo "FAIL: CD nosel run resolved a field row without a selection (the part-39 gate regressed?)"; exit 1; }
grep -q "^\[se] refused op=editnum reason=noselection$" "$WORK/cdns.out" && { echo "FAIL: CD nosel run reached editnum's noselection gate (norow must refuse first)"; exit 1; }
# WITH-SELECTION CONTROL: the row resolves + the editor opens (pre-fix shape).
grep -q "^\[se] click props row=1 field=py$" "$WORK/cdsl.out" || { echo "FAIL: CD sel-run click marker missing"; exit 1; }
grep -q "^\[se] edit open mode=num node=0 field=py$" "$WORK/cdsl.out" || { echo "FAIL: CD sel-run edit-open marker missing"; exit 1; }
# DOC NEUTRALITY: neither leg commits (the refusal opens nothing; the open is
# not a commit).
cmp "$WORK/runCdBase/CD_BASE" "$WORK/runCdNosel/CD_NOSSEL" || { echo "FAIL: CD nosel run mutated the doc"; exit 1; }
cmp "$WORK/runCdBase/CD_BASE" "$WORK/runCdSel/CD_SEL" || { echo "FAIL: CD sel run mutated the doc"; exit 1; }
# DETERMINISM: the nosel rerun is byte-identical (save + BMP). Part 46 (the
# binding/render audit): the rerun leg re-executes cd_nosel.script itself (the
# CJ snapshot idiom) instead of a paired cd_nosel2 script with a DIFFERENT
# save path - the status bar paints the session save path, so the cross-path
# BMP comparison was latent non-deterministic under short WORK dirs (the same
# class AV/AW/AX/AY/CB carried). The snapshot preserves the first run's save
# bytes for the save-determinism claim; the rerun overwrites
# runCdNosel/CD_NOSSEL with byte-identical content.
cp "$WORK/runCdNosel/CD_NOSSEL" "$WORK/runCdNosel/CD_NOSSEL_RUN1"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cd_nosel.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCdNosel2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ab.json" "$APP" > "$WORK/cdns2.out" 2>&1
cmp "$WORK/runCdNosel/CD_NOSSEL_RUN1" "$WORK/runCdNosel/CD_NOSSEL" || { echo "FAIL: CD nosel rerun save differs"; exit 1; }
cmp "$WORK/runCdNosel/scene_editor.bmp" "$WORK/runCdNosel2/scene_editor.bmp" || { echo "FAIL: CD nosel rerun BMP differs"; exit 1; }
# --- PIXEL PROBE (the paint half of the consistency claim; position-pinned) ---
# The props field band ([SE_PROP_ROWS_Y0, +12 fields x SE_PROP_ROW_H) x the
# panel interior) paints ZERO INK in the no-selection frame (se_r_props drew
# no rows - the pick's norow refusal matches) and NONZERO INK in the with-
# selection frame (the rows the pick resolves exist). INK = (225,228,235),
# render.blood's INK_*.
cat > "$WORK/cd_px.py" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def read_bmp(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    return data, off, w, h, row
def px(t, x, y):
    data, off, w, h, row = t
    b = off + (h - 1 - y) * row
    i = b + x * 3
    return (data[i + 2], data[i + 1], data[i])
INK = (225, 228, 235)
def count(t, y0, y1, x0, x1):
    return sum(1 for y in range(y0, y1) for x in range(x0, x1) if px(t, x, y) == INK)
# Field band: SE_PROP_ROWS_Y0 = 96, 12 fields x SE_PROP_ROW_H = 14 -> [96,264);
# panel interior x [290, 630) (prop_x = 288, prop_w = 344).
nosel = read_bmp(work + "/runCdNosel/scene_editor.bmp")
sel = read_bmp(work + "/runCdSel/scene_editor.bmp")
n0 = count(nosel, 96, 264, 290, 630)
s0 = count(sel, 96, 264, 290, 630)
assert n0 == 0, "CD: no-selection frame painted %d INK pixels in the field band (paint/pick divergence?)" % n0
assert s0 > 0, "CD: with-selection frame painted 0 INK pixels in the field band (rows missing?)"
print("cd px ok (nosel field band: 0 INK - paint drew no rows, pick refuses norow; sel field band: %d INK - the resolved rows exist)" % s0)
PYEOF
python3 "$WORK/cd_px.py" "$WORK"
CDP_RC=$?
set -e
[ "$CDP_RC" = "0" ] || { echo "FAIL: scenario CD pixel probe"; exit 1; }
echo "scenario CD green (props no-selection click gate: the pick side refuses norow mirroring se_r_props' early-return (row-resolution + editnum-noselection markers absent, doc-neutral, deterministic), the with-selection control keeps the byte-identical row-resolve + editor-open shape (the gate does not over-fire), position-pinned pixel witnesses pin the paint half (zero INK in the no-selection field band, nonzero with a selection))"

# ---------------------------------------------------------------
# Scenario CE (Arc D deepening part 40): TIMELINE KEY VALUE EDIT - the R158
# gap-list item ("Timeline key VALUE edit - needs a new inline-buffer mode")
# landing its SCALAR lane. The rot arc investigated-and-rejected the
# quaternion-typing buffer; this arc lands the scalar single-f32 case on the
# EXISTING numeric-edit buffer machinery (the commit rides the same
# se_parse_num gate + se_apply routing the setfield commit uses) behind ONE
# new core applier (se_anim_key_val - exact-time targeting, SNAP history,
# the animease refusal forms) + ONE new grammar pair (`animkeyval` commits,
# `animkeyvaledit` opens the buffer) + the 'v' interactive twin (owning-key
# under the scrub cursor - the 'm'/'h' rule, so R158's dblclick snap makes
# the targeting exact). CE1: the grammar commit moves the key's value (doc
# fragment witness), undo restores byte-exactly, determinism rerun. CE2: the
# BUFFER flow through the grammar opener - open prefills the current value,
# editclear + edittypes + editcommit commits through the KEYVAL branch; the
# committed document cmps against a control that sets the SAME value through
# the `animkeyval` grammar (inline path == grammar path by construction), and
# the as-is prefill commit (no typing) leaves the doc byte-identical (the
# formatter's output always parses back). CE3: the INTERACTIVE 'v' twin -
# `key 118` injection drives the real binding through the owning-key walk;
# the committed document cmps against the grammar path (convergence). CE4:
# the refusal battery - absent-target/unknown-node/unknown-clip refusals,
# bad-channel AND bad-ROT badlines (the parse gate is stricter than animease:
# "rot" never reaches the op), the opener's nokey form, the commit's badnum
# form, the play-lock freeze (both halves refuse reason=playing mid-play) -
# every refusal leaves the doc untouched (pre == post cmp) and strict mode
# turns them into a failing exit code. CE-pixels: the timeline overlay's
# position-pinned pixel witness - the ACC border rows paint over the target
# key's track row mid-edit (measured: 2 x 50 px at y 396/415, x 806..855),
# the control paints ZERO in the region, determinism rerun byte-identical.
# ---------------------------------------------------------------
cat > "$WORK/ce.script" <<EOF
new
add Root _ 0 0 0
add A Root 1 0 0
select 1
animadd A walk 1 0
animkey A walk px 0 0
animkey A walk px 0.5 1
animkey A walk px 1 2
save SCENE_CEPRE
animkeyval A walk px 0.5 5
save SCENE_CE1
undo
save SCENE_CEUNDO
EOF
cat > "$WORK/ce2.script" <<EOF
new
add Root _ 0 0 0
add A Root 1 0 0
select 1
animadd A walk 1 0
animkey A walk px 0 0
animkey A walk px 0.5 1
animkey A walk px 1 2
animkeyvaledit A walk px 0.5
editclear
edittypes 5
editcommit
save SCENE_CE2
animkeyvaledit A walk px 0
editcommit
save SCENE_CE3
EOF
cat > "$WORK/cectrl.script" <<EOF
new
add Root _ 0 0 0
add A Root 1 0 0
select 1
animadd A walk 1 0
animkey A walk px 0 0
animkey A walk px 0.5 1
animkey A walk px 1 2
animkeyval A walk px 0.5 5
save SCENE_CECTRL
EOF
cat > "$WORK/ceinter.script" <<EOF
new
add Root _ 0 0 0
add A Root 1 0 0
select 1
animadd A walk 1 0
animkey A walk px 0 0
animkey A walk px 0.5 1
animkey A walk px 1 2
animseek 0.5
key 118
editclear
edittypes 5
editcommit
save SCENE_CEINTER
EOF
# NOTE: SCENE_CE4PRE must be substituted BEFORE SCENE_CE4 (the shorter token
# is a prefix of the longer one - order matters, the K scenario's lesson).
cat > "$WORK/ce4.script" <<EOF
new
add Root _ 0 0 0
add A Root 1 0 0
select 1
animadd A walk 1 0
animkey A walk px 0.5 1
save SCENE_CE4PRE
animkeyval A walk px 0.6 9
animkeyval Ghost walk px 0.5 9
animkeyval A noclipsuch px 0.5 9
animkeyval A walk bogus 0.5 9
animkeyval A walk rot 0.5 9
animkeyvaledit A walk px 0.6
play
animkeyval A walk px 0.5 9
animkeyvaledit A walk px 0.5
stop
animkeyvaledit A walk px 0.5
editclear
edittypes abc
editcommit
animkeyvaledit A walk px 0.5
editcancel
save SCENE_CE4
EOF
sed -i '' -e "s|SCENE_CE4PRE|$WORK/ce4_pre.json|" -e "s|SCENE_CE4|$WORK/ce4.json|" -e "s|SCENE_CEPRE|$WORK/ce_pre.json|" -e "s|SCENE_CEUNDO|$WORK/ce_undo.json|" -e "s|SCENE_CE1|$WORK/ce1.json|" -e "s|SCENE_CE2|$WORK/ce2.json|" -e "s|SCENE_CE3|$WORK/ce3.json|" -e "s|SCENE_CECTRL|$WORK/ce_ctrl.json|" -e "s|SCENE_CEINTER|$WORK/ce_inter.json|" "$WORK/ce.script" "$WORK/ce2.script" "$WORK/cectrl.script" "$WORK/ceinter.script" "$WORK/ce4.script" 2>/dev/null || sed -i -e "s|SCENE_CE4PRE|$WORK/ce4_pre.json|" -e "s|SCENE_CE4|$WORK/ce4.json|" -e "s|SCENE_CEPRE|$WORK/ce_pre.json|" -e "s|SCENE_CEUNDO|$WORK/ce_undo.json|" -e "s|SCENE_CE1|$WORK/ce1.json|" -e "s|SCENE_CE2|$WORK/ce2.json|" -e "s|SCENE_CE3|$WORK/ce3.json|" -e "s|SCENE_CECTRL|$WORK/ce_ctrl.json|" -e "s|SCENE_CEINTER|$WORK/ce_inter.json|" "$WORK/ce.script" "$WORK/ce2.script" "$WORK/cectrl.script" "$WORK/ceinter.script" "$WORK/ce4.script"
mkdir -p "$WORK/runCE" "$WORK/runCE2" "$WORK/runCEctrl" "$WORK/runCEinter" "$WORK/runCE4"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ce.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCE" "$APP" > "$WORK/ce.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ce2.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCE2" "$APP" > "$WORK/ce2.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cectrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCEctrl" "$APP" > "$WORK/cectrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ceinter.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCEinter" "$APP" > "$WORK/ceinter.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ce4.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCE4" "$APP" > "$WORK/ce4.out" 2>&1
# CE1: the grammar commit moves the key's value; undo restores byte-exactly.
grep -q '"t":0.5,"v":1.0' "$WORK/ce_pre.json" || { echo "FAIL: scenario CE pre-edit key not persisted at t=0.5 v=1"; exit 1; }
grep -q '"t":0.5,"v":5.0' "$WORK/ce1.json" || { echo "FAIL: animkeyval commit not persisted at t=0.5 v=5"; exit 1; }
grep -q "^\[se] ok line=[0-9]* op=animkeyval" "$WORK/ce.out" || { echo "FAIL: scenario CE animkeyval ok marker missing"; exit 1; }
cmp "$WORK/ce_pre.json" "$WORK/ce_undo.json" || { echo "FAIL: scenario CE undo did not restore the pre-edit document byte-exactly"; exit 1; }
# CE2: the buffer flow - open prefills, commit routes through the KEYVAL branch.
grep -q "^\[se] anim keyvaledit open node=A clip=walk ch=px t=0.5 v=1" "$WORK/ce2.out" || { echo "FAIL: scenario CE buffer-open marker missing"; exit 1; }
grep -q "^\[se] edit commit mode=3 rc=0 ch=px t=0.5 text=5" "$WORK/ce2.out" || { echo "FAIL: scenario CE keyval-commit marker missing"; exit 1; }
grep -q "^\[se] edit commit mode=3 rc=0 ch=px t=0 text=0" "$WORK/ce2.out" || { echo "FAIL: scenario CE as-is prefill commit marker missing"; exit 1; }
cmp "$WORK/ce2.json" "$WORK/ce_ctrl.json" || { echo "FAIL: inline keyval commit != grammar animkeyval path (byte mismatch)"; exit 1; }
# The as-is prefill commit (no typing) leaves the doc byte-identical (the
# formatter's output always parses back - the K scenario's round-trip form).
cmp "$WORK/ce2.json" "$WORK/ce3.json" || { echo "FAIL: as-is prefill commit left a trace in the saved document"; exit 1; }
# CE3: the interactive 'v' twin converges on the grammar path.
grep -q "^\[se] anim keyvaledit open node=A clip=walk ch=px t=0.5 v=1" "$WORK/ceinter.out" || { echo "FAIL: scenario CE interactive-open marker missing"; exit 1; }
grep -q "^\[se] ok line=[0-9]* op=key" "$WORK/ceinter.out" || { echo "FAIL: scenario CE key-injection ok marker missing"; exit 1; }
cmp "$WORK/ce_inter.json" "$WORK/ce_ctrl.json" || { echo "FAIL: interactive 'v' commit != grammar animkeyval path (byte mismatch)"; exit 1; }
# CE4: the refusal battery - forms witnessed, doc untouched, strict exit.
grep -q "^\[se] refused line=[0-9]* op=animkeyval rc=1" "$WORK/ce4.out" || { echo "FAIL: scenario CE animkeyval semantic refusal missing"; exit 1; }
grep -q "^\[se] badline line=[0-9]* text=animkeyval A walk bogus 0.5 9" "$WORK/ce4.out" || { echo "FAIL: scenario CE bad-channel badline missing"; exit 1; }
grep -q "^\[se] badline line=[0-9]* text=animkeyval A walk rot 0.5 9" "$WORK/ce4.out" || { echo "FAIL: scenario CE rot-channel badline missing (parse gate stricter than animease?)"; exit 1; }
grep -q "^\[se] refused op=animkeyvaledit node=A clip=walk ch=px t=0.6 reason=nokey" "$WORK/ce4.out" || { echo "FAIL: scenario CE opener nokey refusal missing"; exit 1; }
grep -q "^\[se] refused op=animkeyval reason=playing" "$WORK/ce4.out" || { echo "FAIL: scenario CE animkeyval play-lock refusal missing"; exit 1; }
grep -q "^\[se] refused op=animkeyvaledit reason=playing" "$WORK/ce4.out" || { echo "FAIL: scenario CE opener play-lock refusal missing"; exit 1; }
grep -q "^\[se] refused op=editcommit reason=badnum ch=px t=0.5 text=abc" "$WORK/ce4.out" || { echo "FAIL: scenario CE badnum commit refusal missing"; exit 1; }
grep -q "^\[se] edit cancel" "$WORK/ce4.out" || { echo "FAIL: scenario CE cancel marker missing"; exit 1; }
cmp "$WORK/ce4_pre.json" "$WORK/ce4.json" || { echo "FAIL: scenario CE refusals left a trace in the saved document"; exit 1; }
set +e
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ce4.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCE4" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/ce4strict.out" 2>&1
CE4STRICT_RC=$?
set -e
[ "$CE4STRICT_RC" != "0" ] || { echo "FAIL: scenario CE strict mode did not fail on refusals"; exit 1; }
grep -q "^\[se] checks green" "$WORK/ce.out" || { echo "FAIL: scenario CE not green"; tail -5 "$WORK/ce.out"; exit 1; }
grep -q "^\[se] checks green" "$WORK/ce2.out" || { echo "FAIL: scenario CE2 not green"; tail -5 "$WORK/ce2.out"; exit 1; }
grep -q "^\[se] checks green" "$WORK/ceinter.out" || { echo "FAIL: scenario CE3 not green"; tail -5 "$WORK/ceinter.out"; exit 1; }
# Determinism: CE1 + CE2 reruns byte-identical (JSON + BMP).
mkdir -p "$WORK/runCEb" "$WORK/runCE2b"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ce.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCEb" "$APP" > "$WORK/ceb.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ce2.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCE2b" "$APP" > "$WORK/ce2b.out" 2>&1
cmp "$WORK/runCE/scene_editor.bmp" "$WORK/runCEb/scene_editor.bmp" || { echo "FAIL: scenario CE BMP not deterministic across runs"; exit 1; }
cmp "$WORK/runCE2/scene_editor.bmp" "$WORK/runCE2b/scene_editor.bmp" || { echo "FAIL: scenario CE2 BMP not deterministic across runs"; exit 1; }
# CE-pixels: the timeline overlay's position-pinned probe. The mid-edit frame
# (buffer open over the t=0.5 px key) paints the ACC border rows over the
# target key's track row; the control (no 'v') paints NOTHING in the region.
# MEASURED on the binary first, then pinned: the box anchors 4px left of the
# key's marker x (se_tl_marker_x maps t=0.5/dur=1 to x=810 at the default
# layout), width 50px (label "px: 1.5" = 7 chars * 6 + 8 pad), borders at
# y 396 (top) and y 415 (bottom) - the px track's row-0 band. The ACC hue is
# unique inside the timeline pane (rows 56..67 carry pre-existing chrome ACC
# OUTSIDE the pane - the probe region excludes them by construction).
cat > "$WORK/ceon.script" <<EOF
new
add Root _ 0 0 0
add A Root 1 0 0
select 1
animadd A walk 1 0
animkey A walk px 0 0
animkey A walk px 0.5 1
animkey A walk px 1 2
animseek 0.5
key 118
editclear
edittypes 1.5
EOF
cat > "$WORK/cectrlpx.script" <<EOF
new
add Root _ 0 0 0
add A Root 1 0 0
select 1
animadd A walk 1 0
animkey A walk px 0 0
animkey A walk px 0.5 1
animkey A walk px 1 2
animseek 0.5
EOF
mkdir -p "$WORK/runCEon" "$WORK/runCEctrlpx" "$WORK/runCEon2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ceon.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCEon" "$APP" > "$WORK/ceon.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cectrlpx.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCEctrlpx" "$APP" > "$WORK/cectrlpx.out" 2>&1
grep -q "^\[se] checks green" "$WORK/ceon.out" || { echo "FAIL: scenario CE-pixels mid-edit not green"; exit 1; }
grep -q "^\[se] checks green" "$WORK/cectrlpx.out" || { echo "FAIL: scenario CE-pixels control not green"; exit 1; }
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def count_acc(path):
    """Count timeline-overlay ACC border pixels (RGB 60,90,160 -> BGR 160,90,60
    in the 24-bit BMP) inside the position-pinned region x [800,862) y [394,418)
    - the box se_r_timeline's part-40 pass paints over the target key's row."""
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    n = 0
    for y in range(394, 418):
        base = off + (h - 1 - y) * row
        for x in range(800, 862):
            i = base + x * 3
            if data[i] == 160 and data[i + 1] == 90 and data[i + 2] == 60:
                n += 1
    return n
a = count_acc(work + "/runCEon/scene_editor.bmp")
b = count_acc(work + "/runCEctrlpx/scene_editor.bmp")
print("keyval-overlay ACC px: mid-edit=%d control=%d" % (a, b))
assert a == 100, "mid-edit overlay border pixels wrong (expected the measured 2x50, got %d)" % a
assert b == 0, "control frame painted overlay pixels in the timeline region (leak?)"
PYEOF
CEP_RC=$?
set -e
[ "$CEP_RC" = "0" ] || { echo "FAIL: scenario CE-pixels overlay probe"; exit 1; }
# Determinism: the mid-edit rerun byte-identical.
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ceon.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCEon2" "$APP" > "$WORK/ceon2.out" 2>&1
cmp "$WORK/runCEon/scene_editor.bmp" "$WORK/runCEon2/scene_editor.bmp" || { echo "FAIL: scenario CE BMP not deterministic across runs"; exit 1; }
echo "scenario CE green (timeline key VALUE edit: grammar commit + undo byte-exact, buffer-flow open/prefill/commit == grammar path byte-identical, as-is prefill round-trip doc-neutral, interactive 'v' twin converges, refusal battery (absent-target/badnode/noclip/bad-channel/bad-ROT-badline/nokey/badnum/play-lock) doc-untouched + strict exit, overlay ACC border pixel probe (100 mid-edit / 0 control), determinism)"

# ---------------------------------------------------------------
# Scenario CF (Arc D deepening part 41): DUPLICATE-TIME RESOLUTION - the
# family walk idiom's LAST-match behavior pinned end-to-end (the doc/code
# divergence cleanup: the applier family's docs historically claimed "first
# match on duplicates", but their verbatim-identical walks have NO early exit
# and resolve to the LAST match; this arc aligned the docs to the measured
# behavior - DOC-ONLY, zero behavior change). CF1: three exact-time appliers
# (animease / animkeyval / animhandle) over a real duplicate pair (insert 10
# then 20 at t=0.75 - the equal-times-before policy puts document order at
# [20, 10]): ELEMENT-WISE JSON pins prove all three edits land on the LAST
# key (v=30 + ease:1 + the handles ride keys[2]) while the sibling stays
# untouched (v=20, no ease, no handles); undo x3 restores the pre-edit
# document byte-exactly. CF2: animhandleclear takes the SAME slot as the
# setter (the handled last key loses its handles, the value survives - a
# first-match clear would have left them), and a second clear on the
# handle-less result is byte-neutral (the R127 discipline). CF3: the
# interactive 'm' twin converges - the owning-key walk ('m'/'h' rule: last
# key with time <= cursor) resolves the LAST duplicate and the ease-cycle
# commits land on it (the SECOND press reading from=step proves the read
# came from the edited LAST key, not the untouched sibling); the committed
# document cmps against the grammar animease path (byte-identical - app-level
# targeting is consistent with the appliers' actual behavior by construction).
# Determinism: reruns byte-identical (JSON + BMP).
# ---------------------------------------------------------------
cat > "$WORK/cf.script" <<EOF
new
add Root _ 0 0 0
add A Root 1 0 0
select 1
animadd A walk 1 0
animkey A walk px 0 0
animkey A walk px 0.75 10
animkey A walk px 0.75 20
save SCENE_CFPRE
animease A walk px 0.75 step
animkeyval A walk px 0.75 30
animhandle A walk px 0.75 -0.25 0.5 0.25 0
save SCENE_CF1
undo
undo
undo
save SCENE_CFUNDO
EOF
cat > "$WORK/cf2.script" <<EOF
new
add Root _ 0 0 0
add A Root 1 0 0
select 1
animadd A walk 1 0
animkey A walk px 0.75 10
animkey A walk px 0.75 20
animhandle A walk px 0.75 0 0 0 0.5
save SCENE_CFPRE2
animhandleclear A walk px 0.75
save SCENE_CFCLR
animhandleclear A walk px 0.75
save SCENE_CFCLR2
EOF
cat > "$WORK/cf3.script" <<EOF
new
add Root _ 0 0 0
add A Root 1 0 0
select 1
animadd A walk 1 0
animkey A walk px 0.75 10
animkey A walk px 0.75 20
animseek 0.75
key 109
key 109
save SCENE_CFINTER
EOF
cat > "$WORK/cfctrl.script" <<EOF
new
add Root _ 0 0 0
add A Root 1 0 0
select 1
animadd A walk 1 0
animkey A walk px 0.75 10
animkey A walk px 0.75 20
animease A walk px 0.75 step
animease A walk px 0.75 easein
save SCENE_CFCTRL
EOF
# NOTE: substitution order matters - SCENE_CFPRE is a prefix of SCENE_CFPRE2
# and SCENE_CFCLR is a prefix of SCENE_CFCLR2 (the K/CE4PRE lesson).
sed -i '' -e "s|SCENE_CFPRE2|$WORK/cf_pre2.json|" -e "s|SCENE_CFCLR2|$WORK/cf_clr2.json|" -e "s|SCENE_CFPRE|$WORK/cf_pre.json|" -e "s|SCENE_CFCLR|$WORK/cf_clr.json|" -e "s|SCENE_CF1|$WORK/cf1.json|" -e "s|SCENE_CFUNDO|$WORK/cf_undo.json|" -e "s|SCENE_CFINTER|$WORK/cf_inter.json|" -e "s|SCENE_CFCTRL|$WORK/cf_ctrl.json|" "$WORK/cf.script" "$WORK/cf2.script" "$WORK/cf3.script" "$WORK/cfctrl.script" 2>/dev/null || sed -e "s|SCENE_CFPRE2|$WORK/cf_pre2.json|" -e "s|SCENE_CFCLR2|$WORK/cf_clr2.json|" -e "s|SCENE_CFPRE|$WORK/cf_pre.json|" -e "s|SCENE_CFCLR|$WORK/cf_clr.json|" -e "s|SCENE_CF1|$WORK/cf1.json|" -e "s|SCENE_CFUNDO|$WORK/cf_undo.json|" -e "s|SCENE_CFINTER|$WORK/cf_inter.json|" -e "s|SCENE_CFCTRL|$WORK/cf_ctrl.json|" "$WORK/cf.script" "$WORK/cf2.script" "$WORK/cf3.script" "$WORK/cfctrl.script"
mkdir -p "$WORK/runCF" "$WORK/runCF2" "$WORK/runCF3" "$WORK/runCFctrl"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cf.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCF" "$APP" > "$WORK/cf.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cf2.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCF2" "$APP" > "$WORK/cf2.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cf3.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCF3" "$APP" > "$WORK/cf3.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cfctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCFctrl" "$APP" > "$WORK/cfctrl.out" 2>&1
# CF1: the three appliers all took the LAST duplicate; the sibling stayed put.
# (The $ anchors keep op=animhandle from substring-matching op=animhandleclear
# - the AH lesson.)
grep -q "^\[se\] ok line=[0-9]* op=animease$" "$WORK/cf.out" || { echo "FAIL: scenario CF animease ok marker missing"; exit 1; }
grep -q "^\[se\] ok line=[0-9]* op=animkeyval$" "$WORK/cf.out" || { echo "FAIL: scenario CF animkeyval ok marker missing"; exit 1; }
grep -q "^\[se\] ok line=[0-9]* op=animhandle$" "$WORK/cf.out" || { echo "FAIL: scenario CF animhandle ok marker missing"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/cf.out" || { echo "FAIL: scenario CF not green"; tail -5 "$WORK/cf.out"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/cf2.out" || { echo "FAIL: scenario CF2 not green"; tail -5 "$WORK/cf2.out"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/cf3.out" || { echo "FAIL: scenario CF3 not green"; tail -5 "$WORK/cf3.out"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/cfctrl.out" || { echo "FAIL: scenario CF-ctrl not green"; tail -5 "$WORK/cfctrl.out"; exit 1; }
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
def keys(p):
    d = json.load(open(p))
    return d["anims"][0]["tracks"][0]["keys"]
kpre = keys(work + "/cf_pre.json")
kpost = keys(work + "/cf1.json")
kundo = keys(work + "/cf_undo.json")
# Pre-edit: [0@0, 20@0.75, 10@0.75] - the equal-times-before policy.
assert len(kpre) == 3, "cf: expected 3 keys, got %d" % len(kpre)
assert kpre[0] == {"t": 0.0, "v": 0.0}, "cf: base key wrong: %r" % (kpre[0],)
assert kpre[1] == {"t": 0.75, "v": 20.0}, "cf: duplicate pair order wrong (expected [20, 10]): %r" % (kpre[1],)
assert kpre[2] == {"t": 0.75, "v": 10.0}, "cf: duplicate pair order wrong (expected [20, 10]): %r" % (kpre[2],)
# Post-edit: ALL THREE appliers took the LAST match - keys[2] carries the
# value edit + the ease mode + the handles; keys[1] (the sibling) stays put.
assert kpost[0] == {"t": 0.0, "v": 0.0}, "cf: base key moved"
assert kpost[1] == {"t": 0.75, "v": 20.0}, "cf: sibling key was edited (first-match leak?): %r" % (kpost[1],)
assert kpost[2] == {"t": 0.75, "v": 30.0, "ease": 1, "handles": {"in_dx": -0.25, "in_dy": 0.5, "out_dx": 0.25, "out_dy": 0.0}}, "cf: last key did not take all three edits: %r" % (kpost[2],)
# Undo x3 restored the pre-edit document exactly (json-level; the shell cmp
# below pins the byte-level identity).
assert kundo == kpre, "cf: undo x3 did not restore the pre-edit keys"
# CF2: the setter took the LAST match; the clear took the SAME slot.
kpre2 = keys(work + "/cf_pre2.json")
kclr = keys(work + "/cf_clr.json")
assert len(kpre2) == 2, "cf2: expected 2 keys, got %d" % len(kpre2)
assert kpre2[0] == {"t": 0.75, "v": 20.0}, "cf2: sibling wrong: %r" % (kpre2[0],)
assert kpre2[1] == {"t": 0.75, "v": 10.0, "handles": {"in_dx": 0.0, "in_dy": 0.0, "out_dx": 0.0, "out_dy": 0.5}}, "cf2: setter did not take the LAST match: %r" % (kpre2[1],)
assert kclr[0] == {"t": 0.75, "v": 20.0}, "cf2: sibling changed by the clear"
assert kclr[1] == {"t": 0.75, "v": 10.0}, "cf2: clear did not take the LAST match (handles survived?): %r" % (kclr[1],)
print("cf px ok: animease+animkeyval+animhandle all resolved the duplicate pair to the LAST match; sibling untouched; undo x3 restored; clear took the setter's slot")
PYEOF
CFP_RC=$?
set +e
[ "$CFP_RC" = "0" ] || { echo "FAIL: scenario CF json probe"; exit 1; }
set -e
# CF2: the second clear is byte-neutral (R127 discipline - a cleared key
# serializes exactly as before).
cmp "$WORK/cf_clr.json" "$WORK/cf_clr2.json" || { echo "FAIL: scenario CF second clear was not byte-neutral"; exit 1; }
# CF1: undo x3 restored the pre-edit document BYTE-exactly.
cmp "$WORK/cf_pre.json" "$WORK/cf_undo.json" || { echo "FAIL: scenario CF undo x3 did not restore the pre-edit document byte-exactly"; exit 1; }
# CF3: the interactive 'm' twin - the owning-key walk resolved the LAST
# duplicate; the SECOND press read the edited key's mode (from=step), proving
# the read landed on the LAST key (a sibling read would print from=linear).
grep -q "^\[se\] anim ease node=A clip=walk ch=px t=0.75 from=linear to=step" "$WORK/cf3.out" || { echo "FAIL: scenario CF3 first 'm' press marker missing"; grep "\[se\] anim" "$WORK/cf3.out"; exit 1; }
grep -q "^\[se\] anim ease node=A clip=walk ch=px t=0.75 from=step to=easein" "$WORK/cf3.out" || { echo "FAIL: scenario CF3 second 'm' press marker missing (read did not land on the edited LAST key?)"; grep "\[se\] anim" "$WORK/cf3.out"; exit 1; }
cmp "$WORK/cf_inter.json" "$WORK/cf_ctrl.json" || { echo "FAIL: scenario CF3 interactive 'm' path != grammar animease path (byte mismatch)"; exit 1; }
# Determinism: CF1 + CF3 reruns byte-identical (JSON + BMP).
cp "$WORK/cf1.json" "$WORK/cf1_run1.json"
cp "$WORK/cf_inter.json" "$WORK/cf_inter_run1.json"
mkdir -p "$WORK/runCFb" "$WORK/runCF3b"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cf.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCFb" "$APP" > "$WORK/cfb.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cf3.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCF3b" "$APP" > "$WORK/cf3b.out" 2>&1
cmp "$WORK/cf1_run1.json" "$WORK/cf1.json" || { echo "FAIL: scenario CF saved JSON not deterministic across runs"; exit 1; }
cmp "$WORK/cf_inter_run1.json" "$WORK/cf_inter.json" || { echo "FAIL: scenario CF3 saved JSON not deterministic across runs"; exit 1; }
cmp "$WORK/runCF/scene_editor.bmp" "$WORK/runCFb/scene_editor.bmp" || { echo "FAIL: scenario CF BMP not deterministic across runs"; exit 1; }
cmp "$WORK/runCF3/scene_editor.bmp" "$WORK/runCF3b/scene_editor.bmp" || { echo "FAIL: scenario CF3 BMP not deterministic across runs"; exit 1; }
echo "scenario CF green (duplicate-time resolution: animease+animkeyval+animhandle all take the LAST duplicate (element-wise JSON pins, sibling untouched), undo x3 byte-restores, animhandleclear takes the setter's slot + second clear byte-neutral, interactive 'm' owning-key walk converges on the grammar path (second press from=step proves the LAST-key read), determinism (JSON + BMP))"

# ---------------------------------------------------------------
# Scenario CG (Arc D deepening part 42): BLEND-WINDOW PROPERTY EDITING -
# the editkeyval gap-list item ("Blend-window property editing - still no
# affordance") landing its ease lane. FINDINGS THAT SHAPED THE STAGING:
# the BODY hit region the gap note demanded was ALREADY BUILT by part 19
# (the BLENDBODY translate gesture - scenario AO; the note's premise was
# stale), and start/duration already ride the edge/body drags through
# se_blend_edit - so the one blend property with NO editing path was the
# WEIGHT-RAMP EASE (settable only at creation). CG lands: ONE new core
# applier (se_blend_ease - exact-triple targeting mirroring se_blend_edit,
# SNAP history, LINEAR stores .None byte-neutral, element-wise idempotent
# no-op) + ONE new grammar op (`animblendease <node> <clipA> <clipB>
# <mode>`, the se_ease_word whitelist at parse) + the 'b' interactive twin
# (cycle the FIRST document-order blend whose CLOSED window contains the
# scrub cursor - the CUR readout's targeting rule, so display and edit
# agree by construction; blends are per-NODE, no clip/channel resolution).
# Both paths converge on se_blend_ease BY CONSTRUCTION. CG1: the grammar
# commit moves the ease (JSON fragment witness "ease":2), undo restores
# byte-exactly, determinism rerun. CG2: the LINEAR normalization round-trip
# - easein then linear returns the save BYTE-IDENTICALLY to the linear seed
# (the R127 omit_empty shape), and linear-on-linear is a no-op (no history
# entry - the oracle pins the count; the app witnesses the save identity).
# CG3: the INTERACTIVE 'b' twin - `key 98` injection drives the real
# binding; the committed document cmps against the grammar path setting the
# SAME mode (convergence), and the full five-press cycle (LINEAR->STEP->IN->
# OUT->IN_OUT->LINEAR) returns the save byte-identically to the seed (the
# cycle's last step normalizes Some(4)->.None, witnessed by the JSON).
# CG4: the refusal battery - unknown-node/wrong-triple refusals, bad-mode-
# word AND arity badlines, the nowin form (cursor outside every window),
# the noblend form (selected node owns no blend), the play-lock freeze
# (grammar AND 'b' both refuse reason=playing mid-play) - every refusal
# leaves the doc untouched (pre == post cmp) and strict mode turns them
# into a failing exit code. CG-pixels: the CUR readout's position-pinned
# pixel witness - at cursor t=1.0 inside window [0.5,1.5] the linear state
# reads V:3 while the easein state reads V:2.5 (the oracle-pinned blended
# values 2+2*w at w=0.5/0.25): the timeline row band y[378,390) x[640,956)
# differs by EXACTLY the measured 105 bytes, and the FULL-FRAME diff equals
# the row diff (the edit touches NOTHING but the readout digits - the shade,
# markers and chrome stay byte-identical), determinism rerun byte-identical.
# NEUTRALITY: the control run (seed + select + seek, zero ease invocations)
# saves byte-identically to the seed-only state; every non-CG scenario stays
# byte-identical under the HEAD-vs-current binary diff (the feature is
# additive by construction - a new opcode, a previously-unbound key, and a
# parse branch for a previously-badline word).
# TEETH (mutation targets, verified red-then-reverted): (1) drop the
# SE_OP_ANIM_BLENDEASE dispatch branch in se_apply -> the grammar line falls
# through to the catch-all refusal (cg_gram's ok marker vanishes, rc=1
# fires); (2) drop the window-containment gate in the 'b' handler (target
# blends[0] unconditionally) -> cg_nowin's nowin refusal vanishes (the press
# cycles the wrong blend instead) - both restored green.
# ---------------------------------------------------------------
cat > "$WORK/cg.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
save SCENE_CGPRE
select 0
animseek 1.0
animblendease Box walk run easein
save SCENE_CG1
undo
save SCENE_CGUNDO
animblendease Box walk run easein
animblendease Box walk run linear
save SCENE_CGNORM
EOF
cat > "$WORK/cgref.script" <<EOF
new
add Box _ 0 0 0
add Box2 _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
save SCENE_CGREFPRE
select 0
animseek 1.0
animblendease Ghost walk run easein
animblendease Box noclipsuch run easein
animblendease Box walk run bogusword
animblendease Box walk run
animblendease Box walk run easein extra
animseek 0.0
key 98
select 1
key 98
play
animblendease Box walk run easein
key 98
stop
save SCENE_CGREF
EOF
cat > "$WORK/cgctrl.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
select 0
animseek 1.0
save SCENE_CGCTRL
EOF
cat > "$WORK/cginter.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
select 0
animseek 1.0
key 98
save SCENE_CGINTER
EOF
cat > "$WORK/cgcycle.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
save SCENE_CGCYCLEPRE
select 0
animseek 1.0
key 98
key 98
key 98
key 98
key 98
save SCENE_CGCYCLE
EOF
# NOTE: SCENE_CGREFPRE must be substituted BEFORE SCENE_CGREF (the shorter
# token is a prefix of the longer one - order matters, the K scenario's lesson).
sed -i '' -e "s|SCENE_CGREFPRE|$WORK/cgref_pre.json|" -e "s|SCENE_CGREF|$WORK/cgref.json|" -e "s|SCENE_CGPRE|$WORK/cg_pre.json|" -e "s|SCENE_CGUNDO|$WORK/cg_undo.json|" -e "s|SCENE_CG1|$WORK/cg1.json|" -e "s|SCENE_CGNORM|$WORK/cg_norm.json|" -e "s|SCENE_CGCTRL|$WORK/cg_ctrl.json|" -e "s|SCENE_CGINTER|$WORK/cg_inter.json|" -e "s|SCENE_CGCYCLEPRE|$WORK/cg_cycle_pre.json|" -e "s|SCENE_CGCYCLE|$WORK/cg_cycle.json|" "$WORK/cg.script" "$WORK/cgref.script" "$WORK/cgctrl.script" "$WORK/cginter.script" "$WORK/cgcycle.script" 2>/dev/null || sed -i -e "s|SCENE_CGREFPRE|$WORK/cgref_pre.json|" -e "s|SCENE_CGREF|$WORK/cgref.json|" -e "s|SCENE_CGPRE|$WORK/cg_pre.json|" -e "s|SCENE_CGUNDO|$WORK/cg_undo.json|" -e "s|SCENE_CG1|$WORK/cg1.json|" -e "s|SCENE_CGNORM|$WORK/cg_norm.json|" -e "s|SCENE_CGCTRL|$WORK/cg_ctrl.json|" -e "s|SCENE_CGINTER|$WORK/cg_inter.json|" -e "s|SCENE_CGCYCLEPRE|$WORK/cg_cycle_pre.json|" -e "s|SCENE_CGCYCLE|$WORK/cg_cycle.json|" "$WORK/cg.script" "$WORK/cgref.script" "$WORK/cgctrl.script" "$WORK/cginter.script" "$WORK/cgcycle.script"
mkdir -p "$WORK/runCG" "$WORK/runCGref" "$WORK/runCGctrl" "$WORK/runCGinter" "$WORK/runCGcycle"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cg.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCG" "$APP" > "$WORK/cg.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cgref.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCGref" "$APP" > "$WORK/cgref.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cgctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCGctrl" "$APP" > "$WORK/cgctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cginter.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCGinter" "$APP" > "$WORK/cginter.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cgcycle.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCGcycle" "$APP" > "$WORK/cgcycle.out" 2>&1
# CG1: the grammar commit moves the ease; undo restores byte-exactly.
grep -q '"blends":\[{"node":"Box","clip_a":"walk","clip_b":"run","start":0.5,"duration":1.0}\]' "$WORK/cg_pre.json" || { echo "FAIL: scenario CG pre-edit blend not persisted linear (no ease field)"; cat "$WORK/cg_pre.json"; exit 1; }
grep -q '"blends":\[{"node":"Box","clip_a":"walk","clip_b":"run","start":0.5,"duration":1.0,"ease":2}\]' "$WORK/cg1.json" || { echo "FAIL: animblendease commit not persisted at ease=2 (EASE_IN)"; cat "$WORK/cg1.json"; exit 1; }
grep -q "^\[se\] ok line=[0-9]* op=animblendease" "$WORK/cg.out" || { echo "FAIL: scenario CG animblendease ok marker missing"; exit 1; }
cmp "$WORK/cg_pre.json" "$WORK/cg_undo.json" || { echo "FAIL: scenario CG undo did not restore the pre-edit document byte-exactly"; exit 1; }
# CG2: the LINEAR normalization round-trip - easein then linear returns the
# save byte-identically to the linear seed (omit_empty), and the explicit
# linear word never writes a field.
cmp "$WORK/cg_pre.json" "$WORK/cg_norm.json" || { echo "FAIL: CG normalization round-trip not byte-identical to the linear seed"; exit 1; }
if grep -q 'ease":' "$WORK/cg_norm.json"; then echo "FAIL: CG normalized blend emitted an ease field (omit_empty broken)"; exit 1; fi
# CG3: the interactive 'b' twin converges on the grammar path (both set STEP
# from LINEAR at the same cursor); the full five-press cycle returns the save
# byte-identically to the seed (the last step normalizes Some(4)->.None).
grep -q "^\[se\] anim blendease node=Box clips=walk/run from=linear to=step" "$WORK/cginter.out" || { echo "FAIL: scenario CG interactive 'b' marker missing"; grep "\[se\] anim" "$WORK/cginter.out"; exit 1; }
cat > "$WORK/cgstep.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
select 0
animseek 1.0
animblendease Box walk run step
save $WORK/cg1_step.json
EOF
mkdir -p "$WORK/runCGstep"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cgstep.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCGstep" "$APP" > "$WORK/cgstep.out" 2>&1
cmp "$WORK/cg_inter.json" "$WORK/cg1_step.json" || { echo "FAIL: interactive 'b' commit != grammar animblendease path (byte mismatch)"; exit 1; }
cmp "$WORK/cg_cycle_pre.json" "$WORK/cg_cycle.json" || { echo "FAIL: five-press 'b' cycle did not return the save byte-identically to the seed"; exit 1; }
grep -c "^\[se\] anim blendease node=Box clips=walk/run from=" "$WORK/cgcycle.out" | grep -q "^5$" || { echo "FAIL: scenario CG cycle expected 5 ease markers"; exit 1; }
grep -q "from=easeinout to=linear" "$WORK/cgcycle.out" || { echo "FAIL: scenario CG cycle final wrap marker missing"; exit 1; }
# CG4: the refusal battery - forms witnessed, doc untouched, strict exit.
grep -q "^\[se\] refused op=animblendease node=Box2 reason=noblend" "$WORK/cgref.out" || { echo "FAIL: scenario CG noblend refusal missing"; exit 1; }
grep -q "^\[se\] refused op=animblendease node=Box t=0 reason=nowin" "$WORK/cgref.out" || { echo "FAIL: scenario CG nowin refusal missing"; exit 1; }
grep -q "^\[se\] badline line=[0-9]* text=animblendease Box walk run bogusword" "$WORK/cgref.out" || { echo "FAIL: scenario CG bad-mode-word badline missing"; exit 1; }
grep -q "^\[se\] badline line=[0-9]* text=animblendease Box walk run$" "$WORK/cgref.out" || { echo "FAIL: scenario CG arity-underflow badline missing"; exit 1; }
grep -q "^\[se\] badline line=[0-9]* text=animblendease Box walk run easein extra" "$WORK/cgref.out" || { echo "FAIL: scenario CG arity-overflow badline missing"; exit 1; }
NPLAY=$(grep -c "^\[se\] refused op=animblendease reason=playing" "$WORK/cgref.out")
[ "$NPLAY" = "2" ] || { echo "FAIL: scenario CG expected 2 play-lock refusals (grammar + 'b'), got $NPLAY"; exit 1; }
cmp "$WORK/cgref_pre.json" "$WORK/cgref.json" || { echo "FAIL: scenario CG refusals left a trace in the saved document"; exit 1; }
# The semantic refusals (unknown node / wrong triple) print the generic
# rc=1 drain form (the app layer routes them through se_apply).
grep -q "^\[se\] refused line=[0-9]* op=animblendease rc=1" "$WORK/cgref.out" || { echo "FAIL: scenario CG animblendease semantic refusal missing"; exit 1; }
set +e
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cgref.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCGref" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/cgrefstrict.out" 2>&1
CGSTRICT_RC=$?
set -e
[ "$CGSTRICT_RC" != "0" ] || { echo "FAIL: scenario CG strict mode did not fail on refusals"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/cg.out" || { echo "FAIL: scenario CG not green"; tail -5 "$WORK/cg.out"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/cginter.out" || { echo "FAIL: scenario CG interactive run not green"; exit 1; }
# Neutrality: the control run (zero ease invocations) saves byte-identically
# to the seed-only state (select/seek never touch the blend list).
cmp "$WORK/cg_pre.json" "$WORK/cg_ctrl.json" || { echo "FAIL: CG control run diverged from the seed state (select/seek leaked?)"; exit 1; }
# CG-pixels: the CUR readout's position-pinned probe. At cursor t=1.0 inside
# window [0.5,1.5] the linear state reads V:3 while the easein state reads
# V:2.5 (the oracle-pinned blended values at w=0.5/0.25). MEASURED on the
# binary first, then pinned: the timeline row band y[378,390) x[640,956)
# differs by EXACTLY 105 bytes, and the full-frame diff EQUALS the row diff
# (the edit touches nothing but the readout digits).
cat > "$WORK/cglin.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
select 0
animseek 1.0
EOF
cat > "$WORK/cgeased.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
select 0
animseek 1.0
animblendease Box walk run easein
EOF
mkdir -p "$WORK/runCGlin" "$WORK/runCGeased"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cglin.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCGlin" "$APP" > "$WORK/cglin.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cgeased.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCGeased" "$APP" > "$WORK/cgeased.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/cglin.out" || { echo "FAIL: scenario CG-pixels linear leg not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/cgeased.out" || { echo "FAIL: scenario CG-pixels eased leg not green"; exit 1; }
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def rows(path, y0, y1, x0, x1):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    row = (w * 3 + 3) // 4 * 4
    out = bytearray()
    for y in range(y0, y1):
        base = off + (h - 1 - y) * row
        out += data[base + x0*3 : base + x1*3]
    return bytes(out)
lin = work + "/runCGlin/scene_editor.bmp"
eas = work + "/runCGeased/scene_editor.bmp"
# CUR readout row (timeline y 378..390): linear shows V:3, easein shows
# V:2.5 - different glyphs, different pixels (the measured 105-byte diff).
cur_l = rows(lin, 378, 390, 640, 956)
cur_e = rows(eas, 378, 390, 640, 956)
assert cur_l != cur_e, "CUR readout identical across ease states (readout override inert?)"
row_diff = sum(1 for i in range(len(cur_l)) if cur_l[i] != cur_e[i])
fa = open(lin, 'rb').read()
fb = open(eas, 'rb').read()
full_diff = sum(1 for i in range(min(len(fa), len(fb))) if fa[i] != fb[i])
print("CG CUR row diff=%d full-frame diff=%d" % (row_diff, full_diff))
assert row_diff == 105, "CUR row diff wrong (expected the measured 105, got %d)" % row_diff
assert full_diff == row_diff, "full-frame diff escaped the CUR row region (leak? %d vs %d)" % (full_diff, row_diff)
PYEOF
CGP_RC=$?
set -e
[ "$CGP_RC" = "0" ] || { echo "FAIL: scenario CG-pixels readout probe"; exit 1; }
# Determinism: the CG1 + pixel-leg reruns byte-identical (JSON + BMP).
cp "$WORK/cg1.json" "$WORK/cg1_run1.json"
mkdir -p "$WORK/runCGb" "$WORK/runCGlin2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cg.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCGb" "$APP" > "$WORK/cgb.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cglin.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCGlin2" "$APP" > "$WORK/cglin2.out" 2>&1
cmp "$WORK/cg1_run1.json" "$WORK/cg1.json" || { echo "FAIL: scenario CG saved JSON not deterministic across runs"; exit 1; }
cmp "$WORK/runCG/scene_editor.bmp" "$WORK/runCGb/scene_editor.bmp" || { echo "FAIL: scenario CG BMP not deterministic across runs"; exit 1; }
cmp "$WORK/runCGlin/scene_editor.bmp" "$WORK/runCGlin2/scene_editor.bmp" || { echo "FAIL: scenario CG-pixels BMP not deterministic across runs"; exit 1; }
echo "scenario CG green (blend-window property editing: grammar commit + undo byte-exact, LINEAR normalization round-trip byte-identical, interactive 'b' twin converges on the grammar path, five-press cycle returns to the linear seed, refusal battery (noblend/nowin/badline x3/semantic rc=1/play-lock x2) doc-untouched + strict exit, CUR readout pixel probe (105-byte confined diff, V:3 vs V:2.5), neutrality control, determinism (JSON + BMP))"

# ---------------------------------------------------------------
# Scenario CH (Arc D deepening part 43): BLEND-WINDOW SHAPE GRAMMAR TWIN -
# the editblendwin gap-list item #1 post-R162 ("Blend window SHAPE grammar
# twin - se_blend_edit remains drag-only; scripts cannot edit a window
# without clear+re-add") landing its smallest well-defined next step. CG
# (part 42) landed the EASE lane of blend-window property editing; the
# window's START/DURATION still rode ONLY the part 18 edge-band drags +
# part 19 body translate drag (both committing through core se_blend_edit -
# no grammar/script path existed). CH lands the grammar twin RIDING THE
# EXISTING applier: ONE new opcode (SE_OP_ANIM_BLENDEDIT = 46) + ONE new
# grammar word (`animblendedit <node> <clipA> <clipB> <start> <duration>`,
# exact 6-token arity, BOTH numerics required - the applier writes the full
# window pair in one snapshot, so a partial form would need sentinel values
# or dispatch-layer re-targeting; the required pair keeps the grammar 1:1
# with se_blend_edit's signature and with animblend's own required numeric
# pair) + the se_apply dispatch branch that calls se_blend_edit VERBATIM
# (no new applier - the drag commit path and the scripted commit path
# converge on ONE core surface by construction) + play-lock membership (the
# animblendease uniformity precedent). Parse gates: the STRICT se_parse_num
# on BOTH numerics (garbage/exponent/double-dot = badline); negative start
# / non-positive duration parse as legal SHAPE but the OP refuses them (the
# animseek responsibility split, animblend verbatim). Idempotent no-op rides
# the applier: same start AND duration -> true, NO mutation, NO history.
# CH1: the grammar commit moves the window (JSON fragment witness
# "start":0.25,"duration":0.5), undo restores byte-exactly, determinism
# rerun. CH2: the idempotent no-op - a second identical edit prints ok and
# saves BYTE-IDENTICALLY to the first (no history entry - the oracle pins
# the count precisely). CH3: the refusal battery - unknown-node/wrong-triple
# semantic refusals, negative-start/zero-duration op refusals (legal SHAPE,
# refused at the op), garbage/arity-underflow/arity-overflow badlines, the
# play-lock freeze (reason=playing mid-play) - every refusal leaves the doc
# untouched (pre == post cmp) and strict mode turns them into a failing
# exit code. CH-pixels: the position-pinned pixel witness - at cursor t=1.0
# the linear window [0.5,1.5] reads V:3 (midpoint) while the moved window
# [0.25,0.75] reads V:4 (past the new end, pure B): the CUR readout row band
# differs by EXACTLY the measured 93 bytes, and the violet window shade
# SHIFTED LEFT by EXACTLY 68 px on BOTH edges (x[810,945] -> x[742,877],
# the 0.25s leftward move at the measured 272 px/s timeline scale - the
# original window was right-clipped at the 1.0s document end, so both states
# render 0.5s-wide shades), and the FULL-FRAME diff (8229 bytes) is confined
# to the two expected bands (CUR digits y[380,386] + shade rows y[396,415] -
# NOTHING else changed: markers, chrome and preview stay byte-identical).
# NEUTRALITY: the control run (seed + select + seek, zero animblendedit
# invocations) saves byte-identically to the seed-only state; the feature is
# additive by construction (a new opcode + a previously-badline parse branch
# - the new word was unreachable from every pre-existing scenario), and the
# part 18/19 drag paths ride the UNTOUCHED se_blend_edit applier (HEAD-vs-
# current binary diffs on the drag scenarios pin them byte-identical).
# TEETH (mutation targets, verified red-then-reverted): (1) drop the
# SE_OP_ANIM_BLENDEDIT dispatch branch in se_apply -> the grammar line falls
# through to the catch-all refusal (ch.script's ok marker vanishes, rc=1
# fires, CH1's JSON fragment pin fails); (2) drop the play-lock membership
# -> chref's reason=playing marker vanishes (the mid-play edit commits
# instead) - both restored green.
# ---------------------------------------------------------------
cat > "$WORK/ch.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
save SCENE_CHPRE
select 0
animseek 1.0
animblendedit Box walk run 0.25 0.5
save SCENE_CH1
undo
save SCENE_CHUNDO
animblendedit Box walk run 0.25 0.5
animblendedit Box walk run 0.25 0.5
save SCENE_CHNOOP
EOF
cat > "$WORK/chref.script" <<EOF
new
add Box _ 0 0 0
add Box2 _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
save SCENE_CHREFPRE
select 0
animseek 1.0
animblendedit Ghost walk run 0.25 0.5
animblendedit Box noclipsuch run 0.25 0.5
animblendedit Box walk run -1.0 0.5
animblendedit Box walk run 0.5 0
animblendedit Box walk run abc
animblendedit Box walk run 0.25
animblendedit Box walk run 0.25 0.5 extra
animseek 0.0
play
animblendedit Box walk run 0.25 0.5
stop
save SCENE_CHREF
EOF
cat > "$WORK/chctrl.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
select 0
animseek 1.0
save SCENE_CHCTRL
EOF
cat > "$WORK/chlin.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
select 0
animseek 1.0
EOF
cat > "$WORK/chmoved.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
select 0
animseek 1.0
animblendedit Box walk run 0.25 0.5
EOF
# NOTE: SCENE_CHREFPRE must be substituted BEFORE SCENE_CHREF (the shorter
# token is a prefix of the longer one - order matters, the K scenario's lesson).
sed -i '' -e "s|SCENE_CHREFPRE|$WORK/chref_pre.json|" -e "s|SCENE_CHREF|$WORK/ch_ref.json|" -e "s|SCENE_CHPRE|$WORK/ch_pre.json|" -e "s|SCENE_CHUNDO|$WORK/ch_undo.json|" -e "s|SCENE_CHNOOP|$WORK/ch_noop.json|" -e "s|SCENE_CHCTRL|$WORK/ch_ctrl.json|" -e "s|SCENE_CH1|$WORK/ch1.json|" "$WORK/ch.script" "$WORK/chref.script" "$WORK/chctrl.script" 2>/dev/null || sed -i -e "s|SCENE_CHREFPRE|$WORK/chref_pre.json|" -e "s|SCENE_CHREF|$WORK/ch_ref.json|" -e "s|SCENE_CHPRE|$WORK/ch_pre.json|" -e "s|SCENE_CHUNDO|$WORK/ch_undo.json|" -e "s|SCENE_CHNOOP|$WORK/ch_noop.json|" -e "s|SCENE_CHCTRL|$WORK/ch_ctrl.json|" -e "s|SCENE_CH1|$WORK/ch1.json|" "$WORK/ch.script" "$WORK/chref.script" "$WORK/chctrl.script"
mkdir -p "$WORK/runCH" "$WORK/runCHref" "$WORK/runCHctrl" "$WORK/runCHlin" "$WORK/runCHmoved"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ch.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCH" "$APP" > "$WORK/ch.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/chref.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCHref" "$APP" > "$WORK/chref.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/chctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCHctrl" "$APP" > "$WORK/chctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/chlin.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCHlin" "$APP" > "$WORK/chlin.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/chmoved.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCHmoved" "$APP" > "$WORK/chmoved.out" 2>&1
# CH1: the grammar commit moves the window; undo restores byte-exactly.
grep -q '"blends":\[{"node":"Box","clip_a":"walk","clip_b":"run","start":0.5,"duration":1.0}\]' "$WORK/ch_pre.json" || { echo "FAIL: scenario CH pre-edit blend not persisted at the seed window"; cat "$WORK/ch_pre.json"; exit 1; }
grep -q '"blends":\[{"node":"Box","clip_a":"walk","clip_b":"run","start":0.25,"duration":0.5}\]' "$WORK/ch1.json" || { echo "FAIL: animblendedit commit not persisted at the moved window"; cat "$WORK/ch1.json"; exit 1; }
grep -q "^\[se\] ok line=[0-9]* op=animblendedit" "$WORK/ch.out" || { echo "FAIL: scenario CH animblendedit ok marker missing"; exit 1; }
cmp "$WORK/ch_pre.json" "$WORK/ch_undo.json" || { echo "FAIL: scenario CH undo did not restore the pre-edit document byte-exactly"; exit 1; }
# CH2: the idempotent no-op - the second identical edit saves byte-
# identically to the first (same window -> true, NO history entry; the
# oracle pins the history count precisely).
cmp "$WORK/ch1.json" "$WORK/ch_noop.json" || { echo "FAIL: scenario CH no-op edit changed the saved document"; exit 1; }
[ "$(grep -c '^\[se\] ok line=[0-9]* op=animblendedit' "$WORK/ch.out")" = "3" ] || { echo "FAIL: scenario CH expected 3 animblendedit ok markers (edit + no-op pair), got $(grep -c '^\[se\] ok line=[0-9]* op=animblendedit' "$WORK/ch.out")"; exit 1; }
# CH3: the refusal battery - semantic refusals (unknown node / wrong triple
# / negative start / zero duration), badlines (garbage numeric / arity
# underflow / arity overflow), the play-lock freeze.
grep -c "^\[se\] refused line=[0-9]* op=animblendedit rc=1" "$WORK/chref.out" | grep -q "^5$" || { echo "FAIL: scenario CH expected 5 semantic rc=1 refusals, got $(grep -c '^\[se\] refused line=[0-9]* op=animblendedit rc=1' "$WORK/chref.out")"; exit 1; }
grep -q "^\[se\] badline line=[0-9]* text=animblendedit Box walk run abc" "$WORK/chref.out" || { echo "FAIL: scenario CH garbage-numeric badline missing"; exit 1; }
grep -q "^\[se\] badline line=[0-9]* text=animblendedit Box walk run 0.25$" "$WORK/chref.out" || { echo "FAIL: scenario CH arity-underflow badline missing"; exit 1; }
grep -q "^\[se\] badline line=[0-9]* text=animblendedit Box walk run 0.25 0.5 extra" "$WORK/chref.out" || { echo "FAIL: scenario CH arity-overflow badline missing"; exit 1; }
grep -q "^\[se\] refused op=animblendedit reason=playing" "$WORK/chref.out" || { echo "FAIL: scenario CH play-lock refusal missing"; exit 1; }
cmp "$WORK/chref_pre.json" "$WORK/ch_ref.json" || { echo "FAIL: scenario CH refusals left a trace in the saved document"; exit 1; }
set +e
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/chref.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCHref" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/chrefstrict.out" 2>&1
CHSTRICT_RC=$?
set -e
[ "$CHSTRICT_RC" != "0" ] || { echo "FAIL: scenario CH strict mode did not fail on refusals"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/ch.out" || { echo "FAIL: scenario CH not green"; tail -5 "$WORK/ch.out"; exit 1; }
# Neutrality: the control run (zero animblendedit invocations) saves
# byte-identically to the seed-only state (select/seek never touch the list).
cmp "$WORK/ch_pre.json" "$WORK/ch_ctrl.json" || { echo "FAIL: CH control run diverged from the seed state (select/seek leaked?)"; exit 1; }
# CH-pixels: the position-pinned probe. At cursor t=1.0 the linear window
# [0.5,1.5] reads V:3 (midpoint w=0.5) while the moved window [0.25,0.75]
# reads V:4 (past the new end, pure B). MEASURED on the binary first, then
# pinned: the CUR readout row band y[378,390) x[640,956) differs by EXACTLY
# 93 bytes; the violet shade (RGB 120,70,200) shifted LEFT by EXACTLY 68 px
# on both edges (x[810,945] -> x[742,877]); the FULL-FRAME diff (8229 bytes)
# is confined to the CUR-digit band y[380,386] + the shade band y[396,415].
grep -q "^\[se\] checks green" "$WORK/chlin.out" || { echo "FAIL: scenario CH-pixels linear leg not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/chmoved.out" || { echo "FAIL: scenario CH-pixels moved leg not green"; exit 1; }
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def load(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    rowlen = (w * 3 + 3) // 4 * 4
    return data, off, w, h, rowlen
def rows(data, off, w, h, rowlen, y0, y1, x0, x1):
    out = bytearray()
    for y in range(y0, y1):
        base = off + (h - 1 - y) * rowlen
        out += data[base + x0*3 : base + x1*3]
    return bytes(out)
lin_p = work + "/runCHlin/scene_editor.bmp"
mov_p = work + "/runCHmoved/scene_editor.bmp"
fa, off, w, h, rowlen = load(lin_p)
fb = open(mov_p, 'rb').read()
# CUR readout row band (CG convention): V:3 vs V:4 - different glyphs.
cur_l = rows(fa, off, w, h, rowlen, 378, 390, 640, 956)
cur_m = rows(fb, off, w, h, rowlen, 378, 390, 640, 956)
assert cur_l != cur_m, "CUR readout identical across shape states (readout override inert?)"
row_diff = sum(1 for i in range(len(cur_l)) if cur_l[i] != cur_m[i])
full_diff = sum(1 for i in range(min(len(fa), len(fb))) if fa[i] != fb[i])
print("CH CUR row diff=%d full-frame diff=%d" % (row_diff, full_diff))
assert row_diff == 93, "CUR row diff wrong (expected the measured 93, got %d)" % row_diff
assert full_diff == 8229, "full-frame diff wrong (expected the measured 8229, got %d)" % full_diff
# Confinement: every differing row lives in the CUR-digit band y[380,386]
# or the shade band y[396,415] - markers, chrome and preview stay identical.
for y in range(h):
    ba = off + (h - 1 - y) * rowlen
    d = sum(1 for i in range(w * 3) if fa[ba + i] != fb[ba + i])
    if d and not ((380 <= y <= 386) or (396 <= y <= 415)):
        assert False, "diff escaped the expected bands at row %d (%d bytes)" % (y, d)
# The violet shade SHIFTED LEFT by exactly 68 px on BOTH edges (the 0.25s
# leftward move at the measured 272 px/s scale; the seed window was
# right-clipped at the 1.0s document end, so both states render 0.5s-wide
# shades - the shift, not the width, is the witness).
V = (200, 70, 120)  # BLEND violet (120,70,200) RGB in BMP BGR order
def shade_xrange(data):
    xs = []
    for y in range(396, 416):
        base = off + (h - 1 - y) * rowlen
        for x in range(w):
            p = base + x * 3
            if (data[p], data[p+1], data[p+2]) == V:
                xs.append(x)
    return (min(xs), max(xs), len(xs)) if xs else None
sl = shade_xrange(fa)
sm = shade_xrange(fb)
assert sl is not None and sm is not None, "violet shade missing in a state"
print("CH shade lin=%s moved=%s" % (str(sl), str(sm)))
assert sl == (810, 945, 2712), "linear shade extent wrong (expected the measured (810, 945, 2712), got %s)" % (sl,)
assert sm == (742, 877, 2720), "moved shade extent wrong (expected the measured (742, 877, 2720), got %s)" % (sm,)
assert sl[0] - sm[0] == 68 and sl[1] - sm[1] == 68, "shade shift wrong (expected exactly 68 px on both edges)"
PYEOF
CHP_RC=$?
set -e
[ "$CHP_RC" = "0" ] || { echo "FAIL: scenario CH-pixels probe"; exit 1; }
# Determinism: the CH1 + pixel-leg reruns byte-identical (JSON + BMP).
cp "$WORK/ch1.json" "$WORK/ch1_run1.json"
mkdir -p "$WORK/runCHb" "$WORK/runCHmoved2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ch.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCHb" "$APP" > "$WORK/chb.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/chmoved.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCHmoved2" "$APP" > "$WORK/chmoved2.out" 2>&1
cmp "$WORK/ch1_run1.json" "$WORK/ch1.json" || { echo "FAIL: scenario CH saved JSON not deterministic across runs"; exit 1; }
cmp "$WORK/runCH/scene_editor.bmp" "$WORK/runCHb/scene_editor.bmp" || { echo "FAIL: scenario CH BMP not deterministic across runs"; exit 1; }
cmp "$WORK/runCHmoved/scene_editor.bmp" "$WORK/runCHmoved2/scene_editor.bmp" || { echo "FAIL: scenario CH-pixels BMP not deterministic across runs"; exit 1; }
echo "scenario CH green (blend-window SHAPE grammar twin: animblendedit rides the existing se_blend_edit applier - grammar commit + undo byte-exact, idempotent no-op save-identical, refusal battery (semantic rc=1 x5/badline x3/play-lock) doc-untouched + strict exit, neutrality control, CUR readout pixel probe (93-byte diff, V:3 vs V:4), violet shade shifted exactly 68 px on both edges (x[810,945]->x[742,877]), full-frame diff confined to the CUR+shade bands (8229 bytes), determinism (JSON + BMP))"

# ---------------------------------------------------------------
# Scenario CI (Arc D deepening part 44): BLEND-WINDOW SHAPE KEYBOARD TWIN -
# the editblendshape gap-list item #3 post-R163 ("Shape-edit KEYBOARD twin
# (like 'b' for ease) ... a nudge-style twin is optional polish, not a gap
# blocker") landing as the nudge-style complement to the drag + grammar
# paths. CG landed the EASE keyboard twin ('b'); CH landed the SHAPE grammar
# twin (animblendedit); CI lands the SHAPE keyboard twin: TWO new keys - 'q'
# (113) walks the targeted blend window's START later by SE_BLEND_SHAPE_STEP
# (0.25s, dyadic-exact; the body-translate convention), 'd' (100) grows its
# DURATION (the end-edge convention). TARGETING rides the SAME closed-window
# rule 'b' uses (the FIRST document-order blend whose CLOSED window
# [start, start+duration] contains the scrub cursor - display and edit agree
# by construction); the commit rides the EXISTING se_blend_edit applier with
# the FULL pair (read-rewrite-both at the app layer - the applier's
# one-snapshot contract untouched, no core surface added, the partial-edit
# grammar stays deferred per gap item #4). ONE new pseudo-opcode (139,
# payload 0=start/1=duration - the AnimHandleNudge direction-payload shape),
# two Msg variants, two default-branch bindings; UNBOUND in the
# editing/hedit/lmode branches (the editing branch's catch-all routes them
# into the buffer instead - cidrop witnesses the drop). Play-lock: the
# blanket pseudo-range lock covers the op (no exemption - the 'b' uniformity
# precedent). CI1: the interactive start-nudge moves the window (JSON
# fragment witness start=0.75), undo restores byte-exactly. CI2: grammar
# CONVERGENCE - the q-nudge save cmps byte-identically against animblendedit
# setting the SAME pair (interactive == scripted path). CI3: the duration
# nudge (key 100) grows the window (duration=1.25), undo restores. CI4: the
# three-press walk (start 0.5 -> 1.25) + three undos return the save
# byte-identically to the seed. CI5: the refusal battery - noselection
# (empty doc), noblend x2 (blend-free node selected), nowin (cursor outside
# every window), play-lock x2 (mid-play) - every refusal leaves the doc
# untouched (pre == post cmp) and strict mode turns them into a failing exit
# code. CIDROP: the binding-switch drop witness - with a numeric field open
# (editing mode), key 113 types into the buffer instead of nudging (save
# cmps against the no-key control; zero blendshape markers). CI-pixels: TWO
# position-pinned probes, every number MEASURED on the binary first then
# pinned. S-leg (start nudge, window [0.5,1.5] clipped at the 1.0s document
# end): the CUR readout reads V:3 vs V:2.5 (105-byte row diff), the violet
# shade's LEFT edge shifts exactly 68 px right (x[810,945] -> x[878,945],
# the right edge clip-pinned), the full-frame diff (4185 bytes) is confined
# to the CUR-digit band y[380,386] + the shade band y[396,415]. D-leg
# (duration nudge, window [0,0.5]): the CUR readout V:3 vs V:2.66667 (276-
# byte row diff), the shade's RIGHT edge extends exactly 68 px (x[674,809]
# -> x[674,877], pixel count 2692 -> 4052 = +68x20 exact), full-frame diff
# 4356 bytes, same confinement. NEUTRALITY: the control run (seed + select +
# seek, zero nudge keys) saves byte-identically to the seed-only state; the
# new keys are previously-unbound in the default branch (no existing
# scenario injects 113/100 - verified) and unreachable from every pre-CI
# script; HEAD-vs-current binary diffs on the representative CG/CH/CE
# scenarios stay byte-identical (the feature is additive by construction).
# TEETH (mutation targets, verified red-then-reverted): (1) drop the
# SE_APP_ANIM_BLENDSHAPE_NUDGE dispatch arm in se_run_cmd -> ci's nudge
# markers vanish and ci1 diverges from the seed (rc=1 fires); (2) break the
# targeting (target blends[0] unconditionally, no window-containment walk)
# -> ciref's nowin refusal vanishes (the press nudges the wrong blend) -
# both restored green.
# ---------------------------------------------------------------
cat > "$WORK/ci.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
save $WORK/ci_pre.json
select 0
animseek 1.0
key 113
save $WORK/ci1.json
undo
save $WORK/ci_undo.json
EOF
cat > "$WORK/cigram.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
select 0
animseek 1.0
animblendedit Box walk run 0.75 1.0
save $WORK/ci_gram.json
EOF
cat > "$WORK/cidur.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
save $WORK/cidur_pre.json
select 0
animseek 1.0
key 100
save $WORK/cidur.json
undo
save $WORK/cidur_undo.json
EOF
cat > "$WORK/ciwalk.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
save $WORK/ciwalk_pre.json
select 0
animseek 1.0
key 113
key 113
key 113
save $WORK/ciwalk.json
undo
undo
undo
save $WORK/ciwalk_undo.json
EOF
cat > "$WORK/ciref.script" <<EOF
new
key 113
add Box _ 0 0 0
add Box2 _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
save $WORK/ciref_pre.json
key 113
select 1
key 113
select 0
animseek 0.0
key 113
play
key 113
key 100
stop
save $WORK/ciref.json
EOF
cat > "$WORK/cictrl.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
select 0
animseek 1.0
save $WORK/cictrl.json
EOF
cat > "$WORK/cidrop.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
select 0
animseek 1.0
key 112
key 113
save $WORK/cidrop.json
EOF
cat > "$WORK/cidropctrl.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
select 0
animseek 1.0
save $WORK/cidropctrl.json
EOF
mkdir -p "$WORK/runCI" "$WORK/runCIgram" "$WORK/runCIdur" "$WORK/runCIwalk" "$WORK/runCIref" "$WORK/runCIctrl" "$WORK/runCIdrop" "$WORK/runCIdropctrl"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ci.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCI" "$APP" > "$WORK/ci.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cigram.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCIgram" "$APP" > "$WORK/cigram.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cidur.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCIdur" "$APP" > "$WORK/cidur.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ciwalk.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCIwalk" "$APP" > "$WORK/ciwalk.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ciref.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCIref" "$APP" > "$WORK/ciref.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cictrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCIctrl" "$APP" > "$WORK/cictrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cidrop.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCIdrop" "$APP" > "$WORK/cidrop.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cidropctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCIdropctrl" "$APP" > "$WORK/cidropctrl.out" 2>&1
# CI1: the interactive start-nudge moves the window; undo restores byte-exactly.
grep -q '"blends":\[{"node":"Box","clip_a":"walk","clip_b":"run","start":0.5,"duration":1.0}\]' "$WORK/ci_pre.json" || { echo "FAIL: scenario CI pre-nudge blend not persisted at the seed window"; cat "$WORK/ci_pre.json"; exit 1; }
grep -q '"blends":\[{"node":"Box","clip_a":"walk","clip_b":"run","start":0.75,"duration":1.0}\]' "$WORK/ci1.json" || { echo "FAIL: q-nudge commit not persisted at start=0.75 duration=1.0"; cat "$WORK/ci1.json"; exit 1; }
grep -q "^\[se\] anim blendshape node=Box clips=walk/run prop=start from=0.5 to=0.75" "$WORK/ci.out" || { echo "FAIL: scenario CI start-nudge marker missing"; grep "\[se\] anim" "$WORK/ci.out"; exit 1; }
cmp "$WORK/ci_pre.json" "$WORK/ci_undo.json" || { echo "FAIL: scenario CI undo did not restore the pre-nudge document byte-exactly"; exit 1; }
# CI2: grammar CONVERGENCE - the q-nudge save cmps byte-identically against
# animblendedit setting the SAME pair (interactive == scripted path).
cmp "$WORK/ci1.json" "$WORK/ci_gram.json" || { echo "FAIL: interactive q-nudge commit != grammar animblendedit path (byte mismatch)"; exit 1; }
# CI3: the duration nudge grows the window; undo restores.
grep -q '"blends":\[{"node":"Box","clip_a":"walk","clip_b":"run","start":0.5,"duration":1.25}\]' "$WORK/cidur.json" || { echo "FAIL: d-nudge commit not persisted at start=0.5 duration=1.25"; cat "$WORK/cidur.json"; exit 1; }
grep -q "^\[se\] anim blendshape node=Box clips=walk/run prop=duration from=1 to=1.25" "$WORK/cidur.out" || { echo "FAIL: scenario CI duration-nudge marker missing"; exit 1; }
cmp "$WORK/cidur_pre.json" "$WORK/cidur_undo.json" || { echo "FAIL: scenario CI duration undo did not restore byte-exactly"; exit 1; }
# CI4: the three-press walk (0.5 -> 1.25) + three undos return to the seed.
grep -q '"blends":\[{"node":"Box","clip_a":"walk","clip_b":"run","start":1.25,"duration":1.0}\]' "$WORK/ciwalk.json" || { echo "FAIL: three-press walk not persisted at start=1.25"; cat "$WORK/ciwalk.json"; exit 1; }
[ "$(grep -c '^\[se\] anim blendshape node=Box clips=walk/run prop=start from=' "$WORK/ciwalk.out")" = "3" ] || { echo "FAIL: scenario CI walk expected 3 start-nudge markers"; exit 1; }
cmp "$WORK/ciwalk_pre.json" "$WORK/ciwalk_undo.json" || { echo "FAIL: three undos did not restore the pre-walk document byte-exactly"; exit 1; }
# CI5: the refusal battery - forms witnessed, doc untouched, strict exit.
grep -q "^\[se\] refused op=animblendshape reason=noselection" "$WORK/ciref.out" || { echo "FAIL: scenario CI noselection refusal missing"; exit 1; }
[ "$(grep -c '^\[se\] refused op=animblendshape node=Box2 reason=noblend' "$WORK/ciref.out")" = "2" ] || { echo "FAIL: scenario CI expected 2 noblend refusals, got $(grep -c '^\[se\] refused op=animblendshape node=Box2 reason=noblend' "$WORK/ciref.out")"; exit 1; }
grep -q "^\[se\] refused op=animblendshape node=Box t=0 reason=nowin" "$WORK/ciref.out" || { echo "FAIL: scenario CI nowin refusal missing"; exit 1; }
[ "$(grep -c '^\[se\] refused op=animblendshape reason=playing' "$WORK/ciref.out")" = "2" ] || { echo "FAIL: scenario CI expected 2 play-lock refusals (q + d), got $(grep -c '^\[se\] refused op=animblendshape reason=playing' "$WORK/ciref.out")"; exit 1; }
cmp "$WORK/ciref_pre.json" "$WORK/ciref.json" || { echo "FAIL: scenario CI refusals left a trace in the saved document"; exit 1; }
set +e
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ciref.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCIref" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/cirefstrict.out" 2>&1
CISTRICT_RC=$?
set -e
[ "$CISTRICT_RC" != "0" ] || { echo "FAIL: scenario CI strict mode did not fail on refusals"; exit 1; }
# CIDROP: the binding-switch drop witness - with a numeric field open
# (editing mode owns every key), key 113 types into the buffer instead of
# nudging: the save cmps against the no-key control and ZERO blendshape
# markers fire (if the nudge fired, the doc would move and the marker would
# print). The hedit/lmode drops are structural (those branches bind neither
# key - no Msg ever queues).
cmp "$WORK/cidrop.json" "$WORK/cidropctrl.json" || { echo "FAIL: CIDROP editing-mode drop diverged (q leaked into the document?)"; exit 1; }
if grep -q "blendshape" "$WORK/cidrop.out"; then echo "FAIL: CIDROP blendshape output fired in editing mode (binding switch broken?)"; exit 1; fi
grep -q "^\[se\] ok line=[0-9]* op=key" "$WORK/cidrop.out" || { echo "FAIL: CIDROP key hook did not report ok"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/ci.out" || { echo "FAIL: scenario CI not green"; tail -5 "$WORK/ci.out"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/cigram.out" || { echo "FAIL: scenario CI-gram leg not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/cidur.out" || { echo "FAIL: scenario CI-dur leg not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/ciwalk.out" || { echo "FAIL: scenario CI-walk leg not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/cidrop.out" || { echo "FAIL: scenario CI-drop leg not green"; exit 1; }
# Neutrality: the control run (zero nudge keys) saves byte-identically to
# the seed-only state (select/seek never touch the blend list).
cmp "$WORK/ci_pre.json" "$WORK/cictrl.json" || { echo "FAIL: CI control run diverged from the seed state (select/seek leaked?)"; exit 1; }
# CI-pixels: the TWO position-pinned probes (S-leg start nudge, D-leg
# duration nudge). Every number MEASURED on the binary first, then pinned.
cat > "$WORK/cistart_a.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
select 0
animseek 1.0
EOF
cat > "$WORK/cistart_b.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
select 0
animseek 1.0
key 113
EOF
cat > "$WORK/cidurpx_a.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0 0.5
select 0
animseek 0.25
EOF
cat > "$WORK/cidurpx_b.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0 0.5
select 0
animseek 0.25
key 100
EOF
mkdir -p "$WORK/runCIsa" "$WORK/runCisb" "$WORK/runCIDa" "$WORK/runCIdb"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cistart_a.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCIsa" "$APP" > "$WORK/cista.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cistart_b.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCisb" "$APP" > "$WORK/cisb.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cidurpx_a.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCIDa" "$APP" > "$WORK/cida.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cidurpx_b.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCIdb" "$APP" > "$WORK/cidb.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/cista.out" || { echo "FAIL: scenario CI-pixels S-seed leg not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/cisb.out" || { echo "FAIL: scenario CI-pixels S-nudged leg not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/cida.out" || { echo "FAIL: scenario CI-pixels D-seed leg not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/cidb.out" || { echo "FAIL: scenario CI-pixels D-nudged leg not green"; exit 1; }
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def load(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    rowlen = (w * 3 + 3) // 4 * 4
    return data, off, w, h, rowlen
def rows(data, off, w, h, rowlen, y0, y1, x0, x1):
    out = bytearray()
    for y in range(y0, y1):
        base = off + (h - 1 - y) * rowlen
        out += data[base + x0*3 : base + x1*3]
    return bytes(out)
V = (200, 70, 120)  # BLEND violet (120,70,200) RGB in BMP BGR order
def shade_xrange(data, off, w, h, rowlen):
    xs = []
    for y in range(396, 416):
        base = off + (h - 1 - y) * rowlen
        for x in range(w):
            p = base + x * 3
            if (data[p], data[p+1], data[p+2]) == V:
                xs.append(x)
    return (min(xs), max(xs), len(xs)) if xs else None
# --- S-leg: start nudge, window [0.5,1.5] clipped at the 1.0s document end.
fa, off, w, h, rowlen = load(work + "/runCIsa/scene_editor.bmp")
fb = open(work + "/runCisb/scene_editor.bmp", 'rb').read()
cur_a = rows(fa, off, w, h, rowlen, 378, 390, 640, 956)
cur_b = rows(fb, off, w, h, rowlen, 378, 390, 640, 956)
assert cur_a != cur_b, "S-leg CUR readout identical across nudge states (override inert?)"
row_diff = sum(1 for i in range(len(cur_a)) if cur_a[i] != cur_b[i])
full_diff = sum(1 for i in range(min(len(fa), len(fb))) if fa[i] != fb[i])
print("CI-S CUR row diff=%d full-frame diff=%d" % (row_diff, full_diff))
assert row_diff == 105, "S-leg CUR row diff wrong (expected the measured 105, got %d)" % row_diff
assert full_diff == 4185, "S-leg full-frame diff wrong (expected the measured 4185, got %d)" % full_diff
for y in range(h):
    ba = off + (h - 1 - y) * rowlen
    d = sum(1 for i in range(w * 3) if fa[ba + i] != fb[ba + i])
    if d and not ((380 <= y <= 386) or (396 <= y <= 415)):
        assert False, "S-leg diff escaped the expected bands at row %d (%d bytes)" % (y, d)
sl = shade_xrange(fa, off, w, h, rowlen)
sm = shade_xrange(fb, off, w, h, rowlen)
assert sl is not None and sm is not None, "S-leg violet shade missing in a state"
print("CI-S shade a=%s b=%s" % (str(sl), str(sm)))
assert sl == (810, 945, 2712), "S-leg seed shade extent wrong (expected (810, 945, 2712), got %s)" % (sl,)
assert sm == (878, 945, 1352), "S-leg nudged shade extent wrong (expected (878, 945, 1352), got %s)" % (sm,)
assert sm[0] - sl[0] == 68 and sm[1] == sl[1], "S-leg shade shift wrong (expected left edge +68 px, right edge clip-pinned)"
# --- D-leg: duration nudge, window [0,0.5] fully inside the document.
fa, off, w, h, rowlen = load(work + "/runCIDa/scene_editor.bmp")
fb = open(work + "/runCIdb/scene_editor.bmp", 'rb').read()
cur_a = rows(fa, off, w, h, rowlen, 378, 390, 640, 956)
cur_b = rows(fb, off, w, h, rowlen, 378, 390, 640, 956)
assert cur_a != cur_b, "D-leg CUR readout identical across nudge states (override inert?)"
row_diff = sum(1 for i in range(len(cur_a)) if cur_a[i] != cur_b[i])
full_diff = sum(1 for i in range(min(len(fa), len(fb))) if fa[i] != fb[i])
print("CI-D CUR row diff=%d full-frame diff=%d" % (row_diff, full_diff))
assert row_diff == 276, "D-leg CUR row diff wrong (expected the measured 276, got %d)" % row_diff
assert full_diff == 4356, "D-leg full-frame diff wrong (expected the measured 4356, got %d)" % full_diff
for y in range(h):
    ba = off + (h - 1 - y) * rowlen
    d = sum(1 for i in range(w * 3) if fa[ba + i] != fb[ba + i])
    if d and not ((380 <= y <= 386) or (396 <= y <= 415)):
        assert False, "D-leg diff escaped the expected bands at row %d (%d bytes)" % (y, d)
sl = shade_xrange(fa, off, w, h, rowlen)
sm = shade_xrange(fb, off, w, h, rowlen)
assert sl is not None and sm is not None, "D-leg violet shade missing in a state"
print("CI-D shade a=%s b=%s" % (str(sl), str(sm)))
assert sl == (674, 809, 2692), "D-leg seed shade extent wrong (expected (674, 809, 2692), got %s)" % (sl,)
assert sm == (674, 877, 4052), "D-leg nudged shade extent wrong (expected (674, 877, 4052), got %s)" % (sm,)
assert sl[0] == sm[0] and sm[1] - sl[1] == 68, "D-leg shade grow wrong (expected right edge +68 px, left edge pinned)"
assert sm[2] - sl[2] == 68 * 20, "D-leg shade pixel delta wrong (expected +68x20, got %d)" % (sm[2] - sl[2])
PYEOF
CIP_RC=$?
set -e
[ "$CIP_RC" = "0" ] || { echo "FAIL: scenario CI-pixels probe"; exit 1; }
# Determinism: the CI1 + pixel-leg reruns byte-identical (JSON + BMP).
cp "$WORK/ci1.json" "$WORK/ci1_run1.json"
mkdir -p "$WORK/runCIb" "$WORK/runCisb2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ci.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCIb" "$APP" > "$WORK/cib.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cistart_b.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCisb2" "$APP" > "$WORK/cisb2.out" 2>&1
cmp "$WORK/ci1_run1.json" "$WORK/ci1.json" || { echo "FAIL: scenario CI saved JSON not deterministic across runs"; exit 1; }
cmp "$WORK/runCI/scene_editor.bmp" "$WORK/runCIb/scene_editor.bmp" || { echo "FAIL: scenario CI BMP not deterministic across runs"; exit 1; }
cmp "$WORK/runCisb/scene_editor.bmp" "$WORK/runCisb2/scene_editor.bmp" || { echo "FAIL: scenario CI-pixels BMP not deterministic across runs"; exit 1; }
echo "scenario CI green (blend-window SHAPE keyboard twin: q/d nudge the cursor-contained blend's start/duration by 0.25 riding se_blend_edit - interactive commit + undo byte-exact, grammar convergence byte-identical, three-press walk + triple undo, refusal battery (noselection/noblend x2/nowin/play-lock x2) doc-untouched + strict exit, editing-mode binding-switch drop witness, S-leg pixel probe (105-byte CUR diff, shade left edge +68 px clip-pinned right, 4185-byte confined diff), D-leg pixel probe (276-byte CUR diff, shade right edge +68 px, 4356-byte confined diff), neutrality control, determinism (JSON + BMP))"

# ---------------------------------------------------------------
# Scenario CJ (Arc D deepening part 45): BLEND-WINDOW SHAPE KEYBOARD TWIN,
# NEGATIVE DIRECTION - the editshapekbd gap-list item #3 post-R164 ("Negative-
# direction keyboard nudge - the twin is positive-only by design ... A
# bidirectional pair is the natural follow-up if demanded") landing as the
# completion of the bidirectional keyboard pair. CI landed the POSITIVE twins
# ('q' start+, 'd' duration+); CJ lands the NEGATIVE twins: TWO new keys -
# 'w' (119) walks the targeted blend window's START EARLIER by
# SE_BLEND_SHAPE_STEP (0.25s, dyadic-exact; the negative twin of 'q', ADJACENT
# to it on the top row - the established adjacent-pair convention ,/. and
# [/]), 'x' (120) SHRINKS its DURATION (the negative twin of 'd', diagonally
# below it - the closest free neighbour). ONE opcode reused (139) with the
# payload space extended 0=start+/1=duration+/2=start-/3=duration- (the
# AnimHandleNudge direction-payload shape - NO new opcode, NO core diff: the
# commit rides the EXISTING se_blend_edit applier with the FULL pair, exactly
# like the positive twins). TARGETING identical by construction (the FIRST
# document-order blend whose CLOSED window contains the scrub cursor - the 'b'
# rule). BOUNDARIES fail closed THROUGH THE APPLIER's gates - the single
# source of truth, no app-layer pre-validation duplicate: start- below 0
# refuses (start >= 0 gate), duration- refuses AT 0 (duration > 0 gate) -
# reason=refused, doc untouched, the grammar path's refusal for the same
# values. UNDO is direction-blind (the SNAP history stores the whole prior
# doc). MARKER FORMAT UNCHANGED (the dyadic-exact step makes the direction
# recoverable from the pinned from/to pair - to = from -/+ 0.25 - so NO
# direction token rides the marker and the positive twin's marker bytes stay
# byte-identical; witnesses pin full exact strings, AH-safe). CJ1: the
# interactive start-nudge moves the window earlier (JSON fragment witness
# start=0.25), undo restores byte-exactly. CJ2: grammar CONVERGENCE - the
# w-nudge save cmps byte-identically against animblendedit setting the SAME
# pair. CJ3: the duration nudge shrinks the window (duration=0.75), undo
# restores. CJ4: the three-press negative walk (0.5 -> 0.25 -> 0 -> REFUSED -
# the walk lands EXACTLY on the start=0 boundary and the third press fails
# closed through the applier gate) + two undos return the save byte-identically
# to the seed. CJ5: the boundary battery - start=0 + w refuses, duration=0.25
# + x refuses (each sub-leg proves doc-untouched by its own pre/post cmp),
# strict mode turns them into a failing exit code. CJ6: the just-above-
# boundary success (duration 0.5 -> 0.25 accepted - the gate is strictly > 0,
# not >= 0). CJ7: mixed-direction composition (q then w nets to zero through
# the same applier; undo x2 restores). CJ8: the refusal battery - noselection
# (empty doc), noblend x2 (blend-free node selected), nowin (cursor outside
# every window), play-lock x2 (mid-play) - every refusal leaves the doc
# untouched (pre == post cmp) and strict mode turns them into a failing exit
# code. CJ-DROP: the binding-switch drop witness - with a numeric field open
# (editing mode), keys 119/120 type into the buffer instead of nudging (save
# cmps against the no-key control; zero blendshape markers). CJ-pixels: TWO
# position-pinned probes, every number MEASURED on the binary first then
# pinned. S-leg (start- nudge, window [0.5,1.5] clipped at the 1.0s document
# end): the CUR readout row diff 63 bytes, the violet shade's LEFT edge shifts
# exactly 68 px LEFT (x[810,945] -> x[742,945], the right edge clip-pinned -
# the mirror of CI's S-leg), pixel delta +1360 = 68x20 exact, the full-frame
# diff (4143 bytes) confined to the CUR-digit band y[380,386] + the shade
# band y[396,415]. D-leg (duration- nudge, window [0,0.5]): the CUR readout
# row diff 153 bytes, the shade's RIGHT edge retracts exactly 68 px
# (x[674,809] -> x[674,741], left edge pinned), pixel delta 1340 = 67 full
# columns + 1 playhead-overwritten column (the cursor at t=0.25 paints a 1px
# white line at x=742 replacing the seed's shade pixels there - measured,
# mechanism documented), full-frame diff 4173 bytes, same confinement. Both
# SEED extents match CI's R164 pins byte-exactly (cross-verified). NEUTRALITY:
# the control run (seed + select + seek, zero new keys) saves byte-identically
# to the seed-only state; the new keys are previously-unbound in the default
# branch (no existing scenario injects 119/120 - verified) and unreachable
# from every pre-CJ script; HEAD-vs-current binary diffs on the full suite
# stay byte-identical (the feature is additive by construction; the drag,
# grammar and positive-nudge paths are preserved - CI re-runs green unchanged).
# TEETH (mutation targets, verified red-then-reverted): (1) drop the
# AnimBlendNudgeStartNeg dispatch arm -> cj's w-nudge markers vanish and cj1
# diverges from the seed (rc=1 fires); (2) flip the sign in the pay==2 branch
# (n_start = b_os + STEP) -> cj4's walk never reaches the boundary refusal
# (the third press succeeds instead) - both restored green.
# ---------------------------------------------------------------
cat > "$WORK/cj.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
save $WORK/cj_pre.json
select 0
animseek 1.0
key 119
save $WORK/cj1.json
undo
save $WORK/cj_undo.json
EOF
cat > "$WORK/cjgram.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
select 0
animseek 1.0
animblendedit Box walk run 0.25 1.0
save $WORK/cj_gram.json
EOF
cat > "$WORK/cjdur.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
save $WORK/cjdur_pre.json
select 0
animseek 1.0
key 120
save $WORK/cjdur.json
undo
save $WORK/cjdur_undo.json
EOF
cat > "$WORK/cjwalk.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
save $WORK/cjwalk_pre.json
select 0
animseek 1.0
key 119
key 119
key 119
save $WORK/cjwalk.json
undo
undo
save $WORK/cjwalk_undo.json
EOF
cat > "$WORK/cjbnd.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.0 1.0
save $WORK/cjbnd_a_pre.json
select 0
animseek 0.5
key 119
save $WORK/cjbnd_a_post.json
animblendedit Box walk run 0.5 0.25
save $WORK/cjbnd_b_pre.json
animseek 0.6
key 120
save $WORK/cjbnd_b_post.json
EOF
cat > "$WORK/cjjust.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 0.5
select 0
animseek 0.6
key 120
save $WORK/cjjust.json
EOF
cat > "$WORK/cjmik.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
save $WORK/cjmik_pre.json
select 0
animseek 1.0
key 113
key 119
save $WORK/cjmik.json
undo
undo
save $WORK/cjmik_undo.json
EOF
cat > "$WORK/cjref.script" <<EOF
new
key 119
add Box _ 0 0 0
add Box2 _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
save $WORK/cjref_pre.json
key 119
select 1
key 120
select 0
animseek 0.0
key 119
play
key 119
key 120
stop
save $WORK/cjref.json
EOF
cat > "$WORK/cjctrl.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
select 0
animseek 1.0
save $WORK/cjctrl.json
EOF
cat > "$WORK/cjdrop.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
select 0
animseek 1.0
key 112
key 119
key 120
save $WORK/cjdrop.json
EOF
cat > "$WORK/cjdropctrl.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
select 0
animseek 1.0
save $WORK/cjdropctrl.json
EOF
mkdir -p "$WORK/runCJ" "$WORK/runCJgram" "$WORK/runCJdur" "$WORK/runCJwalk" "$WORK/runCJbnd" "$WORK/runCJjust" "$WORK/runCJmik" "$WORK/runCJref" "$WORK/runCJctrl" "$WORK/runCJdrop" "$WORK/runCJdropctrl"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cj.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCJ" "$APP" > "$WORK/cj.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cjgram.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCJgram" "$APP" > "$WORK/cjgram.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cjdur.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCJdur" "$APP" > "$WORK/cjdur.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cjwalk.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCJwalk" "$APP" > "$WORK/cjwalk.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cjbnd.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCJbnd" "$APP" > "$WORK/cjbnd.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cjjust.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCJjust" "$APP" > "$WORK/cjjust.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cjmik.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCJmik" "$APP" > "$WORK/cjmik.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cjref.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCJref" "$APP" > "$WORK/cjref.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cjctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCJctrl" "$APP" > "$WORK/cjctrl.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cjdrop.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCJdrop" "$APP" > "$WORK/cjdrop.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cjdropctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCJdropctrl" "$APP" > "$WORK/cjdropctrl.out" 2>&1
# CJ1: the interactive start-nudge moves the window EARLIER; undo restores byte-exactly.
grep -q '"blends":\[{"node":"Box","clip_a":"walk","clip_b":"run","start":0.5,"duration":1.0}\]' "$WORK/cj_pre.json" || { echo "FAIL: scenario CJ pre-nudge blend not persisted at the seed window"; cat "$WORK/cj_pre.json"; exit 1; }
grep -q '"blends":\[{"node":"Box","clip_a":"walk","clip_b":"run","start":0.25,"duration":1.0}\]' "$WORK/cj1.json" || { echo "FAIL: w-nudge commit not persisted at start=0.25 duration=1.0"; cat "$WORK/cj1.json"; exit 1; }
grep -q "^\[se\] anim blendshape node=Box clips=walk/run prop=start from=0.5 to=0.25" "$WORK/cj.out" || { echo "FAIL: scenario CJ start-nudge marker missing"; grep "\[se\] anim" "$WORK/cj.out"; exit 1; }
cmp "$WORK/cj_pre.json" "$WORK/cj_undo.json" || { echo "FAIL: scenario CJ undo did not restore the pre-nudge document byte-exactly"; exit 1; }
# CJ2: grammar CONVERGENCE - the w-nudge save cmps byte-identically against
# animblendedit setting the SAME pair (interactive == scripted path).
cmp "$WORK/cj1.json" "$WORK/cj_gram.json" || { echo "FAIL: interactive w-nudge commit != grammar animblendedit path (byte mismatch)"; exit 1; }
# CJ3: the duration nudge shrinks the window; undo restores.
grep -q '"blends":\[{"node":"Box","clip_a":"walk","clip_b":"run","start":0.5,"duration":0.75}\]' "$WORK/cjdur.json" || { echo "FAIL: x-nudge commit not persisted at start=0.5 duration=0.75"; cat "$WORK/cjdur.json"; exit 1; }
grep -q "^\[se\] anim blendshape node=Box clips=walk/run prop=duration from=1 to=0.75" "$WORK/cjdur.out" || { echo "FAIL: scenario CJ duration-nudge marker missing"; exit 1; }
cmp "$WORK/cjdur_pre.json" "$WORK/cjdur_undo.json" || { echo "FAIL: scenario CJ duration undo did not restore byte-exactly"; exit 1; }
# CJ4: the three-press negative walk lands EXACTLY on the start=0 boundary:
# 0.5 -> 0.25 -> 0 (accepted - start=0 is legal) -> REFUSED (the third press
# would write -0.25, the applier's start >= 0 gate fails it closed).
grep -q '"blends":\[{"node":"Box","clip_a":"walk","clip_b":"run","start":0.0,"duration":1.0}\]' "$WORK/cjwalk.json" || { echo "FAIL: negative walk not persisted at the start=0 boundary"; cat "$WORK/cjwalk.json"; exit 1; }
[ "$(grep -c '^\[se\] anim blendshape node=Box clips=walk/run prop=start from=' "$WORK/cjwalk.out")" = "2" ] || { echo "FAIL: scenario CJ walk expected 2 start-nudge markers (the third press refuses)"; exit 1; }
grep -q "^\[se\] anim blendshape node=Box clips=walk/run prop=start from=0.25 to=0" "$WORK/cjwalk.out" || { echo "FAIL: scenario CJ walk boundary-landing marker missing"; exit 1; }
[ "$(grep -c '^\[se\] refused op=animblendshape node=Box clips=walk/run reason=refused' "$WORK/cjwalk.out")" = "1" ] || { echo "FAIL: scenario CJ walk expected exactly 1 boundary refusal"; exit 1; }
cmp "$WORK/cjwalk_pre.json" "$WORK/cjwalk_undo.json" || { echo "FAIL: two undos did not restore the pre-walk document byte-exactly"; exit 1; }
# CJ5: the boundary battery - each sub-leg proves doc-untouched by its own cmp.
cmp "$WORK/cjbnd_a_pre.json" "$WORK/cjbnd_a_post.json" || { echo "FAIL: CJ boundary start=0 refusal left a trace"; exit 1; }
cmp "$WORK/cjbnd_b_pre.json" "$WORK/cjbnd_b_post.json" || { echo "FAIL: CJ boundary duration->0 refusal left a trace"; exit 1; }
[ "$(grep -c '^\[se\] refused op=animblendshape node=Box clips=walk/run reason=refused' "$WORK/cjbnd.out")" = "2" ] || { echo "FAIL: scenario CJ boundary battery expected 2 refusals"; exit 1; }
set +e
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cjbnd.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCJbnd" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/cjbndstrict.out" 2>&1
CJBND_RC=$?
set -e
[ "$CJBND_RC" != "0" ] || { echo "FAIL: scenario CJ strict mode did not fail on boundary refusals"; exit 1; }
# CJ6: the just-above-boundary success - duration 0.5 -> 0.25 ACCEPTED (the
# applier's gate is strictly > 0, not >= 0; the refusal battery above pins the
# other side).
grep -q '"blends":\[{"node":"Box","clip_a":"walk","clip_b":"run","start":0.5,"duration":0.25}\]' "$WORK/cjjust.json" || { echo "FAIL: CJ just-above-boundary duration nudge not persisted at 0.25"; cat "$WORK/cjjust.json"; exit 1; }
grep -q "^\[se\] anim blendshape node=Box clips=walk/run prop=duration from=0.5 to=0.25" "$WORK/cjjust.out" || { echo "FAIL: scenario CJ just-marker missing"; exit 1; }
# CJ7: mixed-direction composition - q then w nets to zero through the same
# applier (the save matches the seed window fragment); undo x2 restores.
grep -q '"blends":\[{"node":"Box","clip_a":"walk","clip_b":"run","start":0.5,"duration":1.0}\]' "$WORK/cjmik.json" || { echo "FAIL: CJ mixed-direction net not at the seed window"; cat "$WORK/cjmik.json"; exit 1; }
grep -q "^\[se\] anim blendshape node=Box clips=walk/run prop=start from=0.5 to=0.75" "$WORK/cjmik.out" || { echo "FAIL: CJ mix positive marker missing"; exit 1; }
grep -q "^\[se\] anim blendshape node=Box clips=walk/run prop=start from=0.75 to=0.5" "$WORK/cjmik.out" || { echo "FAIL: CJ mix negative marker missing"; exit 1; }
cmp "$WORK/cjmik_pre.json" "$WORK/cjmik_undo.json" || { echo "FAIL: CJ mix undos did not restore byte-exactly"; exit 1; }
# CJ8: the refusal battery - forms witnessed, doc untouched, strict exit.
grep -q "^\[se\] refused op=animblendshape reason=noselection" "$WORK/cjref.out" || { echo "FAIL: scenario CJ noselection refusal missing"; exit 1; }
[ "$(grep -c '^\[se\] refused op=animblendshape node=Box2 reason=noblend' "$WORK/cjref.out")" = "2" ] || { echo "FAIL: scenario CJ expected 2 noblend refusals, got $(grep -c '^\[se\] refused op=animblendshape node=Box2 reason=noblend' "$WORK/cjref.out")"; exit 1; }
grep -q "^\[se\] refused op=animblendshape node=Box t=0 reason=nowin" "$WORK/cjref.out" || { echo "FAIL: scenario CJ nowin refusal missing"; exit 1; }
[ "$(grep -c '^\[se\] refused op=animblendshape reason=playing' "$WORK/cjref.out")" = "2" ] || { echo "FAIL: scenario CJ expected 2 play-lock refusals (w + x), got $(grep -c '^\[se\] refused op=animblendshape reason=playing' "$WORK/cjref.out")"; exit 1; }
cmp "$WORK/cjref_pre.json" "$WORK/cjref.json" || { echo "FAIL: scenario CJ refusals left a trace in the saved document"; exit 1; }
set +e
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cjref.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCJref" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/cjrefstrict.out" 2>&1
CJREF_RC=$?
set -e
[ "$CJREF_RC" != "0" ] || { echo "FAIL: scenario CJ strict mode did not fail on refusals"; exit 1; }
# CJ-DROP: the binding-switch drop witness - with a numeric field open
# (editing mode owns every key), keys 119/120 type into the buffer instead of
# nudging: the save cmps against the no-key control and ZERO blendshape
# markers fire. The hedit/lmode drops are structural (those branches bind
# neither key - no Msg ever queues).
cmp "$WORK/cjdrop.json" "$WORK/cjdropctrl.json" || { echo "FAIL: CJ-DROP editing-mode drop diverged (w/x leaked into the document?)"; exit 1; }
if grep -q "blendshape" "$WORK/cjdrop.out"; then echo "FAIL: CJ-DROP blendshape output fired in editing mode (binding switch broken?)"; exit 1; fi
grep -q "^\[se\] ok line=[0-9]* op=key" "$WORK/cjdrop.out" || { echo "FAIL: CJ-DROP key hook did not report ok"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/cj.out" || { echo "FAIL: scenario CJ not green"; tail -5 "$WORK/cj.out"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/cjgram.out" || { echo "FAIL: scenario CJ-gram leg not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/cjdur.out" || { echo "FAIL: scenario CJ-dur leg not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/cjjust.out" || { echo "FAIL: scenario CJ-just leg not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/cjmik.out" || { echo "FAIL: scenario CJ-mix leg not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/cjdrop.out" || { echo "FAIL: scenario CJ-drop leg not green"; exit 1; }
# Neutrality: the control run (zero nudge keys) saves byte-identically to
# the seed-only state (select/seek never touch the blend list).
cmp "$WORK/cj_pre.json" "$WORK/cjctrl.json" || { echo "FAIL: CJ control run diverged from the seed state (select/seek leaked?)"; exit 1; }
# CJ-pixels: the TWO position-pinned probes (S-leg start- nudge, D-leg
# duration- nudge). Every number MEASURED on the binary first, then pinned.
cat > "$WORK/cjsa.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
select 0
animseek 1.0
EOF
cat > "$WORK/cjsb.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0.5 1.0
select 0
animseek 1.0
key 119
EOF
cat > "$WORK/cjda.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0 0.5
select 0
animseek 0.25
EOF
cat > "$WORK/cjdb.script" <<EOF
new
add Box _ 0 0 0
animadd Box walk 1 0
animkey Box walk px 0 0
animkey Box walk px 1 2
animadd Box run 1 0
animkey Box run px 0 0
animkey Box run px 1 4
animblend Box walk run 0 0.5
select 0
animseek 0.25
key 120
EOF
mkdir -p "$WORK/runCJsa" "$WORK/runCJsb" "$WORK/runCJda" "$WORK/runCJdb"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cjsa.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCJsa" "$APP" > "$WORK/cjsa.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cjsb.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCJsb" "$APP" > "$WORK/cjsb.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cjda.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCJda" "$APP" > "$WORK/cjda.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cjdb.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCJdb" "$APP" > "$WORK/cjdb.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/cjsa.out" || { echo "FAIL: scenario CJ-pixels S-seed leg not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/cjsb.out" || { echo "FAIL: scenario CJ-pixels S-nudged leg not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/cjda.out" || { echo "FAIL: scenario CJ-pixels D-seed leg not green"; exit 1; }
grep -q "^\[se\] checks green" "$WORK/cjdb.out" || { echo "FAIL: scenario CJ-pixels D-nudged leg not green"; exit 1; }
python3 - "$WORK" <<'PYEOF'
import struct, sys
work = sys.argv[1]
def load(path):
    data = open(path, 'rb').read()
    off = struct.unpack('<I', data[10:14])[0]
    w = struct.unpack('<i', data[18:22])[0]
    h = struct.unpack('<i', data[22:26])[0]
    rowlen = (w * 3 + 3) // 4 * 4
    return data, off, w, h, rowlen
def rows(data, off, w, h, rowlen, y0, y1, x0, x1):
    out = bytearray()
    for y in range(y0, y1):
        base = off + (h - 1 - y) * rowlen
        out += data[base + x0*3 : base + x1*3]
    return bytes(out)
V = (200, 70, 120)  # BLEND violet (120,70,200) RGB in BMP BGR order
def shade_xrange(data, off, w, h, rowlen):
    xs = []
    for y in range(396, 416):
        base = off + (h - 1 - y) * rowlen
        for x in range(w):
            p = base + x * 3
            if (data[p], data[p+1], data[p+2]) == V:
                xs.append(x)
    return (min(xs), max(xs), len(xs)) if xs else None
# --- S-leg: start- nudge, window [0.5,1.5] clipped at the 1.0s document end.
fa, off, w, h, rowlen = load(work + "/runCJsa/scene_editor.bmp")
fb = open(work + "/runCJsb/scene_editor.bmp", 'rb').read()
cur_a = rows(fa, off, w, h, rowlen, 378, 390, 640, 956)
cur_b = rows(fb, off, w, h, rowlen, 378, 390, 640, 956)
assert cur_a != cur_b, "S-leg CUR readout identical across nudge states (override inert?)"
row_diff = sum(1 for i in range(len(cur_a)) if cur_a[i] != cur_b[i])
full_diff = sum(1 for i in range(min(len(fa), len(fb))) if fa[i] != fb[i])
print("CJ-S CUR row diff=%d full-frame diff=%d" % (row_diff, full_diff))
assert row_diff == 63, "S-leg CUR row diff wrong (expected the measured 63, got %d)" % row_diff
assert full_diff == 4143, "S-leg full-frame diff wrong (expected the measured 4143, got %d)" % full_diff
for y in range(h):
    ba = off + (h - 1 - y) * rowlen
    d = sum(1 for i in range(w * 3) if fa[ba + i] != fb[ba + i])
    if d and not ((380 <= y <= 386) or (396 <= y <= 415)):
        assert False, "S-leg diff escaped the expected bands at row %d (%d bytes)" % (y, d)
sl = shade_xrange(fa, off, w, h, rowlen)
sm = shade_xrange(fb, off, w, h, rowlen)
assert sl is not None and sm is not None, "S-leg violet shade missing in a state"
print("CJ-S shade a=%s b=%s" % (str(sl), str(sm)))
assert sl == (810, 945, 2712), "S-leg seed shade extent wrong (expected (810, 945, 2712) - CI's pin, got %s)" % (sl,)
assert sm == (742, 945, 4072), "S-leg nudged shade extent wrong (expected (742, 945, 4072), got %s)" % (sm,)
assert sl[1] == sm[1] and sl[0] - sm[0] == 68, "S-leg shade shift wrong (expected left edge -68 px, right edge clip-pinned)"
assert sm[2] - sl[2] == 68 * 20, "S-leg shade pixel delta wrong (expected +68x20, got %d)" % (sm[2] - sl[2])
# --- D-leg: duration- nudge, window [0,0.5] fully inside the document.
fa, off, w, h, rowlen = load(work + "/runCJda/scene_editor.bmp")
fb = open(work + "/runCJdb/scene_editor.bmp", 'rb').read()
cur_a = rows(fa, off, w, h, rowlen, 378, 390, 640, 956)
cur_b = rows(fb, off, w, h, rowlen, 378, 390, 640, 956)
assert cur_a != cur_b, "D-leg CUR readout identical across nudge states (override inert?)"
row_diff = sum(1 for i in range(len(cur_a)) if cur_a[i] != cur_b[i])
full_diff = sum(1 for i in range(min(len(fa), len(fb))) if fa[i] != fb[i])
print("CJ-D CUR row diff=%d full-frame diff=%d" % (row_diff, full_diff))
assert row_diff == 153, "D-leg CUR row diff wrong (expected the measured 153, got %d)" % row_diff
assert full_diff == 4173, "D-leg full-frame diff wrong (expected the measured 4173, got %d)" % full_diff
for y in range(h):
    ba = off + (h - 1 - y) * rowlen
    d = sum(1 for i in range(w * 3) if fa[ba + i] != fb[ba + i])
    if d and not ((380 <= y <= 386) or (396 <= y <= 415)):
        assert False, "D-leg diff escaped the expected bands at row %d (%d bytes)" % (y, d)
sl = shade_xrange(fa, off, w, h, rowlen)
sm = shade_xrange(fb, off, w, h, rowlen)
assert sl is not None and sm is not None, "D-leg violet shade missing in a state"
print("CJ-D shade a=%s b=%s" % (str(sl), str(sm)))
assert sl == (674, 809, 2692), "D-leg seed shade extent wrong (expected (674, 809, 2692) - CI's pin, got %s)" % (sl,)
assert sm == (674, 741, 1352), "D-leg nudged shade extent wrong (expected (674, 741, 1352), got %s)" % (sm,)
assert sl[0] == sm[0] and sl[1] - sm[1] == 68, "D-leg shade retract wrong (expected right edge -68 px, left edge pinned)"
# Pixel delta 1340 = 67 full 20px columns + 1 playhead-overwritten column:
# the cursor at t=0.25 paints a 1px white line at x=742 replacing the seed's
# shade pixels there (measured; the CI growth leg's +1360 added columns clear
# of the playhead, so the asymmetry is the rasterizer's, not a regression).
assert sl[2] - sm[2] == 1340, "D-leg shade pixel delta wrong (expected the measured 1340, got %d)" % (sl[2] - sm[2])
PYEOF
CJP_RC=$?
set -e
[ "$CJP_RC" = "0" ] || { echo "FAIL: scenario CJ-pixels probe"; exit 1; }
# Determinism: the CJ1 + pixel-leg reruns byte-identical (JSON + BMP). Same
# script -> same save path -> the status-bar path label stays identical (the
# cross-path BMP comparison this idiom avoids was a latent artifact in AV/
# AW/AX/AY until part 46 fixed those legs to the same-script rerun form -
# the part-45 report documented it; NOT this scenario's concern).
cp "$WORK/cj1.json" "$WORK/cj1_run1.json"
mkdir -p "$WORK/runCJb" "$WORK/runCJsb2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cj.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCJb" "$APP" > "$WORK/cjb.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cjsb.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCJsb2" "$APP" > "$WORK/cjsb2.out" 2>&1
cmp "$WORK/cj1_run1.json" "$WORK/cj1.json" || { echo "FAIL: scenario CJ saved JSON not deterministic across runs"; exit 1; }
cmp "$WORK/runCJ/scene_editor.bmp" "$WORK/runCJb/scene_editor.bmp" || { echo "FAIL: scenario CJ BMP not deterministic across runs"; exit 1; }
cmp "$WORK/runCJsb/scene_editor.bmp" "$WORK/runCJsb2/scene_editor.bmp" || { echo "FAIL: scenario CJ-pixels BMP not deterministic across runs"; exit 1; }
echo "scenario CJ green (blend-window SHAPE keyboard twin NEGATIVE direction: w/x nudge the cursor-contained blend's start/duration by -0.25 riding se_blend_edit - interactive commit + undo byte-exact, grammar convergence byte-identical, three-press walk landing EXACTLY on the start=0 boundary + third press refused + double undo, boundary battery (start=0 refusal + duration->0 refusal each doc-untouched + strict exit), just-above-boundary success (gate strictly > 0), mixed-direction composition nets to zero, refusal battery (noselection/noblend x2/nowin/play-lock x2) doc-untouched + strict exit, editing-mode binding-switch drop witness, S-leg pixel probe (63-byte CUR diff, shade left edge -68 px clip-pinned right, +1360=68x20 delta, 4143-byte confined diff), D-leg pixel probe (153-byte CUR diff, shade right edge -68 px, 1340-byte delta with playhead-column mechanism, 4173-byte confined diff), neutrality control, determinism (JSON + BMP))"

# ---------------------------------------------------------------
# Scenario CK (Arc D deepening part 46): '+'(43) BINDING MODS AUDIT -
# the binding half of the binding/render audit arc (the editor gap-list
# item post-R165). The '+' binding (timeline cursor forward, the part-5
# seek family) was registered with EMPTY Mods only, but pkg/ui's matcher
# requires EXACT mods equality (bound_owned_key_slot / bound_scope_key_slot),
# and the native mac shell delivers shift+= through its typed-text branch as
# EV_TEXT naming the SHIFTED glyph with the shift bit set - decoding to
# Char{43} + Mods{shift:true}. The single empty-mods arm NEVER matched that
# delivery: a headless-only phantom (the `key <scalar>` hook injects mods 0,
# so it matched there while the primary native shape stayed dead; the mac
# numeric-keypad '+' - unshifted - was the only native shape that fired).
# Part 46 registers a SECOND arm with the shift mod (the empty arm stays for
# the unshifted delivery shapes) and extends the key hook with an optional
# trailing mod word (shift/ctrl/alt/cmd - the part-26 button-word precedent)
# so the shifted shape is witnessable headlessly.
# WITNESSES (marker chain - each firing press moves the cursor by exactly one
# SE_ANIM_SEEK_STEP = 0.25, and the from= field chains the presses in order):
#   - `key 43`       -> "anim seek t=0.25 from=0"    (empty-mods arm: the
#                       headless-hook + numeric-keypad delivery shape)
#   - `key 43 shift` -> "anim seek t=0.5 from=0.25"  (the part-46 shift arm:
#                       the native shift+= decode shape - THE FIXED PATH;
#                       without the new arm this press emits NOTHING and the
#                       chain breaks here - the mutate-fire tooth)
#   - `key 43 cmd`   -> NO marker (exact-mods semantics: a registered char
#                       under a DIFFERENT mod must not fire - negative control)
#   - `key 61`       -> "anim seek t=0.75 from=0.5"  ('=' bare: the same
#                       AnimSeekR opcode - the family control)
#   - `key 104 shift`-> NO "anim hedit" marker (negative control: the bare-
#                       letter bindings stay empty-mods-only; a shifted 'h'
#                       must NOT toggle handle mode)
# Exactly THREE anim-seek markers total (the two negative controls emit none).
# DOC NEUTRALITY: the witness run's save equals a no-keys control run's save
# byte-for-byte (seek is app-side view state; the keys never touched the doc).
# DETERMINISM: the same-script rerun BMP is byte-identical (the part-46
# idiom - same save path -> the status-bar label stays identical at any WORK
# length). NATIVE-SHELL EMISSION REMAINS UNVERIFIED (cua sessionLocked, the
# R133-R165 pattern): the witness pins the headless decode of the native
# shape (EV_KEY + shift bit decodes through mac_mods to the SAME Input.Key
# the native EV_TEXT path produces - window/core.blood's event_input); the
# native emission itself stays a documented expectation.
# ---------------------------------------------------------------
python3 - "$WORK" <<'PYEOF'
import json, sys
work = sys.argv[1]
def skey(t, v): return {"t": t, "v": v}
def node(name, parent):
    return {"name": name, "parent": parent, "px": 0.0, "py": 0.0, "pz": 0.0, "qx": 0.0, "qy": 0.0, "qz": 0.0, "qw": 1.0, "has_body": False, "body_half": 0.5, "body_grav": 1.0, "body_trigger": False, "lc_flags": 0, "mesh": -1}
doc = {"version": 3, "nodes": [node("Root", "")], "statics": [], "boxes": [], "name": "", "notes": "", "props": [],
       "anims": [{"node": "Root", "name": "walk", "duration": 2.0, "is_loop": False,
                  "tracks": [{"channel": "px", "keys": [skey(0.0, 0.0), skey(2.0, 4.0)], "qkeys": []}]}]}
with open(work + "/seed_ck.json", "w") as f:
    json.dump(doc, f, separators=(",", ":"))
print("seed_ck.json written (Root + walk clip duration 2.0)")
PYEOF
cat > "$WORK/ck.script" <<'EOF'
select 0
key 43
key 43 shift
key 43 cmd
key 61
key 104 shift
save CK_SAVE
EOF
cat > "$WORK/ck_ctrl.script" <<'EOF'
select 0
save CK_CTRL
EOF
sed -i '' "s|CK_SAVE|$WORK/runCk/CK_SAVE|" "$WORK/ck.script" 2>/dev/null || sed -i "s|CK_SAVE|$WORK/runCk/CK_SAVE|" "$WORK/ck.script"
sed -i '' "s|CK_CTRL|$WORK/runCkctrl/CK_CTRL|" "$WORK/ck_ctrl.script" 2>/dev/null || sed -i "s|CK_CTRL|$WORK/runCkctrl/CK_CTRL|" "$WORK/ck_ctrl.script"
mkdir -p "$WORK/runCk" "$WORK/runCkctrl" "$WORK/runCk2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ck.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCk" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ck.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/ck.out" 2>&1
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ck_ctrl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCkctrl" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ck.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/ckctrl.out" 2>&1
for f in ck ckctrl; do
    grep -q "^\[se] checks green" "$WORK/$f.out" || { echo "FAIL: scenario CK $f not green"; tail -5 "$WORK/$f.out"; exit 1; }
done
# Marker chain: exactly three anim-seek markers (the cmd / shifted-h negative
# controls emit NONE), chained by from= (each firing press adds one
# SE_ANIM_SEEK_STEP = 0.25).
[ "$(grep -c '^\[se\] anim seek' "$WORK/ck.out")" = "3" ] || { echo "FAIL: scenario CK expected exactly 3 anim-seek markers (a negative control leaked?)"; grep '^\[se\]' "$WORK/ck.out"; exit 1; }
grep -q "^\[se\] anim seek t=0.25 from=0$" "$WORK/ck.out" || { echo "FAIL: CK bare '+' press did not fire (empty-mods arm broken?)"; exit 1; }
grep -q "^\[se\] anim seek t=0.5 from=0.25$" "$WORK/ck.out" || { echo "FAIL: CK shifted '+' press did not fire (part-46 shift arm missing - the native shift+= shape is dead?)"; exit 1; }
grep -q "^\[se\] anim seek t=0.75 from=0.5$" "$WORK/ck.out" || { echo "FAIL: CK '=' press did not fire (AnimSeekR family regressed?)"; exit 1; }
grep -q "^\[se\] anim hedit" "$WORK/ck.out" && { echo "FAIL: CK shifted 'h' toggled handle mode (exact-mods matcher leak?)"; exit 1; }
# DOC NEUTRALITY: the witness run's save equals the no-keys control's save
# byte-for-byte (the seek ops are app-side view state).
cmp "$WORK/runCk/CK_SAVE" "$WORK/runCkctrl/CK_CTRL" || { echo "FAIL: scenario CK keys mutated the document"; exit 1; }
# DETERMINISM: the same-script rerun byte-identical (part-46 idiom).
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/ck.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCk2" NIUBEE_SCENE_EDITOR_SCENE="$WORK/seed_ck.json" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/ck2.out" 2>&1
grep -q "^\[se] checks green" "$WORK/ck2.out" || { echo "FAIL: scenario CK rerun not green"; tail -5 "$WORK/ck2.out"; exit 1; }
cmp "$WORK/runCk/scene_editor.bmp" "$WORK/runCk2/scene_editor.bmp" || { echo "FAIL: scenario CK BMP not deterministic across runs"; exit 1; }
echo "scenario CK green ('+'(43) binding mods audit: bare '+' fires the empty-mods arm (t=0.25 from=0 - headless/numeric-keypad shape), shifted '+' fires the part-46 shift arm (t=0.5 from=0.25 - the native shift+= decode shape, THE FIXED PATH), '=' family control (t=0.75 from=0.5), cmd-mod negative control silent (exact-mods matcher), shifted 'h' does NOT toggle hedit, exactly 3 chained seek markers, doc-neutral vs no-keys control, deterministic)"

# ---------------------------------------------------------------
# Scenario CL (Arc D deepening part 51): CHARSET-COMPLETION GLYPH WITNESS -
# the rendering witness for the residual-punctuation-class closure (the R170
# bracket-witness pattern, generalized). A node renamed to "A+B#C!" carries
# the part-51 glyphs '+', '#' and '!' into the PROPERTIES pane's NAME line
# (se_text -> fb_draw_text -> font.blood's 5x7 charset; the tree label rides
# the SEPARATE 3x5 uitext font and is NOT this witness's target). Geometry
# (measured against the pre-change binary before landing): prop_x=288,
# px=prop_x+6=294, the NAME row paints at y=60, scale 1, INK (225,228,235)
# -> BMP BGR (235,228,225); the 5x7 font advances 6px per char, so
# "NAME: A+B#C!" puts '+' in cell x=336..340 (char 7), 'B' in 342..346
# (char 8 - a legacy-glyph anchor), '#' in 348..352 (char 9), 'C' in
# 354..358 (char 10 - anchor) and '!' in 360..364 (char 11). Expected ink:
# '+' 9 px (0x00/0x04/0x04/0x1F/0x04/0x04/0x00), '#' 20 px (two verticals +
# two bars), '!' 6 px (the ¡ mirror); anchors 'A' 18 / 'B' 20 / 'C' 13 px
# (PRE-EXISTING bitmaps - their exact counts pin the cell geometry itself,
# so a wrong x-derivation fails loudly instead of masking a font gap).
# TEETH: zero '+'s FONT_ROWS rows (or drop '+' from CHARSET) and the '+'
# count falls to 0 - the mutation fires here.
# NEUTRALITY: the part-51 append touches NO existing scenario - no rendered
# string uses the new chars, so every other frame stays byte-identical.
# '(' ')' '=' were deferred HERE and landed in part 52 (the live-copy
# re-baseline; scenario CM below witnesses them); '~' stays OUT (the
# font_tests probe blocks it; see font.blood's header note).
# ---------------------------------------------------------------
cat > "$WORK/cl.script" <<'EOF'
new
add Root _ 0 0 0
add N Root 1 0 0
select 1
rename 1 A+B#C!
save CL_FONT
EOF
sed -i '' "s|CL_FONT|$WORK/runCl/CL_FONT|" "$WORK/cl.script" 2>/dev/null || sed -i "s|CL_FONT|$WORK/runCl/CL_FONT|" "$WORK/cl.script"
# BOTH run dirs pre-created (the CK idiom): the rerun's OUT dir must exist
# or the app's BMP dump fails with IoError under set -e (silent abort).
mkdir -p "$WORK/runCl" "$WORK/runCl2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCl" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/cl.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/cl.out" || { echo "FAIL: scenario CL not green"; tail -5 "$WORK/cl.out"; exit 1; }
OKN=$(grep -c "^\[se\] ok line=" "$WORK/cl.out")
[ "$OKN" = "6" ] || { echo "FAIL: scenario CL expected 6 ok lines, got $OKN"; exit 1; }
test -s "$WORK/runCl/CL_FONT" || { echo "FAIL: scenario CL save missing"; exit 1; }
# Probe failures must surface the friendly message, not an abrupt set -e
# abort (the scenario-J capture pattern).
set +e
python3 - "$WORK" <<'PYEOF'
import sys
work = sys.argv[1]
data = open(work + "/runCl/scene_editor.bmp", "rb").read()
assert data[0:2] == b"BM", "CL: not a BMP"
off = int.from_bytes(data[10:14], "little")
w = int.from_bytes(data[18:22], "little")
h = int.from_bytes(data[22:26], "little")
row = ((w * 3 + 3) // 4) * 4
def px(x, y):
    b = off + (h - 1 - y) * row
    return tuple(data[b + x*3 : b + x*3 + 3])
INK_BGR = (235, 228, 225)  # se_r_props INK RGB (225,228,235), BMP BGR order
def cell_ink(cx0, cy0):
    n = 0
    for yy in range(cy0, cy0 + 7):
        for xx in range(cx0, cx0 + 5):
            if px(xx, yy) == INK_BGR:
                n += 1
    return n
# Legacy anchors FIRST: 'A' (char 6), 'B' (char 8) and 'C' (char 10) carry
# the PRE-EXISTING bitmaps - their exact counts (18/20/13 px; 0x1E pops 4 -
# cols 0..3) pin the cell geometry (px=294, 6px advance, y=60). If these
# miss, the probe's x-derivation is wrong, not the font (a wrong derivation
# must fail loudly, never mask a charset gap).
a = cell_ink(294 + 6*6, 60)
b = cell_ink(294 + 8*6, 60)
c = cell_ink(294 + 10*6, 60)
assert a == 18, "CL: 'A' anchor cell ink=%d != 18 (geometry derivation wrong?)" % a
assert b == 20, "CL: 'B' anchor cell ink=%d != 20 (geometry derivation wrong?)" % b
assert c == 13, "CL: 'C' anchor cell ink=%d != 13 (geometry derivation wrong?)" % c
# The part-51 witnesses: '+' (char 7), '#' (char 9) and '!' (char 11) in
# the NEW charset.
plus = cell_ink(294 + 7*6, 60)
hash = cell_ink(294 + 9*6, 60)
bang = cell_ink(294 + 11*6, 60)
assert plus == 9, ("CL: '+' glyph missing (part-51 charset gap reopened? "
    "'+' cell ink=%d, expected 9)" % plus)
assert hash == 20, ("CL: '#' glyph missing (part-51 charset gap reopened? "
    "'#' cell ink=%d, expected 20)" % hash)
assert bang == 6, ("CL: '!' glyph missing (part-51 charset gap reopened? "
    "'!' cell ink=%d, expected 6)" % bang)
print("cl glyph witness ok ('+' cell 9 px, '#' cell 20 px, '!' cell 6 px; anchors 'A' 18 / 'B' 20 / 'C' 13 - charset completion rendered)")
PYEOF
CLP_RC=$?
set -e
[ "$CLP_RC" = "0" ] || { echo "FAIL: scenario CL pixel probe"; exit 1; }
# DETERMINISM: the same-script rerun byte-identical (the house idiom).
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cl.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCl2" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/cl2.out" 2>&1
cmp "$WORK/runCl/scene_editor.bmp" "$WORK/runCl2/scene_editor.bmp" || { echo "FAIL: scenario CL BMP not deterministic across runs"; exit 1; }
echo "scenario CL green (charset-completion glyph witness: node renamed A+B#C! renders '+' (9 px), '#' (20 px) and '!' (6 px) in the props NAME line via the part-51 appended glyphs, legacy 'A'(18)/'B'(20)/'C'(13) anchors pin the cell geometry, deterministic)"

# ---------------------------------------------------------------
# Scenario CM (Arc D deepening part 52): LIVE-COPY PUNCTUATION RE-BASELINE
# GLYPH WITNESS - the output-changing counterpart of CL. Part 51 appended
# fifteen punctuation glyphs INERTLY (no rendered string used them); '(' ')'
# '=' were deferred there because they are LIVE in rendered copy TODAY -
# landing them repaints formerly-blank cells blank->ink in EXISTING frames
# (the inspector's "(NONE)", the preview footer "PREVIEW (MESH NODES: N)",
# the status bar's "DIAG(S)", the timeline footer's "-= SEEK"). This scenario
# pins the re-baseline at THREE live sites in ONE frame: a node renamed
# "A(B)=C" carries all three glyphs into the PROPERTIES NAME line (the CL
# pattern), the same node owning ZERO properties paints the inspector's
# "(NONE)" line, and an authored clip makes the node clip-bearing so the
# TIMELINE FOOTER paints its "-=" pair (the exact site editcharset2 measured
# when '=' landed: two 0x1F bars at x=796..800, y=566/568).
# Geometry (measured against the pre-change binary before landing): prop_x=
# 288, px=prop_x+6=294, scale 1, 6px advance. NAME line y=60 INK (225,228,
# 235) -> BMP BGR (235,228,225): "NAME: A(B)=C" puts '(' in cell 7
# (x=336..340), 'B' cell 8 (anchor), ')' cell 9 (348..352), '=' cell 10
# (354..358), 'C' cell 11 (anchor). "(NONE)" line y=286 (= py+14, py=272
# the INSPECTOR PROPS header row; DIM (130,136,150) -> BGR (150,136,130)):
# '(' cell 0 (x=294..298), 'N'/'O'/'N'/'E' cells 1..4 (anchors), ')' cell 5
# (324..328). Footer y=564 (= tl_y+tl_h-12, tl_x=640 -> x origin 646; DIM):
# '-' char 24 (x=790..794, anchor) then '=' char 25 (796..800).
# OLD-vs-NEW (the conscious re-pin, per cell - pre-change values measured
# against the HEAD binary): NAME '(' 0->7, ')' 0->7, '=' 0->10; "(NONE)"
# '(' 0->7, ')' 0->7; footer '=' 0->10. Every anchor is UNCHANGED (NAME
# 'A' 18 / 'B' 20 / 'C' 13; "(NONE)" 'N' 17 / 'O' 16 / 'N' 17 / 'E' 18;
# footer '-' 5) - they pin the cell geometry AND prove the legacy glyphs did
# not move. The FULL-FRAME delta is exactly 48 ink px (144 BMP bytes) on
# rows 60..66 / 286..292 / 566+568 - nothing else in the frame changes.
# TEETH: zero any of the three new FONT_ROWS entries (or drop a char from
# CHARSET) and its cell count falls to 0 - the mutation fires here.
# SCOPE NOTE: the status bar's "DIAG(S)" INVALID copy is the one live site
# left un-witnessed - no headless grammar path constructs an invalid doc
# (the rename/remove cascades keep refs valid), so its re-baseline is
# byte-level only; the tree pane rides the SEPARATE 3x5 uitext font (its own
# charset gap - these chars render blank THERE still, documented, untouched).
# ---------------------------------------------------------------
cat > "$WORK/cm.script" <<'EOF'
new
add Root _ 0 0 0
add N Root 1 0 0
select 1
animadd N walk 2 0
animkey N walk px 0 0
animkey N walk px 2 4
rename 1 A(B)=C
save CM_FONT
EOF
sed -i '' "s|CM_FONT|$WORK/runCm/CM_FONT|" "$WORK/cm.script" 2>/dev/null || sed -i "s|CM_FONT|$WORK/runCm/CM_FONT|" "$WORK/cm.script"
# BOTH run dirs pre-created (the CK idiom): the rerun's OUT dir must exist
# or the app's BMP dump fails with IoError under set -e (silent abort).
mkdir -p "$WORK/runCm" "$WORK/runCm2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cm.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCm" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/cm.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/cm.out" || { echo "FAIL: scenario CM not green"; tail -5 "$WORK/cm.out"; exit 1; }
OKN=$(grep -c "^\[se\] ok line=" "$WORK/cm.out")
[ "$OKN" = "9" ] || { echo "FAIL: scenario CM expected 9 ok lines, got $OKN"; exit 1; }
test -s "$WORK/runCm/CM_FONT" || { echo "FAIL: scenario CM save missing"; exit 1; }
# Probe failures must surface the friendly message, not an abrupt set -e
# abort (the scenario-J capture pattern).
set +e
python3 - "$WORK" <<'PYEOF'
import sys
work = sys.argv[1]
data = open(work + "/runCm/scene_editor.bmp", "rb").read()
assert data[0:2] == b"BM", "CM: not a BMP"
off = int.from_bytes(data[10:14], "little")
w = int.from_bytes(data[18:22], "little")
h = int.from_bytes(data[22:26], "little")
row = ((w * 3 + 3) // 4) * 4
def px(x, y):
    b = off + (h - 1 - y) * row
    return tuple(data[b + x*3 : b + x*3 + 3])
INK_BGR = (235, 228, 225)  # se_r_props INK RGB (225,228,235), BMP BGR order
DIM_BGR = (150, 136, 130)  # se_r_timeline/se_r_props DIM RGB (130,136,150), BMP BGR
def cell_ink(cx0, cy0, color):
    n = 0
    for yy in range(cy0, cy0 + 7):
        for xx in range(cx0, cx0 + 5):
            if px(xx, yy) == color:
                n += 1
    return n
# SITE 1 - the PROPERTIES NAME line (the CL pattern): anchors FIRST ('A'
# char 6, 'B' char 8, 'C' char 11 - PRE-EXISTING bitmaps whose exact counts
# pin the cell geometry; a wrong x-derivation fails loudly, never masks a
# charset gap), then the part-52 witnesses '(' char 7, ')' char 9, '=' char
# 10 in "NAME: A(B)=C".
a = cell_ink(294 + 6*6, 60, INK_BGR)
b = cell_ink(294 + 8*6, 60, INK_BGR)
c = cell_ink(294 + 11*6, 60, INK_BGR)
assert a == 18, "CM: 'A' anchor cell ink=%d != 18 (geometry derivation wrong?)" % a
assert b == 20, "CM: 'B' anchor cell ink=%d != 20 (geometry derivation wrong?)" % b
assert c == 13, "CM: 'C' anchor cell ink=%d != 13 (geometry derivation wrong?)" % c
lparen = cell_ink(294 + 7*6, 60, INK_BGR)
rparen = cell_ink(294 + 9*6, 60, INK_BGR)
eq = cell_ink(294 + 10*6, 60, INK_BGR)
assert lparen == 7, ("CM: '(' glyph missing in the NAME line (part-52 re-baseline "
    "reverted? '(' cell ink=%d, expected 7)" % lparen)
assert rparen == 7, ("CM: ')' glyph missing in the NAME line (part-52 re-baseline "
    "reverted? ')' cell ink=%d, expected 7)" % rparen)
assert eq == 10, ("CM: '=' glyph missing in the NAME line (part-52 re-baseline "
    "reverted? '=' cell ink=%d, expected 10)" % eq)
# SITE 2 - the inspector's "(NONE)" line (the selected node owns zero
# properties): anchors 'N'(1) 'O'(2) 'N'(3) 'E'(4) pin the geometry, then
# '(' char 0 and ')' char 5 - the LIVE copy that rendered blank before.
n1 = cell_ink(294 + 1*6, 286, DIM_BGR)
o = cell_ink(294 + 2*6, 286, DIM_BGR)
n2 = cell_ink(294 + 3*6, 286, DIM_BGR)
e = cell_ink(294 + 4*6, 286, DIM_BGR)
assert n1 == 17 and o == 16 and n2 == 17 and e == 18, ("CM: \"(NONE)\" anchors moved "
    "('N'=%d 'O'=%d 'N'=%d 'E'=%d, expected 17/16/17/18 - geometry derivation wrong?)" % (n1, o, n2, e))
nl = cell_ink(294 + 0*6, 286, DIM_BGR)
nr = cell_ink(294 + 5*6, 286, DIM_BGR)
assert nl == 7, ("CM: \"(NONE)\" '(' missing (part-52 re-baseline reverted? "
    "cell ink=%d, expected 7)" % nl)
assert nr == 7, ("CM: \"(NONE)\" ')' missing (part-52 re-baseline reverted? "
    "cell ink=%d, expected 7)" % nr)
# SITE 3 - the TIMELINE FOOTER (the node is clip-bearing): the '-' anchor
# (char 24, the single 0x1F midline bar = 5 px) pins the footer cell
# geometry, then '=' (char 25) - the "-= SEEK" site editcharset2 measured
# (two 0x1F bars at rows y=566/568 = 10 px).
dash = cell_ink(646 + 24*6, 564, DIM_BGR)
feq = cell_ink(646 + 25*6, 564, DIM_BGR)
assert dash == 5, ("CM: footer '-' anchor cell ink=%d != 5 (footer geometry "
    "derivation wrong?)" % dash)
assert feq == 10, ("CM: footer '=' missing in \"-= SEEK\" (part-52 re-baseline "
    "reverted? cell ink=%d, expected 10)" % feq)
print("cm glyph witness ok (NAME '(' 7 / ')' 7 / '=' 10; \"(NONE)\" '(' 7 / ')' 7; footer '=' 10; anchors NAME A/B/C 18/20/13, (NONE) N/O/N/E 17/16/17/18, footer '-' 5 - live-copy re-baseline rendered at all three sites)")
PYEOF
CMP_RC=$?
set -e
[ "$CMP_RC" = "0" ] || { echo "FAIL: scenario CM pixel probe"; exit 1; }
# DETERMINISM: the same-script rerun byte-identical (the house idiom; the
# save path is baked into the script, so the status-bar label stays
# identical at any WORK length - the R166 discipline).
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cm.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCm2" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/cm2.out" 2>&1
cmp "$WORK/runCm/scene_editor.bmp" "$WORK/runCm2/scene_editor.bmp" || { echo "FAIL: scenario CM BMP not deterministic across runs"; exit 1; }
echo "scenario CM green (live-copy punctuation re-baseline witness: node renamed A(B)=C + zero props + one clip renders '(' (7 px) ')' (7 px) '=' (10 px) in the props NAME line, '(' (7 px) ')' (7 px) in the inspector's \"(NONE)\" line and '=' (10 px) in the timeline footer's \"-= SEEK\" - the three part-52 appended glyphs at their LIVE sites, every legacy anchor unchanged, full-frame delta exactly 48 ink px, deterministic)"

# ---------------------------------------------------------------
# Scenario CN (Arc D deepening part 54): TREE-LABEL CHARSET-COMPLETION GLYPH
# WITNESS - the counterpart of CL/CM on the OTHER font. Those scenarios pin
# font.blood's 5x7 charset in the props/inspector/timeline copy; the tree pane
# rides the SEPARATE 3x5 uitext font (se_r_tree_label -> uitext_glyph_cp),
# whose charset lacked ALL ASCII punctuation before this arc - the CL "A+B#C!"
# and CM "A(B)=C" renames painted BLANK tree cells (the editcharset2 '+'
# observation). Part 54 appended twenty-four punctuation glyphs to
# UITEXT_FONT_TABLE (indices 64..87, append-only) and repaired three
# misaligned UITEXT_LATIN1_CODES entries; this scenario witnesses the landing
# IN THE TREE PANE ITSELF: a node renamed "A+B#C!-D.E" carries '+', '#', '!',
# '-' and '.' into the tree row label. Geometry (derived from the shipped
# constants, the BF probe's idiom): tree_x=4 -> x0=tree_x+4=8, INDENT=10,
# depth-1 marker mx=x0+INDENT=18, label tx=mx+8=26; row 1 at ry=TREE_ROWS_Y0
# +1*ROW_H=44+12=56, glyphs at ry+2 -> y=58; the 3x5 cell advances 4px
# (CELL_W+TRACKING), ink (235,235,235) (se_r_tree_label's fb_set_pixel, BGR
# -identical since R=G=B). Expected ink: '+' 7 px ([2,2,7,2,2] full cross),
# '#' 12 px ([5,7,5,7,5] two verticals + two bars), '!' 4 px ([2,2,2,0,2]
# stem + dot), '-' 3 px ([0,0,7,0,0] midline bar), '.' 1 px ([0,0,0,0,2]
# baseline dot); anchors 'A' 10 / 'B' 10 / 'C' 7 / 'D' 10 / 'E' 10 px (the
# PRE-EXISTING 3x5 bitmaps pin the cell geometry - a wrong x-derivation fails
# loudly, never masks a charset gap).
# TEETH: zero any new glyph's rows in ui_text.blood (single-line mutation, the
# R172 discipline) or drop its char from UITEXT_PUNCT_CODES and its cell count
# falls - the mutation fires here.
# NEUTRALITY / OLD-vs-NEW: the append is INERT for every OTHER scenario (no
# rendered tree label uses the new chars - all other node names are
# alphanumeric). The CL and CM frames DO repaint in their tree regions (their
# renamed nodes' punctuation cells blank->ink) but NO probe reads those
# regions (CL probes the props NAME line at x>=294; CM probes props/inspector/
# timeline-footer cells; both determinism checks are same-script reruns, so
# both sides repaint identically) - zero witness values changed, nothing
# re-pinned. The Latin-1 code repair touches codepoints no scenario or test
# string exercises (suite-inert by construction, pinned by the runtime unit
# tests).
# ---------------------------------------------------------------
cat > "$WORK/cn.script" <<'EOF'
new
add Root _ 0 0 0
add N Root 1 0 0
select 1
rename 1 A+B#C!-D.E
save CN_TREE
EOF
sed -i '' "s|CN_TREE|$WORK/runCn/CN_TREE|" "$WORK/cn.script" 2>/dev/null || sed -i "s|CN_TREE|$WORK/runCn/CN_TREE|" "$WORK/cn.script"
# BOTH run dirs pre-created (the CK idiom): the rerun's OUT dir must exist
# or the app's BMP dump fails with IoError under set -e (silent abort).
mkdir -p "$WORK/runCn" "$WORK/runCn2"
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cn.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCn" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/cn.out" 2>&1
grep -q "^\[se\] checks green" "$WORK/cn.out" || { echo "FAIL: scenario CN not green"; tail -5 "$WORK/cn.out"; exit 1; }
OKN=$(grep -c "^\[se\] ok line=" "$WORK/cn.out")
[ "$OKN" = "6" ] || { echo "FAIL: scenario CN expected 6 ok lines, got $OKN"; exit 1; }
test -s "$WORK/runCn/CN_TREE" || { echo "FAIL: scenario CN save missing"; exit 1; }
# Probe failures must surface the friendly message, not an abrupt set -e
# abort (the scenario-J capture pattern).
set +e
python3 - "$WORK" <<'PYEOF'
import sys
work = sys.argv[1]
data = open(work + "/runCn/scene_editor.bmp", "rb").read()
assert data[0:2] == b"BM", "CN: not a BMP"
off = int.from_bytes(data[10:14], "little")
w = int.from_bytes(data[18:22], "little")
h = int.from_bytes(data[22:26], "little")
row = ((w * 3 + 3) // 4) * 4
def px(x, y):
    b = off + (h - 1 - y) * row
    return tuple(data[b + x*3 : b + x*3 + 3])
TREE_INK_BGR = (235, 235, 235)  # se_r_tree_label INK RGB (235,235,235), BGR-identical
def cell_ink(cx0, cy0):
    n = 0
    for yy in range(cy0, cy0 + 5):
        for xx in range(cx0, cx0 + 3):
            if px(xx, yy) == TREE_INK_BGR:
                n += 1
    return n
# Geometry: tree_x=4 -> x0=8, INDENT=10, depth-1 label tx=26; row 1 glyphs
# at y=58 (ry=44+12, +2 offset); 4px cell pitch, 3x5 windows.
Y = 58
TX = 26
# Legacy anchors FIRST: 'A' (cell 0), 'B' (cell 2), 'C' (cell 4), 'D' (cell
# 7), 'E' (cell 9) carry the PRE-EXISTING 3x5 bitmaps - their exact counts
# (10/10/7/10/10 px) pin the cell geometry. If these miss, the probe's
# x-derivation is wrong, not the font (a wrong derivation must fail loudly,
# never mask a charset gap).
a = cell_ink(TX + 0*4, Y)
b = cell_ink(TX + 2*4, Y)
c = cell_ink(TX + 4*4, Y)
d = cell_ink(TX + 7*4, Y)
e = cell_ink(TX + 9*4, Y)
assert a == 10, "CN: 'A' anchor cell ink=%d != 10 (geometry derivation wrong?)" % a
assert b == 10, "CN: 'B' anchor cell ink=%d != 10 (geometry derivation wrong?)" % b
assert c == 7, "CN: 'C' anchor cell ink=%d != 7 (geometry derivation wrong?)" % c
assert d == 10, "CN: 'D' anchor cell ink=%d != 10 (geometry derivation wrong?)" % d
assert e == 10, "CN: 'E' anchor cell ink=%d != 10 (geometry derivation wrong?)" % e
# The part-54 witnesses: '+', '#', '!', '-', '.' in the NEW tree-label charset.
plus = cell_ink(TX + 1*4, Y)
hash = cell_ink(TX + 3*4, Y)
bang = cell_ink(TX + 5*4, Y)
minus = cell_ink(TX + 6*4, Y)
period = cell_ink(TX + 8*4, Y)
assert plus == 7, ("CN: '+' glyph missing in the TREE label (part-54 charset "
    "gap reopened? '+' cell ink=%d, expected 7)" % plus)
assert hash == 12, ("CN: '#' glyph missing in the TREE label (part-54 charset "
    "gap reopened? '#' cell ink=%d, expected 12)" % hash)
assert bang == 4, ("CN: '!' glyph missing in the TREE label (part-54 charset "
    "gap reopened? '!' cell ink=%d, expected 4)" % bang)
assert minus == 3, ("CN: '-' glyph missing in the TREE label (part-54 charset "
    "gap reopened? '-' cell ink=%d, expected 3)" % minus)
assert period == 1, ("CN: '.' glyph missing in the TREE label (part-54 charset "
    "gap reopened? '.' cell ink=%d, expected 1)" % period)
print("cn tree glyph witness ok ('+' 7 / '#' 12 / '!' 4 / '-' 3 / '.' 1 px; anchors 'A' 10 / 'B' 10 / 'C' 7 / 'D' 10 / 'E' 10 - tree-label charset completion rendered)")
PYEOF
CNP_RC=$?
set -e
[ "$CNP_RC" = "0" ] || { echo "FAIL: scenario CN pixel probe"; exit 1; }
# DETERMINISM: the same-script rerun byte-identical (the house idiom; the
# save path is baked into the script, so the status-bar label stays
# identical at any WORK length - the R166 discipline).
NIUBEE_SCENE_EDITOR_SCRIPT="$WORK/cn.script" NIUBEE_SCENE_EDITOR_OUT="$WORK/runCn2" NIUBEE_SCENE_EDITOR_STRICT=1 "$APP" > "$WORK/cn2.out" 2>&1
cmp "$WORK/runCn/scene_editor.bmp" "$WORK/runCn2/scene_editor.bmp" || { echo "FAIL: scenario CN BMP not deterministic across runs"; exit 1; }
echo "scenario CN green (tree-label charset-completion glyph witness: node renamed A+B#C!-D.E renders '+' (7 px), '#' (12 px), '!' (4 px), '-' (3 px) and '.' (1 px) in the TREE row label via the part-54 appended 3x5 glyphs - the CL/CM punctuation class that rendered blank in the tree pane now paints, legacy 'A'(10)/'B'(10)/'C'(7)/'D'(10)/'E'(10) anchors pin the cell geometry, deterministic)"
