#!/system/bin/sh
# CPU Control - post-fs-data stage: backup original values ONLY.
# No writes to any system node. Safe to run on every boot.

MODDIR=${0%/*}
BK="$MODDIR/backup"
mkdir -p "$BK" 2>/dev/null

backup_one() {
  local dir="$1" tag="$2"
  [ -d "$dir" ] || return 0
  local name="$(basename "$(dirname "$dir")")_${tag}"
  for f in scaling_min_freq scaling_max_freq scaling_governor; do
    if [ -r "$dir/$f" ]; then
      cat "$dir/$f" > "$BK/${name}_${f}.bak" 2>/dev/null
    fi
  done
}

# Backup every cpufreq policy that exists (handles both cpuX/cpufreq and policyX layouts)
for d in /sys/devices/system/cpu/cpu*/cpufreq; do
  [ -d "$d" ] || continue
  backup_one "$d" "cpu"
done

for d in /sys/devices/system/cpu/cpufreq/policy*; do
  [ -d "$d" ] || continue
  backup_one "$d" "policy"
done

# Backup ColorOS ceiling nodes if present
for f in \
  /sys/kernel/msm_performance/parameters/cpu_max_freq \
  /proc/game_opt/disable_cpufreq_limit
do
  if [ -r "$f" ]; then
    cat "$f" > "$BK/$(echo "$f" | tr '/' '_').bak" 2>/dev/null
  fi
done

exit 0
