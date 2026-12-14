#!/system/bin/sh
# CPU Control - Service Daemon (v3.0 - Multi-Page Architecture)

MODDIR=${0%/*}
CFG="$MODDIR/config"
mkdir -p "$CFG" 2>/dev/null

# --- 工具函数 ---
get_cfg() { cat "$CFG/$1" 2>/dev/null; }
# 安全写入：仅当文件存在且可写时尝试写入，并验证结果
safe_write() {
  local p="$1" v="$2"
  [ -e "$p" ] && [ -w "$p" ] || return 1
  echo "$v" > "$p" 2>/dev/null
  [ "$(cat "$p" 2>/dev/null)" = "$v" ] && return 0
  return 1
}

# --- 指令执行循环 ---
apply_commands() {
  # 处理每个簇的指令
  for i in 0 1 2; do
    local dir=$(get_cfg "cluster${i}_path")
    [ -n "$dir" ] && [ -d "$dir" ] || continue
    local mode=$(get_cfg "cluster${i}_mode")
    [ -z "$mode" ] && continue

    case "$mode" in
      min) safe_write "$dir/scaling_min_freq" "$(get_cfg cluster${i}_min)" ;;
      max) safe_write "$dir/scaling_max_freq" "$(get_cfg cluster${i}_max)" ;;
      lock)
        local v=$(get_cfg "cluster${i}_lock")
        # 锁频的稳妥方式：将min和max设为同一值
        safe_write "$dir/scaling_min_freq" "$v"
        safe_write "$dir/scaling_max_freq" "$v"
        ;;
    esac
  done

  # 处理逐核心下线指令
  local offline_cores=$(get_cfg "offline_cores")
  if [ -n "$offline_cores" ]; then
    for core in $offline_cores; do
      # 确保不尝试下线cpu0 (通常是引导核心)
      if [ "$core" != "0" ]; then
        safe_write "/sys/devices/system/cpu/cpu${core}/online" "0"
      fi
    done
  fi
}

# --- 主循环 ---
sleep 15
while true; do
  apply_commands
  sleep 10
done
