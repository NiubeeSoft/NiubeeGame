# scripts/scene-editor-win-probe.ps1
# Arc D deepening part 58 (editwin full-suite-port investigation): the
# ADDITIVE Windows multi-scenario probe. Companion to the R181 job
# ui-win-headless-run-probe (.github/workflows/ci.yml), which runs ONE
# scenario (A) by invoking the app directly with pwsh-written Windows paths
# and thereby sidesteps the scripts/scene-editor-check.sh POSIX-path
# coupling that blocks the full ~93-scenario Windows suite port.
#
# THIS SCRIPT extends that proven direct-invocation approach to TWO MORE
# scenarios, chosen for feature coverage beyond the happy path:
#   - scenario B (harness L402-446): undo/redo fidelity - 12 setup ops,
#     undo x10, redo x10; the redo pass must reproduce the saved final
#     document BYTE-FOR-BYTE (the harness cmp's b.json against a.json).
#     Proves the pwsh byte-equality replacement for the harness's cmp -
#     the assertion primitive ~15+ fleet scenarios depend on.
#   - scenario D (harness L481-508): refusal forms + strict mode -
#     duplicate-add and missing-parent refusals, a badline, two saves that
#     must be byte-identical (refusals left no trace), then the SAME script
#     under NIUBEE_SCENE_EDITOR_STRICT=1 must EXIT 1 with a checks-failed
#     summary. Proves the expected-NON-ZERO exit-code capture and the
#     refusal/badline marker assertions - contracts no existing Windows
#     probe exercises (R181 only proved exit 0).
# Both scenarios are pure document operations: NO pixel probes (no python3
# dependency), NO external assets (no glTF), NO cross-run BMP comparison
# (the vary-WORK-paths false-DIFFERS class). They are the cheapest
# high-coverage steps toward the full port.
#
# PART 59 ADDITION (editwinharness2 incremental fleet extension): a THIRD
# scenario, E (harness L510-521) - cross-run determinism. Reruns scenario
# A's exact script into a second OUT dir; the saved JSON AND the rendered
# BMP must both be byte-identical to run 1's (the JSON is snapshotted
# first because the rerun overwrites the shared save path). Proves the
# fleet's most-repeated closing gate: same script -> same document AND
# same render across separate process invocations. Still pure document
# operations: the BMP check is a byte-level cmp (Assert-ByteEqual), NOT a
# python3 pixel probe, and the vary-WORK-paths false-DIFFERS class cannot
# bite because the save-path token is constant across the two runs (the
# same script file is rerun). Appended AFTER D: the A/B/D blocks stay
# byte-untouched and the harness relative order (A->B->...->D->E) holds.
#
# PART 60 ADDITION (editwinprobe4 FINAL incremental probe-fleet round): TWO
# more scenarios close out the editor probe-fleet extension:
#   - scenario C (harness L449-478): undo-all lands on the EMPTY document -
#     a self-contained 7-op setup + undo x5 must reproduce a fresh new+save
#     run's document BYTE-FOR-BYTE. Nearly free: 2 runs + cmp, ZERO new
#     helpers (reuses Assert-ByteEqual/Assert-Marker/Invoke-EditorRun).
#   - scenario S (harness L524-541): legacy v2 seed migrates on open - the
#     OPTIONAL NIUBEE_SCENE_EDITOR_SCENE seed-open contract (main.blood
#     run_headless L6357 -> SE_OP_OPEN -> si_load_migrated); a v2 seed opens
#     through migration, a seed edit persists, and the save stamps the
#     CURRENT schema (version 3). Needs ONE additive helper change: a -Scene
#     param on Invoke-EditorRun that sets/clears NIUBEE_SCENE_EDITOR_SCENE
#     with the same explicit-clear discipline as STRICT (R187 lesson), so the
#     seed never leaks into another scenario. The v2 seed heredoc is written
#     with an EXPLICIT trailing LF (byte-identical to the harness on every
#     platform; Set-Content would append CRLF on Windows and the seed is
#     whole-file JSON-parsed, not line-trimmed like the scenario scripts).
# ORDERING: C and S are APPENDED AFTER E (final order A->B->D->E->C->S),
# NOT inserted at their harness positions. This keeps every existing block
# byte-untouched AND unmoved (strongest neutrality) and is INERT because C
# is fully self-contained - it reads no other scenario's artifacts and
# writes none they consume (the probe's only cross-scenario dependency
# remains E->A). C-before-S mutual harness order is preserved. The part-59
# "harness relative order holds" note above described the A/B/D/E subset at
# that time; the appended C/S extend the fleet without disturbing it.
# This is the FINAL incremental round: after C+S the fleet proves every
# cheap assertion-primitive class (byte-equality, strict/non-zero exit,
# cross-run determinism, undo-all-to-empty, seed-open migration); the
# remaining harness scenarios need pixel probes, glTF assets, or interactive
# panes, so incremental extension stops here (R186/R187 verdict).
#
# PROVENANCE / FIDELITY RULES:
#   - scripts/scene-editor-check.sh is the READ-ONLY source of truth for
#     scenario content and assertions; it is NEVER modified by this arc
#     (CI-used, 15664 lines). Every command line and every assertion below
#     is a replica of the cited harness line range, with POSIX path
#     placeholders replaced by Windows-native Join-Path values.
#   - Invocation idiom copied from the R181 probe (proven GREEN on
#     windows-latest, CI run 53131352836): pwsh writes the script file,
#     the app runs DIRECTLY (no POSIX shell), output merged 2>&1 into a
#     string, $LASTEXITCODE carries the app exit code.
#   - Path safety (R181 notes): se_tokenize splits ONLY on spaces
#     (runtime/scene_editor.blood), so a backslash path rides through as
#     one token; the save arm hands the literal token to Fs.write (Win32
#     CRT - R181 proved the round-trip verbatim). CRLF line endings are
#     safe because the headless loop trims every line (main.blood
#     run_headless: lines[i].trim()).
#   - Scenario-harness trap replicated: the app does NOT create
#     NIUBEE_SCENE_EDITOR_OUT (the harness mkdir -p's it before every
#     launch); every OUT dir below is pre-created (a missing dir makes
#     Fs.write fail and the run abort).
#   - Fail-closed work-root hygiene mirrors the harness rm -rf safety
#     (scene-editor-check.sh L322-329: refuse '..' segments) plus the R181
#     space-free guard (the grammar tokenizes on spaces, so ANY space in a
#     path would silently split a save command). Hosted-runner RUNNER_TEMP
#     is space-free AND ASCII; this script ASSERTS the space property
#     rather than assuming it. Non-ASCII path components remain an
#     unverified risk class on Windows (editwinprobe2 observation) - not
#     solved here, noted for the full-port arc.
#   - Local fidelity proof (part 58): this EXACT script ran on macOS
#     (PowerShell 7.4.6, osx-arm64) against a macOS-built scene.editor
#     binary with POSIX paths under -WorkRoot, fully green; the script
#     files it generated were byte-identical to harness-replica-generated
#     files modulo the save-path token.
#
# Usage (CI):  & ./scripts/scene-editor-win-probe.ps1 -ExePath ".\se-probe.exe"
# (the .\ spelling matches R181; the script resolves ExePath to an
# absolute path internally, so any spelling works)
# Usage (local fidelity): pwsh -NoProfile -File scripts/scene-editor-win-probe.ps1 \
#     -ExePath /tmp/sefid/se-probe -WorkRoot /tmp/sefid/work

param(
    [string]$ExePath = ".\se-probe.exe",
    [string]$WorkRoot = ""
)

# ---------------------------------------------------------------
# Work-root default + fail-closed guards.
# ---------------------------------------------------------------
if (-not $WorkRoot) {
    $tempRoot = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { [System.IO.Path]::GetTempPath() }
    $WorkRoot = Join-Path $tempRoot "se-multi-probe"
}
if (-not [System.IO.Path]::IsPathRooted($WorkRoot)) {
    throw "WorkRoot must be an absolute path (got '$WorkRoot')"
}
# rm -rf safety (harness L322-329 precedent): refuse dot-segments outright.
if ($WorkRoot -match '\.\.') {
    throw "WorkRoot must not contain '..' (got '$WorkRoot')"
}
# Grammar tokenizes on spaces (R181 guard): assert rather than assume.
if ($WorkRoot -match ' ') {
    throw "work path contains a space: $WorkRoot"
}
if (-not (Test-Path $ExePath)) {
    throw "editor binary missing: $ExePath (build scene.editor.main first)"
}
# Resolve to an ABSOLUTE path before any invocation: pwsh's & operator
# does NOT resolve bare relative executable names against the current
# directory (command discovery is PATH-based - a bare "se-probe.exe"
# fails with CommandNotFoundException even when the file sits in cwd;
# R181 sidesteps this with its .\ prefix). Resolving here makes the
# script robust to however the caller spells -ExePath.
$ExePath = (Resolve-Path $ExePath).ProviderPath
# Fresh start: stale artifacts from a previous run must never mask a
# failed write (a leftover a.json would satisfy Test-Path after a crash).
if (Test-Path $WorkRoot) {
    Remove-Item -Recurse -Force $WorkRoot
}
New-Item -ItemType Directory -Force -Path $WorkRoot | Out-Null

# ---------------------------------------------------------------
# Assertion helpers. No global $ErrorActionPreference games: the R181
# probe ran with the pwsh default and explicit checks + throw (proven
# idiom); deviating from proven idioms is how probes go red.
# ---------------------------------------------------------------

# Byte-exact file equality - the pwsh replacement for the harness cmp
# (scene-editor-check.sh L445/L499 class), with a first-difference
# diagnostic. Length mismatch reports sizes; otherwise the first
# differing byte offset reports.
function Assert-ByteEqual {
    param([string]$LeftPath, [string]$RightPath, [string]$What)
    if (-not (Test-Path $LeftPath)) { throw "$What : left file missing: $LeftPath" }
    if (-not (Test-Path $RightPath)) { throw "$What : right file missing: $RightPath" }
    $lb = [System.IO.File]::ReadAllBytes($LeftPath)
    $rb = [System.IO.File]::ReadAllBytes($RightPath)
    if ($lb.Length -ne $rb.Length) {
        throw "$What : byte-length differs ($($lb.Length) vs $($rb.Length))"
    }
    for ($i = 0; $i -lt $lb.Length; $i++) {
        if ($lb[$i] -ne $rb[$i]) {
            throw "$What : first differing byte at offset $i ($($lb[$i]) vs $($rb[$i]))"
        }
    }
}

# Anchored marker presence - the pwsh replacement for the harness
# grep -q "^\[se\] ..." (multiline regex, ^ anchored per line).
function Assert-Marker {
    param([string]$Out, [string]$Pattern, [string]$What)
    if (-not [regex]::IsMatch($Out, $Pattern)) {
        throw "$What : marker missing (pattern '$Pattern')"
    }
}

# One editor run: set the env contract, invoke the binary DIRECTLY
# (the R181 idiom - no POSIX shell anywhere), merge stderr into the
# captured string, return output + exit code. The OUT dir must already
# exist (caller's job - the app never creates it).
function Invoke-EditorRun {
    param([string]$ScriptPath, [string]$OutDir, [switch]$Strict, [string]$Scene = "")
    if (-not (Test-Path $OutDir)) {
        throw "OUT dir does not pre-exist (app never creates it): $OutDir"
    }
    $env:NIUBEE_SCENE_EDITOR_SCRIPT = $ScriptPath
    $env:NIUBEE_SCENE_EDITOR_OUT = $OutDir
    # STRICT presence is the flag (main.blood run_headless: .is_some());
    # clear it explicitly between scenarios so state never leaks.
    if ($Strict) { $env:NIUBEE_SCENE_EDITOR_STRICT = "1" }
    else { $env:NIUBEE_SCENE_EDITOR_STRICT = $null }
    # SCENE (part 60, additive): the optional seed-open contract
    # (main.blood run_headless L6357: NIUBEE_SCENE_EDITOR_SCENE -> SE_OP_OPEN
    # before the script runs). Mirrors the STRICT discipline: set ONLY for
    # the seeding run, cleared explicitly on EVERY call so the seed can never
    # leak into a later scenario (and a stray external value can never leak
    # INTO one). Existing A/B/D/E calls pass no -Scene and are unaffected.
    if ($Scene) { $env:NIUBEE_SCENE_EDITOR_SCENE = $Scene }
    else { $env:NIUBEE_SCENE_EDITOR_SCENE = $null }
    $out = & $ExePath 2>&1 | Out-String
    return @{ Out = $out; Rc = $LASTEXITCODE }
}

# Write a scenario script file from a line array (R181 idiom: ascii
# encoding; the content is pure ASCII). Fail-closed: verify presence
# after write (no global EAP=Stop, per the proven-idiom rule).
function Write-ScenarioScript {
    param([string]$Path, [string[]]$Lines)
    Set-Content -Path $Path -Value $Lines -Encoding ascii
    if (-not (Test-Path $Path)) { throw "scenario script write failed: $Path" }
    $size = (Get-Item $Path).Length
    if ($size -eq 0) { throw "scenario script is empty: $Path" }
}

# BMP witness presence (additive beyond harness parity, R181 discipline):
# the headless tail always writes OUT/scene_editor.bmp (main.blood
# L6948-6950); a missing/empty witness means the render tail never ran.
function Assert-BmpWitness {
    param([string]$OutDir, [string]$What)
    $bmp = Join-Path $OutDir "scene_editor.bmp"
    if (-not (Test-Path $bmp)) { throw "$What : BMP witness missing at $bmp" }
    if ((Get-Item $bmp).Length -eq 0) { throw "$What : BMP witness is empty" }
}

Write-Host "== win multi-scenario probe: exe=$ExePath work=$WorkRoot =="

# ---------------------------------------------------------------
# Reference run: harness scenario A (scene-editor-check.sh L366-399),
# the happy path. NOT new coverage - R181 owns scenario A's full
# contract - but scenario B's byte-equality assertion compares against
# A's saved document, exactly as the harness does (B runs after A in
# the same WORK dir). Lean assertions: enough to guarantee the
# reference artifact is sound, without duplicating R181's content pins.
# ---------------------------------------------------------------
$saveA = Join-Path $WorkRoot "a.json"
$outA = Join-Path $WorkRoot "runA"
New-Item -ItemType Directory -Force -Path $outA | Out-Null
$linesA = @(
    "new",
    "add Root _ 0 0 0",
    "add A Root 1 0 0",
    "add B Root -1 2 0",
    "select 1",
    "setprop speed 4.5",
    "setprop speed 9",
    "setfield 1 px 2.25",
    "rename 1 Alpha",
    "add C Root 0 0 0.5",
    "reparent 3 Alpha",
    "remove 3",
    "save $saveA"
)
$scriptA = Join-Path $WorkRoot "a.script"
Write-ScenarioScript -Path $scriptA -Lines $linesA
$rA = Invoke-EditorRun -ScriptPath $scriptA -OutDir $outA
Write-Host $rA.Out
if ($rA.Rc -ne 0) { throw "reference run (scenario A) exited $($rA.Rc) (expected 0)" }
$oknA = ([regex]::Matches($rA.Out, '(?m)^\[se\] ok line=')).Count
if ($oknA -ne 13) { throw "reference run expected 13 ok lines (harness L388), got $oknA" }
Assert-Marker -Out $rA.Out -Pattern '(?m)^\[se\] checks green' -What "reference run"
Assert-Marker -Out $rA.Out -Pattern ([regex]::Escape("[se] saved path=$saveA")) -What "reference run save marker"
if (-not (Test-Path $saveA)) { throw "reference run: saved JSON missing at $saveA" }
Assert-BmpWitness -OutDir $outA -What "reference run"
Write-Host "reference run green (scenario A artifact sound: 13 ops, saved, BMP present)"

# ---------------------------------------------------------------
# Scenario B: undo/redo fidelity (harness L402-446). Same 12 setup ops
# as A, then undo x10 + redo x10 + save; the redo pass must reproduce
# the saved final document BYTE-FOR-BYTE (harness L445 cmp). The
# byte-equality assertion is the new capability this probe proves: it
# is the pwsh stand-in for the fleet's ~15+ cmp-based scenarios.
# ---------------------------------------------------------------
$saveB = Join-Path $WorkRoot "b.json"
$outB = Join-Path $WorkRoot "runB"
New-Item -ItemType Directory -Force -Path $outB | Out-Null
$linesB = @(
    "new",
    "add Root _ 0 0 0",
    "add A Root 1 0 0",
    "add B Root -1 2 0",
    "select 1",
    "setprop speed 4.5",
    "setprop speed 9",
    "setfield 1 px 2.25",
    "rename 1 Alpha",
    "add C Root 0 0 0.5",
    "reparent 3 Alpha",
    "remove 3",
    "undo",
    "undo",
    "undo",
    "undo",
    "undo",
    "undo",
    "undo",
    "undo",
    "undo",
    "undo",
    "redo",
    "redo",
    "redo",
    "redo",
    "redo",
    "redo",
    "redo",
    "redo",
    "redo",
    "redo",
    "save $saveB"
)
$scriptB = Join-Path $WorkRoot "b.script"
Write-ScenarioScript -Path $scriptB -Lines $linesB
$rB = Invoke-EditorRun -ScriptPath $scriptB -OutDir $outB
Write-Host $rB.Out
# Exit-0 gate: the harness runs this under set -e, so a non-zero app
# exit aborts the lane - the implicit rc==0 assertion made explicit.
if ($rB.Rc -ne 0) { throw "scenario B exited $($rB.Rc) (expected 0 = checks green)" }
Assert-Marker -Out $rB.Out -Pattern '(?m)^\[se\] checks green' -What "scenario B"
# Additive witness (R181 discipline): the save marker must echo the
# Windows-native path VERBATIM (backslash tokenize -> parse -> save
# round-trip for a second scenario).
Assert-Marker -Out $rB.Out -Pattern ([regex]::Escape("[se] saved path=$saveB")) -What "scenario B save marker"
if (-not (Test-Path $saveB)) { throw "scenario B: saved JSON missing at $saveB" }
# The harness core claim (L445): redo-all reproduces A's final document
# byte-for-byte. NOTE: the two saves use DIFFERENT paths (a.json vs
# b.json) - safe because the serialized document does not embed the
# session save path (harness-proven: B passes on Linux with distinct
# save paths; the vary-WORK-paths false-DIFFERS class applies to BMP
# status-band pixels, not to doc JSON).
Assert-ByteEqual -LeftPath $saveB -RightPath $saveA -What "scenario B redo fidelity"
Assert-BmpWitness -OutDir $outB -What "scenario B"
Write-Host "scenario B green (undo x10 + redo x10 reproduces final doc byte-exactly)"

# ---------------------------------------------------------------
# Scenario D: refusal forms + strict mode (harness L481-508). Two
# runs of ONE script: (1) non-strict - refusals must NOT fail the run
# (exit 0) while leaving the document untouched (d1 == d2 byte-exact);
# (2) strict (NIUBEE_SCENE_EDITOR_STRICT=1) - the same script must EXIT
# 1 with a checks-failed summary. The non-zero exit capture is the new
# capability this probe proves (R181 only exercised exit 0).
# ---------------------------------------------------------------
$d1 = Join-Path $WorkRoot "d1.json"
$d2 = Join-Path $WorkRoot "d2.json"
$outD = Join-Path $WorkRoot "runD"
New-Item -ItemType Directory -Force -Path $outD | Out-Null
$linesD = @(
    "new",
    "add X _ 0 0 0",
    "add X _ 1 1 1",
    "save $d1",
    "add Y Ghost 0 0 0",
    "save $d2",
    "setprop speed abc"
)
$scriptD = Join-Path $WorkRoot "d.script"
Write-ScenarioScript -Path $scriptD -Lines $linesD
# Run 1: non-strict. Line indices are 0-based (run_headless counts i
# from 0): line 2 = duplicate add X, line 4 = add under missing parent
# Ghost, line 6 = setprop with a non-numeric value (badline).
$rD = Invoke-EditorRun -ScriptPath $scriptD -OutDir $outD
Write-Host $rD.Out
if ($rD.Rc -ne 0) { throw "scenario D (non-strict) exited $($rD.Rc) (expected 0: refusals never fail a non-strict run)" }
Assert-Marker -Out $rD.Out -Pattern '(?m)^\[se\] refused line=2 op=add' -What "scenario D duplicate-add refusal"
Assert-Marker -Out $rD.Out -Pattern '(?m)^\[se\] refused line=4 op=add' -What "scenario D missing-parent refusal"
Assert-Marker -Out $rD.Out -Pattern '(?m)^\[se\] badline line=6' -What "scenario D badline"
# Refusals left no trace: both saves byte-identical (harness L499 cmp).
Assert-ByteEqual -LeftPath $d1 -RightPath $d2 -What "scenario D refusal-trace"
if (-not (Test-Path $d1)) { throw "scenario D: d1.json missing" }
$d1Text = Get-Content $d1 -Raw
if (-not $d1Text.Contains('"name":"X"')) { throw "scenario D: accepted add missing after refusals" }
Assert-BmpWitness -OutDir $outD -What "scenario D"
# Run 2: strict. Same script, same OUT dir (harness L503 reuses runD);
# the refusals now count and the run must exit 1.
$rDs = Invoke-EditorRun -ScriptPath $scriptD -OutDir $outD -Strict
Write-Host $rDs.Out
if ($rDs.Rc -ne 1) { throw "scenario D strict exited $($rDs.Rc) (expected 1)" }
Assert-Marker -Out $rDs.Out -Pattern '(?m)^\[se\] checks failed' -What "scenario D strict summary"
Write-Host "scenario D green (refusals pinned, doc untouched, strict exit-1 wiring ok)"

# ---------------------------------------------------------------
# Scenario E: cross-run determinism (harness L510-521). Reruns
# scenario A's EXACT script (a.script - same absolute save path) into a
# second OUT dir; the saved JSON must be BYTE-IDENTICAL to run 1's
# (snapshotted first: the rerun overwrites the shared save path,
# harness L515 cp) AND the rendered BMP must be byte-identical to
# runA's (harness L520 cmp). Proves the fleet's most-repeated closing
# gate - same script -> same document AND same render across separate
# process invocations (no process-state leakage, no uninitialized
# bytes, no hash-order nondeterminism). The BMP cmp is safe from the
# vary-WORK-paths false-DIFFERS class ONLY because the save-path token
# is constant across the two runs (the SAME script file is rerun; the
# status band renders that token). Appended after D so the A/B/D
# blocks stay byte-untouched and the harness relative order
# (A->B->...->D->E) is preserved.
# ---------------------------------------------------------------
$aRun1 = Join-Path $WorkRoot "a_run1.json"
$outA2 = Join-Path $WorkRoot "runA2"
New-Item -ItemType Directory -Force -Path $outA2 | Out-Null
# Snapshot BEFORE the rerun (harness L515): the rerun re-saves to the
# SAME $saveA path, so run 1's artifact must be copied aside first.
Copy-Item -Path $saveA -Destination $aRun1
if (-not (Test-Path $aRun1)) { throw "scenario E: snapshot copy failed: $aRun1" }
$rA2 = Invoke-EditorRun -ScriptPath $scriptA -OutDir $outA2
Write-Host $rA2.Out
# Exit-0 gate (harness set -e on L517 made explicit).
if ($rA2.Rc -ne 0) { throw "scenario E rerun exited $($rA2.Rc) (expected 0 = checks green)" }
Assert-Marker -Out $rA2.Out -Pattern '(?m)^\[se\] checks green' -What "scenario E rerun"
# Saved-JSON determinism (harness L519 cmp): snapshot vs overwritten.
Assert-ByteEqual -LeftPath $aRun1 -RightPath $saveA -What "scenario E JSON determinism"
# Render determinism (harness L520 cmp): runA vs runA2 BMPs (the rerun
# writes runA2 only; runA's frame is untouched).
$bmpA = Join-Path $outA "scene_editor.bmp"
$bmpA2 = Join-Path $outA2 "scene_editor.bmp"
Assert-ByteEqual -LeftPath $bmpA -RightPath $bmpA2 -What "scenario E BMP determinism"
# Additive witnesses (R181 discipline, beyond harness parity): the
# rerun's save marker must echo the path verbatim (proves THIS run
# wrote the file - guards the snapshot cmp against a vacuous pass),
# and the rerun's own BMP witness.
Assert-Marker -Out $rA2.Out -Pattern ([regex]::Escape("[se] saved path=$saveA")) -What "scenario E rerun save marker"
Assert-BmpWitness -OutDir $outA2 -What "scenario E rerun"
Write-Host "scenario E green (rerun: saved JSON + BMP byte-identical across runs)"

# ---------------------------------------------------------------
# Scenario C: undo-all lands on the EMPTY document (harness
# L449-478). A self-contained setup (its OWN 7-op script - NOT a reuse
# of A/B's artifacts), then undo x5 back to the bare 'new' document and
# save; a SECOND run of a fresh new+save script produces the empty
# reference. The two saved documents must be BYTE-IDENTICAL (harness
# L477 cmp) - undo-all must restore the fresh empty document exactly.
# Appended after E (NOT inserted between B and D): every existing block
# stays byte-untouched AND unmoved, which is safe because C is fully
# self-contained - it reads no other scenario's artifacts and writes
# none they consume (the probe's only cross-scenario dependency remains
# E->A). C-before-S mutual harness order is preserved below.
# ---------------------------------------------------------------
$saveC = Join-Path $WorkRoot "c.json"
$saveEmpty = Join-Path $WorkRoot "empty.json"
$outC = Join-Path $WorkRoot "runC"
$outEmpty = Join-Path $WorkRoot "runEmpty"
New-Item -ItemType Directory -Force -Path $outC | Out-Null
New-Item -ItemType Directory -Force -Path $outEmpty | Out-Null
$linesC = @(
    "new",
    "add Root _ 0 0 0",
    "add A Root 1 0 0",
    "select 1",
    "setprop speed 4.5",
    "setfield 1 px 2.25",
    "rename 1 Alpha",
    "undo",
    "undo",
    "undo",
    "undo",
    "undo",
    "save $saveC"
)
$scriptC = Join-Path $WorkRoot "c.script"
Write-ScenarioScript -Path $scriptC -Lines $linesC
$linesEmpty = @(
    "new",
    "save $saveEmpty"
)
$scriptEmpty = Join-Path $WorkRoot "empty.script"
Write-ScenarioScript -Path $scriptEmpty -Lines $linesEmpty
# Run 1: the undo-all scenario (harness L474).
$rC = Invoke-EditorRun -ScriptPath $scriptC -OutDir $outC
Write-Host $rC.Out
if ($rC.Rc -ne 0) { throw "scenario C exited $($rC.Rc) (expected 0 = checks green)" }
Assert-Marker -Out $rC.Out -Pattern '(?m)^\[se\] checks green' -What "scenario C"
Assert-Marker -Out $rC.Out -Pattern ([regex]::Escape("[se] saved path=$saveC")) -What "scenario C save marker"
if (-not (Test-Path $saveC)) { throw "scenario C: saved JSON missing at $saveC" }
Assert-BmpWitness -OutDir $outC -What "scenario C"
# Run 2: the fresh empty-document reference (harness L475; the harness
# names this OUT dir runE - unrelated to scenario E). Additive witnesses
# beyond harness parity: the harness only greps c.out, but the reference
# run must also succeed for empty.json to exist.
$rEmpty = Invoke-EditorRun -ScriptPath $scriptEmpty -OutDir $outEmpty
Write-Host $rEmpty.Out
if ($rEmpty.Rc -ne 0) { throw "scenario C reference (empty) run exited $($rEmpty.Rc) (expected 0)" }
Assert-Marker -Out $rEmpty.Out -Pattern '(?m)^\[se\] checks green' -What "scenario C empty reference"
Assert-Marker -Out $rEmpty.Out -Pattern ([regex]::Escape("[se] saved path=$saveEmpty")) -What "scenario C empty reference save marker"
if (-not (Test-Path $saveEmpty)) { throw "scenario C: empty reference JSON missing at $saveEmpty" }
Assert-BmpWitness -OutDir $outEmpty -What "scenario C empty reference"
# The harness core claim (L477): undo-all == fresh empty document,
# byte-exact. Distinct save paths are safe here exactly as in scenario B
# (the serialized document does not embed the session save path).
Assert-ByteEqual -LeftPath $saveC -RightPath $saveEmpty -What "scenario C undo-all-to-empty"
Write-Host "scenario C green (undo-all restores the fresh empty document byte-exactly)"

# ---------------------------------------------------------------
# Scenario S: legacy v2 seed migrates on open (harness L524-541). The
# OPTIONAL seed-open contract (NIUBEE_SCENE_EDITOR_SCENE, main.blood
# run_headless L6357 -> SE_OP_OPEN -> si_load_migrated): a v2-schema
# seed (no name/notes/props) opens through the migration path, the
# script edits the migrated document, and the save stamps the CURRENT
# schema (version 3). This is the fleet's only seed-open + migration
# coverage - no existing Windows probe exercises NIUBEE_SCENE_EDITOR_SCENE.
# Requires the additive -Scene param on Invoke-EditorRun (part 60); the
# seed is written with an EXPLICIT trailing LF (byte-identical to the
# harness heredoc on EVERY platform - Set-Content would append CRLF on
# Windows, and the seed is whole-file JSON-parsed, not line-trimmed).
# Appended last: S is the final scenario, and the -Scene helper clears
# NIUBEE_SCENE_EDITOR_SCENE on every OTHER call, so the seed can never
# leak forward into a future append or backward into C (which runs
# earlier with no -Scene).
# ---------------------------------------------------------------
$saveS = Join-Path $WorkRoot "s.json"
$seedV2 = Join-Path $WorkRoot "seed_v2.json"
$outS = Join-Path $WorkRoot "runS"
New-Item -ItemType Directory -Force -Path $outS | Out-Null
# v2 seed: version 2, one node (Legacy), no name/notes/props (the v2
# shape SceneDocV2 mirrors). Byte-faithful replica of harness L528.
$seedJson = '{"version":2,"nodes":[{"name":"Legacy","parent":"","px":0.0,"py":0.0,"pz":0.0,"qx":0.0,"qy":0.0,"qz":0.0,"qw":1.0,"has_body":false,"body_half":0.5,"body_grav":1.0,"body_trigger":false,"lc_flags":0,"mesh":-1}],"statics":[],"boxes":[]}'
# Explicit LF terminator, no platform newline translation (see header).
[System.IO.File]::WriteAllText($seedV2, $seedJson + "`n")
if (-not (Test-Path $seedV2)) { throw "scenario S: seed write failed: $seedV2" }
if ((Get-Item $seedV2).Length -eq 0) { throw "scenario S: seed is empty: $seedV2" }
$linesS = @(
    "add Kid Legacy 1 0 0",
    "save $saveS"
)
$scriptS = Join-Path $WorkRoot "s.script"
Write-ScenarioScript -Path $scriptS -Lines $linesS
$rS = Invoke-EditorRun -ScriptPath $scriptS -OutDir $outS -Scene $seedV2
Write-Host $rS.Out
if ($rS.Rc -ne 0) { throw "scenario S exited $($rS.Rc) (expected 0 = checks green)" }
# Seed-open marker (harness L537): the v2 seed opened as 1 node / 0 props.
Assert-Marker -Out $rS.Out -Pattern '(?m)^\[se\] opened nodes=1 props=0' -What "scenario S v2 seed open marker"
Assert-Marker -Out $rS.Out -Pattern '(?m)^\[se\] checks green' -What "scenario S"
# Additive witness (R181 discipline): the save marker echoes the path.
Assert-Marker -Out $rS.Out -Pattern ([regex]::Escape("[se] saved path=$saveS")) -What "scenario S save marker"
if (-not (Test-Path $saveS)) { throw "scenario S: saved JSON missing at $saveS" }
$sText = Get-Content $saveS -Raw
# Migration stamped the current schema (harness L539).
if (-not $sText.Contains('"version":3')) { throw "scenario S: migration did not stamp version 3" }
# The seed edit persisted onto the migrated document (harness L540).
if (-not $sText.Contains('"name":"Kid","parent":"Legacy"')) { throw "scenario S: seed edit not persisted" }
Assert-BmpWitness -OutDir $outS -What "scenario S"
Write-Host "scenario S green (v2 seed migrated on open, edit persisted, version 3 stamped)"

Write-Host "pkg/ui win multi-scenario probe OK: scenarios A(ref)/B/D/E/C/S green (byte-equality + strict exit-1 + cross-run determinism + undo-all-to-empty + v2-seed migration contracts proven)"
exit 0
