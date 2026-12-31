# Muster usage

Examples of every command. The machines are made up: `desk` (the one you are typing on), `node1` and `node2`.
Use the names from your own `nodes.conf` (`muster list`). Lines starting with `$` are what you type; the rest is
what comes back. Dates, ids, loads and hardware will differ.

- [Clear a video card marked as faulty](#clear-a-video-card-marked-as-faulty)
- [First run and check-up](#first-run-and-check-up): `init`, `doctor`, `authorize`, `keys`
- [See what is there](#see-what-is-there): `list`, `whoami`, `status`, `profile`
- [Power](#power): `wake`, `wakes`, `wol-ok`, `poweroff`, `reap`
- [Claims and jobs](#claims-and-jobs): `claim`, `renew`, `release`, `run`, `acquire`
- [Fault flags](#fault-flags): `flag`, `flags`, `unflag`
- [Keeping machines up to date](#keeping-machines-up-to-date): `sync`, `update`
- [Shared notebook](#shared-notebook): `notes`
- [Scripts and Windows](#scripts-and-windows): `--json`, exit codes, quoting

Running `muster` with no command (or `muster help`) prints the short help, even before there is a `nodes.conf`.

## Clear a video card marked as faulty

1. Find the flag and its id:

```
$ muster flags
node1          f9666  gpu 0  all jobs       by sam@desk, 2026-12-26: hung under load
```

2. The machine has to be on to clear it:

```
$ muster wake node1
node1: already up
```

3. Clear it by id:

```
$ muster unflag node1 f9666
node1: cleared 1 flag(s): f9666
```

Or clear every flag on the machine with `muster unflag node1 --all`. Check with `muster flags node1`, which
should now say `no fault flags`.

## First run and check-up

### init: get a machine list onto a new machine

```
$ muster init myname/my-cluster-list
nodes.conf installed: 3 machines, dated 2026-12-20T18:04:11Z (its last change in the source), source remembered.
This machine is the node 'desk'.
Next: muster doctor   (checks that each machine can be reached and is set up)
```

The source can also be a file path or a github.com URL. `--force` replaces an existing list (the old one is kept
as `nodes.conf.bak`).

### doctor: what is wrong, and how to fix it

```
$ muster doctor
this machine: desk, the node desk
nodes.conf:   /home/sam/muster/nodes.conf, 3 machines, changed 2026-12-26 20:02, source: myname/my-cluster-list
tools here:   ssh ping python3 git gh

machine        on   login        muster   sudo     profiled on for   auto-off  claim
desk           yes  local        yes      no       yes      6h34m    -         -
node1          yes  ok           no       no       yes      6h34m    NO-TIMER  -
node2          no   off          -        -        yes      -        -         -

Logins between machines: all 1 work.

Why they are on:
  desk           on for 6h34m; not woken by Muster (switched on by hand, or by another tool); auto-off: no (no poweroff= in nodes.conf)
  node1          on for 6h34m; not woken by Muster (switched on by hand, or by another tool); auto-off: NO-TIMER

To fix:
  node1: Muster is not installed there: muster sync --code
  node2: muster wake node2
```

`muster doctor node1` checks only that machine.

### authorize: let another computer's key log in

Previews first; `--apply` makes the change.

```
$ muster authorize "ssh-ed25519 AAAA...yourkey sam@laptop"
desk: would add the key   [run with --apply]
node1: would add the key   [run with --apply]
node2: off

$ muster authorize ~/laptop.pub --only node1 --apply
node1: added - login with that key not tested here
```

### keys: let the machines log in to each other

```
$ muster keys            # preview, then test every login
$ muster keys --apply    # create missing keys and add them
```

It ends with a from/to table showing `ok` or `FAIL` for each pair. Machines that are off are skipped, so run it
again when they are on.

## See what is there

```
$ muster list            # machines in service
desk
node1
node2

$ muster list --all      # also the ones marked "down" in nodes.conf

$ muster whoami          # this machine's name; exit 1 if it is not in the list
desk

$ muster status
desk           (this machine)
desk           idle     load=0.12
node1          claimed  by=sam@desk job=render age=42s
node2          off

$ muster status node1 node2      # only these
```

States: `off`, `up-no-ssh`, `idle`, `busy`, `claimed`, `out-of-service`.

### profile: what each machine is

```
$ muster profile node1
node1          live   24 thr   32 GB  Intel Xeon E3-1270   gpu: Quadro P4000 (8 GB)
```

`live` was measured just now; `cached` is what was last seen of a machine that is off. `--gpu N` in `muster flag`
counts the cards in the order listed here, starting at 0.

All machines side by side (`saved` = last known profile; chips that only drive a screen are left out):

```
$ muster profile --table
MACHINE  STATE  CPU              THREADS  RAM FREE/TOTAL GB  DISK FREE GB  PRIO  AUTO-OFF  GPU
node1    on     Xeon E3-1270     24       28.5/31.2          410           10    30m       Quadro P4000 8 GB
node2    saved  Xeon E3-1220 v5  4        30.3/31.3          417           0     -         none
```

## Power

```
$ muster wake node2
node2: sending magic packet (aa:bb:cc:00:00:03) via 192.168.1.255
node2: up

$ muster wakes node2     # who woke it, when, and what for
node2          2026-12-26 20:02  by sam@desk  for: muster wake

$ muster wol-ok node2    # record that Wake-on-LAN works (a real wake does this itself)
node2: marked as wake-verified

$ muster poweroff node1
node1: off
```

`poweroff` only acts on a machine with `poweroff=<minutes>` in `nodes.conf`, a verified wake and the sudo rule
(`sudo ./install/install-reap.sh --apply --sudo-only` on that machine). Otherwise it says why:

```
$ muster poweroff node2
node2: refused-not-opted-in
```

### reap: power this machine off when idle

Runs on a timer on each machine (`sudo ./install/install-reap.sh --apply`). By hand it is a dry run:

```
$ muster reap
reap: none (no poweroff=<minutes> set for desk)
```

`muster reap --apply` really powers off. To stop a machine from doing so: `touch ~/.muster/no-poweroff` on it.

## Claims and jobs

A claim keeps other jobs off a machine. It expires after 24 hours unless `-t` says otherwise (in seconds).

```
$ muster claim node1 node2 -j render -t 3600
node1: claimed
node2: claimed
```

It is all or nothing. If one is taken, the rest are given back (the bracket is owner, job, age and length in
seconds):

```
$ muster claim node1 node2 -j render
node1: claimed
node2: NOT available (alex@laptop encode 120 3600)
node1: rolled back
```

```
$ muster renew node1 -t 7200      # restart the clock on your own claim
node1: renewed for 7200s

$ muster release node1 node2
node1: released
node2: released

$ muster release -f node1         # also drops someone else's claim
node1: released
```

`-f` can go before or after the names.

### run: wake, claim, run, release

```
$ muster run node1,node2 -- bash -c 'echo working on: $MUSTER_NODES'
node1: already up
node2: already up
node1: claimed
node2: claimed
working on: node1 node2
node1: released
node2: released
```

The command runs on **this** machine. `$MUSTER_NODES` tells it which machines it has. Names are separated by
commas with no spaces.

### acquire: let Muster pick the machines

```
$ muster acquire -n 2 -j render
node1: claimed
node2: claimed
desk: claimed (this machine)

$ muster release desk node1 node2      # acquire does not release by itself
```

`-n 2` means two machines besides this one. Other forms:

```
$ muster acquire -n 3 --min 1                  # take 1 to 3
$ muster acquire -n 2 --count-self             # this machine is one of the 2
$ muster acquire -n 1 --only node1,node2       # choose from these
$ muster acquire -n 1 --min-threads 16 --min-ram-gb 32
$ muster acquire -n 1 --need-gpu --min-gpu-gb 8
$ muster acquire -n 1 --need-gpu --for image   # skip cards flagged for image work
$ muster acquire -n 1 --include-flagged        # use flagged machines anyway
$ muster acquire -n 1 --no-self                # do not claim this machine
$ muster acquire -n 1 --force-self             # carry on if this machine is already claimed
```

Sleeping machines are woken if needed (not ones marked `wol=no`).

## Fault flags

A flag stops `acquire` offering a machine or a card. Muster never adds or removes one by itself; you or a tool
do. The machine has to be on.

```
$ muster flag node1 --gpu 0 --reason "hung under load"
node1: flagged (f9666) gpu 0: hung under load

$ muster flag node1 --reason "bad memory"                      # the whole machine
$ muster flag node1 --gpu 1 --reason "crashes" --for image,video --by sam

$ muster flags                   # all machines, including ones that are off
$ muster flags node1
$ muster flags node1 --history   # what was flagged and cleared, by whom (raw log; machine must be on)

$ muster unflag node1 f9666 --reason "replaced the cable"
node1: cleared 1 flag(s): f9666
$ muster unflag node1 --all
```

`claim` and `run` still work on a flagged machine if you name it; `claim` prints a warning.

## Keeping machines up to date

```
$ muster sync            # copy the newest nodes.conf to every machine that is on
node1: pushed
node2: skipped-off

$ muster sync --code     # the same, plus the Muster program

$ muster update          # get the newest from GitHub, wake machines, update them, power off the ones it woke
$ muster update --no-wake
$ muster update --branch main     # only for a copy that is not a git checkout
```

## Shared notebook

```
$ muster notes add --tool demo --task image-512x512 --node node1 --value 0.22 --unit steps/s
noted: image-512x512 on node1 = 0.22 steps/s

$ muster notes
2026-12-26 20:02  node1          image-512x512                0.22 steps/s   [demo]

$ muster notes --node node1 --task image --limit 5
```

`add` also takes `--card`, `--cond` and `--note`.

## Scripts and Windows

`--json` gives one JSON object instead of text, for example `muster status --json`. `run` does not accept it.

Exit codes: `0` ok, `1` not available or refused, `2` usage or config error, `4` unreachable or wake timeout.
(`doctor` uses `1` for "something needs fixing".)

**From Windows**, `muster` passes your command to a Linux machine (the gateway). Anything containing spaces needs
two sets of quotes:

```
> muster flag node1 --gpu 0 --reason "'hung under load'"
```
