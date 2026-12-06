# ASL3 Favorites Sync

Keeps the **favorites list the same on all your AllStarLink 3 (ASL3) nodes**. Built by K4JLB.

In plain words: you keep your favorites on one node, the **main node**. Your other nodes
copy that list by themselves, so a favorite you add on the main node shows up on all of
them. It works with the favorites list that **AllScan** and **StumpyWare** show (they
share one list), and with Supermon's.

- **You pick the main node.** You type its node number when you install (the usual answer
  is 684972). You can change it later with one command.
- The other nodes copy the main node's list **2 minutes after they start up**, then
  **every 15 minutes**.
- **Light on the node:** nothing runs in the background between syncs (see *How light it is*).
- The nodes find each other over **Tailscale**. The list is shared only with Tailscale and
  the node itself, never with the internet or your home network.
- **Before every change, the node's own list is backed up** (the newest 30 are kept).
- **Main node off or out of reach?** Nothing changes. The node keeps the list it has.
- **Extras:** a node can keep a few favorites of its own. Favorites you add by hand on a
  node that is not the main node are kept as that node's extras, and they stay at the
  bottom of its list after every sync. Delete one there and it stays deleted.
- StumpyWare's own descriptions (typed in its *Change a favorite* box) are copied too.
- A main-node list that comes in empty or broken is refused, so a mistake on the main
  node cannot wipe the other nodes.
- Favorites with the main node's number written in them (`rpt cmd 684972 ilink 3 ...`)
  are changed to `%node%`, so each node connects itself, not the main node.

It installs with **one pasted line** and removes with one line. It never edits
`rpt.conf`, AllScan's or StumpyWare's program files, or Apache's own settings.

## The order matters: main node FIRST

> **1. Install on your MAIN node first.** That is the node you use all the time and keep
> your favorites on (for Jerry: 684972). It becomes the master list. Installing there does
> not change its favorites; it only starts sharing them.
>
> **2. Then install on each other node, one at a time,** and point it at that main node
> (type the main node's number when asked). Those nodes then copy the main node's favorites.

## How light it is

Nothing runs all the time. There is **no background program**; only a small systemd
timer that wakes the sync up **2 minutes after start-up, then every 15 minutes**.

- Each sync takes a second or two, then it stops.
- When nothing changed, it reads one tiny file from the main node (about 250 bytes,
  over Tailscale) and stops. That is about **25 KB a day**.
- Only when the main node's list changed does it download the list (a few KB).
- The main node does nothing extra: its web server just hands out that tiny file and
  the list when a node asks.

## Coming next: two-way sync (version 0.2.0, not in this version yet)

In this version only the main node's changes spread. Version 0.2.0 will make it two-way:

1. **The main node starts the list.** When a node joins, it first gets the main node's
   list, so all nodes start out the same.
2. **After that, a change on any node spreads to all of them.** Add, delete or rename a
   favorite on any node, and within about 15 to 30 minutes every node has the change.
3. **Deleted means deleted.** Each node sends only what you changed, not its whole list,
   so an old copy on another node can never bring a deleted favorite back.
4. **The main node is the post office.** It collects the changes from the other nodes
   and passes them on. If it is off, each node keeps its changes and sends them later.
5. **If two nodes change the same favorite at the same time, the main node's change wins.**
6. It stays just as light: the same timer, and nothing is downloaded when nothing changed.

## Good to know first

- **Add, change and delete favorites on the main node.** On the other nodes, a favorite
  that came from the main node comes back at the next sync if you delete it there.
- Every node shares its own list, so any node can become the main node later.
- The main node's list is **never** changed by this add-on.

## Before you install

- ASL3 nodes with **AllScan** or **StumpyWare** (or Supermon) already installed.
- **Tailscale** on every node, all logged in to your tailnet.
- The main node gets installed **first** (see *The order matters* above).

## Quick install (one line)

Use this same line on every node, **main node first**:

- **On the main node:** type the main node's own number for **both** questions.
- **On each other node:** type that node's number, then the **main node's** number
  (or press Enter for 684972).

Log in to the node with SSH, then paste this line and press Enter:

```
read -rp "This node's number: " N; read -rp "Main node number [684972]: " M; M=${M:-684972}; cd /tmp && curl -fLO https://raw.githubusercontent.com/k4jlb/asl3-favorites-sync/main/install-favorites-sync.sh && sha256sum install-favorites-sync.sh && sudo bash install-favorites-sync.sh $N --master $M --check && read -rp "Install on node $N? [y/N] " a && [[ $a =~ ^[Yy]$ ]] && sudo bash install-favorites-sync.sh $N --master $M
```

What it does, in order:

1. Asks for **this node's number**, then the **main node's number** (press Enter for 684972).
2. Downloads the installer into `/tmp` and prints its fingerprint. Compare it with the
   fingerprint below.
3. Runs the look-only check, which changes nothing. On a node that is not the main node,
   it finds the main node and lists any favorites that are on this node but not on the
   main node.
4. Asks *Install on node ...?* Type **y** to go on. The installer asks once more.
5. If this node has favorites the main node does not have, it asks whether to **keep
   them on this node** as extras. Type **y** to keep them, or press Enter to let the main
   node's list replace them (they stay in the backup).

Fingerprint (sha256) of `install-favorites-sync.sh` 0.1.1:

```
517b633d4c4a6a36c5af449b9f26e86f31907e6ee6b87cf5569197f9777a1a0b
```

Then reload the AllScan or StumpyWare page to see the list.

## See how it is doing

```
sudo favorites-sync --status
```

Sync right now (instead of waiting up to 15 minutes):

```
sudo favorites-sync
```

See what a sync would change, without changing anything:

```
sudo favorites-sync --preview
```

## Change the main node

Run this on **each** node that is not the main node, with the new main node's number in
place of 684972:

```
sudo favorites-sync --set-master 684972
```

## Favorites for one node only (extras)

The easy way: add the favorite in AllScan or StumpyWare on that node. It is kept as an extra.

Or type them in the extras file (same layout as AllScan's `favorites.ini`, two lines each):

```
sudo nano /etc/favorites-sync/extras.ini
```

## Stop copying for a while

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

Run the quick install line again. Your settings, extras and backups are kept.

## Remove

**DO NOT RUN NOW** (only when you want to remove Favorites Sync; your favorites list stays as it is):

```
sudo bash /tmp/install-favorites-sync.sh --uninstall
```

(If `/tmp` was emptied by a reboot, download the installer again first, as in the quick install line.)

## What it adds to your node

| Path | What it is |
| --- | --- |
| `/usr/local/sbin/favorites-sync` | the sync program |
| `/etc/systemd/system/favorites-sync.timer` and `.service` | runs it 2 minutes after start-up, then every 15 minutes |
| `/etc/favorites-sync.conf` | this node's number and the main node's number |
| `/etc/favorites-sync/extras.ini` | favorites for this node only |
| `/var/lib/favorites-sync/backups/` | backups of the list, newest 30 kept |
| `/var/www/html/favorites-sync/` | this node's shared list (Tailscale only) |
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

## License

GPL v3. See [LICENSE](LICENSE).

## More ham radio tools by K4JLB

- [StumpyWare (Connect Lookup)](https://github.com/k4jlb/stumpyware): a live web page that shows who is connected to your AllStarLink node, now and in the last 24 hours.
- [ASL3 Net Logger](https://github.com/k4jlb/asl3-net-logger): a net check-in log and printable roster for your ASL3 node.
- [ASL3 44Net + Tailscale](https://github.com/k4jlb/asl3-44net-tailscale): makes 44Net Connect (WireGuard) and Tailscale work together on an ASL3 node. Script by BUBBA KD4HZN.
