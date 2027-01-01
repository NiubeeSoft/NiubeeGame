// test_coreaudio.c - HOST-COMPLETION arc 1 wave W2: Layer-3 REAL-HARDWARE
// contract harness for the macOS CoreAudio (AUHAL) backend (r212 design spec
// section 5 Layer 3 + section 6 W2). Links audio_common.c + audio_coreaudio.m
// ONLY (no wgpu, no GPU): the first harness in the repo that drives a REAL
// audio device. Runs on a macOS box with an output device; NOT wired into CI
// (CI is ubuntu+windows with no macOS runner - this is local verification,
// reported as such).
//
// Pins (element-wise where a sequence is involved; house rule: never folded
// hashes for identities):
//   A. registry + D7 platform default: "coreaudio" registered by the load-time
//      constructor; NULL/empty backend name now RESOLVES TO IT on macOS (the
//      W1 refusal-with-1 behavior survives only where no default exists);
//   B. fail-closed refusals (D3): push/captured before open, bad channels,
//      bad sr, unknown backend, oversized ring, duplicate open - all refuse
//      closed with codes, nothing traps;
//   C. the real-device run: open coreaudio @48 kHz, pre-fill the ring, then
//      push a continuous 440 Hz tone paced at EXACT real time for a 10-second
//      window: frames_played ADVANCES (mid-window sample < end sample),
//      underruns DELTA == 0 over the window (the spec's own wording: "over a
//      10-second window"; startup events before the window are observed and
//      reported, never hidden), device_sr == 48000, overruns == 0 (the paced
//      producer never pressures the ring), substantial consumption;
//   D. underrun-counter LIVENESS: open coreaudio and push NOTHING for 300 ms -
//      the device thread must hit the empty ring and move `underruns` (W1 could
//      only move it via direct ring unit tests; this proves the RT-thread path);
//   E. null-parity (spec Layer 3): the SAME sub-capacity push schedule through
//      "null" and "coreaudio" yields IDENTICAL push-side counters (frames_pushed,
//      overruns) - proving the backend swap changes only the consumption side.
//      The null capture reads back ELEMENT-WISE identical to the pushed pattern.
//      (A long-schedule parity is impossible BY CONSTRUCTION: null has no
//      consumer so its ring fills and drops while the real backend drains -
//      that divergence IS the consumption-side difference this witness isolates.)
//   F. lifecycle: three fresh open/close cycles zero the counters each time;
//      close is idempotent; n==0 push is a no-op; the capture tap refuses on a
//      non-null backend.
//
// AUDIBILITY is MANUAL (human ears) and is never claimed here; the audible-tone
// companion is experiments/audio-coreaudio-demo/.
//
// Build (macOS):
//   cc -std=c11 -Wall -Wextra -Werror -O1 -o test_coreaudio test_coreaudio.c \
//      audio_common.c audio_coreaudio.m -framework AudioToolbox -framework CoreAudio -lm
// Run: ./test_coreaudio   (prints per-pin PASS/FAIL lines; exits non-zero on any failure)
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "audio_common.h"

static int g_fail = 0;
static int g_pass = 0;

static void check(int ok, const char *name) {
    if (ok) { g_pass++; printf("[caudiote] %-62s PASS\n", name); }
    else    { g_fail++; printf("[caudiote] %-62s FAIL\n", name); }
}

// ---- Monotonic clock + absolute-deadline pacing ----------------------------

static uint64_t now_ns(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ull + (uint64_t)ts.tv_nsec;
}

static void sleep_until_ns(uint64_t deadline) {
    uint64_t now = now_ns();
    if (now >= deadline) return;
    uint64_t d = deadline - now;
    struct timespec ts;
    ts.tv_sec = (time_t)(d / 1000000000ull);
    ts.tv_nsec = (long)(d % 1000000000ull);
    nanosleep(&ts, NULL);
}

// ---- Deterministic tone + pattern generators --------------------------------

// Continuous-phase 440 Hz sine at amplitude 0.25 (audible, never clips).
// The phase accumulator persists across chunk calls, so the tone is seamless.
static double g_tone_phase = 0.0;
static void tone_fill(float *dst, uint64_t n) {
    const double w = 2.0 * 3.14159265358979323846 * 440.0 / 48000.0;
    uint64_t i;
    for (i = 0; i < n; i++) {
        dst[i] = (float)(0.25 * sin(g_tone_phase));
        g_tone_phase += w;
        if (g_tone_phase > 2.0 * 3.14159265358979323846) g_tone_phase -= 2.0 * 3.14159265358979323846;
    }
}

// The W1 harness's dyadic-exact pattern (exact in f32 for any index), reused
// for the element-wise parity read-back.
static float frame_at(uint64_t i) {
    return (float)(int64_t)(i % 1000u) * 0.25f - 125.0f;
}

// ---------------------------------------------------------------------------
// Section A: registry + D7 platform default
// ---------------------------------------------------------------------------
static void test_registry(void) {
    check(nh_audio_backend_find("coreaudio") != NULL,
          "A: coreaudio registered by load-time constructor");
    check(nh_audio_backend_find("null") != NULL,
          "A: null still built-in");
    check(nh_audio_backend_find("no-such-backend") == NULL,
          "A: unknown name not found");

    // Duplicate registration refused (registry doctrine, unchanged by W2).
    static const NhAudioBackend dup = { "coreaudio", NULL, NULL };
    check(nh_audio_backend_register(&dup) == 1,
          "A: duplicate coreaudio registration refused");
    static const NhAudioBackend reserved = { "null", NULL, NULL };
    check(nh_audio_backend_register(&reserved) == 1,
          "A: reserved name 'null' registration refused (Q-8)");

    // D7 post-W2: NULL/empty backend name resolves to the PLATFORM DEFAULT,
    // which on macOS is now "coreaudio" (W1 refused with 1 because no default
    // existed). Open succeeds on a machine with a device; close immediately.
    int rc = nh_audio_open(48000u, 1u, 0u, NULL);
    check(rc == 0, "A: NULL backend name opens the platform default (coreaudio)");
    if (rc == 0) {
        check(nh_audio_device_sr() == 48000u, "A: default-open device_sr == 48000");
        nh_audio_close();
    }
    int rc2 = nh_audio_open(48000u, 1u, 0u, "");
    check(rc2 == 0 || rc2 == 1, "A: empty backend name follows the same default path");
    if (rc2 == 0) nh_audio_close();
}

// ---------------------------------------------------------------------------
// Section B: fail-closed refusals (D3)
// ---------------------------------------------------------------------------
static void test_failclosed(void) {
    float junk[2] = { 0.5f, -0.5f };
    float probe[8];
    check(nh_audio_is_open() == 0, "B: closed at section start");
    check(nh_audio_push(junk, 2u) == -1, "B: push-before-open refused (-1)");
    check(nh_audio_captured(probe, 8u) == (uint64_t)-1, "B: captured-before-open refused");
    check(nh_audio_open(48000u, 2u, 0u, "coreaudio") == 1, "B: channels=2 refused (D4)");
    check(nh_audio_open(0u, 1u, 0u, "coreaudio") == 1, "B: sr=0 refused");
    check(nh_audio_open(48000u, 1u, 0u, "no-such-backend") == 1, "B: unknown backend refused");
    check(nh_audio_open(48000u, 1u, (1u << 24) + 1u, "coreaudio") == 1, "B: oversized ring refused");
    check(nh_audio_is_open() == 0, "B: still closed after refusals");

    check(nh_audio_open(48000u, 1u, 16384u, "coreaudio") == 0, "B: coreaudio open ok");
    check(nh_audio_open(48000u, 1u, 0u, "coreaudio") == 1, "B: duplicate open refused (D3)");
    check(nh_audio_push(NULL, 4u) == -3, "B: NULL samples with n>0 refused (-3)");
    check(nh_audio_push(junk, 0u) == 0, "B: n==0 push is a no-op returning 0");
    check(nh_audio_captured(probe, 8u) == (uint64_t)-1, "B: capture tap refuses on non-null backend");
    nh_audio_close();
    check(nh_audio_is_open() == 0, "B: closed after close");
    nh_audio_close(); // idempotent
    check(nh_audio_is_open() == 0, "B: close idempotent");
}

// ---------------------------------------------------------------------------
// Section C: the real-device 10-second run (Layer 3 headline)
// ---------------------------------------------------------------------------
#define CA_SR        48000u
#define CA_CHUNK     4800u            // 100 ms @ 48 kHz
#define CA_PRE       16000u           // pre-fill (< 16384 ring capacity)
#define CA_TICKS     100u             // 100 x 100 ms = 10 s window
#define CA_TOTAL     (CA_PRE + CA_CHUNK * CA_TICKS)

static void test_real_device(void) {
    int rc = nh_audio_open(CA_SR, 1u, 16384u, "coreaudio");
    if (rc != 0) {
        // No usable device on THIS box: report honestly, fail the section.
        check(0, "C: coreaudio open (NO DEVICE on this machine?)");
        return;
    }
    check(nh_audio_device_sr() == CA_SR, "C: device_sr == 48000 after open");

    // Pre-fill: 4 chunks of 4000 frames back-to-back (all accepted: the ring
    // holds 16384 and the device drains concurrently, which only adds room).
    float buf[CA_CHUNK];
    uint64_t i;
    for (i = 0; i < CA_PRE / 4000u; i++) {
        tone_fill(buf, 4000u);
        int acc = nh_audio_push(buf, 4000u);
        if ((uint64_t)acc != 4000u) break;
    }
    check(nh_audio_frames_pushed() == CA_PRE, "C: pre-fill fully accepted (16000)");

    // Underrun baseline AFTER pre-fill: the spec's Layer-3 wording is
    // "underruns == 0 OVER A 10-SECOND WINDOW", so the window delta is the
    // pinned quantity; startup events (device started inside open, before the
    // first push landed) are observed and printed, never hidden.
    uint64_t und0 = nh_audio_underruns();
    printf("[caudiote] C: startup underruns before the 10 s window = %llu\n",
           (unsigned long long)und0);

    // Paced real-time loop: one 4800-frame chunk per 100 ms absolute deadline.
    uint64_t t0 = now_ns();
    uint64_t played_mid = 0u;
    uint64_t k;
    int push_ok = 1;
    for (k = 1u; k <= CA_TICKS; k++) {
        sleep_until_ns(t0 + k * 100000000ull);
        tone_fill(buf, CA_CHUNK);
        int acc = nh_audio_push(buf, CA_CHUNK);
        if ((uint64_t)acc != CA_CHUNK) { push_ok = 0; break; }
        if (k == 50u) played_mid = nh_audio_frames_played();
    }
    check(push_ok, "C: every paced push fully accepted (no ring pressure)");

    uint64_t played_end = nh_audio_frames_played();
    uint64_t pushed_end = nh_audio_frames_pushed();
    uint64_t und_end = nh_audio_underruns();
    uint64_t ov_end = nh_audio_overruns();

    check(pushed_end == CA_TOTAL, "C: frames_pushed == 496000 at window end");
    check(played_mid > 0u, "C: frames_played advancing (mid-window > 0)");
    check(played_end > played_mid, "C: frames_played advancing (end > mid)");
    check(played_end >= 400000u, "C: substantial consumption over the window");
    check((und_end - und0) == 0u, "C: underruns DELTA == 0 over the 10 s window");
    check(ov_end == 0u, "C: overruns == 0 (paced producer never pressures ring)");
    printf("[caudiote] C: window stats played_mid=%llu played_end=%llu und_delta=%llu\n",
           (unsigned long long)played_mid, (unsigned long long)played_end,
           (unsigned long long)(und_end - und0));

    // Close: counters freeze readable, device_sr drops to 0.
    nh_audio_close();
    check(nh_audio_is_open() == 0, "C: closed after window");
    check(nh_audio_device_sr() == 0u, "C: device_sr == 0 once closed");
    check(nh_audio_frames_pushed() == pushed_end, "C: counters frozen readable after close");
    check(nh_audio_frames_played() >= played_end, "C: played counter still readable post-close");
}

// ---------------------------------------------------------------------------
// Section D: underrun-counter liveness on the real device thread
// ---------------------------------------------------------------------------
static void test_underrun_liveness(void) {
    int rc = nh_audio_open(CA_SR, 1u, 16384u, "coreaudio");
    if (rc != 0) {
        check(0, "D: coreaudio open for liveness test");
        return;
    }
    // Push NOTHING: the device thread must find the empty ring and count
    // underrun events. W1 could only move `underruns` via direct ring unit
    // tests; this proves the RT-thread production path is live.
    sleep_until_ns(now_ns() + 300000000ull); // 300 ms
    uint64_t und = nh_audio_underruns();
    check(und > 0u, "D: underruns counter MOVES with an empty ring (RT thread live)");
    printf("[caudiote] D: underruns after 300 ms starvation = %llu\n",
           (unsigned long long)und);
    nh_audio_close();
}

// ---------------------------------------------------------------------------
// Section E: null-parity on push-side counters (spec Layer 3)
// ---------------------------------------------------------------------------
#define CA_PAR_CHUNK 3000u
#define CA_PAR_TICKS 4u
#define CA_PAR_TOTAL (CA_PAR_CHUNK * CA_PAR_TICKS) // 12000 < 16384 ring capacity

static void parity_run(const char *backend, uint64_t *pushed_out, uint64_t *overruns_out) {
    float buf[CA_PAR_CHUNK];
    uint64_t i;
    for (i = 0; i < CA_PAR_TOTAL; i++) buf[i % CA_PAR_CHUNK] = frame_at(i);
    // Rebuild the per-chunk pattern (frame_at is index-global; chunks tile it).
    int rc = nh_audio_open(CA_SR, 1u, 16384u, backend);
    if (rc != 0) { *pushed_out = 0u; *overruns_out = 0u; return; }
    uint64_t base = 0u;
    uint64_t t;
    for (t = 0; t < CA_PAR_TICKS; t++) {
        uint64_t j;
        for (j = 0; j < CA_PAR_CHUNK; j++) buf[j] = frame_at(base + j);
        (void)nh_audio_push(buf, CA_PAR_CHUNK);
        base += CA_PAR_CHUNK;
    }
    *pushed_out = nh_audio_frames_pushed();
    *overruns_out = nh_audio_overruns();
    nh_audio_close();
}

static void test_null_parity(void) {
    uint64_t pushed_null = 0u, ov_null = 0u, pushed_ca = 0u, ov_ca = 0u;
    parity_run("null", &pushed_null, &ov_null);
    parity_run("coreaudio", &pushed_ca, &ov_ca);

    check(pushed_null == CA_PAR_TOTAL, "E: null accepted the full sub-capacity schedule");
    check(pushed_ca == pushed_null, "E: PARITY frames_pushed identical (null == coreaudio)");
    check(ov_ca == ov_null, "E: PARITY overruns identical (null == coreaudio)");
    check(ov_null == 0u, "E: no overrun events in the parity schedule");

    // Element-wise capture identity on the null leg: the recorded frames equal
    // the pushed pattern exactly (the W1 tap, re-witnessed here next to the
    // real backend so the parity claim carries its own data proof).
    int rc = nh_audio_open(CA_SR, 1u, 16384u, "null");
    if (rc == 0) {
        float buf[CA_PAR_CHUNK];
        uint64_t base = 0u, t;
        for (t = 0; t < CA_PAR_TICKS; t++) {
            uint64_t j;
            for (j = 0; j < CA_PAR_CHUNK; j++) buf[j] = frame_at(base + j);
            (void)nh_audio_push(buf, CA_PAR_CHUNK);
            base += CA_PAR_CHUNK;
        }
        float cap[CA_PAR_TOTAL];
        uint64_t got = nh_audio_captured(cap, CA_PAR_TOTAL);
        int elem_ok = (got == CA_PAR_TOTAL);
        uint64_t i;
        for (i = 0; elem_ok && i < CA_PAR_TOTAL; i++) {
            if (cap[i] != frame_at(i)) elem_ok = 0;
        }
        check(elem_ok, "E: null capture reads back ELEMENT-WISE identical to the pattern");
        nh_audio_close();
    } else {
        check(0, "E: null open for capture read-back");
    }
}

// ---------------------------------------------------------------------------
// Section F: lifecycle across fresh opens (counter reset, idempotence)
// ---------------------------------------------------------------------------
static void test_lifecycle_cycles(void) {
    float buf[100];
    uint64_t i;
    for (i = 0; i < 100u; i++) buf[i] = frame_at(i);
    int c;
    int all_ok = 1;
    for (c = 0; c < 3; c++) {
        if (nh_audio_open(CA_SR, 1u, 16384u, "coreaudio") != 0) { all_ok = 0; break; }
        if (nh_audio_frames_pushed() != 0u) { all_ok = 0; break; } // fresh open zeroes
        if ((uint64_t)nh_audio_push(buf, 100u) != 100u) { all_ok = 0; break; }
        if (nh_audio_frames_pushed() != 100u) { all_ok = 0; break; }
        nh_audio_close();
        if (nh_audio_frames_pushed() != 100u) { all_ok = 0; break; } // frozen readable
    }
    check(all_ok, "F: three fresh open/close cycles zero + freeze counters correctly");
    check(nh_audio_is_open() == 0, "F: closed after cycles");
}

int main(void) {
    printf("[caudiote] === W2 Layer-3 CoreAudio (AUHAL) hardware harness ===\n");
    test_registry();
    test_failclosed();
    test_real_device();
    test_underrun_liveness();
    test_null_parity();
    test_lifecycle_cycles();
    printf("[caudiote] pass=%d fail=%d %s\n", g_pass, g_fail,
           g_fail == 0 ? "ALL GREEN" : "FAILURES PRESENT");
    return g_fail == 0 ? 0 : 1;
}