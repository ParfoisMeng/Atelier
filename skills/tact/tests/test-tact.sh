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

"$tact" --gpu sh -c 'echo ready >owner; exec sleep 30' &
owner=$!
wait_for ready owner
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
