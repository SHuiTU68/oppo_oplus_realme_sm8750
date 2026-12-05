#!/system/bin/sh
SKIPUNZIP=0
ui_print "- Memcomp Manager 安装中"
if [ -d /sys/kernel/mm/memcomp ]; then
  ui_print "- 检测到 memcomp sysfs"
else
  ui_print "! 当前内核没有 /sys/kernel/mm/memcomp（需要 lts-6.6.156-memcomp）"
  ui_print "! 模块会安装，但所有功能在开机后自动禁用"
fi
mkdir -p /data/adb/memcomp
[ -f /data/adb/memcomp/config ] || cat > /data/adb/memcomp/config <<'CFG'
compressor=zstd
monitor=1
interval=300
CFG
set_perm_recursive $MODPATH 0 0 0755 0644
set_perm $MODPATH/post-fs-data.sh 0 0 0755
set_perm $MODPATH/service.sh 0 0 0755
set_perm $MODPATH/action.sh 0 0 0755
