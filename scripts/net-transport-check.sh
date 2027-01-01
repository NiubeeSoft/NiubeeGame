#!/bin/sh
# W2 Layer-2 contract check (host-completion arc 2; design-spec-net-transport-b1.md §5
# Layer 2, §6 W2): drives TWO PROCESSES over REAL loopback UDP (127.0.0.1) through the W1
# niubee.net stack and asserts the cross-process contract. This is the first time repo code
# opens a real socket; the audio-device-check / rb-demo-check shape, two-process edition.
#
# Flow: build the demo once; launch the HOST process (binds an ephemeral UDP port, prints
# it - the spec's argv/stdout handoff, no fixed-port collisions); extract the port while
# the host runs; launch the DIAL process against it; wait for both under an outer watchdog;
# then independently re-pin every contract field from the captured logs (the binaries' own
# verdicts are necessary but not sufficient - the script re-derives the pins element-wise).
#
# The cross-process contract (see the demo header for the two empirical findings behind
# it): identical applied input histories (token-for-token decimal comparison - the
# element-wise lockstep guarantee), >= 40 gated steps per side (a LOWER bound: greedy batch
# stepping may overshoot), one handshake, zero refusals, all 39 expected frames parsed in
# each direction, and the structural warmup-gap witness (timeouts==2, resync pending - the
# D5 loss path absorbing the first-D-emissions-lost gap that real two-process sockets
# exhibit and the single-process SimNet tests cannot).
#
# Determinism: every pinned field is machine-independent (loopback delivers all datagrams;
# the phase-2 loop waits for the full frame count before terminating). Bounded: the binaries
# self-bound at a 90s wall deadline + iteration caps; the watchdog below is the outer
# backstop. Fail-closed: any mismatch exits non-zero with the captured logs echoed.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building net.transport.demo ..."
blood build net.transport.demo.main --dev -o "$WORK/net-transport-demo"
BIN="$WORK/net-transport-demo"

# --- launch the host process (background; logs captured via 2>&1 - the demo prints
# --- everything through Stdio.eprintln, which cannot fail and keeps its linear fd clean)
"$BIN" host > "$WORK/host.log" 2>&1 &
PID_HOST=$!

# --- wait for the port handoff line (deadline ~20s; the host prints it within milliseconds
# --- of binding, so this window only absorbs pathological scheduler delays)
PORT=""
i=0
while [ "$i" -lt 200 ]; do
    PORT=$(sed -n 's/^NTL2 host port=\([0-9][0-9]*\)$/\1/p' "$WORK/host.log" | head -1)
    if [ -n "$PORT" ]; then break; fi
    sleep 0.1
    i=$((i + 1))
done
if [ -z "$PORT" ]; then
    kill "$PID_HOST" 2>/dev/null || true
    wait "$PID_HOST" 2>/dev/null || true
    echo "FAIL: host never printed a port line"
    cat "$WORK/host.log" 2>/dev/null || true
    exit 1
fi
echo "host bound to loopback port: $PORT"

# --- launch the dial process against the host's ephemeral port
"$BIN" dial "$PORT" > "$WORK/dial.log" 2>&1 &
PID_DIAL=$!

# --- outer watchdog: the binaries self-bound at 90s wall + iteration caps; this kills both
# --- if either ever exceeds 150s so CI can never hang on a stuck process. Flag-file style
# --- (no kill of the watchdog itself: a killed background job prints a confusing
# --- "Terminated" job message, and killing by PID after normal exit risks PID reuse).
(
    w_i=0
    while [ "$w_i" -lt 150 ]; do
        if [ -f "$WORK/done" ]; then exit 0; fi
        sleep 1
        w_i=$((w_i + 1))
    done
    kill -9 "$PID_HOST" "$PID_DIAL" 2>/dev/null
) &
WATCHDOG=$!

RC_HOST=0
wait "$PID_HOST" || RC_HOST=$?
RC_DIAL=0
wait "$PID_DIAL" || RC_DIAL=$?
touch "$WORK/done"
wait "$WATCHDOG" 2>/dev/null || true

echo "--- host.log ---"
cat "$WORK/host.log"
echo "--- dial.log ---"
cat "$WORK/dial.log"

fail=0
[ "$RC_HOST" -eq 0 ] || { echo "FAIL: host exit code $RC_HOST"; fail=1; }
[ "$RC_DIAL" -eq 0 ] || { echo "FAIL: dial exit code $RC_DIAL"; fail=1; }

grep -q "^NTL2 host checks green$" "$WORK/host.log" || { echo "FAIL: host contract not green"; fail=1; }
grep -q "^NTL2 dial checks green$" "$WORK/dial.log" || { echo "FAIL: dial contract not green"; fail=1; }

# --- independent field re-pins (extracted from the captured logs, not trusted from the
# --- binaries' verdicts). field <log> <name> prints the value of " name=<token> " on the
# --- first contract line; hist <log> prints the applied-history token list.
field() {
    sed -n "s/.* ${2}=\([^ ]*\).*/\1/p" "$1" | head -1
}
hist() {
    sed -n "s/^NTL2 ${2} hist=\(.*\)$/\1/p" "$1" | head -1
}

FP_H=$(field "$WORK/host.log" fp)
FP_D=$(field "$WORK/dial.log" fp)
STEPS_H=$(field "$WORK/host.log" steps)
STEPS_D=$(field "$WORK/dial.log" steps)
HS_H=$(field "$WORK/host.log" handshakes)
HS_D=$(field "$WORK/dial.log" handshakes)
TO_H=$(field "$WORK/host.log" timeouts)
TO_D=$(field "$WORK/dial.log" timeouts)
FI_H=$(field "$WORK/host.log" frames_in)
FI_D=$(field "$WORK/dial.log" frames_in)
FPD_H=$(field "$WORK/host.log" frames_parsed)
FPD_D=$(field "$WORK/dial.log" frames_parsed)
RF_H=$(field "$WORK/host.log" refused)
RF_D=$(field "$WORK/dial.log" refused)
SO_H=$(field "$WORK/host.log" sends_out)
SO_D=$(field "$WORK/dial.log" sends_out)
RS_H=$(field "$WORK/host.log" resync)
RS_D=$(field "$WORK/dial.log" resync)
END_H=$(field "$WORK/host.log" end)
END_D=$(field "$WORK/dial.log" end)
HIST_H=$(hist "$WORK/host.log" host)
HIST_D=$(hist "$WORK/dial.log" dial)

# The element-wise cross-process contract: identical applied input histories, token-for-token,
# each exactly NTL2_TICKS (40) tokens long (a short history means a degraded run - the demo
# clamps its history print to the applied length so it degrades instead of trapping, D7).
[ -n "$HIST_H" ] && [ "$HIST_H" = "$HIST_D" ] || { echo "FAIL: applied histories differ"; echo "host: $HIST_H"; echo "dial: $HIST_D"; fail=1; }
N_TOK_H=$(echo "$HIST_H" | wc -w | tr -d ' ')
N_TOK_D=$(echo "$HIST_D" | wc -w | tr -d ' ')
[ "$N_TOK_H" = "40" ] || { echo "FAIL: host history token count $N_TOK_H (want 40)"; fail=1; }
[ "$N_TOK_D" = "40" ] || { echo "FAIL: dial history token count $N_TOK_D (want 40)"; fail=1; }

# Steps: a LOWER bound (greedy batch stepping may overshoot the horizon on either side).
[ -n "$STEPS_H" ] && [ "$STEPS_H" -ge 40 ] 2>/dev/null || { echo "FAIL: host steps missing/below horizon ($STEPS_H)"; fail=1; }
[ -n "$STEPS_D" ] && [ "$STEPS_D" -ge 40 ] 2>/dev/null || { echo "FAIL: dial steps missing/below horizon ($STEPS_D)"; fail=1; }

# Handshake: exactly one MATCH_START join per side.
[ "$HS_H" = "1" ] || { echo "FAIL: host handshakes=$HS_H (want 1)"; fail=1; }
[ "$HS_D" = "1" ] || { echo "FAIL: dial handshakes=$HS_D (want 1)"; fail=1; }

# Structural warmup-gap witness: the D5 timeout path fired exactly twice per side (ticks
# D..2D-1 idle-filled) and the resync flag rose. If a future wave closes the gap (pre-match
# hold), these pins go red ON PURPOSE - update them deliberately, never silently.
[ "$TO_H" = "2" ] || { echo "FAIL: host timeouts=$TO_H (want 2 - structural warmup gap)"; fail=1; }
[ "$TO_D" = "2" ] || { echo "FAIL: dial timeouts=$TO_D (want 2 - structural warmup gap)"; fail=1; }
[ "$RS_H" = "true" ] || { echo "FAIL: host resync=$RS_H (want true)"; fail=1; }
[ "$RS_D" = "true" ] || { echo "FAIL: dial resync=$RS_D (want true)"; fail=1; }

# Wire totals: 1 MATCH_START + 38 INPUT frames per direction, all parsed, nothing refused,
# one MATCH_START emitted per side (INPUT emissions are not counted in sends_out - W1 stat
# semantics, recorded as an observation in the wave report).
[ "$FI_H" = "39" ] || { echo "FAIL: host frames_in=$FI_H (want 39)"; fail=1; }
[ "$FI_D" = "39" ] || { echo "FAIL: dial frames_in=$FI_D (want 39)"; fail=1; }
[ "$FPD_H" = "39" ] || { echo "FAIL: host frames_parsed=$FPD_H (want 39)"; fail=1; }
[ "$FPD_D" = "39" ] || { echo "FAIL: dial frames_parsed=$FPD_D (want 39)"; fail=1; }
[ "$RF_H" = "0" ] || { echo "FAIL: host refused=$RF_H (want 0)"; fail=1; }
[ "$RF_D" = "0" ] || { echo "FAIL: dial refused=$RF_D (want 0)"; fail=1; }
[ "$SO_H" = "1" ] || { echo "FAIL: host sends_out=$SO_H (want 1)"; fail=1; }
[ "$SO_D" = "1" ] || { echo "FAIL: dial sends_out=$SO_D (want 1)"; fail=1; }

# Termination: both sides ran to the complete contract, not a cap.
[ "$END_H" = "complete" ] || { echo "FAIL: host end=$END_H (want complete)"; fail=1; }
[ "$END_D" = "complete" ] || { echo "FAIL: dial end=$END_D (want complete)"; fail=1; }

# Informational: the live-world fingerprints (step-count sensitive across processes; the
# history tokens above are the authoritative element-wise contract).
echo "live fingerprints (informational): host=$FP_H dial=$FP_D"

if [ "$fail" -ne 0 ]; then
    echo "net-transport check: RED"
    exit 1
fi
echo "net-transport check: GREEN (two processes, real loopback UDP, W2 contract)"
