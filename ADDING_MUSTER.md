# Adding Muster support to a program

Instructions for the Claude instance building or changing a program. The goal: the program works normally on its
own, and on a machine that is on a **Muster Cluster** (the list of machines, `nodes.conf`) it can also spread its
work over other machines in that cluster. Not in a cluster = the program behaves exactly as it did before.

## 1. Decide whether it is worth it
Muster only finds, wakes, claims and powers off machines. Moving the work and the results is the program's job.
Ask the owner before adding it if any of these is unclear:
- Is there a unit of work (a file, a frame, a test) that runs independently of the others?
- Is a unit slow enough, compared with sending its input and result over the network?
- May this program's data leave this machine for another one in the cluster?

Two levels:
- **Claim-aware:** the program stays local but claims this machine while it works, so other jobs keep off it.
  Use `cluster(..., want=0)`.
- **Worker pool:** the program sends units to claimed machines.

## 2. Add the hook
Copy `app/muster_hook.py` from Muster into the program (copy it; do not import it from the Muster folder, which
is not there on a machine without Muster).

```python
from muster_hook import cluster

with cluster("myapp batch", hours=4) as workers:
    run_batch(files, workers)          # workers == []  ->  the old, local-only code path
```

The hook decides by itself: it looks for an installed Muster (`$MUSTER_DIR`, `~/muster`, then `muster` on PATH),
runs `muster whoami` (local, no network), and does nothing at all unless this machine is enrolled.

## 3. Rules (all of them apply)
1. **No Muster, no difference.** No new warnings, errors, prompts, delays or required dependencies.
2. **Find Muster only through the hook.** Never read `nodes.conf` yourself or hard-code machine names or addresses.
3. **Claim before using, always release.** Use `with cluster(...)`. Never use a machine that is not in `workers`.
4. **Waking is opt-in.** Leave `wake=False` unless the user asked, with a flag or setting (for example `--wake`).
5. **Power off only what the job woke.** The hook does this; do not power anything off yourself.
6. **Still correct with fewer machines.** Zero workers is normal: all claimed, busy or off. A worker can die
   mid-job: redo its units elsewhere, and never count a unit done until its result is back and checked.
7. **Set `hours` to the expected job length with margin.** An unreleased claim expires after that; a job that runs
   longer loses its claim, because claims are not renewed.
8. **Ask only for what you need:** `min_threads=`, `min_ram_gb=`, `need_gpu=True`, `want=`.

## 4. Worker pool: what the program has to do itself
- Windows PCs are workers only for programs that ask: `acquire` gives Linux machines unless you pass `os_name="any"`
  or `"windows"` (`--os`). Ask only after testing there. A command sent to one runs in MSYS2 bash: no `apt`, `sudo`
  or `systemctl`, paths like `/c/Users/...`, Windows builds of programs and Windows virtual environments
  (`Scripts/`, not `bin/`), and no `rsync` unless it was installed. `muster.profile()` reports each machine's `os`.
- Reach a worker with `ssh -o BatchMode=yes user@host` (from `workers`). `muster keys` set up the logins.
  This machine is never in `workers`; it does its own share locally.
- Do not assume the program is installed there. Send the code to a folder of its own (for example
  `~/.cache/<app>/`), check versions match, and install dependencies in a virtual environment inside it.
- Test each kind of machine once: run a sample there and compare with the local result. Versions differ between
  machines.
- `muster tools --apply` installs common programs (ffmpeg) on the machines, but versions differ between
  distributions: check the version on each worker and leave out one that does not suit.
- Do not assume `sudo`. If the job needs root, check `sudo -n true` on that worker and leave it out if it fails.
- Hand out small chunks and let faster machines take more. Put a time limit on every remote step.
- Clean up what you sent, also after a failure, and only inside your own folder.
- A machine that was just woken can read `busy` for a minute or two.

## 5. Record it in the program
Add a short `MUSTER.md` there: the unit of work, what is sent to workers and returned, `needs`, the flags that
turn waking on, how to clean up, and anything that went wrong while building it.

## 6. Test before calling it done
1. `MUSTER_DISABLE=1`: same output and behaviour as before the change.
2. On a machine not in a cluster: the same.
3. All other machines claimed or off: finishes locally, wakes nothing.
4. Machines idle: results identical to the local run; no claim left afterwards (`muster status`).
5. Kill the program mid-job, and separately stop one worker mid-job: claims released, results still right.
6. With waking on, from a powered-off machine: it is woken, used and powered off again. Ask the owner first.

## Example
The Image Repair Toolkit (image-repair) is a worker pool that uses Muster behind a `--muster` flag
(`pool_muster.py`, `pool_remote.py`, `pool_worker.py`, `pool_probe.py`). It predates the hook.

## Other languages
Run `muster whoami --json` (exit 0 = enrolled), then `list`, `acquire --only ... --json`, `release` and
`poweroff`; see README.md. Pass `--only` with the idle machines to avoid waking any, and release in an exit trap.
