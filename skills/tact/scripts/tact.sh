#!/bin/sh
# Keep the caller's working directory, argument boundaries, signals and exit code.
platform=$(uname -s)
if [ "$platform" = Darwin ] && [ -z "${ZSH_VERSION:-}" ]; then
    exec /bin/zsh -f "$0" "$@"
fi
if [ -n "${ZSH_VERSION:-}" ]; then emulate sh; fi
set -eu

trace=0 adaptive=1 ram=0 gpu=0 io=0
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
wait_for_memory() {
    waited=0
    while low_memory; do
        if [ "$waited" -eq 0 ]; then
            echo 'Tact: low memory, waiting up to 60s before starting.' >&2
        elif [ "$waited" -ge 60 ]; then
            echo 'Tact: memory still low. Command not started.' >&2
            exit 75
        fi
        sleep 2
        waited=$((waited + 2))
    done
}

if [ "$ram$gpu$io" = 000 ]; then wait_for_memory; run_task "$@"; fi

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

acquire() {
    if [ "$ram" = 1 ]; then take ram 7 || return 1; fi
    if [ "$gpu" = 1 ]; then take gpu 8 || return 1; fi
    if [ "$io" = 1 ]; then take io 9 || return 1; fi
    return 0
}

held='' waiting=0
until wait_for_memory && acquire; do
    if [ "$platform" = Darwin ]; then
        for fd in $held; do zsystem flock -u "$fd"; done
        held=''
    else
        exec 7>&- 8>&- 9>&-
    fi
    if [ "$waiting" = 0 ]; then log "waiting=$slot"; waiting=1; fi
    sleep 1
done

export TACT_HEAVY_OWNER="$pool"
log "acquired ram=$ram gpu=$gpu io=$io nice=+10"
run_task "$@"
