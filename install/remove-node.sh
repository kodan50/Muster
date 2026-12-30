#!/usr/bin/env bash
# remove-node.sh NAME [--apply] [--offline] - retire a machine. Run from a machine that has Muster
# and a checkout of your private machine list (MUSTER_NODES_DIR, default ../muster-cluster-mine).
# Uninstalls Muster on it, drops its key from the other machines, removes it from nodes.conf,
# commits and pushes the list, and syncs. Preview by default.
# --offline  the machine is gone or off: skip the uninstall on it
set -eu
DIR="$(cd "$(dirname "$0")/.." && pwd)"
LIST="${MUSTER_NODES_DIR:-}"
if [ -z "$LIST" ]; then   # the first cluster checkout beside this one
  for d in "$DIR"/../muster-cluster-* "$DIR"/../muster-roll-*; do [ -d "$d" ] && { LIST="$d"; break; }; done
  LIST="${LIST:-$DIR/../muster-cluster-mine}"
fi
NAME=""; APPLY=""; OFFLINE=0
for a in "$@"; do case $a in --apply) APPLY=--apply;; --offline) OFFLINE=1;; -*) echo "unknown option: $a" >&2; exit 2;; *) NAME=$a;; esac; done
[[ $NAME =~ ^[A-Za-z0-9_-]+$ ]] || { sed -n '2,6p' "$0"; exit 2; }
[ -f "$LIST/nodes.conf" ] || { echo "no nodes.conf in $LIST" >&2; exit 1; }
[ -z "$APPLY" ] || git -C "$LIST" pull --ff-only -q
line=$(awk -v n="$NAME" '$1==n' "$LIST/nodes.conf")
[ -n "$line" ] || { echo "$NAME is not in $LIST/nodes.conf" >&2; exit 1; }
read -r _ mac host user _ <<<"$line"
if grep -qi "$mac" /sys/class/net/*/address 2>/dev/null; then
  echo "$NAME is this machine: run install/uninstall-node.sh here, or remove it from another one" >&2; exit 1; fi
opts=(-o ConnectTimeout=8)

echo "== 1. uninstall Muster on $NAME ($user@$host)"
if [ $OFFLINE -eq 1 ]; then echo "skipped (--offline)"
else
  tmp=$(ssh "${opts[@]}" "$user@$host" 'mktemp /tmp/muster-uninstall.XXXXXX') || { echo "cannot reach it (use --offline if it is gone)" >&2; exit 1; }
  ssh "${opts[@]}" "$user@$host" "cat > $tmp" < "$DIR/install/uninstall-node.sh"
  status=0
  if [ -n "$APPLY" ]; then ssh -t "${opts[@]}" "$user@$host" "sudo bash $tmp --apply" || status=$?
  else ssh "${opts[@]}" "$user@$host" "bash $tmp" || status=$?; fi
  ssh "${opts[@]}" "$user@$host" "rm -f $tmp" || true   # its login key may be gone by now
  [ $status -eq 0 ] || { echo "uninstall failed: the list was not changed" >&2; exit 1; }
fi

echo "== 2. drop its key from the other machines"
drop_key="f=~/.ssh/authorized_keys; [ -f \$f ] && grep -q ' muster:$NAME\$' \$f"
while read -r other omac ohost ouser _; do
  case $other in ''|'#'*|"$NAME") continue;; esac
  grep -qi "$omac" /sys/class/net/*/address 2>/dev/null && continue   # this machine: below
  if [ -n "$APPLY" ]; then act="$drop_key && sed -i '/ muster:$NAME\$/d' \$f && echo removed"; else act="$drop_key && echo would remove"; fi
  result=$(ssh -n "${opts[@]}" -o BatchMode=yes "$ouser@$ohost" "$act; true" 2>/dev/null) || result="not reachable, do it later"
  [ -z "$result" ] || echo "$other: $result"
done < "$LIST/nodes.conf"
if bash -c "$drop_key"; then
  if [ -n "$APPLY" ]; then sed -i "/ muster:$NAME\$/d" ~/.ssh/authorized_keys; echo "this machine: removed"
  else echo "this machine: would remove"; fi
fi

echo "== 3. machine list"
if [ -z "$APPLY" ]; then echo "would remove, commit and push: $line"; echo "(preview: nothing was changed; add --apply)"; exit 0; fi
awk -v n="$NAME" '$1!=n' "$LIST/nodes.conf" > "$LIST/nodes.conf.new" && mv "$LIST/nodes.conf.new" "$LIST/nodes.conf"
git -C "$LIST" commit -q -m "Remove $NAME" nodes.conf
git -C "$LIST" push -q
cp "$LIST/nodes.conf" "$DIR/nodes.conf"
"$DIR/muster" sync
