#!/bin/bash
# App Users (StumpyWare's callfavs.txt): one fake main node and two fake other nodes in a temp
# folder, served on 127.0.0.1. Changes nothing on the machine. Can run next to test-sync.sh.
#   bash tests/test-appusers.sh
set -u
cd "$(dirname "$0")/.." || exit 1
T=$(mktemp -d); BIN=$T/favorites-sync; sed 's/@VERSION@/test/' src/favorites-sync.sh > "$BIN"
fail=0; PIDS=""; NP=$((22000 + RANDOM % 2000))
check() { if eval "$2"; then echo "  ok   $1"; else echo "  FAIL $1"; fail=1; fi; }
trap 'kill $PIDS 2>/dev/null' EXIT; echo "T=$T"
P=var/lib/connect-lookup/panel; D=var/lib/favorites-sync; W=var/www/html/favorites-sync
fresh() {   # $1 $2 $3 = callsigns on main, A and B ("-" = no file)
  local x r i=0; NP=$((NP + 3)); T2=$(mktemp -d "$T/fXXXX"); M=$T2/m; A=$T2/a; B=$T2/b
  for x in "$M 684972" "$A 684973" "$B 684971"; do
    r=${x% *}; mkdir -p "$r/$P" "$r/$W" "$r/etc"
    printf 'MASTER_NODE=684972\nTHIS_NODE=%s\n' "${x##* }" > "$r/etc/favorites-sync.conf"
    printf '[general]\nlabel[] = "Hub 27339"\ncmd[] = "rpt cmd %%node%% ilink 3 27339"\n' > "$r/$P/favorites.ini"
    [ "$1" = - ] || printf '%s\n' $1 > "$r/$P/callfavs.txt"; shift
    ( cd "$r/var/www/html" && exec python3 -I -m http.server $((NP + i)) --bind 127.0.0.1 >/dev/null 2>&1 ) & PIDS="$PIDS $!"
    for _ in $(seq 50); do curl -s -o /dev/null "http://127.0.0.1:$((NP + i))/" && break; sleep 0.1; done
    i=$((i + 1))
  done
  ML=$M/$P/callfavs.txt; AL=$A/$P/callfavs.txt; BL=$B/$P/callfavs.txt
}
m() { FS_TEST_PEERS="127.0.0.1:$((NP + 1)) 127.0.0.1:$((NP + 2))" FS_ROOT=$M bash "$BIN" "$@" 2>&1; }
a() { FS_TEST_PEERS="127.0.0.1:$NP" FS_ROOT=$A bash "$BIN" "$@" 2>&1; }
b() { FS_TEST_PEERS="127.0.0.1:$NP" FS_ROOT=$B bash "$BIN" "$@" 2>&1; }
aoff() { rm -f -- "${A:?}/${D:?}/master-host"; FS_TEST_PEERS="127.0.0.1:1" FS_ROOT=$A bash "$BIN" "$@" 2>&1; }
all() { m; a; b; m; a; b; } >/dev/null
is() { local f=$1 want; shift; want=$(printf '%s\n' "$@" | sort); [ "$(sort "$f")" = "$want" ]; }
add() { echo "$2" >> "$1"; }; del() { sed -i "/^$2\$/d" "$1"; }

echo "1. first time: the lists are put together"
fresh "K4JLB W1AW" "W1AW KD4HZN" -; chmod 664 "$AL"; chown 33:33 "$AL" "$A/$P" "$B/$P" 2>/dev/null
m >/dev/null; out=$(a --preview); s=$(cat "$AL")
check "preview shows both sides and changes nothing" 'grep -q "added on all nodes): KD4HZN" <<<"$out" && grep -q "added here): K4JLB" <<<"$out" && [ ! -e "$A/$D/appusers-snapshot" ] && [ "$(cat "$AL")" = "$s" ]'
check "installer reads no App Users lines as favorites" '! grep "^    " <<<"$out" | grep -q KD4HZN'
all
check "main, A and B have all three" 'is "$ML" K4JLB W1AW KD4HZN && cmp -s "$ML" "$AL" && cmp -s "$ML" "$BL"'
check "owner and mode kept; a new file gets the folder's owner" '[ "$(stat -c %a "$AL")" = 664 ] && [ "$(stat -c %u:%g "$AL")" = "$(stat -c %u:%g "$A/$P")" ] && [ "$(stat -c %u:%g "$BL")" = "$(stat -c %u:%g "$B/$P")" ]'
check "the lock file can be opened by StumpyWare" '[ "$(stat -c %u:%g:%a "$B/$P/cf.lock")" = "$(stat -c %u:%g "$B/$P"):664" ]'
check "backup made, nothing left behind" 'ls "$A/$D/backups/"appusers-*.bak >/dev/null 2>&1 && [ -z "$(find "$T2" -name "*.tmp" -o -name ".cf*")" ]'
i1=$(stat -c %i "$ML" "$AL" "$BL"); l1=$(wc -l < "$A/var/log/favorites-sync.log"); all
check "then nothing is written again, and nothing logged about it" '[ "$i1" = "$(stat -c %i "$ML" "$AL" "$BL")" ] && ! tail -n +$((l1 + 1)) "$A/var/log/favorites-sync.log" | grep -q "App Users"'
check "status shows it" 'a --status | grep -q "App Users:   3 callsigns"'

echo "2. add and delete anywhere"
add "$AL" N4XYZ; a >/dev/null; m >/dev/null; b >/dev/null; a >/dev/null
check "added on A: everywhere, nothing waiting" 'grep -qx N4XYZ "$ML" && grep -qx N4XYZ "$BL" && [ ! -s "$A/$D/appusers-outbox" ]'
del "$BL" W1AW; b >/dev/null; m >/dev/null; a >/dev/null; all
check "deleted on B: gone everywhere, stays gone" '! grep -q W1AW "$ML" "$AL" "$BL"'
sleep 1.1; add "$AL" W1AW; a >/dev/null; m >/dev/null; all
check "added again later: back everywhere" 'grep -qx W1AW "$ML" && grep -qx W1AW "$BL"'
del "$ML" KD4HZN; all; check "deleted on the main node: gone everywhere" '! grep -q KD4HZN "$ML" "$AL" "$BL"'

echo "3. main node out of reach"
add "$AL" W5AAA; aoff >/dev/null; aoff >/dev/null
check "waits" 'a --status | grep -q "1 change(s) made here, not yet"'
del "$AL" W5AAA; aoff >/dev/null; all; check "added then deleted: stays deleted" '! grep -q W5AAA "$ML" "$AL"'
del "$AL" N4XYZ; aoff >/dev/null; sleep 1.1; del "$ML" N4XYZ; FS_TEST_PEERS="127.0.0.1:1" FS_ROOT=$M bash "$BIN" >/dev/null 2>&1
add "$ML" N4XYZ; FS_TEST_PEERS="127.0.0.1:1" FS_ROOT=$M bash "$BIN" >/dev/null 2>&1; all
check "a newer change on the main node wins" 'grep -qx N4XYZ "$ML" && grep -qx N4XYZ "$AL"'

echo "4. a node joining later does not bring back what was deleted"
fresh "K4JLB W1AW" "K4JLB" "W1AW K9BBB"; m >/dev/null; a >/dev/null; del "$ML" W1AW; m >/dev/null; b >/dev/null; all
check "W1AW stays deleted, K9BBB is added" 'is "$ML" K4JLB K9BBB && is "$BL" K4JLB K9BBB && is "$AL" K4JLB K9BBB'

echo "5. damaged or missing files"
fresh "K1AA K1BB K1CC K1DD" - -; all
: > "$AL"; out=$(a); all
check "emptied on A: stopped, main and B keep all" 'grep -q "STOPPED: 4 of 4 App Users" <<<"$out" && is "$ML" K1AA K1BB K1CC K1DD && a --status | grep -q STOPPED'
a --undo-deletes >/dev/null; check "--undo-deletes puts them back" 'is "$AL" K1AA K1BB K1CC K1DD && [ ! -e "$A/$D/appusers-held" ]'
rm -- "${AL:?}"; a >/dev/null; all; check "file missing (StumpyWare put on again): comes back" 'is "$AL" K1AA K1BB K1CC K1DD && is "$ML" K1AA K1BB K1CC K1DD'
rm -- "${ML:?}"; all; check "missing on the main node: comes back" 'is "$ML" K1AA K1BB K1CC K1DD && is "$BL" K1AA K1BB K1CC K1DD'
printf 'K1AA\n<html>\n' > "$AL"; s=$(cat "$AL"); out=$(a); all
check "something else in the file: left alone, not sent" 'grep -q "not a callsign" <<<"$out" && [ "$(cat "$AL")" = "$s" ] && is "$ML" K1AA K1BB K1CC K1DD'
printf 'K1AA\nK1BB\nK1CC\nK1DD\n' > "$AL"; a >/dev/null
echo K1AA > "$AL"; a >/dev/null; a --allow-deletes >/dev/null; all
check "--allow-deletes deletes them everywhere" 'is "$ML" K1AA && is "$BL" K1AA && [ ! -e "$A/$D/appusers-allow-deletes" ]'
check "favorites not touched by any of this" 'grep -q 27339 "$M/$P/favorites.ini" && grep -q 27339 "$A/$P/favorites.ini"'
del "$ML" K1AA; all; check "the last one can be deleted" '[ -e "$BL" ] && [ ! -s "$BL" ] && [ ! -s "$AL" ]'

echo "6. at most 40 (StumpyWare's limit)"
fresh "$(for i in $(seq 10 48); do echo "K${i}A"; done)" "W1AA W1BB" -; m >/dev/null; a >/dev/null; out=$(m); a >/dev/null
check "one fits, the other is named" '[ "$(wc -l < "$ML")" = 40 ] && grep -q "NOT added, the list is full (40): W1BB" <<<"$out" && cmp -s "$ML" "$AL"'

echo "7. older versions next to this one"
fresh "K4JLB" "W1AW" -
OLD=$T/old; git show af5e3ba:src/favorites-sync.sh 2>/dev/null | sed 's/@VERSION@/0.2.5/' > "$OLD"
if [ -s "$OLD" ]; then
  FS_TEST_PEERS="127.0.0.1:$((NP + 1))" FS_ROOT=$M bash "$OLD" >/dev/null; a >/dev/null
  check "main node still on 0.2.5: this list is left alone" 'is "$AL" W1AW && is "$ML" K4JLB && [ ! -e "$A/$D/appusers-snapshot" ]'
  m >/dev/null; FS_TEST_PEERS="127.0.0.1:$NP" FS_ROOT=$A bash "$OLD" >/dev/null; m >/dev/null
  check "other node still on 0.2.5: fine too" 'is "$AL" W1AW && is "$ML" K4JLB'
  all; check "all updated: in step" 'is "$AL" K4JLB W1AW && is "$ML" K4JLB W1AW'
else echo "  (skipped: 0.2.5 is not in this clone)"; all; fi

echo "8. a node without StumpyWare, and a new main node"
mv "$B/$P" "$T2/panel-away"; mkdir -p "$B/var/www/html/supermon"; cp "$T2/panel-away/favorites.ini" "$B/var/www/html/supermon/"
out=$(b); r=$?; check "nothing about App Users" '[ $r = 0 ] && ! grep -q "App Users" <<<"$out" && [ ! -e "$B/$P" ]'
a2() { FS_TEST_PEERS="127.0.0.1:$NP" FS_ROOT=$A bash "$BIN" "$@" 2>&1; }
toa() { FS_TEST_PEERS="127.0.0.1:$((NP + 1))" FS_ROOT=$M bash "$BIN" "$@" 2>&1; }
a2 --set-master 684973 >/dev/null; toa --set-master 684973 >/dev/null; add "$ML" N0NEW; toa >/dev/null; a2 >/dev/null; toa >/dev/null
check "changes still go both ways" 'is "$AL" K4JLB W1AW N0NEW && is "$ML" K4JLB W1AW N0NEW && [ ! -e "$M/$W/appusers.txt" ] && [ -e "$A/$W/appusers.txt" ]'

echo "9. StumpyWare's lock, and a change made while a sync is busy"
( flock 7; sleep 7 ) 7<"$M/$P/cf.lock" & w=$!; sleep 0.3; add "$ML" N0BUSY; out=$(toa); wait $w
check "waits, then leaves it for the next sync" 'grep -q "using the list right now" <<<"$out" && ! grep -q N0BUSY "$AL"'
( flock 7; sleep 1; add "$ML" N0LATE ) 7<"$M/$P/cf.lock" & w=$!; sleep 0.3; toa >/dev/null; wait $w; a2 >/dev/null; toa >/dev/null
check "both arrive" 'grep -qx N0BUSY "$AL" && grep -qx N0LATE "$AL" && grep -qx N0LATE "$ML"'

echo "10. restore"
fresh "K1AA K1BB K1CC K1DD" - -; all; add "$ML" K1EE; all; f=$(ls "$A/$D/backups" | grep ^appusers- | tail -1)
a --restore "$f" >/dev/null; check "put back, paused" 'is "$AL" K1AA K1BB K1CC K1DD && [ -e "$A/$D/paused" ]'
sleep 1.1; a --resume >/dev/null; all; check "then it counts as your change" '! grep -q K1EE "$ML" "$BL"'
echo "<html>" > "$A/$D/backups/appusers-1.bak"; a --restore appusers-1.bak >/dev/null; r=$?
check "a file that is no list is refused" '[ $r = 1 ] && is "$AL" K1AA K1BB K1CC K1DD'

[ $fail = 0 ] && echo "ALL PASSED" || { echo "SOME FAILED"; exit 1; }
