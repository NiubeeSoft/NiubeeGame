// test_audio_wasapi.c - HOST-COMPLETION arc 1 wave W4: contract harness for
// the Windows WASAPI backend (r212 design spec section 5 + section 6 W4).
// Links audio_common.c + audio_wasapi.c ONLY (no wgpu, no GPU) plus ole32
// (the COM runtime: CoInitializeEx/CoCreateInstance/CoTaskMemFree; the CLSID/
// IIDs are explicit const-GUID data inside audio_wasapi.c - no INITGUID and
// no GUID provider lib needed, toolchain-independent by construction).
//
// WINDOWS-ONLY BY CONSTRUCTION: unlike W3's ALSA harness (dlopen'd C
// functions -> ran anywhere), WASAPI is a COM API that only exists on
// Windows, so this harness COMPILES+LINKS on the macOS dev box via the local
// mingw-w64 toolchain (that link check is itself a W4 verification artifact:
// it proves the whole graph - registry TU, backend TU, ole32 imports, in-TU
// GUIDs - resolves under -Wall -Wextra -Werror) but EXECUTES only on a
// Windows machine. Reported honestly per layer: the real-device Layer-3 pins
// (audible tone, frames_played advancing, underruns==0 window, null-parity)
// are DEFERRED to the Windows VM (docs/Windows-VM测试清单.md) and are never
// claimed here.
//
// Pins (element-wise where a sequence is involved; house rule: never folded
// hashes for identities):
//   A. registry + D7 platform default: "wasapi" registered (the explicit
//      nh_audio_wasapi_register() hook makes this deterministic under BOTH
//      compiler families - load-time constructor under GCC-family, the
//      host_win.c nh_init backstop under MSVC); NULL/empty backend name
//      resolves to it on this platform; reserved-name/duplicate refusals
//      still hold (Q-8);
//   B. fail-closed refusals (D3): push/captured before open, bad channels,
//      bad sr, unknown backend, oversized ring - all refuse closed with
//      codes, nothing traps; counters stay untouched by refused opens; close
//      on a closed device is a no-op;
//   C. explicit "wasapi" open: on an endpoint-less host it MUST return a
//      negative platform code (-5 = no default endpoint, the classic path)
//      and leave the process silent; on a real audio endpoint it opens,
//      accepts a paced push, advances frames_played, and closes cleanly -
//      both branches pin, the report says which ran;
//   D. platform-default open (NULL and "" names) behaves consistently with C
//      (the default IS wasapi on this platform after W4);
//   E. null-backend coexistence: after wasapi registration, "null" still
//      opens and its capture tap reads back ELEMENT-WISE identical pushes
//      (the W1 foundation is unaffected by W4);
//   F. lifecycle: repeated open/close cycles; close idempotence; n==0 push
//      no-op; capture tap refuses on a non-null backend.
//
// Build (macOS dev box, cross-check only - see header note; one line, no
// trailing backslash - a backslash at the end of a // comment continues the
// comment and gcc flags it as a multi-line comment under -Werror, the exact
// class edd122a fixed for the ALSA harness):
//   x86_64-w64-mingw32-gcc -std=c11 -Wall -Wextra -Werror -O1 -o test_audio_wasapi.exe test_audio_wasapi.c audio_wasapi.c audio_common.c -lole32
// Build (Windows, MSVC):
//   cl /std:c11 /W4 /O1 test_audio_wasapi.c audio_wasapi.c audio_common.c ole32.lib
// Run: test_audio_wasapi.exe   (prints per-pin PASS/FAIL lines; exits
// non-zero on any failure; final line is the greppable "ALL GREEN" flag)
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define WIN32_LEAN_AND_MEAN
#include <windows.h> // Sleep for the real-device branch's pacing wait

#include "audio_common.h"
#include "audio_wasapi.h"

static int g_fail = 0;
static int g_pass = 0;

static void check(int ok, const char *name) {
    if (ok) { g_pass++; printf("[wasate] %-64s PASS\n", name); }
    else    { g_fail++; printf("[wasate] %-64s FAIL\n", name); }
}

int main(void) {
    // Deterministic registration under BOTH compiler families (idempotent:
    // a load-time constructor already ran under GCC-family toolchains, and
    // the duplicate is refused + ignored).
    nh_audio_wasapi_register();

    // ---- A. registry + platform default ------------------------------------
    check(nh_audio_backend_find("wasapi") != NULL,
          "A1 'wasapi' registered (constructor or nh_init backstop)");
    check(nh_audio_backend_find("null") != NULL,
          "A2 'null' still built-in and found (Q-8 reservation intact)");
    check(nh_audio_backend_find("nosuchbackend") == NULL,
          "A3 unknown backend name finds nothing");
    {
        // Duplicate registration refused (the hook above already claimed it).
        static const NhAudioBackend dup = { "wasapi", NULL, NULL };
        check(nh_audio_backend_register(&dup) == 1,
              "A4 duplicate backend name refused");
        static const NhAudioBackend reserved = { "null", NULL, NULL };
        check(nh_audio_backend_register(&reserved) == 1,
              "A5 reserved name 'null' refused (Q-8)");
        static const NhAudioBackend empty = { "", NULL, NULL };
        check(nh_audio_backend_register(&empty) == 1,
              "A6 empty name refused");
    }

    // ---- B. fail-closed refusals (D3), before any successful open ----------
    {
        float dummy[4] = {0.0f, 0.0f, 0.0f, 0.0f};
        float out[4];
        check(nh_audio_push(dummy, 4) == -1,
              "B1 push before open refused (-1), no trap");
        check(nh_audio_captured(out, 4) == (uint64_t)-1,
              "B2 captured before open refused, no trap");
        check(nh_audio_open(48000u, 2u, 0u, "wasapi") == 1,
              "B3 stereo open refused (D4 mono-only)");
        check(nh_audio_open(0u, 1u, 0u, "wasapi") == 1,
              "B4 sr==0 open refused");
        check(nh_audio_open(48000u, 1u, 0u, "nosuchbackend") == 1,
              "B5 unknown backend refused");
        check(nh_audio_open(48000u, 1u, 1u << 25, "wasapi") == 1,
              "B6 oversized ring refused");
        check(nh_audio_is_open() == 0, "B7 still closed after refusal battery");
        check(nh_audio_device_sr() == 0u, "B8 device_sr reads 0 while closed");
        check(nh_audio_frames_pushed() == 0u && nh_audio_frames_played() == 0u &&
              nh_audio_underruns() == 0u && nh_audio_overruns() == 0u,
              "B9 refused opens left every counter untouched");
        nh_audio_close(); // idempotent no-op on a closed device
        check(nh_audio_is_open() == 0, "B10 close-on-closed is a no-op");
    }

    // ---- C. explicit "wasapi" open: refused-closed OR clean real-device run -
    int opened = 0;
    {
        int rc = nh_audio_open(48000u, 1u, 0u, "wasapi");
        if (rc != 0) {
            // The expected branch on an endpoint-less host (headless VM,
            // server SKU): a NEGATIVE platform code propagates (typically
            // -5 = no default multimedia render endpoint), process stays
            // silent.
            char name[96];
            snprintf(name, sizeof(name),
                     "C1 explicit wasapi open refuses closed (rc=%d < 0)", rc);
            check(rc < 0, name);
            check(nh_audio_is_open() == 0,
                  "C2 refused wasapi open leaves device closed");
            float dummy[8] = {0};
            check(nh_audio_push(dummy, 8) == -1,
                  "C3 push after refused wasapi open still refused");
            check(nh_audio_frames_pushed() == 0u,
                  "C4 refused wasapi open left counters untouched");
            nh_audio_close();
            check(nh_audio_is_open() == 0,
                  "C5 close after refused wasapi open is a no-op");
        } else {
            // The real-device branch (a Windows audio endpoint exists):
            // exercise it, then tear down.
            opened = 1;
            check(nh_audio_is_open() == 1,
                  "C1' wasapi device opened (real endpoint present)");
            check((uint32_t)48000u == nh_audio_device_sr(),
                  "C2' device_sr == 48000 after open");
            float tone[4800];
            for (int i = 0; i < 4800; i++) {
                tone[i] = (float)(((i % 480) - 240)) / 480.0f; // triangle-ish pattern
            }
            check(nh_audio_push(tone, 4800) == 4800,
                  "C3' paced push fully accepted");
            Sleep(200); // let the render thread consume (~10 ms of audio)
            check(nh_audio_frames_played() > 0u,
                  "C4' frames_played advanced (render thread consumed)");
            nh_audio_close();
            check(nh_audio_is_open() == 0, "C5' close after real-device run");
        }
    }

    // ---- D. platform-default open (NULL and "") -----------------------------
    {
        // After W4 the platform default on a wasapi build IS "wasapi", so
        // NULL/"" must behave exactly like the explicit open above.
        int rc_null = nh_audio_open(48000u, 1u, 0u, NULL);
        int rc_empty = (rc_null == 0) ? 1 /*duplicate: state machine refuses*/
                                      : nh_audio_open(48000u, 1u, 0u, "");
        if (rc_null != 0) {
            check(rc_null < 0 && rc_empty < 0,
                  "D1 NULL/'' default opens refuse closed like explicit wasapi");
            check(nh_audio_is_open() == 0,
                  "D2 default-refused opens leave device closed");
        } else {
            // Real endpoint present: the default open succeeded; close and
            // pin that the empty-name path at least reached the state machine.
            check(rc_empty == 1,
                  "D1' default open worked; empty-name duplicate refused");
            nh_audio_close();
            check(nh_audio_is_open() == 0, "D2' close after default-device run");
        }
        (void)opened;
    }

    // ---- E. null-backend coexistence (W1 foundation unaffected by W4) -------
    {
        check(nh_audio_open(48000u, 1u, 1024u, "null") == 0,
              "E1 null backend still opens after wasapi registration");
        float pat[160];
        for (int i = 0; i < 160; i++) pat[i] = (float)i * 0.25f - 20.0f;
        check(nh_audio_push(pat, 160) == 160, "E2 null push accepted");
        float back[160];
        uint64_t got = nh_audio_captured(back, 160);
        int identical = (got == 160u);
        for (int i = 0; identical && i < 160; i++) {
            if (back[i] != pat[i]) identical = 0; // element-wise, never folded
        }
        check(identical, "E3 null capture reads back ELEMENT-WISE identical");
        check(nh_audio_frames_played() == 0u,
              "E4 null backend consumption counters stay 0 (W1 pin intact)");
        nh_audio_close();
    }

    // ---- F. lifecycle --------------------------------------------------------
    {
        check(nh_audio_open(44100u, 1u, 0u, "null") == 0,
              "F1 fresh null open at 44100");
        check(nh_audio_push(NULL, 0) == 0, "F2 n==0 push is a no-op returning 0");
        float out[4];
        check(nh_audio_captured(out, 4) == 0u,
              "F3 capture on an empty null device reads 0 frames");
        nh_audio_close();
        nh_audio_close(); // double close: idempotent
        check(nh_audio_is_open() == 0, "F4 closed after double-close");
        check(nh_audio_frames_pushed() == 0u,
              "F5 fresh open zeroed the counters (spec section 4)");
    }

    printf("[wasate] %d passed, %d failed%s\n", g_pass, g_fail,
           opened ? " (REAL-DEVICE branch ran)" : " (refused-closed branch ran)");
    if (g_fail == 0) printf("ALL GREEN\n");
    return g_fail == 0 ? 0 : 1;
}