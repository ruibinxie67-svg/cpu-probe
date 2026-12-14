#!/system/bin/sh
# CPU Control - Flagship Service Daemon (v2.0)

MODDIR=${0%/*}
CFG="$MODDIR/config"
STATUS="$MODDIR/status.txt"
mkdir -p "$CFG" 2>/dev/null

# ================= 底层安全写入 =================
safe_write() {
  local p="$1" v="$2"
  [ -e "$p" ] && [ -w "$p" ] || return 1
  echo "$v" > "$p" 2>/dev/null
  local cur; cur=$(cat "$p" 2>/dev/null)
  [ "$cur" = "$v" ] || return 1
  return 0
}

get_cfg() { cat "$CFG/$1" 2>/dev/null; }

# ================= 智能温控 (带滞回) =================
# 配置变量: temp_threshold (触发降频温度), temp_recover (恢复温度)
auto_thermal() {
  local enable=$(get_cfg "thermal_auto")
  [ "$enable" = "1" ] || return 0

  local thres=$(get_cfg "temp_threshold")
  local recover=$(get_cfg "temp_recover")
  [ -z "$thres" ] && thres=75000
  [ -z "$recover" ] && recover=60000

  local max_temp=0
  # 智能筛选核心温区 (soc, cpu, gpu, battery, skin)
  for tz in /sys/class/thermal/thermal_zone*; do
    local type=$(cat "$tz/type" 2>/dev/null | tr 'A-Z' 'a-z')
    if echo "$type" | grep -qE "cpu|soc|gpu|battery|skin|tsens"; then
      local t=$(cat "$tz/temp" 2>/dev/null)
      if [ -n "$t" ] && [ "$t" -gt 0 ]; then
        # 兼容摄氏度与毫摄氏度 (<200 视为摄氏度)
        if [ "$t" -lt 200 ]; then t=$((t * 1000)); fi
        if [ "$t" -gt "$max_temp" ]; then max_temp=$t; fi
      fi
    fi
  done

  local state=$(get_cfg "thermal_state") # 0=正常, 1=降温中
  
  if [ "$max_temp" -ge "$thres" ] && [ "$state" != "1" ]; then
    echo "1" > "$CFG/thermal_state"
    # 触发降频: 锁定大核最高频至中档
    for d in /sys/devices/system/cpu/cpufreq/policy7 /sys/devices/system/cpu/cpu7/cpufreq; do
      [ -d "$d" ] && safe_write "$d/scaling_max_freq" "2200000"
    done
  elif [ "$max_temp" -le "$recover" ] && [ "$state" = "1" ]; then
    echo "0" > "$CFG/thermal_state"
    # 解除降频: 恢复用户设定上限或默认最高
    local max_v=$(get_cfg "cluster2_max")
    if [ -z "$max_v" ]; then
      max_v=$(cat /sys/devices/system/cpu/cpu7/cpufreq/cpuinfo_max_freq 2>/dev/null)
    fi
    for d in /sys/devices/system/cpu/cpufreq/policy7 /sys/devices/system/cpu/cpu7/cpufreq; do
      [ -n "$max_v" ] && safe_write "$d/scaling_max_freq" "$max_v"
    done
  fi
}

# ================= 电池守护 (BatteryGuard) =================
auto_battery() {
  local limit=$(get_cfg "battery_limit")
  [ -z "$limit" ] || [ "$limit" = "0" ] && return 0

  local cap=$(cat /sys/class/power_supply/battery/capacity 2>/dev/null)
  local status=$(cat /sys/class/power_supply/battery/status 2>/dev/null)
  [ -z "$cap" ] && return 0

  local stop_cap=$limit
  local start_cap=$((limit - 3))

  if [ "$cap" -ge "$stop_cap" ] && [ "$status" = "Charging" ]; then
    # 寻找停充节点 (高通通常为 charging_enabled, 极性可能相反)
    for node in /sys/class/power_supply/battery/charging_enabled /sys/class/power_supply/battery/input_suspend /sys/class/power_supply/battery/batt_slate_mode; do
      if [ -e "$node" ]; then
        safe_write "$node" "0" || safe_write "$node" "1"
        break
      fi
    done
  elif [ "$cap" -le "$start_cap" ] && [ "$status" = "Discharging" ]; then
    for node in /sys/class/power_supply/battery/charging_enabled /sys/class/power_supply/battery/input_suspend /sys/class/power_supply/battery/batt_slate_mode; do
      if [ -e "$node" ]; then
        safe_write "$node" "1" || safe_write "$node" "0"
        break
      fi
    done
  fi
}

# ================= 应用用户指令 =================
apply_user_cmds() {
  for i in 0 1 2; do
    local dir=$(get_cfg "cluster${i}_path")
    [ -n "$dir" ] && [ -d "$dir" ] || continue
    
    # 如果处于温控强制降频状态，且是簇2，跳过用户指令
    if [ "$i" = "2" ] && [ "$(get_cfg thermal_state)" = "1" ]; then continue; fi

    local mode=$(get_cfg "cluster${i}_mode")
    [ -z "$mode" ] && continue

    case "$mode" in
      min) safe_write "$dir/scaling_min_freq" "$(get_cfg cluster${i}_min)" ;;
      max) safe_write "$dir/scaling_max_freq" "$(get_cfg cluster${i}_max)" ;;
      lock)
        local v=$(get_cfg "cluster${i}_lock")
        safe_write "$dir/scaling_governor" "userspace" 2>/dev/null
        safe_write "$dir/scaling_setspeed" "$v" || {
          safe_write "$dir/scaling_min_freq" "$v"
          safe_write "$dir/scaling_max_freq" "$v"
        }
        ;;
    esac
  done

  # 解除 ColorOS 天花板
  if [ "$(get_cfg ceiling_bypass)" = "1" ]; then
    local big_max=$(cat /sys/devices/system/cpu/cpu7/cpufreq/cpuinfo_max_freq 2>/dev/null)
    [ -n "$big_max" ] && safe_write "/sys/kernel/msm_performance/parameters/cpu_max_freq" "$big_max"
    safe_write "/proc/game_opt/disable_cpufreq_limit" "1"
  fi
}

# ================= 写入状态快照 (供 WebUI 拉取) =================
write_status() {
  local tmp="$STATUS.tmp"
  : > "$tmp" 2>/dev/null
  {
    echo "ts=$(date '+%H:%M:%S')"
    echo "thermal_state=$(get_cfg thermal_state)"
    
    # 温度矩阵
    local max_temp=0
    for tz in /sys/class/thermal/thermal_zone*; do
      local t=$(cat "$tz/temp" 2>/dev/null)
      [ -n "$t" ] && [ "$t" -lt 200 ] && t=$((t*1000))
      [ -n "$t" ] && [ "$t" -gt "$max_temp" ] && max_temp=$t
    done
    echo "max_temp=${max_temp}"

    # 电池数据
    echo "battery_cap=$(cat /sys/class/power_supply/battery/capacity 2>/dev/null)"
    echo "battery_status=$(cat /sys/class/power_supply/battery/status 2>/dev/null)"
    echo "battery_temp=$(cat /sys/class/power_supply/battery/temp 2>/dev/null)"

    # 簇频率
    for i in 0 1 2; do
      local dir=$(get_cfg "cluster${i}_path")
      [ -z "$dir" ] && continue
      for f in scaling_cur_freq scaling_min_freq scaling_max_freq; do
        [ -r "$dir/$f" ] && echo "cluster${i}_${f}=$(cat "$dir/$f" 2>/dev/null)"
      done
    done
  } > "$tmp" 2>/dev/null
  mv -f "$tmp" "$STATUS" 2>/dev/null
}

# ================= 主循环 =================
sleep 10
while true; do
  auto_thermal
  auto_battery
  apply_user_cmds
  write_status
  sleep 5
done
