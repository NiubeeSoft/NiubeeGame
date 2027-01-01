// audio_wasapi.h - HOST-COMPLETION arc 1 wave W4: registration hook for the
// Windows WASAPI backend (audio_wasapi.c; r212 design spec section 6 W4).
//
// The backend registers itself into the W1 registry ("wasapi" + the Windows
// platform default, D7) via a load-time constructor under GCC-family
// toolchains. MSVC has no constructor attribute, so host_win.c's nh_init
// calls this function as an idempotent backstop - every Windows consumer
// initializes the host before any audio call, so registration is guaranteed
// before the registry can be reached either way. A duplicate registration
// is refused by the registry (code 1) and ignored: the two paths cannot
// collide. Windows-Link-only TU: the macOS/Linux Links never see this header
// or its implementation.
#ifndef NH_AUDIO_WASAPI_H
#define NH_AUDIO_WASAPI_H

#ifdef __cplusplus
extern "C" {
#endif

// Register the "wasapi" backend + set it as the platform default. Idempotent.
// Returns nothing by design: refusal (duplicate/full) is silent and benign -
// an unregistered backend simply makes nh_audio_open("wasapi") refuse closed
// with code 1 like any unknown name (fail-closed, D3).
void nh_audio_wasapi_register(void);

#ifdef __cplusplus
}
#endif

#endif /* NH_AUDIO_WASAPI_H */