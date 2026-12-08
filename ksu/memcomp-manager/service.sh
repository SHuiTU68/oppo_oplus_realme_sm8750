#!/system/bin/sh
MODDIR=${0%/*}
SYS=/sys/kernel/mm/memcomp
CFG=/data/adb/memcomp/config
SYSCTL=/data/adb/memcomp/sysctl.conf
LOG=/data/adb/memcomp/memcomp.log
MGLRU=/sys/kernel/mm/lru_gen/enabled
SWAPFILE=/data/adb/memcomp/swapfile
ZMSB_DEV=/dev/block/zmsb0
ZMSB_LOOP=

log() { echo "$(date '+%F %T') $*" >> "$LOG"; }

[ -d "$SYS" ] || exit 0

cfg() { sed -n "s/^$1=//p" "$CFG" 2>/dev/null | head -1; }

SYSCTL_BAD=""
mark_bad() {
  case " $SYSCTL_BAD " in
    *" $1 "*) ;;
    *) SYSCTL_BAD="$SYSCTL_BAD $1"; log "sysctl: $1 $2" ;;
  esac
}

apply_sysctl() {
  [ -r "$SYSCTL" ] || return 0
  while IFS='=' read -r key val; do
    key=$(printf '%s' "$key" | tr -d '[:space:]')
    val=$(printf '%s' "$val" | tr -d '\r')
    val=${val# }
    val=${val% }
    case "$key" in
      ''|'#'*) continue ;;
    esac
    case "$key" in
      *[!A-Za-z0-9._-]*) mark_bad "$key" "invalid key"; continue ;;
    esac
    path="/proc/sys/$(printf '%s' "$key" | tr '.' '/')"
    if [ ! -e "$path" ]; then
      mark_bad "$key" "not present"
      continue
    fi
    cur=$(cat "$path" 2>/dev/null)
    [ "$cur" = "$val" ] && continue
    if echo "$val" > "$path" 2>/dev/null; then
      log "sysctl: $key $cur -> $val"
    else
      mark_bad "$key" "write failed ($cur)"
    fi
  done < "$SYSCTL"
}

MGLRU_WARNED=""
MGLRU_FAILED=""
fix_mglru() {
  [ "$(cfg mglru)" = "0" ] && return 0
  [ -e "$MGLRU" ] || return 0
  if [ ! -w "$MGLRU" ]; then
    if [ -z "$MGLRU_WARNED" ]; then
      log "mglru: node not writable"
      MGLRU_WARNED=1
    fi
    return 0
  fi

  cur=$(cat "$MGLRU" 2>/dev/null)
  [ -n "$cur" ] || return 0
  val=$((cur)) 2>/dev/null
  if [ -n "$val" ] && [ $((val & 1)) -eq 1 ]; then
    MGLRU_FAILED=""
    return 0
  fi

  echo y > "$MGLRU" 2>/dev/null
  now=$(cat "$MGLRU" 2>/dev/null)
  val=$((now)) 2>/dev/null
  if [ -n "$val" ] && [ $((val & 1)) -eq 1 ]; then
    log "mglru: re-enabled $cur -> $now"
    MGLRU_FAILED=""
  elif [ -z "$MGLRU_FAILED" ]; then
    log "mglru: re-enable failed ($cur -> ${now:-?})"
    MGLRU_FAILED=1
  fi
}

rotate_log() {
  [ -f "$LOG" ] || return 0
  size=$(wc -c < "$LOG" 2>/dev/null)
  [ -n "$size" ] && [ "$size" -gt 262144 ] || return 0
  tail -200 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"
}

LIMIT_WARNED=""
apply_limit() {
  want=$(cfg limit_mb)
  case "$want" in
    ''|*[!0-9]*) return 0 ;;
  esac
  if [ ! -e "$SYS/limit_mb" ]; then
    if [ -z "$LIMIT_WARNED" ]; then
      log "limit_mb: 内核没有 limit_mb 节点（旧内核？）"
      LIMIT_WARNED=1
    fi
    return 0
  fi
  cur=$(cat "$SYS/limit_mb" 2>/dev/null)
  [ "$want" = "$cur" ] && return 0
  if echo "$want" > "$SYS/limit_mb" 2>/dev/null; then
    log "limit_mb: $cur -> $(cat "$SYS/limit_mb" 2>/dev/null)"
  else
    log "limit_mb: 写入失败（当前 $cur）"
  fi
}

zmsb_loop_attach() {
  ZMSB_LOOP=
  for l in /dev/block/loop*; do
    [ -b "$l" ] || continue
    if losetup "$l" 2>/dev/null | grep -q 'zmsb0'; then
      ZMSB_LOOP=$l
      return 0
    fi
  done
  ZMSB_LOOP=$(losetup -f 2>/dev/null)
  [ -n "$ZMSB_LOOP" ] || return 1
  losetup "$ZMSB_LOOP" "$ZMSB_DEV" 2>/dev/null || { ZMSB_LOOP=; return 1; }
  return 0
}

ensure_zmsb() {
  [ "$(cfg zmsb_enable)" = "1" ] || return 0
  for d in /dev/block/zmsb0 /dev/zmsb0; do [ -b "$d" ] && ZMSB_DEV=$d; done
  if [ ! -b "$ZMSB_DEV" ]; then
    mount -t debugfs none /sys/kernel/debug 2>/dev/null
    [ -e /sys/kernel/debug/zmsb/start ] && echo 1 > /sys/kernel/debug/zmsb/start 2>/dev/null
    sleep 1
    for d in /dev/block/zmsb0 /dev/zmsb0; do [ -b "$d" ] && ZMSB_DEV=$d; done
  fi
  if [ ! -b "$ZMSB_DEV" ] && [ -r /sys/block/zmsb0/dev ]; then
    dev=$(cat /sys/block/zmsb0/dev 2>/dev/null)
    major=${dev%%:*}; minor=${dev##*:}
    [ -n "$major" ] && [ -n "$minor" ] && mknod /dev/zmsb0 b "$major" "$minor" 2>/dev/null && chmod 660 /dev/zmsb0 2>/dev/null && ZMSB_DEV=/dev/zmsb0
  fi
  [ -b "$ZMSB_DEV" ] || return 0
  if [ "$(cfg zmsb_loop)" = "1" ]; then
    zmsb_loop_attach || return 0
    grep -q "^$ZMSB_LOOP " /proc/swaps 2>/dev/null && return 0
    losetup -d "$ZMSB_LOOP" 2>/dev/null
    if [ -e /sys/kernel/debug/zmsb/format ]; then
      echo 1 > /sys/kernel/debug/zmsb/format 2>/dev/null || return 0
    fi
    zmsb_loop_attach || return 0
    if [ ! -e /sys/kernel/debug/zmsb/format ]; then
      mkswap "$ZMSB_LOOP" >/dev/null 2>&1 || return 0
    fi
    swapon "$ZMSB_LOOP" 2>>"$LOG" && log "zmsb: loop re-enabled $ZMSB_LOOP -> $ZMSB_DEV"
    return 0
  fi
  grep -q "^$ZMSB_DEV " /proc/swaps 2>/dev/null && return 0
  if [ -e /sys/kernel/debug/zmsb/format ]; then
    echo 1 > /sys/kernel/debug/zmsb/format 2>/dev/null || return 0
  else
    mkswap "$ZMSB_DEV" >/dev/null 2>&1 || return 0
  fi
  swapon "$ZMSB_DEV" 2>>"$LOG" && log "zmsb: re-enabled $ZMSB_DEV"
}

ensure_swap() {
  [ "$(cfg zmsb_enable)" = "1" ] && return 0
  [ "$(cfg swapfile_enable)" = "1" ] || return 0
  [ -f "$SWAPFILE" ] || return 0
  grep -q "^$SWAPFILE " /proc/swaps 2>/dev/null && return 0
  if swapon "$SWAPFILE" 2>/dev/null; then
    log "swapfile: re-enabled"
  else
    log "swapfile: re-enable failed"
  fi
}

log "service: model=$(getprop ro.product.model 2>/dev/null) mglru=$(cat "$MGLRU" 2>/dev/null)"
apply_sysctl
fix_mglru
apply_limit
# ensure_zmsb   # disabled: no ZMSB block device
ensure_swap
if [ -f "$MODDIR/zms-loop.sh" ]; then
  . "$MODDIR/zms-loop.sh"
  zms_ensure_loop
fi

[ "$(cfg monitor)" = "0" ] && { log "monitor disabled, exit"; exit 0; }
iv=$(cfg interval)
case "$iv" in ''|*[!0-9]*) iv=300 ;; esac

# 厂商会在 boot_completed 之后才写入最终值（本机实测 wsf 会在服务启动后
# 又被改成 112）。前 2 分钟每 10 秒纠偏一次，之后回到 interval。
fast=12
while true; do
  if [ "$fast" -gt 0 ]; then
    sleep 10
    fast=$((fast - 1))
  else
    sleep "$iv"
  fi
  apply_sysctl
  fix_mglru
  apply_limit
  ensure_zmsb
  ensure_swap
  if [ "$fast" -eq 0 ]; then
    set -- $(cat "$SYS/stat" 2>/dev/null)
    if [ -n "$1" ] && [ "$2" -gt 0 ] 2>/dev/null; then
      log "codec=$(cat "$SYS/compressor" 2>/dev/null) orig=$1 comp=$2 ratio=$(( $1 / $2 )) mglru=$(cat "$MGLRU" 2>/dev/null) limit_mb=$(cat "$SYS/limit_mb" 2>/dev/null)"
    fi
  fi
  rotate_log
done
