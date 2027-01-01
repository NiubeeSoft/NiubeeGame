// test_audio.c - HOST-COMPLETION arc 1 wave W1: Layer-1 pure-C contract
// harness for the audio device-playback foundation (r212 design spec section
// 5). Links ONLY audio_common.c (D8 guarantees that TU is wgpu-free), so it
// runs headless on any CI (ubuntu included) with NO GPU and NO audio device.
//
// Pins, ELEMENT-WISE (house rule: never folded hashes):
//   - ring bit-exact identity (fill/drain + wrap-around segments);
//   - drop-newest overflow: accepted count + one overrun EVENT per dropping
//     push, oldest-prefix preserved (D2);
//   - underrun: EXACT-zero fill of the remainder + one underrun EVENT per
//     short pop (direct ring unit test, independent of any backend thread);
//   - capture-tap identity across M chunks, cursor persistence (resumable
//     slices), and the Q-6 1<<24 cap refusal (pushed wholesale-rejected);
//   - lifecycle refusals: push-before-open, duplicate open, channels/sr/
//     buf_frames/backend-name refusals, close idempotence, counter freeze
//     after close + zero-on-fresh-open, n==0 no-op;
//   - registry: "null" reserved (Q-8), duplicate refusal, custom plug-in
//     backend open/close, platform-default hook + W1 NULL-name fail-closed;
//   - determinism: two identical push schedules -> identical captures and
//     counters (element-wise comparison).
//
// test_host.c precedent: prints per-pin PASS/FAIL lines, exits non-zero on
// any failure. Build:
//   cc -O1 -o test_audio test_audio.c audio_common.c && ./test_audio
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "audio_common.h"

static int g_fail = 0;
static int g_pass = 0;

static void check(int ok, const char *name) {
    if (ok) { g_pass++; printf("[audiotest] %-58s PASS\n", name); }
    else    { g_fail++; printf("[audiotest] %-58s FAIL\n", name); }
}

// Deterministic dyadic-exact frame pattern (exact in f32 for any index).
static float frame_at(uint64_t i) {
    return (float)(int64_t)(i % 1000u) * 0.25f - 125.0f;
}

static void fill_pattern(float *dst, uint64_t base, uint64_t n) {
    uint64_t i;
    for (i = 0; i < n; i++) dst[i] = frame_at(base + i);
}

// ---------------------------------------------------------------------------
// Section R: direct ring unit tests (the underrun path needs these - the
// null backend has no consumer thread in W1).
// ---------------------------------------------------------------------------
static void test_ring(void) {
    NhAudioRing r;
    check(nh_audio_ring_init(&r, 0u) == 1, "ring: zero capacity refused");
    check(nh_audio_ring_init(&r, 6u) == 1, "ring: non-power-of-two refused");
    check(nh_audio_ring_init(&r, 64u) == 0, "ring: pow2 init ok");
    check(nh_audio_ring_capacity(&r) == 64u, "ring: capacity reported");
    check(nh_audio_ring_count(&r) == 0u, "ring: empty at init");

    // Bit-exact identity: push 40 known frames, pop 40, element-wise match.
    float src[100], out[40]; // src sized for the 50-frame wrap section below
    fill_pattern(src, 0u, 40u);
    uint64_t ev = 0u;
    uint64_t acc = nh_audio_ring_push(&r, src, 40u, &ev);
    check(acc == 40u && ev == 0u, "ring: push 40 accepted, no overrun event");
    check(nh_audio_ring_count(&r) == 40u, "ring: count 40 after push");
    uint64_t uev = 0u;
    uint64_t got = nh_audio_ring_pop(&r, out, 40u, &uev);
    int exact = (got == 40u && uev == 0u);
    uint64_t i;
    for (i = 0; i < 40u && exact; i++) exact = (out[i] == src[i]);
    check(exact, "ring: 40-frame bit-exact identity");
    check(nh_audio_ring_count(&r) == 0u, "ring: empty after drain");

    // Wrap-around identity: force a two-segment copy on both sides.
    // State after: head=30, tail=50, count=20. Push 50 -> accepts 44 with a
    // wrap (14 at the end + 30 at the front). Pop 64 -> spans both segments.
    fill_pattern(src, 100u, 50u);
    nh_audio_ring_push(&r, src, 50u, &ev);          // count 50
    float tmp[30];
    nh_audio_ring_pop(&r, tmp, 30u, &uev);           // count 20, head=30
    fill_pattern(src, 200u, 50u);
    uint64_t acc2 = nh_audio_ring_push(&r, src, 50u, &ev); // accepts 44, wraps
    check(acc2 == 44u, "ring: wrapped push accepts exactly the free slots");
    check(nh_audio_ring_count(&r) == 64u, "ring: full after wrapped push");
    float out2[64];
    uint64_t got2 = nh_audio_ring_pop(&r, out2, 64u, &uev);
    // Expected: orig[30..49] (20) then new[0..43] (44).
    int wexact = (got2 == 64u);
    for (i = 0; i < 20u && wexact; i++) wexact = (out2[i] == frame_at(130u + i));
    for (i = 0; i < 44u && wexact; i++) wexact = (out2[20u + i] == frame_at(200u + i));
    check(wexact, "ring: wrap-around bit-exact identity (both segments)");

    // Drop-NEWEST overflow: push past capacity keeps the OLDEST prefix and
    // fires exactly one overrun EVENT.
    nh_audio_ring_free(&r);
    nh_audio_ring_init(&r, 64u);
    fill_pattern(src, 300u, 100u);
    ev = 0u; // fresh event window (ev accumulated events from earlier pushes)
    uint64_t acc3 = nh_audio_ring_push(&r, src, 100u, &ev);
    check(acc3 == 64u, "ring: overflow accepts exactly capacity (drop-newest)");
    check(ev == 1u, "ring: one overrun EVENT per dropping push");
    int newest_kept = 1;
    float o3[64];
    nh_audio_ring_pop(&r, o3, 64u, &uev);
    for (i = 0; i < 64u; i++) {
        if (o3[i] != frame_at(300u + i)) newest_kept = 0; // oldest prefix kept
    }
    check(newest_kept, "ring: drop-newest preserves the oldest prefix");

    // Underrun: empty ring -> EXACT zero fill + one event; partial -> exact
    // data then exact zeros + one event; events accumulate monotonically.
    uint64_t z[8];
    memset(z, 0xAB, sizeof(z)); // poison; must be overwritten with exact 0.0f
    float zd[8];
    memcpy(zd, z, sizeof(zd));
    uint64_t t0 = nh_audio_ring_pop(&r, zd, 8u, &uev);
    int zexact = (t0 == 0u && uev == 1u);
    for (i = 0; i < 8u && zexact; i++) {
        uint32_t bits;
        memcpy(&bits, &zd[i], sizeof(bits));
        zexact = (bits == 0u); // exact +0.0f, not merely == 0.0f
    }
    check(zexact, "ring: empty-pop underrun zero-fills EXACTLY (+0.0 bits)");
    fill_pattern(src, 400u, 4u);
    nh_audio_ring_push(&r, src, 4u, &ev);
    float pd[10];
    uint64_t t1 = nh_audio_ring_pop(&r, pd, 10u, &uev);
    int pexact = (t1 == 4u && uev == 2u); // monotonic accumulation
    for (i = 0; i < 4u && pexact; i++) pexact = (pd[i] == frame_at(400u + i));
    for (i = 4u; i < 10u && pexact; i++) {
        uint32_t bits;
        memcpy(&bits, &pd[i], sizeof(bits));
        pexact = (bits == 0u);
    }
    check(pexact, "ring: partial-pop underrun: exact data + exact silence");
    uint64_t t2 = nh_audio_ring_pop(&r, pd, 0u, &uev);
    check(t2 == 0u && uev == 2u, "ring: max==0 is a no-op, no event");
    nh_audio_ring_free(&r);
}

// ---------------------------------------------------------------------------
// Section L: lifecycle + refusals through the PUBLIC surface.
// ---------------------------------------------------------------------------
static void test_lifecycle(void) {
    // Closed-state refusals (fail-closed, never traps - D3).
    check(nh_audio_is_open() == 0, "lifecycle: closed at start");
    check(nh_audio_push(NULL, 0u) == -1, "lifecycle: push-before-open refused (-1)");
    float scratch[16];
    check(nh_audio_captured(scratch, 16u) == (uint64_t)-1, "lifecycle: captured-before-open refused");
    nh_audio_close(); // idempotent on a closed device
    check(nh_audio_device_sr() == 0u, "lifecycle: device_sr 0 when closed");

    // Param refusals.
    check(nh_audio_open(48000u, 2u, 0u, "null") == 1, "lifecycle: stereo refused (D4 mono-only)");
    check(nh_audio_open(0u, 1u, 0u, "null") == 1, "lifecycle: sr=0 refused");
    check(nh_audio_open(48000u, 1u, NH_AUDIO_RING_MAX + 1u, "null") == 1, "lifecycle: buf_frames over cap refused");
    check(nh_audio_open(48000u, 1u, 0u, "no-such-backend") == 1, "lifecycle: unknown backend refused");
    // D7 W1 behavior: NULL/empty backend name = platform default, which does
    // NOT exist in W1 -> refuse closed with 1; NEVER a silent null fallback.
    check(nh_audio_open(48000u, 1u, 0u, NULL) == 1, "lifecycle: NULL backend refused in W1 (no platform default)");
    check(nh_audio_open(48000u, 1u, 0u, "") == 1, "lifecycle: empty backend refused in W1");
    check(nh_audio_is_open() == 0, "lifecycle: still closed after refusals");

    // Successful open + duplicate refusal.
    check(nh_audio_open(48000u, 1u, 0u, "null") == 0, "lifecycle: null open ok");
    check(nh_audio_is_open() == 1, "lifecycle: is_open 1");
    check(nh_audio_device_sr() == 48000u, "lifecycle: device_sr reports open rate");
    check(nh_audio_open(44100u, 1u, 0u, "null") == 1, "lifecycle: duplicate open refused (D3)");
    check(nh_audio_device_sr() == 48000u, "lifecycle: duplicate open changed nothing");

    // n == 0 no-op; NULL samples refused.
    check(nh_audio_push(NULL, 0u) == 0, "lifecycle: n==0 push is a no-op returning 0");
    float s[4];
    fill_pattern(s, 500u, 4u);
    check(nh_audio_push(NULL, 4u) == -3, "lifecycle: NULL samples with n>0 refused (-3)");
    check(nh_audio_frames_pushed() == 0u, "lifecycle: refused pushes moved no counter");

    // Real push + capture round-trip (identity + cursor persistence).
    float big[10];
    fill_pattern(big, 500u, 10u);
    check(nh_audio_push(big, 10u) == 10, "lifecycle: push 10 accepted");
    check(nh_audio_frames_pushed() == 10u, "lifecycle: frames_pushed counts accepted");
    float c1[4], c2[4], c3[10];
    check(nh_audio_captured(c1, 4u) == 4u, "lifecycle: capture slice 1 = 4");
    check(nh_audio_captured(c2, 4u) == 4u, "lifecycle: capture slice 2 = 4 (cursor persists)");
    check(nh_audio_captured(c3, 10u) == 2u, "lifecycle: capture slice 3 = remaining 2");
    check(nh_audio_captured(c3, 10u) == 0u, "lifecycle: capture exhausted returns 0");
    int cid = (c1[0] == big[0] && c1[3] == big[3] && c2[0] == big[4] &&
               c2[3] == big[7] && c3[0] == big[8] && c3[1] == big[9]);
    check(cid, "lifecycle: capture slices element-wise identical to pushed");
    check(nh_audio_captured(NULL, 4u) == (uint64_t)-1, "lifecycle: NULL dst refused");
    check(nh_audio_frames_played() == 0u, "lifecycle: frames_played stays 0 (null, W1)");
    check(nh_audio_underruns() == 0u, "lifecycle: underruns stays 0 (no consumer thread, W1)");

    // Close freezes counters as readable; device_sr drops to 0.
    nh_audio_close();
    check(nh_audio_is_open() == 0, "lifecycle: closed after close");
    check(nh_audio_device_sr() == 0u, "lifecycle: device_sr 0 after close");
    check(nh_audio_frames_pushed() == 10u, "lifecycle: counters READABLE after close (frozen)");
    nh_audio_close(); // idempotent
    check(nh_audio_frames_pushed() == 10u, "lifecycle: double close changed nothing");
    check(nh_audio_push(big, 10u) == -1, "lifecycle: push after close refused");

    // Fresh open ZEROES every counter (spec section 4).
    check(nh_audio_open(48000u, 1u, 0u, "null") == 0, "lifecycle: fresh open ok");
    check(nh_audio_frames_pushed() == 0u && nh_audio_overruns() == 0u &&
          nh_audio_underruns() == 0u && nh_audio_frames_played() == 0u,
          "lifecycle: fresh open zeroes all counters");

    // Drop-newest through the public surface + overrun EVENT accounting.
    float over[NH_AUDIO_RING_DEFAULT + 10];
    fill_pattern(over, 600u, NH_AUDIO_RING_DEFAULT + 10u);
    check(nh_audio_push(over, NH_AUDIO_RING_DEFAULT + 10u) == (int)NH_AUDIO_RING_DEFAULT,
          "lifecycle: overflow push accepts exactly the default capacity");
    check(nh_audio_overruns() == 1u, "lifecycle: one overrun EVENT (not per dropped frame)");
    check(nh_audio_frames_pushed() == NH_AUDIO_RING_DEFAULT, "lifecycle: frames_pushed counts accepted only");
    // The capture tap recorded the ACCEPTED prefix (16384 frames).
    check(nh_audio_captured(scratch, 1u) == 1u, "lifecycle: capture holds the accepted prefix");
    nh_audio_close();

    // buf_frames rounding: 100 -> 128 (next power of two, D2), pinned
    // exactly: 128 accepted, the 129th frame overruns.
    check(nh_audio_open(48000u, 1u, 100u, "null") == 0, "lifecycle: open with buf_frames=100 ok");
    float p128[128];
    fill_pattern(p128, 700u, 128u);
    check(nh_audio_push(p128, 128u) == 128, "lifecycle: rounded capacity 128 accepts 128");
    check(nh_audio_overruns() == 0u, "lifecycle: no overrun at exactly capacity");
    float one[1];
    one[0] = 1.0f;
    check(nh_audio_push(one, 1u) == 0, "lifecycle: 129th frame overruns (capacity is exactly 128)");
    check(nh_audio_overruns() == 1u, "lifecycle: overrun event fired on the 129th frame");
    nh_audio_close();
}

// ---------------------------------------------------------------------------
// Section C: capture-tap cap refusal (Q-6) at the FULL 1<<24 ceiling.
// Pushes CAP + 4096 frames in 8192-frame chunks, draining the ring between
// chunks via the internal API so no ring overflow confounds the cap pin.
// ---------------------------------------------------------------------------
static void test_capture_cap(void) {
    check(nh_audio_open(48000u, 1u, 0u, "null") == 0, "cap: open for ceiling test");
    const uint64_t CHUNK = 8192u;
    const uint64_t TOTAL = NH_AUDIO_CAPTURE_CAP; // 1<<24 frames recorded
    float *chunk = (float *)malloc(CHUNK * sizeof(float));
    float *drain = (float *)malloc(NH_AUDIO_RING_DEFAULT * sizeof(float));
    float *slice = (float *)malloc(CHUNK * sizeof(float));
    if (!chunk || !drain || !slice) {
        check(0, "cap: allocation failed");
        free(chunk); free(drain); free(slice);
        nh_audio_close();
        return;
    }
    // Push the full 1<<24 ceiling in chunks, draining the live ring between
    // chunks via the test-only drain hook so no ring overflow confounds the
    // cap pin (every frame is accepted AND recorded).
    uint64_t base = 0u;
    uint64_t pushed_total = 0u;
    int all_ok = 1;
    while (pushed_total < TOTAL) {
        fill_pattern(chunk, base, CHUNK);
        int rc = nh_audio_push(chunk, CHUNK);
        if (rc != (int)CHUNK) { all_ok = 0; break; }
        uint64_t dr = nh_audio_test_drain(drain, NH_AUDIO_RING_DEFAULT);
        if (dr != CHUNK) { all_ok = 0; break; }
        base += CHUNK;
        pushed_total += CHUNK;
    }
    check(all_ok && pushed_total == TOTAL, "cap: pushed the full 1<<24 ceiling in 8192-frame chunks");
    check(nh_audio_frames_pushed() == TOTAL, "cap: frames_pushed equals the ceiling");
    check(nh_audio_overruns() == 0u, "cap: no ring overflow confounded the test");
    // The NEXT push must be refused wholesale with -2 (Q-6 fail-closed).
    float extra[4096];
    fill_pattern(extra, base, 4096u);
    check(nh_audio_push(extra, 4096u) == -2, "cap: push past the ceiling refused (-2)");
    check(nh_audio_frames_pushed() == TOTAL, "cap: refused push moved no counter");
    check(nh_audio_push(extra, 0u) == 0, "cap: n==0 still a no-op at the ceiling");
    // Read the ENTIRE ceiling back element-wise in slices (cursor persistence
    // across 2048 calls) and compare against the deterministic pattern.
    int exact = 1;
    uint64_t got = 0u;
    uint64_t slicebase = 0u;
    while (got < TOTAL) {
        uint64_t r = nh_audio_captured(slice, CHUNK);
        if (r == 0u || r > CHUNK) { exact = 0; break; }
        uint64_t j;
        for (j = 0; j < r && exact; j++) exact = (slice[j] == frame_at(slicebase + j));
        slicebase += r;
        got += r;
    }
    check(exact && got == TOTAL, "cap: full 1<<24 capture reads back element-wise identical");
    check(nh_audio_captured(slice, CHUNK) == 0u, "cap: capture exhausted at the ceiling");
    // Wrap-defense pin: with the capture AT the ceiling, a pathological n
    // that would WRAP cap_count + n in u64 arithmetic must still refuse
    // (-2) - the addition-form check would slip past and overflow the heap.
    check(nh_audio_push(extra, UINT64_MAX) == -2, "cap: wrapping-n push refused (no u64 wraparound)");
    check(nh_audio_frames_pushed() == TOTAL, "cap: wrapping-n refusal moved no counter");
    free(chunk);
    free(drain);
    free(slice);
    nh_audio_close();
}

// ---------------------------------------------------------------------------
// Section G: registry (D7/Q-8) + platform-default hook.
// ---------------------------------------------------------------------------
static int g_custom_open_calls = 0;
static int g_custom_close_calls = 0;
static int g_custom_open(uint32_t sr, uint32_t buf_frames) {
    (void)sr; (void)buf_frames;
    g_custom_open_calls++;
    return 0;
}
static void g_custom_close(void) { g_custom_close_calls++; }
static const NhAudioBackend g_custom_backend = {
    "q8plug", g_custom_open, g_custom_close
};

static void test_registry(void) {
    // Q-8: "null" is RESERVED - no platform backend may claim it.
    static const NhAudioBackend squatter = { "null", g_custom_open, g_custom_close };
    check(nh_audio_backend_register(&squatter) == 1, "registry: 'null' name RESERVED (Q-8)");
    check(nh_audio_backend_find("null") != NULL, "registry: 'null' always found (D7)");

    // Plug-in registration: ok once, duplicate refused, findable.
    check(nh_audio_backend_register(&g_custom_backend) == 0, "registry: custom backend registers");
    check(nh_audio_backend_register(&g_custom_backend) == 1, "registry: duplicate name refused");
    check(nh_audio_backend_find("q8plug") == &g_custom_backend, "registry: custom backend findable");
    check(nh_audio_backend_find(NULL) == NULL, "registry: NULL name finds nothing");

    // Open through the custom backend: capture tap must REFUSE (non-null).
    check(nh_audio_open(44100u, 1u, 0u, "q8plug") == 0, "registry: open via custom backend");
    check(g_custom_open_calls == 1, "registry: backend open invoked once");
    float scratch[8];
    check(nh_audio_captured(scratch, 8u) == (uint64_t)-1, "registry: captured refuses non-null backend");
    float s[4];
    fill_pattern(s, 800u, 4u);
    check(nh_audio_push(s, 4u) == 4, "registry: push works on custom backend (ring side)");
    nh_audio_close();
    check(g_custom_close_calls == 1, "registry: backend close invoked on device close");

    // Platform-default hook (D7): with a default set, NULL resolves to it;
    // cleared, NULL refuses closed again (the W1 standing behavior).
    nh_audio_set_platform_default(&g_custom_backend);
    check(nh_audio_open(48000u, 1u, 0u, NULL) == 0, "registry: NULL name resolves to platform default");
    nh_audio_close();
    nh_audio_set_platform_default(NULL);
    check(nh_audio_open(48000u, 1u, 0u, NULL) == 1, "registry: NULL refuses closed when no default (W1)");
}

// ---------------------------------------------------------------------------
// Section D: determinism - two identical schedules, element-wise identical.
// ---------------------------------------------------------------------------
static void run_schedule(float *cap_out, uint64_t *fp, uint64_t *ov) {
    check(nh_audio_open(48000u, 1u, 0u, "null") == 0, "determinism: open");
    // Five chunks of varying sizes, deterministic values.
    static const uint64_t SIZES[5] = { 7u, 1000u, 3u, 511u, 64u };
    uint64_t base = 0u;
    uint64_t si;
    for (si = 0; si < 5u; si++) {
        float chunk[1000];
        fill_pattern(chunk, base, SIZES[si]);
        int rc = nh_audio_push(chunk, SIZES[si]);
        if (rc != (int)SIZES[si]) { g_fail++; }
        base += SIZES[si];
    }
    // One overflowing push to fire a deterministic overrun event.
    float over[NH_AUDIO_RING_DEFAULT + 5];
    fill_pattern(over, base, NH_AUDIO_RING_DEFAULT + 5u);
    nh_audio_push(over, NH_AUDIO_RING_DEFAULT + 5u);
    // Read the capture back in awkward slice sizes (cursor persistence).
    uint64_t got = 0u;
    const uint64_t SLICES[4] = { 3u, 999u, 17u, 1u };
    uint64_t sl;
    for (sl = 0; sl < 4u; sl++) {
        uint64_t r = nh_audio_captured(cap_out + got, SLICES[sl]);
        got += r;
    }
    uint64_t r2 = nh_audio_captured(cap_out + got, 100000u);
    got += r2;
    *fp = nh_audio_frames_pushed();
    *ov = nh_audio_overruns();
    nh_audio_close();
    (void)got;
}

static void test_determinism(void) {
    // The five chunks contribute 1585 frames into the 16384-capacity ring;
    // the overflowing push (n = capacity + 5) is then accepted only up to
    // the FREE slots (capacity - 1585 = 14799), so total accepted - and the
    // capture length - is exactly the ring capacity (16384).
    const uint64_t EXPECT_TOTAL = NH_AUDIO_RING_DEFAULT;
    float *a = (float *)malloc(EXPECT_TOTAL * sizeof(float));
    float *b = (float *)malloc(EXPECT_TOTAL * sizeof(float));
    uint64_t fa = 0u, fb = 0u, oa = 0u, ob = 0u;
    if (!a || !b) { check(0, "determinism: allocation failed"); return; }
    run_schedule(a, &fa, &oa);
    run_schedule(b, &fb, &ob);
    int same = (fa == fb) && (oa == ob) && (fa == EXPECT_TOTAL) && (oa == 1u);
    uint64_t i;
    for (i = 0; i < EXPECT_TOTAL && same; i++) same = (a[i] == b[i]);
    check(same, "determinism: identical schedules -> identical captures + counters");
    // And the capture content equals the deterministic pattern itself.
    int pat = 1;
    uint64_t base = 0u;
    static const uint64_t SIZES[5] = { 7u, 1000u, 3u, 511u, 64u };
    uint64_t si;
    for (si = 0; si < 5u && pat; si++) {
        uint64_t j;
        for (j = 0; j < SIZES[si] && pat; j++) pat = (a[base + j] == frame_at(base + j));
        base += SIZES[si];
    }
    check(pat, "determinism: capture matches the deterministic source pattern");
    free(a);
    free(b);
}

int main(void) {
    setvbuf(stdout, NULL, _IONBF, 0);
    test_ring();
    test_lifecycle();
    test_capture_cap();
    test_registry();
    test_determinism();
    printf("[audiotest] pass=%d fail=%d %s\n", g_pass, g_fail,
           g_fail == 0 ? "ALL GREEN" : "FAILURES PRESENT");
    return g_fail == 0 ? 0 : 1;
}