// audio_coreaudio.m - HOST-COMPLETION arc 1 wave W2: the macOS CoreAudio
// (AUHAL) backend - the engine's FIRST REAL AUDIO DEVICE (r212 design spec
// docs/design-spec-audio-device-playback-r212.md section 6 W2). B2 leaves
// "promotion-ready (kernel-side)" for "device playback exists on one platform
// with a full kernel->device evidence chain" after this TU lands.
//
// Architecture (locked decisions D1/D3/D7/D9, defect O-7 mitigation):
//   - The AUHAL render callback IS the C-owned consumer thread (D1): CoreAudio
//     runs it on its own real-time thread; we never spawn or manage a thread
//     ourselves. It pulls from the W1 SPSC ring via nh_audio_device_consume
//     (audio_common.c), which takes ONLY the dedicated ring lock - never the
//     control-thread state lock - so it can never deadlock against open/close
//     and never blocks on anything unbounded. No allocation, no locks beyond
//     that bounded memcpy, no syscalls: the callback stays real-time-safe.
//   - Registration happens in a load-time constructor (dylib/binary load,
//     before any FFI call can reach the registry): the "coreaudio" backend
//     registers into the W1 registry AND becomes the platform default, so
//     nh_audio_open(..., .None) resolves to it on macOS (D7). Linux/Windows
//     do NOT compile this TU (package.blood macos Link only), so their
//     platform default stays NULL and NULL-name opens keep refusing closed
//     with 1 until W3/W4 land - CI never sees a silent fallback.
//   - Fail-closed (D3): every CoreAudio failure path returns a negative code;
//     nh_audio_open propagates it, the game continues SILENT, nothing traps.
//     The no-device path (AudioComponentFindNext -> NULL) is one of them.
//   - Pure C API inside an Objective-C compilation unit: AUHAL/CoreAudio need
//     no ObjC objects, so the file is ARC/MRC-agnostic by construction.
//
// Verification status (this Mac, macOS arm64): Layer-3 pins live in
// test_coreaudio.c (10 s underrun==0 window, frames_played advancing,
// device_sr, null-parity on push-side counters, fail-closed refusals) and the
// audible-tone consumer proof in experiments/audio-coreaudio-demo/. AUDIBILITY
// itself is MANUAL (human ears) and reported as such, never claimed as CI.

#include <stdint.h>
#include <string.h>

#include <AudioToolbox/AudioToolbox.h>
#include <CoreAudio/CoreAudio.h>

#include "audio_common.h"

// The single global AUHAL instance (D3: one device per process). NULL when
// closed or never opened. Written only by the control thread (open/close);
// read by the render callback only while the unit is alive (close stops the
// unit BEFORE clearing this pointer, and the stop is synchronous w.r.t. the
// callback, so the callback can never observe a disposed unit).
static AudioComponentInstance g_unit = NULL;
static int g_unit_started = 0;

// ---- The render callback: CoreAudio's real-time thread (D1/O-7) -----------
//
// Rules honored here (the whole point of the W2 threading design):
//   1. NEVER block on anything the control thread can hold: nh_audio_device_
//      consume takes only the dedicated ring lock, held solely for a bounded
//      memcpy (see audio_common.c locking contract).
//   2. NEVER allocate: the destination buffer is CoreAudio's own.
//   3. NEVER stall the device: on an empty ring the pop zero-fills with EXACT
//      silence and counts an underrun event (D2); the callback always returns
//      noErr with the buffer fully written.
static OSStatus nh_ca_render(void *inRefCon,
                             AudioUnitRenderActionFlags *ioActionFlags,
                             const AudioTimeStamp *inTimeStamp,
                             UInt32 inBusNumber,
                             UInt32 inNumberFrames,
                             AudioBufferList *ioData) {
    (void)inRefCon;
    (void)ioActionFlags; // we always fill the buffer; never flag OutputIsSilent
    (void)inTimeStamp;
    (void)inBusNumber;

    // Defensive shape check: we configured float32 MONO (D4), so exactly one
    // buffer must be present with writable data. Malformed input fails closed
    // (error status, game stays silent) - never writes through a bad pointer.
    if (!ioData || ioData->mNumberBuffers != 1u || !ioData->mBuffers[0].mData) {
        return kAudioUnitErr_InvalidParameter;
    }

    float *out = (float *)ioData->mBuffers[0].mData;
    // The wire format is float32 mono (set at open); clamp the request to the
    // bytes CoreAudio actually provided, so a short buffer can never overflow.
    uint64_t want = (uint64_t)inNumberFrames;
    uint64_t cap_frames = (uint64_t)ioData->mBuffers[0].mDataByteSize / sizeof(float);
    if (want > cap_frames) want = cap_frames;

    // Pull from the W1 ring. Short reads are zero-filled with exact silence
    // inside the pop (D2 underrun semantics) and counted there, so `out` is
    // fully written for all `want` frames when this returns noErr.
    (void)nh_audio_device_consume(out, want);
    return noErr;
}

// ---- Backend vtable: open / close -----------------------------------------

static void nh_ca_close(void); // forward decl: the fail path below reuses it

// Open the HAL output unit at sr with the given ring capacity hint. Returns 0
// on success; negative on ANY platform failure (fail-closed, D3 - nh_audio_open
// propagates the negative code; the game continues silent).
static int nh_ca_open(uint32_t sr, uint32_t buf_frames) {
    if (g_unit) return -1; // duplicate: the state machine refuses first anyway

    // Locate the HAL output audio unit (Apple's AUHAL). NULL = no usable
    // output device/unit on this system: the fail-closed no-device path.
    AudioComponentDescription desc;
    desc.componentType = kAudioUnitType_Output;
    desc.componentSubType = kAudioUnitSubType_HALOutput;
    desc.componentManufacturer = kAudioUnitManufacturer_Apple;
    desc.componentFlags = 0u;
    desc.componentFlagsMask = 0u;
    AudioComponent comp = AudioComponentFindNext(NULL, &desc);
    if (!comp) return -1;

    OSStatus st = AudioComponentInstanceNew(comp, &g_unit);
    if (st != noErr || !g_unit) {
        g_unit = NULL;
        return -1;
    }

    // Client stream format FIRST: f32 MONO packed PCM at the requested rate
    // (D4/D5: the kernel synthesizes at the device rate; no resampler in v1).
    //
    // ELEMENT MAP (W2 empirical finding, macOS 26/27 arm64 - the CLASSIC
    // recipe's elements are WRONG on this OS): probed against the live unit,
    // AUHAL exposes EnableIO only at (Input,1)/(Output,0) and a WRITABLE
    // StreamFormat only at (Input,0)/(Output,1) - i.e. the client-write bus
    // is INPUT scope element 0 here, not the classic element 1 (setting the
    // classic map fails with kAudioUnitErr_InvalidElement/-PropertyNotWritable;
    // pinned by the W2 harness). The classic map may still work on older OS
    // releases; this TU targets the map verified on the W2 machine.
    AudioStreamBasicDescription fmt;
    memset(&fmt, 0, sizeof(fmt));
    fmt.mSampleRate = (Float64)sr;
    fmt.mFormatID = kAudioFormatLinearPCM;
    fmt.mFormatFlags = kLinearPCMFormatFlagIsFloat | kLinearPCMFormatFlagIsPacked;
    fmt.mBytesPerPacket = 4u;
    fmt.mFramesPerPacket = 1u;
    fmt.mBytesPerFrame = 4u;
    fmt.mChannelsPerFrame = 1u;
    fmt.mBitsPerChannel = 32u;
    st = AudioUnitSetProperty(g_unit, kAudioUnitProperty_StreamFormat,
                              kAudioUnitScope_Input, 0u, &fmt, sizeof(fmt));
    if (st != noErr) goto fail;

    // Output-only: enable playback (output scope element 0), disable the
    // hardware input bus (input scope element 1) - the empirically valid
    // EnableIO locations above.
    UInt32 enabled = 1u;
    st = AudioUnitSetProperty(g_unit, kAudioOutputUnitProperty_EnableIO,
                              kAudioUnitScope_Output, 0u, &enabled, sizeof(enabled));
    if (st == noErr) {
        UInt32 disabled = 0u;
        st = AudioUnitSetProperty(g_unit, kAudioOutputUnitProperty_EnableIO,
                                  kAudioUnitScope_Input, 1u, &disabled, sizeof(disabled));
    }
    if (st != noErr) goto fail;

    // Attach the render callback (the consumer thread, D1/D9/O-7).
    AURenderCallbackStruct cb;
    cb.inputProc = nh_ca_render;
    cb.inputProcRefCon = NULL;
    st = AudioUnitSetProperty(g_unit, kAudioUnitProperty_SetRenderCallback,
                              kAudioUnitScope_Input, 0u, &cb, sizeof(cb)); // same bus as the client format
    if (st != noErr) goto fail;

    // Q-1 tuning (spec :399): request a modest device slice (~21 ms @ 48 kHz)
    // instead of letting the ring's generous 16384-frame default imply huge
    // latency; the ring absorbs whatever slice size CoreAudio picks. Failure
    // is NON-FATAL: CoreAudio keeps its preferred size.
    {
        UInt32 slice = 1024u;
        if (buf_frames > 0u && buf_frames < slice) slice = buf_frames;
        (void)AudioUnitSetProperty(g_unit, kAudioUnitProperty_MaximumFramesPerSlice,
                                   kAudioUnitScope_Output, 0u, &slice, sizeof(slice));
    }

    st = AudioUnitInitialize(g_unit);
    if (st != noErr) goto fail;

    // Start AFTER every property is set. From here the render callback may
    // fire on CoreAudio's real-time thread at any moment; it is safe against
    // the still-in-progress open because it touches only the ring (live since
    // before this call) and the atomic consumption counters.
    st = AudioOutputUnitStart(g_unit);
    if (st != noErr) goto fail;
    g_unit_started = 1;
    return 0;

fail:
    // Partial-setup teardown: nh_ca_close's defensive path handles a unit
    // that was never started/initialized (each step is status-checked and
    // ignored; Dispose is valid at every stage above).
    nh_ca_close();
    return -1;
}

// Stop + tear down the unit. Called by the shared state machine's teardown
// WHILE IT HOLDS g_lock: the platform Stop call is synchronous w.r.t. the
// render callback, and the callback never waits on g_lock (ring lock only),
// so this can never deadlock - the W2 locking design's whole reason to exist.
// Idempotent and safe on a partially-opened unit.
static void nh_ca_close(void) {
    if (!g_unit) return;
    if (g_unit_started) {
        (void)AudioOutputUnitStop(g_unit);
        g_unit_started = 0;
    }
    (void)AudioUnitUninitialize(g_unit);
    (void)AudioComponentInstanceDispose(g_unit);
    g_unit = NULL;
}

static const NhAudioBackend g_coreaudio_backend = {
    "coreaudio",
    nh_ca_open,
    nh_ca_close
};

// ---- Load-time registration (the W2 plug-in path, D7) ----------------------
//
// Runs once at dylib/binary load, strictly before any FFI call can reach the
// registry (single-threaded process init), which is why nh_audio_backend_
// register needs no external synchronization here. On registration refusal
// (duplicate/full/reserved - impossible for a fresh load, but fail-closed by
// doctrine) the platform default stays untouched and "coreaudio" opens refuse
// closed like any unknown name.
__attribute__((constructor))
static void nh_audio_coreaudio_init(void) {
    if (nh_audio_backend_register(&g_coreaudio_backend) == 0) {
        nh_audio_set_platform_default(&g_coreaudio_backend);
    }
}
