# Changelog

## 0.2.6 (2026-12-30)

Update the main node first, then the others. Until the main node has it, the App Users lists stay as they are.

- **App Users are synced too.** The callsigns in StumpyWare's App Users box (StumpyWare 1.9.0 and
  newer) now sync at the same time as the favorites. Add or remove one on any node and all nodes get it.
- **The first time, the lists of all nodes are put together.** Nothing is removed.
- Same safety as the favorites: a backup before every change, `--restore`, and STOPPED with
  `--undo-deletes` / `--allow-deletes` when many callsigns are gone at once. A missing file is not
  taken as "all deleted".
- The box holds at most 40 callsigns (StumpyWare's limit). One that does not fit is named in the result.
- Names and towns are not synced; each node looks them up by itself.
- Nodes without StumpyWare, or with an older one, work as before.

## 0.2.5 (2026-12-26)

Update the main node first, then the others.

- **A damaged list no longer spreads.** When 3 or more favorites, and at least a quarter of the
  list, are gone at once, the node stops, changes nothing and says so (also in `--status`).
  `sudo favorites-sync --undo-deletes` puts them back; `sudo favorites-sync --allow-deletes`
  deletes them on all nodes.
- Fix: changes made while the main node is out of reach. A favorite added and then deleted came
  back, one deleted and then added back got deleted, and an old change could beat a newer one
  made on the main node. Each change is now noted once, with the time it was first seen.
- Fix: `--restore` could put a StumpyWare settings backup (or a descriptions backup) in place of
  the favorites list. It now only takes a real favorites list, and lists only what it can put back.
- A paused node no longer shares its list, so a restored list can be checked first.
- Fix: an option that is not understood ran a sync. It now says so and does nothing.
  (`--uninstall` belongs to the installer; the command says that.)
- Fix: a favorite changed while a sync was busy could be lost.
- Fix: a node's own number in a favorite's command is changed to `%node%` for the other nodes.
- Fix: when a node with its own extras became the main node, favorites added later could go
  missing on the other nodes.
- Fix: the same node twice in the list (for example connect and monitor) are two favorites now.
- Fix: StumpyWare descriptions that did not download are tried again at the next sync.
- `--preview` also shows changes made on this node that were not sent yet.

## 0.2.4 (2026-12-08)

- **Newer version notice.** When a newer Favorites Sync is on GitHub, a red **NEWER VERSION**
  line shows right under the version number in `sudo favorites-sync --status`, and at the end
  of `sudo favorites-sync --now`, with the link to the update steps. It is written once in the
  log too. (Favorites Sync has no web page, so the notice is in the terminal.)
- How it checks: during a sync, at most once a day, it reads the `VERSION` file on GitHub (one
  short line, 10 seconds at most). Nothing is downloaded or installed, nothing about your node
  is sent, and if GitHub cannot be reached it says nothing. Works with or without StumpyWare.
- `UPDATE_CHECK=off` in `/etc/favorites-sync.conf` turns it off (the installer keeps that line).

## 0.2.3 (2026-12-07)

- Fix: with "every 24 hours" chosen, the check had no next time ("Next run: - - -")
  after install, and lost it again after every restart of the node. The 24-hour
  setting file started with an empty line that wipes all of the timer's times,
  including the "2 minutes after start-up" ones, so the timer had nothing to count
  from. The setting file now lists those times again. (Every hour was not affected.)
- `--status` now says "NOT SET" with the command to fix it if the next run is missing,
  instead of "- - -".
- The installer warns if the next check did not get a time.
- Updating: run the install line again (or `sudo favorites-sync --every daily`).

## 0.2.2 (2026-12-06)

- Fix: the hourly / daily check did not start until the node was restarted.
  The timer now also runs 2 minutes after it is switched on (install, update,
  or `--every`), and from then on every hour or every 24 hours.

## 0.2.1 (2026-12-06)

- `--status` showed the "Waiting" number twice when nothing was waiting. Fixed.

## 0.2.0 (2026-12-06)

- **Two-way sync.** The main node starts the list; after that a favorite added, deleted
  or renamed on any node reaches all nodes. Each node shares only its own changes; the
  main node collects them. Deleted favorites never come back. A clash: the main node wins.
- **Checks once an hour or once every 24 hours** (asked at install; `--every hourly|daily`
  later), plus 2 minutes after start-up. Was every 15 minutes. `--now` syncs right away.
- The installer no longer asks whether to keep a node's own favorites: the main node's
  list replaces them (they stay in the saved copy). `--keep-mine` keeps them, for that node only.
- Every installer question and message rewritten in plain words (what it asks, what each
  answer does, what is changed and what is not).
- `--uninstall --put-back` also puts back the list from before the first install.
- Favorite counts now count real favorites (not the " === SELECT ===" line).

## 0.1.1 (2026-12-06)

- Works with a main node whose Apache sends every http page to https (like the VPS):
  the redirect is followed over Tailscale. (0.1.0 said "Could not reach main node".)
- When the list in use is AllScan's sample file (`favorites-Sample.ini`, which AllScan's
  updates replace), the synced list goes into `favorites.ini` next to it instead (AllScan
  reads that first), and StumpyWare is pointed at it too. The sample file is never changed.
- Looks for the main node only on Linux machines of your own Tailscale account.
- Lighter: when nothing changed, a sync only reads the main node's small info.json
  (about 250 bytes) and stops; the list is downloaded only when it changed.

## 0.1.0 (2026-12-06)

First version.

- You type the main node's number (default 684972); change it later with `--set-master`.
- Other nodes copy the main node's list over Tailscale 2 minutes after start-up and every
  15 minutes. The node finds the main node by itself.
- Backup before every change (newest 30 kept), `--restore` to put one back.
- Main node out of reach, an empty list, or a half download: nothing changes.
- Extras per node (`/etc/favorites-sync/extras.ini`); favorites added by hand on a node
  are kept as extras, and an extra deleted by hand stays deleted.
- StumpyWare descriptions copied too (the main node's win; others kept).
- `rpt cmd <main node>` becomes `rpt cmd %node%`.
- `--check`, `--uninstall`, `--status`, `--preview`, `--pause`, `--resume`.
