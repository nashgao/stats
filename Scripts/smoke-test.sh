#!/bin/bash
#
# smoke-test.sh — post-install verification of /Applications/Stats.app.
# SERIAL PHASES: every QA driver runs in its OWN app launch, so the
# drivers can never collide (a toggle and an expand firing in the same
# millisecond was a harness-only artifact). Phases:
#   1. panel toggle open→closed→open + outside-click dismissal guards
#   2. expand every section (one-pass render)
#   3. real helper XPC round trip (fan mode/rpm) + attention alerts
#   4. layout stability + open-latency budget + sensor liveness under load
#   5. live menu watts in both power-source branches + panel battery power
#   6. menu readout layout transitions + actual status-button captures
# Ends with crash-report checks per phase and the helper contract check.
#
# Usage: Scripts/smoke-test.sh [/Applications/Stats.app]
# Hard rules: never pkill — kills exact PIDs only.

set -u
APP="${1:-/Applications/Stats.app}"
BIN="$APP/Contents/MacOS/Stats"
DIAG=~/Library/Logs/DiagnosticReports
FAILED=0
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
QA_LOG=/tmp/stats-smoke.log
CAPTURE=/tmp/stats-smoke-capture.png
HELPER_GUIDANCE="helper unreachable — open Stats Settings → Fan control setup → Install"
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAILED=1; }

[ -d "$APP" ] || { echo "FAIL: $APP not found"; exit 1; }

echo "== smoke-test: $APP =="

# --- clean slate: quit any running Stats (exact PIDs only) ---
# -x matches the process NAME, not the cmdline — shell-launched instances
# show as "./Stats" and a full-path pattern misses them. The app is a
# SMAppService login item: launchd respawns it after an unexpected death,
# so kill every appearance until none has existed for ~2s.
for pid in $(pgrep -x Stats); do kill "$pid" 2>/dev/null; done
sleep 2
QUIET=0
for i in $(seq 1 12); do
  PIDS=$(pgrep -x Stats)
  if [ -n "$PIDS" ]; then
    QUIET=0
    for pid in $PIDS; do kill -9 "$pid" 2>/dev/null; done
  else
    QUIET=$((QUIET + 1))
    if [ "$QUIET" -ge 2 ]; then break; fi
  fi
  sleep 1
done
REMAIN=$(pgrep -x Stats | wc -l | tr -d ' ')
[ "$REMAIN" = "0" ] && pass "no Stats processes running" || fail "$REMAIN Stats processes still running"

BEFORE=$(ls -t "$DIAG" 2>/dev/null | grep '^Stats' | head -1)
QA_PID=""

# launch_phase VAR=VALUE... — fresh app launch with only the given knobs;
# waits for the panel-open marker. Leaves QA_PID.
launch_phase() {
  for pid in $(pgrep -x Stats); do kill "$pid" 2>/dev/null; done
  sleep 1
  rm -f "$QA_LOG" "$CAPTURE"
  cd "$(dirname "$BIN")"
  env STATS_POPUP_MODULE=All "$@" ./Stats >"$QA_LOG" 2>&1 &
  QA_PID=$!
  local i
  for i in $(seq 1 25); do
    grep -q "show done visible=1" "$QA_LOG" 2>/dev/null && return 0
    [ -s "$CAPTURE" ] && return 0
    ps -p "$QA_PID" >/dev/null 2>&1 || return 1
    sleep 1
  done
  return 1
}

# wait_for_log PATTERN TIMEOUT — polls the phase log.
wait_for_log() {
  local pat="$1" timeout="${2:-30}" i
  for i in $(seq 1 "$timeout"); do
    grep -q "$pat" "$QA_LOG" 2>/dev/null && return 0
    ps -p "$QA_PID" >/dev/null 2>&1 || return 1
    sleep 1
  done
  return 1
}

# step_load JOBS SECONDS — CPU load step for liveness assertions. Exact
# PIDs only, never pkill.
step_load() {
  local jobs="${1:-4}" secs="${2:-8}" pids="" i
  for i in $(seq 1 "$jobs"); do yes > /dev/null & pids="$pids $!"; done
  sleep "$secs"
  for i in $pids; do kill "$i" 2>/dev/null; done
  sleep 2
}

# series_spread 'grep -E PATTERN' 'sed -E EXPR' — max-min of the numeric
# series extracted from QA_LOG; empty when fewer than two values.
series_spread() {
  grep -E "$1" "$QA_LOG" | sed -E "$2" | python3 -c "import sys; v=[float(x) for x in sys.stdin if x.strip()]; print(f\"{max(v)-min(v):.1f}\" if len(v)>=2 else \"\")" 2>/dev/null
}

# assert_spread LABEL MIN SPREAD — liveness verdict for a load-step metric:
# format/cadence checks cannot tell a pinned number from a live one, so
# every live readout must move when the load moves.
assert_spread() {
  local label="$1" min="$2" spread="$3"
  if [ -z "$spread" ]; then
    fail "$label: no numeric samples captured around the load step"
  else
    python3 -c "exit(0 if float('$spread') >= float('$min') else 1)" \
      && pass "$label liveness (spread ${spread} across load step)" \
      || fail "$label pinned (spread ${spread} < min ${min} — readout not tracking)"
  fi
}

# quit_phase NAME — AppleEvent quit (SIGTERM fallback, exact PID), then a
# per-phase crash-report check.
quit_phase() {
  local ok=0 i after
  osascript -e "tell application \"$APP\" to quit" >/dev/null 2>&1 || osascript -e "tell application \"Stats\" to quit" >/dev/null 2>&1
  for i in $(seq 1 8); do
    sleep 1
    ps -p "$QA_PID" >/dev/null 2>&1 || { ok=1; break; }
  done
  if [ "$ok" != "1" ]; then
    kill "$QA_PID" 2>/dev/null
    sleep 2
    ps -p "$QA_PID" >/dev/null 2>&1 || ok=1
  fi
  [ "$ok" = "1" ] && pass "$1 quit cleanly" || fail "$1 did not quit"
  after=$(ls -t "$DIAG" 2>/dev/null | grep '^Stats' | head -1)
  if [ "$after" = "$BEFORE" ]; then
    pass "no new crash reports ($1)"
  else
    fail "new crash report after $1: $after"
    BEFORE="$after"
  fi
}

# --- phase 1: toggle open→closed→open + dismissal guards ---
echo "-- phase 1: toggle + dismiss --"
if launch_phase STATS_QA_PANEL_TOGGLE=1 STATS_QA_DISMISS=1; then
  pass "panel opened"
else
  fail "panel did not open"
fi
wait_for_log "\[QA\] dismiss: outside event" 25 || true
grep -q "\[QA\] panel toggle: open effective=1 visible=1" "$QA_LOG" && pass "panel toggle: open state effective" || fail "panel toggle: open state not effective"
grep -q "\[QA\] panel toggle: closed effective=0 visible=0" "$QA_LOG" && pass "panel toggle: click closes panel" || fail "panel toggle: click did not close the panel"
grep -q "\[QA\] panel toggle: reopen effective=1 visible=1" "$QA_LOG" && pass "panel toggle: second click reopens" || fail "panel toggle: second click did not reopen"
grep -q "\[QA\] panel toggle: settled effective=1 visible=1" "$QA_LOG" && pass "panel stays open after opening (no flash)" || fail "panel vanished after opening — flash regression"
grep -q "\[QA\] dismiss: inside-button event -> visible=1" "$QA_LOG" && pass "dismiss guard: icon-area click does not close" || fail "dismiss guard: icon-area click closed the panel"
grep -q "\[QA\] dismiss: outside event -> visible=0" "$QA_LOG" && pass "dismiss: outside click closes panel" || fail "dismiss: outside click did not close the panel"
quit_phase "phase 1 (toggle+dismiss)"

# --- phase 2: expand every section in one pass ---
# A mid-expand height transition is a real render defect: every section
# must expand in a single layout pass.
echo "-- phase 2: expand all sections --"
if launch_phase STATS_QA_EXPAND=All; then
  pass "panel opened"
else
  fail "panel did not open"
fi
wait_for_log "\[QA\] expand-seq: collapse CPU " 60 || true
for module in CPU GPU RAM Sensors Battery Disk Network Thermal; do
  # last state=1 pair (samples after a live click are marked state=0)
  PAIR=$(grep "\[QA\] expand-seq: $module " "$QA_LOG" | grep "state=1" | tail -1 | grep -oE "panel [0-9]+->[0-9]+")
  FROM=${PAIR#panel }; FROM=${FROM%%->*}; TO=${PAIR##*->}
  if [ -n "$FROM" ] && [ "$FROM" = "$TO" ]; then
    pass "expand $module renders in one pass (panel ${FROM})"
  else
    fail "expand $module two-phase ($PAIR)"
  fi
done
# collapse round trip: under an active fan-attention sticky, tapping the
# Sensors header must collapse it in one pass and STAY collapsed
COLLAPSE=$(grep "\[QA\] expand-seq: collapse Sensors " "$QA_LOG" | tail -1)
CPAIR=$(echo "$COLLAPSE" | grep -oE "panel [0-9]+->[0-9]+")
CFROM=${CPAIR#panel }; CFROM=${CFROM%%->*}; CTO=${CPAIR##*->}
CSTAYED=$(echo "$COLLAPSE" | grep -oE "stayed=[01]" | cut -d= -f2)
if [ -n "$CFROM" ] && python3 -c "exit(0 if $CTO < $CFROM else 1)" 2>/dev/null && [ "$CSTAYED" = "1" ]; then
  pass "collapse Sensors one-pass and stays collapsed under fan sticky ($CFROM->$CTO)"
else
  fail "collapse Sensors failed under fan sticky ($COLLAPSE)"
fi
# hero collapse round trip: a header tap on an expanded hero must
# collapse it symmetrically (same shared toggle state as the rows)
HCOLLAPSE=$(grep "\[QA\] expand-seq: collapse CPU " "$QA_LOG" | tail -1)
HPAIR=$(echo "$HCOLLAPSE" | grep -oE "panel [0-9]+->[0-9]+")
HFROM=${HPAIR#panel }; HFROM=${HFROM%%->*}; HTO=${HPAIR##*->}
HSTAYED=$(echo "$HCOLLAPSE" | grep -oE "stayed=[01]" | cut -d= -f2)
if [ -n "$HFROM" ] && python3 -c "exit(0 if $HTO < $HFROM else 1)" 2>/dev/null && [ "$HSTAYED" = "1" ]; then
  pass "collapse CPU hero one-pass and stays collapsed ($HFROM->$HTO)"
else
  fail "collapse CPU hero failed ($HCOLLAPSE)"
fi
# A -> B -> collapse-B: collapsing the active section must leave NONE
# expanded; the fan sticky must not auto-restore the previously open one
RESTORE=$(grep "\[QA\] expand-seq: restore-probe " "$QA_LOG" | tail -1)
RS=$(echo "$RESTORE" | grep -oE "Sensors=[01]" | cut -d= -f2)
RC=$(echo "$RESTORE" | grep -oE "CPU=[01]" | cut -d= -f2)
if [ "$RS" = "1" ] && [ "$RC" = "1" ]; then
  pass "A→B→collapse-B leaves both collapsed (sticky did not restore A)"
else
  fail "sticky restored a section (probe: $RESTORE)"
fi
quit_phase "phase 2 (expand)"

# --- phase 3: real helper replies + attention alerts ---
echo "-- phase 3: helper XPC + alerts --"
if launch_phase STATS_QA_FAN_CYCLE=1 STATS_QA_ALERT=1; then
  pass "panel opened"
else
  fail "panel did not open"
fi
wait_for_log "\[QA\] fan cycle: automatic" 30 || true
grep -q "\[QA\] helper version reply: OK" "$QA_LOG" && pass "helper XPC round trip (version reply)" || fail "$HELPER_GUIDANCE"
grep -q "\[QA\] fan cycle: manual" "$QA_LOG" && pass "fan mode command sent (manual)" || fail "fan manual command never fired"
grep -q "\[QA\] fan cycle: mode reply" "$QA_LOG" && pass "fan mode reply (real XPC reply)" || fail "$HELPER_GUIDANCE"
grep -q "\[QA\] fan cycle: rpm target set" "$QA_LOG" && pass "fan rpm target sent through the slider path" || fail "fan rpm target never sent"
grep -q "\[QA\] fan cycle: helper accepted" "$QA_LOG" && pass "helper accepted the rpm target" || fail "$HELPER_GUIDANCE"
grep -q "\[QA\] fan cycle: read-back speed .* (meets target" "$QA_LOG" && pass "fan speed read-back meets target" || fail "fan read-back below target or missing — the command had no effect"
grep -q "\[QA\] fan cycle: automatic" "$QA_LOG" && pass "fan mode command sent (automatic)" || fail "fan automatic command never fired"
grep -q "\[QA\] alert:" "$QA_LOG" && pass "attention alert composed (QA log)" || fail "attention alert never composed"
grep -q "\[Attention\]" "$QA_LOG" && pass "attention evaluator active" || fail "attention evaluator silent"
quit_phase "phase 3 (helper+alerts)"

# --- phase 4: layout stability + open latency ---
echo "-- phase 4: layout + latency --"
if launch_phase STATS_QA_LAYOUT=1 STATS_QA_SENSOR_TICK=1; then
  pass "panel opened"
else
  fail "panel did not open"
fi
sleep 12
LAYOUT_CHANGES=$(grep "\[QA\] layout tick:" "$QA_LOG" | grep -oE "content=[0-9.]+" | cut -d= -f2 | awk 'NR>1 { d = $1 - prev; if (d < 0) d = -d; if (d > 2) n++ } { prev = $1 } END { print n+0 }')
python3 -c "exit(0 if $LAYOUT_CHANGES <= 1 else 1)" 2>/dev/null \
  && pass "layout stable ($LAYOUT_CHANGES height transitions)" \
  || fail "layout oscillating ($LAYOUT_CHANGES large height changes)"
OPEN_TOTAL=$(grep "\[UnifiedPerf\] show latency" "$QA_LOG" | tail -1 | grep -oE "total=[0-9.]+" | cut -d= -f2)
if [ -z "$OPEN_TOTAL" ]; then
  fail "no show latency line captured"
else
  python3 -c "exit(0 if float('$OPEN_TOTAL') < 100.0 else 1)" \
    && pass "open latency ${OPEN_TOTAL}ms < 100ms" \
    || fail "open latency ${OPEN_TOTAL}ms over 100ms budget"
fi
ps -p "$QA_PID" >/dev/null 2>&1 && pass "process alive through phase 4" || fail "process died during phase 4"
# Sensor liveness through the app: the hottest-temperature readout must
# climb under CPU load (TCMb idles 88-94C here; a 4-job step for ~15s
# moves it several degrees — 16 jobs for 25s trips temperature attention).
wait_for_log "\[QA\] sensor sample:" 20 || true
step_load 4 15
SENSOR_SPREAD=$(series_spread "\[QA\] sensor sample: " "s/.*hottest=[^ ]+ ([0-9.]+) .*/\1/")
assert_spread "sensors hottest temp" 1.0 "$SENSOR_SPREAD"
quit_phase "phase 4 (layout+latency)"

# --- phase 5: menu bar power readout (forced on, 1s cadence) ---
# STATS_QA_MENU_WATTS=1 overrides the store toggle and logs the composed
# title every tick; the status item is installed at launch, no panel open
# needed. Two liveness passes: the natural power state, then the charging
# branch forced via STATS_QA_WATTS_CHARGING=1 — the si10 source only
# engages while charging, and waiting for a real charge session to verify
# it is not acceptable (the whole stuck-readout class passed quietly
# until a user watched it). Format + cadence cannot tell a pinned number
# from a live one, so each pass steps 4 yes jobs and requires the
# composed readout to actually move. The natural pass also opens the
# panel on the Battery section: its Power line rides the same load step.
echo "-- phase 5: menu watts --"
cd "$(dirname "$BIN")"

watts_liveness_pass() {
  local label="$1"
  local samples=0
  for i in $(seq 1 15); do
    samples=$(grep -c "\[QA\] menu watts:" "$QA_LOG" 2>/dev/null || true)
    [ "${samples:-0}" -ge 2 ] && break
    ps -p "$QA_PID" >/dev/null 2>&1 || break
    sleep 1
  done
  BAD_SAMPLE=$(grep "\[QA\] menu watts:" "$QA_LOG" | grep -vE "\[QA\] menu watts: (-?[0-9]+(\.[0-9])?W|n/a)$" | head -1)
  if [ -n "$BAD_SAMPLE" ]; then
    fail "menu watts malformed sample ($label): $BAD_SAMPLE"
    return
  fi
  if [ "${samples:-0}" -lt 2 ]; then
    fail "menu watts: only ${samples:-0} samples in 15s ($label)"
    return
  fi
  pass "menu watts samples ($label, ${samples} at 1s cadence, format ok)"

  grep -q "\[QA\] diagnostics:" "$QA_LOG" \
    && grep -q "chargingOnAC:" "$QA_LOG" && grep -q "SMC PDTR:" "$QA_LOG" \
    && pass "diagnostics snapshot complete ($label)" \
    || fail "diagnostics snapshot missing/incomplete ($label)"

  step_load 4 8
  WATTS_SPREAD=$(series_spread "\[QA\] menu watts: -?[0-9]+(\.[0-9])?W" "s/.*\[QA\] menu watts: (-?[0-9]+(\.[0-9]+)?)W\$/\1/")
  assert_spread "menu watts ($label)" 4.0 "$WATTS_SPREAD"
}

# battery_row_pass — the panel's Battery > Power line over the load step
# watts_liveness_pass just ran. The series is unsigned, so a supply flip
# alone cannot pass for movement. While charging only the format counts:
# PDTR sits at the adapter's delivery limit then and cannot move.
battery_row_pass() {
  local samples bad spread
  samples=$(grep -c "\[QA\] battery row:" "$QA_LOG" 2>/dev/null || true)
  if [ "${samples:-0}" -lt 2 ]; then
    fail "battery row: only ${samples:-0} samples"
    return
  fi
  bad=$(grep "\[QA\] battery row:" "$QA_LOG" | grep -vE "\[QA\] battery row: -?[0-9]+\.[0-9] W \((battery|charging|adapter)\)$" | head -1)
  if [ -n "$bad" ]; then
    fail "battery row malformed sample: $bad"
    return
  fi
  pass "battery row samples (${samples}, format ok)"
  if grep -q "\[QA\] battery row: .*(charging)$" "$QA_LOG"; then
    echo "SKIP: battery row liveness (charging, PDTR is pinned at the delivery limit)"
    return
  fi
  spread=$(series_spread "\[QA\] battery row:" "s/.*\[QA\] battery row: -?([0-9.]+) W .*/\1/")
  assert_spread "battery row" 4.0 "$spread"
}

for pid in $(pgrep -x Stats); do kill "$pid" 2>/dev/null; done
sleep 1
rm -f "$QA_LOG" "$CAPTURE"
env STATS_QA_MENU_WATTS=1 STATS_QA_DIAGNOSTICS=1 STATS_POPUP_MODULE=All STATS_POPUP_EXPAND=Battery ./Stats >"$QA_LOG" 2>&1 &
QA_PID=$!
# the panel opens after the first menu ticks: hold the load step until
# the row has an idle sample too
wait_for_log "\[QA\] battery row:" 25 || true
watts_liveness_pass "natural state"
battery_row_pass
quit_phase "phase 5a (menu watts, natural state)"

rm -f "$QA_LOG"
env STATS_QA_MENU_WATTS=1 STATS_QA_DIAGNOSTICS=1 STATS_QA_WATTS_CHARGING=1 ./Stats >"$QA_LOG" 2>&1 &
QA_PID=$!
watts_liveness_pass "forced charging branch (si10)"
quit_phase "phase 5 (menu watts)"

# --- phase 6: actual menu-button rendering, without preference writes ---
echo "-- phase 6: menu readout layouts --"
MENU_CAPTURES=$(mktemp -d /tmp/stats-menu-readout.XXXXXX)
if launch_phase STATS_QA_MENU_READOUT=1 STATS_QA_MENU_CAPTURE_DIR="$MENU_CAPTURES"; then
  pass "panel opened for menu readout exercise"
else
  fail "panel did not open for menu readout exercise"
fi
wait_for_log "\[QA\] menu readout complete" 55 || fail "menu readout layout exercise did not finish"
for phase in $(seq 0 9); do
  [ -s "$MENU_CAPTURES/phase-$phase.png" ] \
    && pass "menu readout phase $phase captured" \
    || fail "menu readout phase $phase capture missing"
done
FITTED_ROWS=$(grep -c "\[QA\] menu readout row geometry .* fits=1" "$QA_LOG" || true)
[ "$FITTED_ROWS" = "2" ] \
  && pass "stacked rows fit inside status button in both appearances" \
  || fail "stacked readout rows clipped or not rendered"
for phase in 4 9; do
  grep -q "\[QA\] menu readout phase=$phase .* rows=0 glyph=1 action=togglePanel" "$QA_LOG" \
    && pass "menu readout phase $phase restores clickable glyph" \
    || fail "menu readout phase $phase did not restore glyph/action"
done
echo "Menu readout captures: $MENU_CAPTURES"
quit_phase "phase 6 (menu readout layouts)"

# --- helper contract ---
"$SCRIPT_DIR/check-helper-contract.sh" "$APP" && pass "helper contract" || fail "helper contract"

echo "== smoke-test: $([ "$FAILED" = "0" ] && echo ALL PASS || echo FAILURES) =="
exit "$FAILED"
