// audio_common.c - HOST-COMPLETION arc 1 wave W1: the audio device-playback
// FOUNDATION (r212 design spec docs/design-spec-audio-device-playback-r212.md).
// See audio_common.h for the full contract, error-code doctrine and the
// locked decisions this TU implements (D2 ring semantics, D3 fail-closed
// single device, D7 explicit backend selection, D8 wgpu-free shared TU,
// Q-6 capture cap, Q-8 reserved backend name).
//
// W1/W2 STATE: the W1 contract (headless-proven, silent null backend) is
// unchanged; W2 adds the PRODUCTION consumption path (nh_audio_device_consume,
// below) plus the dedicated ring lock and atomic consumption counters that the
// first real device thread (macOS CoreAudio AUHAL render callback, in
// audio_coreaudio.m) drives against this same registry + ring. The null
// backend still has NO consumer thread (frames_played stays 0 on "null").
//
// Portability: plain C11, zero webgpu dependency. Locking uses SRWLOCK on
// Windows and pthread_mutex elsewhere; both are statically initializable, so
// no init function is required and the TU links on all three platform Links
// (global ffi.symbols forces simultaneous availability - defect O-8).

#include "audio_common.h"

#include <stdlib.h>
#include <string.h>

#if defined(_WIN32)
#include <windows.h>
typedef SRWLOCK NhAudioLock;
#define NH_LOCK_INIT SRWLOCK_INIT
static void nh_lock(NhAudioLock *l) { AcquireSRWLockExclusive(l); }
static void nh_unlock(NhAudioLock *l) { ReleaseSRWLockExclusive(l); }
#else
#include <pthread.h>
typedef pthread_mutex_t NhAudioLock;
#define NH_LOCK_INIT PTHREAD_MUTEX_INITIALIZER
static void nh_lock(NhAudioLock *l) { pthread_mutex_lock(l); }
static void nh_unlock(NhAudioLock *l) { pthread_mutex_unlock(l); }
#endif

#define NH_AUDIO_BACKEND_MAX 16

// The single global lock guarding ALL state in this TU (device state, ring,
// capture tap, counters, registry, platform-default hook). Declared first so
// every function below - including the registry hooks - can take it.
static NhAudioLock g_lock = NH_LOCK_INIT;

// The SECOND, dedicated lock guarding ONLY the SPSC ring's head/tail/count
// mutations (W2). The device-thread consumption path (nh_audio_device_consume)
// takes THIS lock and NEVER g_lock: the control thread holds g_lock across a
// backend close (the platform stop call waits for an in-flight render
// callback), so a callback waiting on g_lock would be a lock-order deadlock.
// Lock order everywhere: g_lock -> g_ring_lock, never the reverse. Held only
// for the bounded memcpy inside ring push/pop, so a platform stop always
// completes. Statically initializable like g_lock (no init function).
static NhAudioLock g_ring_lock = NH_LOCK_INIT;

// Counter RMW/load helpers (W2): frames_played and underruns gain a concurrent
// writer - the device thread via nh_audio_device_consume - so they use atomic
// access on BOTH sides (device-side increments here; diagnostic loads below).
// __atomic builtins cover GCC/Clang (every non-Windows link); Interlocked covers
// MSVC, which has no <stdatomic.h>. Aligned u64 slots; RELAXED suffices - the
// counters are monotonic diagnostics, never ordering-critical state.
static void nh_ctr_add(uint64_t *slot, uint64_t delta) {
#if defined(_WIN32)
    InterlockedExchangeAdd64((volatile LONG64 *)slot, (LONG64)delta);
#else
    __atomic_fetch_add(slot, delta, __ATOMIC_RELAXED);
#endif
}

static uint64_t nh_ctr_load(const uint64_t *slot) {
#if defined(_WIN32)
    return (uint64_t)InterlockedCompareExchange64((volatile LONG64 *)slot, 0, 0);
#else
    return __atomic_load_n(slot, __ATOMIC_RELAXED);
#endif
}

// Public push refusal codes (negative = failure; see header doctrine).
#define NH_PUSH_ERR_NOT_OPEN (-1)
#define NH_PUSH_ERR_CAP_FULL (-2)
#define NH_PUSH_ERR_BAD_ARG  (-3)
#define NH_PUSH_ERR_NOMEM    (-4)

// ---- SPSC ring (D2) -------------------------------------------------------

int nh_audio_ring_init(NhAudioRing *r, uint32_t capacity) {
    if (!r || capacity == 0u || (capacity & (capacity - 1u)) != 0u) return 1;
    r->buf = (float *)calloc(capacity, sizeof(float));
    if (!r->buf) return 1;
    r->cap = capacity;
    r->mask = capacity - 1u;
    r->head = 0u;
    r->tail = 0u;
    r->count = 0u;
    return 0;
}

void nh_audio_ring_free(NhAudioRing *r) {
    if (!r) return;
    free(r->buf);
    r->buf = NULL;
    r->cap = 0u;
    r->mask = 0u;
    r->head = 0u;
    r->tail = 0u;
    r->count = 0u;
}

uint32_t nh_audio_ring_capacity(const NhAudioRing *r) { return r ? r->cap : 0u; }
uint64_t nh_audio_ring_count(const NhAudioRing *r) { return r ? r->count : 0u; }

uint64_t nh_audio_ring_push(NhAudioRing *r, const float *src, uint64_t n,
                            uint64_t *overrun_events) {
    if (!r || !r->buf || n == 0u) return 0u;
    if (!src) return 0u;
    nh_lock(&g_ring_lock); // producer side of the SPSC pair (W2: may race the device thread)
    uint64_t free_slots = (uint64_t)r->cap - r->count;
    uint64_t acc = (n < free_slots) ? n : free_slots; // drop-NEWEST (D2)
    if (acc < n && overrun_events) *overrun_events += 1u; // one EVENT per dropping call
    if (acc == 0u) { nh_unlock(&g_ring_lock); return 0u; }
    // Copy in at most two segments (ring wrap at the tail).
    uint64_t seg1 = (uint64_t)(r->cap - r->tail);
    if (seg1 > acc) seg1 = acc;
    memcpy(r->buf + r->tail, src, (size_t)seg1 * sizeof(float));
    if (acc > seg1) {
        memcpy(r->buf, src + seg1, (size_t)(acc - seg1) * sizeof(float));
    }
    r->tail = (r->tail + (uint32_t)acc) & r->mask;
    r->count += acc;
    nh_unlock(&g_ring_lock);
    return acc;
}

uint64_t nh_audio_ring_pop(NhAudioRing *r, float *dst, uint64_t max,
                           uint64_t *underrun_events) {
    if (!r || !r->buf || max == 0u) return 0u;
    if (!dst) return 0u;
    nh_lock(&g_ring_lock); // consumer side of the SPSC pair (W2: the device thread)
    uint64_t take = (r->count < max) ? r->count : max;
    if (take > 0u) {
        // Copy out at most two segments (ring wrap at the head).
        uint64_t seg1 = (uint64_t)(r->cap - r->head);
        if (seg1 > take) seg1 = take;
        memcpy(dst, r->buf + r->head, (size_t)seg1 * sizeof(float));
        if (take > seg1) {
            memcpy(dst + seg1, r->buf, (size_t)(take - seg1) * sizeof(float));
        }
        r->head = (r->head + (uint32_t)take) & r->mask;
        r->count -= take;
    }
    if (take < max) {
        // Underrun: EXACT silence for the remainder (D2), never a stall.
        memset(dst + take, 0, (size_t)(max - take) * sizeof(float));
        if (underrun_events) *underrun_events += 1u;
    }
    nh_unlock(&g_ring_lock);
    return take;
}

// ---- Null backend (D7: always available on every platform) ----------------

static int nh_audio_null_open(uint32_t sr, uint32_t buf_frames) {
    (void)sr;
    (void)buf_frames;
    // W1: the null backend owns no device and spawns no thread; the ring +
    // capture tap (managed by the state machine below) ARE the backend.
    return 0;
}

static void nh_audio_null_close(void) {
    // Nothing to stop/drain/free on the backend side.
}

static const NhAudioBackend g_null_backend = {
    "null",
    nh_audio_null_open,
    nh_audio_null_close
};

// ---- Backend registry (D7/Q-8) --------------------------------------------

static const NhAudioBackend *g_registry[NH_AUDIO_BACKEND_MAX];
static int g_registry_count = 0;
static const NhAudioBackend *g_platform_default = NULL; // W1: NULL -> refuse closed

const NhAudioBackend *nh_audio_backend_find(const char *name) {
    if (!name) return NULL;
    if (strcmp(name, "null") == 0) return &g_null_backend; // built-in, always found
    int i;
    for (i = 0; i < g_registry_count; i++) {
        if (g_registry[i] && strcmp(g_registry[i]->name, name) == 0) {
            return g_registry[i];
        }
    }
    return NULL;
}

int nh_audio_backend_register(const NhAudioBackend *backend) {
    if (!backend || !backend->name || backend->name[0] == '\0') return 1;
    if (!backend->open || !backend->close) return 1;
    if (strcmp(backend->name, "null") == 0) return 1; // RESERVED (Q-8)
    int i;
    for (i = 0; i < g_registry_count; i++) {
        if (g_registry[i] && strcmp(g_registry[i]->name, backend->name) == 0) {
            return 1; // duplicate name refused
        }
    }
    if (g_registry_count >= NH_AUDIO_BACKEND_MAX) return 1;
    g_registry[g_registry_count++] = backend;
    return 0;
}

void nh_audio_set_platform_default(const NhAudioBackend *backend) {
    // Registry-adjacent hook; guarded like everything else for W2 thread safety.
    nh_lock(&g_lock);
    g_platform_default = backend;
    nh_unlock(&g_lock);
}

// ---- Global single-device state machine (D3) ------------------------------

typedef struct {
    int      open;
    const NhAudioBackend *backend;
    uint32_t device_sr;
    // Monotonic u64 counters: frozen at close, readable after close,
    // zeroed by a fresh successful open (spec section 4).
    uint64_t frames_pushed;
    uint64_t frames_played;  // null backend: always 0 in W1 (no consumer thread)
    uint64_t underruns;      // events; moved only via direct ring tests in W1
    uint64_t overruns;       // drop-newest EVENTS (one per dropping push call)
    NhAudioRing ring;
    int      ring_live;
    // Capture tap (null backend only): grow buffer, forward cursor.
    float    *cap_buf;
    uint64_t  cap_count;   // frames recorded so far
    uint64_t  cap_cursor;  // frames already read back
    uint64_t  cap_alloc;   // allocated frames (power-of-two growth from 256)
    int       cap_live;
} NhAudioState;

static NhAudioState g_a;

static uint32_t nh_audio_next_pow2(uint32_t v) {
    uint32_t p = 1u;
    while (p < v) {
        if (p > 0x40000000u) return 0u; // overflow guard (v <= 1<<24 here anyway)
        p <<= 1;
    }
    return p;
}

// Tear down everything an open allocated; leaves counters FROZEN (readable)
// unless zero_counters says this is a fresh-open reset. Caller holds g_lock.
static void nh_audio_teardown(int zero_counters) {
    if (g_a.backend && g_a.backend->close) g_a.backend->close();
    if (g_a.ring_live) {
        nh_audio_ring_free(&g_a.ring);
        g_a.ring_live = 0;
    }
    if (g_a.cap_buf) {
        free(g_a.cap_buf);
        g_a.cap_buf = NULL;
    }
    g_a.cap_count = 0u;
    g_a.cap_cursor = 0u;
    g_a.cap_alloc = 0u;
    g_a.cap_live = 0;
    g_a.open = 0;
    g_a.backend = NULL;
    g_a.device_sr = 0u;
    if (zero_counters) {
        g_a.frames_pushed = 0u;
        g_a.frames_played = 0u;
        g_a.underruns = 0u;
        g_a.overruns = 0u;
    }
}

int nh_audio_open(uint32_t sr, uint32_t channels, uint32_t buf_frames,
                  const char *backend) {
    nh_lock(&g_lock);
    if (g_a.open) { nh_unlock(&g_lock); return 1; }          // duplicate open (D3)
    if (channels != 1u) { nh_unlock(&g_lock); return 1; }    // mono end-to-end (D4)
    if (sr == 0u) { nh_unlock(&g_lock); return 1; }

    // D7: explicit backend selection. NULL/empty = platform default; in W1 no
    // platform default exists, so this REFUSES CLOSED with 1 - never a silent
    // fallback to "null" (CI must not mask device regressions).
    const NhAudioBackend *b = NULL;
    if (!backend || backend[0] == '\0') {
        b = g_platform_default;
        if (!b) { nh_unlock(&g_lock); return 1; }
    } else {
        b = nh_audio_backend_find(backend);
        if (!b) { nh_unlock(&g_lock); return 1; }
    }

    uint32_t cap = buf_frames;
    if (cap == 0u) cap = NH_AUDIO_RING_DEFAULT;
    if (cap > NH_AUDIO_RING_MAX) { nh_unlock(&g_lock); return 1; }
    cap = nh_audio_next_pow2(cap);
    if (cap == 0u) { nh_unlock(&g_lock); return 1; }

    // Internal capture state resets here; the four DIAGNOSTIC counters are
    // zeroed only once the open has fully SUCCEEDED below (spec section 4:
    // "zeroed by a fresh open" - a refused open must not disturb them).
    g_a.cap_count = 0u;
    g_a.cap_cursor = 0u;

    if (nh_audio_ring_init(&g_a.ring, cap)) { nh_unlock(&g_lock); return 1; }
    g_a.ring_live = 1;

    // Capture tap: null backend only. The buffer allocates LAZILY on the
    // first push (grow-on-demand below, bounded by the Q-6 ceiling), so an
    // open never fails on capture allocation.
    g_a.cap_live = (strcmp(b->name, "null") == 0);

    int rc = b->open(sr, cap);
    if (rc != 0) {
        nh_audio_teardown(0); // backend refused: leave counters untouched, stay closed
        nh_unlock(&g_lock);
        return rc;            // negative platform errors propagate; refusals stay 1
    }

    // Full success: NOW zero every monotonic counter (spec section 4).
    g_a.frames_pushed = 0u;
    g_a.frames_played = 0u;
    g_a.underruns = 0u;
    g_a.overruns = 0u;
    g_a.open = 1;
    g_a.backend = b;
    g_a.device_sr = sr;
    nh_unlock(&g_lock);
    return 0;
}

int nh_audio_push(const float *samples, uint64_t n) {
    nh_lock(&g_lock);
    if (!g_a.open) { nh_unlock(&g_lock); return NH_PUSH_ERR_NOT_OPEN; }
    if (n == 0u) { nh_unlock(&g_lock); return 0; } // no-op (spec section 4)
    if (!samples) { nh_unlock(&g_lock); return NH_PUSH_ERR_BAD_ARG; }
    // Q-6 capture ceiling: refuse WHOLESALE (atomic, fail-closed) when the
    // full request would overflow the 1<<24-frame capture buffer. SUBTRACTION
    // form, deliberately: cap_count + n could WRAP in u64 for a pathological
    // n (>= 2^64 - cap_count), slipping past an addition-form check and
    // overflowing the capture heap buffer below. cap_count <= CAP always, so
    // the subtraction cannot underflow.
    if (g_a.cap_live && n > NH_AUDIO_CAPTURE_CAP - g_a.cap_count) {
        nh_unlock(&g_lock);
        return NH_PUSH_ERR_CAP_FULL;
    }
    // Grow the capture buffer BEFORE any mutation so a failed allocation
    // cannot leave a half-recorded push behind. The wholesale pre-check above
    // bounds the growth at NH_AUDIO_CAPTURE_CAP, so the doubling loop always
    // terminates; only an OOM can fail it (refuse closed, stay silent).
    if (g_a.cap_live && g_a.cap_count + n > g_a.cap_alloc) {
        uint64_t want = g_a.cap_count + n;
        uint64_t na = g_a.cap_alloc ? g_a.cap_alloc : 256u;
        while (na < want) na <<= 1;
        float *nb = (float *)realloc(g_a.cap_buf, (size_t)na * sizeof(float));
        if (!nb) { nh_unlock(&g_lock); return NH_PUSH_ERR_NOMEM; }
        g_a.cap_buf = nb;
        g_a.cap_alloc = na;
    }
    uint64_t ov_events = 0u;
    uint64_t acc = nh_audio_ring_push(&g_a.ring, samples, n, &ov_events);
    if (acc < n) g_a.overruns += 1u; // drop-newest EVENT accounting (D2)
    if (g_a.cap_live && acc > 0u) {
        // Record the ACCEPTED prefix in order (the frames the device will see).
        memcpy(g_a.cap_buf + g_a.cap_count, samples, (size_t)acc * sizeof(float));
        g_a.cap_count += acc;
    }
    g_a.frames_pushed += acc;
    nh_unlock(&g_lock);
    return (int)acc; // ring cap <= 1<<24 < INT_MAX, so the cast is safe
}

void nh_audio_close(void) {
    nh_lock(&g_lock);
    if (!g_a.open) { nh_unlock(&g_lock); return; } // idempotent (spec section 4)
    // Counters stay READABLE after close (frozen); a fresh open zeroes them.
    nh_audio_teardown(0);
    nh_unlock(&g_lock);
}

int nh_audio_is_open(void) {
    nh_lock(&g_lock);
    int v = g_a.open;
    nh_unlock(&g_lock);
    return v;
}

uint64_t nh_audio_frames_pushed(void) {
    nh_lock(&g_lock);
    uint64_t v = g_a.frames_pushed;
    nh_unlock(&g_lock);
    return v;
}

uint64_t nh_audio_frames_played(void) {
    // Atomic load (W2): the device thread increments this concurrently.
    return nh_ctr_load(&g_a.frames_played);
}

uint64_t nh_audio_underruns(void) {
    // Atomic load (W2): the device thread increments this concurrently.
    return nh_ctr_load(&g_a.underruns);
}

uint64_t nh_audio_overruns(void) {
    nh_lock(&g_lock);
    uint64_t v = g_a.overruns;
    nh_unlock(&g_lock);
    return v;
}

uint32_t nh_audio_device_sr(void) {
    nh_lock(&g_lock);
    uint32_t v = g_a.device_sr;
    nh_unlock(&g_lock);
    return v;
}

// TEST SURFACE (Layer-1 harness, spec section 5): drains up to max frames
// from the LIVE ring into dst (same exact-silence zero-fill semantics as
// nh_audio_ring_pop). Counter-NEUTRAL by design: it does not move
// frames_played/underruns, because W1 pins the null backend's public
// consumption counters at 0; W2's real device thread owns that accounting.
// Refused (UINT64_MAX) when closed or with NULL dst / max > 0.
uint64_t nh_audio_test_drain(float *dst, uint64_t max) {
    nh_lock(&g_lock);
    if (!g_a.open || !g_a.ring_live) { nh_unlock(&g_lock); return (uint64_t)-1; }
    if (max == 0u) { nh_unlock(&g_lock); return 0u; }
    if (!dst) { nh_unlock(&g_lock); return (uint64_t)-1; }
    uint64_t ev = 0u;
    uint64_t t = nh_audio_ring_pop(&g_a.ring, dst, max, &ev);
    nh_unlock(&g_lock);
    return t;
}

// PRODUCTION consumption entry (W2+, see header): called from the platform
// device callback thread (CoreAudio AUHAL render proc). Takes ONLY the ring
// lock (inside ring_pop) - never g_lock - and updates the consumption
// counters atomically. The ring_live read is benign-unlocked by construction:
// teardown sets it to 0 only AFTER the backend close stopped the device
// thread, so a live callback always observes 1 while it may run.
uint64_t nh_audio_device_consume(float *dst, uint64_t max) {
    if (!dst || max == 0u) return 0u;
    if (!g_a.ring_live) return (uint64_t)-1;
    uint64_t ev = 0u;
    uint64_t take = nh_audio_ring_pop(&g_a.ring, dst, max, &ev);
    if (take > 0u) nh_ctr_add(&g_a.frames_played, take);
    if (ev > 0u) nh_ctr_add(&g_a.underruns, ev);
    return take;
}

uint64_t nh_audio_captured(float *dst, uint64_t max) {
    nh_lock(&g_lock);
    if (!g_a.open || !g_a.cap_live) { nh_unlock(&g_lock); return (uint64_t)-1; }
    if (max == 0u) { nh_unlock(&g_lock); return 0u; }
    if (!dst) { nh_unlock(&g_lock); return (uint64_t)-1; }
    uint64_t avail = g_a.cap_count - g_a.cap_cursor;
    uint64_t take = (avail < max) ? avail : max;
    if (take > 0u) {
        memcpy(dst, g_a.cap_buf + g_a.cap_cursor, (size_t)take * sizeof(float));
        g_a.cap_cursor += take; // cursor persists across calls (resumable slices)
    }
    nh_unlock(&g_lock);
    return take;
}
