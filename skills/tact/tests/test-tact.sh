#!/bin/sh
set -eu
src=$(cd "$(dirname "$0")/../scripts" && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/tact-test.XXXXXXXX")
cleanup() {
    if [ -n "${owner:-}" ]; then kill "$owner" 2>/dev/null || :; fi
    if [ -n "${waiter:-}" ]; then kill "$waiter" 2>/dev/null || :; fi
    rm -rf "$tmp"
}
trap cleanup EXIT
export CODEX_HOME="$tmp/custom home"
mkdir -p "$CODEX_HOME/scripts"
tact=$CODEX_HOME/scripts/tact
install -m 755 "$src/tact.sh" "$tact"
cd "$tmp"
"$tact" --trace --io true 2>plain
grep -q 'cpu=nice' plain
install -m 644 "$src/tact-cpu.pl" "$CODEX_HOME/scripts/tact-cpu.pl"
perl -c "$src/tact-cpu.pl"
"$tact" --nice-only --trace --io true 2>timed
grep -q cpu=nice timed

"$tact" sh -c '[ "$#" -eq 3 ] && [ "$1" = "two words" ] && [ "$2" = "" ] && [ "$3" = "a&b" ]' sh 'two words' '' 'a&b'
rc=0
"$tact" --io sh -c 'exit 17' || rc=$?
[ "$rc" -eq 17 ]
"$tact" --io cat < "$src/tact.sh" > copy
cmp "$src/tact.sh" copy
echo 'PASS argument boundaries, input/output and exit code'

wait_for() {
    n=0
    until grep -q "$1" "$2" 2>/dev/null; do
        n=$((n+1))
        if [ "$n" -ge 100 ]; then cat "$2" >&2; exit 1; fi
        sleep 0.1
    done
}

"$tact" --trace --gpu sh -c 'echo ready >owner; exec sleep 30' 2>owner.trace &
owner=$!
wait_for ready owner
grep -q cpu=adaptive owner.trace || { cat owner.trace; exit 1; }
before=$(ps -o nice= -p "$$")
after=$(ps -o nice= -p "$owner")
echo "nice: parent=$before task=$after"
awk -v base="$before" -v task="$after" 'BEGIN {
    expected = base + 10
    if (expected > 19) expected = 19
    exit !(task != "" && task + 0 == expected)
}'
"$tact" --trace --ram --gpu sh -c 'echo started >second' 2>trace &
waiter=$!
wait_for waiting trace
[ ! -e second ]
"$tact" --ram --io sh -c 'echo independent'
[ ! -e second ]
kill -TERM "$owner"
wait "$owner" || :
owner=''
wait "$waiter"
waiter=''
grep -q started second
echo 'PASS lower priority, no partial reservation, contention and release'

rc=0
"$tact" --gpu "$tact" --ram --gpu true 2>nested || rc=$?
[ "$rc" -eq 1 ]
grep -q 'nested resource request' nested
"$tact" --gpu --ram --io true
echo 'PASS nested request and combined resource reuse'

# A saturated foreground group should yield CPU and reclaim its share after a peer exits.
if [ "$(uname -s)" = Darwin ]; then cores=$(sysctl -n hw.logicalcpu); else cores=$(getconf _NPROCESSORS_ONLN); fi
"$tact" --trace sh -c '
    for i in $(seq 1 "$1"); do
        perl -e "alarm 24; 1 while 1" &
    done
    wait
' sh "$cores" </dev/null 2>cpu.trace &
owner=$!
wait_for 'tasks=1 ' cpu.trace
"$tact" --trace sleep 30 </dev/null 2>peer.trace &
waiter=$!
wait_for 'tasks=2 ' cpu.trace
sleep 4.5
kill -TERM "$waiter"
wait "$waiter" || :
waiter=''
n=0
until awk '/tasks=2 / { shared=1 } /tasks=1 / && shared { rounds++ }
    END { exit !(rounds >= 2) }' cpu.trace; do
    n=$((n+1))
    if [ "$n" -ge 100 ]; then cat cpu.trace; exit 1; fi
    sleep 0.1
done
kill -TERM "$owner"
wait "$owner" || :
owner=''
cat cpu.trace
awk -F '[= %]+' '
    $2 == 2 && $6 > 0 && $6 <= 42.5 && $10 < 100 { busy=1 }
    $2 == 2 && busy && $8 < 65 { yielded=1; shared=$8 }
    $2 == 1 && yielded && $6 == $4 { recovered=1; actual=$8; target=$6 }
    END { exit !(recovered && (actual > shared || target <= shared)) }' cpu.trace
test -z "$(find "$CODEX_HOME/tact" -name 'cpu.*' -print)"
echo 'PASS adaptive CPU share, process group cancellation and recovery'
