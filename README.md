# ASL3 Favorites Sync

Keeps the **favorites list the same on all your AllStarLink 3 (ASL3) nodes**, both ways.
Built by K4JLB.

In plain words: you pick one **main node**. Its favorites list is the starting list for
all your nodes. After that, **add, delete or rename a favorite on any node, and all your
nodes get the change**. It works with the favorites list that **AllScan** and
**StumpyWare** show (on your nodes they share one list), and with Supermon's.

## Quick install (one line)

> [!WARNING]
> **Install on your MAIN node first**, then the other nodes one at a time.

Use this same line on every node:

1. **Your MAIN node first** (the node you use all the time). Type its own number for
   **both** questions. Its favorites list becomes the starting list for all your nodes.
2. **Then each other node, one at a time.** Type that node's number, then the **main
   node's** number. Each one first takes the main node's list. From then on, they all
   stay in step.

Pressing Enter at the main node question uses 684972 (K4JLB's own main node), so other
hams should always type their own main node's number.

> [!TIP]
> **Install: copy this one line.** Log in to your node with SSH, paste it, and press Enter.
>
> ```
> read -rp "This node's number: " N; read -rp "Main node number [684972]: " M; M=${M:-684972}; cd /tmp && curl -fLO https://raw.githubusercontent.com/k4jlb/asl3-favorites-sync/main/install-favorites-sync.sh && sha256sum install-favorites-sync.sh && sudo bash install-favorites-sync.sh $N --master $M --check && read -rp "Install on node $N? [y/N] " a && [[ $a =~ ^[Yy]$ ]] && sudo bash install-favorites-sync.sh $N --master $M
> ```

What it does, in order:

1. Asks for **this node's number**, then the **main node's number**.
2. Downloads the installer into `/tmp` and prints its fingerprint. Compare it with the
   fingerprint below.
3. **Step 1 and 2 of the installer change nothing.** It finds the main
   node, and tells you in plain words what installing will do on this node, including
   any favorites that are only on this node (they go away, but stay in the saved copy).
4. Asks *Install on node ...?* Type **y**. The installer then asks **how often**
   to check (type **1** for every hour or **2** for every 24 hours; Enter = every hour; not
   asked again on a node set to 24 hours) and *Install now?* Type **y**.

Fingerprint (sha256) of `install-favorites-sync.sh` 0.2.6:

```
d9eafff97631fb9c116b01ee9fe6e9be501e718ad40c817fbfd02e6bd05a88e3
```

Then reload the AllScan or StumpyWare page to see the list.

Want to keep the favorites that are only on this node (for this node only)? Add
`--keep-mine` to the end of the line, after the last `$M`.

## Before you install

- ASL3 nodes with **AllScan** or **StumpyWare** (or Supermon) already installed.
- **Tailscale** on every node, all logged in to your tailnet.
- All your nodes on the **same version** of Favorites Sync (update the main node first).

## How it works

1. **The main node starts the list.** When a node joins, its list is replaced by the
   main node's list. Its old list is saved first.
2. **After that, a change on any node spreads to all of them.** Add, delete or rename a
   favorite on any node (in AllScan or StumpyWare, as usual), and every node gets it.
3. **Deleted means deleted.** Each node sends only what you changed on it, not its whole
   list, so an old copy on another node can never bring a deleted favorite back.
4. **The main node is the post office.** It collects the changes from the other nodes,
   adds them to its list, and the other nodes copy that list. If the main node is off,
   each node keeps its changes and sends them when it is back. Nothing is lost.
5. **If two nodes change the same favorite at the same time, the main node wins.**
6. **A backup is made before every change** (the newest 30 are kept on each node).
7. **Something wrong? Nothing changes.** Main node out of reach, an empty list, or a half
   download: the node keeps the list it has.
8. **Favorites for one node only** are possible too (see *Extras* below). They are never
   sent to the other nodes.
9. StumpyWare's own descriptions (typed in its *Change a favorite* box) are copied from
   the main node to the others.
10. Favorites with the main node's number written in them (`rpt cmd 684972 ilink 3 ...`)
    are changed to `%node%`, so each node connects itself, not the main node. The same goes for
    another node's own number in a favorite you add there.

## App Users (StumpyWare 1.9.0 and newer)

The callsigns in StumpyWare's **App Users** box are synced too, at the same time as the favorites.

- **The first time**, the callsigns of all your nodes are put together. None are removed.
- **After that**, add or remove a callsign on any node, and all your nodes get the change.
- The box holds at most **40** callsigns. If your nodes have more than that together, the ones that
  do not fit are named in the result of the sync on the main node, and are not on any node's list
  after it (they stay in the backup).
- Names and towns are not synced. Each node looks those up by itself.
- The **main node** needs StumpyWare for this. Nodes without StumpyWare are left alone.

## How often, and how light it is

You choose when you install:

- **Every hour** (the usual choice), or
- **Every 24 hours**.

It also checks once, 2 minutes after a node starts up.

- There is **no background program**. A small timer wakes it up; it works for about a
  second and stops.
- When nothing changed, a check reads one tiny file from the main node (about 250 bytes).
  With hourly checks that is about **6 KB a day**. The list itself (a few KB) is only
  downloaded when something changed.
- With hourly checks, a change usually reaches all nodes within an hour or two. To send
  one right away, see *Sync right now* below.

Change how often later, on each node:

```
sudo favorites-sync --every hourly
```

or

```
sudo favorites-sync --every daily
```

## Sync right now

Run this on the node where you made the change:

```
sudo favorites-sync --now
```

Then on the main node:

```
sudo favorites-sync --now
```

Then (if you don't want to wait) on each other node:

```
sudo favorites-sync --now
```

## See how it is doing

```
sudo favorites-sync --status
```

If a newer version is on GitHub, a red **NEWER VERSION** line shows right under the first
line (see [Update](#update)). On the main node it also lists the other nodes it can see. On the other nodes it shows how
many changes made there are still waiting for the main node.

See what a sync would do, without changing anything:

```
sudo favorites-sync --preview
```

## If it says STOPPED: favorites are gone

When many favorites (or App Users callsigns) are gone from a node's list at once (3 or more, and at least a quarter of
the list), the file may be damaged. The node stops, changes nothing and sends nothing until you
answer. `sudo favorites-sync --status` shows it too.

Put the missing favorites back:

```
sudo favorites-sync --undo-deletes
```

> [!CAUTION]
> **🛑 DO NOT RUN NOW. Only if you deleted those favorites yourself: it deletes them on ALL your nodes.**
>
> ```
> sudo favorites-sync --allow-deletes
> ```

## Extras: favorites for one node only

Type them in this file on that node (same layout as AllScan's `favorites.ini`, two lines
each). They go at the end of that node's list and are never sent to other nodes:

```
sudo nano /etc/favorites-sync/extras.ini
```

## Change the main node

Run this on **every** node (the new main node too), with the new main node's number in
place of 684972.

> [!WARNING]
> **Changes not yet sent to the old main node are dropped.** If you just changed a favorite,
> do [Sync right now](#sync-right-now) first.

```
sudo favorites-sync --set-master 684972
```

## Stop syncing for a while

```
sudo favorites-sync --pause
```

Start again:

```
sudo favorites-sync --resume
```

## Put an old list back

See [ROLLBACK.md](ROLLBACK.md).

## Update

**How you know there is one:** Favorites Sync has no page of its own, so the notice shows in
the terminal. When a newer version is on GitHub, a red **NEWER VERSION** line shows right
under the version number in `sudo favorites-sync --status`, and at the end of
`sudo favorites-sync --now`. It is also written once in `/var/log/favorites-sync.log`. The
node reads the newest version number from GitHub at most once a day, during a sync (one
short line; nothing about your node is sent, nothing is downloaded or installed by itself).
To turn that off, add this line to `/etc/favorites-sync.conf`:

```
UPDATE_CHECK=off
```

**To update:** paste the [one line at the top](#quick-install-one-line) again, **main node first**. Your settings, extras and backups
are kept. It asks the how-often question again (Enter keeps every hour).

## Remove (uninstall)

Removing it from one node does not touch your other nodes. If you remove it from the
**main node**, the other nodes stop getting changes (they keep their lists).

> [!CAUTION]
> **🛑 DO NOT RUN NOW. Removes Favorites Sync; this node's favorites list stays as it is now.**
>
> ```
> sudo bash /tmp/install-favorites-sync.sh --uninstall
> ```

> [!CAUTION]
> **🛑 DO NOT RUN NOW. Removes Favorites Sync AND puts back this node's favorites list as it was before you first installed it; the list as it is now is saved first.**
>
> ```
> sudo bash /tmp/install-favorites-sync.sh --uninstall --put-back
> ```

(If `/tmp` was emptied by a reboot, download the installer again first:)

> [!TIP]
> **Copy this one line.**
>
> ```
> cd /tmp && curl -fLO https://raw.githubusercontent.com/k4jlb/asl3-favorites-sync/main/install-favorites-sync.sh
> ```

What remove takes away: the sync program, its timer, its web server setting and its
shared folder, and its settings file. What it keeps: your favorites list, the backups
(`/var/lib/favorites-sync/backups`, `/var/backups/favorites-sync`) and the extras
(`/etc/favorites-sync`).

> [!CAUTION]
> **🛑 DO NOT RUN NOW. Removes Favorites Sync and also deletes those backups and extras.**
>
> ```
> sudo bash /tmp/install-favorites-sync.sh --uninstall --delete-data
> ```

## What it adds to your node

| Path | What it is |
| --- | --- |
| `/usr/local/sbin/favorites-sync` | the sync program |
| `/etc/systemd/system/favorites-sync.timer` and `.service` | the hourly (or daily) check, and 2 minutes after start-up |
| `/etc/favorites-sync.conf` | this node's number and the main node's number |
| `/etc/favorites-sync/extras.ini` | favorites for this node only |
| `/var/lib/favorites-sync/` | backups (newest 30) and what it needs to remember (also the newest version number on GitHub) |
| `/var/backups/favorites-sync/` | the list as it was at each install |
| `/var/www/html/favorites-sync/` | this node's shared lists and changes (Tailscale only) |
| `/etc/apache2/conf-available/favorites-sync.conf` | lets only Tailscale and the node itself read that folder |
| `/var/log/favorites-sync.log` | what each sync did |

## Which list file it uses

The same one your apps show, found the way they find it:

1. The list StumpyWare names in `/var/lib/connect-lookup/panel/favorites-file.txt`
   (when AllScan is also installed, that is AllScan's list).
2. AllScan's own order: `favorites.ini` in its folder, then Supermon's, then `/etc/allscan/`.
3. StumpyWare's own list (`/var/lib/connect-lookup/panel/favorites.ini`) when AllScan is not there.

AllScan's sample file (`favorites-Sample.ini`) is never written, because AllScan's updates
replace it. If that is the list a node uses now, the synced list goes into `favorites.ini`
in the same folder (AllScan reads it first), and StumpyWare's pointer is moved to it, so
both apps still show one list. The sample file is left as it is.

App Users are always in `/var/lib/connect-lookup/panel/callfavs.txt` (StumpyWare's own file).

## If a node's changes do not reach the others

On the main node, `sudo favorites-sync --status` lists the other nodes it can see. If a
node is missing there, the main node cannot reach that node's web server over Tailscale
(port 80 or 443). That node still gets the main node's changes; only its own changes
cannot be collected.

## License

GPL v3. See [LICENSE](LICENSE).

## Contact

K4JLB: [k4jlb@outlook.com](mailto:k4jlb@outlook.com)

## More ham radio tools by K4JLB

- [StumpyWare (Connect Lookup)](https://github.com/k4jlb/stumpyware): a live web page that shows who is connected to your AllStarLink node, now and in the last 24 hours.
- [ASL3 Net Logger](https://github.com/k4jlb/asl3-net-logger): a net check-in log and printable roster for your ASL3 node.
- [ASL3 44Net + Tailscale](https://github.com/k4jlb/asl3-44net-tailscale): makes 44Net Connect (WireGuard) and Tailscale work together on an ASL3 node. Script by BUBBA KD4HZN.
