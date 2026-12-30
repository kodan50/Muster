#!/usr/bin/env bash
# Tests the GPU facts in profiles, `acquire --need-gpu` (real cards only), and fault flags (flag, unflag, flags),
# with pretend machines. Run on Linux: ./test/flags-test.sh
set -u
PY=$(command -v python3)   # the real one, before the pretend ones are put first in PATH
HERE="$(cd "$(dirname "$0")" && pwd)"; M="$HERE/../muster"
T=$(mktemp -d); export MUSTER_TEST_DIR=$T HOME=$T/home MUSTER_TEST_HOMES=1 MUSTER_STATE_DIR=$T/state; mkdir -p "$T/bin" "$T/off" "$HOME"
for t in ssh ping python3; do ln -s "$HERE/fake-$t" "$T/bin/$t"; done
export PATH="$T/bin:$PATH" MUSTER_SSH_OPTS="" MUSTER_SSH_PORT=1 MUSTER_BUSY_LOAD=100000 MUSTER_WAKE_TIMEOUT=60 MUSTER_SELF=me MUSTER_CONF="$T/nodes.conf" MUSTER_NO_PROMPT=1
U=$(id -un)
cat > "$MUSTER_CONF" <<C
me     aa:bb:cc:00:00:01 127.0.0.1 $U
a      aa:bb:cc:00:00:02 127.0.0.2 $U prio=5
big    aa:bb:cc:00:00:03 127.0.0.3 $U prio=4
amd    aa:bb:cc:00:00:04 127.0.0.4 $U prio=3
basic  aa:bb:cc:00:00:05 127.0.0.5 $U prio=2
C
pass=0; fail=0
ok(){ if [ "$2" = "0" ]; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1"; fi; }
trap 'rm -rf "$T" /tmp/muster.claim /tmp/muster.lock' EXIT
mkdir -p "$T/state/profiles"
prof(){ printf 'threads=8\nram_mb=16000\nseen=1\ngpus=%s\n%s' "$2" "${3:-}" > "$T/state/profiles/$1.kv"; }
prof big   'Quadro P4000|8192|nvidia 550.163.01|6.1;Quadro M2000|4096|nvidia 550.163.01|5.2' $'cuda=12.4\n'
prof amd   'Radeon RX 580|8192|amdgpu|'
prof basic 'Matrox G200eR2||mgag200|;Intel UHD 630||i915|'
allsleep(){ rm -f "$T/off/"*; "$M" release me big amd basic >/dev/null 2>&1; touch "$T/off/127.0.0.3" "$T/off/127.0.0.4" "$T/off/127.0.0.5"; }
picked(){ "$M" acquire -n 3 --only big,amd,basic --min 0 -j t --json "$@" 2>/dev/null | $PY -c "import json,sys;print(','.join(sorted(json.load(sys.stdin)['workers'])))" 2>/dev/null; }

# ---- GPU facts (these machines are off, so the remembered profiles are read)
allsleep
"$M" profile big --json | grep -q '"name":"Quadro P4000","mem_mb":8192,"driver":"nvidia 550.163.01","compute_cap":"6.1"'; ok "profile gives each GPU's memory, driver and compute capability" $?
"$M" profile big --json | grep -q '"cuda":"12.4"'; ok "...and the CUDA version" $?
"$M" profile amd --json | grep -q '"name":"Radeon RX 580","mem_mb":8192,"driver":"amdgpu"'; ok "an AMD card's memory is reported too" $?
"$M" profile basic --json | grep -q '"name":"Matrox G200eR2","mem_mb":null'; ok "a video chip with no own memory shows null" $?
"$M" profile big | grep -q "Quadro P4000 (8 GB); Quadro M2000 (4 GB)"; ok "text output shows names with memory" $?

# ---- --need-gpu counts only real cards
allsleep; [ "$(picked --need-gpu)" = "amd,big" ]; ok "--need-gpu: the two machines with real cards, not the one with built-in graphics" $?
allsleep; [ "$(picked)" = "amd,basic,big" ]; ok "without --need-gpu all three are fine" $?
allsleep; [ "$(picked --need-gpu --min-gpu-gb 8)" = "amd,big" ]; ok "--min-gpu-gb 8: both 8 GB cards still count" $?
allsleep; [ "$(picked --min-gpu-gb 16)" = "" ]; ok "--min-gpu-gb 16: none" $?

# ---- flags stored on a machine that is on
"$M" flag a --reason "hung under load" --by workbench --json | grep -q '"ok":true' ; ok "flag: stored on the machine" $?
"$M" flags a | grep -q "workbench.*hung under load"; ok "flags lists it with who and why" $?
"$M" profile a --json | grep -q '"flags":\[{"id":"f[0-9]*","since":[0-9]*,"gpu":null,"for":\[\],"by":"workbench","reason":"hung under load"}\]'; ok "the profile carries it" $?
rm -f "$T/off/"*; "$M" release me a >/dev/null 2>&1
"$M" acquire -n 1 --only a --min 0 -j t --json 2>/dev/null | grep -q '"workers":\[\]'; ok "a machine flagged for everything is not offered by acquire" $?
"$M" release me a >/dev/null 2>&1
"$M" acquire -n 1 --only a --min 0 -j t --include-flagged --json 2>/dev/null | grep -q '"workers":\["a"\]'; ok "...unless --include-flagged" $?
"$M" release me a >/dev/null 2>&1
"$M" claim a 2>&1 | grep -q "NOTE a carries a fault flag"; ok "naming it on purpose still works, with a warning" $?
"$M" release a >/dev/null 2>&1
id=$("$M" flags a | awk 'NR==1{print $2}')
"$M" unflag a "$id" 2>&1 | grep -q "cleared 1"; ok "unflag clears it by id" $?
"$M" flags a | grep -q "no fault flags"; ok "...and it is gone" $?
"$M" unflag a "$id" >/dev/null 2>&1; [ $? -eq 1 ]; ok "clearing one that does not exist: exit 1" $?
"$M" flags a --history | grep -q "flag.*hung under load" && "$M" flags a --history | grep -q "unflag.*cleared by"; ok "the history keeps both events" $?
"$M" flag a --reason "x" --for image >/dev/null 2>&1; "$M" unflag a >/dev/null 2>&1; [ $? -eq 2 ]; ok "unflag with no id and no --all is refused" $?
"$M" unflag a --all >/dev/null 2>&1; "$M" flags a | grep -q "no fault flags"; ok "unflag --all" $?

# ---- a flag for some jobs only counts when the caller names the job
"$M" flag a --reason "bad at video" --for video,image >/dev/null 2>&1
"$M" acquire -n 1 --only a --min 0 -j t --json 2>/dev/null | grep -q '"workers":\["a"\]'; ok "flag for image,video: still offered when no job is named" $?
"$M" release me a >/dev/null 2>&1
"$M" acquire -n 1 --only a --min 0 -j t --for text --json 2>/dev/null | grep -q '"workers":\["a"\]'; ok "...and for a different job (text)" $?
"$M" release me a >/dev/null 2>&1
"$M" acquire -n 1 --only a --min 0 -j t --for image --json 2>/dev/null | grep -q '"workers":\[\]'; ok "...but not for image" $?
"$M" release me a >/dev/null 2>&1; "$M" unflag a --all >/dev/null 2>&1

# ---- a flag on one GPU: that card stops counting, the other still does (remembered profile of a sleeping machine)
prof big 'Quadro P4000|8192|nvidia 550.163.01|6.1;Quadro M2000|4096|nvidia 550.163.01|5.2' $'flag.f1111=1|0|image|workbench|hung at stock clock\n'
allsleep; [ "$(picked --need-gpu --for image --min-gpu-gb 6)" = "amd" ]; ok "gpu 0 flagged for image: big has no other card with 6 GB, so it is left out" $?
allsleep; [ "$(picked --need-gpu --for text --min-gpu-gb 6)" = "amd,big" ]; ok "...but a text job may still use it" $?
allsleep; [ "$(picked --need-gpu --for image --min-gpu-gb 3)" = "amd,big" ]; ok "...and with 3 GB the M2000 (gpu 1) is enough" $?
allsleep; [ "$(picked --need-gpu --for image --min-gpu-gb 6 --include-flagged)" = "amd,big" ]; ok "--include-flagged counts it again" $?
# (waking a machine measures it and replaces the remembered profile, so put it back)
prof big 'Quadro P4000|8192|nvidia 550.163.01|6.1;Quadro M2000|4096|nvidia 550.163.01|5.2' $'flag.f1111=1|0|image|workbench|hung at stock clock\n'; allsleep
"$M" profile big --json | grep -q '"name":"Quadro P4000","mem_mb":8192,"driver":"nvidia 550.163.01","compute_cap":"6.1","flagged":false'; ok "profile marks flagged GPUs only for flags that cover every job" $?
"$M" profile big --json | grep -q '"flags":\[{"id":"f1111"'; ok "...and lists the flag itself" $?
prof big 'Quadro P4000|8192|nvidia 550.163.01|6.1;Quadro M2000|4096|nvidia 550.163.01|5.2' $'flag.f2222=1|0|*|workbench|hung\n'
allsleep; [ "$(picked --need-gpu --min-gpu-gb 6)" = "amd" ]; ok "gpu flagged for all jobs: not counted by --need-gpu even without --for" $?
prof big 'Quadro P4000|8192|nvidia 550.163.01|6.1;Quadro M2000|4096|nvidia 550.163.01|5.2' $'flag.f2222=1|0|*|workbench|hung\n'; allsleep
"$M" profile big --json | grep -q '"name":"Quadro P4000","mem_mb":8192,"driver":"nvidia 550.163.01","compute_cap":"6.1","flagged":true'; ok "...and shown as flagged" $?

# ---- safety
rm -f "$T/off/"*
"$M" flag a --reason "x'; touch $T/pwned; echo '" >/dev/null 2>&1; [ ! -e "$T/pwned" ]; ok "a reason with quotes is cleaned, never run as a command" $?
"$M" unflag a --all >/dev/null 2>&1
"$M" flag a --gpu x --reason r >/dev/null 2>&1; [ $? -eq 2 ]; ok "a bad GPU number is refused" $?
"$M" flag a >/dev/null 2>&1; [ $? -eq 2 ]; ok "a reason is required" $?
touch "$T/off/127.0.0.2"; "$M" flag a --reason r >/dev/null 2>&1; [ $? -eq 4 ]; ok "an unreachable machine cannot be flagged: exit 4" $?

echo; echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
