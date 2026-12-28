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

A complete 2D platformer core, every piece deterministic and tested (174 tests —
unit, integration, and **property-based fuzz tests** that drive the simulation and
flow-field pathfinding with random inputs/seeds, asserting invariants like orb
conservation, finite state, and shortest-path optimality):

- **Simulation** — entity-component system, fixed-step physics with platformer "jump feel"
  (coyote time, jump buffering, variable jump height), moving platforms, bounce pads, crates,
  sleep/wake optimisation.
- **Rendering** — a CPU software renderer (flat rects + additive global-illumination glow +
  atlas texture sampling) *and* a wgpu-native GPU path (Direct3D12 / Metal).
- **Audio** — chip-style synthesis, mixing, WAV encoding, and a note sequencer.
- **Content** — seeded procedural level generation, a Scene↔World asset pipeline (JSON),
  deterministic replay, and an xorshift64 RNG.
- **AI** — A* pathfinding, flow-field navigation, and line-of-sight-gated chasing enemies.
- **Effects** — a fixed-pool deterministic particle system (collection bursts, jump/landing dust).
- **Camera** — a 2D viewport system for scrolling levels: world↔screen transforms, bounds
  clamping, off-screen culling, smooth follow, and camera-aware rendering (see
  `experiments/camera-demo`).
- **Screen shake** — deterministic impact juice (trig-only, no RNG → replay/netcode-safe and
  native==WASM identical): decaying offsets from `ShakeState`, applied in both demos on
  orb collection.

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

Controls: ◀ ▲ ▶ buttons or ← → Space; ↻ loads a fresh random level; the speaker toggles sound. Collect orbs to clear the
level and auto-advance. Verified end-to-end in headless Chromium (`node scripts/webgame_cdp_test.js`,
27 checks) — see [docs/开发状态与测试指南.md](docs/开发状态与测试指南.md).

## Status

The core is mature, interlocking, deterministic and CI-guarded, but still **pre-1.0** — the API
changes freely until 1.0 and it is not yet production-hardened. Native mobile apps are blocked on
toolchain support (no iOS SDK / Blood Android target yet); **WASM-web is the current Android/iOS
path**. Cryptography and TLS of the underlying language are unaudited — do not use them here either.

## Build & run

```sh
# one-time: pinned wgpu-native vendors (large binaries, not in git)
sh scripts/fetch-wgpu.sh

export PATH="$HOME/.blood/bin:$PATH"   # Blood toolchain: https://blood-lang.org
blood pkg fetch && blood test          # deterministic sim + GPU-contract tests (174)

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

CI runs five gates: `blood test` (174 unit/integration tests); a WASM portability +
determinism job that verifies **native == WASM byte-identity** across ECS / animation /
audio / procgen / A* / raycast / particles / flow-field / web-pipeline / software-render;
**web-game browser tests** (CDP functional + stress + mobile-emulation — 41 checks against
headless Chrome, guarding the Android/iOS experience on every push); a perf gate; and the
Windows package build.

## Docs

- [架构概览](docs/架构概览.md) — how the subsystems fit together + how to extend the engine
- [开发状态与测试指南](docs/开发状态与测试指南.md) — capabilities, build/run/test, tunables, limits
- [现状差距评估](docs/现状差距评估-M0M7后.md) — gap analysis and current-state snapshot
- [移动端策略](docs/移动端策略.md) — the Android/iOS approach
- [游戏引擎功能调研报告](docs/游戏引擎功能调研报告.md) — subsystem survey
- Milestone reports: [M0](docs/M0技术验证报告.md) · [M1](docs/M1技术验证报告.md) · [M2](docs/M2技术验证报告.md) ·
  [M4](docs/M4技术验证报告.md) · [M5](docs/M5技术验证报告.md) · [M6](docs/M6技术验证报告.md) · [M7](docs/M7技术验证报告.md)

## License

GPL-3.0 — see [LICENSE](LICENSE). Copyright (C) 2026 NiubeeSoft contributors.

Vendored third-party GPU binaries (wgpu-native, fetched by `scripts/fetch-wgpu.sh` and not committed to this repository) remain under their own licenses (MIT / Apache-2.0).