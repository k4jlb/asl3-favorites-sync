# Changelog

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
