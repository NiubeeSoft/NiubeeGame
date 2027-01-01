// audio-worklet.js - HOST-COMPLETION arc 1 wave W5 (r212 design spec section 6):
// the web-lane mixer-graph STREAMING sink. This is an AudioWorkletProcessor
// (the spec's recommended replacement for the deprecated ScriptProcessor, Q-4):
// the main thread renders mono f32 chunks of the engine's audio_comp MIXER GRAPH
// (web.blood niubee_audio_stream_chunk -> aud_render_frame output) and posts
// them here over the WorkletNode MessagePort; this processor buffers them and
// plays them out continuously at the device rate, emitting EXACT silence on
// underrun (the D2 semantics, mirrored on the web lane).
//
// Protocol (main -> worklet):
//   {cmd:"chunk", buf:Float32Array}  queue one chunk (buffer transferred)
//   {cmd:"stats"}                    reply {cmd:"stats", framesPlayed,
//                                    chunksReceived, underruns, dropped}
//
// Robustness rules (the page's browser tests fail on ANY console noise):
// never throw, never console.log/error - malformed messages are ignored and
// process() always returns true so the audio graph is never torn down.
//
// Sample-rate note (D5): the main thread synthesises at audioCtx.sampleRate,
// which IS this processor's rate (same context) - no resampling here or there.
"use strict";

// Bounded queue: the main thread paces itself against the wall clock, so the
// queue normally holds 1-2 chunks. The cap is a memory guard only; past it the
// NEWEST chunk is dropped (bounded-latency spirit of D2's drop-newest) and
// counted, so a pathological producer can never grow the worklet heap.
const QUEUE_CAP = 64;

class NiubeeStreamProcessor extends AudioWorkletProcessor {
  constructor() {
    super();
    this.queue = [];        // pending Float32Array chunks (oldest first)
    this.held = null;       // partially consumed chunk
    this.heldPos = 0;
    this.framesPlayed = 0;  // frames emitted to the device (incl. silence? no:
                           // real queued frames only - see underruns below)
    this.chunksReceived = 0;
    this.underruns = 0;     // process() calls that had to zero-fill
    this.dropped = 0;       // chunks dropped by the queue cap
    this.port.onmessage = (e) => {
      try {
        const d = e.data;
        if (!d) return;
        if (d.cmd === "chunk") {
          const b = d.buf;
          if (!(b instanceof Float32Array) || b.length === 0) return;
          if (this.queue.length >= QUEUE_CAP) { this.dropped += 1; return; }
          this.queue.push(b);
          this.chunksReceived += 1;
        } else if (d.cmd === "stats") {
          this.port.postMessage({
            cmd: "stats",
            framesPlayed: this.framesPlayed,
            chunksReceived: this.chunksReceived,
            underruns: this.underruns,
            dropped: this.dropped,
          });
        }
        // Unknown commands are ignored (fail-closed, silent).
      } catch (err) { /* never throw on the audio thread */ }
    };
  }

  process(inputs, outputs) {
    try {
      const out = outputs[0] && outputs[0][0];
      if (!out) return true;
      let i = 0;
      let starved = false;
      while (i < out.length) {
        if (this.held === null && this.queue.length > 0) {
          this.held = this.queue.shift();
          this.heldPos = 0;
        }
        if (this.held === null) {
          // Underrun: EXACT silence for the remainder (D2 semantics), one
          // event per starved process() call - never stall the graph.
          out.fill(0, i);
          starved = true;
          break;
        }
        const take = Math.min(out.length - i, this.held.length - this.heldPos);
        out.set(this.held.subarray(this.heldPos, this.heldPos + take), i);
        i += take;
        this.heldPos += take;
        this.framesPlayed += take;
        if (this.heldPos >= this.held.length) { this.held = null; this.heldPos = 0; }
      }
      if (starved) this.underruns += 1;
    } catch (err) { /* never throw: a throwing processor kills the graph */ }
    return true;
  }
}

registerProcessor("niubee-stream", NiubeeStreamProcessor);