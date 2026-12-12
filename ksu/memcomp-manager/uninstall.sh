#!/system/bin/sh
# 本模块不再做 OSense bind mount；若使用元模块挂载，卸载后重启即恢复厂商配置。
# 卸载时关闭并删除模块创建的 swapfile，避免残留 512MB 文件。
SWAPFILE=/data/adb/memcomp/swapfile
if grep -q "^$SWAPFILE " /proc/swaps 2>/dev/null; then
  swapoff "$SWAPFILE" 2>/dev/null
fi
[ -f "$SWAPFILE" ] && rm -f "$SWAPFILE"
# 清理 ZMS loop/镜像
MODDIR=${0%/*}
if [ -f "$MODDIR/zms-loop.sh" ]; then
  . "$MODDIR/zms-loop.sh"
  zms_cleanup_loop
fi
# 保留 /data/adb/memcomp 下的配置与日志，便于重装后排障。
exit 0
