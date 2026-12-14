#!/system/bin/sh
# CPU Probe - writable stage. Writes the CURRENT value back to scaling_max_freq,
# then immediately re-reads to verify. Does NOT change any value.
MODDIR=${0%/*}
OUTDIR="$MODDIR/probe"
mkdir -p "$OUTDIR" 2>/dev/null
OUT="$OUTDIR/writable.txt"
: > "$OUT" 2>/dev/null

log() { echo "$@" >> "$OUT" 2>/dev/null; }

log "=== CPU PROBE (writable stage) ==="
log "timestamp=$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"

log ""
log "--- scaling_max_freq write test (write same value back) ---"
for cpu_dir in /sys/devices/system/cpu/cpu*/cpufreq; do
  [ -d "$cpu_dir" ] || continue
  f="$cpu_dir/scaling_max_freq"
  if [ -e "$f" ]; then
    orig=$(cat "$f" 2>/dev/null)
    if [ -n "$orig" ]; then
      echo "$orig" > "$f" 2>/dev/null
      after=$(cat "$f" 2>/dev/null)
      if [ "$orig" = "$after" ]; then
        log "$cpu_dir write_test=OK value=$orig"
      else
        log "$cpu_dir write_test=FAIL orig=$orig after=$after"
      fi
      echo "$orig" > "$f" 2>/dev/null
    else
      log "$cpu_dir write_test=SKIP(empty)"
    fi
  else
    log "$cpu_dir scaling_max_freq=missing"
  fi
done

log ""
log "--- scaling_setspeed presence ---"
for cpu_dir in /sys/devices/system/cpu/cpu*/cpufreq; do
  [ -d "$cpu_dir" ] || continue
  if [ -e "$cpu_dir/scaling_setspeed" ]; then
    log "$cpu_dir setspeed=present"
  else
    log "$cpu_dir setspeed=missing"
  fi
done

log ""
log "=== END (writable) ==="
