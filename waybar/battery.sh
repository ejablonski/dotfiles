#!/usr/bin/env bash

set -u

POWER_DIR="/sys/class/power_supply"

# Tokyo Night palette (matching waybar/style.css)
GREEN="#9ece6a"
ORANGE="#ff9e64"
RED="#f7768e"
DIM="#565f89"

# Detect AC adapter online status
ac_online=0
for ac in AC ACAD ADP0 ADP1; do
    if [ -r "$POWER_DIR/$ac/online" ]; then
        val=$(tr -d '[:space:]' < "$POWER_DIR/$ac/online" 2>/dev/null || echo 0)
        if [ "$val" = "1" ]; then
            ac_online=1
            break
        fi
    fi
done

bat_color() {
    local cap=$((10#$1))
    local status="$2"
    case "$status" in
        Charging|Full)
            printf '%s' "$GREEN"
            ;;
        "Not charging")
            if [ "$ac_online" -eq 1 ]; then
                printf '%s' "$GREEN"
            elif [ "$cap" -le 10 ]; then
                printf '%s' "$RED"
            else
                printf '%s' "$ORANGE"
            fi
            ;;
        *)
            if [ "$cap" -le 10 ]; then
                printf '%s' "$RED"
            else
                printf '%s' "$ORANGE"
            fi
            ;;
    esac
}

level_icon() {
    local cap=$((10#$1))
    if [ "$cap" -le 15 ]; then
        printf '󰁺'
    elif [ "$cap" -le 35 ]; then
        printf '󰁼'
    elif [ "$cap" -le 60 ]; then
        printf '󰁾'
    elif [ "$cap" -le 85 ]; then
        printf '󰂀'
    else
        printf '󰁹'
    fi
}

text_parts=()
tooltip_lines=()
any_charging=0
any_discharging=0
all_full=1
sum_cap=0
count=0
total_now=0
total_full=0

for entry in "BAT0:Internal" "BAT1:External"; do
    bat="${entry%%:*}"
    label="${entry#*:}"
    dir="$POWER_DIR/$bat"

    [ -r "$dir/capacity" ] || continue

    raw_cap=$(tr -d '[:space:]' < "$dir/capacity" 2>/dev/null || echo 0)
    [[ "$raw_cap" =~ ^[0-9]+$ ]] || raw_cap=0
    cap=$((10#$raw_cap))
    [ "$cap" -gt 100 ] && cap=100

    status="Unknown"
    [ -r "$dir/status" ] && status=$(tr -d '\r\n' < "$dir/status" 2>/dev/null || echo "Unknown")

    case "$status" in
        Charging)
            any_charging=1
            all_full=0
            ;;
        Discharging)
            any_discharging=1
            all_full=0
            ;;
        Full)
            ;;
        *)
            all_full=0
            ;;
    esac

    sum_cap=$((sum_cap + cap))
    count=$((count + 1))

    if [ -r "$dir/energy_now" ] && [ -r "$dir/energy_full" ]; then
        enow=$(tr -d '[:space:]' < "$dir/energy_now" 2>/dev/null || echo 0)
        efull=$(tr -d '[:space:]' < "$dir/energy_full" 2>/dev/null || echo 0)
        if [[ "$enow" =~ ^[0-9]+$ ]] && [[ "$efull" =~ ^[0-9]+$ ]] && [ "$efull" -gt 0 ]; then
            total_now=$((total_now + enow))
            total_full=$((total_full + efull))
        fi
    fi

    watt_info=""
    if [ -r "$dir/power_now" ]; then
        pnow=$(tr -d '[:space:]' < "$dir/power_now" 2>/dev/null || echo 0)
        if [[ "$pnow" =~ ^[0-9]+$ ]] && [ "$pnow" -gt 0 ]; then
            watt=$(awk -v p="$pnow" 'BEGIN { printf "%.1fW", p / 1000000 }')
            watt_info=", $watt"
        fi
    fi

    cap_fmt=$(printf '%02d%%' "$cap")
    color=$(bat_color "$cap" "$status")
    text_parts+=("<span color=\\\"$color\\\">$cap_fmt</span>")
    tooltip_lines+=("$bat ($label): $cap_fmt ($status$watt_info)")
done

# Exit silently if no batteries are detected
[ "$count" -eq 0 ] && exit 0

if [ "$total_full" -gt 0 ]; then
    combined_cap=$((total_now * 100 / total_full))
else
    combined_cap=$((sum_cap / count))
fi

if [ "$any_charging" -eq 1 ]; then
    icon="󰂄"
    icon_color="$GREEN"
elif [ "$any_discharging" -eq 0 ] && { [ "$ac_online" -eq 1 ] || [ "$all_full" -eq 1 ]; }; then
    if [ "$all_full" -eq 1 ]; then
        icon="󰁹"
    else
        icon="󰂄"
    fi
    icon_color="$GREEN"
else
    icon=$(level_icon "$combined_cap")
    if [ "$combined_cap" -le 10 ]; then
        icon_color="$RED"
    else
        icon_color="$ORANGE"
    fi
fi

# Join battery percentages with a subtle separator
sep=" <span color=\\\"$DIM\\\">|</span> "
joined="${text_parts[0]}"
for ((i = 1; i < ${#text_parts[@]}; i++)); do
    joined+="$sep${text_parts[$i]}"
done

text="<span color=\\\"$icon_color\\\">$icon</span> $joined"

tooltip="${tooltip_lines[0]}"
for ((i = 1; i < ${#tooltip_lines[@]}; i++)); do
    tooltip+="\\n${tooltip_lines[$i]}"
done

printf '{"text": "%s", "tooltip": "%s"}\n' "$text" "$tooltip"
