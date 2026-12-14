#!/system/bin/sh
# CPU Control - Full-stack daemon (v4.0)
MODDIR=${0%/*}
CFG="$MODDIR/config"
STATUS="$MODDIR/status.txt"
mkdir -p "$CFG" 2>/dev/null

get_cfg() { cat "$CFG/$1" 2>/dev/null; }

safe_write() {
  local p="$1" v="$2"
  [ -e "$p" ] || return 1
  echo "$v" > "$p" 2>/dev/null
  [ "$(cat "$p" 2>/dev/null)" = "$v" ] && return 0
  su -c "echo $v > $p" 1000 1000 2>/dev/null
  [ "$(cat "$p" 2>/dev/null)" = "$v" ] && return 0
  return 1
}

# --- Thermal management (hysteresis) ---
auto_thermal() {
  [ "$(get_cfg thermal_auto)" = "1" ] || return 0
  local thres=$(get_cfg temp_threshold); [ -z "$thres" ] && thres=75000
  local recover=$(get_cfg temp_recover); [ -z "$recover" ] && recover=60000

  local max_temp=0
  for tz in /sys/class/thermal/thermal_zone*; do
    local type=$(cat "$tz/type" 2>/dev/null | tr 'A-Z' 'a-z')
    echo "$type" | grep -qE "cpu|soc|gpu|battery|skin|tsens" || continue
    local t=$(cat "$tz/temp" 2>/dev/null)
    [ -z "$t" ] && continue
    [ "$t" -lt 200 ] && t=$((t*1000))
    [ "$t" -gt "$max_temp" ] && max_temp=$t
  done

  local state=$(get_cfg thermal_state)
  if [ "$max_temp" -ge "$thres" ] && [ "$state" != "1" ]; then
    echo "1" > "$CFG/thermal_state"
    for d in /sys/devices/system/cpu/cpufreq/policy7 /sys/devices/system/cpu/cpufreq/policy5; do
      [ -d "$d" ] && safe_write "$d/scaling_max_freq" "2200000"
    done
  elif [ "$max_temp" -le "$recover" ] && [ "$state" = "1" ]; then
    echo "0" > "$CFG/thermal_state"
    local max_v=$(get_cfg cluster2_max)
    [ -z "$max_v" ] && max_v=$(cat /sys/devices/system/cpu/cpufreq/policy7/cpuinfo_max_freq 2>/dev/null)
    for d in /sys/devices/system/cpu/cpufreq/policy7 /sys/devices/system/cpu/cpufreq/policy5; do
      [ -n "$max_v" ] && safe_write "$d/scaling_max_freq" "$max_v"
    done
  fi
}

# --- Battery charge limiting ---
auto_battery() {
  local limit=$(get_cfg battery_limit); [ -z "$limit" ] || [ "$limit" = "0" ] && return 0
  local cap=$(cat /sys/class/power_supply/battery/capacity 2>/dev/null)
  local status=$(cat /sys/class/power_supply/battery/status 2>/dev/null)
  [ -z "$cap" ] && return 0
  local stop_cap=$limit; local start_cap=$((limit - 3))

  if [ "$cap" -ge "$stop_cap" ] && [ "$status" = "Charging" ]; then
    for n in /sys/class/power_supply/battery/charging_enabled /sys/class/power_supply/battery/input_suspend; do
      [ -e "$n" ] && { safe_write "$n" "0" || safe_write "$n" "1"; break; }
    done
  elif [ "$cap" -le "$start_cap" ] && [ "$status" = "Discharging" ]; then
    for n in /sys/class/power_supply/battery/charging_enabled /sys/class/power_supply/battery/input_suspend; do
      [ -e "$n" ] && { safe_write "$n" "1" || safe_write "$n" "0"; break; }
    done
  fi
}

# --- Apply user commands ---
apply_user_cmds() {
  for i in 0 1 2; do
    local dir=$(get_cfg "cluster${i}_path")
    [ -n "$dir" ] && [ -d "$dir" ] || continue
    [ "$i" = "2" ] && [ "$(get_cfg thermal_state)" = "1" ] && continue
    local mode=$(get_cfg "cluster${i}_mode"); [ -z "$mode" ] && continue
    case "$mode" in
      min) safe_write "$dir/scaling_min_freq" "$(get_cfg cluster${i}_min)" ;;
      max) safe_write "$dir/scaling_max_freq" "$(get_cfg cluster${i}_max)" ;;
      lock)
        local v=$(get_cfg "cluster${i}_lock")
        safe_write "$dir/scaling_min_freq" "$v"
        safe_write "$dir/scaling_max_freq" "$v"
        ;;
    esac
  done

  # Core hotplug
  local offline_cores=$(get_cfg "offline_cores")
  for c in 1 2 3 4 5 6 7; do
    local f="/sys/devices/system/cpu/cpu${c}/online"
    [ -e "$f" ] || continue
    if echo " $offline_cores " | grep -q " $c "; then
      safe_write "$f" "0"
    else
      safe_write "$f" "1"
    fi
  done

  # ColorOS ceiling
  if [ "$(get_cfg ceiling_bypass)" = "1" ]; then
    local big_max=$(cat /sys/devices/system/cpu/cpufreq/policy7/cpuinfo_max_freq 2>/dev/null)
    [ -n "$big_max" ] && safe_write "/sys/kernel/msm_performance/parameters/cpu_max_freq" "$big_max"
    safe_write "/proc/game_opt/disable_cpufreq_limit" "1"
  fi
}

# --- Status snapshot ---
write_status() {
  local tmp="$STATUS.tmp"; : > "$tmp" 2>/dev/null
  local max_temp=0
  for tz in /sys/class/thermal/thermal_zone*; do
    local t=$(cat "$tz/temp" 2>/dev/null)
    [ -n "$t" ] && [ "$t" -lt 200 ] && t=$((t*1000))
    [ -n "$t" ] && [ "$t" -gt "$max_temp" ] && max_temp=$t
  done

  local batt_volt=$(cat /sys/class/power_supply/battery/voltage_now 2>/dev/null)
  local batt_curr=$(cat /sys/class/power_supply/battery/current_now 2>/dev/null)
  local charge_full=$(cat /sys/class/power_supply/battery/charge_full 2>/dev/null)
  local charge_design=$(cat /sys/class/power_supply/battery/charge_full_design 2>/dev/null)
  local batt_health="--"
  if [ -n "$charge_full" ] && [ -n "$charge_design" ] && [ "$charge_design" -gt 0 ] 2>/dev/null; then
    batt_health=$(awk "BEGIN {printf \"%.1f\", $charge_full / $charge_design * 100}")
  fi

  {
    echo "ts=$(date '+%H:%M:%S')"
    echo "thermal_state=$(get_cfg thermal_state)"
    echo "max_temp=${max_temp}"
    echo "battery_cap=$(cat /sys/class/power_supply/battery/capacity 2>/dev/null)"
    echo "battery_status=$(cat /sys/class/power_supply/battery/status 2>/dev/null)"
    echo "battery_voltage=${batt_volt:-0}"
    echo "battery_current=${batt_curr:-0}"
    echo "battery_health=${batt_health}"
    for i in 0 1 2; do
      local dir=$(get_cfg "cluster${i}_path"); [ -z "$dir" ] && continue
      for f in scaling_cur_freq scaling_min_freq scaling_max_freq scaling_governor; do
        [ -r "$dir/$f" ] && echo "cluster${i}_${f}=$(cat "$dir/$f" 2>/dev/null)"
      done
    done
    for c in 0 1 2 3 4 5 6 7; do
      local o="/sys/devices/system/cpu/cpu${c}/online"
      if [ -e "$o" ]; then
        echo "core${c}_online=$(cat "$o" 2>/dev/null)"
      else
        echo "core${c}_online=1"
      fi
    done
  } > "$tmp" 2>/dev/null
  mv -f "$tmp" "$STATUS" 2>/dev/null
}

sleep 10
while true; do
  auto_thermal
  auto_battery
  apply_user_cmds
  write_status
  sleep 5
done
