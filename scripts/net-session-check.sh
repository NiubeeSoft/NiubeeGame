#!/bin/sh
# W4 Layer-2 contract check (host-completion arc 2; design-spec-net-transport-b1.md §5 Layer 2,
# §6 W4): drives TWO PROCESSES over REAL loopback UDP (127.0.0.1) through the W1 niubee.net stack
# PLUS the opt-in W4 session lifecycle layer, and asserts the cross-process session-lifecycle
# contract: a member departs mid-match, reconnects WITHIN NSL_GRACE_TICKS (sync position retained),
# resumes from history (the mirrored nsl_catchup walk via sss_world_at), departs again PAST the
# window (position drops to the NSL_UNSYNCED sentinel) and re-anchors fresh - both sides
# converging element-wise against the authoritative world. This completes net transport v1: the
# session-demo scenario over a real socket.
#
# This is the net-recovery-check.sh shape (W3) plus the lifecycle re-pins. The W2 structural
# warmup-gap witness is PRESERVED: timeouts==2 still fires (the D5 loss path) and resync stays
# true (recovery is DISABLED in this witness - nothing validates/clears the flag; the lifecycle
# rides alongside untouched).
#
# Flow: build the demo once; launch the HOST process (binds an ephemeral UDP port, prints it);
# extract the port while the host runs; launch the DIAL process against it; wait for both under
# an outer watchdog; then independently re-pin every contract field from the captured logs (the
# binaries' own verdicts are necessary but not sufficient - the script re-derives the pins
# element-wise, including the cross-process catch-up fingerprint equality and the registry
# record agreement).
#
# Determinism: every pinned field is machine-independent (loopback delivers all datagrams in
# order; the phase loop waits for the horizon + a settling window). Timing-derived registry fields
# (join/seen/depart) carry bounded-skew windows; content-derived fields (sync targets, active
# flags, fingerprints, grace latches) pin exactly. Bounded: the binaries self-bound at a 90s wall
# deadline + iteration caps; the watchdog below is the outer backstop. Fail-closed: any mismatch
# exits non-zero with the captured logs echoed.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building net.session.demo ..."
blood build net.session.demo.main --dev -o "$WORK/net-session-demo"
BIN="$WORK/net-session-demo"

# --- launch the host process (background; logs captured via 2>&1 - the demo prints everything
# --- through Stdio.eprintln, which cannot fail and keeps its linear fd clean)
"$BIN" host > "$WORK/host.log" 2>&1 &
PID_HOST=$!

# --- wait for the port handoff line (deadline ~20s; the host prints it within milliseconds of
# --- binding, so this window only absorbs pathological scheduler delays)
PORT=""
i=0
while [ "$i" -lt 200 ]; do
    PORT=$(sed -n 's/^NTL4 host port=\([0-9][0-9]*\)$/\1/p' "$WORK/host.log" | head -1)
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

grep -q "^NTL4 host checks green$" "$WORK/host.log" || { echo "FAIL: host contract not green"; fail=1; }
grep -q "^NTL4 dial checks green$" "$WORK/dial.log" || { echo "FAIL: dial contract not green"; fail=1; }

# --- independent field re-pins (extracted from the captured logs, not trusted from the binaries'
# --- verdicts). field <log> <line-tag> <name> prints the value of " name=<token> " on the FIRST
# --- line carrying the tag; hist <log> <tag> prints the applied-history token list.
field() {
    sed -n "s/^NTL4 ${2} .* ${3}=\([^ ]*\).*/\1/p" "$1" | head -1
}
hist() {
    sed -n "s/^NTL4 ${2} hist=\(.*\)$/\1/p" "$1" | head -1
}

FP_H=$(field "$WORK/host.log" host fp)
FP_D=$(field "$WORK/dial.log" dial fp)
STEPS_H=$(field "$WORK/host.log" host steps)
STEPS_D=$(field "$WORK/dial.log" dial steps)
HS_H=$(field "$WORK/host.log" host handshakes)
HS_D=$(field "$WORK/dial.log" dial handshakes)
TO_H=$(field "$WORK/host.log" host timeouts)
TO_D=$(field "$WORK/dial.log" dial timeouts)
FI_H=$(field "$WORK/host.log" host frames_in)
FI_D=$(field "$WORK/dial.log" dial frames_in)
FPD_H=$(field "$WORK/host.log" host frames_parsed)
FPD_D=$(field "$WORK/dial.log" dial frames_parsed)
RF_H=$(field "$WORK/host.log" host refused)
RF_D=$(field "$WORK/dial.log" dial refused)
RS_H=$(field "$WORK/host.log" host resync)
RS_D=$(field "$WORK/dial.log" dial resync)
LV_H=$(field "$WORK/host.log" host level)
LV_D=$(field "$WORK/dial.log" dial level)
END_H=$(field "$WORK/host.log" host end)
END_D=$(field "$WORK/dial.log" dial end)

# Lifecycle counters (the sess line - role-split out/in: the dial initiates, the host mirrors).
JOINS_OUT_H=$(field "$WORK/host.log" host joins_out)
JOINS_IN_H=$(field "$WORK/host.log" host joins_in)
JOINS_DUP_H=$(field "$WORK/host.log" host joins_dup)
LEAVES_OUT_H=$(field "$WORK/host.log" host leaves_out)
LEAVES_IN_H=$(field "$WORK/host.log" host leaves_in)
REC_OUT_H=$(field "$WORK/host.log" host reconnects_out)
REC_IN_H=$(field "$WORK/host.log" host reconnects_in)
CAT_OUT_H=$(field "$WORK/host.log" host catchups_out)
CAT_IN_H=$(field "$WORK/host.log" host catchups_in)
CFR_H=$(field "$WORK/host.log" host catchup_refused)
OFR_H=$(field "$WORK/host.log" host op_refused)
TRN_H=$(field "$WORK/host.log" host transitions)
HLT_H=$(field "$WORK/host.log" host halted)
GR_H=$(field "$WORK/host.log" host grace_retained)
GRS_H=$(field "$WORK/host.log" host grace_sync)
SD_H=$(field "$WORK/host.log" host stale_dropped)
LIVE_H=$(field "$WORK/host.log" host live)
SESS_FP_H=$(field "$WORK/host.log" host sess_fp)
LOCK_FP_H=$(field "$WORK/host.log" host lock_fp)
# The mirror line carries its own tick/fp pair (NOT the generic fp field - that names the live
# world fingerprint on the main line).
MIR_PAIR_H=$(sed -n 's/^NTL4 host mirror tick=\([0-9]*\) fp=\([0-9]*\)$/\1 \2/p' "$WORK/host.log" | head -1)
MIR_T_H=$(echo "$MIR_PAIR_H" | cut -d' ' -f1)
MIR_F_H=$(echo "$MIR_PAIR_H" | cut -d' ' -f2)

JOINS_OUT_D=$(field "$WORK/dial.log" dial joins_out)
JOINS_IN_D=$(field "$WORK/dial.log" dial joins_in)
JOINS_DUP_D=$(field "$WORK/dial.log" dial joins_dup)
LEAVES_OUT_D=$(field "$WORK/dial.log" dial leaves_out)
LEAVES_IN_D=$(field "$WORK/dial.log" dial leaves_in)
REC_OUT_D=$(field "$WORK/dial.log" dial reconnects_out)
REC_IN_D=$(field "$WORK/dial.log" dial reconnects_in)
CAT_OUT_D=$(field "$WORK/dial.log" dial catchups_out)
CAT_IN_D=$(field "$WORK/dial.log" dial catchups_in)
CFR_D=$(field "$WORK/dial.log" dial catchup_refused)
OFR_D=$(field "$WORK/dial.log" dial op_refused)
TRN_D=$(field "$WORK/dial.log" dial transitions)
HLT_D=$(field "$WORK/dial.log" dial halted)
GR_D=$(field "$WORK/dial.log" dial grace_retained)
GRS_D=$(field "$WORK/dial.log" dial grace_sync)
SD_D=$(field "$WORK/dial.log" dial stale_dropped)
LIVE_D=$(field "$WORK/dial.log" dial live)
SESS_FP_D=$(field "$WORK/dial.log" dial sess_fp)
LOCK_FP_D=$(field "$WORK/dial.log" dial lock_fp)

HIST_H=$(hist "$WORK/host.log" host)
HIST_D=$(hist "$WORK/dial.log" dial)

# The element-wise cross-process contract: identical applied input histories, token-for-token,
# each exactly NTL4_TICKS (140) tokens long (a short history means a degraded run - the demo
# clamps its history print to the applied length so it degrades instead of trapping, D7/W2 O-1).
[ -n "$HIST_H" ] && [ "$HIST_H" = "$HIST_D" ] || { echo "FAIL: applied histories differ"; echo "host: $HIST_H"; echo "dial: $HIST_D"; fail=1; }
N_TOK_H=$(echo "$HIST_H" | wc -w | tr -d ' ')
N_TOK_D=$(echo "$HIST_D" | wc -w | tr -d ' ')
[ "$N_TOK_H" = "140" ] || { echo "FAIL: host history token count $N_TOK_H (want 140)"; fail=1; }
[ "$N_TOK_D" = "140" ] || { echo "FAIL: dial history token count $N_TOK_D (want 140)"; fail=1; }

# Steps: a LOWER bound (greedy batch stepping may overshoot the horizon on either side - F2).
[ -n "$STEPS_H" ] && [ "$STEPS_H" -ge 140 ] 2>/dev/null || { echo "FAIL: host steps missing/below horizon ($STEPS_H)"; fail=1; }
[ -n "$STEPS_D" ] && [ "$STEPS_D" -ge 140 ] 2>/dev/null || { echo "FAIL: dial steps missing/below horizon ($STEPS_D)"; fail=1; }

# Handshake: exactly one MATCH_START join per side.
[ "$HS_H" = "1" ] || { echo "FAIL: host handshakes=$HS_H (want 1)"; fail=1; }
[ "$HS_D" = "1" ] || { echo "FAIL: dial handshakes=$HS_D (want 1)"; fail=1; }

# Structural warmup-gap witness PRESERVED (W2): the D5 timeout path fired exactly twice per side
# (ticks D..2D-1 idle-filled) and the resync flag persists (recovery disabled - nothing clears
# it; the lifecycle rides alongside untouched).
[ "$TO_H" = "2" ] || { echo "FAIL: host timeouts=$TO_H (want 2 - structural warmup gap)"; fail=1; }
[ "$TO_D" = "2" ] || { echo "FAIL: dial timeouts=$TO_D (want 2 - structural warmup gap)"; fail=1; }
[ "$RS_H" = "true" ] || { echo "FAIL: host resync=$RS_H (want true - flag preserved, recovery off)"; fail=1; }
[ "$RS_D" = "true" ] || { echo "FAIL: dial resync=$RS_D (want true - flag preserved, recovery off)"; fail=1; }

# Single-level assumption held; no transition witnessed; nothing halted.
[ "$LV_H" = "0" ] || { echo "FAIL: host level=$LV_H (want 0 - single-level assumption)"; fail=1; }
[ "$LV_D" = "0" ] || { echo "FAIL: dial level=$LV_D (want 0 - single-level assumption)"; fail=1; }
[ "$TRN_H" = "0" ] || { echo "FAIL: host transitions=$TRN_H (want 0)"; fail=1; }
[ "$TRN_D" = "0" ] || { echo "FAIL: dial transitions=$TRN_D (want 0)"; fail=1; }
[ "$HLT_H" = "false" ] || { echo "FAIL: host halted=$HLT_H (want false)"; fail=1; }
[ "$HLT_D" = "false" ] || { echo "FAIL: dial halted=$HLT_D (want false)"; fail=1; }

# Lifecycle counter contract (role-split: the dial initiates every op, the host applies every
# mirror; auto-JOIN fires exactly once per side).
[ "$JOINS_OUT_H" = "1" ] || { echo "FAIL: host joins_out=$JOINS_OUT_H (want 1)"; fail=1; }
[ "$JOINS_IN_H" = "1" ] || { echo "FAIL: host joins_in=$JOINS_IN_H (want 1)"; fail=1; }
[ "$JOINS_DUP_H" = "0" ] || { echo "FAIL: host joins_dup=$JOINS_DUP_H (want 0)"; fail=1; }
[ "$LEAVES_OUT_H" = "0" ] || { echo "FAIL: host leaves_out=$LEAVES_OUT_H (want 0 - passive)"; fail=1; }
[ "$LEAVES_IN_H" = "2" ] || { echo "FAIL: host leaves_in=$LEAVES_IN_H (want 2)"; fail=1; }
[ "$REC_OUT_H" = "0" ] || { echo "FAIL: host reconnects_out=$REC_OUT_H (want 0 - passive)"; fail=1; }
[ "$REC_IN_H" = "2" ] || { echo "FAIL: host reconnects_in=$REC_IN_H (want 2)"; fail=1; }
[ "$CAT_OUT_H" = "0" ] || { echo "FAIL: host catchups_out=$CAT_OUT_H (want 0 - passive)"; fail=1; }
[ "$CAT_IN_H" = "3" ] || { echo "FAIL: host catchups_in=$CAT_IN_H (want 3)"; fail=1; }
[ "$JOINS_OUT_D" = "1" ] || { echo "FAIL: dial joins_out=$JOINS_OUT_D (want 1)"; fail=1; }
[ "$JOINS_IN_D" = "1" ] || { echo "FAIL: dial joins_in=$JOINS_IN_D (want 1)"; fail=1; }
[ "$JOINS_DUP_D" = "0" ] || { echo "FAIL: dial joins_dup=$JOINS_DUP_D (want 0)"; fail=1; }
[ "$LEAVES_OUT_D" = "2" ] || { echo "FAIL: dial leaves_out=$LEAVES_OUT_D (want 2)"; fail=1; }
[ "$LEAVES_IN_D" = "0" ] || { echo "FAIL: dial leaves_in=$LEAVES_IN_D (want 0 - initiator)"; fail=1; }
[ "$REC_OUT_D" = "2" ] || { echo "FAIL: dial reconnects_out=$REC_OUT_D (want 2)"; fail=1; }
[ "$REC_IN_D" = "0" ] || { echo "FAIL: dial reconnects_in=$REC_IN_D (want 0 - initiator)"; fail=1; }
[ "$CAT_OUT_D" = "3" ] || { echo "FAIL: dial catchups_out=$CAT_OUT_D (want 3)"; fail=1; }
[ "$CAT_IN_D" = "0" ] || { echo "FAIL: dial catchups_in=$CAT_IN_D (want 0 - initiator)"; fail=1; }
[ "$CFR_H" = "0" ] || { echo "FAIL: host catchup_refused=$CFR_H (want 0)"; fail=1; }
[ "$CFR_D" = "0" ] || { echo "FAIL: dial catchup_refused=$CFR_D (want 0)"; fail=1; }
[ "$OFR_H" = "0" ] || { echo "FAIL: host op_refused=$OFR_H (want 0)"; fail=1; }
[ "$OFR_D" = "0" ] || { echo "FAIL: dial op_refused=$OFR_D (want 0)"; fail=1; }
[ "$LIVE_H" = "2" ] || { echo "FAIL: host live=$LIVE_H (want 2)"; fail=1; }
[ "$LIVE_D" = "2" ] || { echo "FAIL: dial live=$LIVE_D (want 2)"; fail=1; }

# Grace latches (content-derived, latched at reconnect-application time on BOTH sides): the
# within-grace reconnect RETAINED the sync position at the first catch-up target (20), and the
# past-grace reconnect DROPPED it to the sentinel.
[ "$GR_H" = "true" ] || { echo "FAIL: host grace_retained=$GR_H (want true)"; fail=1; }
[ "$GR_D" = "true" ] || { echo "FAIL: dial grace_retained=$GR_D (want true)"; fail=1; }
[ "$GRS_H" = "20" ] || { echo "FAIL: host grace_sync=$GRS_H (want 20 - retained position)"; fail=1; }
[ "$GRS_D" = "20" ] || { echo "FAIL: dial grace_sync=$GRS_D (want 20 - retained position)"; fail=1; }
[ "$SD_H" = "true" ] || { echo "FAIL: host stale_dropped=$SD_H (want true)"; fail=1; }
[ "$SD_D" = "true" ] || { echo "FAIL: dial stale_dropped=$SD_D (want true)"; fail=1; }

# World parity: the session-world fingerprint equals the lockstep-world fingerprint on each side
# (the parallel deterministic worlds are bit-copies by construction while single-level).
[ -n "$SESS_FP_H" ] && [ "$SESS_FP_H" = "$LOCK_FP_H" ] || { echo "FAIL: host parity sess_fp=$SESS_FP_H lock_fp=$LOCK_FP_H"; fail=1; }
[ -n "$SESS_FP_D" ] && [ "$SESS_FP_D" = "$LOCK_FP_D" ] || { echo "FAIL: dial parity sess_fp=$SESS_FP_D lock_fp=$LOCK_FP_D"; fail=1; }

# Registry records (element-wise greppable lines): member 2 (the departing member) ends ACTIVE
# with the final catch-up target (110) on BOTH sides; member 1 stays active throughout.
REG2_H=$(sed -n 's/^NTL4 host reg member=2 active=\([^ ]*\) sync=\([^ ]*\).*/\1 \2/p' "$WORK/host.log" | head -1)
REG2_D=$(sed -n 's/^NTL4 dial reg member=2 active=\([^ ]*\) sync=\([^ ]*\).*/\1 \2/p' "$WORK/dial.log" | head -1)
REG1_H=$(sed -n 's/^NTL4 host reg member=1 active=\([^ ]*\).*/\1/p' "$WORK/host.log" | head -1)
REG1_D=$(sed -n 's/^NTL4 dial reg member=1 active=\([^ ]*\).*/\1/p' "$WORK/dial.log" | head -1)
[ "$REG2_H" = "true 110" ] || { echo "FAIL: host member-2 reg '$REG2_H' (want 'true 110')"; fail=1; }
[ "$REG2_D" = "true 110" ] || { echo "FAIL: dial member-2 reg '$REG2_D' (want 'true 110')"; fail=1; }
[ "$REG1_H" = "true" ] || { echo "FAIL: host member-1 reg active=$REG1_H (want true)"; fail=1; }
[ "$REG1_D" = "true" ] || { echo "FAIL: dial member-1 reg active=$REG1_D (want true)"; fail=1; }
# Timing-derived fields: bounded skew across processes (arrival skew window; the content-derived
# fields above carry the exact contract). depart_tick records the MOST RECENT departure (the
# second leave at ~70 overwrote the first at ~40 - the tombstone policy's single depart_tick
# field), so the window pins the SECOND departure; join_tick pins the pre-stepping registration.
JOIN2_H=$(sed -n 's/^NTL4 host reg member=2 .* join=\([0-9]*\).*/\1/p' "$WORK/host.log" | head -1)
JOIN2_D=$(sed -n 's/^NTL4 dial reg member=2 .* join=\([0-9]*\).*/\1/p' "$WORK/dial.log" | head -1)
DEP2_H=$(sed -n 's/^NTL4 host reg member=2 .* depart=\([0-9]*\).*/\1/p' "$WORK/host.log" | head -1)
DEP2_D=$(sed -n 's/^NTL4 dial reg member=2 .* depart=\([0-9]*\).*/\1/p' "$WORK/dial.log" | head -1)
[ -n "$JOIN2_H" ] && [ "$JOIN2_H" -le 8 ] 2>/dev/null || { echo "FAIL: host member-2 join_tick=$JOIN2_H (want <= 8 - pre-stepping registration)"; fail=1; }
[ -n "$JOIN2_D" ] && [ "$JOIN2_D" -le 8 ] 2>/dev/null || { echo "FAIL: dial member-2 join_tick=$JOIN2_D (want <= 8)"; fail=1; }
[ -n "$DEP2_H" ] && [ "$DEP2_H" -ge 62 ] && [ "$DEP2_H" -le 78 ] 2>/dev/null || { echo "FAIL: host member-2 depart_tick=$DEP2_H (want 62..78 - second departure at ~70 ± skew)"; fail=1; }
[ -n "$DEP2_D" ] && [ "$DEP2_D" -ge 62 ] && [ "$DEP2_D" -le 78 ] 2>/dev/null || { echo "FAIL: dial member-2 depart_tick=$DEP2_D (want 62..78)"; fail=1; }

# The mirrored catch-up convergence witness: the dial's three local walks (printed at fire time)
# and the host's last mirror (tick 110) - the dial's tick-110 fingerprint EQUALS the host's
# mirrored-walk fingerprint (identical histories reconstruct identical worlds across processes).
CATCH_LINES=$(grep -c "^NTL4 dial phase=catchup tick=" "$WORK/dial.log" || true)
[ "$CATCH_LINES" = "3" ] || { echo "FAIL: dial catch-up lines $CATCH_LINES (want 3)"; fail=1; }
grep -q "^NTL4 dial phase=catchup tick=20 fp=" "$WORK/dial.log" || { echo "FAIL: dial catch-up@20 line missing"; fail=1; }
grep -q "^NTL4 dial phase=catchup tick=50 fp=" "$WORK/dial.log" || { echo "FAIL: dial catch-up@50 line missing"; fail=1; }
FP3_D=$(sed -n 's/^NTL4 dial phase=catchup tick=110 fp=\([0-9]*\)$/\1/p' "$WORK/dial.log" | head -1)
[ -n "$FP3_D" ] || { echo "FAIL: dial catch-up@110 fingerprint missing"; fail=1; }
[ "$MIR_T_H" = "110" ] || { echo "FAIL: host mirror tick=$MIR_T_H (want 110)"; fail=1; }
[ -n "$MIR_F_H" ] && [ "$MIR_F_H" = "$FP3_D" ] || { echo "FAIL: host mirror fp=$MIR_F_H != dial fp3=$FP3_D (mirrored walks diverged)"; fail=1; }

# Wire hygiene: nothing refused on either side; frames_in == frames_parsed (session frames ride
# outside the INPUT seq stream, so the reorder watermarks stay contiguous - the W3 seq-space rule).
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
echo "parity fingerprints (informational): host sess=$SESS_FP_H lock=$LOCK_FP_H | dial sess=$SESS_FP_D lock=$LOCK_FP_D"

if [ "$fail" -ne 0 ]; then
    echo "net-session check: RED"
    exit 1
fi
echo "net-session check: GREEN (two processes, real loopback UDP, W4 session lifecycle contract - net transport v1 complete)"