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
first as a `before-restore-...` backup). It also **pauses** syncing on this node, so you
can check the list first.

Put the backup's name in place of the example name:

```
sudo favorites-sync --restore favorites-20261206-174147-753.bak
```

Reload the AllScan or StumpyWare page.

## 3. Start syncing again (later)

When you start again, the list you put back **counts as your change and is shared with
all your nodes** (on the main node or any other node).

> [!CAUTION]
> **🛑 DO NOT RUN NOW.** Only when you are happy with the list you put back.
>
> ```
> sudo favorites-sync --resume
> ```

## Undo the whole install

> [!CAUTION]
> **🛑 DO NOT RUN NOW.** Removes Favorites Sync and puts back this node's list as it was before the first install; the list as it is now is saved first.
>
> ```
> sudo bash /tmp/install-favorites-sync.sh --uninstall --put-back
> ```
