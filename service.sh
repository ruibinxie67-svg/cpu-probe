#!/system/bin/sh

MODDIR=${0%/*}
CFG="$MODDIR/config"
STATUS="$MODDIR/status.txt"
mkdir -p "$CFG" 2>/dev/null

safe_write() {
  [ -e "$1" ] && [ -w "$1" ] || return 1
  echo "$2" > "$1" 2>/dev/null
  [ "$(cat "$1" 2>/dev/null)" = "$2" ] && return 0 || return 1
}

get_cfg() { cat "$CFG/$1" 2>/dev/null; }

# 自动温控逻辑（带滞回）
auto_thermal() {
  [ "$(get_cfg thermal_auto)" = "1" ] || return 0
  local thres=$(get_cfg temp_threshold); [ -z "$thres" ] && thres=75000
  local recover=$(get_cfg temp_recover); [ -z "$recover" ] && recover=60000

  local max_temp=0
  for tz in /sys/class/thermal/thermal_zone*; do
    local t=$(cat "$tz/temp" 2>/dev/null)
    [ -n "$t" ] && [ "$t" -lt 200 ] && t=$((t*1000))
    [ -n "$t" ] && [ "$t" -gt "$max_temp" ] && max_temp=$t
  done

  local state=$(get_cfg thermal_state)
  if [ "$max_temp" -ge "$thres" ] && [ "$state" != "1" ]; then
    echo "1" > "$CFG/thermal_state"
    for d in /sys/devices/system/cpu/cpufreq/policy7 /sys/devices/system/cpu/cpu7/cpufreq; do
      [ -d "$d" ] && safe_write "$d/scaling_max_freq" "2200000"
    done
  elif [ "$max_temp" -le "$recover" ] && [ "$state" = "1" ]; then
    echo "0" > "$CFG/thermal_state"
    local max_v=$(get_cfg cluster2_max)
    [ -z "$max_v" ] && max_v=$(cat /sys/devices/system/cpu/cpu7/cpufreq/cpuinfo_max_freq 2>/dev/null)
    for d in /sys/devices/system/cpu/cpufreq/policy7 /sys/devices/system/cpu/cpu7/cpufreq; do
      [ -n "$max_v" ] && safe_write "$d/scaling_max_freq" "$max_v"
    done
  fi
}

# 电池充电上限守护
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

# 应用 WebUI 下发的配置
apply_user_cmds() {
  for i in 0 1 2; do
    local dir=$(get_cfg "cluster${i}_path"); [ -n "$dir" ] && [ -d "$dir" ] || continue
    [ "$i" = "2" ] && [ "$(get_cfg thermal_state)" = "1" ] && continue
    local mode=$(get_cfg "cluster${i}_mode"); [ -z "$mode" ] && continue
    case "$mode" in
      min) safe_write "$dir/scaling_min_freq" "$(get_cfg cluster${i}_min)" ;;
      max) safe_write "$dir/scaling_max_freq" "$(get_cfg cluster${i}_max)" ;;
      lock) 
        local v=$(get_cfg "cluster${i}_lock")
        safe_write "$dir/scaling_governor" "userspace" 2>/dev/null
        safe_write "$dir/scaling_setspeed" "$v" || {
          safe_write "$dir/scaling_min_freq" "$v"; safe_write "$dir/scaling_max_freq" "$v"
        } ;;
    esac
  done

  if [ "$(get_cfg ceiling_bypass)" = "1" ]; then
    local big_max=$(cat /sys/devices/system/cpu/cpu7/cpufreq/cpuinfo_max_freq 2>/dev/null)
    [ -n "$big_max" ] && safe_write "/sys/kernel/msm_performance/parameters/cpu_max_freq" "$big_max"
    safe_write "/proc/game_opt/disable_cpufreq_limit" "1"
  fi
}

# 合并快照输出，减少 I/O
write_status() {
  local tmp="$STATUS.tmp"; : > "$tmp" 2>/dev/null
  local max_temp=0
  for tz in /sys/class/thermal/thermal_zone*; do
    local t=$(cat "$tz/temp" 2>/dev/null)
    [ -n "$t" ] && [ "$t" -lt 200 ] && t=$((t*1000))
    [ -n "$t" ] && [ "$t" -gt "$max_temp" ] && max_temp=$t
  done
  {
    echo "ts=$(date '+%H:%M:%S')"
    echo "thermal_state=$(get_cfg thermal_state)"
    echo "max_temp=${max_temp}"
    echo "battery_cap=$(cat /sys/class/power_supply/battery/capacity 2>/dev/null)"
    echo "battery_status=$(cat /sys/class/power_supply/battery/status 2>/dev/null)"
    for i in 0 1 2; do
      local dir=$(get_cfg "cluster${i}_path"); [ -z "$dir" ] && continue
      for f in scaling_cur_freq scaling_min_freq scaling_max_freq; do
        [ -r "$dir/$f" ] && echo "cluster${i}_${f}=$(cat "$dir/$f" 2>/dev/null)"
      done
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
