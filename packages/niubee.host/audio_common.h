// audio_common.h - HOST-COMPLETION arc 1 wave W1: the audio device-playback
// FOUNDATION (r212 design spec docs/design-spec-audio-device-playback-r212.md).
//
// Shared, wgpu-free translation unit (decision D8): SPSC ring buffer (D2),
// null-backend capture tap (Q-6), backend registry (D7/Q-8), the null backend
// itself, and the global single-device state machine (D3). This header has ZERO
// webgpu/webgpu.h dependency, so packages/niubee.host/test_audio.c links ONLY
// audio_common.c and runs headless on any CI (ubuntu included) with no GPU and
// no audio device - that is what makes the foundation headless-CI-verifiable.
//
// Status after W1: the device-playback CONTRACT exists and is headless-proven;
// still SILENT (no real device thread yet - that is W2+, macOS CoreAudio first).
// The null backend deliberately has NO consumer thread: frames_played stays 0
// and underruns only moves via direct ring unit tests (spec section 5 Layer 1).
//
// W2 UPDATE: the first REAL device (macOS CoreAudio AUHAL, audio_coreaudio.m)
// now registers into the registry below and drives nh_audio_device_consume from
// its render callback - the engine's first C-side device thread (O-7). This TU
// gained the dedicated ring lock + atomic consumption counters for that path;
// the null backend is unchanged (still silent, still no consumer thread).
//
// Error-code doctrine (D3, fail-closed, never traps): every failure path
// returns a non-zero code diagnosable via the monotonic counters; nothing
// here ever crashes or aborts.
//
// Q-7 scalar-width verification (blood 0.0.28, pinned toolchain): the Blood
// bindings map u32<->uint32_t, u64<->uint64_t (param AND return, incl. values
// above 2^32 and u64::MAX), i32<->int, f32 buffers<->const float*/float*, and
// std.ffi.CStr<->const char*. Verified empirically with a standalone probe
// package (echo/sum/push-shaped functions round-tripping boundary widths)
// BEFORE these bindings froze; the reference pattern in host.blood is the
// existing nh_gamepad_axes / nh3d_compute_skin_uv1_3d (uint64_t nv) pair.
//
// Locking (W2-updated): TWO locks. The global mutex/SRWLOCK g_lock guards the
// device state machine, capture tap, push-side counters and registry. A
// SECOND dedicated ring lock guards ONLY the SPSC ring's head/tail/count
// mutations, and is the ONLY lock the W2+ device-thread consumption path
// (nh_audio_device_consume) may take - never g_lock. That separation is the
// deadlock-class fix: the control thread holds g_lock across a backend close
// (AudioOutputUnitStop waits for an in-flight render callback), so a callback
// that ever waited on g_lock would deadlock; the ring lock is held only for
// the bounded memcpy inside ring pop/push, so Stop always completes. Lock
// order is always g_lock -> ring lock, never the reverse. The consumption
// counters (frames_played, underruns) gain a concurrent writer in W2 and are
// accessed atomically everywhere (device-side increments AND diagnostic
// loads). Condvar wakeup remains unnecessary: the device thread is pull-driven
// by the platform's own real-time callback (CoreAudio AUHAL render proc).

#ifndef NH_AUDIO_COMMON_H
#define NH_AUDIO_COMMON_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

// ---- Error codes (public surface) ----------------------------------------
// nh_audio_open: 0 = success; 1 = refusal (bad params, duplicate open,
// unknown backend, or NULL/empty backend name in W1 where no platform default
// exists yet - D7 forbids a silent fallback to "null"); negative = platform
// error propagated from the backend's open.
// nh_audio_push: >= 0 = frames ACCEPTED (a short return means ring pressure:
// drop-newest fired, D2); -1 = refused (no device open); -2 = capture-tap cap
// refusal (null backend only, Q-6: the push would overflow the 1<<24-frame
// capture ceiling); -3 = bad argument (NULL samples with n > 0); -4 = capture
// buffer allocation failure (refuse closed, process stays silent).
// nh_audio_captured: >= 0 = frames copied; -1 (as uint64_t: UINT64_MAX) =
// refused (no device open, non-null backend, or NULL dst with max > 0).

// ---- Public FFI surface (spec section 4, the durable contract) -----------

// Open the global device (D3: one device per process; fail-closed).
// sr = sample rate (e.g. 48000; 0 is refused); channels MUST be 1 in v1 (D4);
// buf_frames = preferred ring/device buffer size (0 = default 16384 frames;
// values above 1<<24 are refused; non-power-of-two rounds UP to the next
// power of two, D2); backend = name string ("null" always available; NULL/
// empty = platform default, which in W1 does not exist and is refused with 1).
// A fresh successful open ZEROES all monotonic counters (spec section 4).
int nh_audio_open(uint32_t sr, uint32_t channels, uint32_t buf_frames,
                  const char *backend);

// Push n mono f32 frames; the ring COPIES synchronously (spec section 2.5.2:
// Blood buffers free after last use, so the ring owns its memory outright).
// Overflow policy: drop-NEWEST - the ring accepts min(n, free) frames and the
// OVERUNNED suffix is discarded; the monotonic `overruns` counter increments
// by ONE EVENT per push call that dropped at least one frame (bounded latency,
// deterministic accounting, D2). n == 0 is a no-op returning 0.
int nh_audio_push(const float *samples, uint64_t n);

// Stop the device thread (none in W1), drain, free. Idempotent: closing a
// closed device is a no-op. Counters stay READABLE after close (frozen at
// their close values); a fresh open zeroes them again. device_sr reads 0 once
// closed.
void nh_audio_close(void);

// Diagnostics (all monotonic u64 since open; zeroed by a fresh open):
int      nh_audio_is_open(void);        // 1/0
uint64_t nh_audio_frames_pushed(void);  // frames accepted into the ring
uint64_t nh_audio_frames_played(void);  // frames consumed by the device (null backend: always 0 in W1)
uint64_t nh_audio_underruns(void);      // device-thread empty-ring events (W1: 0 - no consumer thread yet)
uint64_t nh_audio_overruns(void);       // push-side drop-newest EVENTS (one per dropping push call)
uint32_t nh_audio_device_sr(void);      // actual device rate (0 when closed)

// Null-backend capture tap (TEST SURFACE, spec section 5): records every
// frame ACCEPTED into the ring, in order, into a grow buffer capped at
// NH_AUDIO_CAPTURE_CAP (1<<24 frames, 64 MB f32; Q-6). Reads forward from an
// internal cursor (calls are resumable slices); returns frames copied
// (min(remaining, max)). Refused (-1) on a non-null backend or when closed.
// A push whose full n would exceed the capture ceiling is refused wholesale
// with -2 from nh_audio_push (fail-closed, atomic: no partial recording).
uint64_t nh_audio_captured(float *dst, uint64_t max);

// TEST SURFACE (Layer-1 harness ONLY; not an FFI symbol): drains up to max
// frames from the LIVE ring into dst (exact-silence zero-fill on short reads,
// same semantics as nh_audio_ring_pop). Counter-neutral: does NOT move
// frames_played/underruns (W1 pins the null backend's consumption counters at
// 0; W2's device thread owns the real accounting). Refused (UINT64_MAX) when
// closed. This is how Layer 1 simulates a consumer without any thread.
uint64_t nh_audio_test_drain(float *dst, uint64_t max);

// ---- Production consumption entry (W2+ device threads) --------------------

// Drain up to max frames from the LIVE ring into dst for a real device
// callback thread (W2+: the CoreAudio AUHAL render callback IS the C-owned
// consumer thread, D1/D9/O-7). Semantics identical to nh_audio_ring_pop
// (short reads zero-fill the remainder with EXACT silence, D2), but this is
// the PRODUCTION path: it moves frames_played (+take) and underruns (+one
// event per short pop) ATOMICALLY, because the caller runs on the device
// thread CONCURRENTLY with the control thread.
//
// Locking contract (the W2 deadlock-class fix): takes ONLY the dedicated
// ring lock - NEVER g_lock. Never blocks on anything the control thread can
// hold across a backend stop, never allocates. Safe to call from a
// real-time audio callback.
// Refused (UINT64_MAX) when the device is closed or dst/max are invalid.
uint64_t nh_audio_device_consume(float *dst, uint64_t max);

// ---- Backend registry (D7 explicit selection; Q-8 reserved names) --------

typedef struct NhAudioBackend {
    const char *name;                                  // unique, non-empty; "null" is RESERVED
    int (*open)(uint32_t sr, uint32_t buf_frames);     // 0 = ok; negative = platform error
    void (*close)(void);                               // stop/drain/free the backend side
    // W2+ extends this vtable (consume callback, thread handle, ...) behind
    // the same registry; additions are source-compatible because every TU
    // recompiles together.
} NhAudioBackend;

// Register a platform backend (W2-W5 plug-in path). Returns 0 on success, 1
// on refusal: NULL/incomplete descriptor, empty name, the RESERVED name
// "null" (Q-8: a platform backend may never claim it), a duplicate name, or
// the registry full (NH_AUDIO_BACKEND_MAX slots).
int nh_audio_backend_register(const NhAudioBackend *backend);

// Look up a backend by name. "null" is built-in and ALWAYS found on every
// platform (D7). NULL/unknown name -> NULL.
const NhAudioBackend *nh_audio_backend_find(const char *name);

// Platform-default hook (D7): W2+ sets this during host init so a NULL backend
// name in nh_audio_open resolves to the real platform backend. W1 leaves it
// NULL, which makes NULL/empty backend names refuse closed with code 1 (never
// a silent fallback to "null" - CI must not mask device regressions).
void nh_audio_set_platform_default(const NhAudioBackend *backend);

// ---- Internal ring API (exposed for the Layer-1 harness ONLY) ------------
// These are NOT FFI symbols (absent from ffi.symbols); they exist so
// test_audio.c can unit-pin the ring bit-exactly - including the underrun
// zero-fill path - WITHOUT any backend thread (spec section 5 Layer 1).
// Production consumption in W2+ goes through the device thread's drain.

#define NH_AUDIO_RING_DEFAULT 16384u  // ~341 ms @ 48 kHz (D2/Q-1)
#define NH_AUDIO_RING_MAX     (1u << 24)
#define NH_AUDIO_CAPTURE_CAP  (1u << 24)  // Q-6: 64 MB f32 ceiling

typedef struct NhAudioRing {
    float    *buf;      // capacity frames, power of two
    uint32_t  cap;      // capacity (frames)
    uint32_t  mask;     // cap - 1
    uint32_t  head;     // consumer read index
    uint32_t  tail;     // producer write index
    uint64_t  count;    // frames currently stored
} NhAudioRing;

// capacity MUST be a power of two >= 1. Returns 0 on success, 1 on a bad
// capacity or allocation failure.
int  nh_audio_ring_init(NhAudioRing *r, uint32_t capacity);
void nh_audio_ring_free(NhAudioRing *r);
uint32_t nh_audio_ring_capacity(const NhAudioRing *r);
uint64_t nh_audio_ring_count(const NhAudioRing *r);

// Producer side: copies min(n, free) frames from src (drop-newest on
// overflow). *overrun_events receives +1 exactly when at least one frame was
// dropped by THIS call. Returns frames accepted.
uint64_t nh_audio_ring_push(NhAudioRing *r, const float *src, uint64_t n,
                            uint64_t *overrun_events);

// Consumer side: copies min(count, max) frames to dst; when count < max the
// REMAINDER of dst is zero-filled with EXACT silence (D2 underrun semantics)
// and *underrun_events receives +1 for this call. Returns frames copied from
// the ring (never counts the zero-fill).
uint64_t nh_audio_ring_pop(NhAudioRing *r, float *dst, uint64_t max,
                           uint64_t *underrun_events);

#ifdef __cplusplus
}
#endif

#endif /* NH_AUDIO_COMMON_H */
