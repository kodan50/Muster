#!/usr/bin/env bash
# Tests the claim logic against this machine (no real node touched): ./test/claim-test.sh
# Uses a fake ssh that runs commands locally, and removes /tmp/muster.claim and /tmp/muster.lock when done.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
export MUSTER_CONF="$(mktemp)"; echo "node1 aa:bb:cc:dd:ee:01 localhost $(id -un)" > "$MUSTER_CONF"
export MUSTER_SSH_OPTS="" ; export PATH="$HERE:$PATH"; ln -sf "$HERE/fake-ssh" "$HERE/ssh"
M="$HERE/../muster"; pass=0; fail=0
ok(){ if [ "$2" = "0" ]; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1"; fi; }
cleanup(){ rm -rf /tmp/muster.claim /tmp/muster.lock "$MUSTER_CONF" "$HERE/ssh"; }; trap cleanup EXIT; cleanup; ln -sf "$HERE/fake-ssh" "$HERE/ssh"; echo "node1 aa:bb:cc:dd:ee:01 localhost $(id -un)" > "$MUSTER_CONF"

"$M" claim node1 -j "python3 batch_repair.py --apply 'x y'" -t 60 >/dev/null 2>&1; ok "claim with spaces and quotes in the job text" $?
"$M" claim node1 -j other >/dev/null 2>&1; [ $? -ne 0 ]; ok "a second claim is refused while the first is live (spaces no longer make it look expired)" $?
"$M" status node1 | grep -q "claimed"; ok "status shows claimed" $?
echo "someoneelse@elsewhere job 0000000000 60" > /tmp/muster.claim/info
"$M" release node1 >/dev/null 2>&1; [ $? -ne 0 ]; ok "release refuses another owner's claim" $?
[ -d /tmp/muster.claim ]; ok "...and leaves it in place" $?
"$M" release -f node1 >/dev/null 2>&1; ok "release -f forces" $?
[ ! -d /tmp/muster.claim ]; ok "...and removes it" $?
mkdir /tmp/muster.claim; echo "someoneelse@elsewhere job $(date +%s) 600" > /tmp/muster.claim/info
"$M" release node1 -f >/dev/null 2>&1 && [ ! -d /tmp/muster.claim ]; ok "-f also works after the machine name" $?
MUSTER_CONF=/nonexistent "$M" 2>&1 | grep -q "muster unflag"; ok "help is shown without a nodes.conf" $?

"$M" claim node1 -j short -t 2 >/dev/null 2>&1; sleep 3
"$M" claim node1 -j after >/dev/null 2>&1; ok "an expired claim is taken over" $?
"$M" release node1 >/dev/null 2>&1; ok "release own claim" $?

mkdir /tmp/muster.claim; touch -d '5 minutes ago' /tmp/muster.claim
"$M" claim node1 -j recover >/dev/null 2>&1; ok "an old claim folder with no info file (crash) is cleared" $?
"$M" release node1 >/dev/null 2>&1
mkdir /tmp/muster.claim
"$M" claim node1 -j fresh >/dev/null 2>&1; [ $? -ne 0 ]; ok "a brand-new claim folder (being written right now) is respected" $?
rm -rf /tmp/muster.claim

wins=0; for i in $(seq 1 12); do ( "$M" claim node1 -j "race$i" >/dev/null 2>&1 && echo W ) & done > /tmp/muster.race; wait
wins=$(grep -c W /tmp/muster.race); rm -f /tmp/muster.race
[ "$wins" = "1" ]; ok "12 simultaneous claims: exactly one wins (got $wins)" $?
"$M" release node1 >/dev/null 2>&1

"$M" claim node1 -t abc >/dev/null 2>&1; [ $? -ne 0 ]; ok "a non-numeric ttl is rejected" $?
"$M" run node1 -- true >/dev/null 2>&1; ok "run: claims, runs, releases" $?
[ ! -d /tmp/muster.claim ]; ok "run leaves no claim behind" $?
"$M" run node1 -- false >/dev/null 2>&1; [ $? -ne 0 ]; ok "run passes the command's failure on" $?
[ ! -d /tmp/muster.claim ]; ok "...and still releases" $?
"$M" status | grep -q "^node1 "; ok "status with no node names lists every node" $?
"$M" run node1 -- sleep 30 >/dev/null 2>&1 & rp=$!; sleep 2; kill -INT $rp; wait $rp 2>/dev/null
[ ! -d /tmp/muster.claim ]; ok "Ctrl-C during run still releases the claim" $?
"$M" claim node1 nosuchnode -j x -t 60 >/dev/null 2>&1; [ $? -ne 0 ]; ok "a claim naming an unknown machine is refused" $?
[ ! -d /tmp/muster.claim ]; ok "...and nothing is left claimed (names are checked first)" $?

# renew: only a live claim of our own is extended
"$M" renew node1 -t 60 >/dev/null 2>&1; [ $? -ne 0 ]; ok "renew refuses when there is no claim" $?
"$M" claim node1 -j long -t 5 >/dev/null 2>&1; sleep 3
"$M" renew node1 -t 600 >/dev/null 2>&1; ok "renew extends our own live claim" $?
sleep 4; "$M" claim node1 -j thief >/dev/null 2>&1; [ $? -ne 0 ]; ok "...the claim outlived its first time limit" $?
read o j s t < /tmp/muster.claim/info; [ "$j" = long ] && [ "$t" = 600 ]; ok "...and keeps its job name and the new limit" $?
echo "someoneelse@elsewhere job $(date +%s) 600" > /tmp/muster.claim/info
"$M" renew node1 >/dev/null 2>&1; [ $? -ne 0 ]; ok "renew will not touch another owner's claim" $?
"$M" release -f node1 >/dev/null 2>&1
"$M" claim node1 -j short -t 1 >/dev/null 2>&1; sleep 3
"$M" renew node1 -t 600 >/dev/null 2>&1; [ $? -ne 0 ]; ok "an expired claim is not revived" $?
"$M" renew node1 -t abc >/dev/null 2>&1; [ $? -ne 0 ]; ok "a non-numeric time is rejected" $?
"$M" renew --json node1 >/dev/null 2>&1; rm -rf /tmp/muster.claim
echo; # the caller's name: a PC that calls through a gateway (MUSTER_CALLER) owns its claims under its own name
MUSTER_CALLER=DESKTOP-TEST "$M" claim node1 -j viapc -t 60 >/dev/null 2>&1; ok "claim as a named caller" $?
grep -q "@DESKTOP-TEST " /tmp/muster.claim/info; ok "...the claim names the PC, not the gateway" $?
MUSTER_CALLER=DESKTOP-TEST "$M" status node1 | grep -q "by=$(id -un)@DESKTOP-TEST"; ok "status shows who really holds it" $?
MUSTER_CALLER=OTHER-PC "$M" release node1 >/dev/null 2>&1; [ $? -ne 0 ]; ok "another PC cannot release it" $?
MUSTER_CALLER=DESKTOP-TEST "$M" renew node1 >/dev/null 2>&1; ok "the same PC can renew it" $?
MUSTER_CALLER=DESKTOP-TEST "$M" release node1 >/dev/null 2>&1; ok "...and release it" $?
"$M" claim node1 -j oldstyle -t 60 >/dev/null 2>&1
MUSTER_CALLER=DESKTOP-TEST "$M" release node1 >/dev/null 2>&1; ok "a claim made before callers had names is still releasable by a caller" $?
MUSTER_CALLER='bad name;x' "$M" status node1 >/dev/null 2>&1; ok "an odd caller name is cleaned, not a shell problem" $?
MUSTER_CALLER=DESKTOP-TEST MUSTER_SELF=node1 "$M" status node1 | grep -q "gateway: it runs Muster for DESKTOP-TEST"; ok "status says the gateway is not the caller" $?
echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
