#!/usr/bin/env bash
# Tests the shared notebook (muster notes): ./test/notes-test.sh   Uses a temporary state folder; touches no node.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
export MUSTER_CONF="$(mktemp)"; printf 'node1 aa:bb:cc:dd:ee:01 localhost %s\nnode2 aa:bb:cc:dd:ee:02 localhost %s\n' "$(id -un)" "$(id -un)" > "$MUSTER_CONF"
export MUSTER_STATE_DIR="$(mktemp -d)"
M="$HERE/../muster"; pass=0; fail=0
ok(){ if [ "$2" = "0" ]; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1"; fi; }
cleanup(){ rm -rf "$MUSTER_CONF" "$MUSTER_STATE_DIR"; }; trap cleanup EXIT

"$M" notes | grep -q "no notes"; ok "an empty notebook says so" $?
"$M" notes add --tool workbench --task image-512x512-8steps --node node1 --card "Quadro M2000" --value 0.22 --unit steps/s --cond "sd15, vulkan" --note "measured at first start" >/dev/null 2>&1; ok "add an entry" $?
"$M" notes add --tool workbench --task vision-64tokens --node node2 --value 31.67 --unit tokens/s >/dev/null 2>&1; ok "add another" $?
"$M" notes add --tool sorter --task sort-1gb --node node1 --value 12 >/dev/null 2>&1; ok "another tool, no unit" $?
"$M" notes add --tool x --task t --node node1 --value fast >/dev/null 2>&1; [ $? -ne 0 ]; ok "a value that is not a number is refused" $?
"$M" notes add --tool x --task t --node nowhere --value 1 >/dev/null 2>&1; [ $? -ne 0 ]; ok "an unknown machine is refused" $?
"$M" notes add --tool x --task t --node node1 >/dev/null 2>&1; [ $? -ne 0 ]; ok "a missing value is refused" $?
"$M" notes --json | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["ok"] and len(d["notes"])==3 and d["notes"][0]["tool"]=="sorter"'; ok "json: all three, newest first" $?
"$M" notes --json --node node1 | python3 -c 'import json,sys; d=json.load(sys.stdin); assert {n["node"] for n in d["notes"]}=={"node1"} and len(d["notes"])==2'; ok "filter by machine" $?
"$M" notes --json --tool workbench --task image | python3 -c 'import json,sys; d=json.load(sys.stdin); assert len(d["notes"])==1 and d["notes"][0]["value"]==0.22 and d["notes"][0]["card"]=="Quadro M2000" and d["notes"][0]["v"]==1'; ok "filter by tool and task prefix; value is a number; fields are there" $?
"$M" notes --json --limit 1 | python3 -c 'import json,sys; assert len(json.load(sys.stdin)["notes"])==1'; ok "limit" $?
"$M" notes --json --tool workbench --task image | python3 -c 'import json,sys; n=json.load(sys.stdin)["notes"][0]; assert n["note"]=="measured at first start" and n["cond"]=="sd15, vulkan"'; ok "words survive in cond and note" $?
"$M" notes add --tool t --task "a b" --node node1 --value 1 --note "it's \"quoted\"; \$(echo hacked)" >/dev/null 2>&1; "$M" notes --json | grep -q hacked; [ $? -ne 0 ] || "$M" notes --json | grep -q '\$(echo'; [ $? -ne 0 ]; ok "shell characters in text are cleaned, nothing runs" $?
"$M" notes --json | python3 -c 'import json,sys; json.load(sys.stdin)'; ok "output is still valid json after odd text" $?
for i in $(seq 1 2210); do printf '%s\037me\037t\037k\037node1\037\0371\037\037\037\n' "$i" >> "$MUSTER_STATE_DIR/notebook.tsv"; done
"$M" notes add --tool t --task trim --node node1 --value 1 >/dev/null 2>&1; [ "$(wc -l < "$MUSTER_STATE_DIR/notebook.tsv")" -le 2001 ]; ok "the notebook is trimmed to the newest 2000" $?
"$M" notes --json --task trim | python3 -c 'import json,sys; assert len(json.load(sys.stdin)["notes"])==1'; ok "...and the newest survived" $?
"$M" notes add --tool workbench --task "b64:$(printf 'image over shim' | base64 -w0)" --node node1 --value 2 --note "b64:$(printf "it's got spaces, \"quotes\" and 'ticks'" | base64 -w0)" >/dev/null 2>&1; ok "text can arrive as base64" $?
"$M" notes --json --task "image over" | python3 -c 'import json,sys; n=json.load(sys.stdin)["notes"][0]; assert n["task"]=="image over shim" and "spaces" in n["note"] and n["tool"]=="workbench"'; ok "...and reads back as plain words" $?
echo "$pass passed, $fail failed"; [ $fail -eq 0 ]
