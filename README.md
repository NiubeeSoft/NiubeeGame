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

## Status

Pre-alpha. API changes freely until 1.0. Not for production.
Cryptography and TLS of the underlying language are unaudited — do not use them here either.

## Build & CI

```sh
# one-time: pinned wgpu-native vendors (large binaries, not in git)
sh scripts/fetch-wgpu.sh

export PATH="$HOME/.blood/bin:$PATH"   # Blood toolchain: https://blood-lang.org
blood pkg fetch && blood test          # deterministic sim + GPU-contract tests
blood build m2.window.main --dev -o m2-demo   # macOS windowed demo (wgpu-native backend)
./scripts/with-wgpu.sh ./m2-demo       # run (injects wgpu dylib search path)
NIUBEE_BENCH=1 ./m2-demo               # headless fixed-step benchmark (ticks/sec)
NIUBEE_RENDER_BENCH=1 ./m2-demo        # offscreen render pipeline benchmark (fps)
```

Windows: `.\scripts\build-win.ps1` (needs Blood for Windows + VS Build Tools), or just
download the artifact CI builds on every push — see `.github/workflows/ci.yml`:
an Ubuntu gate runs the test suite, then a Windows runner packages
`win-demo.exe + wgpu_native.dll + README` as an artifact; pushing a `v*` tag attaches
it to a GitHub Release automatically.

Design docs: [docs/游戏引擎功能调研报告.md](docs/游戏引擎功能调研报告.md),
[M0](docs/M0技术验证报告.md) / [M1](docs/M1技术验证报告.md) / [M2](docs/M2技术验证报告.md) 验证报告.

## License

MIT — see [LICENSE](LICENSE).
