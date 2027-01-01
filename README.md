# Niubee 🐝

> **Niubee** — a game engine written in [Blood](https://blood-lang.org).
> Deterministic, GC-free, verifiable. 牛逼，而且证毕。

Pronounced /ˈnjuː.biː/ — a pun on Chinese slang "牛逼" ("badass"). The bee is both mascot and architecture memo:

| Bee | Engine |
|---|---|
| A swarm works as one, returns on cue | Structured concurrency: tasks, races, scoped cancellation |
| The hexagonal comb | Fixed-timestep simulation |
| Honey is refined, never raw | `verify`: property tests, model checking, refinement types |

## Why Blood

- Compile-time ownership, no garbage collector → steady frame times
- Typed effects (`needs` / `provide`) → game logic testable without a window or GPU
- Built-in model checking → state machines proven, not hoped
- Incremental checks in ~0.2 s → fast iteration for humans and coding agents alike

## What's in the box

A complete game core — 2D platformer plus 2.5D/3D layers — every piece deterministic
and tested (**2006 tests**: unit, integration, and **property-based fuzz tests** driving the
simulation, flow-field pathfinding and 3D math with random inputs/seeds, asserting invariants
like orb conservation, finite state, shortest-path optimality and bit-identical replays):

- **Simulation** — entity-component system, fixed-step physics with platformer "jump feel"
  (coyote time, jump buffering, variable jump height), moving platforms, bounce pads, crates,
  sleep/wake optimisation.
- **Rendering** — a CPU software renderer (flat rects + additive global-illumination glow +
  atlas texture sampling) *and* a wgpu-native GPU path (Direct3D12 / Metal) carrying the full
  effects lane: shadow maps with PCF soft shadows, cascades, multi-light slots, depth-fog
  post-processing, opt-in PBR GGX with emission parity, user-editable fragment shaders
  (fixed conventions, fail-closed compilation), opt-in two-target MRT, and a GPU compute
  path with render interop, a stateful particle system, O(1)-per-fragment coverage
  rendering with indirect dispatch, GPU skinning, and cross-submit visibility
  semantics verified at source level — every stage oracle-verified against the
  CPU-lane implementations. Bitmap text covers Latin/Latin-1 plus a CJK subset (top-2500-frequency
  hanzi at 16×16 — ~99.1% token coverage — with mixed-script layout).
- **Audio** — chip-style synthesis, mixing, WAV encoding, and a note sequencer.
- **Content** — seeded procedural level generation, a Scene↔World asset pipeline (JSON),
  deterministic replay, and an xorshift64 RNG.
- **AI** — A* pathfinding, flow-field navigation, and line-of-sight-gated chasing enemies; the flagship enemy is driven by a deterministic behavior-tree kernel (structure/tick/resumption/auto-halt/decorators/Parallel, plus v2 template spawning via `bt_spawn`, cross-tick Parallel tallies and a dual-struct save migration) behind the decision/effect separation contract.
- **Effects** — a fixed-pool deterministic particle system (collection bursts, jump/landing dust).
- **Camera** — a 2D viewport system for scrolling levels: world↔screen transforms, bounds
  clamping, off-screen culling, smooth follow, and camera-aware rendering (see
  `experiments/camera-demo`).
- **Screen shake** — deterministic impact juice (trig-only, no RNG → replay/netcode-safe and
  native==WASM identical): decaying offsets from `ShakeState`, applied in both demos on
  orb collection.
- **3D & 2.5D** — Vec3/Mat4 math with WebGPU-convention projection, fixed-copy meshes and
  primitives, camera-facing billboard sprites, a CPU software rasterizer fallback for
  GPU-less paths, AABB/ray collision with move-resolve, and a GPU 3D pipeline (perspective +
  depth-tested rendering with shadow maps, PCF, cascades, multi-light, depth fog, and opt-in
  PBR GGX) shared across mac/Windows/Linux hosts via `render3d_common`. Verified by
  `experiments/demo3d`, `demo25d`, `sw3d-demo`, `collide3d-demo` and the playable **CS-style
  FPS slice** (`experiments/cs-game`: mouse-look, WASD, hitscan, navigating bots, rounds).
- **Tilemaps** — 64×64 grids with run-merged collision rects, atlas blitting with camera
  offset and culling, isometric projection (flat + extruded height), and RLE-JSON
  serialization that fails safe on corrupt assets.

## Developer API surface (Godot-benchmarked)

Niubee's runtime is being systematically aligned with the developer-facing API
surfaces of mainstream engines (benchmark: Godot + its docs) — same mental
models, but every layer stays a pure, deterministic data structure: no closures
in simulation paths, fixed-step time, insertion-order iteration, and
bit-identical native==WASM behavior. Each module ships with unit + property
tests, and whole pipelines are asserted reproducible across dual worlds.

| Domain | Modules | Godot counterpart |
|---|---|---|
| Math & transforms | `quaternion`, `math3d`, `transform` | Quat, Basis, Transform3D |
| Time & input | `time`, `input_actions`, `input_map`, `input_events`, `gamepad_profile` | Time, Input.GetAxis, Input Map, InputEvent queue, deadzone/sensitivity profiles |
| Scene graph | `node_tree`, `packed_scene`, `scene_instantiate` | Node tree, PackedScene, instantiate(), inherited visibility (CanvasItem semantics) with explicit UI sync, subtree removal and ancestor-chain queries |
| Behavior | `lifecycle`, `signal_bus`, `engine_extras`, `anim_state_machine`, `anim_player`, `tween`, `editor_undo` | _ready/_process, Signals, Groups/call_deferred/Timer, AnimationStateMachine, AnimationPlayer, numeric Tween kernel with four ease curves, delay-aware channels, loop regions and master bus volume, engine-loop driving, editor undo/redo journal |
| Physics | `physics_comp`, `collide3d`, `nav_agent`, `character_body`, `physics_joint`, `nav_mesh` | RigidBody3D/CollisionShape3D/Area3D, PhysicsDirectSpaceState queries, NavigationAgent3D, CharacterBody3D in-engine with ramps, Joint3D family (rigid + spring), NavigationPolygon + weighted Dijkstra, CharacterBody movement tuning (friction, slope slide, static-friction angle, jump + coyote time, air control), NavigationAgent speed caps + arrival radius, variable jump height (jump cut), ceiling collision, multi-body pair separation, tether joint, moving-platform carry, fluid buoyancy, side-face wall collision with axis-separated sliding, tilemap collision bridge, tilemap navigation bake, crouch posture, fluid drag, body-body MTV collision resolution, rigid-body sleep and ground friction, software rasterization with painter, z-buffer and atlas-textured modes |
| Presentation | `render_comp`, `ui_control`, `ui_container`, `ui_theme`, `ui_render`, `ui_state`, `audio_comp`, `material` | Camera3D/Light3D/MeshInstance3D, Control + Containers + Theme + bitmap-font text + hover/focus(scope)/keyboard-nav state driving pixels, AudioStreamPlayer3D with orientation, doppler, seek/pitch, frame mixer, orientation-verified bitmap-font labels in interactive render previews, horizontal/vertical label alignment, greedy word wrap with multi-line rendering, clip-text overflow mode, focus-visible keyboard ring, pressed tint, container block alignment, theme-driven text scaling, modal scrim dim, audio bus mixing tree with mute, label scroll offsets, ScrollContainer kernel with layout-time clip, keyboard page scrolling, StandardMaterial3D kernel with Lambert+emission shading baked into mesh vertex colors, per-control text scale overrides, minimum size constraints, per-control color modulation, scroll clamping to content span, wheel-driven scrolling, scrollbar geometry with drag inversion and grab input integration, bounce/elastic tween eases, smooth camera follow, animation crossfade, wall jump, one-way platforms, nine-slice styleboxes, point lights, input rebinding, tilemap atlas painting, joint motors, tile cell flips, camera zoom, hover tooltips with glyph text, camera limits, scrollbar visibility policy, body restitution, control z-index, joint break force, hbox stretch, iso tilemap flips, toggle mode, press-grab integration, fog rasterization, masked collision bridge, overlap query, billboard painter, nav avoidance, audio fade, bus lowpass, state-machine crossfade, key auto-repeat, bus solo, BMP import, statics-nav bridge, animated billboard frames, collision layers, atlas packer, sub-viewport blit, nine-slice control skins, billboard rotation, polyline follow, nav path sampling, Curve2D evaluation, Timer node, progress bar, atlas slice extractor, slider drag, joint limits, slider wheel, timer fuzz, motion modes, overlap events, bus delay, pinch span, player vibrato, slider nudge, size-flag shrink, line-edit kernel, bbcode strip, popup menu, tab container, lightmap bake, skeleton fk, menu bar, tree view, spectrum bands, compressor, comb reverb, grid layout, aspect fit, config file, two-bone ik, margin layout, tree/tab/menu/popup/option/richtext pixel renderers |
| World & tiles | `tilemap` | TileMap/TileMapLayer, RLE save format, neighborhood masks + auto-tile variants, AABB collision bridge into character worlds, fixed-step ray march for bullets and line-of-sight |
| Assets & persistence | `resource`, `game_save` | ResourceLoader (with dependency graph + idle unload), GameSave |
| Replay & verification | `replay`, `replay_comp`, wasm-probe gates | Deterministic simulation recording, cross-platform bit-identity CI |
| Netcode | `net_lockstep`, `net_rollback`, `net_statesync`, `net_session`, `net_beat`, `net_codec`, `net_state` | MultiplayerAPI/MultiplayerPeer — deterministic lockstep frame-sync, rollback re-sim, state-sync interpolation reconciliation, session lifecycle (join/leave/reconnect with statesync-history catch-up), beat-tracker desync localization, codec |
| Tooling | `scripts/gen_api_doc.py`, `experiments/scene-tool`, `experiments/scene-editor`, `experiments/comp-smoke` | Self-generated API reference, CLI scene inspector with undo, **windowed scene editor** (node tree + properties + live 3D preview + glTF import + scripted-scenario contract), three-toolchain host smoke |

A second campaign (UI-render-domain deepening) is underway: rounds 1-15 pixelize the state-only UI kernels - tree, tab,
menu-bar, popup, option-button, rich-text and split renderers - each verified by pixel-unit tests plus scene-tool preview
images, fold ten wasm determinism batches into the cross-platform gate, bridge the theme palette through eight
surfaces (seven renderers plus tooltips), integrate ScrollContainer child clipping on both axes into the core draw
path, ship vertical split containers, make the hit chain clip-aware so scrolled-out content is neither painted nor hoverable,
paint grid cells through the layout kernel, prove hover tint follows the clipped window and ship floating windows with
drag, close/stacking and focus states, a multi-window manager, margin-frame painting, Control size flags
and BlendSpace1D weight interpolation, YSort draw ordering, TranslationServer-style localization and point-light shadow casting with band painting, 2D ray casts, swept box casts, overlap queries, deterministic cursor glyphs, tween groups, 2D light falloff with lit ground pools and a minimal multiplayer packet queue with RPC dispatch, accessibility metadata, lit ground pools, node-path resolution, percent decoding, zero padding, fixed-decimal formatting, FNV hashing, substring counting with trims, and lerp/smoothstep/range math kernels, with smoothstep easing, chained tween sequences, controller vibration, bilinear lightmap sampling, frame profiling, an LRU entry cache, input maps, RGBA color operations, gradient sampling, value noise, spline and Bezier sampling, spatial-hash broadphase, deterministic shuffling, binary search, ring-buffer event queues, min-heaps, object pools, 2D geometry primitives, fixed-step accumulators, cooldown trackers, item-stack inventories, XP curves, damage mitigation, loot tables, quest flag sets, camera shake, screen fades, generic state machines, combo multipliers, achievement trackers, status-effect stacks, path following, steering behaviors, snapshot interpolation, flood-fill region labeling, equipment loadouts, multi-currency wallets, reputation standings, quest chains, crafting benches, trade benches, pity trackers, stamina pools, global cooldowns, equipment set bonuses, reward claims, daily counters, login streaks, initiative turn queues, gather nodes, timing bars, weather cycles, day-night lighting, event timelines, trace comparison and charge abilities.

Two hundred fifty-six rounds - the full re-counted 256-round campaign (old round 402): 43 new deterministic runtime modules,
234 -> 613 tests, 60 concept domains, and an evidence chain (headless tests -> dual-world
bit identity -> native==WASM byte identity -> cross-platform replay -> perf gate ->
self-generated API docs -> three-toolchain host smoke) that makes every claim checkable.

Further deepening campaigns consolidated the runtime's game-logic kernels into deterministic
primitive families — set materialization (difference / intersection / union / unique), ordering
(ascending and descending sort, competition ranking), frequency (mode and mode count) and central
tendency (median joining the existing average and mode). The gated families fold weighted checksum
batches (through campaign-3 batch 78) into the cross-platform determinism gate, holding
native==WASM byte identity throughout; the suite now stands at **2006 tests**.

The pieces compose: `mini_engine` runs the full loop headlessly — a JSON scene
document instantiates into nodes + physics + lifecycle + render bindings, steps
through the fixed-step accumulator, and snapshots/restores mid-simulation with
bit-identical continuation. That reproducibility is the differentiator: the
whole engine pipeline can be replayed and diffed without special tooling.

## Play it now — Android / iOS / desktop browser

The engine compiles to a zero-import `wasm32-unknown-unknown` module that simulates and renders
a procedural level **on the CPU**, blitted to a `<canvas>`. It runs in any browser — including
phone browsers — with touch controls, tap-responsive movement, synthesised sound effects,
particle effects, deterministic screen-shake impact feedback, an installable PWA shell, and
progress that persists across reloads.

![NiubeeGame web demo running in a browser](docs/assets/niubee-web-game-browser.png)

```sh
sh scripts/play-web.sh        # build (if needed) + serve + print desktop & phone URLs
# or manually:
sh scripts/build-web.sh                                  # build experiments/wasm-web/web.wasm
cd experiments/wasm-web && python3 -m http.server 8080   # then open http://localhost:8080/
```

**Desktop FPS slice** — `blood build cs.game.main --dev -o cs-game` then run it: mouse-look
(pointer-lock style), WASD + jump, hitscan pistol with reload, navigating bots and rounds;
see `experiments/cs-game`. Controls: mouse-look (click to lock), WASD/arrows move, Space jump, LMB fire, R reload, Option+Return fullscreen, Esc quit.

Controls: ◀ ▲ ▶ buttons or ← → Space; ↻ loads a fresh random level; the speaker toggles sound. Collect orbs to clear the
level and auto-advance. Verified end-to-end in headless Chromium (`node scripts/webgame_cdp_test.js`,
27 checks).

## Status

The core is mature, interlocking, deterministic and CI-guarded (ten jobs), but still **pre-1.0** —
the API changes freely until 1.0 and it is not yet production-hardened. Browser play
(Android/iOS/desktop) is the verified mobile path via WASM; native hosts cover macOS, Windows and
Linux (headless + X11), plus an Android JNI/APK smoke pipeline awaiting device verification;
Blood has no iOS SDK yet. Cryptography and TLS of the underlying language are unaudited — do not
use them here either.

## Build & run

```sh
# one-time: pinned wgpu-native vendors (large binaries, not in git)
sh scripts/fetch-wgpu.sh

export PATH="$HOME/.blood/bin:$PATH"   # Blood toolchain: https://blood-lang.org
blood pkg fetch && blood test          # deterministic sim + GPU-contract tests (2006)

# macOS windowed demo (wgpu-native backend)
blood build m2.window.main --dev -o m2-demo
./scripts/with-wgpu.sh ./m2-demo
NIUBEE_BENCH=1 ./m2-demo               # headless fixed-step benchmark (ticks/sec)
```

**Windows** — download the artifact CI builds on every push (a Windows runner packages
`win-demo.exe + wgpu_native.dll + README` as `NiubeeGame-win-<ver>.zip`; pushing a `v*` tag
attaches it to a GitHub Release), or build from source with `.\scripts\build-win.ps1`
(needs Blood for Windows + VS Build Tools). Controls: ← → move, Space jump, Esc quit.
See [README-win.md](README-win.md).

CI runs ten gates: `blood test` (2006 unit/integration tests); a WASM portability +
determinism job verifying **native == WASM byte-identity** across ECS / animation / audio /
procgen / A* / raycast / particles / flow-field / web-pipeline / software-render; **web-game
browser tests** (CDP functional + stress + mobile-emulation against headless Chrome, guarding
the Android/iOS experience); a perf gate; the Windows package build; a Windows-runner demo
smoke (stage-chain health on GPU-less runners); Linux headless rendering under lavapipe with
pixel asserts plus an xvfb windowed demo; an Android NDK compile+link spike; a signed Android
APK structure job; and an engine/demo separation lint.

## Docs

Development-process documentation (architecture notes, milestone reports, gap
analyses, the engine API spec) is maintained in the project workspace and kept
out of this public repository by policy; the evidence assets referenced above
live in `docs/assets/`.

## License

GPL-3.0 — see [LICENSE](LICENSE). Copyright (C) 2026 NiubeeSoft contributors.

Vendored third-party GPU binaries (wgpu-native, fetched by `scripts/fetch-wgpu.sh` and not committed to this repository) remain under their own licenses (MIT / Apache-2.0).