#!/bin/bash
# ======================================================================
#  ASL3 Favorites Sync - installer for AllStarLink 3 (ASL3) nodes
#
#  Keeps the favorites list the same on all your nodes, both ways.
#  You pick one main node (you type its number): its list is the starting
#  list. After that, a favorite added, deleted or renamed on any node
#  reaches all of them, over Tailscale. It checks once an hour (or once
#  a day, your choice). A backup is made before every change. If the main
#  node cannot be reached, nothing is changed. Built by K4JLB.
#
#  Install:     sudo bash install-favorites-sync.sh YOURNODE
#  Check only:  sudo bash install-favorites-sync.sh YOURNODE --check
#  Remove:      sudo bash install-favorites-sync.sh --uninstall
#
#  It never edits rpt.conf, AllScan's or StumpyWare's program files, or
#  Apache's own settings. It only adds its own files (listed by --check)
#  and changes the favorites list itself (after a backup).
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
TIMERD=/etc/systemd/system/favorites-sync.timer.d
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
KEEPMINE=0
PUTBACK=0
EVERY=""
ONLY=""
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
  printf '\n  %s\n  Type  y  and press Enter to go ahead. Just press Enter to stop (nothing is changed): ' "$1"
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
  --master NODE   your main node (asked if not given; the usual answer is 684972)
  --hourly        check once an hour (the usual choice; asked if not given)
  --daily         check once every 24 hours
  --keep-mine     keep the favorites that are only on this node (this node only)
  --check         look only, change nothing
  --yes           do not ask questions (main node 684972, hourly)
  --uninstall     take it off this node (your favorites list, the backups and
                  the extras are kept)
  --put-back      with --uninstall: also put back the favorites list as it was
                  before the FIRST install (from the copy saved then)
  --delete-data   with --uninstall: also delete the backups and the extras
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
    --put-back) PUTBACK=1 ;;
    --keep-mine) KEEPMINE=1 ;;
    --hourly) EVERY=hourly ;;
    --daily) EVERY=daily ;;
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
  say "This takes Favorites Sync off this node: the sync program, its timer"
  say "and the small shared folder. AllScan and StumpyWare keep working as before."
  say "Other nodes are not touched."
  [ "$PUTBACK" = 1 ] || say "Your favorites list stays exactly as it is now."
  FIRST=$(ls -1d "$BK"/install-* 2>/dev/null | sort | head -1)
  if [ "$PUTBACK" = 1 ]; then
    [ -n "$FIRST" ] || die "No copy from before the first install was found in $BK. Nothing was changed."
    if [ ! -f "$FIRST/where.txt" ]; then   # saved by 0.1.x: work out where each file came from
      ldir=/var/www/html/allscan; [ -d "$ldir" ] || ldir=/var/lib/connect-lookup/panel
      [ -f "$FIRST/favorites-file.txt" ] && p=$(head -1 "$FIRST/favorites-file.txt") && [[ $p == /*.ini ]] && ldir=$(dirname "$p")
      for f in "$FIRST"/*; do
        case "$(basename "$f")" in
          favorites-file.txt|favorites-desc.txt|callfavs.txt) echo "/var/lib/connect-lookup/panel/$(basename "$f")" ;;
          *.ini) echo "$ldir/$(basename "$f")" ;;
        esac
      done > "$FIRST/where.txt"
      if [ -f "$FIRST/favorites-Sample.ini" ] && [ ! -f "$FIRST/favorites.ini" ] && [ -f "$ldir/favorites.ini" ]; then echo "$ldir/favorites.ini" > "$FIRST/made.txt"; fi
    fi
    say "It also PUTS BACK your favorites list as it was before the first install"
    say "(the copy saved in $FIRST). The list as it is now is saved first."
  fi
  if [ "$DELDATA" = 1 ]; then say "It also DELETES the backups ($DATA/backups) and this node's extras ($EXDIR)."
  else say "The backups ($DATA/backups) and this node's extras ($EXDIR) are kept."; fi
  ask "Remove ASL3 Favorites Sync from this node?" || { say "Stopped. Nothing was changed."; exit 0; }
  systemctl disable --now favorites-sync.timer >/dev/null 2>&1
  systemctl stop favorites-sync.service >/dev/null 2>&1
  for f in "$TIMER" "$UNIT"; do ours "$f" && rm -f -- "$f" && note "removed $f"; done
  if [ -f "$TIMERD/every.conf" ] && ours "$TIMERD/every.conf"; then rm -f -- "$TIMERD/every.conf"; rmdir "$TIMERD" 2>/dev/null; fi
  systemctl daemon-reload 2>/dev/null
  if [ -e "$APCONF" ] && ours "$APCONF"; then
    a2disconf -q favorites-sync >/dev/null 2>&1
    rm -f -- "$APCONF" && note "removed $APCONF"
    systemctl reload apache2 >/dev/null 2>&1
  fi
  if [ -d "$WEB" ]; then
    for f in favorites.ini descriptions.txt info.json changes.txt acks.txt appusers.txt appchanges.txt appacks.txt info.json.tmp; do rm -f -- "/var/www/html/favorites-sync/$f"; done
    rmdir "$WEB" 2>/dev/null && note "removed $WEB"
  fi
  if [ "$PUTBACK" = 1 ]; then
    mkdir -p "$BK/before-put-back-$STAMP"
    while IFS= read -r f; do
      [ -n "$f" ] && [ -f "$FIRST/$(basename "$f")" ] || continue
      [ -f "$f" ] && cp -p "$f" "$BK/before-put-back-$STAMP/"
      cp -p "$FIRST/$(basename "$f")" "$f" && note "put back $f"
    done < "$FIRST/where.txt"
    if [ -f "$FIRST/made.txt" ]; then
      f=$(head -1 "$FIRST/made.txt")
      if [ -n "$f" ] && [ -f "$f" ]; then cp -p "$f" "$BK/before-put-back-$STAMP/" && rm -f -- "$f" && note "took away $f (the install made it)"; fi
    fi
    note "the list as it was just now is in $BK/before-put-back-$STAMP/"
  fi
  ours "$BIN" && rm -f -- "$BIN" && note "removed $BIN"
  rm -f -- "$CONF" && note "removed $CONF"
  if [ "$DELDATA" = 1 ]; then
    rm -rf -- /var/lib/favorites-sync /etc/favorites-sync && rm -f -- "$LOGF" && note "deleted $DATA, $EXDIR and $LOGF"
  else
    note "kept the backups in $DATA/backups and the extras in $EXDIR"
  fi
  say ""
  say "ASL3 Favorites Sync is removed from this node."
  [ "$PUTBACK" = 1 ] && say "Reload the AllScan or StumpyWare page to see the list."
  exit 0
fi

# ----------------------------------------------------------------------
#  Look at the node (both --check and install; nothing is changed here)
# ----------------------------------------------------------------------
say ""
say "STEP 1: Looking at this node. Nothing is changed in this step."
command -v asterisk >/dev/null 2>&1 || [ -x /usr/sbin/asterisk ] || die "Asterisk was not found. This is for AllStarLink 3 nodes."
note "Asterisk: found"

# this node's number
RPTNODES=$(grep -oE '^\[[0-9]{3,7}\]' "$RPT" 2>/dev/null | tr -d '[]' | sort -u)
if [ -z "$NODE" ]; then
  if [ "$(grep -c . <<<"$RPTNODES")" = 1 ]; then NODE=$RPTNODES
  else die "Type this node's number after the file name, for example:  sudo bash $0 684973"; fi
fi
if [ -n "$RPTNODES" ] && ! grep -qx "$NODE" <<<"$RPTNODES"; then
  warn "node $NODE is not set up on this computer (it has: $(tr '\n' ' ' <<<"$RPTNODES")). Check you typed this node's own number."
  [ "$MODE" = install ] && { YES=0 ask "Go on with node $NODE anyway?" || die "Stopped."; }
fi
note "This node: $NODE"

for t in php curl flock sha256sum systemctl; do
  command -v $t >/dev/null 2>&1 || die "'$t' is missing. AllScan and StumpyWare need it too; install it first (for php:  sudo apt install php-cli)."
done
note "php, curl, systemd: found"
HAVE_APACHE=0
if command -v a2enconf >/dev/null 2>&1 && [ -d /etc/apache2/conf-available ]; then HAVE_APACHE=1; note "Apache web server: found"
else warn "the Apache web server was not found. This node can take the main node's list, but its own changes cannot be shared."; fi
if command -v tailscale >/dev/null 2>&1 && TSIP=$(tailscale ip -4 2>/dev/null | head -1) && [ -n "$TSIP" ]; then
  note "Tailscale: up ($TSIP)"
else
  warn "Tailscale is not up on this node. Your nodes find each other over Tailscale, so it is needed."
  TSIP=""
fi

# the favorites list AllScan / StumpyWare use (the same search the sync program does)
TMPBIN=$(mktemp); emit_bin | sed "s/@VERSION@/$VERSION/" > "$TMPBIN"
TMPCONF=$(mktemp)
trap 'rm -f -- "$TMPBIN" "$TMPCONF"' EXIT
STATUS=$(FS_CONF=$TMPCONF bash "$TMPBIN" --status 2>/dev/null)
LIST=$(sed -n 's/^List file:   //p' <<<"$STATUS")
INUSE=$(sed -n 's/.*(in use now: \(.*\); the first sync makes.*/\1/p' <<<"$STATUS")
case "$LIST" in
  ""|"none found") die "No favorites list was found. Install AllScan or StumpyWare first (they make the list)." ;;
esac
favn() { php -r '$i = @parse_ini_file($argv[1], true); $n = []; foreach ((array)$i as $s) foreach ((array)($s["cmd"] ?? []) as $c) if (preg_match("/[0-9]{4,8}/", str_replace("%node%", "", (string)$c), $m)) $n[$m[0]] = 1; echo count($n);' "$1" 2>/dev/null; }
if [ -n "$INUSE" ]; then
  note "Favorites list: $INUSE ($(favn "$INUSE") favorites). AllScan and StumpyWare show this list."
  note "That file is AllScan's sample file, and AllScan's updates replace it. So the synced list"
  note "will go in $LIST next to it (AllScan reads that one first, and"
  note "StumpyWare will be pointed at it too). The sample file itself is not changed."
elif [ -f "$LIST" ]; then note "Favorites list: $LIST ($(favn "$LIST") favorites). AllScan and StumpyWare show this list."
else note "Favorites list: not there yet. It will be made as $LIST"; fi

# the main node
if [ -z "$MASTER" ] && [ -f "$CONF" ]; then MASTER=$(sed -n 's/^MASTER_NODE=\([0-9]*\)$/\1/p' "$CONF" | head -1); fi
if [ -z "$MASTER" ]; then
  if [ "$YES" = 1 ]; then MASTER=$DEFAULT_MASTER
  else
    say ""
    say "  Which node is your MAIN node?"
    say "  That is the node you use all the time. Its favorites list is the starting list"
    say "  for all your nodes, and it collects the changes made on the others."
    printf '  Type its node number and press Enter, or just press Enter for %s: ' "$DEFAULT_MASTER"
    read -r MASTER </dev/tty 2>/dev/null || MASTER=""
    MASTER=${MASTER//[^0-9]/}
    [ -n "$MASTER" ] || MASTER=$DEFAULT_MASTER
  fi
fi
[[ $MASTER =~ ^[0-9]{3,7}$ ]] || die "That main node number does not look right: $MASTER"
printf 'MASTER_NODE=%s\nTHIS_NODE=%s\n' "$MASTER" "$NODE" > "$TMPCONF"
[ -f "$CONF" ] && grep -E '^(MASTER_HOST|UPDATE_CHECK)=' "$CONF" >> "$TMPCONF"
note "Main node: $MASTER$([ "$MASTER" = "$NODE" ] && echo ' (this node)')"

# how often
if [ -z "$EVERY" ] && [ -f "$TIMERD/every.conf" ] && grep -q '^OnUnitActiveSec=1d' "$TIMERD/every.conf"; then EVERY=daily; fi
if [ -z "$EVERY" ]; then
  if [ "$YES" = 1 ] || [ "$MODE" = check ]; then EVERY=hourly
  else
    say ""
    say "  How often should this node check for changes?"
    say "    1 = every hour       (changes reach your nodes within an hour or two)"
    say "    2 = every 24 hours   (even less use; changes can take a day or two)"
    say "  Either way each check is tiny (about 250 bytes, about a second)."
    printf '  Type 1 or 2 and press Enter, or just press Enter for 1 (every hour): '
    read -r a </dev/tty 2>/dev/null || a=1
    case "$a" in 2) EVERY=daily ;; *) EVERY=hourly ;; esac
  fi
fi
note "Checks: $([ "$EVERY" = daily ] && echo 'every 24 hours' || echo 'every hour') (change later with:  sudo favorites-sync --every hourly  or  --every daily)"

PREVIEW=""
if [ "$MASTER" != "$NODE" ] && [ -n "$TSIP" ]; then
  say ""
  say "  Looking for main node $MASTER on Tailscale (this can take up to a minute)..."
  PREVIEW=$(FS_CONF=$TMPCONF bash "$TMPBIN" --preview 2>&1)
  if grep -q 'Could not reach' <<<"$PREVIEW"; then
    warn "main node $MASTER was NOT found. Install Favorites Sync on node $MASTER first, then here."
    warn "(If you install here anyway, this node keeps its list as it is until node $MASTER is there.)"
  else
    note "Main node $MASTER: found ($(sed -n 's/^Main node [0-9]* found at \([^ ]*\) with \([0-9]*\) favorites\./\1, \2 favorites/p' <<<"$PREVIEW"))"
  fi
fi

# ----------------------------------------------------------------------
#  What will happen, in plain words
# ----------------------------------------------------------------------
say ""
say "STEP 2: What installing does on node $NODE"
if [ "$MASTER" = "$NODE" ]; then
  say "  - This is the MAIN node. Its favorites list is the starting list for all your"
  say "    nodes. It is NOT replaced."
  say "  - When you add, delete or rename a favorite on one of your other nodes, that"
  say "    change is added to this node's list too (a backup is made first)."
else
  say "  - Right away, this node's favorites list is REPLACED by main node $MASTER's list."
  say "    The list as it is now is saved first, in $BK/"
  ONLY=$(sed -n '/^On this node but not on the main node/,$p' <<<"$PREVIEW" | grep '^    ')
  if [ -n "$ONLY" ]; then
    if [ "$KEEPMINE" = 1 ]; then
      say "    These favorites are only on this node. You asked to keep them (--keep-mine), so"
      say "    they stay on this node only, at the end of the list:"
    else
      say "    These favorites are only on this node, so they will go away (they stay in"
      say "    that saved copy):"
    fi
    sed 's/^    /      /' <<<"$ONLY"
  fi
  say "  - After that: add, delete or rename a favorite on ANY of your nodes, and all"
  say "    of them get the change. A deleted favorite stays deleted."
  say "  - If two nodes change the same favorite at the same time, the main node wins."
  say "  - If main node $MASTER is off or out of reach, nothing is changed here."
fi
if [ -d /var/lib/connect-lookup/panel ]; then
  say "  - StumpyWare's App Users callsigns are synced too. The first time, the callsigns of"
  say "    all your nodes are put together (none are removed). After that, add or remove one"
  say "    on ANY node and all of them get the change."
  sed -n 's/^App Users only/    App Users only/p' <<<"$PREVIEW"
fi
say "  - How often: it checks $([ "$EVERY" = daily ] && echo 'once every 24 hours' || echo 'once an hour'), and 2 minutes after the node starts."
say "    Each check takes about a second and reads one tiny file (about 250 bytes)."
say "    Nothing runs between checks. To sync right away:  sudo favorites-sync --now"
say "  - Not touched: rpt.conf, Asterisk, AllScan's and StumpyWare's programs, and"
say "    Apache's own settings."
say ""
say "  Files it adds:"
note "$BIN  (the sync program)"
note "$UNIT and $TIMER  (the check $([ "$EVERY" = daily ] && echo 'every 24 hours' || echo 'every hour'))"
[ "$HAVE_APACHE" = 1 ] && note "$APCONF and $WEB/  (this node's shared list; only your Tailscale nodes can read it)"
note "$CONF  (this node $NODE, main node $MASTER)"
[ "$MASTER" != "$NODE" ] && note "$EXTRAS  (favorites for this node only; starts empty)"
note "$DATA/  (saved copies of the list, newest 30) and $LOGF"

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
ask "Install ASL3 Favorites Sync $VERSION on node $NODE now?" || { say "Stopped. Nothing was changed."; exit 0; }

say ""
say "STEP 3: Installing"
# a safety copy of the list as it is now, before anything else
mkdir -p "$BK/install-$STAMP"
for f in "$LIST" "$INUSE"; do
  [ -n "$f" ] && [ -f "$f" ] && cp -p "$f" "$BK/install-$STAMP/" && printf '%s\n' "$f" >> "$BK/install-$STAMP/where.txt" && note "saved your list as it is now: $BK/install-$STAMP/$(basename "$f")"
done
[ -f "$LIST" ] || printf '%s\n' "$LIST" > "$BK/install-$STAMP/made.txt"   # a list file this install makes (taken away by --put-back)
for f in /var/lib/connect-lookup/panel/favorites-file.txt /var/lib/connect-lookup/panel/favorites-desc.txt /var/lib/connect-lookup/panel/callfavs.txt; do
  [ -f "$f" ] && cp -p "$f" "$BK/install-$STAMP/" && printf '%s\n' "$f" >> "$BK/install-$STAMP/where.txt"
done
CHANGED=1

install -m 755 "$TMPBIN" "$BIN" && note "$BIN"
install -d -m 755 "$DATA" "$DATA/backups" "$EXDIR"
if [ ! -f "$EXTRAS" ]; then
  cat > "$EXTRAS" <<'EOF_EXTRAS'
; ASL3 Favorites Sync - favorites for THIS node only.
; They are put at the end of this node's list on every sync, and are not sent to other nodes.
; Same layout as AllScan's favorites.ini, two lines each, for example:
;
; label[] = "W1AW Test Hub 12345"
; cmd[] = "rpt cmd %node% ilink 3 12345"
EOF_EXTRAS
  chmod 644 "$EXTRAS"
fi
printf '# ASL3 Favorites Sync settings (change the main node with: sudo favorites-sync --set-master NODE)\n' > "$CONF.new"
cat "$TMPCONF" >> "$CONF.new"
grep -q '^MASTER_HOST=' "$CONF.new" || printf '# MASTER_HOST= blank finds the main node by itself; or type its Tailscale name or address\nMASTER_HOST=\n' >> "$CONF.new"
mv -f "$CONF.new" "$CONF" && chmod 644 "$CONF" && note "$CONF"

if [ "$HAVE_APACHE" = 1 ]; then
  install -d -m 755 "$WEB"
  emit_apconf > "$APCONF" && chmod 644 "$APCONF"
  a2enconf -q favorites-sync >/dev/null 2>&1
  if apache2ctl configtest >/dev/null 2>&1; then
    if systemctl reload apache2 >/dev/null 2>&1; then note "$APCONF (web server reloaded)"; else warn "the web server could not be reloaded. Run:  sudo systemctl reload apache2"; fi
  else
    a2disconf -q favorites-sync >/dev/null 2>&1; rm -f -- "$APCONF"
    warn "the web server did not accept the new setting, so it was taken out again. This node's own changes cannot be shared."
  fi
fi

emit_unit > "$UNIT"; emit_timer > "$TIMER"; chmod 644 "$UNIT" "$TIMER"
if [ "$EVERY" = daily ]; then
  install -d -m 755 "$TIMERD"
  # An empty OnUnitActiveSec= wipes ALL of the timer's times (also the 2-minute
  # ones), so they are written again here. Without them the daily check had
  # nothing to start from and never ran (0.2.0 - 0.2.2).
  printf '# favorites-sync-installer-v1\n# how often ASL3 Favorites Sync runs by itself (sudo favorites-sync --every ...)\n# the empty line wipes the timer times, so all of them are listed again\n[Timer]\nOnUnitActiveSec=\nOnBootSec=2min\nOnActiveSec=2min\nOnUnitActiveSec=1d\n' > "$TIMERD/every.conf"
else
  [ -f "$TIMERD/every.conf" ] && ours "$TIMERD/every.conf" && rm -f -- "$TIMERD/every.conf"
fi
systemctl daemon-reload 2>/dev/null
note "$UNIT and $TIMER"

if [ "$MASTER" != "$NODE" ] && [ "$KEEPMINE" = 1 ] && [ -n "$ONLY" ]; then
  "$BIN" --keep-mine | sed 's/^/  - /'
fi

say ""
say "First sync:"
rm -f -- "$DATA/last-desc-sha"   # look at StumpyWare's descriptions again (0.2.4 could miss them)
"$BIN" --now | sed 's/^/  - /'
systemctl enable --now favorites-sync.timer >/dev/null 2>&1 && systemctl restart favorites-sync.timer >/dev/null 2>&1
note "the check $([ "$EVERY" = daily ] && echo 'every 24 hours' || echo 'every hour') is on (and 2 minutes after the node starts)"
if ! systemctl list-timers favorites-sync.timer --no-legend 2>/dev/null | awk '$1 != "-" && $1 != "n/a"' | grep -q .; then
  warn "the next check did not get a time. Run:  sudo systemctl start favorites-sync.service"
fi

say ""
say "Done. ASL3 Favorites Sync $VERSION is installed on node $NODE."
[ "$MASTER" != "$NODE" ] && say "Reload the AllScan or StumpyWare page to see the list."
say "To see how it is doing:   sudo favorites-sync --status"
exit 0
