# Putting an old favorites list back

Every time a node's list is changed, the old one is saved first in
`/var/lib/favorites-sync/backups/` (the newest 30 are kept). The installer also saves the
list as it was before the install in `/var/backups/favorites-sync/install-DATE/`.

## 1. See the backups

```
sudo favorites-sync --restore
```

It lists them, newest first. Names look like `favorites-20261206-174147-753.bak`.

## 2. Put one back

Warning: this replaces the node's list with the backup (the list as it is now is saved
first as a `before-restore-...` backup). It also **pauses** copying from the main node,
so the backup is not overwritten 15 minutes later.

Put the backup's name in place of the example name:

```
sudo favorites-sync --restore favorites-20261206-174147-753.bak
```

Reload the AllScan or StumpyWare page.

## 3. Start copying again (later)

**DO NOT RUN NOW** (only when you want the main node's list back on this node):

```
sudo favorites-sync --resume
```

## Undo the whole install

**DO NOT RUN NOW** (removes Favorites Sync; the list stays as it is now):

```
sudo bash /tmp/install-favorites-sync.sh --uninstall
```

Then, if you want the list from before the install, copy it back from
`/var/backups/favorites-sync/install-DATE/` (the install printed the exact path).
