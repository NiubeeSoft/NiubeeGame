// audio_aaudio.c - HOST-COMPLETION arc 1 wave W5: the Android AAudio backend
// (r212 design spec docs/design-spec-audio-device-playback-r212.md section 6
// W5, backend names :222). B2 leaves "three desktop platforms" for "three
// desktop platforms + ANDROID" after this TU lands; the web lane's W5 half
// (mixer-graph streaming through the AudioWorklet) is the sibling upgrade in
// experiments/wasm-web/ and does NOT depend on this file.
//
// Architecture (locked decisions D1/D2/D3/D7/D9, W2/W3/W4 precedent):
//   - The AAudio stream's data callback IS the C-owned consumer thread
//     (D1/D9), analogous to W2's AUHAL render callback: AAudio owns the
//     realtime thread, spawned at open and torn down at close, draining the
//     W1 SPSC ring via nh_audio_device_consume (audio_common.c), which takes
//     ONLY the dedicated ring lock - never the control-thread state lock - so
//     it can never deadlock against open/close (the W2 two-lock design,
//     extended unchanged).
//   - Wire format: AAUDIO_FORMAT_PCM_FLOAT mono - the ring's f32 samples are
//     the device's native format, so the consumption path is a ZERO-CONVERSION
//     memcpy (no clamp/round stage like W3's S16_LE; NaN handling inherits the
//     W2 CoreAudio pass-through precedent - the kernel only produces finite
//     samples by construction).
//   - Registration happens in a load-time constructor (binary load, before any
//     FFI call can reach the registry): the "aaudio" backend registers into the
//     W1 registry AND becomes the ANDROID platform default, so
//     nh_audio_open(..., .None) resolves to it on Android (D7). macOS/Linux/
//     Windows do NOT compile this TU (no android key exists in package.blood's
//     Link schema - the android builds are the manual NDK pipelines in
//     scripts/build-android-apk.sh and scripts/build-android-spike.sh), so
//     their platform defaults are untouched.
//   - Fail-closed (D3): every failure path returns a non-zero code;
//     nh_audio_open propagates it, the game CONTINUES SILENT, nothing traps.
//     No audio HAL, no permission, no device: all fail closed.
//
// WHY RAW AAUDIO, NOT OBOE (spec :222 allows either name):
//   Oboe is a C++ wrapper over this same NDK library; vendoring it would mean
//   adding a prebuilt liboboe + STL dependency to vendor-android for zero
//   capability gain at this rung (the engine's host layer is C-only, and every
//   AAudio call Oboe makes for a simple playback stream is a direct builder
//   call anyway). The registry name is therefore "aaudio"; an "oboe" alias can
//   be added later without ABI churn if a game ever needs Oboe's extras
//   (volume ramps, silence callbacks, dynamic device bridging).
//
// COEXISTENCE with the MA4 smoke beep (experiments/android-smoke/native/
// android_app.c): the smoke app plays its generated 440 Hz beep through a
// DIRECT one-shot AAudio stream of its own - exactly the Q-4 coexistence
// pattern the web lane resolved for niubee_sfx_pcm. The two paths are
// independent: the beep never touches the registry/ring, and this backend
// never touches the beep. A future wave may retire the beep into the backend
// (one consumer proof away), but that is NOT this wave's scope.
//
// Verification status (HONEST, macOS arm64 dev box):
//   - LOCALLY COMPILE+LINK-BOUND HERE: this TU compiles warning-clean under
//     the pinned NDK r27c aarch64-linux-android26-clang (-std=c11 -Wall
//     -Wextra -Werror) against the REAL <aaudio/AAudio.h>, and links into
//     libniubee.so against the real libaaudio.so (the full signed smoke APK
//     builds locally via scripts/build-android-apk.sh). Every AAudio symbol,
//     enum value and signature used below was verified against the r27c
//     headers BEFORE this file was written (the W4 MinGW lesson: verify the
//     toolchain's actual API surface, never transcribe from memory).
//   - DEFERRED TO CI: the ubuntu android-spike + android-apk jobs re-run the
//     same compile+link on their pinned NDK (the scripts are the CI proof).
//   - DEFERRED TO ANDROID HARDWARE: Layer 3 pins (audible tone, frames_played
//     advancing, underruns==0 window, null-parity) need a real Android audio
//     machine; none exists here, so they are reported as deferred, never
//     claimed - the same honesty class as W3/W4's hardware legs.
//
// Threading notes (D9): one producer (game thread, nh_audio_push), one
// consumer (the AAudio stream thread running nh_aaudio_cb). Close sequence:
// requestStop, BOUNDED waitForStateChange (1 s - a device that stops signing
// can never wedge the close join: the WASAPI wave's finite-timeout lesson,
// applied to AAudio's state machine), then AAudioStream_close (which itself
// stops+releases the stream). g_stream is claimed NULL-first so the sequence
// is idempotent and race-free against a concurrent open. The callback's
// UINT64_MAX path covers the transient window where teardown has cleared the
// ring but the stream thread has not yet observed the stop.

#ifdef __ANDROID__

#include <aaudio/AAudio.h>

#include <string.h>

#include "audio_common.h"

// ---- Error codes (negative; nh_audio_open propagates them, D3) -------------
//   -1 duplicate open (defensive: the state machine refuses first)
//   -2 sr == 0 (defensive: the state machine refuses first)
//   -3 AAudio_createStreamBuilder failed
//   -4 openStream failed (the platform's own negative result is propagated
//      instead when available - see nh_aaudio_open)
//   -5 requestStart failed (the platform's own negative result is propagated
//      instead when available)
// Platform results (aaudio_result_t) are ALREADY negative on failure and are
// propagated verbatim for diagnosability, exactly like W3's ALSA backend; the
// small internal codes above never collide with a successful path because a
// success returns 0.

static AAudioStream *g_stream = NULL; // single global device (D3)

// The device-thread consumer: drain up to numFrames from the W1 ring into the
// stream's own buffer. nh_audio_device_consume zero-fills any short read with
// EXACT silence (D2) and moves frames_played/underruns atomically; it takes
// ONLY the ring lock, so it is safe from a realtime callback while the control
// thread holds g_lock across a close. Returns CONTINUE always: a starved or
// closed ring yields silence, never a stream teardown (the game stays alive).
static aaudio_data_callback_result_t nh_aaudio_cb(AAudioStream *stream, void *userData,
                                                  void *data, int32_t numFrames) {
    (void)stream;
    (void)userData;
    if (!data || numFrames <= 0) return AAUDIO_CALLBACK_RESULT_CONTINUE;
    float *dst = (float *)data; // PCM_FLOAT mono: the buffer IS float[numFrames]
    uint64_t got = nh_audio_device_consume(dst, (uint64_t)numFrames);
    if (got == (uint64_t)-1) {
        // Teardown in flight (ring cleared, stop not yet observed): emit exact
        // silence for the whole buffer - the stream must never see garbage.
        memset(dst, 0, (size_t)numFrames * sizeof(float));
    }
    // got < numFrames: consume already zero-filled the remainder AND counted
    // the underrun event (D2 semantics) - nothing left to do here.
    return AAUDIO_CALLBACK_RESULT_CONTINUE;
}

static int nh_aaudio_open(uint32_t sr, uint32_t buf_frames) {
    if (g_stream) return -1; // duplicate: the state machine refuses first anyway
    if (sr == 0u) return -2; // defensive: the state machine refuses sr==0 first

    AAudioStreamBuilder *b = NULL;
    aaudio_result_t rc = AAudio_createStreamBuilder(&b);
    if (rc != AAUDIO_OK || !b) return -3;

    // Builder setters are void-returning (verified against the r27c headers):
    // there is no per-setter result to check; every misconfiguration surfaces
    // at openStream below, which fails closed.
    AAudioStreamBuilder_setDirection(b, AAUDIO_DIRECTION_OUTPUT);
    AAudioStreamBuilder_setFormat(b, AAUDIO_FORMAT_PCM_FLOAT); // f32 native (zero conversion)
    AAudioStreamBuilder_setChannelCount(b, 1);                 // D4 mono end-to-end
    // NOTE: setChannelMask is deliberately NOT used - it is API 32+ while this
    // pipeline targets API 26 (caught by the NDK r27c compile-bound check
    // before this wave landed). Channel COUNT alone selects the mono mask on
    // every API level; the mask setter would only matter for exotic layouts.
    AAudioStreamBuilder_setSampleRate(b, (int32_t)sr);         // D5: honored or fail closed
    AAudioStreamBuilder_setSharingMode(b, AAUDIO_SHARING_MODE_SHARED);
    AAudioStreamBuilder_setDataCallback(b, nh_aaudio_cb, NULL);

    AAudioStream *s = NULL;
    rc = AAudioStreamBuilder_openStream(b, &s);
    AAudioStreamBuilder_delete(b);
    if (rc != AAUDIO_OK || !s) {
        // No HAL / permission denied / busy / bad rate: the classic fail-closed
        // path (D3). Propagate the platform's own negative code when present.
        return (rc < 0) ? (int)rc : -4;
    }

    // Q-1 tuning (spec :399, the W3 ALSA precedent): derive the device buffer
    // from the ring hint, clamped to [10 ms, 250 ms] - responsive for
    // interaction, yet large enough to survive non-realtime scheduling jitter
    // on a phone. buf_frames is the state machine's rounded power-of-two
    // capacity (never 0, never above 1<<24) and sr is nonzero (checked above),
    // so the arithmetic is safe. A negative result here is NON-fatal: the
    // buffer size is a feel knob, and AAudio keeps its own default when the
    // request is rejected - the stream is already open and correct.
    if (buf_frames > 0u) {
        uint32_t lo = sr / 100u;   // 10 ms in frames
        uint32_t hi = sr / 4u;     // 250 ms in frames
        uint32_t want = buf_frames;
        if (want < lo) want = lo;
        if (want > hi) want = hi;
        (void)AAudioStream_setBufferSizeInFrames(s, (int32_t)want);
    }

    rc = AAudioStream_requestStart(s);
    if (rc != AAUDIO_OK) {
        (void)AAudioStream_close(s); // never leak the opened stream on a failed start
        return (rc < 0) ? (int)rc : -5;
    }
    g_stream = s;
    return 0;
}

static void nh_aaudio_close(void) {
    AAudioStream *s = g_stream;
    if (!s) return; // idempotent (spec section 4)
    // Claim ownership FIRST: a concurrent open can never double-free, and the
    // in-flight callback (which never touches g_stream) keeps draining silence
    // safely until the stop completes.
    g_stream = NULL;
    (void)AAudioStream_requestStop(s);
    // BOUNDED wait for STOPPING to clear: a device that stops signalling can
    // never wedge the close join (the WASAPI wave's finite-timeout lesson).
    // 1 s is far beyond any real stop latency; on timeout we still close -
    // AAudioStream_close itself stops+releases the stream.
    aaudio_stream_state_t st = AAUDIO_STREAM_STATE_UNKNOWN;
    (void)AAudioStream_waitForStateChange(s, AAUDIO_STREAM_STATE_STOPPING, &st,
                                          1000000000LL);
    (void)AAudioStream_close(s);
}

static const NhAudioBackend g_aaudio_backend = {
    "aaudio",
    nh_aaudio_open,
    nh_aaudio_close
};

// ---- Load-time registration (the W5 plug-in path, D7) -----------------------
//
// Runs once at binary load, strictly before any FFI call can reach the
// registry (single-threaded process init), which is why nh_audio_backend_
// register needs no external synchronization here. On registration refusal
// (duplicate/full/reserved - impossible for a fresh load, but fail-closed by
// doctrine) the platform default stays untouched and "aaudio" opens refuse
// closed like any unknown name. Android-only TU: the desktop platform defaults
// (W2 coreaudio on macOS, W3 alsa on Linux, W4 wasapi on Windows) are untouched.
__attribute__((constructor))
static void nh_audio_aaudio_init(void) {
    if (nh_audio_backend_register(&g_aaudio_backend) == 0) {
        nh_audio_set_platform_default(&g_aaudio_backend);
    }
}

#else /* !__ANDROID__ */

// Non-Android builds: this TU is deliberately EMPTY. <aaudio/AAudio.h> exists
// only in the NDK sysroot, and the desktop Links (package.blood) never list
// this file - the guard exists so the TU stays safe to ADD to any future link
// without breaking it: it compiles to nothing off-Android instead of failing
// to find the header. The android builds compile it through the manual NDK
// pipelines (scripts/build-android-apk.sh / build-android-spike.sh).

#endif /* __ANDROID__ */