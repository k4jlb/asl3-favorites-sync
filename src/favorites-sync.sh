#!/bin/bash
# favorites-sync-installer-v1
# ======================================================================
#  ASL3 Favorites Sync - the part that runs on the node (version @VERSION@)
#
#  Every node shares its own favorites list on its Tailscale address
#  (http://<tailscale-ip>/favorites-sync/). A node that is not the main
#  node copies the main node's list: when it starts up and every 15
#  minutes. Before any change, the node's own list is backed up. If the
#  main node cannot be reached, nothing is changed.
#
#  sudo favorites-sync              sync now (what the timer runs)
#  sudo favorites-sync --status     settings, list file, last result
#  sudo favorites-sync --preview    show what a sync would change (changes nothing)
#  sudo favorites-sync --set-master NODE   change the main node, then sync
#  sudo favorites-sync --pause / --resume   stop / start copying
#  sudo favorites-sync --restore [FILE]     list backups / put one back (also pauses)
#
#  ASL3 Favorites Sync - Copyright (C) 2026 K4JLB - GPL-3.0-or-later
# ======================================================================
VERSION="@VERSION@"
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

MODE=sync
ARG=""
QUIET=0
for a in "$@"; do
  case "$a" in
    --status|--preview|--pause|--resume|--find-master|--keep-local) MODE=${a#--} ;;
    --set-master) MODE=set-master ;;
    --restore) MODE=restore ;;
    --timer) QUIET=1 ;;
    --version) echo "$VERSION"; exit 0 ;;
    --help|-h) sed -n '3,20p' "$0" | sed 's/^#  \{0,1\}//'; exit 0 ;;
    *) ARG=$a ;;
  esac
done

MASTER_NODE="" THIS_NODE="" MASTER_HOST="" KEEP_LOCAL_ADDS=yes
# the settings file holds only NAME=value lines; read them without running it
if [ -f "$CONF" ]; then
  while IFS='=' read -r k v; do
    v=${v%$'\r'}; v=${v#\"}; v=${v%\"}
    case "$k" in
      MASTER_NODE) [[ $v =~ ^[0-9]{3,7}$ ]] && MASTER_NODE=$v ;;
      THIS_NODE) [[ $v =~ ^[0-9]{3,7}$ ]] && THIS_NODE=$v ;;
      MASTER_HOST) [[ $v =~ ^[A-Za-z0-9.:_-]*$ ]] && MASTER_HOST=$v ;;
      KEEP_LOCAL_ADDS) KEEP_LOCAL_ADDS=$v ;;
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
# one line per favorite: key <TAB> label line <TAB> cmd line   (key = node number, or cmd:<text> for other commands)
pairs() {
  tr -d '\r' < "$1" | awk -v skip="${2:-<none>}" '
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
          v = c; sub(/^[^=]*=[ \t]*/, "", v); gsub(/"/, "", v); gsub(/%node%/, "", v)
          gsub(/rpt[ \t]+(cmd|fun)[ \t]+[0-9]+/, "rpt cmd", v)
          if (v ~ /^[ \t]*$/) continue
          if (match(v, /[0-9][0-9][0-9][0-9][0-9]?[0-9]?[0-9]?[0-9]?/)) k = substr(v, RSTART, RLENGTH)
          else { k = v; gsub(/[ \t]+/, " ", k); k = "cmd:" k }
          print k "\t" l "\t" c
        }
      }
    }'
}
keys() { pairs "$@" | cut -f1 | sort -u; }
count_favs() { pairs "$1" | cut -f1 | sort -u | grep -c . ; }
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
publish() {
  local list=$1 tmp sha dsha="" n changed=0
  [ -d "$WEB" ] || return 0
  tmp=$(mktemp) || return 0
  strip_extras "$list" > "$tmp"
  printf '\n' >> "$tmp"
  if ! cmp -s "$tmp" "$WEB/favorites.ini"; then install -m 644 "$tmp" "$WEB/favorites.ini"; changed=1; fi
  if [ -f "$SWP/favorites-desc.txt" ]; then
    cmp -s "$SWP/favorites-desc.txt" "$WEB/descriptions.txt" || { install -m 644 "$SWP/favorites-desc.txt" "$WEB/descriptions.txt"; changed=1; }
    dsha=$(sha256sum < "$WEB/descriptions.txt" | cut -d' ' -f1)
  else
    [ -e "$WEB/descriptions.txt" ] && { rm -f "$WEB/descriptions.txt"; changed=1; }
  fi
  rm -f "$tmp"
  if [ "$changed" = 1 ] || [ ! -f "$WEB/info.json" ] || ! grep -q "\"node\":\"$THIS_NODE\"" "$WEB/info.json"; then
    sha=$(sha256sum < "$WEB/favorites.ini" | cut -d' ' -f1)
    n=$(count_favs "$WEB/favorites.ini")
    printf '{"tool":"favorites-sync","version":"%s","node":"%s","count":%s,"sha256":"%s","desc_sha256":"%s","updated":"%s"}\n' \
      "$VERSION" "$THIS_NODE" "${n:-0}" "$sha" "$dsha" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$WEB/info.json.tmp" \
      && chmod 644 "$WEB/info.json.tmp" && mv -f "$WEB/info.json.tmp" "$WEB/info.json"
  fi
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
#  Building this node's new list from the main node's
# ----------------------------------------------------------------------
# $1 main node list (downloaded), $2 this node's list now (may be missing), $3 out file
# Writes the new list; the main node's number in "rpt cmd 684972" becomes %node%, and this node's
# extras (extras.ini, plus favorites added on this node since the last sync when KEEP_LOCAL_ADDS=yes)
# go at the end in their own section. Prints the favorites that were added on this node and kept.
build_new() {
  local m=$1 cur=$2 out=$3 base tmpx added
  base=$(mktemp); tmpx=$(mktemp)
  strip_extras "$m" | sed -E "/^[[:space:]]*cmd/ s/(rpt[[:space:]]+(cmd|fun)[[:space:]]+)$MASTER_NODE([^0-9]|$)/\1%node%\3/g" > "$base"
  # favorites added by hand on this node since the last sync: keep them as extras
  if [ "$KEEP_LOCAL_ADDS" = yes ] && [ -f "$cur" ] && [ -f "$DATA/last-master-keys" ]; then
    added=$(pairs "$cur" | awk -F'\t' 'NR==FNR { k[$1] = 1; next } !($1 in k)' "$DATA/last-master-keys" -)
    if [ -n "$added" ]; then
      mkdir -p "$(dirname "$EXTRAS")"
      [ -f "$EXTRAS" ] || printf '; Extra favorites for this node only (kept after every sync)\n' > "$EXTRAS"
      printf '%s\n' "$added" | while IFS=$'\t' read -r k l c; do
        pairs "$EXTRAS" | cut -f1 | grep -qxF "$k" && continue
        printf '\n%s\n%s\n' "$l" "$c" >> "$EXTRAS"
        printf '%s\n' "$k" >&3
      done 3>>"$tmpx"
    fi
  fi
  # an extra deleted by hand from the list (in AllScan or StumpyWare) since the last sync: take it out of extras.ini too
  if [ -f "$cur" ] && [ -f "$EXTRAS" ] && [ -f "$DATA/last-written-keys" ]; then
    local gone
    gone=$(pairs "$EXTRAS" | cut -f1 | grep -xFf "$DATA/last-written-keys" | grep -vxFf <(keys "$cur") | grep -vxFf <(keys "$base"))
    if [ -n "$gone" ]; then
      { grep '^[[:space:]]*;' "$EXTRAS"
        pairs "$EXTRAS" | awk -F'\t' 'NR==FNR { g[$1] = 1; next } !($1 in g) { printf "\n%s\n%s\n", $2, $3 }' <(printf '%s\n' "$gone") -
      } > "$EXTRAS.tmp" && mv -f "$EXTRAS.tmp" "$EXTRAS"
    fi
  fi
  cat "$base" > "$out"
  if [ -f "$EXTRAS" ]; then
    local ek mk any=0
    mk=$(keys "$base")
    while IFS=$'\t' read -r ek l c; do
      grep -qxF "$ek" <<<"$mk" && continue
      [ $any = 0 ] && { printf '\n[%s]\n' "$EXSEC" >> "$out"; any=1; }
      printf '%s\n%s\n' "$l" "$(sed -E "s/(rpt[[:space:]]+(cmd|fun)[[:space:]]+)$THIS_NODE([^0-9]|$)/\1%node%\3/g" <<<"$c")" >> "$out"
    done < <(pairs "$EXTRAS")
  fi
  cat "$tmpx"
  rm -f "$base" "$tmpx"
}
# StumpyWare descriptions: the main node's lines win; this node's lines for other nodes are kept
merge_desc() {
  local m=$1 cur=$2 out=$3
  { cat "$m"; [ -f "$cur" ] && awk -F'|' 'NR==FNR { k[$1] = 1; next } !($1 in k)' "$m" "$cur"; } | tr -d '\r' | grep -v '^$' > "$out"
}
backup() {   # $1 file, $2 name
  [ -f "$1" ] || return 0
  mkdir -p "$BK"
  cp "$1" "$BK/$2-$(date +%Y%m%d-%H%M%S-%N | cut -c1-19).bak"
  ls -1 "$BK/$2-"*.bak 2>/dev/null | sort -r | tail -n +$((KEEPBK + 1)) | xargs -r rm -f
}
put_in_place() {   # $1 new content, $2 target; same owner and mode as before, swapped in one step
  local src=$1 dst=$2 t
  t="$dst.favorites-sync.tmp"
  cat "$src" > "$t" || return 1
  if [ -e "$dst" ]; then chown --reference="$dst" "$t" 2>/dev/null; chmod --reference="$dst" "$t" 2>/dev/null
  else chown --reference="$(dirname "$dst")" "$t" 2>/dev/null; chmod 664 "$t"; fi
  mv -f "$t" "$dst"
}

do_sync() {   # $1 = 1 for preview only
  local preview=${1:-0} list h dir info msha dsha mlist mdesc nlist ndesc kept n
  [ -n "$MASTER_NODE" ] && [ -n "$THIS_NODE" ] || { result "Not set up: no main node or no node number in $CONF"; return 1; }
  resolve_list || { result "No favorites list found (AllScan, StumpyWare or Supermon). Nothing done."; return 1; }
  list=$LIST
  if [ -f "$DATA/paused" ] && [ "$preview" = 0 ]; then
    [ -n "$CUR" ] && publish "$CUR"
    result "Paused: not copying from main node $MASTER_NODE (sudo favorites-sync --resume to start again)"; return 0
  fi
  if [ "$THIS_NODE" = "$MASTER_NODE" ]; then
    [ "$preview" = 0 ] && [ -n "$CUR" ] && publish "$CUR"
    result "This is the main node ($THIS_NODE). It shares its list (${CUR:-none yet}) with the others."; return 0
  fi
  wait_for_tailscale || { result "Tailscale is not up. Kept the current list."; return 0; }
  h=$(find_master) || { result "Could not reach main node $MASTER_NODE on Tailscale. Kept the current list."; [ "$preview" = 0 ] && [ -n "$CUR" ] && publish "$CUR"; return 0; }
  dir=$(mktemp -d)
  info=$(fetch "$h/favorites-sync/info.json")
  msha=$(grep -o '"sha256":"[0-9a-f]*"' <<<"$info" | cut -d'"' -f4)
  dsha=$(grep -o '"desc_sha256":"[0-9a-f]*"' <<<"$info" | cut -d'"' -f4)
  mlist=$dir/master.ini; nlist=$dir/new.ini
  # nothing changed on the main node since the last sync, and nothing changed here: stop after the small info.json
  if [ "$preview" = 0 ] && [ -n "$msha" ] && [ -n "$CUR" ] && [ "$CUR" = "$list" ] \
     && [ "$msha" = "$(cat "$DATA/last-master-sha" 2>/dev/null)" ] && [ "$dsha" = "$(cat "$DATA/last-desc-sha" 2>/dev/null)" ] \
     && [ "$(sha256sum < "$CUR" | cut -d' ' -f1)" = "$(cat "$DATA/last-written-sha" 2>/dev/null)" ]; then
    rm -rf "$dir"; result "Already matches main node $MASTER_NODE ($(count_favs "$CUR") favorites). Nothing downloaded."; return 0
  fi
  if ! fetch "$h/favorites-sync/favorites.ini" 20 > "$mlist" || [ "$(sha256sum < "$mlist" | cut -d' ' -f1)" != "$msha" ]; then
    rm -rf "$dir"; result "Main node $MASTER_NODE ($h) answered, but its list did not download whole. Kept the current list."; return 0
  fi
  if ! valid_ini "$mlist" || [ "$(count_favs "$mlist")" -lt 1 ]; then
    rm -rf "$dir"; result "Main node $MASTER_NODE's list is empty or cannot be read. Kept the current list."; return 0
  fi
  if [ "$preview" = 1 ]; then
    local cur=${CUR:-/dev/null}
    say "Main node $MASTER_NODE found at $h with $(count_favs "$mlist") favorites."
    say "This node's list: $list$([ "$CUR" != "$list" ] && echo ' (not there yet, would be made)')"
    [ -n "$FROMSAMPLE" ] && [ "$CUR" = "$FROMSAMPLE" ] && say "(Now the list is in AllScan's sample file $FROMSAMPLE. That file is left as it is.)"
    local only=""; [ -n "$CUR" ] && only=$(pairs "$cur" "$EXSEC" | awk -F'\t' 'NR==FNR { k[$1] = 1; next } !($1 in k)' <(keys "$mlist") -)
    if [ -n "$only" ]; then
      say "On this node but not on the main node ($(grep -c . <<<"$only")):"
      cut -f2 <<<"$only" | sed -E 's/^[^=]*=[[:space:]]*"?//; s/"[[:space:]]*$//; s/^/    /'
    else say "Nothing on this node is missing from the main node's list."; fi
    if [ -f "$EXTRAS" ] && [ "$(count_favs "$EXTRAS")" -gt 0 ]; then say "Extras kept on this node: $(count_favs "$EXTRAS") (in $EXTRAS)"; fi
    rm -rf "$dir"; return 0
  fi
  kept=$(build_new "$mlist" "$CUR" "$nlist")
  if ! valid_ini "$nlist"; then rm -rf "$dir"; result "The new list could not be read back. Kept the current list."; return 1; fi
  if [ "$CUR" = "$list" ] && cmp -s "$nlist" "$list"; then
    n="Already matches main node $MASTER_NODE ($(count_favs "$list") favorites)."
  else
    [ -n "$CUR" ] && backup "$CUR" favorites
    if [ ! -e "$list" ] && [ -n "$CUR" ]; then   # made next to the old list: same owner and mode as it
      cp -p "$CUR" "$list.favorites-sync.tmp" && put_in_place "$nlist" "$list.favorites-sync.tmp" && mv -f "$list.favorites-sync.tmp" "$list"
    else
      put_in_place "$nlist" "$list"
    fi || { rm -rf "$dir"; result "Could not write $list. Kept the current list."; return 1; }
    n="Copied main node $MASTER_NODE's list ($(count_favs "$list") favorites) into $list. Old list backed up in $BK."
    n="$n$(point_stumpyware)"
  fi
  [ -n "$kept" ] && n="$n Kept $(grep -c . <<<"$kept") favorite(s) added on this node as extras."
  # StumpyWare's own descriptions
  if [ -d "$SWP" ] && [ -n "$dsha" ]; then
    mdesc=$dir/desc.txt; ndesc=$dir/newdesc.txt
    if fetch "$h/favorites-sync/descriptions.txt" 20 > "$mdesc" && [ "$(sha256sum < "$mdesc" | cut -d' ' -f1)" = "$dsha" ]; then
      merge_desc "$mdesc" "$SWP/favorites-desc.txt" "$ndesc"
      if ! cmp -s "$ndesc" "$SWP/favorites-desc.txt"; then
        backup "$SWP/favorites-desc.txt" descriptions
        put_in_place "$ndesc" "$SWP/favorites-desc.txt" && n="$n StumpyWare descriptions updated."
      fi
    fi
  fi
  keys "$mlist" > "$DATA/last-master-keys"
  keys "$list" > "$DATA/last-written-keys"
  printf '%s\n' "$msha" > "$DATA/last-master-sha"; printf '%s\n' "$dsha" > "$DATA/last-desc-sha"
  sha256sum < "$list" | cut -d' ' -f1 > "$DATA/last-written-sha"
  rm -rf "$dir"
  publish "$list"
  result "$n"
}

need_root() { [ "$(id -u)" = 0 ] || [ -n "$R" ] || { echo "Please run it with sudo."; exit 1; }; }
case "$MODE" in
  sync) need_root
        mkdir -p "$DATA"
        exec 9>"$DATA/.lock"; flock -n 9 || { say "Another sync is running."; exit 0; }
        do_sync 0 ;;
  preview) need_root; do_sync 1 ;;
  find-master) need_root
        if [ "$THIS_NODE" = "$MASTER_NODE" ]; then echo "This is the main node ($THIS_NODE)."; exit 0; fi
        if h=$(find_master); then echo "Main node $MASTER_NODE is at $h"; else echo "Main node $MASTER_NODE was not found on Tailscale."; exit 1; fi ;;
  keep-local) need_root   # used once by the installer: favorites only on this node become extras
    resolve_list || { echo "No favorites list found."; exit 1; }
    [ -n "$CUR" ] || { echo "This node has no list yet."; exit 0; }
    list=$CUR
    h=$(find_master) || { echo "Could not reach main node $MASTER_NODE."; exit 1; }
    dir=$(mktemp -d); fetch "$h/favorites-sync/favorites.ini" 20 > "$dir/m.ini" || { rm -rf "$dir"; echo "Could not download the main node's list."; exit 1; }
    only=$(pairs "$list" "$EXSEC" | awk -F'\t' 'NR==FNR { k[$1] = 1; next } !($1 in k)' <(keys "$dir/m.ini") -)
    rm -rf "$dir"
    [ -n "$only" ] || { echo "Nothing to keep: every favorite here is on the main node."; exit 0; }
    mkdir -p "$(dirname "$EXTRAS")"
    [ -f "$EXTRAS" ] || printf '; Extra favorites for this node only (kept after every sync)\n' > "$EXTRAS"
    n=0
    while IFS=$'\t' read -r k l c; do
      pairs "$EXTRAS" | cut -f1 | grep -qxF "$k" && continue
      printf '\n%s\n%s\n' "$l" "$(sed -E "s/(rpt[[:space:]]+(cmd|fun)[[:space:]]+)$THIS_NODE([^0-9]|$)/\1%node%\3/g" <<<"$c")" >> "$EXTRAS"; n=$((n + 1))
    done <<<"$only"
    echo "Kept $n favorite(s) of this node as extras (in $EXTRAS)." ;;
  status)
    echo "ASL3 Favorites Sync $VERSION"
    echo "This node:   ${THIS_NODE:-not set}"
    echo "Main node:   ${MASTER_NODE:-not set}$([ "$THIS_NODE" = "$MASTER_NODE" ] && echo ' (this one)')"
    [ -n "$MASTER_HOST" ] && echo "Main node address (typed): $MASTER_HOST"
    if resolve_list; then
      echo "List file:   $LIST"
      [ -n "$CUR" ] && [ "$CUR" != "$LIST" ] && echo "             (in use now: $CUR; the first sync makes $LIST)"
      [ -n "$CUR" ] && echo "Favorites:   $(count_favs "$CUR")"
    else echo "List file:   none found"; fi
    [ -f "$EXTRAS" ] && echo "Extras:      $(count_favs "$EXTRAS") (in $EXTRAS)"
    [ -f "$DATA/paused" ] && echo "PAUSED:      yes (sudo favorites-sync --resume to start again)"
    echo "Last run:    $(cat "$DATA/last-result" 2>/dev/null || echo never)"
    command -v systemctl >/dev/null && echo "Next run:    $(systemctl list-timers favorites-sync.timer --no-legend 2>/dev/null | awk '{print $1, $2, $3}')" ;;
  set-master) need_root
    [[ $ARG =~ ^[0-9]{3,7}$ ]] || { echo "Type the main node number after --set-master, for example: sudo favorites-sync --set-master 684972"; exit 1; }
    if grep -q '^MASTER_NODE=' "$CONF" 2>/dev/null; then sed -i "s/^MASTER_NODE=.*/MASTER_NODE=$ARG/" "$CONF"; else echo "MASTER_NODE=$ARG" >> "$CONF"; fi
    rm -f "$DATA/master-host" "$DATA/last-master-keys" "$DATA/last-written-keys" "$DATA/last-master-sha"
    MASTER_NODE=$ARG
    echo "Main node is now $ARG."
    do_sync 0 ;;
  pause) need_root; mkdir -p "$DATA"; : > "$DATA/paused"; echo "Paused. This node keeps its list as it is. Start again with: sudo favorites-sync --resume" ;;
  resume) need_root; rm -f "$DATA/paused"; echo "Copying from the main node again."; do_sync 0 ;;
  restore) need_root
    if [ -z "$ARG" ]; then
      echo "Backups (newest first):"; ls -1t "$BK" 2>/dev/null | sed 's/^/  /' || true
      echo "To put one back:  sudo favorites-sync --restore NAME"; exit 0
    fi
    f=$BK/$(basename "$ARG"); [ -f "$f" ] || { echo "No backup called $ARG"; exit 1; }
    case "$f" in */descriptions-*) t=$SWP/favorites-desc.txt ;; *) resolve_list || { echo "No list file found."; exit 1; }; t=$LIST ;; esac
    backup "$t" before-restore
    put_in_place "$f" "$t" && mkdir -p "$DATA" && : > "$DATA/paused"
    rm -f "$DATA/last-master-keys" "$DATA/last-written-keys" "$DATA/last-master-sha"   # so --resume does not take the old favorites for ones added by hand
    echo "Put back $f into $t."
    echo "Copying is now PAUSED so it is not overwritten. Start again with: sudo favorites-sync --resume" ;;
esac
