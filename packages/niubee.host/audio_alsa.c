// audio_alsa.c - HOST-COMPLETION arc 1 wave W3: the Linux ALSA backend
// (r212 design spec docs/design-spec-audio-device-playback-r212.md section 6
// W3). B2 leaves "device playback exists on one platform (macOS)" for "two
// platforms (macOS + Linux)" after this TU lands; O-1's STREAMED-audio silence
// class is retired here (the nh_play one-shot WAV path stays stubbed - a
// separate future slice).
//
// Architecture (locked decisions D1/D2/D3/D7/D9, W2 precedent):
//   - The ALSA write loop IS the C-owned consumer thread (D1/D9), analogous to
//     W2's AUHAL render callback: a pthread spawned at open, joined at close,
//     draining the W1 SPSC ring via nh_audio_device_consume (audio_common.c),
//     which takes ONLY the dedicated ring lock - never the control-thread
//     state lock - so it can never deadlock against open/close (the W2
//     two-lock design, extended unchanged to ALSA).
//   - Wire format: S16_LE mono (spec :178 allows S16_LE or FLOAT; S16_LE is
//     universally supported by every ALSA plugin chain, and the f32->s16
//     conversion happens HERE with explicit clamp/round/NaN-to-silence, so no
//     dependency on the optional FLOAT-format plugins). soft_resample=1 in
//     snd_pcm_set_params lets the plugin layer handle any rate mismatch the
//     caller declares (D5 has no resampler of its own).
//   - Registration happens in a load-time constructor (binary load, before any
//     FFI call can reach the registry): the "alsa" backend registers into the
//     W1 registry AND becomes the LINUX platform default, so
//     nh_audio_open(..., .None) resolves to it on Linux (D7). macOS/Windows do
//     NOT compile this TU (package.blood linux Link only), so their platform
//     defaults are untouched - W2's coreaudio default on macOS stands, Windows
//     stays NULL-refusing until W4.
//   - Fail-closed (D3): every failure path returns a negative code;
//     nh_audio_open propagates it, the game CONTINUES SILENT, nothing traps.
//     No libasound, no sound card, no writable device: all fail closed.
//
// LINKAGE DECISION - dlopen, NOT a link-time -lasound (W3 CI-safety choice):
//   This TU includes NO <alsa/asoundlib.h> and the linux Link adds NO
//   "asound" lib. Instead the ~9 public snd_pcm_* functions are resolved at
//   RUNTIME via dlopen("libasound.so.2")/dlsym. Reasoning:
//     1. CI header availability is uncertain: the ubuntu runner may lack
//        libasound2-dev (the bench job already has to install libx11-dev
//        explicitly, so headers are NOT guaranteed). A direct #include +
//        -lasound would break the CI build wherever the dev package is absent.
//     2. dlopen removes BOTH the header and the link-time dependency: the
//        backend compiles and links everywhere, and degrades gracefully at
//        runtime (open returns -2, process stays silent) when libasound is
//        absent - which is itself a pinned fail-closed path (D3).
//     3. Bonus: with no Linux-only headers, this TU COMPILES ON ANY PLATFORM,
//        so test_audio_alsa.c can run its fail-closed battery locally on the
//        macOS dev box (dlopen fails there -> the refused-open path executes
//        for real), not only on CI/Linux.
//   Cost accepted: the ALSA signatures below are declared by hand. They are
//   the alsa-lib public C API (pcm.h), frozen since the 1.0.x era; the three
//   enum values used (STREAM_PLAYBACK=0, FORMAT_S16_LE=2,
//   ACCESS_RW_INTERLEAVED=3) are ABI-stable documented constants.
//
// Verification status (HONEST, macOS arm64 dev box):
//   - LOCALLY VERIFIED HERE: compiles warning-clean under
//     -std=c11 -Wall -Wextra -Werror; the registry integration, the
//     fail-closed refusal battery, and the null-backend coexistence pins all
//     EXECUTE for real in test_audio_alsa.c (dlopen("libasound.so.2") fails on
//     macOS, so the refused-open path is exercised, not simulated).
//   - DEFERRED TO CI (ubuntu runner): gcc compile-validation of this TU via
//     the bench job's linux Link build + the test job's harness step.
//   - DEFERRED TO A LINUX AUDIO MACHINE: the actual snd_pcm write loop against
//     a real device (Layer 3: audible tone, frames_played advancing,
//     underruns==0 window, null-parity). This Mac has no Linux audio
//     environment; those pins are reported as deferred, never claimed.
//
// Threading notes (D9): one producer (game thread, nh_audio_push), one
// consumer (this TU's write thread). The stop flag is an atomic int (__atomic
// builtins, the audio_common.c house style - no <stdatomic.h> dependency).
// Staging buffers are static and touched ONLY by the write thread (single
// consumer by construction). Close sequence: signal stop, JOIN (the thread
// only ever waits on the ring lock, never g_lock, so the join always
// completes while the state machine holds g_lock), then drain + close the
// pcm handle - the spec's "signal, join, drain, free" verbatim.

// glibc hides POSIX/GNU declarations (notably nanosleep) under -std=c11
// strict ANSI; expose them on Linux only. macOS/clang already exposes them
// by default, and the W3 harness must compile warning-clean under -Werror on
// both toolchains (CI gcc caught this; the clang dev box did not).
#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE
#endif

#include <dlfcn.h>
#include <errno.h>
#include <inttypes.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

#include "audio_common.h"

// ---- Hand-declared ALSA ABI surface (dlopen-resolved; see header note) -----

typedef long nh_pcm_sframes_t;           // snd_pcm_sframes_t (LP64: long)
typedef unsigned long nh_pcm_uframes_t;  // snd_pcm_uframes_t (LP64: unsigned long)
typedef struct _snd_pcm nh_pcm_t;        // opaque snd_pcm_t

// ABI-stable public enum values (alsa-lib pcm.h; frozen since 1.0.x):
#define NH_ALSA_STREAM_PLAYBACK       0  // SND_PCM_STREAM_PLAYBACK
#define NH_ALSA_FORMAT_S16_LE         2  // SND_PCM_FORMAT_S16_LE
#define NH_ALSA_ACCESS_RW_INTERLEAVED 3  // SND_PCM_ACCESS_RW_INTERLEAVED

typedef int  (*fn_pcm_open_t)(nh_pcm_t **pcm, const char *name, int stream, int mode);
typedef int  (*fn_pcm_close_t)(nh_pcm_t *pcm);
typedef int  (*fn_pcm_set_params_t)(nh_pcm_t *pcm, int format, int access,
                                    unsigned int channels, unsigned int rate,
                                    unsigned int buffer_usec, int soft_resample,
                                    unsigned int latency);
typedef int  (*fn_pcm_recover_t)(nh_pcm_t *pcm, int err, int silent);
typedef int  (*fn_pcm_drain_t)(nh_pcm_t *pcm);
typedef nh_pcm_sframes_t (*fn_pcm_writei_t)(nh_pcm_t *pcm, const void *buffer,
                                            nh_pcm_uframes_t size);
typedef const char *(*fn_strerror_t)(int errnum);

// The resolved library surface. All fields NULL until nh_alsa_lib_load()
// succeeds; the backend never dereferences a NULL entry (load is all-or-nothing
// and gates every use). NOTE: snd_pcm_prepare is deliberately NOT resolved -
// snd_pcm_set_params prepares internally, and snd_pcm_recover re-prepares
// after an EPIPE/XRUN, so no call site needs it (smaller dlsym failure
// surface).
static struct {
    void *handle;
    fn_pcm_open_t   open;
    fn_pcm_close_t  close;
    fn_pcm_set_params_t set_params;
    fn_pcm_recover_t recover;
    fn_pcm_drain_t   drain;
    fn_pcm_writei_t  writei;
    fn_strerror_t    strerror;
} g_alsa = {0};

// Resolve one symbol or fail the whole load (a partial surface is useless:
// fail closed rather than discover a NULL mid-stream). The casts are the
// universal dlsym pattern; signatures above mirror alsa-lib pcm.h exactly.
static int nh_alsa_sym(void **out, const char *name) {
    void *p = dlsym(g_alsa.handle, name);
    if (!p) return -1;
    *out = p;
    return 0;
}

// Load libasound at runtime. Returns 0 on success; -1 when the library or any
// required symbol is absent (the fail-closed no-libasound path, D3). Called
// once per open attempt; a previously loaded handle is kept for the process
// life (dlclose would risk a live pcm handle; the library is tiny and the
// process is short-lived by game convention).
static int nh_alsa_lib_load(void) {
    if (g_alsa.handle) return 0; // already loaded
    void *h = dlopen("libasound.so.2", RTLD_NOW | RTLD_LOCAL);
    if (!h) h = dlopen("libasound.so", RTLD_NOW | RTLD_LOCAL); // distro dev-link fallback
    if (!h) return -1;
    g_alsa.handle = h;
    if (nh_alsa_sym((void **)&g_alsa.open, "snd_pcm_open") != 0 ||
        nh_alsa_sym((void **)&g_alsa.close, "snd_pcm_close") != 0 ||
        nh_alsa_sym((void **)&g_alsa.set_params, "snd_pcm_set_params") != 0 ||
        nh_alsa_sym((void **)&g_alsa.recover, "snd_pcm_recover") != 0 ||
        nh_alsa_sym((void **)&g_alsa.drain, "snd_pcm_drain") != 0 ||
        nh_alsa_sym((void **)&g_alsa.writei, "snd_pcm_writei") != 0 ||
        nh_alsa_sym((void **)&g_alsa.strerror, "snd_strerror")) {
        // Incomplete surface: tear the handle down and refuse closed.
        (void)dlclose(h);
        memset(&g_alsa, 0, sizeof(g_alsa));
        return -1;
    }
    return 0;
}

// ---- Device state (single global instance, D3) ------------------------------

// g_pcm: written by the control thread (open publishes it BEFORE pthread_create
// synchronizes; close clears it AFTER the join). Read by the write thread only
// while alive - the join-before-clear ordering makes that safe without a lock.
static nh_pcm_t *g_pcm = NULL;
static pthread_t g_thr;
static int g_thr_alive = 0;   // control-thread-only flag (set after create, cleared after join)
static int g_stop = 0;        // atomic: control thread sets, write thread polls

// Write-thread staging (SINGLE-consumer by construction: only this thread
// touches them; open/close never do). 2048 mono frames ~= 42 ms @ 48 kHz -
// small enough to keep added latency low, large enough to amortize syscalls.
#define NH_ALSA_CHUNK 2048u
static float    g_fbuf[NH_ALSA_CHUNK];
static int16_t  g_sbuf[NH_ALSA_CHUNK];

// Rate-limited error logging: at most one stderr line per failure streak
// (reset on forward progress), so a dead device cannot spam the console.
// Atomic because BOTH threads touch it (the open path logs from the control
// thread, the write loop from the device thread); a lost/duplicated log line
// would be benign, but the __atomic house style keeps it race-free by design.
static int g_err_logged = 0;

static void nh_alsa_log_err(const char *what, int err) {
    if (__atomic_load_n(&g_err_logged, __ATOMIC_RELAXED)) return;
    __atomic_store_n(&g_err_logged, 1, __ATOMIC_RELAXED);
    const char *msg = g_alsa.strerror ? g_alsa.strerror(err) : "?";
    fprintf(stderr, "[niubee.audio.alsa] %s failed: err=%d (%s)\n", what, err,
            msg ? msg : "?");
}

static void nh_alsa_sleep_ms(int ms) {
    struct timespec ts;
    ts.tv_sec = ms / 1000;
    ts.tv_nsec = (long)(ms % 1000) * 1000000L;
    (void)nanosleep(&ts, NULL); // one-shot: a shortened nap only tightens the loop
}

// f32 mono -> S16_LE mono with explicit clamp + round-to-nearest. NaN maps to
// EXACT silence (fail-safe: a poisoned kernel frame can never become a click
// or a trap). Range: v in [-1,1] -> s in [-32767,32767], always int16-safe.
static void nh_alsa_to_s16(const float *src, int16_t *dst, uint64_t n) {
    for (uint64_t i = 0; i < n; i++) {
        float v = src[i];
        if (v != v) {            // NaN test (house-style, no math.h dependency)
            v = 0.0f;
        } else if (v > 1.0f) {
            v = 1.0f;
        } else if (v < -1.0f) {
            v = -1.0f;
        }
        float s = v * 32767.0f;
        dst[i] = (int16_t)(s >= 0.0f ? s + 0.5f : s - 0.5f);
    }
}

// Blocking-mode write of `frames` S16 frames with ALSA's own recovery:
// -EPIPE (XRUN/underrun) and friends go through snd_pcm_recover(silent) and
// retry; persistent failure gives up on THIS CHUNK (bounded latency, D2
// spirit) and returns -1 - the caller drops the chunk and keeps serving, so
// the ring absorbs the pressure and `overruns` accounts for it. Never traps,
// never spins unbounded: the err_streak cap plus the stop-flag poll bound it.
static int nh_alsa_write_chunk(nh_pcm_t *pcm, const int16_t *buf, uint64_t frames) {
    uint64_t off = 0;
    int err_streak = 0;
    while (off < frames && !__atomic_load_n(&g_stop, __ATOMIC_RELAXED)) {
        nh_pcm_sframes_t w = g_alsa.writei(pcm, buf + off,
                                           (nh_pcm_uframes_t)(frames - off));
        if (w >= 0) {
            off += (uint64_t)w;
            if (err_streak != 0) {
                err_streak = 0;
                __atomic_store_n(&g_err_logged, 0, __ATOMIC_RELAXED); // progress: re-arm
            }
            continue;
        }
        int err = (int)w;
        err_streak++;
        if (err_streak > 32) {
            nh_alsa_log_err("snd_pcm_writei", err);
            return -1;
        }
        (void)g_alsa.recover(pcm, err, 1); // XRUN/EIO classes: recover and retry
        nh_alsa_sleep_ms(5);
    }
    return (off == frames) ? 0 : -1;
}

// ---- The write loop: the C-owned consumer thread (D1/D9/O-7 analogue) ------
//
// Rules honored here (the W2 threading design, verbatim):
//   1. NEVER block on anything the control thread can hold:
//      nh_audio_device_consume takes only the dedicated ring lock, held solely
//      for a bounded memcpy. The blocking snd_pcm_writei waits on the DEVICE,
//      which close() drains/joins before freeing - never on g_lock.
//   2. NEVER stall the device: an empty ring zero-fills with EXACT silence and
//      counts an underrun event inside the pop (D2), and the FULL chunk is
//      always written (silence-padded), mirroring W2's always-fill callback -
//      the device stream stays continuous and resumes cleanly (the spec's
//      underrun-recovery pin).
//   3. The thread's whole life is open-success..close-join; it reads ring_live
//      (unlocked by construction in device_consume) only while alive, because
//      teardown clears ring_live only AFTER this join completed.
static void *nh_alsa_thread(void *arg) {
    (void)arg;
    while (!__atomic_load_n(&g_stop, __ATOMIC_RELAXED)) {
        nh_pcm_t *pcm = g_pcm;
        if (!pcm) break; // closed underneath: exit promptly
        // Pull up to a chunk of f32 mono frames (short reads zero-fill with
        // exact silence + count underruns inside the pop, D2). UINT64_MAX =
        // refused (device closing): back off briefly instead of spinning.
        uint64_t take = nh_audio_device_consume(g_fbuf, NH_ALSA_CHUNK);
        if (take == (uint64_t)-1) {
            nh_alsa_sleep_ms(2);
            continue;
        }
        // `take` is intentionally NOT used beyond the refusal test above: the
        // FULL chunk is always written (the pop zero-filled any short tail
        // with exact silence), mirroring W2's always-fill callback.
        nh_alsa_to_s16(g_fbuf, g_sbuf, NH_ALSA_CHUNK);
        (void)nh_alsa_write_chunk(pcm, g_sbuf, NH_ALSA_CHUNK);
    }
    return NULL;
}

// ---- Backend vtable: open / close -------------------------------------------

static void nh_alsa_close(void); // forward decl: the fail path below reuses it

// Open the default ALSA playback device at sr with the given ring-capacity
// hint. Returns 0 on success; negative on ANY platform failure (fail-closed,
// D3 - nh_audio_open propagates the negative code; the game continues silent).
// Codes: -1 duplicate, -2 libasound absent/incomplete, -3 no usable device
// (snd_pcm_open failed), -4 thread spawn failed, else the ALSA error code.
static int nh_alsa_open(uint32_t sr, uint32_t buf_frames) {
    if (g_pcm) return -1; // duplicate: the state machine refuses first anyway
    if (sr == 0u) return -5; // defensive: the state machine refuses sr==0 first
    if (nh_alsa_lib_load() != 0) return -2; // no libasound: fail closed (D3)

    nh_pcm_t *pcm = NULL;
    int rc = g_alsa.open(&pcm, "default", NH_ALSA_STREAM_PLAYBACK, 0 /*blocking*/);
    if (rc < 0 || !pcm) {
        if (pcm) (void)g_alsa.close(pcm);
        if (rc < 0) {
            nh_alsa_log_err("snd_pcm_open(default)", rc);
            return rc; // no sound card / permission / busy: the classic fail-closed path
        }
        return -3;
    }

    // Q-1 tuning (spec :399): derive the device buffer from the ring hint,
    // clamped to [10 ms, 250 ms] - responsive for interaction, yet large
    // enough to survive non-real-time scheduling jitter on a desktop. The ring
    // (>= buf_frames) absorbs whatever slice the plugin layer picks.
    // buf_frames is the state machine's rounded power-of-two capacity (never
    // 0, never above 1<<24) and sr is nonzero (checked above), so the divide
    // is safe.
    unsigned long long usec =
        ((unsigned long long)buf_frames * 1000000ULL) / (unsigned long long)sr;
    if (usec < 10000ULL) usec = 10000ULL;
    if (usec > 250000ULL) usec = 250000ULL;

    // One call configures format/access/channels/rate/buffer and prepares the
    // stream (alsa-lib convenience: hw_params + sw_params + prepare internally).
    // S16_LE mono (D4); soft_resample=1 delegates any rate conversion to the
    // plugin layer (D5: no resampler of our own).
    rc = g_alsa.set_params(pcm, NH_ALSA_FORMAT_S16_LE,
                           NH_ALSA_ACCESS_RW_INTERLEAVED, 1u, sr,
                           (unsigned int)usec, 1, 0u);
    if (rc < 0) {
        nh_alsa_log_err("snd_pcm_set_params", rc);
        (void)g_alsa.close(pcm);
        return rc;
    }

    // Publish the handle BEFORE the thread starts (pthread_create's
    // synchronization makes g_pcm visible to the new thread), then start the
    // consumer. From here the write loop may run at any moment; it is safe
    // against the still-in-progress open because it touches only the ring
    // (live since before this call) and the atomic consumption counters.
    __atomic_store_n(&g_stop, 0, __ATOMIC_RELAXED);
    g_pcm = pcm;
    if (pthread_create(&g_thr, NULL, nh_alsa_thread, NULL) != 0) {
        g_pcm = NULL;
        (void)g_alsa.close(pcm);
        return -4;
    }
    g_thr_alive = 1;
    return 0;
}

// Stop + tear down the device. Called by the shared state machine's teardown
// WHILE IT HOLDS g_lock: the join below always completes because the write
// thread never waits on g_lock (ring lock only - the W2 two-lock design), and
// the blocking writei waits only on the device, which nothing else here holds.
// Sequence is the spec's D9 verbatim: signal, join, drain, free. Idempotent
// and safe on a partially-opened device (every entry point is guarded).
static void nh_alsa_close(void) {
    nh_pcm_t *pcm = g_pcm;
    if (!pcm) return; // idempotent; also the open-fail-path entry
    if (g_thr_alive) {
        __atomic_store_n(&g_stop, 1, __ATOMIC_RELAXED);
        (void)pthread_join(g_thr, NULL);
        g_thr_alive = 0;
    }
    g_pcm = NULL; // cleared AFTER the join: the thread can no longer observe it
    // Drain flushes what is already buffered (bounded by the <= 250 ms clamp);
    // a hard drop would truncate the tail audibly, so drain is the faithful
    // choice for a close-after-stop lifecycle.
    (void)g_alsa.drain(pcm);
    (void)g_alsa.close(pcm);
}

static const NhAudioBackend g_alsa_backend = {
    "alsa",
    nh_alsa_open,
    nh_alsa_close
};

// ---- Load-time registration (the W3 plug-in path, D7) -----------------------
//
// Runs once at binary load, strictly before any FFI call can reach the
// registry (single-threaded process init), which is why nh_audio_backend_
// register needs no external synchronization here. On registration refusal
// (duplicate/full/reserved - impossible for a fresh load, but fail-closed by
// doctrine) the platform default stays untouched and "alsa" opens refuse
// closed like any unknown name. Linux-only TU: macOS keeps the W2 coreaudio
// default, Windows stays NULL-refusing until W4.
__attribute__((constructor))
static void nh_audio_alsa_init(void) {
    if (nh_audio_backend_register(&g_alsa_backend) == 0) {
        nh_audio_set_platform_default(&g_alsa_backend);
    }
}