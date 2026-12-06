# What Omatree does to your computer

Omatree is a tree that lives on your bar. It is also software you are installing
into your desktop shell, and the screenshot cannot tell you what that means.
This file can.

Every path and command below is greppable in this repository. If the code
contradicts something written here, that is a bug — please open an issue.

## What it is, and what runs it

An **Omarchy shell plugin**. It is not a separate application with its own
window; it loads into the Omarchy desktop shell (Quickshell) and runs **inside
that process**. Three parts:

| Part | What it is |
|---|---|
| `BarWidget.qml` | the mark on your bar, and the panel it opens |
| `Service.qml` | a headless service that keeps the tree growing whether or not the panel is open |
| `Desktop.qml` | a layer-shell window, only when you set the tree on your desktop |

Two consequences worth stating plainly:

- **It runs unsandboxed, with your user account's access.** Omarchy's own plugin
  documentation says this about added plugins. A small tree on a bar has the
  same reach as any program you run. That is not unique to Omatree — it is true
  of every shell plugin — but you should decide with it in mind rather than
  infer safety from the size of the icon.
- **It shares a process with your shell.** A crash in plugin code can take the
  bar, menus and notifications down with it. It has been stable in daily use on
  the author's machine, which is evidence, not a guarantee.

## What it answers

Three targets on the shell's own IPC socket (`qs ipc`), which any program running
as your user can call — the same as every shell IPC target:

- `tiedeyez.omatree` — `open`, `close`, `show`, `hide`, `toggle` the panel.
  Provided by the shell's panel base, not written here.
- `tiedeyez.omatree.fx` — `preview water|light|ambient|feed` plays that care
  action's **animation only**, in an open panel. Nothing is watered, lit or
  fed; no state is read or written. It exists to tune the effects against the
  live shell.
- `tiedeyez.omatree.care` — `water` and `feed` do exactly what the panel's
  water and feed pills do (and the bar mark's middle-click): clear that need
  and save the tree's state file. `status` changes nothing. Each answers one
  line: the tree's name, life stage, genus, what it is saying and its four care
  levels. They take no arguments, and nothing else about the tree can be
  changed from here (no planting, pruning, grafting or harvesting).

## What it writes

Everything lives under `$XDG_STATE_HOME/omarchy/` (by default
`~/.local/state/omarchy/`). Writes are atomic.

| Path | When | What |
|---|---|---|
| `omatree-state.json` | continuously | your tree: seed, species, age, growth, water and light history, name, settings |
| `omatree-grafts/outbox/*.omatree-graft.json` | when you export a cutting | a cutting you chose to share |
| `omagotchi-platforms.d/tiedeyez.omatree.json` | when the tree is on the desktop | where the tree's branches are, so a companion pet can find a perch. Geometry only |

It writes nothing outside that directory, nothing in `/etc` or `/usr`, and never
uses `sudo`.

**One historical deletion.** On first run after updating to 1.2.3 it removes
`~/.local/state/omarchy/omatree-companion.json`, its own obsolete file from an
earlier version. It deletes nothing else, ever.

## What it reads

Its own state and graft inbox, the active Omarchy theme (through the shell's
own `Color`/`Style`, so the tree matches your desktop), the date and your
locale's country (through Qt, only to know the season and which hemisphere's
calendar to keep; nothing leaves the machine) — **and a few files that
belong to other plugins**, which deserves an explanation rather than a footnote:

| Path | Why |
|---|---|
| `~/.local/state/omarchy/settings/weather-current.json` | the weather where you are affects how the tree grows, and whether it is cold enough for snow to lie. Written by Omarchy's weather widget; Omatree only reads it |
| `~/.local/state/omarchy/omagotchi-state.json` | so the tree knows whether an Omagotchi companion is present and whether it is asleep — a sleeping pet means the tree keeps still and does not sparkle |
| `~/.config/omarchy/shell.json` | only to see whether the Omarchy Pets widget (`raiden-meixelysia.omarchy-pets`) is in your bar and which pet you picked, so that pet can stand on the pot |
| `~/.codex/pets/<id>/pet.json` and the first 64 bytes of its sprite sheet | read by a child process, never by the shell itself: each Omarchy Pets pet's metadata and the image's type and size, to draw the squad on the pot and saucer and name its members. Only regular files inside the pet's own folder are accepted (no symlinks; `pet.json` at most 64 KiB; the sheet a plain file name, PNG or WebP, at most 64 MiB, 16384 a side and 64 MP); at most 500 entries are looked at and 8 pets used. The accepted sheet is then decoded by the shell as an image |

All read-only, all other plugins' own files on your disk, and all ignored if
absent.

**Whether you are at the machine.** The tree's needs only move while you are
here, so Omatree asks the shell's own idle service (`omarchy.idle`: the
screensaver, lock and "stay awake" state) whether the session is idle. On a
host without that service it uses Quickshell's `IdleMonitor` (the Wayland
idle-notify protocol, 5-minute timeout, honouring idle inhibitors). Either way
it learns one yes/no — idle or not — and nothing about what you are doing: no
keys, no pointer, no windows. Omatree reads no documents, no browser data, no shell history, and
nothing outside the paths listed here.

## What other programs it runs

| Command | When |
|---|---|
| `/usr/bin/mkdir -p` | creating its own state directories |
| `/usr/bin/sh -c "find \"$1\" … | sort | head -1"` | only when Omarchy Pets is installed and you haven't picked a specific pet — to find the first one. The pets directory is passed as a positional argument, never spliced into the script, and `PATH` is pinned to `/usr/bin`. Lists directory names, reads nothing |
| `/usr/bin/python3 -I -c "…"` (graft reader) | when you pick a file from the graft inbox: opens it once with `O_NOFOLLOW`, checks that same descriptor is a regular file, and reads at most 16 KiB + 1 byte from it. Symlinks, FIFOs, directories and devices are refused |
| `/usr/bin/python3 -I -c "…"` (pet scan; the text is `dev/petscan.py`) | only when Omarchy Pets is installed: the bounded look described above, for the picked pet and the squad. It is given the pets folder and the picked pet's id as arguments, never pasted into the script; it reads, never writes; and it is killed if it has not answered in five seconds |
| `/usr/bin/rm -f` | the one-time removal of the obsolete file described above |
| `omarchy-notification-send` | a desktop notification — the tree is thirsty, a graft took |
| `omarchy-shell -q shell summon tiedeyez.omatree` | opening its own panel from the desktop ornament |

The one shell above runs a fixed script with its only input as an argument.
Python runs in isolated mode (`-I`: no `PATH` lookup, no `PYTHON*` environment,
no user site-packages). Nothing downloaded is executed, and nothing in a state
or graft file is run as code.

## Network

**None.** Omatree makes no network connections of any kind — no telemetry, no
analytics, no update check, no asset fetching, no phoning home. Your tree is
grown from a seed derived from your own machine and never leaves it.

Grafts are files. If you send someone a cutting, you send it yourself, the way
you would send any file.

## What it does not do

No credentials, keyring or password access. No camera, microphone, location or
clipboard. No reading of other applications' data beyond the files named
above. No auto-update. No background process outside the shell it is part of. No code
execution from data.

## Who maintains it

Tiedeyez. MIT licensed. Source in this repository — the tree, the growth model
and the renderer are all here to read.

## Check it yourself

```sh
grep -rn "Process\|execDetached\|command:" *.qml     # every program it runs
grep -rn "FileView\|setText\|statePath\|stateDir" *.qml   # every file it touches
grep -rn "XMLHttpRequest\|fetch(\|http" *.qml        # returns nothing
```

You can also open **Super + Space → Setup → Plugins** to see what is installed
and disable or remove anything, without installing or changing anything by
looking.
