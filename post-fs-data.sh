#!/system/bin/sh
# CPU Control - Backup original values on early boot.
MODDIR=${0%/*}
BK="$MODDIR/backup"
mkdir -p "$BK" 2>/dev/null

backup_node() {
  local f="$1"
  [ -r "$f" ] && cat "$f" > "$BK/$(echo "$f" | tr '/' '_').bak" 2>/dev/null
}

for d in /sys/devices/system/cpu/cpufreq/policy*; do
  [ -d "$d" ] || continue
  for f in scaling_min_freq scaling_max_freq scaling_governor; do
    backup_node "$d/$f"
  done
done

for f in \
  /sys/kernel/msm_performance/parameters/cpu_max_freq \
  /proc/game_opt/disable_cpufreq_limit
do
  backup_node "$f"
done

exit 0
