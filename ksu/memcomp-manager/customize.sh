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
mglru=1
limit_mb=0
swapfile_enable=0
swapfile_mb=2048
zmsb_enable=0
zmsb_mb=2048
zmsb_loop=1
zms_loop_enable=0
zms_img_mb=2048
CFG

# 旧版配置没有 limit_mb 时补一行，避免升级后 WebUI 输入框为空。
[ -f /data/adb/memcomp/config ] && ! grep -q '^limit_mb=' /data/adb/memcomp/config && echo 'limit_mb=0' >> /data/adb/memcomp/config
# 旧版没有 swapfile 配置时补上：默认关闭，避免模块创建的 swapfile 触发 memcomp swapcache 崩溃。
[ -f /data/adb/memcomp/config ] && ! grep -q '^swapfile_enable=' /data/adb/memcomp/config && echo 'swapfile_enable=0' >> /data/adb/memcomp/config
[ -f /data/adb/memcomp/config ] && ! grep -q '^swapfile_mb=' /data/adb/memcomp/config && echo 'swapfile_mb=2048' >> /data/adb/memcomp/config
[ -f /data/adb/memcomp/config ] && ! grep -q '^zmsb_enable=' /data/adb/memcomp/config && echo 'zmsb_enable=0' >> /data/adb/memcomp/config
[ -f /data/adb/memcomp/config ] && ! grep -q '^zmsb_mb=' /data/adb/memcomp/config && echo 'zmsb_mb=2048' >> /data/adb/memcomp/config
[ -f /data/adb/memcomp/config ] && ! grep -q '^zmsb_loop=' /data/adb/memcomp/config && echo 'zmsb_loop=1' >> /data/adb/memcomp/config
[ -f /data/adb/memcomp/config ] && ! grep -q '^zms_loop_enable=' /data/adb/memcomp/config && echo 'zms_loop_enable=0' >> /data/adb/memcomp/config
[ -f /data/adb/memcomp/config ] && ! grep -q '^zms_img_mb=' /data/adb/memcomp/config && echo 'zms_img_mb=2048' >> /data/adb/memcomp/config

for cmd in dd mkswap swapon swapoff truncate losetup blockdev; do
  command -v "$cmd" >/dev/null 2>&1 || ui_print "! 缺少 $cmd，相关功能可能无法启用"
done

# 生成 NoMount 元模块可注入的 OSense 副本：
# 模块内 system/my_stock/... 会被 NoMount 映射到 /my_stock/...，不需要 bind mount。
if [ -r /my_stock/etc/extension/sys_osense_memory_config.xml ]; then
  if sh "$MODPATH/osense-meta.sh" >/dev/null 2>&1; then
    ui_print "- 已生成 NoMount 用 OSense profile（system/my_stock）"
  else
    ui_print "! OSense profile 生成失败，元模块不会覆盖 OSense"
  fi
else
  ui_print "- 未找到 stock OSense profile，跳过生成"
fi

# 开机与周期纠偏；删掉某行即不干预该项。
# 默认值取 2GB 压力 + app 切换实测较稳的组合（PLC110 / 6.6.156-mc156g）。
[ -f /data/adb/memcomp/sysctl.conf ] || cat > /data/adb/memcomp/sysctl.conf <<'SYSCTL'
vm.swappiness=100
vm.watermark_scale_factor=50
vm.page-cluster=0
SYSCTL

set_perm_recursive $MODPATH 0 0 0755 0644
set_perm $MODPATH/post-fs-data.sh 0 0 0755
set_perm $MODPATH/service.sh 0 0 0755
set_perm $MODPATH/action.sh 0 0 0755
set_perm $MODPATH/osense-meta.sh 0 0 0755
set_perm $MODPATH/zms-loop.sh 0 0 0755
set_perm $MODPATH/osense.awk 0 0 0644
set_perm /data/adb/memcomp/config 0 0 0600
set_perm /data/adb/memcomp/sysctl.conf 0 0 0600
