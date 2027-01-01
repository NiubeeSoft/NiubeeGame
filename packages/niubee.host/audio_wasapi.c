// audio_wasapi.c - HOST-COMPLETION arc 1 wave W4: the Windows WASAPI backend
// (r212 design spec docs/design-spec-audio-device-playback-r212.md section 6
// W4). B2 reaches WINDOWS DESKTOP parity after this TU lands: device playback
// now spans macOS (W2, audibly verified) + Linux (W3, compile-bound in CI) +
// Windows (this wave, compile-bound in CI build-win).
//
// Architecture (locked decisions D1/D2/D3/D7/D9, W2/W3 precedent):
//   - Event-driven SHARED-mode WASAPI (spec :379-381, :178): a _beginthreadex
//     render thread (D9/:235) waits on the client event, pulls the available
//     buffer span via IAudioRenderClient::GetBuffer, drains the W1 SPSC ring
//     through nh_audio_device_consume (audio_common.c - ring-lock ONLY, never
//     g_lock, the W2 two-lock design extended unchanged), converts mono f32 to
//     the device wire format, and commits via ReleaseBuffer. The render loop
//     IS the C-owned consumer thread (D1), the direct analogue of W2's AUHAL
//     callback and W3's ALSA write loop.
//   - Wire format: the DEVICE MIX FORMAT from IAudioClient::GetMixFormat (the
//     documented guaranteed-supported choice for shared mode - requesting our
//     own mono format risks rejection on odd endpoints). Spec :178 allows
//     float32 or int16; this TU classifies the mix format into exactly those
//     two (IEEE_FLOAT 32-bit, PCM/EXTENSIBLE 16-bit) and REFUSES anything
//     else fail-closed rather than guess. Mono (D4) is expanded to the mix
//     format's channel count HERE at the backend edge (each ring sample is
//     written to every channel slot), so the ring stays mono end-to-end.
//   - Buffer sizing (Q-1, W3 precedent): the requested device buffer derives
//     from the ring hint, clamped to [10 ms, 250 ms]; the ring absorbs any
//     slice mismatch. Periodicity is left at the system default (0).
//   - COM apartment model: COINIT_MULTITHREADED on BOTH the control thread
//     (open/close) and the render thread (its own symmetric
//     CoInitializeEx/CoUninitialize pair). In an MTA all threads share one
//     apartment, so the render thread may call the interfaces created on the
//     control thread directly - no marshaling. Every acquired interface is
//     Released on EVERY path including error paths (the shared teardown
//     below is the single reviewable fail-closed unit).
//   - Registration (D7): the "wasapi" backend registers into the W1 registry
//     AND becomes the WINDOWS platform default, so nh_audio_open(..., .None)
//     resolves to it on Windows. Under GCC-family toolchains (mingw) a
//     load-time __attribute__((constructor)) does it (the W3 pattern); MSVC
//     has NO constructor attribute, so host_win.c's nh_init ALSO calls
//     nh_audio_wasapi_register() as an idempotent backstop - registration is
//     then guaranteed before any game code can open audio (every Windows
//     consumer initializes the host first). Duplicate registration is refused
//     by the registry (code 1) and ignored, so the two paths cannot collide.
//   - Fail-closed (D3): every failure path returns a FIXED negative code
//     (table below) with the HRESULT logged rate-limited; nh_audio_open
//     propagates it, the game CONTINUES SILENT, nothing traps. No audio
//     endpoint, COM conflict, unsupported mix format, OOM, thread-spawn
//     failure: all refuse closed. NOTE: the shared state machine does NOT
//     call backend close after a failed open (g_a.backend is published only
//     on success), so every open failure path runs the SAME shared teardown
//     nh_wasapi_teardown() that close() uses - one code path, fully
//     reviewable, releases everything acquired so far on every exit.
//
// Open failure codes (nh_audio_open propagates; see nh_wasapi_open):
//   -1 duplicate open (defensive; the state machine refuses first)
//   -2 sr == 0 (defensive; the state machine refuses first)
//   -3 CoInitializeEx failure (apartment conflict / RPC unavailable)
//   -4 CoCreateInstance(CLSID_MMDeviceEnumerator) failure
//   -5 GetDefaultAudioEndpoint failure (NO AUDIO ENDPOINT - the classic
//      headless/VM fail-closed path)
//   -6 Activate(IID_IAudioClient) failure
//   -7 GetMixFormat failure
//   -8 unsupported mix format (neither float32 nor 16-bit PCM, or a
//      degenerate descriptor)
//   -9 event creation or Initialize(SHARED, event-driven) failure
//   -10 GetService(IAudioRenderClient) or GetBufferSize failure (or an
//      implausible buffer size)
//   -11 staging-buffer allocation failure
//   -12 render-thread spawn failure (_beginthreadex)
//   -13 IAudioClient::Start failure
//
// Verification status (HONEST, macOS arm64 dev box - WASAPI is a WINDOWS-ONLY
// COM API; there is no Windows SDK or audio machine here):
//   - LOCALLY VERIFIED HERE: the FULL call surface (every COM method, the
//     event/thread APIs, the format-classification constants) compiles
//     warning-clean under -std=c11 -Wall -Wextra -Werror AND links into a
//     PE32+ executable against real Windows headers via the local mingw-w64
//     toolchain (headers mirror the Windows SDK; the vtable layouts, method
//     signatures come from THOSE headers, not from memory - the probe caught
//     e.g. that IAudioRenderClient's real methods are GetBuffer/ReleaseBuffer,
//     not the DirectSound-era GetData/ReleaseData - and the four COM GUID
//     values below are byte-for-byte copies from those same header sources,
//     never from memory).
//     The test_audio_wasapi.c harness likewise compiles+links here.
//   - DEFERRED TO CI (windows runner, build-win job): compilation through the
//     blood toolchain's own Windows compiler chain - CONFIRMED by the first
//     W4 CI run to be clang-cl + lld-link (NOT mingw gcc, NOT MSVC cl). This
//     TU is written for every mainstream Windows toolchain: no __attribute__
//     outside __GNUC__ guards, no __atomic builtins anywhere, Interlocked*
//     everywhere audio_common.c's _WIN32 style uses them, no MSVC-only
//     intrinsics, and NO INITGUID-dependent GUID resolution - the four COM
//     identities are explicit const-GUID data below, which is exactly what
//     the first CI run's undefined-symbol link failure demanded (see the
//     include-block note).
//   - DEFERRED TO A WINDOWS VM / AUDIO MACHINE (docs/Windows-VM测试清单.md):
//     ALL runtime behavior - actual audible playback, frames_played advancing,
//     underruns==0 windows, null-parity, the real GetDefaultAudioEndpoint /
//     Initialize / render-loop execution, and the MSVC compile itself. The
//     fail-closed logic is CODE-REVIEWABLE and pinned by the harness, but it
//     CANNOT execute on this Mac; nothing here claims otherwise. Unlike W3's
//     ALSA backend (dlopen'd C functions, so its refusal battery EXECUTED on
//     macOS), COM vtables are not dlsym-able, so W4 has no locally-executable
//     fail-closed battery - the honest split is compile+link-proven here,
//     behavior-proven deferred.
//
// Threading notes (D9): one producer (game thread, nh_audio_push), one
// consumer (this TU's render thread). The stop flag is a volatile LONG driven
// by Interlocked* (the audio_common.c _WIN32 house style - MSVC has no
// __atomic). Staging buffers are heap-allocated at open and touched ONLY by
// the render thread (single consumer by construction); their sizing fields
// are published BEFORE _beginthreadex (thread-start synchronization makes
// them visible) and read-only afterwards. Close sequence is the spec's D9
// verbatim - signal, join, drain*, free (*shared-mode WASAPI has no drain
// primitive; the <= 250 ms buffered tail may truncate at close, an accepted
// shared-mode limitation, unlike ALSA's snd_pcm_drain):
//   1. signal stop (Interlocked);
//   2. join - ALWAYS completes: the thread only ever waits on the ring lock
//      (bounded memcpy, via nh_audio_device_consume) and on ITS OWN event
//      with a FINITE 100 ms timeout, never on g_lock and never indefinitely
//      on the event (a device that stops signalling cannot wedge the join);
//   3. Stop the client (only when Initialize succeeded; no in-flight
//      GetBuffer/ReleaseBuffer can race it after the join);
//   4. release every interface, free the mix format (CoTaskMemFree), close
//      the event, free staging, CoUninitialize the control thread's apartment.

// NO INITGUID HERE (deliberate, CI-learned): the INITGUID-before-windows.h
// trick defines the header GUIDs in-TU under mingw/gcc, but it is
// TOOLCHAIN-DEPENDENT - if anything force-includes windows.h (or a PCH)
// before this file's body runs, guiddef.h has ALREADY pinned the extern-only
// DEFINE_GUID expansion and the link fails with undefined CLSID/IID symbols
// (exactly what the CI clang-cl+lld-link build-win job reported for the
// first W4 landing). Instead, the four COM identities this backend needs are
// defined EXPLICITLY further down as NH_-named const structs with
// byte-for-byte values copied from the SDK-faithful mingw headers - plain
// const-GUID data, identical under EVERY toolchain (mingw gcc, MSVC cl,
// clang-cl+lld-link), zero INITGUID timing dependence. The headers' own
// extern declarations then simply go unused (this TU references none of
// them), and no external GUID provider library is needed.
#include <windows.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <mmreg.h>      // WAVEFORMATEX / WAVEFORMATEXTENSIBLE
#include <process.h>    // _beginthreadex (D9)
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "audio_common.h"
#include "audio_wasapi.h"

// ---- Format-classification constants ---------------------------------------
//
// KSDATAFORMAT_SUBTYPE_IEEE_FLOAT / KSDATAFORMAT_SUBTYPE_PCM: the SDK/mingw
// ksmedia.h only ever DECLARES these extern (mmreg.h's DEFINE_GUIDEX has no
// INITGUID variant), so this TU carries its own copies - byte-for-byte the
// documented values 00000003-/00000001-0000-0010-8000-00aa00389b71, taken
// from the header sources themselves, not from memory. No ksmedia.h include
// (and thus no _INC_MMREG gating) is needed.
static const GUID NH_SUBFORMAT_IEEE_FLOAT =
    { 0x00000003, 0x0000, 0x0010, { 0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71 } };
static const GUID NH_SUBFORMAT_PCM =
    { 0x00000001, 0x0000, 0x0010, { 0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71 } };

// The four COM identities this backend activates (enumerator class + IID,
// client IID, render-client IID), defined EXPLICITLY - same pattern and same
// provenance rule as the KSDATAFORMAT copies above: byte-for-byte values
// taken from the SDK-faithful mingw-w64 headers themselves (mmdeviceapi.h
// lines 582/965 and audioclient.h lines 201/879 of the 14.0.0_3 tree; both
// the x86_64 and i686 header trees agree), NEVER from memory - a wrong value
// would mean silent runtime COM failure (E_NOINTERFACE), so the strict
// copy-from-header rule exists for these too. Unique NH_ names: they can
// never collide with the headers' extern declarations, and the link resolves
// them as plain const-GUID data under ANY toolchain (the first W4 CI run
// proved the header/INITGUID route toolchain-dependent; this route is not).
static const GUID NH_CLSID_MMDeviceEnumerator =
    { 0xbcde0395, 0xe52f, 0x467c, { 0x8e, 0x3d, 0xc4, 0x57, 0x92, 0x91, 0x69, 0x2e } };
static const GUID NH_IID_IMMDeviceEnumerator =
    { 0xa95664d2, 0x9614, 0x4f35, { 0xa7, 0x46, 0xde, 0x8d, 0xb6, 0x36, 0x17, 0xe6 } };
static const GUID NH_IID_IAudioClient =
    { 0x1cb9ad4c, 0xdbfa, 0x4c32, { 0xb1, 0x78, 0xc2, 0xf5, 0x68, 0xa7, 0x03, 0xb2 } };
static const GUID NH_IID_IAudioRenderClient =
    { 0xf294acfc, 0x3146, 0x4483, { 0xa7, 0xbf, 0xad, 0xdc, 0xa7, 0xc2, 0x60, 0xe2 } };

// Render-loop pacing: the event wait carries a FINITE timeout so a device
// that stops signalling (hot-unplug, driver fault) cannot wedge the close
// join; the timeout also re-polls the stop flag. 100 ms bounds close latency
// at ~100 ms worst case and costs ~10 wakeups/s when idle - negligible.
#define NH_WASAPI_EVENT_TIMEOUT_MS 100u

// Consecutive-failure cap in the render loop (W3 ALSA precedent): bounded
// retry, then the thread gives up on the device (close tears the rest down).
// Never spins unbounded, never traps.
#define NH_WASAPI_ERR_STREAK_MAX 32

// Plausibility ceiling for the device buffer size (frames): 2^24 mirrors the
// ring ceiling; anything above it from a broken driver is refused (-10)
// instead of being allocated.
#define NH_WASAPI_BUF_FRAMES_MAX (1u << 24)

// ---- Device state (single global instance, D3) ------------------------------
//
// Ownership: every handle below is written by the CONTROL thread (open
// publishes, teardown releases); the render thread touches none of them
// directly except through the COM objects themselves (legal in an MTA) and
// the read-only sizing fields published before thread start. g_thr_alive is
// a control-thread-only flag (set after spawn, cleared after join).
static IMMDeviceEnumerator *g_en = NULL;
static IMMDevice *g_dev = NULL;
static IAudioClient *g_client = NULL;
static IAudioRenderClient *g_render = NULL;
static WAVEFORMATEX *g_mix = NULL;   // owned: CoTaskMemFree at teardown
static HANDLE g_event = NULL;
static HANDLE g_thr = NULL;
static int g_thr_alive = 0;
static int g_com_inited = 0;         // control thread owns a COM apartment?
static int g_inited_ok = 0;          // client Initialize() succeeded?

// Read-only-after-publish sizing (written before _beginthreadex, then only
// read by the render thread - single-consumer by construction).
static uint32_t g_buf_frames = 0;    // device buffer size in frames
static uint32_t g_nch = 0;           // mix-format channel count
static int g_is_float = 0;           // 1 = float32 wire, 0 = int16 wire

// Render-thread staging (touched ONLY by that thread once running): the mono
// f32 drain target. The wire-format side needs NO staging of its own -
// IAudioRenderClient::GetBuffer hands the render thread a direct pointer into
// the client's internal buffer, and nh_wasapi_convert writes the expanded
// wire samples straight into it (the documented GetBuffer usage; ReleaseBuffer
// then commits the span).
static float *g_fbuf = NULL;         // mono f32, g_buf_frames entries

static volatile LONG g_stop = 0;     // Interlocked-driven stop flag (D9)

// Rate-limited error logging (W3 precedent): at most one stderr line per
// failure streak (re-armed on forward progress), so a dead device cannot
// spam the console. Interlocked because BOTH threads touch it; a lost or
// duplicated log line would be benign, but the house style keeps it
// race-free by design.
static volatile LONG g_err_logged = 0;

static void nh_wasapi_log_err(const char *what, long hr) {
    if (InterlockedCompareExchange(&g_err_logged, 0, 0)) return;
    InterlockedExchange(&g_err_logged, 1);
    fprintf(stderr, "[niubee.audio.wasapi] %s failed: hr=%ld\n", what, hr);
}

static void nh_wasapi_log_progress(void) {
    // Forward progress re-arms the rate limiter (benign race: worst case one
    // extra suppressed line).
    InterlockedExchange(&g_err_logged, 0);
}

static int nh_wasapi_stopped(void) {
    return InterlockedCompareExchange(&g_stop, 0, 0) != 0;
}

// Classify a WAVEFORMATEX into this backend's two supported wire formats
// (spec :178: WASAPI shared-mode float32 or int16). Returns 1 for float32,
// 0 for 16-bit PCM, -1 for anything else (fail-closed refusal at the open
// ladder, code -8 - never guess an unsupported container). EXTENSIBLE
// containers are resolved through their SubFormat GUID (the common modern
// mix-format shape); plain tags cover the legacy shapes.
static int nh_wasapi_classify(const WAVEFORMATEX *wfx) {
    if (!wfx) return -1;
    if (wfx->wBitsPerSample == 32u && wfx->wFormatTag == WAVE_FORMAT_IEEE_FLOAT) {
        return 1;
    }
    if (wfx->wBitsPerSample == 16u && wfx->wFormatTag == WAVE_FORMAT_PCM) {
        return 0;
    }
    if (wfx->wFormatTag == WAVE_FORMAT_EXTENSIBLE &&
        wfx->cbSize >= (WORD)(sizeof(WAVEFORMATEXTENSIBLE) - sizeof(WAVEFORMATEX))) {
        const WAVEFORMATEXTENSIBLE *we = (const WAVEFORMATEXTENSIBLE *)wfx;
        if (wfx->wBitsPerSample == 32u &&
            IsEqualGUID(&we->SubFormat, &NH_SUBFORMAT_IEEE_FLOAT)) {
            return 1;
        }
        if (wfx->wBitsPerSample == 16u &&
            IsEqualGUID(&we->SubFormat, &NH_SUBFORMAT_PCM)) {
            return 0;
        }
    }
    return -1;
}

// Mono f32 -> wire format with channel expansion (D4: the ring is mono; the
// device mix format usually stereo - each input sample is written to EVERY
// channel slot of its frame). NaN maps to EXACT silence on both paths
// (fail-safe: a poisoned kernel frame can never become a click or a trap);
// the int16 path clamps to [-1,1] and rounds to nearest, mirroring W3's
// ALSA conversion. `frames` mono input samples produce frames * g_nch wire
// samples; dst is sized accordingly by the caller.
static void nh_wasapi_convert(const float *src, void *dst, uint32_t frames) {
    const uint32_t nch = g_nch;
    uint32_t i, c;
    if (g_is_float) {
        float *d = (float *)dst;
        for (i = 0; i < frames; i++) {
            float v = src[i];
            if (v != v) v = 0.0f; // NaN -> exact silence (house-style test)
            for (c = 0; c < nch; c++) d[i * nch + c] = v;
        }
    } else {
        int16_t *d = (int16_t *)dst;
        for (i = 0; i < frames; i++) {
            float v = src[i];
            if (v != v) {
                v = 0.0f;
            } else if (v > 1.0f) {
                v = 1.0f;
            } else if (v < -1.0f) {
                v = -1.0f;
            }
            float s = v * 32767.0f;
            int16_t q = (int16_t)(s >= 0.0f ? s + 0.5f : s - 0.5f);
            for (c = 0; c < nch; c++) d[i * nch + c] = q;
        }
    }
}

// ---- The shared teardown: the SINGLE fail-closed unit (D3) ------------------
//
// Used by BOTH nh_audio_open's every failure path (the state machine does not
// call backend close after a failed open) and nh_wasapi_close. Releases
// everything acquired so far, NULL-guarded (Release on NULL is UB), in the
// D9 order: signal -> join -> Stop (only when Initialize succeeded) -> free.
// The join ALWAYS completes while the caller holds g_lock: the render thread
// never waits on g_lock (ring lock only) and never waits on the event
// indefinitely (finite 100 ms timeout). Idempotent on a never-opened device.
static void nh_wasapi_teardown(void) {
    if (g_thr_alive) {
        InterlockedExchange(&g_stop, 1);
        WaitForSingleObject(g_thr, INFINITE);
        CloseHandle(g_thr);
        g_thr = NULL;
        g_thr_alive = 0;
    }
    // Stop AFTER the join: no in-flight GetBuffer/ReleaseBuffer can race it.
    // Only when Initialize succeeded (Stop on a never-initialized client is
    // at best a no-op error; skipping it keeps the ladder honest). Shared
    // mode has no drain primitive (file header note): the <= 250 ms buffered
    // tail may truncate here - accepted limitation.
    if (g_client && g_inited_ok) (void)g_client->lpVtbl->Stop(g_client);
    if (g_render) { g_render->lpVtbl->Release(g_render); g_render = NULL; }
    if (g_client) { g_client->lpVtbl->Release(g_client); g_client = NULL; }
    if (g_dev)    { g_dev->lpVtbl->Release(g_dev);       g_dev = NULL; }
    if (g_en)     { g_en->lpVtbl->Release(g_en);         g_en = NULL; }
    if (g_mix)    { CoTaskMemFree(g_mix);                g_mix = NULL; }
    if (g_event)  { CloseHandle(g_event);                g_event = NULL; }
    if (g_fbuf)   { free(g_fbuf);                        g_fbuf = NULL; }
    g_buf_frames = 0u;
    g_inited_ok = 0;
    if (g_com_inited) { CoUninitialize(); g_com_inited = 0; }
}

// ---- The render loop: the C-owned consumer thread (D1/D9/O-7 analogue) -----
//
// Rules honored here (the W2/W3 threading design, verbatim):
//   1. NEVER block on anything the control thread can hold:
//      nh_audio_device_consume takes only the dedicated ring lock, held
//      solely for a bounded memcpy. GetBuffer/ReleaseBuffer touch the client
//      object, which teardown Stops + Releases only AFTER this join - never
//      g_lock.
//   2. NEVER stall the device: an empty ring zero-fills with EXACT silence
//      and counts an underrun event inside the pop (D2); the FULL available
//      span is always committed (silence-padded), mirroring W2's always-fill
//      callback and W3's always-write chunk - the stream stays continuous and
//      resumes cleanly (the spec's underrun-recovery pin).
//   3. NEVER wedge the join: the event wait is FINITE (100 ms), so
//      teardown's WaitForSingleObject(g_thr, INFINITE) always completes even
//      if the device stops signalling entirely.
static unsigned __stdcall nh_wasapi_thread(void *arg) {
    (void)arg;
    // The render thread joins the same MTA as the control thread with its
    // OWN symmetric apartment pair (COM-correct: whoever initializes uses;
    // in an MTA the interfaces created on the control thread are directly
    // callable from here - no marshaling). A failure here is fail-closed:
    // log and exit; the device simply stays silent (the engine keeps the
    // buffer zero-filled), and teardown releases everything.
    HRESULT hr = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    if (FAILED(hr)) {
        nh_wasapi_log_err("render-thread CoInitializeEx", (long)hr);
        return 1;
    }
    int err_streak = 0;
    while (!nh_wasapi_stopped()) {
        // Event-driven shared mode: the client signals g_event as the buffer
        // advances. Finite timeout = liveness (rule 3) + stop-flag polling.
        (void)WaitForSingleObject(g_event, NH_WASAPI_EVENT_TIMEOUT_MS);
        if (nh_wasapi_stopped()) break;

        UINT32 pad = 0u;
        hr = g_client->lpVtbl->GetCurrentPadding(g_client, &pad);
        if (FAILED(hr)) {
            err_streak++;
            if (err_streak > NH_WASAPI_ERR_STREAK_MAX) {
                nh_wasapi_log_err("GetCurrentPadding (streak exhausted)", (long)hr);
                break;
            }
            Sleep(5);
            continue;
        }
        if (pad > g_buf_frames) pad = g_buf_frames; // defensive clamp
        UINT32 avail = g_buf_frames - pad;          // frames we may commit now
        if (avail == 0u) continue;                  // buffer full: wait for next event

        // Drain the ring (short reads zero-fill with EXACT silence + count
        // underruns inside the pop, D2). UINT64_MAX = refused (device
        // closing underneath): exit promptly - teardown is joining us.
        uint64_t take = nh_audio_device_consume(g_fbuf, avail);
        if (take == (uint64_t)-1) break;
        // `take` is intentionally NOT used beyond the refusal test: the FULL
        // span is always committed (the pop zero-filled any short tail).

        BYTE *data = NULL;
        hr = g_render->lpVtbl->GetBuffer(g_render, avail, &data);
        if (FAILED(hr) || data == NULL) {
            err_streak++;
            if (err_streak > NH_WASAPI_ERR_STREAK_MAX) {
                nh_wasapi_log_err("GetBuffer (streak exhausted)", (long)hr);
                break;
            }
            Sleep(5);
            continue;
        }
        nh_wasapi_convert(g_fbuf, data, avail);
        hr = g_render->lpVtbl->ReleaseBuffer(g_render, avail, 0);
        if (FAILED(hr)) {
            err_streak++;
            if (err_streak > NH_WASAPI_ERR_STREAK_MAX) {
                nh_wasapi_log_err("ReleaseBuffer (streak exhausted)", (long)hr);
                break;
            }
            Sleep(5);
            continue;
        }
        err_streak = 0;
        nh_wasapi_log_progress();
    }
    CoUninitialize(); // symmetric with the thread's own CoInitializeEx
    return 0;
}

// ---- Backend vtable: open / close -------------------------------------------

// Open the default WASAPI render endpoint at sr with the given ring-capacity
// hint. Returns 0 on success; negative on ANY platform failure (fail-closed,
// D3 - nh_audio_open propagates the negative code; the game continues
// silent). Code table in the file header. Every failure path runs the shared
// nh_wasapi_teardown() (the state machine will NOT call backend close after
// a failed open), so no resource survives any error exit.
static int nh_wasapi_open(uint32_t sr, uint32_t buf_frames) {
    int rc = -8; // default until a later stage assigns its own pinned code
    if (g_client || g_en) return -1; // duplicate: the state machine refuses first anyway
    if (sr == 0u) return -2;         // defensive: the state machine refuses sr==0 first

    // COM apartment: MTA on the control thread (open/close run there).
    // S_OK/S_FALSE both mean "usable apartment" (S_FALSE = already
    // initialized, refcount incremented); anything else (RPC_E_TOO_LATE,
    // RPC_E_CHANGED_MODE, ...) is a hard fail-closed refusal.
    HRESULT hr = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    if (FAILED(hr) || (hr != S_OK && hr != S_FALSE)) {
        nh_wasapi_log_err("CoInitializeEx", (long)hr);
        return -3; // nothing acquired yet: no teardown needed
    }
    g_com_inited = 1;

    // Step 1: the multimedia device enumerator.
    hr = CoCreateInstance(&NH_CLSID_MMDeviceEnumerator, NULL, CLSCTX_ALL,
                          &NH_IID_IMMDeviceEnumerator, (void **)&g_en);
    if (FAILED(hr) || !g_en) {
        nh_wasapi_log_err("CoCreateInstance(MMDeviceEnumerator)", (long)hr);
        rc = -4;
        goto fail;
    }

    // Step 2: the default multimedia render endpoint. No sound card / no
    // active endpoint (the classic headless-VM path) lands here: -5.
    hr = g_en->lpVtbl->GetDefaultAudioEndpoint(g_en, eRender, eMultimedia, &g_dev);
    if (FAILED(hr) || !g_dev) {
        nh_wasapi_log_err("GetDefaultAudioEndpoint(eRender, eMultimedia)", (long)hr);
        rc = -5;
        goto fail;
    }

    // Step 3: activate the client interface.
    hr = g_dev->lpVtbl->Activate(g_dev, &NH_IID_IAudioClient, CLSCTX_ALL, NULL,
                                 (void **)&g_client);
    if (FAILED(hr) || !g_client) {
        nh_wasapi_log_err("Activate(IAudioClient)", (long)hr);
        rc = -6;
        goto fail;
    }

    // Step 4: the device mix format - the documented guaranteed-supported
    // shared-mode format (never request our own: odd endpoints may reject).
    hr = g_client->lpVtbl->GetMixFormat(g_client, &g_mix);
    if (FAILED(hr) || !g_mix) {
        nh_wasapi_log_err("GetMixFormat", (long)hr);
        rc = -7;
        goto fail;
    }
    int cls = nh_wasapi_classify(g_mix);
    if (cls < 0 || g_mix->nChannels == 0u || g_mix->nBlockAlign == 0u) {
        // Unsupported wire format (not float32 / 16-bit PCM) or a degenerate
        // descriptor: refuse closed rather than guess (spec :178).
        fprintf(stderr, "[niubee.audio.wasapi] unsupported mix format: tag=%u bits=%u ch=%u\n",
                (unsigned)g_mix->wFormatTag, (unsigned)g_mix->wBitsPerSample,
                (unsigned)g_mix->nChannels);
        rc = -8;
        goto fail;
    }
    g_is_float = cls;
    g_nch = g_mix->nChannels;

    // Step 5: the event-driven shared-mode client. Buffer duration derives
    // from the ring hint, clamped to [10 ms, 250 ms] (Q-1, W3 precedent);
    // periodicity stays at the system default (0). Passing the event handle
    // to Initialize IS what selects event-driven mode.
    g_event = CreateEventEx(NULL, NULL, 0, EVENT_MODIFY_STATE | SYNCHRONIZE);
    if (!g_event) {
        fprintf(stderr, "[niubee.audio.wasapi] CreateEventEx failed: err=%lu\n",
                (unsigned long)GetLastError());
        rc = -9;
        goto fail;
    }
    uint64_t usec = ((uint64_t)buf_frames * 1000000ULL) / (uint64_t)sr;
    if (usec < 10000ULL) usec = 10000ULL;   // 10 ms floor
    if (usec > 250000ULL) usec = 250000ULL; // 250 ms ceiling
    REFERENCE_TIME hns_buffer = (REFERENCE_TIME)usec * 10000; // 100 ns units
    hr = g_client->lpVtbl->Initialize(g_client, AUDCLNT_SHAREMODE_SHARED, 0,
                                      hns_buffer, 0 /*periodicity*/, g_mix, g_event);
    if (FAILED(hr)) {
        nh_wasapi_log_err("Initialize(SHARED, event-driven)", (long)hr);
        rc = -9;
        goto fail;
    }
    g_inited_ok = 1;

    // Step 6: the render client + the authoritative buffer size.
    hr = g_client->lpVtbl->GetService(g_client, &NH_IID_IAudioRenderClient,
                                      (void **)&g_render);
    if (FAILED(hr) || !g_render) {
        nh_wasapi_log_err("GetService(IAudioRenderClient)", (long)hr);
        rc = -10;
        goto fail;
    }
    UINT32 frames = 0u;
    hr = g_client->lpVtbl->GetBufferSize(g_client, &frames);
    if (FAILED(hr) || frames == 0u || frames > NH_WASAPI_BUF_FRAMES_MAX) {
        nh_wasapi_log_err("GetBufferSize", (long)hr);
        rc = -10;
        goto fail;
    }
    g_buf_frames = frames;

    // Step 7: the mono staging buffer (render-thread-private once published).
    g_fbuf = (float *)calloc(frames, sizeof(float));
    if (!g_fbuf) {
        fprintf(stderr, "[niubee.audio.wasapi] staging alloc failed (%u frames)\n",
                (unsigned)frames);
        rc = -11;
        goto fail;
    }

    // Step 8: publish state, then spawn the consumer thread. _beginthreadex
    // 's start synchronization makes every published field visible to the
    // new thread; from here the render loop may run at any moment and is
    // safe against the still-in-progress open because it touches only the
    // ring (live since before this call) and the atomic consumption
    // counters.
    InterlockedExchange(&g_stop, 0);
    unsigned tid = 0u;
    g_thr = (HANDLE)_beginthreadex(NULL, 0, nh_wasapi_thread, NULL, 0, &tid);
    if (!g_thr) {
        fprintf(stderr, "[niubee.audio.wasapi] _beginthreadex failed: err=%lu\n",
                (unsigned long)GetLastError());
        rc = -12;
        goto fail;
    }
    g_thr_alive = 1;

    // Step 9: start the stream. Failure here leaves the thread running but
    // starved (silent); tear everything down fail-closed rather than keep a
    // started-but-dead device alive.
    hr = g_client->lpVtbl->Start(g_client);
    if (FAILED(hr)) {
        nh_wasapi_log_err("IAudioClient::Start", (long)hr);
        rc = -13;
        goto fail;
    }
    return 0;

fail:
    // The single shared teardown (signal -> join -> Stop -> release ladder):
    // releases EVERYTHING acquired so far on every error exit.
    nh_wasapi_teardown();
    return rc;
}

// Stop + tear down the device. Called by the shared state machine's teardown
// WHILE IT HOLDS g_lock; the join always completes (see nh_wasapi_teardown's
// liveness argument). Idempotent: closing a closed device is a no-op.
static void nh_wasapi_close(void) {
    if (!g_client && !g_en && !g_thr && !g_event && !g_com_inited) return;
    nh_wasapi_teardown();
}

static const NhAudioBackend g_wasapi_backend = {
    "wasapi",
    nh_wasapi_open,
    nh_wasapi_close
};

// ---- Registration (the W4 plug-in path, D7) ---------------------------------

void nh_audio_wasapi_register(void) {
    // Idempotent: a second call (constructor + nh_init backstop) is refused
    // by the registry as a duplicate name and simply does not re-set the
    // platform default - the two registration paths cannot collide.
    if (nh_audio_backend_register(&g_wasapi_backend) == 0) {
        nh_audio_set_platform_default(&g_wasapi_backend);
    }
}

// Load-time registration under GCC-family toolchains (the W3 pattern: runs
// once at binary load, strictly before any FFI call can reach the registry,
// single-threaded process init - which is why nh_audio_backend_register needs
// no external synchronization here). MSVC defines NO constructor attribute,
// so there the host_win.c nh_init backstop covers registration instead;
// either way the backend is registered before any game code can open audio.
#if defined(__GNUC__)
__attribute__((constructor))
static void nh_audio_wasapi_ctor(void) {
    nh_audio_wasapi_register();
}
#endif
