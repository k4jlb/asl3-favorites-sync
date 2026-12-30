# Maintainer notes

## Where the code lives

- `src/` holds the real files: the sync program (`favorites-sync.sh`), the systemd timer
  and service, the Apache setting and `install-template.sh`.
- `install-favorites-sync.sh` is **built** from them. Never edit it by hand. After any
  change in `src/`, run:

```
bash tools/build-installer.sh
```

## Tests

```
bash tests/test-sync.sh
```

```
bash tests/test-appusers.sh
```

The second one is for the App Users list. They can run at the same time.

It runs a fake main node and a fake other node in a temp folder (the main node's shared
folder is served on 127.0.0.1) and changes nothing on the machine. It needs `php` and
`python3`.

## Release steps

1. Change the number in `VERSION`.
2. Run `bash tools/build-installer.sh` and copy the sha256 it prints.
3. Put that sha256 in `README.md` (Fingerprint box).
4. Add a `CHANGELOG.md` entry.
5. Commit all of it together, on a branch named after the version (for example `v0.2.0`).

## Rules this project keeps

- Never edit `rpt.conf`, or AllScan's or StumpyWare's program files. The only thing it
  changes is the favorites list itself (and StumpyWare's `favorites-desc.txt` and `callfavs.txt`), and only
  on nodes that are not the main node, always after a backup.
- Find the list the way AllScan and StumpyWare do (see README, *Which list file it uses*).
- `callfavs.txt` (App Users) is only written while holding StumpyWare's own lock, `cf.lock` in the
  same folder. That lock file must stay openable by `www-data`.
- Never write AllScan's `favorites-Sample.ini`.
- Keep the list's owner and mode (AllScan needs it writable by `www-data`).
- Every file the installer writes has the line `favorites-sync-installer-v1` where it can,
  so it never overwrites a file it did not make.
- Commands in docs go in their own code box, one per box. Warnings go before the command.
  Undo or later-only boxes get a bold **DO NOT RUN NOW** line above them.
