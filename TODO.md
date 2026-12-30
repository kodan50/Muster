# Muster TODO

## Muster-enabled apps (unified integration)  [started 2026-12-12]
Done: `ADDING_MUSTER.md` (the how-to), `app/muster_hook.py` (detect, claim, release), `muster whoami`,
`test/hook-test.sh`. Left: try it on a first real program; `muster-app.json` manifest and a shared worker starter
only if a second or third app shows they are needed.
Like an X-Band game: a program works normally on its own, but if it finds a Muster
network it knows how to use it for multi-PC work. No network found = it silently does
what it always did. The Claude instance that builds or maintains the program adds the
support, so the "how to use Muster" knowledge ships inside the program.

### Rules every Muster-enabled app follows
- Detection is cheap, silent and never blocks: no prompts, no waking machines, no
  claims just to look. Short timeout, result cached for the run.
- No Muster found (no `nodes.conf`, no `muster` script, nobody reachable) = behave exactly
  as before. No warnings, no errors.
- Waking sleeping machines is opt-in (flag or setting), never a side effect of detection.
- Always claim before using a node and always release (context manager / trap), even on
  crash. Never touch a claimed node. Power off only what the app woke.
- One off switch for the user: `MUSTER_DISABLE=1` or a `~/.muster/off` file.
- The app must still be correct if only some nodes are free (use fewer, or run locally).

### Pieces to build
1. `available()` in `muster_client.py` (and a shell equivalent): returns whether a usable
   network exists and which nodes are free. Detection only, no side effects.
2. `muster-app.json` manifest in each enabled app: what it can spread out (unit of work),
   minimum/maximum nodes, needs (threads, RAM, GPU, tools), the command to start a worker
   on a node, how results come back, and what to do when nodes drop out.
3. `MUSTER.md` in each enabled app: plain instructions for the next Claude instance
   (when to use Muster, how to call it, pitfalls). Template kept in this repo.
4. A thin shared helper (`muster_app.py`) that reads the manifest, calls `acquired(...)`,
   starts workers over ssh and gathers results, so apps do not each reinvent it.
5. Test: an app run with no Muster present, with Muster present but all nodes claimed,
   and with Muster present and free.

### Integration levels (pick per app)
- L1 claim-aware: the app only checks status/claims so it does not collide with other jobs.
- L2 worker pool: the app farms its jobs out to claimed nodes.
- Candidate apps: to be chosen with the owner.

### Open questions
- Windows-side tools (PowerShell kits) cannot call Muster directly; decide whether they
  stay out or get a Linux-side wrapper.
- Where the manifest lives and who validates it.

## LLM-capable machines  [idea, 2026-12-11, not started]
Some jobs could use an LLM (text parsing, image generation, whatever else they do). A
machine should be able to say "I am LLM capable" and "what kinds of LLM can I run", so a job
that would benefit can find a suitable machine and spin one up. Unknown how useful this
will be yet; the owner already has two tools that rely on LLM work, so there is a real
use case to start from.

- Extend `muster profile` with what decides it: GPU model and memory (already reported),
  free RAM, free disk for model files, and which runtimes are installed (e.g. ollama,
  llama.cpp, a diffusion toolkit) and which models are already on the machine.
- New spec filters for `acquire` / `muster_client.py`, in the style of `--need-gpu`:
  e.g. `--need-llm KIND` (text, vision, image-gen) and a minimum model size or GPU memory.
  A sleeping machine is judged by its remembered profile, as today.
- A way to start and stop the model server on a claimed node, and to tell the caller the
  address to use. It must be stopped on release, like any other job.
- Questions: where models are stored and shared between machines; whether "LLM capable"
  is detected automatically or declared in `nodes.conf` (e.g. `llm=text,vision`); how the
  two existing LLM-based tools would call it. Link with the Muster-enabled apps item above:
  the app manifest could list "needs: llm text" as a requirement.

### Starting point: GenerativeWorkbench
The repository `kodan50/GenerativeWorkbench` (local AI generation toolkit: installers and
launchers for image, music and video). It already has much of the skeleton for the model
integration service this item needs: every pack follows the same `install.sh` / `start.sh` /
`stop.sh` / `uninstall.sh` pattern (safe to re-run), and ImageGen has a model catalog. When
we move forward, make the needed changes there (e.g. a way to report which packs and models
a machine has, to start and stop a server for a claimed node, and to print its address)
rather than building a second service. It covers image, music and video generation; text
LLMs (KoboldCpp is already one of the ImageGen backends) are not yet covered as their own
pack. Not yet checked in detail: how Muster would call it.

## TO-DO: fault flags for a caller PC (Windows)  [asked 2026-12-26, not started]
Wanted: when the workbench has marked a card on the PC you are sitting at, `muster flags` run on that PC lists it.
Today it says "no fault flags". A flag is stored on the machine it is about (`~/.muster/flags.tsv`, carried in its
profile), and `flags` only goes through the machines in `nodes.conf`. A Windows PC is only a caller, so it is not there.

- Let `flag` / `unflag` accept the calling PC (`MUSTER_CALLER`) when it is not a machine in `nodes.conf`, and keep
  its flags on the machine that runs Muster (the gateway), as the notebook is. Same fields, ids and history.
- `flags` lists them with the others, in text and `--json`, also when asked for that PC by name.
- They only inform: `acquire` never offers a caller, so there is nothing for it to skip.
- Note that the name comes from the caller's hostname (cleaned, at most 30 characters; see `muster_client.py`), and
  that the Windows shims set it too, so check all of them send the same one.
- Test next to `test/flags-test.sh`. The gateway runs its own copy of Muster, so update that copy afterwards.
- Other half, in GenerativeWorkbench (`HANDOFF.md`, same branch name): set and clear the flag for its own card.
