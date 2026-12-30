#!/usr/bin/env bash
# muster update and the downgrade protection, with local git repositories and pretend machines.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"; SRC="$HERE/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export MUSTER_TEST_DIR=$T HOME=$T/home PATH="$T/bin:$PATH" MUSTER_SSH_OPTS="" MUSTER_SSH_PORT=1 MUSTER_SELF=me
export MUSTER_REMOTE_DIR=/tmp/muster.cfg
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
mkdir -p "$T/bin" "$T/off" "$HOME"; for t in ssh ping python3; do ln -s "$HERE/fake-$t" "$T/bin/$t"; done
fail=0; check(){ if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
U=$(id -un)
git init -q --bare "$T/code.git"; git init -q --bare "$T/cluster.git"
git clone -q "$T/code.git" "$T/w/Muster" 2>/dev/null; cp -r "$SRC/muster" "$SRC/muster_client.py" "$SRC/install" "$SRC/app" "$SRC/ADDING_MUSTER.md" "$SRC/.gitignore" "$T/w/Muster/"
git -C "$T/w/Muster" add -A; git -C "$T/w/Muster" commit -qm one; git -C "$T/w/Muster" push -q origin HEAD 2>/dev/null
git clone -q "$T/cluster.git" "$T/w/muster-cluster-t" 2>/dev/null
printf 'me aa:bb:cc:00:00:01 127.0.0.1 %s\na aa:bb:cc:00:00:02 127.0.0.2 %s\nb aa:bb:cc:00:00:03 127.0.0.3 %s\n' $U $U $U > "$T/w/muster-cluster-t/nodes.conf"
git -C "$T/w/muster-cluster-t" add -A; git -C "$T/w/muster-cluster-t" commit -qm cluster; git -C "$T/w/muster-cluster-t" push -q origin HEAD 2>/dev/null
cp "$T/w/muster-cluster-t/nodes.conf" "$T/w/Muster/nodes.conf"; touch -d '-1 day' "$T/w/Muster/nodes.conf"
touch "$T/off/127.0.0.3"; A="$T/nodes/127.0.0.2/muster.cfg"
out=$("$T/w/Muster/muster" update --no-wake 2>&1)
check "a machine that is on gets the code" '[ -x "$A/muster" ] && [ -s "$A/muster.version" ] && grep -q "^cluster=" "$A/muster.source"'
check "the checkout has a muster.version for a Windows PC to copy, and stays clean" '[ "$(cut -d" " -f1 "$T/w/Muster/muster.version")" = "$(cut -d" " -f1 "$A/muster.version")" ] && [ -z "$(git -C "$T/w/Muster" status --porcelain -- muster.version)" ]'
check "...including the app hook and the how-to" '[ -f "$A/app/muster_hook.py" ] && [ -f "$A/ADDING_MUSTER.md" ]'
check "--no-wake leaves the one that is off and lists it" 'grep -q "not updated: b" <<<"$out" && [ -e "$T/off/127.0.0.3" ]'
# waking: b opts in to idle power-off, so it is put back to sleep
sed -i '/^b /s/$/ poweroff=30/' "$T/w/Muster/nodes.conf"
export MUSTER_POWEROFF_CMD="touch $T/off/@HOST@" MUSTER_WAKE_TIMEOUT=6
out=$("$T/w/Muster/muster" update 2>&1)
check "a sleeping machine is woken and updated" '[ -x "$T/nodes/127.0.0.3/muster.cfg/muster" ] && ! grep -q "not updated" <<<"$out"'
check "...and powered off again" '[ -e "$T/off/127.0.0.3" ] && ! [ -e "$T/off/127.0.0.2" ]'
echo 9999999999 > "$A/muster.version"; echo "# newer" >> "$A/muster"
out=$("$T/w/Muster/muster" update 2>&1)
check "newer code elsewhere is kept" 'grep -q "newer code there" <<<"$out" && grep -q "^# newer" "$A/muster"'
# a copy with no checkout updates itself from the remembered repository
cp -r "$A" "$T/copy"; cp "$T/w/Muster/muster" "$T/copy/muster"; echo 1 > "$T/copy/muster.version"; rm "$A/muster.version"
echo "# second" >> "$T/w/Muster/muster"; sleep 1; git -C "$T/w/Muster" commit -qam two; git -C "$T/w/Muster" push -q origin HEAD 2>/dev/null
out=$("$T/copy/muster" update 2>&1)
check "a plain copy fetches from GitHub and passes it on" 'grep -q "^# second" "$T/copy/muster" && grep -q "^# second" "$A/muster"'
# a copy follows the branch it came from, not the repository's default
W="$T/w/Muster"; main=$(git -C "$W" branch --show-current)
git -C "$W" checkout -qb side; echo "# on-side" >> "$W/muster"; sleep 1; git -C "$W" commit -qam side; git -C "$W" push -q origin side 2>/dev/null; git -C "$W" checkout -q "$main"
"$T/copy/muster" update --no-wake >/dev/null 2>&1
check "without --branch a copy stays on the default branch" '! grep -q "^# on-side" "$T/copy/muster"'
"$T/copy/muster" update --no-wake --branch side >/dev/null 2>&1
check "--branch fetches that branch and remembers it" 'grep -q "^# on-side" "$T/copy/muster" && grep -qx "branch=side" "$T/copy/muster.source" && grep -qx "branch=side" "$A/muster.source"'
git -C "$W" checkout -q side; echo "# side-again" >> "$W/muster"; sleep 1; git -C "$W" commit -qam again; git -C "$W" push -q origin side 2>/dev/null; git -C "$W" checkout -q "$main"
"$T/copy/muster" update --no-wake >/dev/null 2>&1
check "...and keeps following it" 'grep -q "^# side-again" "$T/copy/muster" && grep -q "^# side-again" "$A/muster"'
git -C "$W" checkout -q side; "$W/muster" update --no-wake >/dev/null 2>&1; git -C "$W" checkout -q "$main"
check "a checkout records its branch" 'grep -qx "branch=side" "$W/muster.source"'
"$W/muster" update --branch side >/dev/null 2>&1; rc=$?
check "--branch is refused in a checkout" '[ $rc -eq 2 ]'
"$T/copy/muster" update --branch "-x" >/dev/null 2>&1; rc=$?
check "a bad branch name is refused" '[ $rc -eq 2 ]'
rm -rf "$T/code.git" "$T/cluster.git" "$HOME/.cache"
out=$("$T/copy/muster" update 2>&1)
check "without GitHub it passes on what it has" 'grep -q "passing on" <<<"$out" && grep -q "^a: " <<<"$out"'
mkdir "$T/bare"; cp -r "$T/copy/." "$T/bare/"; sed -i '/^cluster=/d' "$T/bare/muster.source"
out=$("$T/bare/muster" update --no-wake 2>&1)
check "with no list set up it says that, not that GitHub failed" 'grep -q "no list to fetch is set up" <<<"$out"'
# a second checkout on this machine that cannot pull is reported
git init -q "$HOME/muster"
out=$("$T/w/Muster/muster" update 2>&1)
check "a skipped checkout here is reported" 'grep -q "SKIPPED $HOME/muster" <<<"$out"'
[ $fail -eq 0 ] || echo "$out"
exit $fail
