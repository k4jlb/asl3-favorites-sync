#!/bin/bash
# Runs the sync program for a fake main node and a fake other node in a temp folder,
# with the main node's shared folder served on 127.0.0.1. Changes nothing on the machine.
#   bash tests/test-sync.sh
set -u
cd "$(dirname "$0")/.."
T=$(mktemp -d)
BIN=$T/favorites-sync; sed 's/@VERSION@/test/' src/favorites-sync.sh > "$BIN"
M=$T/master; F=$T/follower
PORT=$((18000 + RANDOM % 2000))
fail=0
ok()  { echo "  ok   $*"; }
bad() { echo "  FAIL $*"; fail=1; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

mkapp() {   # $1 root: a fake AllScan + StumpyWare
  mkdir -p "$1/var/www/html/allscan/api" "$1/var/www/html/allscan/include" "$1/var/www/html/favorites-sync" "$1/var/lib/connect-lookup/panel" "$1/etc"
  touch "$1/var/www/html/allscan/api/index.php" "$1/var/www/html/allscan/include/viewUtils.php"
  echo "/var/www/html/allscan/favorites.ini" > "$1/var/lib/connect-lookup/panel/favorites-file.txt"
}
mkapp "$M"; mkapp "$F"
cat > "$M/var/www/html/allscan/favorites.ini" <<'INI'
[general]
label[] = "East Coast Reflector 27339"
cmd[] = "rpt cmd %node% ilink 3 27339"
label[] = "K4JDR Raleigh 42235"
cmd[] = "rpt cmd 684972 ilink 3 42235"
label[] = "Disconnect all"
cmd[] = "rpt cmd %node% ilink 6 0"
INI
printf '27339|Big reflector\n' > "$M/var/lib/connect-lookup/panel/favorites-desc.txt"
cat > "$F/var/www/html/allscan/favorites.ini" <<'INI'
[general]
label[] = "Old one 11111"
cmd[] = "rpt cmd %node% ilink 3 11111"
INI
printf '11111|old desc\n27339|follower desc\n' > "$F/var/lib/connect-lookup/panel/favorites-desc.txt"
printf 'MASTER_NODE=684972\nTHIS_NODE=684972\n' > "$M/etc/favorites-sync.conf"
printf 'MASTER_NODE=684972\nTHIS_NODE=684973\nKEEP_LOCAL_ADDS=yes\nMASTER_HOST=\n' > "$F/etc/favorites-sync.conf"

( cd "$M/var/www/html" && exec python3 -m http.server "$PORT" --bind 127.0.0.1 >/dev/null 2>&1 ) & SRV=$!
trap 'kill $SRV 2>/dev/null; rm -rf "$T"' EXIT
sleep 1
export FS_TEST_PEERS="127.0.0.1:1 127.0.0.1:$PORT"
mrun() { FS_ROOT=$M bash "$BIN" "$@"; }
frun() { FS_ROOT=$F bash "$BIN" "$@"; }
FL=$F/var/www/html/allscan/favorites.ini

echo "1. main node shares its list"
mrun >/dev/null
check "info.json says node 684972" 'grep -q "\"node\":\"684972\"" "$M/var/www/html/favorites-sync/info.json"'
check "descriptions shared" '[ -f "$M/var/www/html/favorites-sync/descriptions.txt" ]'
check "main node list not changed" 'grep -q "rpt cmd 684972 ilink 3 42235" "$M/var/www/html/allscan/favorites.ini"'

echo "2. preview changes nothing"
before=$(cat "$FL")
out=$(frun --preview)
check "preview lists the node-only favorite" 'grep -q "Old one 11111" <<<"$out"'
check "list untouched by preview" '[ "$(cat "$FL")" = "$before" ]'

echo "3. keep-local, then first sync"
frun --keep-local >/dev/null
check "11111 put in extras" 'grep -q "ilink 3 11111" "$F/etc/favorites-sync/extras.ini"'
frun >/dev/null
check "follower has 27339" 'grep -q "ilink 3 27339" "$FL"'
check "main node number became %node%" 'grep -q "rpt cmd %node% ilink 3 42235" "$FL" && ! grep -q "684972" "$FL"'
check "extras section at the end with 11111" 'sed -n "/\[favorites-sync-extras\]/,\$p" "$FL" | grep -q 11111'
check "backup made" 'ls "$F/var/lib/favorites-sync/backups/"favorites-*.bak >/dev/null 2>&1'
check "php reads the new list" 'php -r "exit(parse_ini_file(\$argv[1], true) === false ? 1 : 0);" "$FL"'
check "desc: main wins for 27339" 'grep -qx "27339|Big reflector" "$F/var/lib/connect-lookup/panel/favorites-desc.txt"'
check "desc: local 11111 kept" 'grep -qx "11111|old desc" "$F/var/lib/connect-lookup/panel/favorites-desc.txt"'
check "follower publishes without extras" '! grep -q 11111 "$F/var/www/html/favorites-sync/favorites.ini"'

echo "4. second sync changes nothing"
n1=$(ls "$F/var/lib/favorites-sync/backups" | wc -l)
out=$(frun)
check "says already matches" 'grep -q "Already matches" <<<"$out"'
check "only info.json was read (list not downloaded)" 'grep -q "Nothing downloaded" <<<"$out"'
check "no new backup" '[ "$(ls "$F/var/lib/favorites-sync/backups" | wc -l)" = "$n1" ]'

echo "5. favorite added by hand on the follower is kept"
printf 'label[] = "Added here 22222"\ncmd[] = "rpt cmd %%node%% ilink 3 22222"\n' >> "$FL"
frun >/dev/null
check "22222 still in list" 'grep -q "ilink 3 22222" "$FL"'
check "22222 now in extras" 'grep -q "ilink 3 22222" "$F/etc/favorites-sync/extras.ini"'

echo "6. main node adds and deletes"
sed -i '/East Coast/,+1d' "$M/var/www/html/allscan/favorites.ini"
printf 'label[] = "New hub 33333"\ncmd[] = "rpt cmd %%node%% ilink 3 33333"\n' >> "$M/var/www/html/allscan/favorites.ini"
mrun >/dev/null; frun >/dev/null
check "33333 arrived" 'grep -q "ilink 3 33333" "$FL"'
check "27339 removed (deleted on main)" '! grep -q "ilink 3 27339" "$FL"'
check "extras still there" 'grep -q 22222 "$FL" && grep -q 11111 "$FL"'

echo "6b. an extra deleted by hand is not put back"
sed -i '/Added here 22222/,+1d' "$FL"
frun >/dev/null
check "22222 gone from list" '! grep -q 22222 "$FL"'
check "22222 gone from extras" '! grep -q 22222 "$F/etc/favorites-sync/extras.ini"'
check "11111 still kept" 'grep -q 11111 "$FL" && grep -q 11111 "$F/etc/favorites-sync/extras.ini"'
check "main-node favorite deleted here comes back" 'sed -i "/New hub 33333/,+1d" "$FL"; frun >/dev/null; grep -q 33333 "$FL"'

echo "7. main node unreachable: list kept"
before=$(cat "$FL")
rm -f "$F/var/lib/favorites-sync/master-host"; out=$(FS_TEST_PEERS="127.0.0.1:1" FS_ROOT=$F bash "$BIN" 2>&1)
check "message says kept" 'grep -q "Kept the current list" <<<"$out"'
check "list unchanged" '[ "$(cat "$FL")" = "$before" ]'

echo "8. empty main list is refused"
cp "$M/var/www/html/allscan/favorites.ini" "$T/m.bak"
printf '[general]\n' > "$M/var/www/html/allscan/favorites.ini"; mrun >/dev/null
before=$(cat "$FL")
out=$(frun 2>&1)
check "refused" 'grep -q "empty" <<<"$out" && [ "$(cat "$FL")" = "$before" ]'
cp "$T/m.bak" "$M/var/www/html/allscan/favorites.ini"; mrun >/dev/null

echo "9. half download is refused"
echo 'label[] = "x"' >> "$M/var/www/html/favorites-sync/favorites.ini"   # file no longer matches its sha256
sed -i 's/"sha256":"[0-9a-f]*"/"sha256":"0000"/' "$M/var/www/html/favorites-sync/info.json"   # and info.json says it changed
out=$(frun 2>&1)
check "refused" 'grep -q "did not download whole" <<<"$out"'
mrun >/dev/null; rm -f "$M/var/www/html/favorites-sync/info.json"; mrun >/dev/null

echo "10. pause, restore, resume"
frun --pause >/dev/null
check "paused" '[ -f "$F/var/lib/favorites-sync/paused" ] && grep -q Paused <<<"$(frun)"'
b=$(ls -1 "$F/var/lib/favorites-sync/backups" | grep ^favorites- | sort | head -1)
frun --restore "$b" >/dev/null
check "oldest backup is back (has Old one 11111 only)" 'grep -q 11111 "$FL" && ! grep -q 33333 "$FL"'
frun --resume >/dev/null
check "resumed and synced" 'grep -q 33333 "$FL" && [ ! -f "$F/var/lib/favorites-sync/paused" ]'

echo "11. change main node"
out=$(frun --set-master 684999 2>&1)
check "not found, kept" 'grep -q "Could not reach main node 684999" <<<"$out" && grep -q 33333 "$FL"'
frun --set-master 684972 >/dev/null

echo "12. StumpyWare only (no AllScan)"
S=$T/swonly; mkdir -p "$S/var/lib/connect-lookup/panel" "$S/etc" "$S/var/www/html"
printf 'MASTER_NODE=684972\nTHIS_NODE=684974\n' > "$S/etc/favorites-sync.conf"
FS_ROOT=$S bash "$BIN" >/dev/null
check "panel list made" 'grep -q 33333 "$S/var/lib/connect-lookup/panel/favorites.ini"'

echo "12b. list in AllScan's sample file (edited by the owner), StumpyWare pointing at it"
X=$T/sample; mkapp "$X"
printf '[general]\nlabel[] = "Mine 44444"\ncmd[] = "rpt cmd %%node%% ilink 3 44444"\n' > "$X/var/www/html/allscan/favorites-Sample.ini"
echo "/var/www/html/allscan/favorites-Sample.ini" > "$X/var/lib/connect-lookup/panel/favorites-file.txt"
printf 'MASTER_NODE=684972\nTHIS_NODE=684973\n' > "$X/etc/favorites-sync.conf"
xs=$(cat "$X/var/www/html/allscan/favorites-Sample.ini")
out=$(FS_ROOT=$X bash "$BIN" --status)
check "status names favorites.ini and the sample in use" 'grep -q "List file:   $X/var/www/html/allscan/favorites.ini" <<<"$out" && grep -q "in use now: .*favorites-Sample.ini" <<<"$out"'
out=$(FS_ROOT=$X bash "$BIN" --preview)
check "preview lists 44444 from the sample" 'grep -q "Mine 44444" <<<"$out"'
FS_ROOT=$X bash "$BIN" --keep-local >/dev/null
FS_ROOT=$X bash "$BIN" >/dev/null
check "favorites.ini made with main list + 44444" 'grep -q 33333 "$X/var/www/html/allscan/favorites.ini" && grep -q 44444 "$X/var/www/html/allscan/favorites.ini"'
check "sample file not touched" '[ "$(cat "$X/var/www/html/allscan/favorites-Sample.ini")" = "$xs" ]'
check "StumpyWare pointer moved to favorites.ini" 'grep -qx "/var/www/html/allscan/favorites.ini" "$X/var/lib/connect-lookup/panel/favorites-file.txt"'
check "second run matches" 'FS_ROOT=$X bash "$BIN" | grep -q "Already matches"'
U=$T/untouched; mkapp "$U"; rm -f "$U/var/lib/connect-lookup/panel/favorites-file.txt"
{ printf '[general]\nlabel[] = " === SELECT ==="\ncmd[] = " "\n'; for i in $(seq 1 25); do printf 'label[] = "S %s"\ncmd[] = "rpt cmd %%node%% ilink 3 5%04d"\n' $i $i; done; } > "$U/var/www/html/allscan/favorites-Sample.ini"
printf 'MASTER_NODE=684972\nTHIS_NODE=684971\n' > "$U/etc/favorites-sync.conf"
check "untouched sample counts as no list" 'FS_ROOT=$U bash "$BIN" --preview | grep -q "not there yet" && ! FS_ROOT=$U bash "$BIN" --preview | grep -q "S 1"'

echo "12c. main node whose Apache sends http to https (self-signed certificate)"
if command -v openssl >/dev/null; then
  openssl req -x509 -newkey rsa:2048 -nodes -keyout "$T/k.pem" -out "$T/c.pem" -days 1 -subj "/CN=vm1585.example" >/dev/null 2>&1
  HP=$((PORT + 1)); SP=$((PORT + 2))
  python3 -I tests/https-redirect-server.py "$M/var/www/html" $HP $SP "$T/c.pem" "$T/k.pem" & SRV2=$!
  sleep 1
  H=$T/httpsfollower; mkapp "$H"
  printf '[general]\nlabel[] = "x 11111"\ncmd[] = "rpt cmd %%node%% ilink 3 11111"\n' > "$H/var/www/html/allscan/favorites.ini"
  printf 'MASTER_NODE=684972\nTHIS_NODE=684971\n' > "$H/etc/favorites-sync.conf"
  out=$(FS_TEST_PEERS="127.0.0.1:$HP" FS_ROOT=$H bash "$BIN" 2>&1)
  check "followed the redirect and copied the list" 'grep -q "Copied main node" <<<"$out" && grep -q 33333 "$H/var/www/html/allscan/favorites.ini"'
  kill $SRV2 2>/dev/null
else echo "  (skipped: no openssl)"; fi

echo "13. status works"
check "status" 'frun --status | grep -q "Main node:   684972"'

[ $fail = 0 ] && echo "ALL PASSED" || { echo "SOME FAILED"; exit 1; }
