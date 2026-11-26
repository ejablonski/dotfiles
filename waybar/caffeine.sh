#!/usr/bin/env bash

set -u

RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp}"
INHIBIT_PID_FILE="$RUNTIME_DIR/caffeine-inhibit.pid"
SWAYIDLE_PID_FILE="$RUNTIME_DIR/caffeine-swayidle.pid"
LOCK_FILE="$RUNTIME_DIR/caffeine.lock"
LOCK_SCRIPT="$HOME/.config/sway/lock.sh"

is_inhibit_pid() {
    local pid="$1"
    [[ "$pid" =~ ^[0-9]+$ ]] || return 1
    kill -0 "$pid" 2>/dev/null || return 1
    local cmdline
    cmdline=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null || ps -p "$pid" -o args= 2>/dev/null)
    [[ "$cmdline" == *systemd-inhibit* ]]
}

is_inhibit_running() {
    [ -f "$INHIBIT_PID_FILE" ] || return 1
    local pid
    pid=$(cat "$INHIBIT_PID_FILE" 2>/dev/null)
    is_inhibit_pid "$pid"
}

notify_waybar() {
    pkill -RTMIN+9 waybar 2>/dev/null || true
}

stop_inhibit() {
    if [ -f "$INHIBIT_PID_FILE" ]; then
        local pid
        pid=$(cat "$INHIBIT_PID_FILE" 2>/dev/null)
        if is_inhibit_pid "$pid"; then
            kill -- -"$pid" 2>/dev/null || kill "$pid" 2>/dev/null || true
        fi
        rm -f "$INHIBIT_PID_FILE"
    fi
}

start_inhibit() {
    if is_inhibit_running; then
        return 0
    fi
    rm -f "$INHIBIT_PID_FILE"
    setsid systemd-inhibit \
        --what=idle:sleep \
        --who="Caffeine" \
        --why="Keep laptop awake" \
        --mode=block \
        sleep infinity </dev/null >/dev/null 2>&1 9>&- &
    local pid=$!
    echo "$pid" > "$INHIBIT_PID_FILE"
    sleep 0.1
}

stop_swayidle() {
    pkill -u "$(id -u)" -x swayidle 2>/dev/null || true
    rm -f "$SWAYIDLE_PID_FILE"
}

start_swayidle_lock_only() {
    command -v swayidle >/dev/null 2>&1 || return 0
    [ -n "${WAYLAND_DISPLAY:-}" ] || return 0
    stop_swayidle
    setsid swayidle -w \
        before-sleep "$LOCK_SCRIPT" \
        </dev/null >/dev/null 2>&1 9>&- &
    echo "$!" > "$SWAYIDLE_PID_FILE"
}

start_swayidle_full() {
    command -v swayidle >/dev/null 2>&1 || return 0
    [ -n "${WAYLAND_DISPLAY:-}" ] || return 0
    stop_swayidle
    setsid swayidle -w \
        timeout 300 "$LOCK_SCRIPT" \
        timeout 600 'swaymsg "output * power off"' resume 'swaymsg "output * power on"' \
        before-sleep "$LOCK_SCRIPT" \
        </dev/null >/dev/null 2>&1 9>&- &
    echo "$!" > "$SWAYIDLE_PID_FILE"
}

cmd_on() {
    (
        flock -w 2 -x 9 || exit 1
        start_inhibit
        start_swayidle_lock_only
    ) 9>"$LOCK_FILE"
    notify_waybar
}

cmd_off() {
    (
        flock -w 2 -x 9 || exit 1
        stop_inhibit
        start_swayidle_full
    ) 9>"$LOCK_FILE"
    notify_waybar
}

cmd_toggle() {
    (
        flock -w 2 -x 9 || exit 1
        if is_inhibit_running; then
            stop_inhibit
            start_swayidle_full
        else
            start_inhibit
            start_swayidle_lock_only
        fi
    ) 9>"$LOCK_FILE"
    notify_waybar
}

cmd_power() {
    local action="${1:-}"
    case "$action" in
        suspend|hibernate) ;;
        *) exit 1 ;;
    esac

    local was_active=0
    (
        flock -w 2 -x 9 || exit 1
        if is_inhibit_running; then
            stop_inhibit
            exit 0
        fi
        exit 1
    ) 9>"$LOCK_FILE" && was_active=1

    systemctl "$action" || true

    if [ "$was_active" -eq 1 ]; then
        (
            flock -w 2 -x 9 || exit 1
            start_inhibit
            start_swayidle_lock_only
        ) 9>"$LOCK_FILE"
        notify_waybar
    fi
}

cmd_status() {
    if is_inhibit_running; then
        printf '{"text": "󰅶", "tooltip": "Caffeine: Active\\nSleep and idle timers disabled\\nClick to allow sleep", "class": "active"}\n'
    else
        printf '{"text": "󰅶", "tooltip": "Caffeine: Inactive\\nNormal sleep and idle timers enabled\\nClick to keep awake", "class": "inactive"}\n'
    fi
}

case "${1:-status}" in
    on|start)
        cmd_on
        ;;
    off|stop)
        cmd_off
        ;;
    toggle)
        cmd_toggle
        ;;
    is-active)
        is_inhibit_running
        ;;
    power)
        cmd_power "${2:-}"
        ;;
    status)
        cmd_status
        ;;
    *)
        echo "Usage: $0 {on|off|toggle|status|is-active|power <suspend|hibernate>}" >&2
        exit 1
        ;;
esac
