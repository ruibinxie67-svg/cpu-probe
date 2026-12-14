#!/system/bin/sh
# CPU Probe - read-only stage. Does NOT modify any system state.
MODDIR=${0%/*}
OUTDIR="$MODDIR/probe"
mkdir -p "$OUTDIR" 2>/dev/null
OUT="$OUTDIR/readonly.txt"
: > "$OUT" 2>/dev/null

log() { echo "$@" >> "$OUT" 2>/dev/null; }

log "=== CPU PROBE (read-only stage) ==="
log "timestamp=$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
log "sdk=$(getprop ro.build.version.sdk 2>/dev/null)"
log "rom=$(getprop ro.build.display.id 2>/dev/null)"
log "device=$(getprop ro.product.device 2>/dev/null)"
log "model=$(getprop ro.product.model 2>/dev/null)"
log ""

log "--- cpufreq policies ---"
for cpu_dir in /sys/devices/system/cpu/cpu*/cpufreq; do
  [ -d "$cpu_dir" ] || continue
  log "PATH: $cpu_dir"
  for f in scaling_driver scaling_governor scaling_cur_freq scaling_min_freq scaling_max_freq cpuinfo_min_freq cpuinfo_max_freq scaling_available_governors; do
    if [ -r "$cpu_dir/$f" ]; then
      v=$(cat "$cpu_dir/$f" 2>/dev/null | tr '\n' ' ')
      log "  $f=$v"
    else
      log "  $f=<unreadable>"
    fi
  done
  log ""
done

log "--- msm_performance ---"
MSM=/sys/kernel/msm_performance/parameters/cpu_max_freq
if [ -e "$MSM" ]; then
  log "cpu_max_freq_exists=1"
  if [ -r "$MSM" ]; then
    log "cpu_max_freq_readable=1"
    log "cpu_max_freq_value=$(cat "$MSM" 2>/dev/null | tr '\n' ' ')"
  else
    log "cpu_max_freq_readable=0"
  fi
  if [ -w "$MSM" ]; then log "cpu_max_freq_writable=1"; else log "cpu_max_freq_writable=0"; fi
else
  log "cpu_max_freq_exists=0"
fi
log ""

log "--- game_opt ---"
GO=/proc/game_opt/disable_cpufreq_limit
if [ -e "$GO" ]; then
  log "disable_cpufreq_limit_exists=1"
  if [ -r "$GO" ]; then
    log "disable_cpufreq_limit_readable=1"
    log "disable_cpufreq_limit_value=$(cat "$GO" 2>/dev/null | tr '\n' ' ')"
  fi
  if [ -w "$GO" ]; then log "disable_cpufreq_limit_writable=1"; else log "disable_cpufreq_limit_writable=0"; fi
else
  log "disable_cpufreq_limit_exists=0"
fi

log ""
log "=== END (read-only) ==="
