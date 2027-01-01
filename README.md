# Muster

> [!CAUTION]
> **Do not actually use this. It is one hell of a security vulnerability.**
> - By default, `setup-node.sh` gives the Muster user **passwordless root** on each machine.
> - `muster keys` lets every machine SSH into every other one. Break into one and you have them all.
> - `muster update` pulls code from GitHub and copies it to the whole cluster. Whoever controls the source it pulls from can run code on your machines.
> - SSH host keys are trusted on first contact (`accept-new`).
>
> I'm not a cop, so I won't stop you. You have been warned.

Wake shut-down servers, check whether they are free, and claim them for jobs that need several machines at once.
(Formerly "WOLKit".)

## Install or update
Read the warning above first. Paste this into a terminal on Linux (needs `git`; Muster itself needs `ssh`, `flock` and `python3`):

```bash
(set -e; d=~/muster; u=https://github.com/kodan50/muster; if [ -d $d/.git ]; then git -C $d pull --ff-only; elif [ ! -e $d ]; then git clone $u $d; else t=$(mktemp -d); git clone -q $u $t; cp -r $t/muster $t/muster_client.py $t/install $t/app $t/ADDING_MUSTER.md $d/; git -C $t log -1 --format=%ct -- muster muster_client.py install app ADDING_MUSTER.md > $d/muster.version; rm -rf $t; fi; mkdir -p ~/.local/bin; ln -sfn $d/muster ~/.local/bin/muster; case :$PATH: in *:$HOME/.local/bin:*) ;; *) echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc; echo "PATH updated: open a new terminal to use 'muster'";; esac; echo "Muster installed in $d"; ~/.local/bin/muster doctor || true)
```

It installs to `~/muster`, or updates what is there and keeps your `nodes.conf`. It links `muster` into `~/.local/bin` (adding that to your PATH in `~/.bashrc` if needed), then runs `muster doctor` to check the setup. In a copy that is not a git checkout, your edits to the program files are overwritten. It changes this machine only: `~/muster/muster update` passes the new code to the cluster.

## Commands
| cmd | does |
|---|---|
| `muster whoami` | this machine's name in the cluster; exit 1 if it is not on it (local only) |
| `muster list [--all]` | machines in service (`--all` also lists those marked `down`) |
| `muster wake n1 n2` | WoL magic packet, then wait for SSH (`MUSTER_WAKE_TIMEOUT`, default 300s) |
| `muster status [n...]` | `off` / `up-no-ssh` / `idle` / `busy` (unclaimed, load1 > `MUSTER_BUSY_LOAD`) / `claimed` |
| `muster claim n1 n2 -j job -t ttl` | all-or-nothing exclusive claim; rolls back if any node unavailable (`-t` whole seconds; job text is cleaned to safe characters, max 40) |
| `muster release n1 n2 [-f]` | drop your own claim; `-f` also drops someone else's |
| `muster run n1,n2 -- cmd` | wake + claim + run cmd (`$MUSTER_NODES` set) + release on exit |

## First run, check-up and logins (`init`, `doctor`, `authorize`)
| Command | What it does |
|---|---|
| `muster init [SOURCE] [--force]` | Put a `nodes.conf` on a machine that has none. SOURCE is a path to a `nodes.conf`, or a GitHub repository that holds one (`OWNER/REPO`, `OWNER/REPO:path/in/repo`, or a github.com URL; a private one needs `gh auth login`). The file is dated like the repository's last change to it, so `muster sync` does not think a fresh download is the newest copy. The source is remembered in `~/.muster/source`. Replacing an existing list needs `--force` (old one kept as `nodes.conf.bak`). Run any other command by hand on a machine with no list and it asks the same question; a program (`--json`, `whoami`, the app hook, no terminal, `MUSTER_NO_PROMPT=1`) never gets a prompt, only the old error. |
| `muster doctor [node...]` | For every machine: is it on, does this machine's ssh key log in, is Muster there, `sudo` without a password, profiled, claimed. Prints the command that fixes each problem. It also has each machine try to log in to every other one that is on. From Windows it then tests that PC's own key against each machine and prints the `muster authorize` command for any that refuse it. Exit 0 = nothing to fix (a machine that is just off is not a fault), 1 = something needs fixing. Works from a machine that is not in the list (a caller, such as a Windows PC with Git Bash). |
| `muster authorize [KEYFILE or KEY] [--only a,b] [--apply]` | Let another machine's ssh key log in to the nodes (default key `~/.ssh/id_ed25519.pub`). `keys` only makes the nodes trust each other; this adds a caller such as a Windows PC. A node that refuses this machine is reached through another node that can log in to it. If no node accepts the key at all, the first one needs `ssh-copy-id` once by hand (it needs a password). Preview unless `--apply`; only valid public keys are accepted, and nothing is added twice. |

Note for Windows callers: `muster.cmd` passes its arguments to the gateway as plain words, so a job name with spaces (`-j "my job"`) arrives as several words. Use names without spaces (`-j my-job`).

### Renewing a claim

`muster renew NODE... [-t SECONDS]` starts the clock of a claim you hold again, for a job that runs longer than planned (a program can call it on a timer as a keep-alive; Python: `muster_client.renew`). It only extends a live claim of your own: another owner's is never touched, and a claim that already ran out is not revived, because the machine may have been given to someone else meanwhile.

### Why is a machine on?

`muster doctor` has columns **on for** (uptime) and **auto-off** (`30m` = the power-off timer is installed and will act after that idle time; `NO-TIMER`/`NEEDS-TOOL` = nodes.conf asks for it but it cannot work, with the fix listed). Below the table, **Why they are on** says whether Muster woke the machine (who sent it, when, what for) or it was switched on another way, and what the timer said at its last check. `muster wakes [NODE...]` lists the wake log kept on each machine (`~/.muster/wakes.log`, last 50). Only wakes that really brought a machine up from off are logged; set `MUSTER_WAKE_WHY` to give a reason.

## The shared notebook (`notes`)

Tools write down what they learned about a machine, and other tools (or later runs) read it before measuring again. Muster only
stores and lists entries; it never interprets them. A tool that does not care (a job that just sorts files on seven machines)
never touches it. Kept on the machine that runs Muster (for a Windows PC: the gateway), newest 2000 entries.

    muster notes add --tool workbench --task image-512x512-8steps --node server1 --card "Quadro P4000" \
                     --value 0.22 --unit steps/s --cond "sd15, vulkan" --note "first start on this card"
    muster notes --node server1 --task image          (newest first; --json for programs; --tool, --limit)

From Python: `muster_client.notes_add(...)` and `muster_client.notes(node=, tool=, task=)`. Any text option may be written
`b64:BASE64` (the program encodes it), which survives the Windows shim and ssh with spaces and quotes intact.

**How to write an entry others can use (format v1; it will be tightened once more tools have written some):**
- `task` names WHAT was measured in plain terms, the way another tool would describe the same work: `image-512x512-8steps`,
  `vision-64tokens`, `sort-1gb-files`. Prefix-matching works, so go from general to specific: `image-`, then size, then steps.
- `value` is one number and `unit` says what it is (`steps/s`, `tokens/s`, `s`). Words go in `note`, never in `value`.
- `cond` says the conditions that change the answer: the model, the driver or backend, a capped clock, what else was running.
  The same card name can be slower on one machine than another (a capped clock), so always give `--node` and `--card`.
- `note` is a sentence in plain words: what was done and what was learned. Claude reads these well; keep them honest and short.
- No secrets, prompts, file paths or names: speeds and conditions only.
- A reader should say when it acts on an entry ("using server1's measured 31.7 tokens/s from 2026-12-21") and treat an old
  one, or one from a different setup, as a hint to verify with a short test, not as a fact.

## Fault flags (`flag`, `unflag`, `flags`)
A tool (the workbench, after a GPU hang) or a person records that a machine, or one of its GPUs, misbehaves, so `acquire` stops offering it until the flag is cleared. Muster never flags anything itself and never clears a flag by itself.

| Command | What it does |
|---|---|
| `muster flag NODE --reason TEXT [--gpu N] [--for image,video] [--by NAME]` | Store a flag on the machine (`~/.muster/flags.tsv`, with a history in `flags.log`). `--gpu` is the card's number in `muster profile`; without it the whole machine is flagged. `--for` limits it to kinds of work; without it every job is covered. A reason is required: say what went wrong and under which settings, so it can be cleared on purpose. The machine must be reachable. |
| `muster unflag NODE ID... \| --all [--by NAME] [--reason TEXT]` | Clear flags (ids are in `muster flags`). Needs the machine to be on. The history keeps who cleared what and why. |
| `muster flags [NODE...] [--history]` | List the flags (or the history). |

Flags travel with the machine's profile, so a machine that is off keeps them. `muster acquire` leaves out a machine flagged as a whole, and does not count a flagged GPU toward `--need-gpu`; **`--include-flagged`** counts them anyway. A flag with `--for` only applies when the caller says what the machine is for with `acquire --for image`; a flag without it always applies. Naming a flagged machine yourself (`claim`) still works, with a warning. `--need-gpu` means a card with at least `--min-gpu-gb` (default 2) of its own memory, so built-in graphics and a server's video chip do not count; `profile` shows each GPU's memory (AMD cards read from sysfs), driver, compute capability (NVIDIA) and the CUDA version.

## Using Muster from Windows
Muster is bash and needs ssh and flock on the machine it runs on, so a Windows PC is only a **caller**: it runs `muster` on a Linux node of the cluster (the *gateway*) over ssh and is never claimed or used as a worker. Nothing on the Windows side updates the cluster: new Muster code reaches the Linux machines with `muster sync --code` from a clone on Linux or in Git Bash (the installed Windows copy refuses `sync --code` and `update`, which would push the gateway's own code).
1. Windows' OpenSSH client and a key (`ssh-keygen -t ed25519`); let the key in on the gateway once (`ssh-copy-id`), then `muster authorize --apply` from there lets it in everywhere.
2. Install, for your Windows user only (no administrator rights): double-click `install\setup-windows.cmd`, or `install\setup-windows.ps1 -Gateway user@host -Apply`. It asks which Linux machine is the gateway (type `user@host`, or paste the GitHub repository or file that holds your `nodes.conf` and pick a machine), shows the plan and asks before doing anything (`-Preview` only shows it, `-Apply` skips the question); afterwards it tests the login and offers to let this PC's key in (you type that machine's password once). It copies `muster.cmd` and `muster_client.py` to `%LOCALAPPDATA%\Programs\Muster`, adds that folder to your user PATH, saves the gateway (any Linux node that is usually on) in `%USERPROFILE%\.muster\gateway`, and lists "Muster (cluster caller)" in Settings > Apps. Uninstall from there, or `setup-windows.ps1 -Uninstall -Apply` (`-RemoveData` also deletes the gateway file). Updating the installed copy: run the installer again from a newer clone.
   **Letting the gateway in (optional).** The installer also asks whether the gateway may log in to this PC (or pass `-AllowGateway`). If you say yes, Windows asks for administrator permission, and `install\allow-gateway.ps1` installs Windows' OpenSSH Server, adds the gateway's key and allows SSH from the gateway's address only. Undo with `setup-windows.ps1 -DenyGateway`; uninstalling undoes it too. This gives a shell on the PC, not a Muster worker: the PC still cannot be woken, claimed or profiled.
3. In a **new** command prompt: `muster doctor`. From Python: put the install folder on `sys.path` (or `PYTHONPATH`), the saved gateway file is read by both (or set `MUSTER_GATEWAY`), and use `muster_client.py` as usual (`status()`, `acquire()`, `claimed()`, `flag()` ...). Claims are made in the gateway's name. `MUSTER_GATEWAY_BIN` says where Muster is on the gateway (default `~/muster/muster`).
Tested from a Windows PC with Windows Python: `status`, `free` and a `claimed(...)` context against the real cluster; the installer's install, reinstall and uninstall (as Settings > Apps runs it) with a throwaway name.

## Muster on Windows itself (native mode)
With [MSYS2](https://www.msys2.org) installed (it supplies bash and flock; ssh and Python are Windows' own), a Windows PC can run Muster itself, with no gateway: `install\setup-windows.ps1 -Native` (or answer yes when it asks), and `-NoNative` to go back. The machine list is `%USERPROFILE%\.muster\nodes.conf` (`muster init` fetches it). If a gateway is saved, the list is refreshed from it whenever it answers, and claims carry the same owner name either way. `sync`, `update`, `keys` and `reap` still go through the gateway, and `muster_client.py` still uses it. By itself the PC is only a caller.

**Making it a worker** (others can claim it): `install\setup-windows.ps1 -Worker`, on a PC already in native mode. It collects the public keys of the machines in `nodes.conf` and, with administrator permission, installs Windows' OpenSSH Server, adds those keys so that they run `muster-shell.sh` (MSYS2 bash, set up to answer what Muster asks), and allows SSH from those machines' addresses only. It prints the line to add to `nodes.conf` (`wol=no`: Muster neither wakes nor powers off a Windows PC). Run it again after adding a machine to the cluster. `-NoWorker` undoes it. Jobs run on it get MSYS2 bash, not Linux, so its line says `os=windows` and `acquire` leaves it out unless the program passes `--os windows` or `--os any` (`claim` by name always works). The key file, the shell script and MSYS2 itself decide what an administrator login runs, so treat anyone who can change them as an administrator.

## No central machine
Every PC is a peer. Power on any one, run a tool, and Muster works out who else is on and who is on a job: claims are stored on the machines themselves, so nothing has to be running anywhere else. Each machine carries the same `nodes.conf` (`muster sync` copies the newest one to every machine that is on) and needs ssh access to the others. The machine you start from is a node too: it recognises itself (by address or MAC), never uses ssh to itself, and gets claimed for your job, so other jobs treat it as taken until yours ends.

| Command | What it does |
|---|---|
| `muster acquire -n N [-j job] [-t ttl] [--min M] [--count-self] [--force-self] [--no-self]` | Claim this machine and N **other** machines, highest `prio` first; idle machines before sleeping ones at equal prio; sleeping ones are woken (unless `wol=no`); claimed or busy ones are skipped. `--min M` accepts fewer; otherwise all-or-nothing. `--count-self` makes this machine one of the N. Spec filters: `--min-threads T`, `--min-ram-gb G`, `--need-gpu` (a real card, `--min-gpu-gb` to say how big) keep only machines whose profile fits (a sleeping machine is judged by its remembered profile; one never profiled is left out). If this machine is already claimed by another job it stops (exit 1, reason `self-claimed`) unless `--force-self` (carry on without claiming it). |
| `muster sync [--code]` | Make `nodes.conf` identical on every machine that is on (newest wins, our old copy kept as `nodes.conf.bak`, same age + different content = conflict, nothing woken). `--code` also installs the `muster` script and `muster_client.py` there (remote dir `MUSTER_REMOTE_DIR`, default `~/muster`). |
| `muster update` | Run on any machine, or from a Windows PC (the gateway does the work, then the PC takes the new files from it): fetches the newest code of the branch this copy came from (`--branch NAME` changes it) and cluster list from GitHub if this machine is signed in, then wakes the machines that are off (not `wol=no` or `down`), `sync --code`s to all of them, powers off again the ones it woke (only those with `poweroff=`; the rest stay on), and lists those it missed. `--no-wake` updates only what is already on. Never replaces newer code with older (neither does `sync --code`). A machine without GitHub access passes on what it has. |
| `muster reap [--apply]` | Run on a timer on each machine: powers it off after idle minutes (`poweroff=` in nodes.conf). Dry run unless `--apply`. Only when: opted in, wake verified from off, not claimed, nobody using it (see below), low load, idle long enough, no `~/.muster/no-poweroff`. Powers off while holding a claim. Needs `sudo -n systemctl poweroff` to be allowed (or `MUSTER_POWEROFF_CMD`). |
| `muster tools [--apply] [node...]` | Programs that jobs need (default `ffmpeg`; `--install "a b"` or `MUSTER_TOOLS` changes the list): shows which machines lack them; `--apply` installs them with the machine's package manager (needs passwordless sudo there). Only machines that are on, not busy and not claimed by someone else; nothing is woken. A program still has to check that the version there works for it. `setup-node.sh` installs the same list on a new machine (`--no-tools` skips it). |
| `muster keys [--apply]` | Ssh mesh: every machine keeps its own key (no private key is ever copied) and every machine's public key is added to every other machine's `authorized_keys`, then it prints a from/to table that really tests each hop. Preview by default. Run it from a machine that can already reach the others (first hop: `ssh-copy-id user@host` once, by hand, because it needs a password). Machines that are off are skipped; run it again when they are on. |
| `muster poweroff <node...>` | Power other machines off, strictly: only machines opted in with `poweroff=<minutes>` in nodes.conf (and not `wol=no`), only if their wake is verified, never this machine, never one claimed by someone else (it takes a short claim while it works), and only if the node allows `sudo -n systemctl poweroff` (`sudo ./install/install-reap.sh --apply --sudo-only` on that node). Results per node: `off`, `already-off`, `refused-*`, `no-sudo-rule`, `unreachable`, `failed`. |
| `muster profile [--table] [node...]` | What each machine is (`--table`: aligned columns with short names, screen-only video chips left out, flagged cards marked; `saved` = last known profile): CPU, threads, RAM (total and free), free disk, OS, kernel, Python, GPUs (name, memory), network speed, tools (rsync, flock, ...), plus prio/wol/poweroff/store from nodes.conf. Machines that are on are measured now; machines that are off show the last known profile (`"cached": true`, with `seen`), so a program can choose before waking anything. Remembered in `~/.muster/profiles/`. |
| `muster wol-ok <node>` | Record that wake works for a node (a real `wake` from off does this automatically). |

"Using it" means: an SSH or text login; keyboard or mouse input on a desktop in the last 6 minutes (`MUSTER_INPUT_IDLE`; needs `xprintidle`, X11 only); audio playing; or a program holding a sleep, idle or shutdown inhibitor. A desktop left logged in with nobody at it does not count. A Wayland desktop, or one whose idle time cannot be read, counts as in use.
`muster uninstall [NODE|ADDRESS]` takes Muster off a machine (without one: the machine you are on) and out of the cluster: its `nodes.conf` line on every machine that is on, and the login key Muster gave it on the others. It previews; add `--apply` to do it. `sudo` asks for a password on that machine. `--offline` only takes it out of the cluster. Removing Muster also removes the `muster:` login keys from that machine, including those of PCs that only call Muster; password login is unaffected.

`muster store [NODE]` prints a machine's `store=` folder (without NODE, this machine's); `muster store NODE PATH [--require|--prefer]` checks the folder on that machine, marks it, sets it and syncs the list, and `muster store NODE --none` removes it. If you keep a master `nodes.conf` in a repository, commit the change there too. nodes.conf options after the four columns: `prio=<n>`, `wol=yes|no`, `poweroff=<minutes>`, `store=<root folder for programs' files>` with `store-mode=prefer|require` (a rule programs follow, not a permission Muster can enforce; see `nodes.conf.example`).
Power-off setup, on each machine that should power itself off: `./install/install-reap.sh` previews, `sudo ./install/install-reap.sh --apply` installs a systemd timer (first check 10 min after boot, then every 5 min, running `muster reap --apply` as your user) and a sudoers rule that allows only `systemctl poweroff` without a password; `--remove` undoes both. Installing powers nothing off: the machine also needs `poweroff=<minutes>` in nodes.conf and a verified wake.

## Setting up a new machine
Copy `install/setup-node.sh` (or a Muster checkout) to the new Linux machine and run it there: `./install/setup-node.sh` previews, `sudo ./install/setup-node.sh --apply --authorize-key ~/.ssh/id_ed25519.pub` does it. It installs openssh-server and openssh-client (the node must reach the others too), rsync, ethtool, python3 and flock, enables ssh (opening port 22 in ufw/firewalld if active), makes Wake-on-LAN survive reboots, authorises your other machine's public key, stages Muster in `~/muster`, and writes the machine's line into `~/muster/nodes.conf`. From a terminal it first looks at the machine (threads, RAM, link speed, desktop session, whether the card supports magic-packet wake) and asks: will it be woken by Wake-on-LAN, its priority (suggested: 10 unattended and wakeable, 5 always-on server, 1 someone's workstation), idle power-off minutes (only with WoL), and the sudo level; the printed line carries the answers (`prio=`, `wol=`, `poweroff=`) and the `pool_probe.py HOST --add` command for the image-repair pool. It also checks for settings that break Wake-on-LAN (TLP, and on Dell the BIOS's Deep Sleep Control and Wake on LAN); `--fix none|os|bios` sets what it may change (default `os`; `bios` needs no BIOS admin password and a reboot). `--wol/--no-wol`, `--prio N`, `--poweroff MIN`, `--sudo` and `--yes` skip the questions. The BIOS Wake-on-LAN setting is still yours to enable. The first machine needs nothing more. On each further one add `--join [user@]HOST` (IP address or name of any machine already in the cluster; asked if you leave it out): it fetches that list, adds itself, sends it back, and has HOST run `muster keys --apply` and `muster sync`. It asks for HOST's password once. Machines that are off get the list at the next `muster sync`. A private list repository, if you keep one, is not updated: commit the new `nodes.conf` there.

## Windows PCs (WSL 2)
Double-click `install\\setup-wsl.cmd` in Windows (it picks the distro, previews, then applies; no sudo password). Or inside WSL run `./install/setup-wsl.sh` (preview), then `--apply`. It turns on systemd, runs `setup-node.sh` without Wake-on-LAN, sets mirrored networking in `.wslconfig`, adds the Hyper-V firewall rule for SSH and a task that keeps WSL running after sign-in, and ends with a list of what you have to do yourself. WSL machines are `wol=no` with no `poweroff=`; `poweroff` and `reap` refuse them. **Tested only against stand-ins, not yet on a real Windows PC.**

## For tools that call Muster
To add Muster support to a program, follow [ADDING_MUSTER.md](ADDING_MUSTER.md) (hook: `app/muster_hook.py`).

A machine whose nodes.conf line carries the word `down` is out of service: `list` leaves it out, `status` shows `out-of-service`, and `wake`, `claim`, `poweroff`, `acquire`, `keys`, `reap` and the pool ignore or refuse it. Remove the word to bring it back. `list --json` always includes every machine with a `down` field. Test: `test/down-test.sh`.

Add `--json` to `list`, `wake`, `status`, `claim`, `release` for one JSON object on stdout (`run` does not take it; after a literal `--` the flag belongs to your command). Exit codes: `0` ok, `1` not available (claimed, or release refused), `2` usage/config error (`{"ok":false,"error":...}`), `4` node unreachable or wake timeout.
- `status`: `{"ok":true,"nodes":[{"name","host","state","load","claim":{"owner","job","age_s","ttl_s"}|null}]}`, state `off|up-no-ssh|idle|busy|claimed`.
- `claim`: `{"ok":true,"claimed":[...],"job","ttl_s","owner"}` or `{"ok":false,"claimed":[],"failed":node,"reason":"claimed|flock-missing|unreachable","holder":{...}|null}`.
- `acquire`: `{"ok":true,"claimed":[all],"workers":[others],"woken":[the ones that were off and got woken],"self":name|null,...}` or `{"ok":false,"reason":"not-enough|self-claimed","wanted","got","holder"}`.
- Python: `muster_client.py` (standard library only): `acquire(n, job, ttl)` / `with acquired(n, job, ttl, power_off_woken=True) as a:` (raises `NotEnoughNodes`; at the end powers off only the machines it had to wake), `poweroff(names)`; `profiles(names=None)` returns the profile list (choose by specs yourself), and `acquire(..., min_threads=, min_ram_gb=, need_gpu=)` filters for you, `status()`, `free()`, `wake(names)`, `claim(names, job, ttl)`, `release(names)`, and `with claimed(names, job, ttl) as nodes:` which wakes, claims, and always releases. Raises `NotAvailable` (with `failed`, `reason`, `holder`), `WakeTimeout`, `MusterError`.

## Keeping the machine list (recommended)
`nodes.conf` is not in this repository. Keep the master copy in a **private** repository of your own, holding just that file and a note.
- **New PC or fresh clone:** clone your list repository, set the file's date to its last change (`touch -d "$(git log -1 --format=%cI -- nodes.conf)" nodes.conf`), then `cp -p` it into the Muster folder. `muster sync` keeps the newest file, and a fresh clone dates files "now".
- **Adding a machine to the cluster:** pull the list repository, add the machine's line, commit and push, copy the file here, then `muster keys --apply` and `muster sync --code`.

## How it works
- Config: `nodes.conf` (copy `nodes.conf.example`): `name mac host user`. Override path with `MUSTER_CONF`.
- Wake: the magic packet is sent again every 20 s while waiting (one packet can be lost), via python3 to UDP/9, sent to the broadcast address of the network that reaches the node (falls back to 255.255.255.255). Sender must be on the same L2 segment as the nodes. "Off" means no ping answer and nothing on the ssh port.
- Claim: atomic `mkdir /tmp/muster.claim` on the node, with `info` = `owner job start ttl`, all changes under `flock /tmp/muster.lock` (needs `flock` on the node) so two callers cannot both win. Expired claims (ttl, default 24h) are reclaimed so crashed jobs don't hold a node forever; an unreadable claim counts as live; a claim folder with no `info` older than a minute (crash while claiming) is cleared. `run` releases on exit, Ctrl-C and kill.
- Env: `MUSTER_CONF`, `MUSTER_BUSY_LOAD`, `MUSTER_WAKE_TIMEOUT`, `MUSTER_SSH_PORT`, `MUSTER_SSH_OPTS` (default `-o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new`).
- Busy detection is two-level: explicit claims, plus a load-average heuristic for work started outside Muster.

## Rules (identify / fix / script)
1. Node won't wake: `status` shows `off` after `wake` -> check BIOS WoL, NIC `ethtool -s <if> wol g`, same subnet. Scriptable: not yet.
2. Node stuck `claimed` after a crash -> wait for ttl or `muster release`. Scripted (ttl).
3. Job wants N nodes but only some are free -> `claim` is all-or-nothing; caller decides to retry.

## Tests
`./test/claim-test.sh` (claim, release, expiry, race, `run`; 19 checks) and `./test/acquire-test.sh` (priority, waking, self-claim), `./test/sync-reap-test.sh` (config sync, idle power-off), `./test/keys-test.sh` (ssh mesh), `./test/setup-node-test.sh` (new-machine setup, stubbed), `./test/poweroff-test.sh` (power-off rules), `./test/profile-test.sh` (profiles, spec filters, wake retry) and `python3 test/test_client.py` (JSON output, exit codes, the Python wrapper) run on this machine through a fake ssh (they touch only `/tmp/muster.claim` and `/tmp/muster.lock` here).

## Status
Claim logic tested locally (see Tests); `status` run against two real nodes. `wake` untested against a sleeping node. Needs `nodes.conf`, SSH keys, and WoL enabled on nodes. /tmp is cleared on reboot, which also clears claims (acceptable: reboot ends the job).

**Root without a password.** `setup-node.sh --apply` (default `--sudo all`) writes `/etc/sudoers.d/muster` (checked with visudo) giving the Muster user passwordless root, so anything Muster runs on that machine (VMs, installs, mounts) can use `sudo`. Anyone holding that user's ssh key then has root there. `--sudo poweroff` allows only `systemctl poweroff`; `--sudo none` writes nothing. This needs one password-typed run of the script per machine.

## Terminology
Any error in Muster, of any kind, is a **Muster Cluster Truck**. Usage: "We just experienced a Muster Cluster Truck."
