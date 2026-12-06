#!/system/bin/sh
# ZMS loop 后端准备脚本（被 post-fs-data.sh / service.sh source）
# 注意：内核 zms_blkdev 目前只有后端接口，还没有消费这个 loop；
# 这里先把镜像/loop 准备好，等内核侧接上后即可直接用。

ZMS_IMG=/data/adb/memcomp/zms.img
ZMS_LOOP_FILE=/data/adb/memcomp/zms_loop
ZMS_CFG=/data/adb/memcomp/config

zms_cfg() { sed -n "s/^$1=//p" "$ZMS_CFG" 2>/dev/null | head -1; }

zms_log() {
  [ -n "$LOG" ] && echo "$(date '+%F %T') $*" >> "$LOG"
}

# 返回 0 表示 loop 已就绪
zms_setup_loop() {
  [ "$(zms_cfg zms_loop_enable)" = "1" ] || return 1
  command -v losetup >/dev/null 2>&1 || { zms_log "zms: no losetup"; return 1; }

  mb=$(zms_cfg zms_img_mb)
  case "$mb" in ''|*[!0-9]*) mb=2048 ;; esac
  [ "$mb" -ge 128 ] 2>/dev/null || mb=2048
  size=$((mb * 1048576))

  # 已有可用 loop 就直接返回
  if [ -f "$ZMS_LOOP_FILE" ]; then
    dev=$(cat "$ZMS_LOOP_FILE" 2>/dev/null)
    if [ -n "$dev" ] && [ -b "$dev" ] && [ "$(blockdev --getsize64 "$dev" 2>/dev/null)" = "$size" ]; then
      return 0
    fi
  fi

  if [ ! -f "$ZMS_IMG" ] || [ "$(stat -c%s "$ZMS_IMG" 2>/dev/null)" != "$size" ]; then
    rm -f "$ZMS_IMG"
    if ! truncate -s "$size" "$ZMS_IMG" 2>/dev/null; then
      # 稀疏文件兜底
      if ! dd if=/dev/zero of="$ZMS_IMG" bs=1M count=0 seek="$mb" 2>/dev/null; then
        zms_log "zms: create ${mb}MiB image failed"
        return 1
      fi
    fi
    chmod 600 "$ZMS_IMG"
  fi

  dev=$(losetup -f 2>/dev/null)
  [ -n "$dev" ] || { zms_log "zms: no free loop"; return 1; }
  if ! losetup "$dev" "$ZMS_IMG" 2>>"$LOG"; then
    zms_log "zms: losetup $dev failed"
    return 1
  fi
  echo "$dev" > "$ZMS_LOOP_FILE"
  zms_log "zms: ${mb}MiB image on $dev"

  # 把 loop 交给内核 zms_blkdev（hddc8+ 才有 /sys/kernel/debug/zms/backend）。
  if [ ! -d /sys/kernel/debug/zms ]; then
    mount -t debugfs none /sys/kernel/debug 2>/dev/null
  fi
  if [ -w /sys/kernel/debug/zms/backend ]; then
    if echo "$dev" > /sys/kernel/debug/zms/backend 2>/dev/null; then
      zms_log "zms: backend attached $dev"
    else
      zms_log "zms: debugfs backend write failed"
    fi
  fi
  return 0
}

zms_ensure_loop() {
  [ "$(zms_cfg zms_loop_enable)" = "1" ] || return 1
  [ -f "$ZMS_LOOP_FILE" ] || { zms_setup_loop; return $?; }
  dev=$(cat "$ZMS_LOOP_FILE" 2>/dev/null)
  [ -n "$dev" ] && [ -b "$dev" ] && return 0
  zms_setup_loop
}

zms_cleanup_loop() {
  if [ -w /sys/kernel/debug/zms/backend ]; then
    echo none > /sys/kernel/debug/zms/backend 2>/dev/null
  fi
  if [ -f "$ZMS_LOOP_FILE" ]; then
    dev=$(cat "$ZMS_LOOP_FILE" 2>/dev/null)
    [ -n "$dev" ] && losetup -d "$dev" 2>/dev/null
    rm -f "$ZMS_LOOP_FILE"
  fi
  # 卸载时清掉镜像；保留配置
  rm -f "$ZMS_IMG"
}
