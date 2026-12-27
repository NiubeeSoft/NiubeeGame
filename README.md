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

## License

MIT — see [LICENSE](LICENSE).
