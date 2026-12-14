#!/system/bin/sh
# CPU Control - service stage.
# Reads user config from module dir, applies it in a light loop, and writes
# live status to a file that WebUI reads. All writes are guarded.

MODDIR=${0%/*}
CFG="$MODDIR/config"
STATUS="$MODDIR/status.txt"
mkdir -p "$CFG" 2>/dev/null

# ---------- helpers ----------
is_num() { case "$1" in ''|*[!0-9]*) return 1;; *) return 0;; esac; }

safe_write() {
  # $1 = path, $2 = value. Returns 0 on success (node writable and value applied).
  local p="$1" v="$2"
  [ -e "$p" ] || return 1
  [ -w "$p" ] || return 1
  echo "$v" > "$p" 2>/dev/null || return 1
  # verify
  local cur; cur=$(cat "$p" 2>/dev/null)
  [ "$cur" = "$v" ] || return 1
  return 0
}

# Find the cpufreq dir for a logical cluster label written by WebUI.
# WebUI writes e.g. cluster0_path=/sys/devices/system/cpu/cpu0/cpufreq
get_cfg() { cat "$CFG/$1" 2>/dev/null; }

apply_cluster() {
  local key="$1"  # cluster0 / cluster1 / cluster2
  local dir; dir=$(get_cfg "${key}_path")
  [ -n "$dir" ] && [ -d "$dir" ] || return 0
  local mode; mode=$(get_cfg "${key}_mode")   # default / min / max / lock
  [ -n "$mode" ] || return 0

  case "$mode" in
    default) return 0 ;;  # do nothing, let original backup / governor take over
    min)
      local v; v=$(get_cfg "${key}_min")
      is_num "$v" && safe_write "$dir/scaling_min_freq" "$v"
      ;;
    max)
      local v; v=$(get_cfg "${key}_max")
      is_num "$v" && safe_write "$dir/scaling_max_freq" "$v"
      ;;
    lock)
      # try userspace governor first; if it fails, fall back to min=max
      local v; v=$(get_cfg "${key}_lock")
      is_num "$v" || return 0
      safe_write "$dir/scaling_governor" "userspace" 2>/dev/null
      if ! safe_write "$dir/scaling_setspeed" "$v" 2>/dev/null; then
        safe_write "$dir/scaling_min_freq" "$v" 2>/dev/null
        safe_write "$dir/scaling_max_freq" "$v" 2>/dev/null
      fi
      ;;
  esac
}

# ColorOS ceiling: if user enabled bypass, keep nudging the ceiling nodes.
apply_ceiling() {
  local bypass; bypass=$(get_cfg "ceiling_bypass")
  [ "$bypass" = "1" ] || return 0

  local msm="/sys/kernel/msm_performance/parameters/cpu_max_freq"
  if [ -w "$msm" ]; then
    # Read the hardware max from the big cluster as the ceiling target
    local big_max=""
    for d in /sys/devices/system/cpu/cpu7/cpufreq /sys/devices/system/cpu/cpu4/cpufreq; do
      if [ -r "$d/cpuinfo_max_freq" ]; then
        big_max=$(cat "$d/cpuinfo_max_freq" 2>/dev/null)
        break
      fi
    done
    if is_num "$big_max"; then
      safe_write "$msm" "$big_max" || true
    fi
  fi

  local go="/proc/game_opt/disable_cpufreq_limit"
  if [ -w "$go" ]; then
    safe_write "$go" "1" || true
  fi
}

# ---------- main loop ----------
# Write a status snapshot once per loop. WebUI polls this file.
write_status() {
  local tmp="$STATUS.tmp"
  : > "$tmp" 2>/dev/null
  {
    echo "ts=$(date '+%H:%M:%S' 2>/dev/null)"
    echo "ceiling_bypass=$(get_cfg ceiling_bypass)"
    for i in 0 1 2; do
      local dir; dir=$(get_cfg "cluster${i}_path")
      [ -n "$dir" ] || continue
      echo "cluster${i}_path=$dir"
      for f in scaling_cur_freq scaling_min_freq scaling_max_freq scaling_governor; do
        if [ -r "$dir/$f" ]; then
          echo "cluster${i}_${f}=$(cat "$dir/$f" 2>/dev/null | tr -d '\n')"
        fi
      done
    done
    if [ -r "/sys/class/thermal/thermal_zone0/temp" ]; then
      echo "temp0=$(cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null)"
    fi
  } > "$tmp" 2>/dev/null
  mv -f "$tmp" "$STATUS" 2>/dev/null
}

# Initial delay so system settles
sleep 5

while true; do
  apply_ceiling
  apply_cluster cluster0
  apply_cluster cluster1
  apply_cluster cluster2
  write_status
  sleep 15
done
