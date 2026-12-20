#!/bin/sh
# Keep the caller's working directory, argument boundaries, signals and exit code.
platform=$(uname -s)
if [ "$platform" = Darwin ] && [ -z "${ZSH_VERSION:-}" ]; then
    exec /bin/zsh -f "$0" "$@"
fi
if [ -n "${ZSH_VERSION:-}" ]; then emulate sh; fi
set -eu

auto=0 trace=0 adaptive=1 ram=0 gpu=0 io=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        --trace) trace=1 ;;
        --nice-only) adaptive=0 ;;
        --ram) ram=1 ;;
        --gpu) gpu=1 ;;
        --io) io=1 ;;
        --) shift; break ;;
        *) break ;;
    esac
    shift
done

if [ "$#" -eq 0 ]; then
    echo "Usage: tact [--trace] [--nice-only] [--ram] [--gpu] [--io] command [arguments...]" >&2
    exit 2
fi

log() {
    if [ "$trace" = 1 ]; then printf '%s\n' "$1" >&2; fi
}

# Classify only commands submitted as heavy work. Explicit flags take precedence.
if [ "$ram$gpu$io" = 000 ]; then
    auto=1
    tool=${1##*/}
    case "$tool" in
        robocopy|xcopy|rsync|cp|tar|7z|zip|unzip) io=1 ;;
        ffmpeg)
            prev=''
            for word in "$@"; do
                if [ "$prev" = -hwaccel ] && [ "$word" != none ]; then gpu=1; break; fi
                case "$word" in
                    *_nvenc|*_qsv|*_amf|*_videotoolbox|*_vaapi) gpu=1; break ;;
                esac
                prev=$word
            done ;;
    esac
fi

pool=${CODEX_HOME:-"$HOME/.codex"}/tact
run_task() {
    helper=$(dirname "$0")/tact-cpu.pl
    # Terminal readers need to stay in their original foreground group.
    if [ "$adaptive" = 1 ] && [ ! -t 0 ] && [ -z "${TACT_CPU_OWNER:-}" ] && [ -r "$helper" ] &&
       command -v perl >/dev/null 2>&1 &&
       perl -MPOSIX -MFcntl -MTime::HiRes=clock_gettime,CLOCK_MONOTONIC -MList::Util -e 1 2>/dev/null &&
       mkdir -p "$pool"; then
        exec nice -n 10 perl "$helper" "$trace" "$pool" "$@"
    fi
    log 'cpu=nice nice=+10'
    exec nice -n 10 "$@"
}

# Use the host's pressure signal. Unknown readings do not block a command.
low_memory() {
    case "$platform" in
        Darwin) [ "$(/usr/sbin/sysctl -n kern.memorystatus_vm_pressure_level 2>/dev/null)" = 4 ] ;;
        Linux)
            awk '/^MemTotal:/ { floor = $2 / 10; if (floor > 2097152) floor = 2097152 }
                 /^MemAvailable:/ { free = $2; found = 1 }
                 END { exit !(found && free < floor) }' /proc/meminfo 2>/dev/null ;;
        *) return 1 ;;
    esac
}
# Linux PSI measures time stalled on I/O, not disk bandwidth.
disk_load() {
    [ "$platform" = Linux ] || return 0
    LC_ALL=C awk '/^some avg10=[0-9.]+ / { print int(substr($2,7)); exit }' /proc/pressure/io 2>/dev/null || :
}

gpu_load() {
    if [ "$platform" = Darwin ]; then
        /usr/sbin/ioreg -r -c IOAccelerator -d 1 -l 2>/dev/null |
            awk -F '"Device Utilization %"=' 'NF>1 && $2 ~ /^[0-9]+/ { print int($2) }'
    else
        for card in /sys/class/drm/card*/device; do
            [ -r "$card/gpu_busy_percent" ] || continue
            cat "$card/gpu_busy_percent" 2>/dev/null || :
            if [ -r "$card/mem_info_vram_total" ]; then
                awk 'NR==1 { total=$1 } NR==2 && total>0 { print int(100*$1/total) }' \
                    "$card/mem_info_vram_total" "$card/mem_info_vram_used" 2>/dev/null || :
            fi
        done
        if command -v nvidia-smi >/dev/null 2>&1 && command -v timeout >/dev/null 2>&1; then
            timeout 2 nvidia-smi --query-gpu=utilization.gpu,memory.used,memory.total \
                --format=csv,noheader,nounits 2>/dev/null | awk -F ', *' '
                $1 ~ /^[0-9]+$/ { print $1 }
                $2 ~ /^[0-9]+$/ && $3 ~ /^[0-9]+$/ && $3>0 { print int(100*$2/$3) }'
        fi
    fi | awk '/^[0-9]+$/ && $1<=100 && (!seen || $1>peak) { peak=$1+0; seen=1 }
              END { if (seen) print peak }'
}

wait_for_resources() {
    deadline=0
    while :; do
        light=0 busy=''
        if low_memory; then
            busy='low memory'
        else
            if [ "$io" = 1 ]; then
                load=$(disk_load)
                log "load.io=${load:-unknown}"
                if [ -n "$load" ]; then
                    if [ "$load" -ge 20 ]; then busy='disk busy'
                    elif [ "$auto" = 1 ] && [ "$load" -lt 3 ]; then light=1; fi
                fi
            fi
            if [ "$gpu" = 1 ] && [ -z "$busy" ]; then
                load=$(gpu_load)
                log "load.gpu=${load:-unknown}"
                if [ -n "$load" ]; then
                    if [ "$load" -ge 90 ]; then busy='GPU busy'
                    elif [ "$auto" = 1 ] && [ "$load" -le 25 ]; then light=1; fi
                fi
            fi
        fi
        [ -n "$busy" ] || return 0
        was_light=0
        now=$(date +%s)
        if [ "$deadline" -eq 0 ]; then
            deadline=$((now + 60))
            echo "Tact: $busy, waiting up to 60s before starting." >&2
        elif [ "$now" -ge "$deadline" ]; then
            echo "Tact: $busy. Command not started." >&2
            exit 75
        fi
        sleep 2
    done
}

if [ "$ram$gpu$io" = 000 ]; then wait_for_resources; run_task "$@"; fi

# Reopening an inherited lock descriptor can release the outer reservation.
if [ "${TACT_HEAVY_OWNER:-}" = "$pool" ]; then
    echo 'Tact: nested resource request. Put all flags on the outer command.' >&2
    exit 1
fi
mkdir -p "$pool"
case "$platform" in
    Darwin)
        # macOS provides advisory locks through the system zsh.
        zmodload zsh/system
        ;;
    Linux)
        if ! command -v flock >/dev/null 2>&1; then
            echo "Tact: resource flags need flock (util-linux)." >&2
            exit 1
        fi
        ;;
    *) echo 'Tact: expected macOS or Linux.' >&2; exit 1 ;;
esac

# Release partial allocations before the next retry.
take() {
    slot=$pool/$1.lock
    if [ "$platform" = Darwin ]; then
        : >> "$slot"
        # zsh 5.9 reports contention as a timeout only with a positive interval.
        if zsystem flock -t 0.01 -e -f fd "$slot"; then
            held="$held $fd"
            return 0
        else
            rc=$?
            [ "$rc" -eq 2 ] || exit "$rc"
        fi
    else
        case "$2" in
            5) exec 5>>"$slot" ;;
            6) exec 6>>"$slot" ;;
            7) exec 7>>"$slot" ;;
            8) exec 8>>"$slot" ;;
            9) exec 9>>"$slot" ;;
        esac
        if flock -n "$2"; then return 0; else
            rc=$?
            [ "$rc" -eq 1 ] || exit "$rc"
        fi
    fi
    return 1
}

# Explicit flags and unknown or moderate pressure reserve both lanes.
device() {
    if [ "$light" = 1 ]; then
        take "$1" "$2" || { [ "$was_light" = 1 ] && take "$1-extra" "$3"; }
    else
        take "$1" "$2" && take "$1-extra" "$3"
    fi
}

acquire() {
    if [ "$ram" = 1 ]; then take ram 7 || return 1; fi
    if [ "$gpu" = 1 ]; then device gpu 8 6 || return 1; fi
    if [ "$io" = 1 ]; then device io 9 5 || return 1; fi
    return 0
}

held='' waiting=0 was_light=0
while :; do
    wait_for_resources
    if acquire; then break; fi
    was_light=$light
    if [ "$platform" = Darwin ]; then
        for fd in $held; do zsystem flock -u "$fd"; done
        held=''
    else
        exec 5>&- 6>&- 7>&- 8>&- 9>&-
    fi
    if [ "$waiting" = 0 ]; then log "waiting=$slot"; waiting=1; fi
    sleep 2
done

if [ "$io" = 1 ]; then
    case "$platform" in
        Linux) ionice -c 2 -n 7 -p "$$" 2>/dev/null && log 'io=best-effort/7' || : ;;
        Darwin) taskpolicy -b -p "$$" 2>/dev/null && log 'io=background' || : ;;
    esac
fi
export TACT_HEAVY_OWNER="$pool"
log "acquired ram=$ram gpu=$gpu io=$io nice=+10"
run_task "$@"
