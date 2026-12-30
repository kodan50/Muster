#!/usr/bin/env bash
# uninstall-node.sh under a temp root: preview changes nothing, --apply removes only Muster's things.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"; R=$(mktemp -d); trap 'rm -rf "$R"' EXIT
H="$R$(getent passwd "$(id -un)" | cut -d: -f6)"
mkdir -p "$R/etc/sudoers.d" "$R/tmp" "$H/muster" "$H/.muster" "$H/.ssh"
touch "$R/etc/sudoers.d/muster" "$R/etc/sudoers.d/other" "$H/muster/muster"
printf 'ssh-ed25519 AAA me@pc\nssh-ed25519 BBB muster-setup\nssh-ed25519 CCC muster:node2\n' > "$H/.ssh/authorized_keys"
fail=0; check(){ if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
run(){ MUSTER_SETUP_ROOT="$R" bash "$HERE/../install/uninstall-node.sh" "$@" >/dev/null 2>&1; }
run; check "preview changes nothing" '[ -e "$R/etc/sudoers.d/muster" ] && [ -d "$H/muster" ] && [ $(wc -l < "$H/.ssh/authorized_keys") = 3 ]'
mkdir "$R/tmp/muster.claim"; run --apply; check "claimed machine is left alone" '[ $? -ne 0 ] || [ -d "$H/muster" ]'
rmdir "$R/tmp/muster.claim"; run --apply
check "Muster removed" '[ ! -e "$R/etc/sudoers.d/muster" ] && [ ! -e "$H/muster" ] && [ ! -e "$H/.muster" ]'
check "other things kept" '[ -e "$R/etc/sudoers.d/other" ] && [ "$(cat "$H/.ssh/authorized_keys")" = "ssh-ed25519 AAA me@pc" ]'
mkdir -p "$R/etc/tlp.d" "$H/Downloads/Muster-main" "$H/Downloads/keep"; touch "$R/etc/tlp.d/50-muster-wol.conf" "$H/Downloads/Muster-main/muster"
echo 'WOL_DISABLE=N' > "$R/etc/tlp.conf"; echo 'WOL_DISABLE=Y' > "$R/etc/tlp.conf.muster-bak"; run --apply
check "TLP setting taken back" '[ ! -e "$R/etc/tlp.d/50-muster-wol.conf" ] && grep -qx WOL_DISABLE=Y "$R/etc/tlp.conf" && [ ! -e "$R/etc/tlp.conf.muster-bak" ]'
check "downloaded copy removed, other downloads kept" '[ ! -e "$H/Downloads/Muster-main" ] && [ -d "$H/Downloads/keep" ]'
exit $fail
