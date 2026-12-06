#!/bin/bash
# ======================================================================
#  ASL3 Favorites Sync - installer for AllStarLink 3 (ASL3) nodes
#
#  Keeps the favorites list the same on all your nodes. You pick one
#  main node (you type its number). The other nodes copy its list over
#  Tailscale when they start up and every 15 minutes. Each node backs
#  up its own list first, and can keep a few extras of its own. If the
#  main node cannot be reached, the list is left as it is.
#  Built by K4JLB.
#
#  Install:     sudo bash install-favorites-sync.sh YOURNODE
#  Check only:  sudo bash install-favorites-sync.sh YOURNODE --check
#  Remove:      sudo bash install-favorites-sync.sh --uninstall
#
#  It never edits rpt.conf, AllScan's or StumpyWare's program files, or
#  Apache's own settings. It only adds its own files (listed by --check)
#  and, on nodes that are not the main node, changes the favorites list.
#
#  ASL3 Favorites Sync - Copyright (C) 2026 K4JLB
#  This program is free software: you can redistribute it and/or modify it
#  under the terms of the GNU General Public License as published by the Free
#  Software Foundation, either version 3 of the License, or (at your option)
#  any later version. It is distributed in the hope that it will be useful,
#  but WITHOUT ANY WARRANTY; without even the implied warranty of
#  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General
#  Public License for details: the LICENSE file, or https://www.gnu.org/licenses/
# ======================================================================
case "$(head -c 3000 "$0" 2>/dev/null)" in *$'\r'*) echo "This file was saved with Windows line endings. Fix it with:  sed -i 's/\r\$//' $0   and run it again."; exit 1;; esac

VERSION="@VERSION@"
MARK="favorites-sync-installer-v1"
DEFAULT_MASTER=684972
BIN=/usr/local/sbin/favorites-sync
UNIT=/etc/systemd/system/favorites-sync.service
TIMER=/etc/systemd/system/favorites-sync.timer
APCONF=/etc/apache2/conf-available/favorites-sync.conf
CONF=/etc/favorites-sync.conf
EXDIR=/etc/favorites-sync
EXTRAS=$EXDIR/extras.ini
DATA=/var/lib/favorites-sync
WEB=/var/www/html/favorites-sync
LOGF=/var/log/favorites-sync.log
RPT=/etc/asterisk/rpt.conf
BK=/var/backups/favorites-sync
STAMP=$(date +%Y%m%d-%H%M%S)

NODE=""
MASTER=""
YES=0
DELDATA=0
MODE=install
CHANGED=0
NEXT_IS_MASTER=0

say()  { printf '%s\n' "$*"; }
note() { printf '  - %s\n' "$*"; }
warn() { printf '  WARNING: %s\n' "$*"; }
die() {
  printf '\nERROR: %s\n' "$*" >&2
  if [ "$CHANGED" = 1 ] && [ "$MODE" = install ]; then
    printf '\nThe install stopped part-way. To remove what was added, run:\n  sudo bash %s --uninstall\n' "$0" >&2
  elif [ "$CHANGED" = 0 ]; then
    printf 'Nothing on this node was changed.\n' >&2
  fi
  exit 1
}
ask() {
  [ "$YES" = 1 ] && return 0
  local a
  printf '\n  %s\n  Type  y  and press Enter to go ahead, or just press Enter to cancel: ' "$1"
  read -r a </dev/tty 2>/dev/null || { printf '\n'; return 1; }
  case "$a" in y|Y|yes|YES|Yes) return 0 ;; *) return 1 ;; esac
}
usage() {
  cat <<'EOF_USAGE'
ASL3 Favorites Sync installer

  Install:     sudo bash install-favorites-sync.sh YOURNODE
  Check only:  sudo bash install-favorites-sync.sh YOURNODE --check
               (looks at your node and changes nothing)
  Remove:      sudo bash install-favorites-sync.sh --uninstall

Options:
  --master NODE   the main node whose list the others copy (asked if not given;
                  the usual answer is 684972)
  --check         run the checks only, change nothing
  --yes           do not ask for confirmation
  --uninstall     remove everything this installer added (your favorites list,
                  the backups and the extras list are kept)
  --delete-data   with --uninstall: also delete the backups and the extras list
  --help          show this text

After installing, the node has the command  favorites-sync  (sudo favorites-sync --help).
EOF_USAGE
}
ours() { [ ! -e "$1" ] || grep -q "$MARK" "$1" 2>/dev/null; }

emit_bin() { cat <<'FS_EOF_BIN'
@@FILE:src/favorites-sync.sh@@
FS_EOF_BIN
}
emit_unit() { cat <<'FS_EOF_UNIT'
@@FILE:src/favorites-sync.service@@
FS_EOF_UNIT
}
emit_timer() { cat <<'FS_EOF_TIMER'
@@FILE:src/favorites-sync.timer@@
FS_EOF_TIMER
}
emit_apconf() { cat <<'FS_EOF_APCONF'
@@FILE:src/apache-favorites-sync.conf@@
FS_EOF_APCONF
}

# ----------------------------------------------------------------------
#  Arguments
# ----------------------------------------------------------------------
for a in "$@"; do
  if [ "$NEXT_IS_MASTER" = 1 ]; then
    [[ $a =~ ^[0-9]{3,7}$ ]] || { usage; die "--master needs a node number, for example --master 684972"; }
    MASTER=$a; NEXT_IS_MASTER=0; continue
  fi
  case "$a" in
    --check) MODE=check ;;
    --uninstall) MODE=uninstall ;;
    --delete-data) DELDATA=1 ;;
    --master) NEXT_IS_MASTER=1 ;;
    --master=*) MASTER=${a#--master=}; [[ $MASTER =~ ^[0-9]{3,7}$ ]] || die "--master needs a node number" ;;
    --yes|-y) YES=1 ;;
    --help|-h) usage; exit 0 ;;
    *) if [[ $a =~ ^[0-9]{3,7}$ ]]; then NODE=$a; else usage; die "Not understood: $a"; fi ;;
  esac
done
[ "$NEXT_IS_MASTER" = 1 ] && die "--master needs a node number, for example --master 684972"
[ "$(id -u)" = 0 ] || die "Please run it with sudo, for example:  sudo bash $0 ${NODE:-YOURNODE}"

say ""
say "=== ASL3 Favorites Sync $VERSION ==="

# ----------------------------------------------------------------------
#  Remove
# ----------------------------------------------------------------------
if [ "$MODE" = uninstall ]; then
  say ""
  say "This removes the Favorites Sync program, its timer and its shared page."
  say "Your favorites list stays as it is now (AllScan and StumpyWare keep working)."
  [ "$DELDATA" = 1 ] && say "It also DELETES the backups ($DATA/backups) and the extras list ($EXDIR)."
  ask "Remove ASL3 Favorites Sync from this node?" || { say "Cancelled. Nothing was changed."; exit 0; }
  systemctl disable --now favorites-sync.timer >/dev/null 2>&1
  systemctl stop favorites-sync.service >/dev/null 2>&1
  for f in "$TIMER" "$UNIT"; do ours "$f" && rm -f "$f" && note "removed $f"; done
  systemctl daemon-reload 2>/dev/null
  if [ -e "$APCONF" ] && ours "$APCONF"; then
    a2disconf -q favorites-sync >/dev/null 2>&1
    rm -f "$APCONF" && note "removed $APCONF"
    systemctl reload apache2 >/dev/null 2>&1
  fi
  if [ -d "$WEB" ]; then rm -f "$WEB"/favorites.ini "$WEB"/descriptions.txt "$WEB"/info.json "$WEB"/*.tmp; rmdir "$WEB" 2>/dev/null && note "removed $WEB"; fi
  ours "$BIN" && rm -f "$BIN" && note "removed $BIN"
  rm -f "$CONF" && note "removed $CONF"
  if [ "$DELDATA" = 1 ]; then
    rm -rf "$DATA" "$EXDIR" "$LOGF" && note "deleted $DATA, $EXDIR and $LOGF"
  else
    note "kept the backups in $DATA/backups and the extras list in $EXDIR"
  fi
  say ""
  say "ASL3 Favorites Sync is removed."
  exit 0
fi

# ----------------------------------------------------------------------
#  Checks (both --check and install)
# ----------------------------------------------------------------------
say ""
say "Checking this node (nothing is changed yet):"
command -v asterisk >/dev/null 2>&1 || [ -x /usr/sbin/asterisk ] || die "Asterisk was not found. This is for AllStarLink 3 nodes."
note "Asterisk: found"

# this node's number
RPTNODES=$(grep -oE '^\[[0-9]{3,7}\]' "$RPT" 2>/dev/null | tr -d '[]' | sort -u)
if [ -z "$NODE" ]; then
  if [ "$(grep -c . <<<"$RPTNODES")" = 1 ]; then NODE=$RPTNODES
  else die "Type your node number after the file name, for example:  sudo bash $0 684973"; fi
fi
if [ -n "$RPTNODES" ] && ! grep -qx "$NODE" <<<"$RPTNODES"; then
  warn "node $NODE is not in $RPT (found: $(tr '\n' ' ' <<<"$RPTNODES")). Check the number."
  [ "$MODE" = install ] && { ask "Go on with node $NODE anyway?" || die "Cancelled."; }
fi
note "This node: $NODE"

for t in php curl flock sha256sum systemctl; do
  command -v $t >/dev/null 2>&1 || die "'$t' is missing. AllScan and StumpyWare need it too; install it first (for php:  sudo apt install php-cli)."
done
note "php, curl, systemd: found"
HAVE_APACHE=0
if command -v a2enconf >/dev/null 2>&1 && [ -d /etc/apache2/conf-available ]; then HAVE_APACHE=1; note "Apache: found"
else warn "Apache was not found. This node can copy the main node's list, but cannot share its own."; fi
if command -v tailscale >/dev/null 2>&1 && TSIP=$(tailscale ip -4 2>/dev/null | head -1) && [ -n "$TSIP" ]; then
  note "Tailscale: up ($TSIP)"
else
  warn "Tailscale is not up on this node. The nodes find each other over Tailscale."
  TSIP=""
fi

# the favorites list AllScan / StumpyWare use (the same search the sync program does)
TMPBIN=$(mktemp); emit_bin | sed "s/@VERSION@/$VERSION/" > "$TMPBIN"
TMPCONF=$(mktemp)
trap 'rm -f "$TMPBIN" "$TMPCONF"' EXIT
STATUS=$(FS_CONF=$TMPCONF bash "$TMPBIN" --status 2>/dev/null)
LIST=$(sed -n 's/^List file:   //p' <<<"$STATUS")
INUSE=$(sed -n 's/.*(in use now: \(.*\); the first sync makes.*/\1/p' <<<"$STATUS")
case "$LIST" in
  ""|"none found") die "No favorites list was found. Install AllScan or StumpyWare first (they make the list)." ;;
esac
if [ -n "$INUSE" ]; then
  note "Favorites list in use now: $INUSE ($(grep -c '^[[:space:]]*cmd' "$INUSE") favorites)"
  note "That is AllScan's sample file, which AllScan's updates replace. The synced list goes in"
  note "$LIST instead (AllScan reads it first; StumpyWare is pointed at it too). The sample file is left as it is."
elif [ -f "$LIST" ]; then note "Favorites list: $LIST ($(grep -c '^[[:space:]]*cmd' "$LIST") favorites)"
else note "Favorites list: $LIST (not there yet; it will be made)"; fi

# the main node
if [ -z "$MASTER" ] && [ -f "$CONF" ]; then MASTER=$(sed -n 's/^MASTER_NODE=\([0-9]*\)$/\1/p' "$CONF" | head -1); fi
if [ -z "$MASTER" ]; then
  if [ "$YES" = 1 ]; then MASTER=$DEFAULT_MASTER
  else
    printf '\n  Which node is the MAIN node (the one whose favorites the others copy)?\n  Type its node number and press Enter, or just press Enter for %s: ' "$DEFAULT_MASTER"
    read -r MASTER </dev/tty 2>/dev/null || MASTER=""
    MASTER=${MASTER//[^0-9]/}
    [ -n "$MASTER" ] || MASTER=$DEFAULT_MASTER
  fi
fi
[[ $MASTER =~ ^[0-9]{3,7}$ ]] || die "That main node number does not look right: $MASTER"
if [ "$MASTER" = "$NODE" ]; then
  note "Main node: $MASTER - THIS node is the main node. Its list is shared, never changed."
else
  note "Main node: $MASTER - this node will copy its list."
fi
printf 'MASTER_NODE=%s\nTHIS_NODE=%s\n' "$MASTER" "$NODE" > "$TMPCONF"
[ -f "$CONF" ] && grep -E '^(MASTER_HOST|KEEP_LOCAL_ADDS)=' "$CONF" >> "$TMPCONF"

PREVIEW=""
if [ "$MASTER" != "$NODE" ]; then
  if [ -n "$TSIP" ]; then
    say ""
    say "Looking for main node $MASTER on Tailscale (up to a minute)..."
    PREVIEW=$(FS_CONF=$TMPCONF bash "$TMPBIN" --preview 2>&1)
    printf '%s\n' "$PREVIEW" | sed 's/^/    /'
    if grep -q 'Could not reach' <<<"$PREVIEW"; then
      warn "main node $MASTER was not found. Install Favorites Sync on node $MASTER FIRST, then here."
      warn "(If you install here anyway, this node keeps its list until the main node is there.)"
    fi
  fi
fi

say ""
say "Files this installer adds (each has the line '$MARK' where it can):"
note "$BIN  (the sync program; run  sudo favorites-sync --help)"
note "$UNIT and $TIMER  (runs 2 minutes after start-up, then every 15 minutes)"
[ "$HAVE_APACHE" = 1 ] && note "$APCONF  (lets only Tailscale and this node read the shared list)"
[ "$HAVE_APACHE" = 1 ] && note "$WEB/  (this node's shared list: favorites.ini, descriptions.txt, info.json)"
note "$CONF  (settings: main node $MASTER, this node $NODE)"
note "$EXTRAS  (favorites for this node only; starts empty)"
note "$DATA/  (backups of your list, newest 30 kept) and $LOGF"
if [ "$MASTER" != "$NODE" ]; then
  say ""
  say "On THIS node the favorites list will be replaced with the main node's list"
  say "(after a backup), now and every 15 minutes. Favorites you add here later by"
  say "hand are kept as extras. To add a favorite on ALL nodes, add it on node $MASTER."
fi

if [ "$MODE" = check ]; then
  say ""
  say "Check finished. Nothing on this node was changed."
  exit 0
fi

# ----------------------------------------------------------------------
#  Install
# ----------------------------------------------------------------------
for f in "$BIN" "$UNIT" "$TIMER" "$APCONF"; do
  ours "$f" || die "$f is already there and was not made by this installer. Nothing was changed."
done
ask "Install ASL3 Favorites Sync $VERSION on node $NODE (main node $MASTER)?" || { say "Cancelled. Nothing was changed."; exit 0; }

say ""
say "Installing:"
# a safety copy of the list as it is now, before anything else
mkdir -p "$BK/install-$STAMP"
for f in "$LIST" "$INUSE"; do
  [ -n "$f" ] && [ -f "$f" ] && cp -p "$f" "$BK/install-$STAMP/" && note "your list as it is now: $BK/install-$STAMP/$(basename "$f")"
done
[ -f /var/lib/connect-lookup/panel/favorites-file.txt ] && cp -p /var/lib/connect-lookup/panel/favorites-file.txt "$BK/install-$STAMP/"
[ -f /var/lib/connect-lookup/panel/favorites-desc.txt ] && cp -p /var/lib/connect-lookup/panel/favorites-desc.txt "$BK/install-$STAMP/"
CHANGED=1

install -m 755 "$TMPBIN" "$BIN" && note "$BIN"
install -d -m 755 "$DATA" "$DATA/backups" "$EXDIR"
if [ ! -f "$EXTRAS" ]; then
  cat > "$EXTRAS" <<'EOF_EXTRAS'
; ASL3 Favorites Sync - extra favorites for THIS node only.
; They are added at the end of the main node's list on every sync.
; Same layout as AllScan's favorites.ini, two lines each, for example:
;
; label[] = "W1AW Test Hub 12345"
; cmd[] = "rpt cmd %node% ilink 3 12345"
EOF_EXTRAS
  chmod 644 "$EXTRAS"
fi
note "$EXTRAS"
printf '# ASL3 Favorites Sync settings (change the main node with: sudo favorites-sync --set-master NODE)\n' > "$CONF.new"
cat "$TMPCONF" >> "$CONF.new"
grep -q '^KEEP_LOCAL_ADDS=' "$CONF.new" || echo 'KEEP_LOCAL_ADDS=yes' >> "$CONF.new"
grep -q '^MASTER_HOST=' "$CONF.new" || printf '# MASTER_HOST= blank finds the main node by itself; or type its Tailscale name or address\nMASTER_HOST=\n' >> "$CONF.new"
mv -f "$CONF.new" "$CONF" && chmod 644 "$CONF" && note "$CONF"

if [ "$HAVE_APACHE" = 1 ]; then
  install -d -m 755 "$WEB"
  emit_apconf > "$APCONF" && chmod 644 "$APCONF"
  a2enconf -q favorites-sync >/dev/null 2>&1
  if apache2ctl configtest >/dev/null 2>&1; then
    if systemctl reload apache2 >/dev/null 2>&1; then note "$APCONF (Apache reloaded)"; else warn "Apache could not be reloaded. Run:  sudo systemctl reload apache2"; fi
  else
    a2disconf -q favorites-sync >/dev/null 2>&1; rm -f "$APCONF"
    warn "Apache did not accept the new setting, so it was taken out again. This node will not share its list."
  fi
fi

emit_unit > "$UNIT"; emit_timer > "$TIMER"; chmod 644 "$UNIT" "$TIMER"
systemctl daemon-reload 2>/dev/null
note "$UNIT and $TIMER"

# first time on a node that is not the main node: favorites only here
if [ "$MASTER" != "$NODE" ] && grep -q '^On this node but not on the main node' <<<"$PREVIEW"; then
  say ""
  say "  These favorites are on this node but NOT on main node $MASTER:"
  sed -n '/^On this node but not on the main node/,/^[^ ]/p' <<<"$PREVIEW" | grep '^    ' | sed 's/^/  /'
  if [ "$YES" = 1 ]; then KEEP=y
  else
    printf '\n  Keep them on this node too (as extras)?\n  Type  y  to keep them, or press Enter to let the main node'"'"'s list replace them\n  (they stay in the backup): '
    read -r KEEP </dev/tty 2>/dev/null || KEEP=y
  fi
  case "$KEEP" in y|Y|yes|YES|Yes) "$BIN" --keep-local | sed 's/^/  - /' ;; *) note "not kept (they are in $BK/install-$STAMP)" ;; esac
fi

say ""
say "First sync:"
"$BIN" | sed 's/^/  - /'
systemctl enable --now favorites-sync.timer >/dev/null 2>&1 && note "timer on: runs 2 minutes after start-up, then every 15 minutes"

say ""
say "Done. ASL3 Favorites Sync $VERSION is installed on node $NODE."
say "See how it is doing any time with:   sudo favorites-sync --status"
[ "$MASTER" != "$NODE" ] && say "Reload the AllScan or StumpyWare page to see the list."
exit 0
