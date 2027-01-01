#!/bin/sh
# W3 Layer-2 contract check (host-completion arc 2; design-spec-net-transport-b1.md §5 Layer 2,
# §6 W3): drives TWO PROCESSES over REAL loopback UDP (127.0.0.1) through the W1 niubee.net stack
# PLUS the opt-in W3 recovery layer, and asserts the cross-process recovery contract: a scripted
# wire corruption at tick 137 detected at the next beat (140), localized exactly (input index
# 137), healed (authoritative-suffix adoption + transition-aware replay re-anchor), confirmed by
# mutual RESYNC fingerprints and snapped - with both sides converging element-wise afterwards.
#
# This is the net-transport-check.sh shape (W2) plus the recovery re-pins. The W2 structural
# warmup-gap witness is PRESERVED and extended: timeouts==2 still fires (the D5 loss path), but
# the recovery loop must validate it BENIGN (benign_checks==1, zero recoveries from it) before
# the real mid-match desync arrives - the O-2/F1 distinction over a real socket.
#
# Flow: build the demo once; launch the HOST process (binds an ephemeral UDP port, prints it);
# extract the port while the host runs; launch the DIAL process against it; wait for both under
# an outer watchdog; then independently re-pin every contract field from the captured logs (the
# binaries' own verdicts are necessary but not sufficient - the script re-derives the pins
# element-wise, including the cross-process localization equality).
#
# Determinism: every pinned field is machine-independent (loopback delivers all datagrams; the
# phase loop waits for the horizon + a settling window). Bounded: the binaries self-bound at a
# 90s wall deadline + iteration caps; the watchdog below is the outer backstop. Fail-closed: any
# mismatch exits non-zero with the captured logs echoed.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building net.recovery.demo ..."
blood build net.recovery.demo.main --dev -o "$WORK/net-recovery-demo"
BIN="$WORK/net-recovery-demo"

# --- launch the host process (background; logs captured via 2>&1 - the demo prints everything
# --- through Stdio.eprintln, which cannot fail and keeps its linear fd clean)
"$BIN" host > "$WORK/host.log" 2>&1 &
PID_HOST=$!

# --- wait for the port handoff line (deadline ~20s; the host prints it within milliseconds of
# --- binding, so this window only absorbs pathological scheduler delays)
PORT=""
i=0
while [ "$i" -lt 200 ]; do
    PORT=$(sed -n 's/^NTL3 host port=\([0-9][0-9]*\)$/\1/p' "$WORK/host.log" | head -1)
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

# --- outer watchdog: the binaries self-bound at 90s wall + iteration caps; this kills both if
# --- either ever exceeds 150s so CI can never hang on a stuck process (W2 precedent).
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

grep -q "^NTL3 host checks green$" "$WORK/host.log" || { echo "FAIL: host contract not green"; fail=1; }
grep -q "^NTL3 dial checks green$" "$WORK/dial.log" || { echo "FAIL: dial contract not green"; fail=1; }

# --- independent field re-pins (extracted from the captured logs, not trusted from the binaries'
# --- verdicts). field <log> <name> prints the value of " name=<token> " on the FIRST matching
# --- line; hist <log> prints the applied-history token list.
field() {
    sed -n "s/.* ${2}=\([^ ]*\).*/\1/p" "$1" | head -1
}
hist() {
    sed -n "s/^NTL3 ${2} hist=\(.*\)$/\1/p" "$1" | head -1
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
LV_H=$(field "$WORK/host.log" level)
LV_D=$(field "$WORK/dial.log" level)
END_H=$(field "$WORK/host.log" end)
END_D=$(field "$WORK/dial.log" end)
ST_H=$(field "$WORK/host.log" state)
ST_D=$(field "$WORK/dial.log" state)
FK_H=$(field "$WORK/host.log" fatal)
FK_D=$(field "$WORK/dial.log" fatal)
RCV_H=$(field "$WORK/host.log" recoveries)
RCV_D=$(field "$WORK/dial.log" recoveries)
BN_H=$(field "$WORK/host.log" benign)
BN_D=$(field "$WORK/dial.log" benign)
PLS_H=$(field "$WORK/host.log" pulses)
PLS_D=$(field "$WORK/dial.log" pulses)
EXC_H=$(field "$WORK/host.log" exchanges)
EXC_D=$(field "$WORK/dial.log" exchanges)
RSY_H=$(field "$WORK/host.log" resyncs)
RSY_D=$(field "$WORK/dial.log" resyncs)
RPT_H=$(field "$WORK/host.log" reports)
RPT_D=$(field "$WORK/dial.log" reports)
BI_H=$(field "$WORK/host.log" beat_idx)
BI_D=$(field "$WORK/dial.log" beat_idx)
II_H=$(field "$WORK/host.log" input_idx)
II_D=$(field "$WORK/dial.log" input_idx)
AN_H=$(field "$WORK/host.log" anchor)
AN_D=$(field "$WORK/dial.log" anchor)
HIST_H=$(hist "$WORK/host.log" host)
HIST_D=$(hist "$WORK/dial.log" dial)

# The element-wise cross-process contract: identical applied input histories, token-for-token,
# each exactly NTL3_TICKS (160) tokens long (a short history means a degraded run - the demo
# clamps its history print to the applied length so it degrades instead of trapping, D7/O-1).
[ -n "$HIST_H" ] && [ "$HIST_H" = "$HIST_D" ] || { echo "FAIL: applied histories differ"; echo "host: $HIST_H"; echo "dial: $HIST_D"; fail=1; }
N_TOK_H=$(echo "$HIST_H" | wc -w | tr -d ' ')
N_TOK_D=$(echo "$HIST_D" | wc -w | tr -d ' ')
[ "$N_TOK_H" = "160" ] || { echo "FAIL: host history token count $N_TOK_H (want 160)"; fail=1; }
[ "$N_TOK_D" = "160" ] || { echo "FAIL: dial history token count $N_TOK_D (want 160)"; fail=1; }

# Steps: a LOWER bound (greedy batch stepping may overshoot the horizon on either side - F2).
[ -n "$STEPS_H" ] && [ "$STEPS_H" -ge 160 ] 2>/dev/null || { echo "FAIL: host steps missing/below horizon ($STEPS_H)"; fail=1; }
[ -n "$STEPS_D" ] && [ "$STEPS_D" -ge 160 ] 2>/dev/null || { echo "FAIL: dial steps missing/below horizon ($STEPS_D)"; fail=1; }

# Handshake: exactly one MATCH_START join per side.
[ "$HS_H" = "1" ] || { echo "FAIL: host handshakes=$HS_H (want 1)"; fail=1; }
[ "$HS_D" = "1" ] || { echo "FAIL: dial handshakes=$HS_D (want 1)"; fail=1; }

# Structural warmup-gap witness PRESERVED (W2): the D5 timeout path fired exactly twice per side
# (ticks D..2D-1 idle-filled) - and the recovery layer validated it benign rather than healing it.
[ "$TO_H" = "2" ] || { echo "FAIL: host timeouts=$TO_H (want 2 - structural warmup gap)"; fail=1; }
[ "$TO_D" = "2" ] || { echo "FAIL: dial timeouts=$TO_D (want 2 - structural warmup gap)"; fail=1; }
# Benign validations: a LOWER bound. Each side's structural timeout raises resync_pending
# independently (the host/dial startup skew decides who anchors first), so BOTH sides run a
# validation episode that induces the other's - the count (1 or 2) carries that skew and is
# NOT a contract. The contract is: the structural warmup validated benign (>= 1) and produced
# ZERO recoveries of its own (the single recovery below comes from the forced corruption,
# pinned by the localization fields).
[ -n "$BN_H" ] && [ "$BN_H" -ge 1 ] 2>/dev/null || { echo "FAIL: host benign=$BN_H (want >= 1 - O-2/F1 benign validation)"; fail=1; }
[ -n "$BN_D" ] && [ "$BN_D" -ge 1 ] 2>/dev/null || { echo "FAIL: dial benign=$BN_D (want >= 1 - O-2/F1 benign validation)"; fail=1; }

# The forced-desync recovery witness: exactly ONE recovery per side, resolved to idle, no fatal.
[ "$RCV_H" = "1" ] || { echo "FAIL: host recoveries=$RCV_H (want 1 - forced desync healed)"; fail=1; }
[ "$RCV_D" = "1" ] || { echo "FAIL: dial recoveries=$RCV_D (want 1 - forced desync healed)"; fail=1; }
[ "$ST_H" = "0" ] || { echo "FAIL: host rec state=$ST_H (want 0 idle)"; fail=1; }
[ "$ST_D" = "0" ] || { echo "FAIL: dial rec state=$ST_D (want 0 idle)"; fail=1; }
[ "$FK_H" = "0" ] || { echo "FAIL: host fatal=$FK_H (want 0 none)"; fail=1; }
[ "$FK_D" = "0" ] || { echo "FAIL: dial fatal=$FK_D (want 0 none)"; fail=1; }

# Localization pins, EQUAL across processes (the symmetric protocol localizes identically):
# disputed beat 140 (index 13), first divergent input 137, anchor 140.
[ "$BI_H" = "13" ] || { echo "FAIL: host beat_idx=$BI_H (want 13)"; fail=1; }
[ "$BI_D" = "13" ] || { echo "FAIL: dial beat_idx=$BI_D (want 13)"; fail=1; }
[ "$II_H" = "137" ] || { echo "FAIL: host input_idx=$II_H (want 137)"; fail=1; }
[ "$II_D" = "137" ] || { echo "FAIL: dial input_idx=$II_D (want 137)"; fail=1; }
[ "$AN_H" = "140" ] || { echo "FAIL: host anchor=$AN_H (want 140)"; fail=1; }
[ "$AN_D" = "140" ] || { echo "FAIL: dial anchor=$AN_D (want 140)"; fail=1; }
[ "$BI_H" = "$BI_D" ] && [ "$II_H" = "$II_D" ] && [ "$AN_H" = "$AN_D" ] || { echo "FAIL: localization differs across processes"; fail=1; }

# The post-heal snap cleared the resync flag (the structural one rose during warmup; the heal
# reset dropped it) and the single-level assumption held.
[ "$RS_H" = "false" ] || { echo "FAIL: host resync=$RS_H (want false - snap cleared it)"; fail=1; }
[ "$RS_D" = "false" ] || { echo "FAIL: dial resync=$RS_D (want false - snap cleared it)"; fail=1; }
[ "$LV_H" = "0" ] || { echo "FAIL: host level=$LV_H (want 0 - single-level assumption)"; fail=1; }
[ "$LV_D" = "0" ] || { echo "FAIL: dial level=$LV_D (want 0 - single-level assumption)"; fail=1; }

# Recovery wire flow: pulses (detection), exchanges (>= 2: the benign validation + the recovery),
# confirmations, and ZERO simulation-divergence reports (this witness never produces one).
[ -n "$PLS_H" ] && [ "$PLS_H" -ge 1 ] 2>/dev/null || { echo "FAIL: host pulses=$PLS_H (want >= 1)"; fail=1; }
[ -n "$PLS_D" ] && [ "$PLS_D" -ge 1 ] 2>/dev/null || { echo "FAIL: dial pulses=$PLS_D (want >= 1)"; fail=1; }
[ -n "$EXC_H" ] && [ "$EXC_H" -ge 2 ] 2>/dev/null || { echo "FAIL: host exchanges=$EXC_H (want >= 2)"; fail=1; }
[ -n "$EXC_D" ] && [ "$EXC_D" -ge 2 ] 2>/dev/null || { echo "FAIL: dial exchanges=$EXC_D (want >= 2)"; fail=1; }
[ -n "$RSY_H" ] && [ "$RSY_H" -ge 1 ] 2>/dev/null || { echo "FAIL: host resyncs=$RSY_H (want >= 1)"; fail=1; }
[ -n "$RSY_D" ] && [ "$RSY_D" -ge 1 ] 2>/dev/null || { echo "FAIL: dial resyncs=$RSY_D (want >= 1)"; fail=1; }
[ "$RPT_H" = "0" ] || { echo "FAIL: host reports=$RPT_H (want 0)"; fail=1; }
[ "$RPT_D" = "0" ] || { echo "FAIL: dial reports=$RPT_D (want 0)"; fail=1; }

# Wire hygiene: nothing refused on either side (recovery frames ride outside the INPUT seq
# stream, so the reorder watermarks stay contiguous - the Layer-1 seq-space pin).
[ "$RF_H" = "0" ] || { echo "FAIL: host refused=$RF_H (want 0)"; fail=1; }
[ "$RF_D" = "0" ] || { echo "FAIL: dial refused=$RF_D (want 0)"; fail=1; }
[ "$FI_H" = "$FPD_H" ] || { echo "FAIL: host frames_in=$FI_H parsed=$FPD_H (want equal)"; fail=1; }
[ "$FI_D" = "$FPD_D" ] || { echo "FAIL: dial frames_in=$FI_D parsed=$FPD_D (want equal)"; fail=1; }

# Termination: both sides ran to the complete contract, not a cap.
[ "$END_H" = "complete" ] || { echo "FAIL: host end=$END_H (want complete)"; fail=1; }
[ "$END_D" = "complete" ] || { echo "FAIL: dial end=$END_D (want complete)"; fail=1; }

# Informational: the live-world fingerprints (step-count sensitive across processes; the history
# tokens above are the authoritative element-wise contract) and the wire totals.
echo "live fingerprints (informational): host=$FP_H dial=$FP_D"
echo "wire totals (informational): host frames_in=$FI_H sends_out=$SO_H | dial frames_in=$FI_D sends_out=$SO_D"

if [ "$fail" -ne 0 ]; then
    echo "net-recovery check: RED"
    exit 1
fi
echo "net-recovery check: GREEN (two processes, real loopback UDP, W3 recovery contract)"