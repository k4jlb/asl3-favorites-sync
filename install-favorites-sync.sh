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

VERSION="0.2.6"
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
#!/bin/bash
# favorites-sync-installer-v1
# ======================================================================
#  ASL3 Favorites Sync - the part that runs on the node (version 0.2.6)
#
#  Keeps the favorites list the same on all your nodes, both ways.
#  The main node (a setting) starts the list: a new node first takes the
#  main node's list. After that, a favorite added, deleted or renamed on
#  ANY node reaches all of them. Each node shares only what was changed
#  on it; the main node collects those changes and every node copies the
#  main node's list again. The callsigns in StumpyWare's App Users box are
#  synced the same way (StumpyWare 1.9.0 and newer). Runs 2 minutes after
#  start-up, then once an hour (a setting), over Tailscale. A backup is
#  made before every change.
#
#  sudo favorites-sync --now        sync now (the timer also runs it once an hour)
#  sudo favorites-sync --status     settings, list file, last result
#  sudo favorites-sync --preview    show what a sync would change (changes nothing)
#  sudo favorites-sync --set-master NODE   change the main node, then sync
#  sudo favorites-sync --every hourly      how often it checks by itself: hourly or daily
#  sudo favorites-sync --pause / --resume   stop / start syncing
#  sudo favorites-sync --restore [FILE]     list backups / put one back (also pauses)
#
#  When many favorites are gone from this node's list at once, it stops and asks:
#  sudo favorites-sync --undo-deletes       put the missing favorites back
#  sudo favorites-sync --allow-deletes      you deleted them yourself: delete them on all nodes
#
#  ASL3 Favorites Sync - Copyright (C) 2026 K4JLB - GPL-3.0-or-later
# ======================================================================
VERSION="0.2.6"
R=${FS_ROOT:-}                       # tests run the whole thing inside a folder
CONF=${FS_CONF:-$R/etc/favorites-sync.conf}
EXTRAS=$R/etc/favorites-sync/extras.ini
DATA=$R/var/lib/favorites-sync
BK=$DATA/backups
WEB=$R/var/www/html/favorites-sync
LOG=$R/var/log/favorites-sync.log
SWP=$R/var/lib/connect-lookup/panel  # StumpyWare's built-in panel folder
EXSEC=favorites-sync-extras          # the section this tool adds for a node's own extras
KEEPBK=30
VER_URL=${FS_VER_URL:-https://raw.githubusercontent.com/k4jlb/asl3-favorites-sync/main/VERSION}
VER_FILE=$DATA/latest-version       # newest published version, read from GitHub at most once a day
UPDATE_URL="https://github.com/k4jlb/asl3-favorites-sync#update"

MODE=sync
ARG=""
QUIET=0
for a in "$@"; do
  case "$a" in
    --status|--preview|--pause|--resume|--find-master|--keep-mine|--undo-deletes|--allow-deletes) MODE=${a#--} ;;
    --set-master) MODE=set-master ;;
    --every) MODE=every ;;
    --now) MODE=sync ;;
    --restore) MODE=restore ;;
    --timer) QUIET=1 ;;
    --version) echo "$VERSION"; exit 0 ;;
    --help|-h) sed -n '3,28p' "$0" | sed 's/^#  \{0,1\}//'; exit 0 ;;
    --uninstall|--put-back|--delete-data)
      echo "Nothing was done. Removing Favorites Sync is done with the installer, not with this command."
      echo "How to: https://github.com/k4jlb/asl3-favorites-sync#remove-uninstall"; exit 2 ;;
    -*) echo "Not understood: $a   (nothing was done; see: sudo favorites-sync --help)"; exit 2 ;;
    *) ARG=$a ;;
  esac
done
case "$MODE" in
  set-master|every|restore) ;;
  *) [ -z "$ARG" ] || { echo "Not understood: $ARG   (nothing was done; see: sudo favorites-sync --help)"; exit 2; } ;;
esac

MASTER_NODE="" THIS_NODE="" MASTER_HOST="" UPDATE_CHECK=""
# the settings file holds only NAME=value lines; read them without running it
if [ -f "$CONF" ]; then
  while IFS='=' read -r k v; do
    v=${v%$'\r'}; v=${v#\"}; v=${v%\"}
    case "$k" in
      MASTER_NODE) [[ $v =~ ^[0-9]{3,7}$ ]] && MASTER_NODE=$v ;;
      THIS_NODE) [[ $v =~ ^[0-9]{3,7}$ ]] && THIS_NODE=$v ;;
      MASTER_HOST) [[ $v =~ ^[A-Za-z0-9.:_-]*$ ]] && MASTER_HOST=$v ;;
      UPDATE_CHECK) [[ $v =~ ^[A-Za-z]*$ ]] && UPDATE_CHECK=$v ;;
    esac
  done < "$CONF"
fi

say() { [ "$QUIET" = 1 ] || printf '%s\n' "$*"; }
log() {
  mkdir -p "$(dirname "$LOG")" 2>/dev/null
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$LOG" 2>/dev/null
  if [ -f "$LOG" ] && [ "$(wc -l < "$LOG")" -gt 1000 ]; then tail -n 500 "$LOG" > "$LOG.tmp" && mv -f "$LOG.tmp" "$LOG"; fi
  say "$*"
}
# ----------------------------------------------------------------------
#  Newer version on GitHub? Reads one short line (the VERSION file) at most
#  once a day, during a sync. Nothing is downloaded or installed and nothing
#  about this node is sent. Silent when GitHub cannot be reached.
#  UPDATE_CHECK=off in the settings file turns it off.
# ----------------------------------------------------------------------
ver_ok() { [[ $1 =~ ^[0-9]+(\.[0-9]+){1,3}$ ]]; }
ver_gt() { [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n 1)" = "$1" ]; }
check_version() {
  case "${UPDATE_CHECK,,}" in off|no|0) rm -f -- "$VER_FILE" "$VER_FILE.checked"; return 0 ;; esac
  [ -n "$R" ] && [ -z "${FS_VER_URL:-}" ] && return 0     # tests never go online
  mkdir -p "$DATA" 2>/dev/null || return 0
  [ -n "$(find "$VER_FILE.checked" -mmin -1380 2>/dev/null)" ] && return 0   # asked in the last 23 hours
  : > "$VER_FILE.checked" 2>/dev/null
  local v old
  v=$(curl -fsSL --max-redirs 3 --max-time 10 --connect-timeout 5 --max-filesize 1000 -A asl3-favorites-sync "$VER_URL" 2>/dev/null \
      | head -c 64 | head -n 1 | tr -d '\r[:space:]')
  ver_ok "$v" || return 0
  old=$(cat "$VER_FILE" 2>/dev/null)
  printf '%s\n' "$v" > "$VER_FILE.tmp" && mv -f "$VER_FILE.tmp" "$VER_FILE"
  if ver_gt "$v" "$VERSION" && [ "$v" != "$old" ]; then
    ( QUIET=1; log "Newer version available: ASL3 Favorites Sync $v is on GitHub (this node has $VERSION). How to update: $UPDATE_URL" )
  fi
}
# prints the red "newer version" lines when GitHub has a higher number (nothing otherwise)
newer_notice() {
  local v r="" e=""
  v=$(head -c 64 "$VER_FILE" 2>/dev/null | head -n 1 | tr -d '\r[:space:]')
  ver_ok "$v" && ver_gt "$v" "$VERSION" || return 0
  if [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-dumb}" != dumb ]; then r=$'\e[1;31m'; e=$'\e[0m'; fi
  printf '%sNEWER VERSION: ASL3 Favorites Sync %s is on GitHub (this node has %s).%s\n' "$r" "$v" "$VERSION" "$e"
  printf '  How to update (run the install line again): %s\n' "$UPDATE_URL"
}

result() { mkdir -p "$DATA"; printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" > "$DATA/last-result"; log "$*"; }

# ----------------------------------------------------------------------
#  Which favorites file this node uses (the same file AllScan and
#  StumpyWare show). Prints the path; "NEW:path" when it must be made;
#  "MOVE:path" when the list in use is AllScan's sample file (see resolve_list).
# ----------------------------------------------------------------------
app_dir() {   # AllScan's web folder (StumpyWare looks for it the same way)
  local d
  for d in "$R"/var/www/html/*/; do
    d=${d%/}
    [ -f "$d/api/index.php" ] && [ -f "$d/include/viewUtils.php" ] || continue
    case "$(basename "$d")" in *bak*|*.old|*-old|*_old|*.orig|*backup*|*~) continue ;; esac
    printf '%s' "$d"; return 0
  done
  return 1
}
# AllScan's sample list as it ships (StumpyWare's test): it is not anyone's list
untouched_sample() {
  local f=$1
  grep -q '=== SELECT ===' "$f" 2>/dev/null || return 1
  [ "$(grep -c '^[[:space:]]*label\[\]' "$f" 2>/dev/null)" -ge 20 ] || return 1
  [ "$(grep -c '^\[' "$f")" = 1 ] && grep -q '^\[general\]' "$f" || return 1
  ls "$(dirname "$f")"/favorites*before-edit* >/dev/null 2>&1 && return 1
  return 0
}
find_list() {
  local p ad ed f
  # 1. StumpyWare names the shared list in favorites-file.txt (when AllScan is also installed)
  if [ -f "$SWP/favorites-file.txt" ]; then
    p=$(head -c 600 "$SWP/favorites-file.txt" | tr -d '\r\n')
    if [[ $p =~ ^/[A-Za-z0-9._/-]+\.ini$ ]] && [[ $p != *..* ]] && [ -f "$R$p" ]; then
      if [ "$(basename "$p")" = favorites-Sample.ini ]; then printf 'MOVE:%s' "$R$p"; else printf '%s' "$R$p"; fi
      return 0
    fi
  fi
  # 2. AllScan: favorites.ini in its folder, then the supermon one, then /etc/allscan (AllScan's own order)
  if ad=$(app_dir); then
    ed=$R/etc/$(basename "$ad")
    for f in "$ad/favorites.ini" "$(dirname "$ad")/supermon/favorites.ini" "$ed/favorites.ini"; do
      [ -f "$f" ] && { printf '%s' "$f"; return 0; }
    done
    for f in "$ad"/favorites*.ini "$ed"/favorites*.ini; do
      [ -f "$f" ] || continue
      [ "$(basename "$f")" = favorites-Sample.ini ] && continue
      printf '%s' "$f"; return 0
    done
    # only AllScan's sample file: if the owner has edited it, it is their list
    if [ -f "$ad/favorites-Sample.ini" ] && ! untouched_sample "$ad/favorites-Sample.ini"; then printf 'MOVE:%s' "$ad/favorites-Sample.ini"; return 0; fi
    printf 'NEW:%s' "$ad/favorites.ini"; return 0   # AllScan reads favorites.ini first
  fi
  # 3. StumpyWare's built-in panel on its own
  if [ -d "$SWP" ]; then
    [ -f "$SWP/favorites.ini" ] && { printf '%s' "$SWP/favorites.ini"; return 0; }
    printf 'NEW:%s' "$SWP/favorites.ini"; return 0
  fi
  # 4. Supermon on its own
  [ -f "$R/var/www/html/supermon/favorites.ini" ] && { printf '%s' "$R/var/www/html/supermon/favorites.ini"; return 0; }
  return 1
}

# Sets LIST (the file to write), CUR (the list in use now; empty if none) and FROMSAMPLE.
# AllScan's favorites-Sample.ini is never written: AllScan's updates replace it. When it is the
# list in use, the synced list goes into favorites.ini in the same folder (AllScan reads that
# first), and StumpyWare's pointer is moved to it (the same choice StumpyWare's installer makes).
resolve_list() {
  local r
  r=$(find_list) || return 1
  LIST=$r CUR=$r FROMSAMPLE=""
  case "$r" in
    NEW:*) LIST=${r#NEW:} CUR="" ;;
    MOVE:*) FROMSAMPLE=${r#MOVE:}; LIST=$(dirname "$FROMSAMPLE")/favorites.ini
            if [ -f "$LIST" ]; then CUR=$LIST; else CUR=$FROMSAMPLE; fi ;;
  esac
  return 0
}
point_stumpyware() {   # after favorites.ini was made next to the sample file
  local p
  [ -n "$FROMSAMPLE" ] && [ -f "$SWP/favorites-file.txt" ] || return 0
  p=$(head -c 600 "$SWP/favorites-file.txt" | tr -d '\r\n')
  [ "$R$p" = "$FROMSAMPLE" ] || return 0
  backup "$SWP/favorites-file.txt" stumpyware-pointer
  printf '%s\n' "${LIST#$R}" > "$SWP/favorites-file.txt.tmp" && chmod --reference="$SWP/favorites-file.txt" "$SWP/favorites-file.txt.tmp" 2>/dev/null
  chown --reference="$SWP/favorites-file.txt" "$SWP/favorites-file.txt.tmp" 2>/dev/null
  mv -f "$SWP/favorites-file.txt.tmp" "$SWP/favorites-file.txt"
  printf ' StumpyWare now uses %s too.' "${LIST#$R}"
}

# ----------------------------------------------------------------------
#  Reading favorites files (label[] / cmd[] pairs)
# ----------------------------------------------------------------------
# The key of a favorite: the node number, or cmd:<text> for other commands. A command other than
# "ilink 3" (connect) has its number too (27339/2 = monitor 27339), so connect and monitor for the
# same node are two favorites. The same command in the list again gets ~2, ~3 ...
AWK_KEY='
    function key(c,   s, k, m) {
      s = c; sub(/^[^=]*=[ \t]*/, "", s); gsub(/"/, "", s); gsub(/%node%/, "", s)
      gsub(/rpt[ \t]+(cmd|fun)[ \t]+[0-9]+/, "rpt cmd", s)
      if (s ~ /^[ \t]*$/) return ""
      if (match(s, /[0-9][0-9][0-9][0-9][0-9]?[0-9]?[0-9]?[0-9]?/)) {
        k = substr(s, RSTART, RLENGTH)
        if (match(s, /ilink[ \t]+[0-9]+[ \t]/)) { m = substr(s, RSTART, RLENGTH); gsub(/[^0-9]/, "", m); if (m != "3") k = k "/" m }
        return k
      }
      gsub(/[ \t]+/, " ", s); return "cmd:" s
    }
    # the key of a change line: worked out from its command (older versions made it another way)
    function chkey(k, c,   n) { n = match(k, /~[0-9]+$/) ? substr(k, RSTART) : ""; c = key(c); return c == "" ? "" : c n }
'
# one line per favorite: key <TAB> label line <TAB> cmd line
pairs() {
  tr -d '\r' < "$1" | awk -v skip="${2:-<none>}" "$AWK_KEY"'
    BEGIN { sec = ""; order[++no] = "" ; seen[""] = 1 }
    /^[ \t]*\[/ { sec = $0; sub(/^[ \t]*\[/, "", sec); sub(/\][ \t]*$/, "", sec)
                  if (!(sec in seen)) { seen[sec] = 1; order[++no] = sec }; next }
    /^[ \t]*label[ \t]*\[\][ \t]*=/ { L[sec, ++nl[sec]] = $0; next }
    /^[ \t]*cmd[ \t]*\[\][ \t]*=/   { C[sec, ++nc[sec]] = $0; next }
    END {
      for (i = 1; i <= no; i++) {
        s = order[i]; if (s == skip) continue
        for (j = 1; j <= nc[s]; j++) {
          c = C[s, j]; l = ((s, j) in L) ? L[s, j] : "label[] = \"\""
          k = key(c); if (k == "") continue
          if (++cnt[k] > 1) k = k "~" cnt[k]
          print k "\t" l "\t" c
        }
      }
    }'
}
keys() { pairs "$@" | cut -f1 | sort -u; }
count_favs() { pairs "$1" | cut -f1 | sed -E 's#^([0-9]+)[/~].*#\1#' | sort -u | grep -c . ; }
# a snapshot (pairs) with its keys worked out again, without the keys in $2 (a file)
rekey() { awk -F'\t' 'NF >= 3 { print $2; print $3 }' "$1" | pairs /dev/stdin | awk -F'\t' 'FILENAME == ARGV[1] { x[$1] = 1; next } !($1 in x)' <(echo "__none__"; cat "$2") -; }
# the file without the extras section this tool adds
strip_extras() {
  tr -d '\r' < "$1" | awk -v s="[$EXSEC]" '
    /^[ \t]*\[/ { t = $0; gsub(/[ \t]/, "", t); skip = (t == s) }
    !skip' | sed -e :a -e '/^\n*$/{$d;N;ba' -e '}'
}
valid_ini() { php -r 'exit(@parse_ini_file($argv[1], true) === false ? 1 : 0);' "$1" 2>/dev/null; }

# ----------------------------------------------------------------------
#  Sharing this node's list (every node does this, so any node can be
#  made the main node later). Only Tailscale and the node itself can
#  read it (see /etc/apache2/conf-available/favorites-sync.conf).
# ----------------------------------------------------------------------
pub() { cmp -s "$1" "$WEB/$2" || { install -m 644 "$1" "$WEB/$2"; changed=1; }; }   # (changed belongs to the caller)
unpub() { [ -e "$WEB/$1" ] && { rm -f -- "${WEB:?}/${1:?}"; changed=1; }; return 0; }
web_sha() { [ -f "$WEB/$1" ] && sha_of "$WEB/$1"; }
write_info() {   # the small file the other nodes read first
  [ -f "$WEB/favorites.ini" ] || return 0
  printf '{"tool":"favorites-sync","version":"%s","node":"%s","main":"%s","count":%s,"sha256":"%s","desc_sha256":"%s","changes_sha":"%s","acks_sha":"%s","appusers_sha":"%s","appchanges_sha":"%s","appacks_sha":"%s","updated":"%s"}\n' \
    "$VERSION" "$THIS_NODE" "$MASTER_NODE" "$(count_favs "$WEB/favorites.ini")" "$(sha_of "$WEB/favorites.ini")" \
    "$(web_sha descriptions.txt)" "$(web_sha changes.txt)" "$(web_sha acks.txt)" \
    "$(web_sha appusers.txt)" "$(web_sha appchanges.txt)" "$(web_sha appacks.txt)" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$WEB/info.json.tmp" \
    && chmod 644 "$WEB/info.json.tmp" && mv -f "$WEB/info.json.tmp" "$WEB/info.json"
}
publish() {   # $1 the list in use
  local list=$1 tmp changed=0
  [ -d "$WEB" ] || return 0
  tmp=$(mktemp) || return 0
  strip_extras "$list" > "$tmp"; printf '\n' >> "$tmp"; pub "$tmp" favorites.ini
  if [ -f "$SWP/favorites-desc.txt" ]; then pub "$SWP/favorites-desc.txt" descriptions.txt; else unpub descriptions.txt; fi
  if is_main; then
    tail -n 500 "$APPLIED" 2>/dev/null > "$tmp"; pub "$tmp" acks.txt; unpub changes.txt
  else
    cat "$OUTBOX" 2>/dev/null > "$tmp"; pub "$tmp" changes.txt; unpub acks.txt
  fi
  rmtmp "$tmp"
  if [ "$changed" = 1 ] || ! grep -q "\"version\":\"$VERSION\",\"node\":\"$THIS_NODE\",\"main\":\"$MASTER_NODE\"" "$WEB/info.json" 2>/dev/null; then write_info; fi
}

# ----------------------------------------------------------------------
#  Finding the main node on Tailscale
# ----------------------------------------------------------------------
# Plain http on the Tailscale address. A node whose Apache sends every http page to https (like a
# VPS set up that way) is followed there; its certificate is made for its name, not for the
# 100.x address, so it is not checked (-k). That is safe here: Tailscale already encrypts and
# checks both ends, and the list itself is checked against the sha256 in info.json.
fetch() { curl -fsSL -k --max-redirs 3 --proto-redir =http,https --max-time "${2:-8}" "http://$1" 2>/dev/null; }
info_node() { grep -o '"node":"[0-9]*"' | head -1 | tr -dc '0-9'; }
peers() {
  if [ -n "${FS_TEST_PEERS:-}" ]; then printf '%s\n' $FS_TEST_PEERS; return; fi
  command -v tailscale >/dev/null 2>&1 || return 0
  local me
  me=$(tailscale ip -4 2>/dev/null | head -1)
  # only Linux machines of the same Tailscale account as this node (not shared-in nodes of other people)
  tailscale status 2>/dev/null | awk -v me="$me" '
    $1 == me { owner = $3; next }
    $1 ~ /^100\./ && $0 !~ /offline/ && $4 == "linux" { ip[++n] = $1; who[n] = $3 }
    END { for (i = 1; i <= n; i++) if (owner == "" || who[i] == owner) print ip[i] }' | head -60
}
find_master() {   # prints host[:port] of the main node
  local h c
  for h in $MASTER_HOST $(cat "$DATA/master-host" 2>/dev/null); do
    [ "$(fetch "$h/favorites-sync/info.json" | info_node)" = "$MASTER_NODE" ] && { printf '%s' "$h"; return 0; }
  done
  [ -n "$MASTER_HOST" ] && return 1   # a typed address is the only one tried
  for h in $(peers); do
    c=$(fetch "$h/favorites-sync/info.json" 4 | info_node)
    if [ "$c" = "$MASTER_NODE" ]; then
      mkdir -p "$DATA"; printf '%s\n' "$h" > "$DATA/master-host"
      printf '%s' "$h"; return 0
    fi
  done
  return 1
}
wait_for_tailscale() {   # at start-up Tailscale can take a minute to come up
  [ -n "${FS_TEST_PEERS:-}" ] && return 0
  command -v tailscale >/dev/null 2>&1 || return 1
  local i
  for i in $(seq 1 12); do
    tailscale ip -4 >/dev/null 2>&1 && return 0
    sleep 5
  done
  return 1
}

# ----------------------------------------------------------------------
#  Two-way sync (0.2.0)
#  The main node starts the list. After that, each node notes what you
#  changed by hand (added, deleted or renamed a favorite) and shares only
#  those changes. The main node collects them from the other nodes, puts
#  them in its list, and every node copies the main node's list again.
#  A change line: id <TAB> time <TAB> node <TAB> add|del|ren <TAB> key <TAB> label line <TAB> cmd line
# ----------------------------------------------------------------------
OUTBOX=$DATA/outbox.txt            # this node's changes the main node has not taken in yet
SNAP=$DATA/snapshot.txt            # the shared list as this node last wrote it (pairs)
APPLIED=$DATA/applied-ids          # main node: changes from other nodes already taken in
MTIMES=$DATA/main-change-times     # main node: key <TAB> time of the main node's own last change

is_main() { [ "$THIS_NODE" = "$MASTER_NODE" ]; }
json_val() { grep -o "\"$1\":\"[^\"]*\"" | head -1 | cut -d'"' -f4; }
sha_of() { sha256sum < "$1" | cut -d' ' -f1; }
extras_sig() { if [ -f "$EXTRAS" ]; then sha_of "$EXTRAS"; else echo none; fi; }
rmtmp() { local f; for f in "$@"; do [ -n "$f" ] && rm -rf -- "${f:?}"; done; return 0; }
extras_keys() { is_main && return 0; [ -f "$EXTRAS" ] && pairs "$EXTRAS" | cut -f1; return 0; }
# the favorites of a list that are shared (not this node's extras), each key once
shared_pairs() {
  pairs "$1" | awk -F'\t' 'FILENAME == ARGV[1] { x[$0] = 1; next } !($1 in x) && !seen[$1]++' <(echo "__none__"; extras_keys) -
}
# what changed between the last snapshot ($1) and the list now ($2), both pairs files
detect_changes() {
  awk -F'\t' -v now="$(date +%s)" -v node="$THIS_NODE" -v r="$RANDOM" '
    function v(s) { sub(/^[^=]*=[ \t]*/, "", s); gsub(/"/, "", s); gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
    function out(op, k, l, c) { printf "%s-%s-%s-%d\t%s\t%s\t%s\t%s\t%s\t%s\n", node, now, r, ++q, now, node, op, k, l, c }
    FILENAME == ARGV[1] { if ($1 != "") { sl[$1] = $2; sc[$1] = $3; o[++n] = $1 }; next }
    $1 == "" || ($1 in seen) { next }
    { seen[$1] = 1
      if (!($1 in sl)) out("add", $1, $2, $3)
      else if (v(sl[$1]) != v($2) || v(sc[$1]) != v($3)) out("ren", $1, $2, $3) }
    END { for (i = 1; i <= n; i++) if (!(o[i] in seen)) out("del", o[i], sl[o[i]], sc[o[i]]) }' "$1" "$2"
}
# a list with every label[] line right above its cmd[] line (how AllScan and StumpyWare write it);
# a list written another way is rewritten in that layout (under [general]) so changes can be put in
normalize() {
  if tr -d '\r' < "$1" | awk '/^[ \t]*cmd[ \t]*\[\]/ { if (prev !~ /^[ \t]*label[ \t]*\[\]/) bad = 1 } { prev = $0 } END { exit bad }'; then
    tr -d '\r' < "$1"
  else
    printf '[general]\n'; pairs "$1" | awk -F'\t' '{ print $2; print $3 }'
  fi
}
# put change lines ($2) into a list ($1), write the result to $3. For each favorite the last change counts.
apply_changes() {
  normalize "$1" | awk -v chf="$2" "$AWK_KEY"'
    BEGIN { while ((getline ln < chf) > 0) { split(ln, a, "\t"); k = chkey(a[5], a[7]); if (k == "") continue
              if (!(k in act)) ord[++no] = k; act[k] = a[4]; L[k] = a[6]; C[k] = a[7] } }
    /^[ \t]*label[ \t]*\[\][ \t]*=/ { if (hl != "") print hl; hl = $0; next }
    /^[ \t]*cmd[ \t]*\[\][ \t]*=/ {
      k = key($0); if (k != "" && ++cnt[k] > 1) k = k "~" cnt[k]
      if (k != "" && (k in act)) { done[k] = 1; hl = ""; if (act[k] != "del") { print L[k]; print C[k] }; next }
      if (hl != "") print hl; hl = ""; print; next }
    { if (hl != "") { print hl; hl = "" }; print }
    END { if (hl != "") print hl
          for (i = 1; i <= no; i++) { k = ord[i]; if (!(k in done) && act[k] != "del") { print L[k]; print C[k] } } }' > "$3"
}
# this node's extras at the end of a list, in their own section
add_extras() {   # $1 list (changed in place)
  local ek l c mk any=0
  [ -f "$EXTRAS" ] && ! is_main || return 0
  mk=$(keys "$1")
  while IFS=$'\t' read -r ek l c; do
    grep -qxF "$ek" <<<"$mk" && continue
    [ $any = 0 ] && { printf '\n[%s]\n' "$EXSEC" >> "$1"; any=1; }
    printf '%s\n%s\n' "$l" "$(sed -E "s/(rpt[[:space:]]+(cmd|fun)[[:space:]]+)$THIS_NODE([^0-9]|$)/\1%node%\3/g" <<<"$c")" >> "$1"
  done < <(pairs "$EXTRAS")
}
# an extra deleted by hand from the list since the last sync: take it out of extras.ini too
forget_deleted_extras() {   # $1 list now
  local gone
  [ -n "$1" ] && [ -f "$1" ] && [ -f "$EXTRAS" ] && [ -f "$DATA/last-written-keys" ] && ! is_main || return 0
  gone=$(pairs "$EXTRAS" | cut -f1 | grep -xFf "$DATA/last-written-keys" | grep -vxFf <(echo "__none__"; keys "$1"))
  [ -n "$gone" ] || return 0
  { grep '^[[:space:]]*;' "$EXTRAS"
    pairs "$EXTRAS" | awk -F'\t' 'FILENAME == ARGV[1] { g[$1] = 1; next } !($1 in g) { printf "\n%s\n%s\n", $2, $3 }' <(printf '%s\n' "$gone") -
  } > "$EXTRAS.tmp" && mv -f "$EXTRAS.tmp" "$EXTRAS"
}
# StumpyWare descriptions: the main node's lines win; this node's lines for other nodes are kept
merge_desc() {
  local m=$1 cur=$2 out=$3
  { cat "$m"; [ -f "$cur" ] && awk -F'|' 'FILENAME == ARGV[1] { k[$1] = 1; next } !($1 in k)' <(echo "__none__|"; cat "$m") "$cur"; } | tr -d '\r' | grep -v '^$' > "$out"
}
backup() {   # $1 file, $2 name
  [ -f "$1" ] || return 0
  mkdir -p "$BK"
  cp "$1" "$BK/$2-$(date +%Y%m%d-%H%M%S-%N | cut -c1-19).bak"
  ls -1 "$BK/$2-"*.bak 2>/dev/null | sort -r | tail -n +$((KEEPBK + 1)) | xargs -r rm -f --
}
put_in_place() {   # $1 new content, $2 target; same owner and mode as before, swapped in one step
  local src=$1 dst=$2 t
  t="$dst.favorites-sync.tmp"
  cat "$src" > "$t" || return 1
  if [ -e "$dst" ]; then chown --reference="$dst" "$t" 2>/dev/null; chmod --reference="$dst" "$t" 2>/dev/null
  else chown --reference="$(dirname "$dst")" "$t" 2>/dev/null; chmod 664 "$t"; fi
  mv -f "$t" "$dst"
}
# write the new list ($1) over the list in use, with a backup first. Returns 1 when nothing needed writing.
write_list() {
  local new=$1
  if [ "$CUR" = "$LIST" ] && cmp -s "$new" "$LIST"; then return 1; fi
  [ -n "$CUR" ] && backup "$CUR" favorites
  if [ ! -e "$LIST" ] && [ -n "$CUR" ]; then   # made next to the old list: same owner and mode as it
    cp -p "$CUR" "$LIST.favorites-sync.tmp" && put_in_place "$new" "$LIST.favorites-sync.tmp" && mv -f "$LIST.favorites-sync.tmp" "$LIST"
  else
    put_in_place "$new" "$LIST"
  fi || { WRITE_FAILED=1; return 1; }
  WROTE_NOTE=$(point_stumpyware)
  CUR=$LIST
  return 0
}
remember_written() {   # $1 the list as written, $2 (main node) the same list without its own extras
  shared_pairs "${2:-$1}" > "$SNAP"
  cp "$1" "$DATA/last-good.ini.tmp" && mv -f "$DATA/last-good.ini.tmp" "$DATA/last-good.ini"   # for --undo-deletes
  keys "$1" > "$DATA/last-written-keys"
  sha_of "$1" > "$DATA/last-written-sha"
  extras_sig > "$DATA/last-extras-sha"
}

# ----------------------------------------------------------------------
#  What was changed by hand on this node since the last look. Each change is noted once, with
#  the time it was first seen. Works on a copy of the list ($dir/cur.ini; its sha is SEEN), so
#  a change made while a sync is busy can be noticed before the list is written.
#  Returns 1 (and changes nothing) when so many favorites are gone that the file looks damaged.
# ----------------------------------------------------------------------
NCHG=0          # changes found in this run
SEEN=""
LOOKONLY=0      # 1 = --preview: note nothing
collect_changes() {
  local dels total
  cp "$CUR" "$dir/cur.ini" || { HELD="The list $CUR could not be read. Nothing was changed or sent."; return 1; }
  SEEN=$(sha_of "$dir/cur.ini")
  if is_main; then split_extras; else cp "$dir/cur.ini" "$dir/shared.ini"; extras_keys > "$dir/exkeys"; fi
  shared_pairs "$dir/shared.ini" > "$dir/cur.pairs"
  : > "$dir/changes"
  [ -f "$SNAP" ] || return 0
  rekey "$SNAP" "$dir/exkeys" > "$dir/snap.pairs"
  detect_changes "$dir/snap.pairs" "$dir/cur.pairs" > "$dir/changes"
  dels=$(awk -F'\t' '$4 == "del"' "$dir/changes" | grep -c .); total=$(grep -c . "$dir/snap.pairs")
  if [ "$dels" -ge 3 ] && [ $((dels * 4)) -ge "$total" ] && [ ! -f "$DATA/allow-deletes" ]; then
    HELD="STOPPED: $dels of $total favorites are gone from this node's list. Is the file damaged? Nothing was changed or sent."
    [ "$LOOKONLY" = 1 ] || printf '%s\n' "$HELD" > "$DATA/held"
    return 1
  fi
  NCHG=$((NCHG + $(grep -c . "$dir/changes")))
  [ "$LOOKONLY" = 1 ] && return 0
  rm -f -- "$DATA/held" "$DATA/allow-deletes"
  if [ -s "$dir/changes" ]; then
    if is_main; then   # only the times are kept: the main node wins a clash
      { cat "$MTIMES" 2>/dev/null; awk -F'\t' '{ print $5 "\t" $2 }' "$dir/changes"; } | awk -F'\t' '{ t[$1] = $2 } END { for (k in t) print k "\t" t[k] }' > "$MTIMES.tmp" && mv -f "$MTIMES.tmp" "$MTIMES"
    else
      # one line per favorite: a later change to the same favorite takes the place of the one still waiting
      cat "$OUTBOX" "$dir/changes" 2>/dev/null | awk -F'\t' "$AWK_KEY"'
        BEGIN { OFS = "\t" }
        NF >= 7 { k = chkey($5, $7); if (k == "") next; $5 = k; line[++n] = $0; kk[n] = k; last[k] = n }
        END { for (i = 1; i <= n; i++) if (last[kk[i]] == i) print line[i] }' > "$OUTBOX.tmp" && mv -f "$OUTBOX.tmp" "$OUTBOX" || return 0
    fi
  fi
  cp "$dir/cur.pairs" "$SNAP.tmp" && mv -f "$SNAP.tmp" "$SNAP"
  is_main || forget_deleted_extras "$dir/cur.ini"
  return 0
}
held_result() {
  result "$HELD"
  [ -f "$DATA/held" ] || return 0
  say "  To put the missing favorites back:             sudo favorites-sync --undo-deletes"
  say "  If you deleted them yourself (all nodes):      sudo favorites-sync --allow-deletes"
}
# A main node that was an ordinary node before can still have its own extras section at the end of
# its list. Real extras stay there. Anything else in it (AllScan adds new favorites at the end of
# the file) is a shared favorite and is moved up, so it reaches the other nodes.
MOVED=0
split_extras() {   # $dir/cur.ini -> $dir/shared.ini, $dir/sect.ini (the real extras), $dir/exkeys
  local k l c have own
  MOVED=0; : > "$dir/sect.ini"; : > "$dir/exkeys"
  if ! grep -q "^[[:space:]]*\[$EXSEC\]" "$dir/cur.ini"; then cp "$dir/cur.ini" "$dir/shared.ini"; return 0; fi
  strip_extras "$dir/cur.ini" > "$dir/shared.ini"
  tr -d '\r' < "$dir/cur.ini" | awk -v s="[$EXSEC]" '/^[ \t]*\[/ { t = $0; gsub(/[ \t]/, "", t); on = (t == s) } on' > "$dir/sect.all"
  have=$(keys "$dir/shared.ini"); own=$([ -f "$EXTRAS" ] && keys "$EXTRAS")
  while IFS=$'\t' read -r k l c; do
    if grep -qxF -- "$k" <<<"$have"; then MOVED=$((MOVED + 1))   # already in the shared part
    elif grep -qxF -- "$k" <<<"$own"; then
      [ -s "$dir/sect.ini" ] || printf '\n[%s]\n' "$EXSEC" > "$dir/sect.ini"
      printf '%s\n%s\n' "$l" "$c" >> "$dir/sect.ini"; printf '%s\n' "$k" >> "$dir/exkeys"
    else printf '%s\n%s\n' "$l" "$c" >> "$dir/shared.ini"; MOVED=$((MOVED + 1)); fi
  done < <(pairs "$dir/sect.all")
}

# ---------------- the main node ----------------
do_main() {   # $1 = 1 for preview only
  local preview=${1:-0} dir h info node csha n=0 skipped=0 own=0 msg f try
  LOOKONLY=$preview
  [ -n "$CUR" ] || { result "This is the main node ($THIS_NODE), but it has no favorites list yet."; return 0; }
  dir=$(mktemp -d)
  : > "$dir/inbox"
  # 1. the main node's own changes
  if ! collect_changes; then
    rmtmp "$dir"; if [ "$preview" = 1 ]; then say "$HELD"; else held_result; fi; return 1
  fi
  # 2. changes made on the other nodes (each node's small info.json first; its changes.txt only when that changed)
  if [ "$preview" = 0 ] && wait_for_tailscale; then
    : > "$DATA/peers-seen"
    for h in $(peers); do
      info=$(fetch "$h/favorites-sync/info.json" 4) || continue
      node=$(info_node <<<"$info")
      [ -n "$node" ] && [ "$node" != "$THIS_NODE" ] && [ "$(json_val main <<<"$info")" = "$THIS_NODE" ] || continue
      printf '%s %s\n' "$node" "$h" >> "$DATA/peers-seen"
      csha=$(json_val changes_sha <<<"$info")
      [ -n "$csha" ] && [ "$csha" != "$(cat "$DATA/peer-$node.sha" 2>/dev/null)" ] || continue
      fetch "$h/favorites-sync/changes.txt" 10 > "$dir/c" && [ "$(sha_of "$dir/c")" = "$csha" ] || continue
      # that node's own number in a command (rpt cmd 684973 ...) becomes %node%, so it works on every node
      awk -F'\t' "$AWK_KEY"'
        FILENAME == ARGV[1] { a[$1] = 1; next }
        NF >= 7 && !($1 in a) {
          re = "rpt[ \t]+(cmd|fun)[ \t]+" $3 "([^0-9]|$)"
          while ($3 ~ /^[0-9]+$/ && match($7, re)) {
            m = substr($7, RSTART, RLENGTH); sub($3, "%node%", m)
            $7 = substr($7, 1, RSTART - 1) m substr($7, RSTART + RLENGTH)
          }
          $5 = chkey($5, $7); if ($5 != "") print }' OFS='\t' <(echo "__none__"; cat "$APPLIED" 2>/dev/null) OFS='\t' "$dir/c" >> "$dir/inbox"
      printf '%s\n' "$csha" > "$dir/peer-$node.sha"
    done
  fi
  # 3. put them in. When the list was changed by hand in the meantime, look again first.
  for try in 1 2 3; do
    if [ "$(sha_of "$CUR")" != "$SEEN" ] && ! collect_changes; then rmtmp "$dir"; held_result; return 1; fi
    : > "$dir/keep"
    # oldest first; a change to a favorite the main node changed later is not taken (the main node wins)
    [ -s "$dir/inbox" ] && sort -s -t$'\t' -k2,2n "$dir/inbox" | awk -F'\t' 'FILENAME == ARGV[1] { t[$1] = $2; next } !(($5 in t) && t[$5] + 0 >= $2 + 0)' <(printf '__none__\t0\n'; cat "$MTIMES" 2>/dev/null) - > "$dir/keep"
    n=$(grep -c . "$dir/keep"); skipped=$(( $(grep -c . "$dir/inbox") - n ))
    if [ "$n" -gt 0 ]; then apply_changes "$dir/shared.ini" "$dir/keep" "$dir/new.ini"; else cp "$dir/shared.ini" "$dir/new.ini"; fi
    [ "$(sha_of "$CUR")" = "$SEEN" ] && break
  done
  own=$NCHG
  if [ "$preview" = 0 ] && { [ "$n" -gt 0 ] || [ "$MOVED" -gt 0 ]; }; then
    cat "$dir/new.ini" "$dir/sect.ini" > "$dir/full.ini"
    if ! valid_ini "$dir/full.ini"; then rmtmp "$dir"; result "Changes from other nodes could not be put in safely. The list was left as it is."; return 1; fi
    WRITE_FAILED=0; WROTE_NOTE=""
    write_list "$dir/full.ini"
    if [ "$WRITE_FAILED" = 1 ]; then rmtmp "$dir"; result "Could not write $LIST. The list was left as it is."; return 1; fi
  else cp "$dir/cur.ini" "$dir/full.ini"; fi
  if [ -s "$dir/inbox" ]; then
    cut -f1 "$dir/inbox" >> "$APPLIED"
    tail -n 2000 "$APPLIED" > "$APPLIED.tmp" && mv -f "$APPLIED.tmp" "$APPLIED"
  fi
  for f in "$dir"/peer-*.sha; do [ -e "$f" ] && mv -f "$f" "$DATA/"; done
  msg="This is the main node ($THIS_NODE). It shares its list ($(count_favs "$dir/new.ini") favorites)."
  [ "$own" -gt 0 ] && msg="$msg $own change(s) made here since the last sync."
  [ "$n" -gt 0 ] && msg="$msg Took in $n change(s) made on other nodes (old list backed up in $BK)."
  [ "$skipped" -gt 0 ] && msg="$msg $skipped change(s) from other nodes were not taken: the same favorite was changed here, and the main node wins."
  if [ "$preview" = 1 ]; then rmtmp "$dir"; say "$msg"; return 0; fi
  remember_written "$dir/full.ini" "$dir/new.ini"
  publish "$dir/new.ini"
  rmtmp "$dir"
  result "$msg"
}

# ---------------- the other nodes ----------------
MHOST=""        # where the main node was found in this run
MTRIED=""       # 1 = looked for it already
do_follower() {   # $1 = 1 for preview only
  local preview=${1:-0} h dir info msha dsha asha mlist base shared new mdesc ndesc changes=0 msg pend only try descok=1
  LOOKONLY=$preview
  dir=$(mktemp -d)
  # 1. what was changed here by hand since the last sync becomes a change to send to the main node
  if [ -n "$CUR" ] && ! collect_changes; then
    rmtmp "$dir"; if [ "$preview" = 1 ]; then say "$HELD"; else held_result; fi; return 1
  fi
  if [ "$preview" = 0 ]; then
    # a change the main node never took in is dropped after 30 days
    [ -f "$OUTBOX" ] && awk -F'\t' -v old=$(( $(date +%s) - 30 * 86400 )) '$2 + 0 >= old' "$OUTBOX" > "$OUTBOX.tmp" && mv -f "$OUTBOX.tmp" "$OUTBOX"
  fi
  pend=$(grep -c . "$OUTBOX" 2>/dev/null); pend=${pend:-0}
  # 2. the main node
  MTRIED=1
  wait_for_tailscale || { rmtmp "$dir"; result "Tailscale is not up. Kept the current list."; return 0; }
  h=$(find_master) || {
    rmtmp "$dir"; [ "$preview" = 0 ] && [ -n "$CUR" ] && publish "$CUR"
    result "Could not reach main node $MASTER_NODE on Tailscale. Kept the current list.$([ "$pend" -gt 0 ] && echo " $pend change(s) made here will be sent when it is back.")"; return 0; }
  MHOST=$h
  info=$(fetch "$h/favorites-sync/info.json")
  msha=$(json_val sha256 <<<"$info"); dsha=$(json_val desc_sha256 <<<"$info"); asha=$(json_val acks_sha <<<"$info")
  # nothing changed anywhere: stop after the small info.json
  if [ "$preview" = 0 ] && [ "$pend" = 0 ] && [ -n "$msha" ] && [ -n "$CUR" ] && [ "$CUR" = "$LIST" ] \
     && [ "$msha" = "$(cat "$DATA/last-master-sha" 2>/dev/null)" ] && [ "$dsha" = "$(cat "$DATA/last-desc-sha" 2>/dev/null)" ] \
     && [ "$(sha_of "$CUR")" = "$(cat "$DATA/last-written-sha" 2>/dev/null)" ] && [ "$(extras_sig)" = "$(cat "$DATA/last-extras-sha" 2>/dev/null)" ]; then
    rmtmp "$dir"; publish "$CUR"; result "In step with main node $MASTER_NODE ($(count_favs "$CUR") favorites). Nothing downloaded."; return 0
  fi
  mlist=$dir/master.ini
  if ! fetch "$h/favorites-sync/favorites.ini" 20 > "$mlist" || [ "$(sha_of "$mlist")" != "$msha" ]; then
    rmtmp "$dir"; result "Main node $MASTER_NODE ($h) answered, but its list did not download whole. Kept the current list."; return 0
  fi
  if ! valid_ini "$mlist" || [ "$(count_favs "$mlist")" -lt 1 ]; then
    rmtmp "$dir"; result "Main node $MASTER_NODE's list is empty or cannot be read. Kept the current list."; return 0
  fi
  if [ "$preview" = 1 ]; then
    say "Main node $MASTER_NODE found at $h with $(count_favs "$mlist") favorites."
    say "This node's list: $LIST$([ "$CUR" != "$LIST" ] && echo ' (not there yet, it will be made)')"
    [ -n "$FROMSAMPLE" ] && [ "$CUR" = "$FROMSAMPLE" ] && say "(Right now the list is in AllScan's sample file $FROMSAMPLE. That file is left as it is.)"
    if [ ! -f "$SNAP" ]; then
      only=""; [ -n "$CUR" ] && only=$(shared_pairs "$CUR" | awk -F'\t' 'FILENAME == ARGV[1] { k[$1] = 1; next } !($1 in k)' <(echo "__none__"; keys "$mlist") -)
      if [ -n "$only" ]; then
        say "On this node but not on the main node ($(grep -c . <<<"$only")):"
        cut -f2 <<<"$only" | sed -E 's/^[^=]*=[[:space:]]*"?//; s/"[[:space:]]*$//; s/^/    /'
      else say "Everything on this node is on the main node too."; fi
    else
      say "Changes made on this node that the main node has not taken in yet: $((pend + NCHG))"
      awk -F'\t' 'BEGIN { w["add"] = "added"; w["del"] = "deleted"; w["ren"] = "changed" }
        { l = $6; sub(/^[^=]*=[ \t]*"?/, "", l); sub(/"[ \t]*$/, "", l); print "    " w[$4] ": " l }' <(cat "$OUTBOX" "$dir/changes" 2>/dev/null)
    fi
    rmtmp "$dir"; return 0
  fi
  # 3. our changes the main node has taken in are done
  if [ "$pend" -gt 0 ] && [ -n "$asha" ] && fetch "$h/favorites-sync/acks.txt" 20 > "$dir/acks" && [ "$(sha_of "$dir/acks")" = "$asha" ]; then
    awk -F'\t' 'FILENAME == ARGV[1] { a[$1] = 1; next } !($1 in a)' <(echo "__none__"; cat "$dir/acks") "$OUTBOX" > "$OUTBOX.tmp" && mv -f "$OUTBOX.tmp" "$OUTBOX"
    pend=$(grep -c . "$OUTBOX"); pend=${pend:-0}
  fi
  # 4. the new list: the main node's list, our changes it has not taken in yet, then our extras
  #    (when the list was changed by hand in the meantime, look again first, so that change is kept)
  base=$dir/base.ini; shared=$dir/newshared.ini; new=$dir/new.ini
  strip_extras "$mlist" | sed -E "/^[[:space:]]*cmd/ s/(rpt[[:space:]]+(cmd|fun)[[:space:]]+)$MASTER_NODE([^0-9]|$)/\1%node%\3/g" > "$base"
  for try in 1 2 3; do
    if [ -n "$CUR" ] && [ "$(sha_of "$CUR")" != "$SEEN" ] && ! collect_changes; then rmtmp "$dir"; held_result; return 1; fi
    pend=$(grep -c . "$OUTBOX" 2>/dev/null); pend=${pend:-0}
    if [ "$pend" -gt 0 ]; then apply_changes "$base" "$OUTBOX" "$shared"; else cp "$base" "$shared"; fi
    cp "$shared" "$new"; add_extras "$new"
    if [ -z "$CUR" ] || [ "$(sha_of "$CUR")" = "$SEEN" ]; then break; fi
  done
  changes=$NCHG
  if ! valid_ini "$new"; then rmtmp "$dir"; result "The new list could not be read back. Kept the current list."; return 1; fi
  WRITE_FAILED=0; WROTE_NOTE=""
  if write_list "$new"; then
    msg="Updated from main node $MASTER_NODE ($(count_favs "$LIST") favorites) in $LIST. Old list backed up in $BK.$WROTE_NOTE"
  elif [ "$WRITE_FAILED" = 1 ]; then rmtmp "$dir"; result "Could not write $LIST. Kept the current list."; return 1
  else msg="In step with main node $MASTER_NODE ($(count_favs "$LIST") favorites)."; fi
  [ "$changes" -gt 0 ] && msg="$msg $changes change(s) made here are being sent to the main node."
  [ "$pend" -gt 0 ] && [ "$changes" = 0 ] && msg="$msg $pend change(s) made here are waiting for the main node."
  # 5. StumpyWare's own descriptions (one way: the main node's win)
  if [ -d "$SWP" ] && [ -n "$dsha" ]; then
    descok=0   # until they are in place; otherwise the next sync tries again
    mdesc=$dir/desc.txt; ndesc=$dir/newdesc.txt
    if fetch "$h/favorites-sync/descriptions.txt" 20 > "$mdesc" && [ "$(sha_of "$mdesc")" = "$dsha" ]; then
      merge_desc "$mdesc" "$SWP/favorites-desc.txt" "$ndesc"
      descok=1
      if ! cmp -s "$ndesc" "$SWP/favorites-desc.txt"; then
        backup "$SWP/favorites-desc.txt" descriptions
        put_in_place "$ndesc" "$SWP/favorites-desc.txt" && msg="$msg StumpyWare descriptions updated." || descok=0
      fi
    fi
  fi
  printf '%s\n' "$msha" > "$DATA/last-master-sha"
  if [ "$descok" = 1 ]; then printf '%s\n' "$dsha" > "$DATA/last-desc-sha"; else rm -f -- "$DATA/last-desc-sha"; fi
  remember_written "$new"
  rmtmp "$dir"
  publish "$LIST"
  result "$msg"
}

# ----------------------------------------------------------------------
#  App Users (0.2.6): the callsigns in StumpyWare's App Users box (StumpyWare 1.9.0 and newer).
#  One callsign per line, at most 40, in callfavs.txt. Synced the same way as the favorites: each
#  node shares only what was changed on it, the main node collects that, and every node copies the
#  main node's list. The first time, the lists of all nodes are put together (nothing is removed).
#  callnames.json (names and towns) is not synced: each node fills that in by itself.
#  A change line: id <TAB> time <TAB> node <TAB> add|del <TAB> callsign
# ----------------------------------------------------------------------
AUF=$SWP/callfavs.txt
AUMAX=40                           # StumpyWare reads no more than this
AUSNAP=$DATA/appusers-snapshot     # the list as this node last wrote it
AUOUT=$DATA/appusers-outbox        # this node's changes the main node has not taken in yet
AUAPPLIED=$DATA/appusers-applied   # main node: changes already taken in
AUTIMES=$DATA/appusers-times       # main node: callsign <TAB> time of its last change
AUHELD=$DATA/appusers-held
AUALLOW=$DATA/appusers-allow-deletes
AULAST=$DATA/appusers-last-result
AUCALL='[A-Z0-9]{3,10}(/[A-Z0-9]{1,4})?(-[A-Z0-9]{1,3})?'   # the same test StumpyWare does (and at least one letter)

au_here() { [ -d "$SWP" ]; }
au_lines() { head -c 20000 "$1" | tr -d '\r' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | LC_ALL=C tr a-z A-Z | grep -v '^$'; }
au_good() { LC_ALL=C grep -xE "$AUCALL" | LC_ALL=C grep '[A-Z]'; }
au_read() { au_lines "$1" | au_good | awk '!s[$0]++' | head -n $AUMAX; }
au_clean() { [ "$(au_lines "$1" | grep -c .)" = "$(au_lines "$1" | au_good | grep -c .)" ]; }   # nothing in it we do not know
au_names() { tr '\n' ' ' < "$1" | sed 's/ *$//'; }
au_result() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" > "$AULAST"; log "App Users: $*"; }
# StumpyWare's own lock, so its Add and Remove never cross with ours. Opened for reading only; when
# it is not there yet it is made with the folder's owner (StumpyWare must be able to open it).
au_lock() {
  local l=$SWP/cf.lock t
  if [ ! -e "$l" ]; then
    t=$(mktemp "$SWP/.cfXXXXXX") || return 1
    chown --reference="$SWP" "$t" 2>/dev/null; chmod 664 "$t"
    mv -n "$t" "$l"; rm -f -- "$t"
  fi
  exec 8<"$l" || return 1
  flock -w 5 8 || { exec 8<&-; return 1; }
}
au_unlock() { exec 8<&-; }
au_put() {   # $1 the new list, $2 the list now
  if [ -e "$AUF" ]; then cmp -s "$1" "$2" && return 0; else [ -s "$1" ] || return 0; fi
  backup "$AUF" appusers
  put_in_place "$1" "$AUF"
}
au_publish() {
  local tmp changed=0
  [ -d "$WEB" ] || return 0
  tmp=$(mktemp) || return 0
  if is_main; then
    cat "$AUSNAP" 2>/dev/null > "$tmp"; pub "$tmp" appusers.txt
    tail -n 500 "$AUAPPLIED" 2>/dev/null > "$tmp"; pub "$tmp" appacks.txt; unpub appchanges.txt
  else
    cat "$AUOUT" 2>/dev/null > "$tmp"; pub "$tmp" appchanges.txt; unpub appusers.txt; unpub appacks.txt
  fi
  rmtmp "$tmp"
  [ "$changed" = 0 ] || write_info
}
# The list now goes to $dir/cur, and what was changed by hand since the last sync is noted (once).
# Returns 1 and changes nothing when the list looks damaged.
au_collect() {
  local now t adds dels total
  now=$(date +%s); : > "$dir/ops"
  if [ -e "$AUF" ]; then
    au_clean "$AUF" || { au_result "there is something in $AUF that is not a callsign. It was left as it is, and nothing was sent."; return 1; }
    au_read "$AUF" > "$dir/cur"
  else cat "$AUSNAP" 2>/dev/null > "$dir/cur"; fi   # a missing file is not "all deleted" (StumpyWare leaves an empty one)
  if [ -f "$AUSNAP" ]; then
    t=$now
    grep -vxFf "$AUSNAP" "$dir/cur" > "$dir/adds"; grep -vxFf "$dir/cur" "$AUSNAP" > "$dir/dels"
    dels=$(grep -c . "$dir/dels"); total=$(grep -c . "$AUSNAP")
    if [ "$dels" -ge 3 ] && [ $((dels * 4)) -ge "$total" ] && [ ! -f "$AUALLOW" ]; then
      printf 'STOPPED: %s of %s App Users callsigns are gone from this node. Is the file damaged? The App Users list was not changed or sent.\n' "$dels" "$total" > "$AUHELD"
      au_result "$(cat "$AUHELD")"
      say "  To put the missing callsigns back:             sudo favorites-sync --undo-deletes"
      say "  If you deleted them yourself (all nodes):      sudo favorites-sync --allow-deletes"
      return 1
    fi
  else   # first time: what only this node has is added everywhere, unless it was deleted on the main node before
    t=1; : > "$dir/dels"; : > "$dir/adds"
    is_main || grep -vxFf "$dir/mlist" "$dir/cur" > "$dir/adds"
  fi
  rm -f -- "$AUHELD" "$AUALLOW"
  { sed 's/^/add\t/' "$dir/adds"; sed 's/^/del\t/' "$dir/dels"; } | awk -v n="$THIS_NODE" -v now="$now" -v t="$t" -v r="$RANDOM" '
    { printf "%s-%s-%s-%d\t%s\t%s\t%s\n", n, now, r, NR, t, n, $0 }' > "$dir/ops"
  if [ -s "$dir/ops" ]; then
    if is_main; then
      { cat "$AUTIMES" 2>/dev/null; awk -F'\t' '{ print $5 "\t" $2 }' "$dir/ops"; } | awk -F'\t' '{ t[$1] = $2 } END { for (k in t) print k "\t" t[k] }' > "$AUTIMES.tmp" && mv -f "$AUTIMES.tmp" "$AUTIMES" || return 1
    else
      cat "$AUOUT" "$dir/ops" 2>/dev/null | awk -F'\t' '{ line[NR] = $0; k[NR] = $5; last[$5] = NR } END { for (i = 1; i <= NR; i++) if (last[k[i]] == i) print line[i] }' > "$AUOUT.tmp" && mv -f "$AUOUT.tmp" "$AUOUT" || return 1
    fi
  fi
  cp "$dir/cur" "$AUSNAP.tmp" && mv -f "$AUSNAP.tmp" "$AUSNAP"
}
# put change lines ($2, oldest first) into a list ($1) -> stdout. $3 (or "") = times: an older change than
# the one noted there is not taken; the times are written back to it. No room left: told in $dir/full.
au_apply() {
  awk -F'\t' -v tf="$3" -v max=$AUMAX -v now="$(date +%s)" -v full="$dir/full" '
    BEGIN { if (tf != "") { while ((getline ln < tf) > 0) { split(ln, a, "\t"); mt[a[1]] = a[2] + 0 }; close(tf) } }
    FILENAME == ARGV[1] { if ($1 != "") { o[++n] = $1; in_[$1] = 1; c++ }; next }
    { t = $2 + 0; if (t > now + 0) t = now + 0
      if (tf != "" && ($5 in mt) && mt[$5] >= t) next
      if ($4 == "add" && !($5 in in_)) { if (c >= max) { print $5 > full; next }; in_[$5] = 1; o[++n] = $5; c++ }
      if ($4 == "del" && ($5 in in_)) { delete in_[$5]; c-- }
      mt[$5] = t }
    END { for (i = n; i >= 1; i--) if ((o[i] in in_) && !(o[i] in d)) { d[o[i]] = 1; keep[i] = 1 }
          for (i = 1; i <= n; i++) if (i in keep) print o[i]
          if (tf != "") { printf "" > tf; for (k in mt) print k "\t" mt[k] > tf } }' "$1" "$2"
}
au_finish() {   # under the lock: write $dir/new, remember it, let go of the lock, share it, say what happened
  local msg=""
  if ! au_put "$dir/new" "$dir/cur"; then au_unlock; au_result "could not write $AUF. The list was left as it is."; return 1; fi
  cp "$dir/new" "$AUSNAP.tmp" && mv -f "$AUSNAP.tmp" "$AUSNAP"
  if is_main && [ -s "$dir/inbox" ]; then
    mv -f "$dir/times" "$AUTIMES"
    cut -f1 "$dir/inbox" >> "$AUAPPLIED"; tail -n 2000 "$AUAPPLIED" > "$AUAPPLIED.tmp" && mv -f "$AUAPPLIED.tmp" "$AUAPPLIED"
  fi
  au_unlock
  au_publish
  grep -vxFf "$dir/cur" "$dir/new" > "$dir/in"; grep -vxFf "$dir/new" "$dir/cur" > "$dir/gone"
  [ -s "$dir/in" ] && msg="$msg Added here: $(au_names "$dir/in")."
  [ -s "$dir/gone" ] && msg="$msg Removed here: $(au_names "$dir/gone")."
  [ -s "$dir/ops" ] && msg="$msg $(grep -c . "$dir/ops") change(s) made here since the last sync."
  [ -s "$dir/full" ] && msg="$msg NOT added, the list is full ($AUMAX): $(au_names "$dir/full")."
  if [ -n "$msg" ]; then au_result "$(grep -c . "$dir/new") callsigns.$msg"
  else ( log() { say "$*"; }; au_result "$(grep -c . "$dir/new") callsigns, in step." ); fi   # nothing new: not in the log
  return 0
}
au_main() {
  local dir=$1 node h info csha
  : > "$dir/inbox"; : > "$dir/raw"
  while read -r node h; do   # the nodes the favorites sync just saw
    info=$(fetch "$h/favorites-sync/info.json" 4) || continue
    [ "$(info_node <<<"$info")" = "$node" ] && [ "$(json_val main <<<"$info")" = "$THIS_NODE" ] || continue
    csha=$(json_val appchanges_sha <<<"$info"); [ -n "$csha" ] || continue
    fetch "$h/favorites-sync/appchanges.txt" 10 > "$dir/c" && [ "$(sha_of "$dir/c")" = "$csha" ] || continue
    LC_ALL=C grep -xE "[0-9-]{5,60}	[0-9]{1,12}	[0-9]{3,7}	(add|del)	$AUCALL" "$dir/c" >> "$dir/raw"
  done < <(cat "$DATA/peers-seen" 2>/dev/null)
  awk -F'\t' 'FILENAME == ARGV[1] { a[$1] = 1; next } !($1 in a)' <(echo "__none__"; cat "$AUAPPLIED" 2>/dev/null) "$dir/raw" | sort -s -t$'\t' -k2,2n > "$dir/inbox"
  au_lock || { au_result "StumpyWare is using the list right now. The next sync tries again."; return 0; }
  if ! au_collect; then au_unlock; return 1; fi
  rm -f -- "$AUOUT"   # left from when this was not the main node
  cat "$AUTIMES" 2>/dev/null > "$dir/times"
  au_apply "$dir/cur" "$dir/inbox" "$dir/times" > "$dir/new" || { au_unlock; return 1; }
  au_finish
}
au_follower() {
  local dir=$1 info sha asha got=0
  if [ -z "$MTRIED" ]; then wait_for_tailscale && MHOST=$(find_master); fi
  if [ -n "$MHOST" ] && info=$(fetch "$MHOST/favorites-sync/info.json") && sha=$(json_val appusers_sha <<<"$info") && [ -n "$sha" ]; then
    asha=$(json_val appacks_sha <<<"$info")
    fetch "$MHOST/favorites-sync/appusers.txt" 20 > "$dir/m" && [ "$(sha_of "$dir/m")" = "$sha" ] && au_clean "$dir/m" \
      && fetch "$MHOST/favorites-sync/appacks.txt" 20 > "$dir/acks" && [ "$(sha_of "$dir/acks")" = "$asha" ] && got=1
    [ $got = 1 ] || au_result "the main node's list did not download whole. Kept the current list."
  fi
  # main node out of reach, or it does not share App Users (older version): only note what was changed here
  [ $got = 1 ] || [ -f "$AUSNAP" ] || return 0
  [ $got = 1 ] && au_read "$dir/m" > "$dir/mlist"
  au_lock || { au_result "StumpyWare is using the list right now. The next sync tries again."; return 0; }
  if ! au_collect; then au_unlock; return 1; fi
  if [ $got = 0 ]; then au_unlock; au_publish; return 0; fi
  if [ -s "$AUOUT" ]; then   # what the main node has taken in is done
    awk -F'\t' 'FILENAME == ARGV[1] { a[$1] = 1; next } !($1 in a)' <(echo "__none__"; cat "$dir/acks") "$AUOUT" > "$AUOUT.tmp" && mv -f "$AUOUT.tmp" "$AUOUT"
  fi
  cat "$AUOUT" 2>/dev/null > "$dir/out"
  au_apply "$dir/mlist" "$dir/out" "" > "$dir/new" || { au_unlock; return 1; }
  au_finish
}
au_preview() {
  local dir=$1 n sha
  if [ -e "$AUF" ]; then au_read "$AUF" > "$dir/cur"; else : > "$dir/cur"; fi
  n=$(grep -c . "$dir/cur")
  if is_main; then say "App Users: $n callsigns on this node, shared with your other nodes."; return 0; fi
  sha=$([ -n "$MHOST" ] && fetch "$MHOST/favorites-sync/info.json" | json_val appusers_sha)
  if [ -z "$MHOST" ]; then say "App Users: $n callsigns on this node."; return 0; fi
  if [ -z "$sha" ]; then say "App Users: $n callsigns on this node. The main node does not share App Users yet (it needs Favorites Sync 0.2.6 or newer)."; return 0; fi
  fetch "$MHOST/favorites-sync/appusers.txt" 20 > "$dir/m"; au_read "$dir/m" > "$dir/mlist"
  say "App Users: $n callsigns on this node, $(grep -c . "$dir/mlist") on the main node."
  grep -vxFf "$dir/mlist" "$dir/cur" > "$dir/a"; grep -vxFf "$dir/cur" "$dir/mlist" > "$dir/b"
  if [ ! -f "$AUSNAP" ]; then
    [ -s "$dir/a" ] && say "App Users only on this node (they are added on all nodes): $(au_names "$dir/a")"
    [ -s "$dir/b" ] && say "App Users only on the main node (they are added here): $(au_names "$dir/b")"
  else
    grep -vxFf "$AUSNAP" "$dir/cur" > "$dir/a"; grep -vxFf "$dir/cur" "$AUSNAP" > "$dir/b"
    [ -s "$dir/a" ] && say "App Users added here since the last sync: $(au_names "$dir/a")"
    [ -s "$dir/b" ] && [ -e "$AUF" ] && say "App Users deleted here since the last sync: $(au_names "$dir/b")"
  fi
  return 0
}
au_sync() {   # $1 = 1 for preview only
  local d rc
  au_here || return 0
  d=$(mktemp -d) || return 1
  if [ "$1" = 1 ]; then au_preview "$d"; elif is_main; then au_main "$d"; else au_follower "$d"; fi
  rc=$?; rmtmp "$d"; return $rc
}

do_sync() {   # $1 = 1 for preview only
  local preview=${1:-0} rc
  [ -n "$MASTER_NODE" ] && [ -n "$THIS_NODE" ] || { result "Not set up: no main node or no node number in $CONF"; return 1; }
  resolve_list || { result "No favorites list found (AllScan, StumpyWare or Supermon). Nothing done."; return 1; }
  mkdir -p "$DATA"
  if [ -f "$DATA/paused" ] && [ "$preview" = 0 ]; then
    result "Paused: not syncing (sudo favorites-sync --resume to start again)"; return 0
  fi
  if is_main; then do_main "$preview"; else do_follower "$preview"; fi
  rc=$?
  au_sync "$preview" || rc=1   # on its own: a problem with one list does not hold up the other
  return $rc
}

take_lock() { mkdir -p "$DATA"; exec 9>"$DATA/.lock"; flock -w 120 9 || { echo "Another sync is running. Try again in a minute."; exit 1; }; }
need_root() { [ "$(id -u)" = 0 ] || [ -n "$R" ] || { echo "Please run it with sudo."; exit 1; }; }
case "$MODE" in
  sync) need_root
        mkdir -p "$DATA"
        exec 9>"$DATA/.lock"; flock -n 9 || { say "Another sync is running."; exit 0; }
        do_sync 0; rc=$?
        check_version
        [ "$QUIET" = 1 ] || newer_notice
        exit $rc ;;
  preview) need_root; do_sync 1 ;;
  find-master) need_root
        if is_main; then echo "This is the main node ($THIS_NODE)."; exit 0; fi
        if h=$(find_master); then echo "Main node $MASTER_NODE is at $h"; else echo "Main node $MASTER_NODE was not found on Tailscale."; exit 1; fi ;;
  keep-mine) need_root   # installer option --keep-mine: favorites only on this node become this node's extras
    resolve_list || { echo "No favorites list found."; exit 1; }
    [ -n "$CUR" ] || { echo "This node has no list yet."; exit 0; }
    h=$(find_master) || { echo "Could not reach main node $MASTER_NODE."; exit 1; }
    dir=$(mktemp -d)
    fetch "$h/favorites-sync/favorites.ini" 20 > "$dir/m.ini" || { rmtmp "$dir"; echo "Could not download the main node's list."; exit 1; }
    only=$(pairs "$CUR" "$EXSEC" | awk -F'\t' 'FILENAME == ARGV[1] { k[$1] = 1; next } !($1 in k)' <(echo "__none__"; keys "$dir/m.ini") -)
    rmtmp "$dir"
    [ -n "$only" ] || { echo "Nothing to keep: every favorite here is on the main node."; exit 0; }
    mkdir -p "$(dirname "$EXTRAS")"
    [ -f "$EXTRAS" ] || printf '; Extra favorites for this node only (kept after every sync)\n' > "$EXTRAS"
    n=0
    while IFS=$'\t' read -r k l c; do
      pairs "$EXTRAS" | cut -f1 | grep -qxF "$k" && continue
      printf '\n%s\n%s\n' "$l" "$(sed -E "s/(rpt[[:space:]]+(cmd|fun)[[:space:]]+)$THIS_NODE([^0-9]|$)/\1%node%\3/g" <<<"$c")" >> "$EXTRAS"; n=$((n + 1))
    done <<<"$only"
    echo "Kept $n favorite(s) as this node's own extras (in $EXTRAS)." ;;
  status)
    echo "ASL3 Favorites Sync $VERSION"
    newer_notice
    echo "This node:   ${THIS_NODE:-not set}"
    echo "Main node:   ${MASTER_NODE:-not set}$(is_main && echo ' (this one)')"
    [ -n "$MASTER_HOST" ] && echo "Main node address (typed): $MASTER_HOST"
    if resolve_list; then
      echo "List file:   $LIST"
      [ -n "$CUR" ] && [ "$CUR" != "$LIST" ] && echo "             (in use now: $CUR; the first sync makes $LIST)"
      [ -n "$CUR" ] && echo "Favorites:   $(count_favs "$CUR")"
    else echo "List file:   none found"; fi
    if is_main; then
      [ -s "$DATA/peers-seen" ] && echo "Other nodes: $(cut -d' ' -f1 "$DATA/peers-seen" | tr '\n' ' ')"
    else
      w=0; [ -f "$OUTBOX" ] && w=$(grep -c . "$OUTBOX")
      echo "Waiting:     $w change(s) made here, not yet taken in by the main node"
      [ -f "$EXTRAS" ] && echo "Extras:      $(count_favs "$EXTRAS") (this node only, in $EXTRAS)"
    fi
    if au_here && { [ -e "$AUF" ] || [ -f "$AUSNAP" ]; }; then
      echo "App Users:   $([ -e "$AUF" ] && au_read "$AUF" | grep -c . || echo 0) callsigns$([ -f "$AULAST" ] && echo " (last sync: $(cat "$AULAST"))")"
      is_main || [ ! -s "$AUOUT" ] || echo "             $(grep -c . "$AUOUT") change(s) made here, not yet taken in by the main node"
    fi
    [ -f "$DATA/paused" ] && echo "PAUSED:      yes (sudo favorites-sync --resume to start again)"
    [ -f "$DATA/held" ] || [ -f "$AUHELD" ] && { cat "$DATA/held" "$AUHELD" 2>/dev/null
      echo "  To put them back:                         sudo favorites-sync --undo-deletes"
      echo "  If you deleted them yourself (all nodes): sudo favorites-sync --allow-deletes"; }
    echo "Last run:    $(cat "$DATA/last-result" 2>/dev/null || echo never)"
    e=$(sed -n 's/^OnUnitActiveSec=\(.\+\)$/\1/p' "$R/etc/systemd/system/favorites-sync.timer.d/every.conf" 2>/dev/null | tail -1)
    case "${e:-1h}" in 1h) w="once an hour" ;; 1d|24h) w="once a day" ;; *) w="every $e" ;; esac
    echo "Checks:      $w by itself, and 2 minutes after start-up (sudo favorites-sync --now any time)"
    if command -v systemctl >/dev/null && [ -z "$R" ]; then
      nx=$(systemctl list-timers favorites-sync.timer --no-legend 2>/dev/null | awk '$1 != "-" && $1 != "n/a" {print $1, $2, $3}')
      if [ -n "$nx" ]; then echo "Next run:    $nx"
      else
        case "${e:-1h}" in 1h) fx=hourly ;; 1d|24h) fx=daily ;; *) fx=$e ;; esac
        echo "Next run:    NOT SET. Fix it with:  sudo favorites-sync --every $fx"
      fi
    fi ;;
  allow-deletes) need_root; take_lock
    [ -f "$DATA/held" ] || [ -f "$AUHELD" ] || { echo "Nothing is waiting for an answer. Nothing was done."; exit 0; }
    [ -f "$DATA/held" ] && : > "$DATA/allow-deletes"
    [ -f "$AUHELD" ] && : > "$AUALLOW"
    do_sync 0 ;;
  undo-deletes) need_root; take_lock
    [ -f "$DATA/held" ] || [ -f "$AUHELD" ] || { echo "Nothing is waiting for an answer. Nothing was done."; exit 0; }
    if [ -f "$AUHELD" ] && [ -f "$AUSNAP" ]; then
      au_lock || { echo "StumpyWare is using the App Users list right now. Try again in a minute."; exit 1; }
      backup "$AUF" appusers
      put_in_place "$AUSNAP" "$AUF" || { echo "Could not write $AUF."; exit 1; }
      au_unlock; rm -f -- "$AUHELD"
      echo "The App Users callsigns are back as they were at the last sync ($(grep -c . "$AUSNAP") callsigns)."
    fi
    [ -f "$DATA/held" ] || { do_sync 0; exit; }
    resolve_list || { echo "No favorites list found."; exit 1; }
    f=$DATA/last-good.ini; [ -f "$f" ] || f=$WEB/favorites.ini
    [ -f "$f" ] && valid_ini "$f" && [ "$(count_favs "$f")" -ge 1 ] || { echo "No good copy of the list was found. See the backups with: sudo favorites-sync --restore"; exit 1; }
    backup "$LIST" favorites
    put_in_place "$f" "$LIST" || { echo "Could not write $LIST."; exit 1; }
    rm -f -- "$DATA/held"
    echo "The favorites are back as they were at the last sync ($(count_favs "$LIST") favorites)."
    do_sync 0 ;;
  set-master) need_root
    [[ $ARG =~ ^[0-9]{3,7}$ ]] || { echo "Type the main node number after --set-master, for example: sudo favorites-sync --set-master 684972"; exit 1; }
    if grep -q '^MASTER_NODE=' "$CONF" 2>/dev/null; then sed -i "s/^MASTER_NODE=.*/MASTER_NODE=$ARG/" "$CONF"; else echo "MASTER_NODE=$ARG" >> "$CONF"; fi
    take_lock
    # a new main node: start over from its list (changes not yet sent to the old main node are dropped)
    for f in master-host snapshot.txt outbox.txt last-good.ini held allow-deletes last-written-keys last-written-sha last-extras-sha last-master-sha last-desc-sha applied-ids main-change-times peers-seen appusers-snapshot appusers-outbox appusers-applied appusers-times appusers-held appusers-allow-deletes; do rm -f -- "${DATA:?}/$f"; done
    for f in "$DATA"/peer-*.sha; do [ -e "$f" ] && rm -f -- "$f"; done
    MASTER_NODE=$ARG
    echo "Main node is now $ARG."
    do_sync 0 ;;
  every) need_root
    case "$ARG" in hourly|hour) ARG=1h ;; daily|day|24h) ARG=1d ;; esac
    [[ $ARG =~ ^[0-9]{1,4}(min|h|d)$ ]] || { echo "Type how often after --every:  hourly  or  daily  (for example: sudo favorites-sync --every daily)"; exit 1; }
    d=$R/etc/systemd/system/favorites-sync.timer.d
    mkdir -p "$d"
    # the empty OnUnitActiveSec= wipes ALL timer times, so the 2-minute ones are listed again
    printf '# favorites-sync-installer-v1\n# how often ASL3 Favorites Sync runs by itself (sudo favorites-sync --every ...)\n# the empty line wipes the timer times, so all of them are listed again\n[Timer]\nOnUnitActiveSec=\nOnBootSec=2min\nOnActiveSec=2min\nOnUnitActiveSec=%s\n' "$ARG" > "$d/every.conf"
    [ -z "$R" ] && systemctl daemon-reload && systemctl restart favorites-sync.timer
    case "$ARG" in 1h) w="once an hour" ;; 1d) w="once a day (every 24 hours)" ;; *) w="every $ARG" ;; esac
    echo "Favorites Sync now checks by itself $w, and 2 minutes after the node starts." ;;
  pause) need_root; mkdir -p "$DATA"; : > "$DATA/paused"; echo "Paused. This node keeps its list as it is and does not sync. Start again with: sudo favorites-sync --resume" ;;
  resume) need_root; take_lock; rm -f -- "${DATA:?}/paused"; echo "Syncing again."; do_sync 0 ;;
  restore) need_root
    if [ -z "$ARG" ]; then
      echo "Backups (newest first):"; ls -1t "$BK" 2>/dev/null | grep -E '^(favorites|descriptions|appusers|before-restore)-' | sed 's/^/  /' || true
      echo "To put one back:  sudo favorites-sync --restore NAME"; exit 0
    fi
    f=$BK/$(basename "$ARG"); [ -f "$f" ] || { echo "No backup called $ARG"; exit 1; }
    case "$(basename "$f")" in
      appusers-*) t=$AUF; b=appusers-before-restore
        au_here && au_clean "$f" || { echo "$ARG could not be put back (StumpyWare is not here, or it is not a list of callsigns). Nothing was changed."; exit 1; } ;;
      descriptions-*) t=$SWP/favorites-desc.txt; b=descriptions-before-restore ;;
      favorites-*|before-restore-*)
        if ! valid_ini "$f" || [ "$(count_favs "$f")" -lt 1 ]; then echo "$ARG has no favorites in it, so it was not put back. Nothing was changed."; exit 1; fi
        resolve_list || { echo "No list file found."; exit 1; }; t=$LIST; b=before-restore ;;
      *) echo "$ARG is not a favorites list, so it was not put back. Nothing was changed."; exit 1 ;;
    esac
    take_lock
    if [ "$t" = "$AUF" ]; then au_lock || { echo "StumpyWare is using the App Users list right now. Try again in a minute."; exit 1; }; fi
    backup "$t" "$b"
    put_in_place "$f" "$t" || { echo "Could not write $t."; exit 1; }
    if [ "$t" = "$AUF" ]; then au_unlock; : > "$AUALLOW"; fi
    : > "$DATA/paused"
    [ "$t" = "${LIST:-}" ] && : > "$DATA/allow-deletes"   # you chose this list: do not ask about favorites missing from it
    echo "Put back $f into $t."
    echo "Syncing is now PAUSED, so you can check the list first."
    echo "When you start again (sudo favorites-sync --resume), the list you put back counts as"
    echo "your change, and it is shared with all your nodes." ;;
esac
FS_EOF_BIN
}
emit_unit() { cat <<'FS_EOF_UNIT'
# favorites-sync-installer-v1
# ASL3 Favorites Sync: one sync run (started by favorites-sync.timer)
[Unit]
Description=ASL3 Favorites Sync (copy the main node's favorites)
After=network-online.target tailscaled.service apache2.service
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/favorites-sync --timer
TimeoutStartSec=10min
Nice=10
FS_EOF_UNIT
}
emit_timer() { cat <<'FS_EOF_TIMER'
# favorites-sync-installer-v1
# ASL3 Favorites Sync: once 2 minutes after start-up (and 2 minutes after install
# or a change of how often), then once an hour.
# Change how often with:  sudo favorites-sync --every 6h   (or 30min, 1d ...)
[Unit]
Description=ASL3 Favorites Sync timer

[Timer]
OnBootSec=2min
# OnActiveSec starts the clock when the timer is switched on, so it does not
# have to wait for a reboot to run the first time.
OnActiveSec=2min
OnUnitActiveSec=1h
RandomizedDelaySec=2min
Persistent=false

[Install]
WantedBy=timers.target
FS_EOF_TIMER
}
emit_apconf() { cat <<'FS_EOF_APCONF'
# favorites-sync-installer-v1
# ASL3 Favorites Sync: the shared favorites list can only be read from this
# node itself and from Tailscale addresses (never from the internet or the LAN).
<Directory /var/www/html/favorites-sync>
    Options -Indexes
    AllowOverride None
    Require ip 127.0.0.1 ::1 100.64.0.0/10 fd7a:115c:a1e0::/48
</Directory>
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
TMPBIN=$(mktemp); emit_bin | sed "s/0.2.6/$VERSION/" > "$TMPBIN"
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
