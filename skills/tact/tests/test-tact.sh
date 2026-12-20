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

# Detect slots without GPU hardware, spreadsheet libraries or vendor binaries.
printf 'one\n' > 'input data.CSV'
"$tact" --trace cp 'input data.CSV' table 2>copy.trace
grep -q 'acquired ram=0 gpu=0 io=1' copy.trace
printf '#!/bin/sh\nexit 0\n' > ffmpeg
chmod +x ffmpeg
"$tact" --trace ./ffmpeg -c:v h264_videotoolbox 2>hw.trace
grep -q 'acquired ram=0 gpu=1 io=0' hw.trace
"$tact" --trace ./ffmpeg -c:v libx264 2>sw.trace
if grep -q acquired sw.trace; then exit 1; fi
"$tact" --trace --ram sh -c 'echo ready >loaded; exec sleep 30' 2>ram.trace &
owner=$!
wait_for ready loaded
grep -q 'acquired ram=1 gpu=0 io=0' ram.trace
"$tact" --trace --ram cat 'input data.CSV' >readback 2>blocked &
waiter=$!
wait_for waiting blocked
"$tact" --trace cat 'input data.CSV' >stream 2>stream.trace
if grep -q acquired stream.trace; then exit 1; fi
"$tact" --trace true future.xlsx 2>output.trace
if grep -q acquired output.trace; then exit 1; fi
[ ! -s readback ]
kill -TERM "$owner"
wait "$owner" || :
owner=''
wait "$waiter"
waiter=''
cmp readback stream
echo 'PASS explicit memory lock, small table bypass, automatic copy and hardware encoder slots'

# Supply synthetic OS readings to an isolated launcher, never exhaust the runner.
probe=$CODEX_HOME/scripts/probe
case "$(uname -s)" in
    Darwin) sed 's@/usr/sbin/sysctl -n kern.memorystatus_vm_pressure_level@cat level@' "$tact" >"$probe" ;;
    Linux) sed 's@/proc/meminfo@meminfo@' "$tact" >"$probe" ;;
esac
chmod +x "$probe"
echo 4 >level
printf 'MemTotal: 8388608 kB\nMemAvailable: 524288 kB\n' >meminfo
"$probe" sh -c 'echo done >ran' 2>memory.trace &
waiter=$!
wait_for 'low memory' memory.trace
[ ! -e ran ]
echo 1 >level
printf 'MemTotal: 8388608 kB\nMemAvailable: 2097152 kB\n' >meminfo
wait "$waiter"
waiter=''
grep -q done ran
echo 'PASS memory pressure defers opaque commands until recovery'

# Keep the real parsers and locks. Only the sensor inputs are fixtures.
case "$(uname -s)" in
    Darwin)
        sed 's@/usr/sbin/ioreg .* 2>/dev/null@cat gpu.stats@' "$tact" >"$probe"
        gpu_sample() { echo "\"Device Utilization %\"=$1}" >gpu.stats; }
        ;;
    Linux)
        sed -e 's@/proc/pressure/io@io.stats@' -e 's@/sys/class/drm@drm@' \
            -e 's/command -v nvidia-smi/false/' "$tact" >"$probe"
        mkdir -p drm/card0/device
        gpu_sample() { echo "$1" >drm/card0/device/gpu_busy_percent; }
        echo 'some avg10=38.50 avg60=12.00' >io.stats
        "$probe" --trace cp table saved 2>io.trace &
        waiter=$!
        wait_for 'disk busy' io.trace
        [ ! -e saved ]
        echo 'some avg10=1.00 avg60=12.00' >io.stats
        wait "$waiter"
        waiter=''
        cmp table saved
        echo 'PASS deferred copy under I/O pressure'
        ;;
esac
gpu_sample 97
printf '#!/bin/sh\necho started >"$1"\nexec sleep "$2"\n' >ffmpeg
"$probe" --trace ./ffmpeg first 30 h264_qsv 2>gpu.trace &
owner=$!
wait_for 'GPU busy' gpu.trace
[ ! -e first ]
gpu_sample 12
wait_for started first
"$probe" --trace ./ffmpeg parallel 0 h264_qsv 2>parallel.trace &
waiter=$!
wait_for started parallel
wait "$waiter"
waiter=''
grep -q started parallel
grep -q waiting parallel.trace
kill -0 "$owner"
gpu_sample ''
"$probe" --trace ./ffmpeg fallback 0 h264_qsv 2>fallback.trace &
waiter=$!
wait_for waiting fallback.trace
grep -q 'load.gpu=unknown' fallback.trace
[ ! -e fallback ]
kill -TERM "$owner"
wait "$owner" || :
owner=''
wait "$waiter"
waiter=''
grep -q started fallback
echo 'PASS GPU pressure, low-load concurrency and missing counter fallback'

# A saturated foreground group should yield CPU and reclaim its share after a peer exits.
if [ "$(uname -s)" = Darwin ]; then cores=$(sysctl -n hw.logicalcpu); else cores=$(getconf _NPROCESSORS_ONLN); fi
"$tact" --trace sh -c '
    for i in $(seq 1 "$1"); do
        perl -e "alarm 48; 1 while 1" &
    done
    wait
' sh "$cores" </dev/null 2>cpu.trace &
owner=$!
wait_for 'tasks=1 ' cpu.trace
"$tact" --trace sleep 30 </dev/null 2>peer.trace &
waiter=$!
wait_for 'tasks=2 ' cpu.trace
awk -F '[= %]+' '$2 == 2 && $6 >= $4 - 1.0 { spare=1 } END { exit !spare }' cpu.trace || { cat cpu.trace; exit 1; }
kill -TERM "$waiter"
wait "$waiter" || :
waiter=''
echo 'PASS spare CPU from a sleeping peer'

# Compete with real CPU work, not an idle slot.
"$tact" --trace sh -c '
    for i in $(seq 1 "$1"); do
        perl -e "alarm 24; 1 while 1" &
    done
    wait
' sh "$cores" </dev/null 2>busy.trace &
waiter=$!
wait_for 'tasks=2 ' busy.trace
sleep 4.5
kill -TERM "$waiter"
wait "$waiter" || :
waiter=''
# A raised cap affects the next sample. Allow several cycles on a busy host.
n=0
until awk -F '[= %]+' '
    $2 == 2 && $6 > 0 && $6 < $4 * 0.85 { busy=1; rounds=0 }
    $2 == 2 && busy && $8 < 65 { yielded=1; shared=$8 }
    $2 == 1 && yielded && $6 == $4 { rounds++; actual=$8; target=$6 }
    END { exit !(rounds >= 2 && (actual > shared || target <= shared)) }' cpu.trace; do
    n=$((n+1))
    if [ "$n" -ge 24 ]; then cat cpu.trace; exit 1; fi
    sleep 0.5
done
kill -TERM "$owner"
wait "$owner" || :
owner=''
cat cpu.trace
test -z "$(find "$CODEX_HOME/tact" -name 'cpu.*' -print)"
echo 'PASS adaptive CPU share, process group cancellation and recovery'
