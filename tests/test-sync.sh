#!/bin/bash
# Runs the sync program for a fake main node and two fake other nodes in a temp folder.
# Each node's shared folder is served on 127.0.0.1. Changes nothing on the machine.
#   bash tests/test-sync.sh
set -u
cd "$(dirname "$0")/.." || exit 1
T=$(mktemp -d)
BIN=$T/favorites-sync; sed 's/@VERSION@/test/' src/favorites-sync.sh > "$BIN"
M=$T/main; A=$T/nodeA; B=$T/nodeB
PORT=$((18000 + RANDOM % 2000)); PA=$((PORT + 10)); PB=$((PORT + 11))
fail=0; PIDS=""
ok()  { echo "  ok   $*"; }
bad() { echo "  FAIL $*"; fail=1; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
trap 'kill $PIDS 2>/dev/null' EXIT; echo "T=$T"

mkapp() {   # $1 root: a fake AllScan + StumpyWare node
  mkdir -p "$1/var/www/html/allscan/api" "$1/var/www/html/allscan/include" "$1/var/www/html/favorites-sync" "$1/var/lib/connect-lookup/panel" "$1/etc"
  touch "$1/var/www/html/allscan/api/index.php" "$1/var/www/html/allscan/include/viewUtils.php"
  echo "/var/www/html/allscan/favorites.ini" > "$1/var/lib/connect-lookup/panel/favorites-file.txt"
}
serve() { ( cd "$1/var/www/html" && exec python3 -m http.server "$2" --bind 127.0.0.1 >/dev/null 2>&1 ) & PIDS="$PIDS $!"; }
mkapp "$M"; mkapp "$A"; mkapp "$B"
cat > "$M/var/www/html/allscan/favorites.ini" <<'INI'
[general]
label[] = " === SELECT ==="
cmd[] = " "
label[] = "East Coast Reflector 27339"
cmd[] = "rpt cmd %node% ilink 3 27339"
label[] = "K4JDR Raleigh 42235"
cmd[] = "rpt cmd 684972 ilink 3 42235"
label[] = "Disconnect all"
cmd[] = "rpt cmd %node% ilink 6 0"
INI
printf '27339|Big reflector\n' > "$M/var/lib/connect-lookup/panel/favorites-desc.txt"
printf '[general]\nlabel[] = "Old one 11111"\ncmd[] = "rpt cmd %%node%% ilink 3 11111"\n' > "$A/var/www/html/allscan/favorites.ini"
printf '11111|old desc\n27339|A desc\n' > "$A/var/lib/connect-lookup/panel/favorites-desc.txt"
printf '[general]\nlabel[] = "B only 22222"\ncmd[] = "rpt cmd %%node%% ilink 3 22222"\n' > "$B/var/www/html/allscan/favorites.ini"
printf 'MASTER_NODE=684972\nTHIS_NODE=684972\n' > "$M/etc/favorites-sync.conf"
printf 'MASTER_NODE=684972\nTHIS_NODE=684973\n' > "$A/etc/favorites-sync.conf"
printf 'MASTER_NODE=684972\nTHIS_NODE=684971\n' > "$B/etc/favorites-sync.conf"
serve "$M" $PORT; serve "$A" $PA; serve "$B" $PB
sleep 1
mrun() { FS_TEST_PEERS="127.0.0.1:1 127.0.0.1:$PA 127.0.0.1:$PB" FS_ROOT=$M bash "$BIN" "$@"; }
arun() { FS_TEST_PEERS="127.0.0.1:1 127.0.0.1:$PORT" FS_ROOT=$A bash "$BIN" "$@"; }
brun() { FS_TEST_PEERS="127.0.0.1:$PORT" FS_ROOT=$B bash "$BIN" "$@"; }
ML=$M/var/www/html/allscan/favorites.ini; AL=$A/var/www/html/allscan/favorites.ini; BL=$B/var/www/html/allscan/favorites.ini
addfav() { printf 'label[] = "%s"\ncmd[] = "rpt cmd %%node%% ilink 3 %s"\n' "$2" "$3" >> "$1"; }
delfav() { sed -i "/ $2\"\$/{N;d}" "$1"; }   # deletes the label line ending in the node number and the cmd line after it

echo "1. main node shares its list"
mrun >/dev/null
check "info.json names node and main" 'grep -q "\"node\":\"684972\",\"main\":\"684972\"" "$M/var/www/html/favorites-sync/info.json"'
check "main node list not changed" 'grep -q "rpt cmd 684972 ilink 3 42235" "$ML"'

echo "2. preview changes nothing"
before=$(cat "$AL"); out=$(arun --preview)
check "preview lists the node-only favorite" 'grep -q "Old one 11111" <<<"$out"'
check "list untouched by preview" '[ "$(cat "$AL")" = "$before" ]'

echo "3. joining: the main node's list replaces the node's list"
arun >/dev/null; brun >/dev/null
check "A has 27339 and not 11111" 'grep -q "ilink 3 27339" "$AL" && ! grep -q 11111 "$AL"'
check "main number became %node%" 'grep -q "rpt cmd %node% ilink 3 42235" "$AL" && ! grep -q 684972 "$AL"'
check "B has 27339 and not 22222" 'grep -q "ilink 3 27339" "$BL" && ! grep -q 22222 "$BL"'
check "backup made" 'ls "$A/var/lib/favorites-sync/backups/"favorites-*.bak >/dev/null 2>&1'
check "php reads the new list" 'php -r "exit(parse_ini_file(\$argv[1], true) === false ? 1 : 0);" "$AL"'
check "desc: main wins for 27339, local 11111 kept" 'grep -qx "27339|Big reflector" "$A/var/lib/connect-lookup/panel/favorites-desc.txt" && grep -qx "11111|old desc" "$A/var/lib/connect-lookup/panel/favorites-desc.txt"'

echo "4. idle sync downloads nothing"
out=$(arun)
check "only info.json read" 'grep -q "Nothing downloaded" <<<"$out"'

echo "5. a favorite added on node A reaches every node"
addfav "$AL" "Added on A 33333" 33333
out=$(arun); check "A sends 1 change" 'grep -q "1 change(s) made here are being sent" <<<"$out" && grep -q 33333 "$AL"'
out=$(mrun); check "main takes it in" 'grep -q "Took in 1 change" <<<"$out" && grep -q "ilink 3 33333" "$ML"'
arun >/dev/null; check "A: change done (nothing waiting)" '[ ! -s "$A/var/lib/favorites-sync/outbox.txt" ]'
brun >/dev/null; check "B has it" 'grep -q "ilink 3 33333" "$BL"'
out=$(mrun); check "main does not take it twice" '! grep -q "Took in" <<<"$out" && [ "$(grep -c "ilink 3 33333" "$ML")" = 1 ]'

echo "6. a favorite deleted on node B is deleted everywhere and stays deleted"
delfav "$BL" 27339
brun >/dev/null; mrun >/dev/null; arun >/dev/null; brun >/dev/null
check "gone on main, A and B" '! grep -q 27339 "$ML" && ! grep -q 27339 "$AL" && ! grep -q 27339 "$BL"'
arun >/dev/null; mrun >/dev/null; brun >/dev/null
check "still gone after more syncs" '! grep -q 27339 "$ML" && ! grep -q 27339 "$AL" && ! grep -q 27339 "$BL"'

echo "7. a favorite renamed on the main node: new name everywhere"
sed -i 's/K4JDR Raleigh 42235/K4JDR Raleigh NC 42235/' "$ML"
mrun >/dev/null; arun >/dev/null; brun >/dev/null
check "A and B have the new name" 'grep -q "Raleigh NC" "$AL" && grep -q "Raleigh NC" "$BL"'
out=$(mrun); check "main did not get it back as a change" '! grep -q "Took in" <<<"$out"'

echo "8. same favorite changed on A and on the main node: the main node wins"
sed -i 's/Added on A 33333/A name 33333/' "$AL"; arun >/dev/null
sed -i 's/Added on A 33333/Main name 33333/' "$ML"
out=$(mrun); check "main says it did not take A's change" 'grep -q "main node wins" <<<"$out" && grep -q "Main name 33333" "$ML"'
arun >/dev/null; brun >/dev/null
check "A and B show the main node's name" 'grep -q "Main name 33333" "$AL" && grep -q "Main name 33333" "$BL" && [ ! -s "$A/var/lib/favorites-sync/outbox.txt" ]'

echo "9. extras: on node A only"
mkdir -p "$A/etc/favorites-sync"; printf 'label[] = "A extra 44444"\ncmd[] = "rpt cmd %%node%% ilink 3 44444"\n' >> "$A/etc/favorites-sync/extras.ini"
arun >/dev/null; mrun >/dev/null; brun >/dev/null
check "A has it at the end" 'sed -n "/\[favorites-sync-extras\]/,\$p" "$AL" | grep -q 44444'
check "main and B do not" '! grep -q 44444 "$ML" && ! grep -q 44444 "$BL"'
check "not published by A" '! grep -q 44444 "$A/var/www/html/favorites-sync/favorites.ini"'
delfav "$AL" 44444; arun >/dev/null
check "extra deleted by hand stays deleted" '! grep -q 44444 "$AL" && ! grep -q 44444 "$A/etc/favorites-sync/extras.ini"'

echo "10. main node out of reach: changes wait, then spread"
addfav "$BL" "Added while main down 55555" 55555
rm -f "$B/var/lib/favorites-sync/master-host"
out=$(FS_TEST_PEERS="127.0.0.1:1" FS_ROOT=$B bash "$BIN" 2>&1)
check "B keeps its list and says it will send" 'grep -q "will be sent when it is back" <<<"$out" && grep -q 55555 "$BL"'
mrun >/dev/null; arun >/dev/null
check "after main is back: A has it" 'grep -q 55555 "$AL" && grep -q 55555 "$ML"'

echo "11. empty main list is refused"
cp "$ML" "$T/m.bak"
before=$(cat "$AL")
printf '[general]\n\n' > "$M/var/www/html/favorites-sync/favorites.ini"
sed -i "s/\"sha256\":\"[0-9a-f]*\"/\"sha256\":\"$(sha256sum < "$M/var/www/html/favorites-sync/favorites.ini" | cut -d' ' -f1)\"/" "$M/var/www/html/favorites-sync/info.json"
out=$(arun 2>&1)
check "refused and A unchanged" 'grep -q "empty" <<<"$out" && [ "$(cat "$AL")" = "$before" ]'
rm -f "$M/var/www/html/favorites-sync/info.json"; mrun >/dev/null

echo "12. half download is refused"
echo 'label[] = "x"' >> "$M/var/www/html/favorites-sync/favorites.ini"
sed -i 's/"sha256":"[0-9a-f]*"/"sha256":"0000"/' "$M/var/www/html/favorites-sync/info.json"
out=$(arun 2>&1); check "refused" 'grep -q "did not download whole" <<<"$out"'
rm -f "$M/var/www/html/favorites-sync/info.json" "$M/var/www/html/favorites-sync/favorites.ini"; mrun >/dev/null; arun >/dev/null

echo "13. restore an old list on the main node, then resume: it spreads"
b=$(ls -1 "$M/var/lib/favorites-sync/backups" | grep ^favorites- | sort | head -1)
mrun --restore "$b" >/dev/null
check "paused after restore" '[ -f "$M/var/lib/favorites-sync/paused" ]'
mrun --resume >/dev/null; arun >/dev/null
check "A has the restored list (27339 back, 33333 gone)" 'grep -q 27339 "$AL" && ! grep -q 33333 "$AL"'

echo "14. pause"
arun --pause >/dev/null
check "paused message" 'arun | grep -q Paused'
arun --resume >/dev/null

echo "15. change main node"
out=$(arun --set-master 684999 2>&1)
check "not found, kept" 'grep -q "Could not reach main node 684999" <<<"$out" && grep -q 27339 "$AL"'
arun --set-master 684972 >/dev/null
check "back on 684972" 'arun --status | grep -q "Main node:   684972"'

echo "16. StumpyWare only (no AllScan)"
S=$T/swonly; mkdir -p "$S/var/lib/connect-lookup/panel" "$S/etc" "$S/var/www/html"
printf 'MASTER_NODE=684972\nTHIS_NODE=684974\n' > "$S/etc/favorites-sync.conf"
FS_TEST_PEERS="127.0.0.1:$PORT" FS_ROOT=$S bash "$BIN" >/dev/null
check "panel list made" 'grep -q 27339 "$S/var/lib/connect-lookup/panel/favorites.ini"'

echo "17. list in AllScan's sample file (edited by the owner), StumpyWare pointing at it"
X=$T/sample; mkapp "$X"
printf '[general]\nlabel[] = "Mine 66666"\ncmd[] = "rpt cmd %%node%% ilink 3 66666"\n' > "$X/var/www/html/allscan/favorites-Sample.ini"
echo "/var/www/html/allscan/favorites-Sample.ini" > "$X/var/lib/connect-lookup/panel/favorites-file.txt"
printf 'MASTER_NODE=684972\nTHIS_NODE=684975\n' > "$X/etc/favorites-sync.conf"
xs=$(cat "$X/var/www/html/allscan/favorites-Sample.ini")
xrun() { FS_TEST_PEERS="127.0.0.1:$PORT" FS_ROOT=$X bash "$BIN" "$@"; }
out=$(xrun --status)
check "status names favorites.ini and the sample in use" 'grep -q "List file:   $X/var/www/html/allscan/favorites.ini" <<<"$out" && grep -q "in use now: .*favorites-Sample.ini" <<<"$out"'
check "preview lists 66666 from the sample" 'xrun --preview | grep -q "Mine 66666"'
xrun --keep-mine >/dev/null; xrun >/dev/null
check "favorites.ini made with main list + kept 66666" 'grep -q 27339 "$X/var/www/html/allscan/favorites.ini" && grep -q 66666 "$X/var/www/html/allscan/favorites.ini"'
check "sample file not touched" '[ "$(cat "$X/var/www/html/allscan/favorites-Sample.ini")" = "$xs" ]'
check "StumpyWare pointer moved to favorites.ini" 'grep -qx "/var/www/html/allscan/favorites.ini" "$X/var/lib/connect-lookup/panel/favorites-file.txt"'
check "kept extra is not sent to the main node" '[ ! -s "$X/var/lib/favorites-sync/outbox.txt" ] && xrun | grep -q "Nothing downloaded"'
U=$T/untouched; mkapp "$U"; rm -f "$U/var/lib/connect-lookup/panel/favorites-file.txt"
{ printf '[general]\nlabel[] = " === SELECT ==="\ncmd[] = " "\n'; for i in $(seq 1 25); do printf 'label[] = "S %s"\ncmd[] = "rpt cmd %%node%% ilink 3 5%04d"\n' "$i" "$i"; done; } > "$U/var/www/html/allscan/favorites-Sample.ini"
printf 'MASTER_NODE=684972\nTHIS_NODE=684976\n' > "$U/etc/favorites-sync.conf"
check "untouched sample counts as no list" 'FS_TEST_PEERS="127.0.0.1:$PORT" FS_ROOT=$U bash "$BIN" --preview | grep -q "not there yet"'

echo "18. main node whose Apache sends http to https (self-signed certificate)"
if command -v openssl >/dev/null; then
  openssl req -x509 -newkey rsa:2048 -nodes -keyout "$T/k.pem" -out "$T/c.pem" -days 1 -subj "/CN=vm1585.example" >/dev/null 2>&1
  HP=$((PORT + 1)); SP=$((PORT + 2))
  python3 -I tests/https-redirect-server.py "$M/var/www/html" $HP $SP "$T/c.pem" "$T/k.pem" & PIDS="$PIDS $!"
  sleep 1
  H=$T/httpsnode; mkapp "$H"
  printf '[general]\nlabel[] = "x 11111"\ncmd[] = "rpt cmd %%node%% ilink 3 11111"\n' > "$H/var/www/html/allscan/favorites.ini"
  printf 'MASTER_NODE=684972\nTHIS_NODE=684977\n' > "$H/etc/favorites-sync.conf"
  out=$(FS_TEST_PEERS="127.0.0.1:$HP" FS_ROOT=$H bash "$BIN" 2>&1)
  check "followed the redirect and copied the list" 'grep -q "Updated from main node" <<<"$out" && grep -q 27339 "$H/var/www/html/allscan/favorites.ini"'
else echo "  (skipped: no openssl)"; fi

echo "19. status works"
check "main status lists the other nodes" 'mrun --status | grep -q "Other nodes: .*684973"'
check "node status" 'arun --status | grep -q "Waiting:     0"'

echo "20. how-often setting keeps the 2-minute start (else the daily check never runs)"
arun --every daily >/dev/null
EV=$A/etc/systemd/system/favorites-sync.timer.d/every.conf
dropin_ok() {   # after the wiping empty line, the 2-minute times must be listed again
  awk '/^OnUnitActiveSec=$/ {w=1} w && /^OnBootSec=2min$/ {b=1} w && /^OnActiveSec=2min$/ {a=1} END {exit !(w && a && b)}' "$1"
}
check "--every daily: OnBootSec and OnActiveSec kept" 'dropin_ok "$EV" && grep -qx "OnUnitActiveSec=1d" "$EV"'
check "--every daily: status says once a day" 'arun --status | grep -q "once a day"'
arun --every hourly >/dev/null
check "--every hourly: OnBootSec and OnActiveSec kept" 'dropin_ok "$EV" && grep -qx "OnUnitActiveSec=1h" "$EV"'
I=$T/inst-every.conf
sed -n "s/^  printf '\\(# favorites-sync-installer-v1.*OnUnitActiveSec=1d\\\\n\\)' > \"\$TIMERD\/every.conf\"$/\\1/p" install-favorites-sync.sh | head -1 > "$T/fmt"
printf "$(cat "$T/fmt")" > "$I"
check "installer daily setting: OnBootSec and OnActiveSec kept" 'dropin_ok "$I" && grep -qx "OnUnitActiveSec=1d" "$I"'

echo "21. newer version notice (read once a day from a fake GitHub; tests never go online)"
VB=$T/favorites-sync-ver; sed 's/@VERSION@/0.2.3/' src/favorites-sync.sh > "$VB"
echo 0.2.4 > "$T/GHVERSION"
vrun() { FS_VER_URL="file://$T/GHVERSION" FS_TEST_PEERS="127.0.0.1:$PORT" FS_ROOT=$B bash "$VB" "$@"; }
out=$(vrun --now 2>&1)
check "sync saves the newest version" '[ "$(cat "$B/var/lib/favorites-sync/latest-version")" = 0.2.4 ]'
check "sync says newer version" 'grep -q "NEWER VERSION: ASL3 Favorites Sync 0.2.4 is on GitHub (this node has 0.2.3)" <<<"$out" && grep -q "#update" <<<"$out"'
check "status shows it right under the version line" 'vrun --status | sed -n 2p | grep -q "NEWER VERSION"'
check "written to the log once" '[ "$(grep -c "Newer version available" "$B/var/log/favorites-sync.log")" = 1 ]'
echo 0.2.5 > "$T/GHVERSION"; vrun --now >/dev/null 2>&1
check "not asked again the same day" '[ "$(cat "$B/var/lib/favorites-sync/latest-version")" = 0.2.4 ]'
touch -d "-2 days" "$B/var/lib/favorites-sync/latest-version.checked"; echo "<html>9.9" > "$T/GHVERSION"; vrun --now >/dev/null 2>&1
check "odd answer ignored, old one kept" '[ "$(cat "$B/var/lib/favorites-sync/latest-version")" = 0.2.4 ]'
touch -d "-2 days" "$B/var/lib/favorites-sync/latest-version.checked"; rm -f "$T/GHVERSION"; vrun --now >/dev/null 2>&1
check "GitHub not reachable: old answer kept, sync still fine" '[ "$(cat "$B/var/lib/favorites-sync/latest-version")" = 0.2.4 ]'
check "timer run prints nothing about it" '[ -z "$(vrun --timer 2>&1)" ]'
echo 0.2.3 > "$B/var/lib/favorites-sync/latest-version"
check "same version: no notice" '! vrun --status | grep -q NEWER'
echo 0.2.9 > "$B/var/lib/favorites-sync/latest-version"; echo "UPDATE_CHECK=off" >> "$B/etc/favorites-sync.conf"; vrun --now >/dev/null 2>&1
check "UPDATE_CHECK=off: notice removed" '! vrun --status | grep -q NEWER && [ ! -e "$B/var/lib/favorites-sync/latest-version" ]'
sed -i '/^UPDATE_CHECK=/d' "$B/etc/favorites-sync.conf"
brun --now >/dev/null 2>&1
check "tests without FS_VER_URL never go online" '[ ! -e "$B/var/lib/favorites-sync/latest-version" ] && [ ! -e "$B/var/lib/favorites-sync/latest-version.checked" ]'

# ---- 0.2.5: each of these starts with fresh nodes ----
NP=$((PORT + 100))
fresh() {   # main node with 6 favorites, nodes A and B in step with it ($1 = the program to start with)
  local x; NP=$((NP + 3)); T2=$(mktemp -d "$T/fXXXX"); M=$T2/m; A=$T2/a; B=$T2/b
  PORT=$NP; PA=$((NP + 1)); PB=$((NP + 2))
  mkapp "$M"; mkapp "$A"; mkapp "$B"
  ML=$M/var/www/html/allscan/favorites.ini; AL=$A/var/www/html/allscan/favorites.ini; BL=$B/var/www/html/allscan/favorites.ini
  echo '[general]' > "$ML"; for x in 1 2 3 4 5 6; do addfav "$ML" "Fav 2000$x" "2000$x"; done
  for x in "$M 684972" "$A 684973" "$B 684971"; do printf 'MASTER_NODE=684972\nTHIS_NODE=%s\n' "${x##* }" > "${x% *}/etc/favorites-sync.conf"; done
  serve "$M" $PORT; serve "$A" $PA; serve "$B" $PB
  for x in $PORT $PA $PB; do for _ in $(seq 50); do curl -s -o /dev/null "http://127.0.0.1:$x/" && break; sleep 0.1; done; done
  mrun >/dev/null; arun >/dev/null; brun >/dev/null
}
aoff() { rm -f "$A/var/lib/favorites-sync/master-host"; FS_TEST_PEERS="127.0.0.1:1" FS_ROOT=$A bash "$BIN" "$@" 2>&1; }
favs() { grep -c ilink "$1"; }
same() { cmp -s "$ML" "$AL" && cmp -s "$ML" "$BL"; }

echo "22. a damaged list does not spread"
fresh; AK=$A/var/lib/favorites-sync
head -5 "$AL" > "$T/cut"; cp "$T/cut" "$AL"
out=$(arun); mrun >/dev/null; brun >/dev/null
check "cut short on A: stopped, main and B keep all 6" 'grep -q "STOPPED: 4 of 6" <<<"$out" && [ "$(favs "$ML")" = 6 ] && [ "$(favs "$BL")" = 6 ]'
check "status says so" 'arun --status | grep -q STOPPED'
arun --undo-deletes >/dev/null; check "--undo-deletes puts them back" '[ "$(favs "$AL")" = 6 ] && [ ! -e "$AK/held" ] && [ ! -s "$AK/outbox.txt" ]'
cp "$T/cut" "$AL"; arun >/dev/null; arun --allow-deletes >/dev/null; mrun >/dev/null; brun >/dev/null
check "--allow-deletes deletes them everywhere" '[ "$(favs "$ML")" = 2 ] && [ "$(favs "$BL")" = 2 ]'
fresh; : > "$ML"; out=$(mrun); arun >/dev/null
check "empty on the main node: stopped, A keeps all 6" 'grep -q "STOPPED: 6 of 6" <<<"$out" && [ "$(favs "$AL")" = 6 ]'
mrun --undo-deletes >/dev/null; check "main node: put back" '[ "$(favs "$ML")" = 6 ]'
delfav "$AL" 20001; delfav "$AL" 20002; arun >/dev/null; mrun >/dev/null
check "two deleted by hand is fine" '[ "$(favs "$ML")" = 4 ]'

echo "23. changes made while the main node is out of reach"
fresh
addfav "$AL" "New 33333" 33333; aoff >/dev/null; delfav "$AL" 33333; aoff >/dev/null; arun >/dev/null; mrun >/dev/null; arun >/dev/null
check "added, then deleted: stays deleted" '! grep -q 33333 "$ML" && ! grep -q 33333 "$AL"'
delfav "$AL" 20003; aoff >/dev/null; addfav "$AL" "Fav 20003" 20003; aoff >/dev/null; aoff >/dev/null
check "five checks, one change: counted once" 'arun --status | grep -q "Waiting:     1"'
mrun >/dev/null; arun >/dev/null; check "deleted, then added back: still there" 'grep -q 20003 "$ML" && grep -q 20003 "$AL"'
sed -i 's/Fav 20001/Old name 20001/' "$AL"; aoff >/dev/null; sleep 1.1
sed -i 's/Fav 20001/Newer name 20001/' "$ML"; mrun >/dev/null; sleep 1.1; aoff >/dev/null; mrun >/dev/null
check "a newer change on the main node wins" 'grep -q "Newer name" "$ML"'

echo "24. restore only puts back the right kind of file"
fresh; K=$A/var/lib/favorites-sync/backups; mkdir -p "$K"; before=$(cat "$AL")
echo /var/www/html/allscan/favorites.ini | tee "$K/stumpyware-pointer-1.bak" > "$K/before-restore-1.bak"
arun --restore stumpyware-pointer-1.bak >/dev/null; r1=$?; arun --restore before-restore-1.bak >/dev/null; r2=$?
check "refused, list as it was, not paused" '[ $r1 = 1 ] && [ $r2 = 1 ] && [ "$(cat "$AL")" = "$before" ] && [ ! -e "$A/var/lib/favorites-sync/paused" ]'
check "not in the list of backups" '! arun --restore | grep -q pointer'
D=$A/var/lib/connect-lookup/panel/favorites-desc.txt; echo "20001|now" > "$D"; echo "20001|old" > "$K/descriptions-1.bak"
arun --restore descriptions-1.bak >/dev/null; arun --restore "$(ls "$K" | grep descriptions-before-restore)" >/dev/null
check "a descriptions restore can be undone" 'grep -q "|now" "$D" && [ "$(cat "$AL")" = "$before" ]'
cp "$T/cut" "$K/favorites-1.bak"; mrun >/dev/null; arun --restore favorites-1.bak >/dev/null; arun --resume >/dev/null; mrun >/dev/null
check "a restored short list is taken as your choice" '[ "$(favs "$ML")" = 2 ]'
fresh; mkdir -p "$M/var/lib/favorites-sync/backups"; cp "$T/cut" "$M/var/lib/favorites-sync/backups/favorites-1.bak"
mrun --restore favorites-1.bak >/dev/null; mrun >/dev/null; arun >/dev/null
check "main node: not shared while paused" '[ "$(favs "$AL")" = 6 ]'

echo "25. options that are not understood do nothing"
fresh; addfav "$AL" "New 33333" 33333
for o in --uninstall --stauts status; do arun $o >/dev/null; check "$o: error, no sync" "[ $? = 2 ] && [ ! -s '$A/var/lib/favorites-sync/outbox.txt' ]"; done

echo "26. a favorite added while a sync is busy is kept"
fresh; mkdir -p "$T2/bin"
printf '#!/bin/bash\ncase "$*" in *favorites.ini*|*changes.txt*) sleep 1.5 ;; esac\nexec %s "$@"\n' "$(command -v curl)" > "$T2/bin/curl"; chmod +x "$T2/bin/curl"
addfav "$ML" "Z 77777" 77777; mrun >/dev/null
( PATH=$T2/bin:$PATH arun >/dev/null ) & w=$!; sleep 0.8; addfav "$AL" "Busy 99999" 99999; wait $w
( PATH=$T2/bin:$PATH mrun >/dev/null ) & w=$!; sleep 0.6; addfav "$ML" "Busy main 88888" 88888; wait $w
arun >/dev/null; mrun >/dev/null; arun >/dev/null; brun >/dev/null
check "both reach every node" 'same && grep -q 99999 "$BL" && grep -q 88888 "$BL"'

echo "27. a node's own number in a command becomes %node%"
fresh; printf 'label[] = "Hard 44444"\ncmd[] = "rpt cmd 684973 ilink 3 44444"\n' >> "$AL"
arun >/dev/null; mrun >/dev/null; arun >/dev/null; brun >/dev/null
check "main and B: %node%" 'same && grep -q "rpt cmd %node% ilink 3 44444" "$BL"'

echo "28. a node with extras becomes the main node"
fresh; mkdir -p "$A/etc/favorites-sync"; addfav "$A/etc/favorites-sync/extras.ini" "Extra 55555" 55555; arun >/dev/null
toa() { FS_TEST_PEERS="127.0.0.1:$PA" FS_ROOT=$B bash "$BIN" "$@"; }; asmain() { FS_TEST_PEERS="127.0.0.1:$PB" FS_ROOT=$A bash "$BIN" "$@"; }
asmain --set-master 684973 >/dev/null; toa --set-master 684973 >/dev/null
addfav "$BL" "From B 66666" 66666; addfav "$AL" "From A 67676" 67676; toa >/dev/null; asmain >/dev/null; toa >/dev/null
check "favorites added on both reach both" 'grep -q 66666 "$AL" && grep -q 66666 "$BL" && grep -q 67676 "$BL"'
check "the extra stays on A only" 'grep -q 55555 "$AL" && ! grep -q 55555 "$BL"'
s1=$(sha256sum < "$AL"); asmain >/dev/null; check "then nothing more changes" '[ "$s1" = "$(sha256sum < "$AL")" ]'

echo "29. the same node twice in the list"
fresh; printf 'label[] = "Mon 20001"\ncmd[] = "rpt cmd %%node%% ilink 2 20001"\n' >> "$ML"; addfav "$ML" "Sunday 20002" 20002; mrun >/dev/null; arun >/dev/null
sleep 1.1   # changes in the same second count as a clash, and the main node wins
sed -i 's/Mon 20001/Monitor 20001/; s/Sunday 20002/Sunday net 20002/' "$AL"; arun >/dev/null; mrun >/dev/null; arun >/dev/null; brun >/dev/null
check "renaming one leaves the other" 'same && grep -q "\"Fav 20001\"" "$ML" && grep -q "Monitor 20001" "$ML" && grep -q "\"Fav 20002\"" "$ML" && grep -q "Sunday net" "$ML"'
sed -i '/"Fav 20002"/{N;d}' "$BL"; brun >/dev/null; mrun >/dev/null; arun >/dev/null; brun >/dev/null
check "deleting one leaves the other" '! grep -q "\"Fav 20002\"" "$ML" && grep -q "Sunday net" "$ML" && [ "$(grep -c "ilink 3 20002" "$AL")" = 1 ]'

echo "30. descriptions that did not download are tried again"
fresh; W=$M/var/www/html/favorites-sync; echo "20001|hello" > "$M/var/lib/connect-lookup/panel/favorites-desc.txt"; mrun >/dev/null
mv "$W/descriptions.txt" "$T2/d"; arun >/dev/null; mv "$T2/d" "$W/descriptions.txt"; arun >/dev/null
check "there after the next sync" 'grep -qx "20001|hello" "$A/var/lib/connect-lookup/panel/favorites-desc.txt"'

echo "31. preview shows changes not sent yet, and notes nothing"
delfav "$AL" 20004; out=$(arun --preview)
check "deleted favorite shown, nothing noted" 'grep -q "deleted: Fav 20004" <<<"$out" && [ ! -s "$A/var/lib/favorites-sync/outbox.txt" ]'

[ $fail = 0 ] && echo "ALL PASSED" || { echo "SOME FAILED"; exit 1; }
