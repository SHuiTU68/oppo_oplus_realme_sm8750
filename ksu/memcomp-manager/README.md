# Memcomp Manager

配合 `lts-6.6.156-memcomp` 内核使用的 KernelSU 模块。

## 功能

- **压缩算法热切换**：读取 `/sys/kernel/mm/memcomp/compressor`，按配置切换 zstd/lz4。
- **压缩池上限**：通过内核 `limit_mb`（MiB，0=不限）限制 zsmalloc 压缩池占用；超限后新压缩分配返回 `-ENOSPC`，由上层回退。WebUI 可查看池占用/上限并保存。
- **轻度冷页回写**：模块创建 512MB `/data/adb/memcomp/swapfile` 并 `swapon`，配合内核 lightwb 补丁（`a8ffbad` 及之后）在 kswapd 回收时把 memcomp 冷压缩页写到 swap，降低压缩池占用与厂商 FastClear 触发概率。默认关闭（v1.9 起），需要时设 `swapfile_enable=1` 开启；模块创建的 swapfile 在 hddc2 上曾触发 memcomp swapcache 崩溃，未修复前不建议默认开启。
- **状态监控**：周期性记录 memcomp `stat` 与压缩比，日志轮转。
- **OSense 兼容（NoMount 注入）**：安装时把当前 stock `sys_osense_memory_config.xml` 复制到模块的 `system/my_stock/...`，只把 `swap`、`dynaZramConfig`、`cMemConfig` 三个开关改成 `false`；由 NoMount 元模块在开机时注入，本模块不再 bind mount。
- **MGLRU 保活**：若 `/sys/kernel/mm/lru_gen/enabled` 的 CORE 位被厂商脚本关闭，写回 `y`；开机与监控循环各检查一次。
- **sysctl 固化**：按 `/data/adb/memcomp/sysctl.conf` 写入并周期性纠偏，防止 OSense/厂商脚本改写；开机后前 2 分钟每 10 秒纠偏一次，之后按 `interval`。

## WebUI

WebUI 采用 Material 3 + 底部导航的 NoMount 风格：

- **主页**：运行状态、压缩算法、原始/压缩、压缩比、池占用/上限、机型/系统/内核/模块版本；
- **压缩**：zstd/lz4 热切换、`limit_mb` 输入与保存、swappiness/watermark/page-cluster/MGLRU 只读展示；
- **日志**：`/data/adb/memcomp/memcomp.log` 最近 160 行；
- **设置**：跟随系统/浅色/深色主题、模块版本、OSense 注入状态。

实现为纯静态 `webroot/index.html + style.css + app.js`，通过 KernelSU/APatch 的 `ksu.exec` 读取 sysfs/procfs；不依赖外部 CDN，离线可用。

## 配置

`/data/adb/memcomp/config`

```
compressor=zstd
monitor=1
interval=300
mglru=1
limit_mb=0
swapfile_enable=0
swapfile_mb=512
```

`swapfile_mb` 是模块创建的 swap 文件大小（MiB，默认 512，最小 128）；`swapfile_enable=0` 不创建/启用。文件位于 `/data/adb/memcomp/swapfile`，只在大小不符时重建（会先 `swapoff`），平时只确保 `swapon`，避免反复 `dd` 磨损闪存。

`limit_mb` 是压缩池上限（MiB），`0` 表示不限；节点为 `/sys/kernel/mm/memcomp/limit_mb`，需要包含该补丁的内核。达到上限后新的压缩分配返回 `-ENOSPC`，已存在的压缩页保留；它不会主动缩小当前池，所以设置值低于当前占用时，后续压缩会直接回退。WebUI 的“保存上限”会同时改 sysfs 与 `/data/adb/memcomp/config`，重启后继续生效。

`/data/adb/memcomp/sysctl.conf`（每行 `key=value`，`#` 注释；删掉某行即不干预）

```
vm.swappiness=100
vm.watermark_scale_factor=50
vm.page-cluster=0
```

默认值 `100 / 50 / 0` 是 2 GiB 压力 + app 切换实测较稳的组合；需要更接近 scene 时可改为 `125 / 50 / 0`，想回到厂商原值则用 `160 / 61 / 0`。

## 冷页回写 / swapfile

memcomp 内核自带 writeback，但默认只在压缩池“条目数 ≥66.7%”或“池占用 ≥25% RAM”时才触发；日常 1GB 左右的池永远不写回。lightwb 内核把启动阈值降到 8% 条目 / 8% RAM（11.6GB 机型约 930MB）、停止阈值 6%，并限制单次只回写 12.5% 的池，避免回写风暴。

模块只负责提供一个小的 swap 承接点：

1. `customize.sh` 默认 `swapfile_enable=0`、`swapfile_mb=512`（v1.9 起因 hddc2 swapcache 崩溃改为默认关闭）；
2. `post-fs-data.sh` 在开机时创建/校验 `/data/adb/memcomp/swapfile`、`mkswap`、`swapon`；
3. `service.sh` 每轮检查 swap 是否还在（例如被厂商 swapoff），在则重新 `swapon`；
4. `uninstall.sh` 卸载时 `swapoff` 并删除该文件。

注意：

- 回写只发生在 kswapd 的回收 scope（有内存压力）里，不是后台常驻写盘；
- swapfile 在 `/data`，会有一定写放大；512MB 是轻度配置，不建议盲目加到数 GB；
- 若内核没有 lightwb 补丁，swap 仍会启用，但 memcomp 仍按原 66.7%/25% 阈值回写，日常基本不触发；
- 若不需要，把 `swapfile_enable` 改为 `0` 并重启，或卸载模块。

## ZMSB 压缩 swap（推荐，zmsb25+）

- 内核 `zmsb` 是 2GiB 的普通块设备（`/dev/zmsb0`，252:0），4KiB 块经 HDDC/zstd 压缩后存放；swap 子系统持有普通 swapcache folio，不再走 memcomp 合成 swapcache。
- 模块默认 `zmsb_enable=1`、`zmsb_mb=2048`；开机 `post-fs-data.sh` 会：
  1. 挂载 debugfs，`echo 1 > /sys/kernel/debug/zmsb/start`；
  2. 从 `/sys/block/zmsb0/dev` 创建 `/dev/zmsb0` 节点；
  3. 用 `/sys/kernel/debug/zmsb/format` 写 swap header（Oplus baseband_guard 会拒绝 mkswap 写 zmsb0，所以不用 mkswap）；
  4. `swapon /dev/zmsb0`。
- `service.sh` 每轮 `ensure_zmsb` 检查并恢复；`action.sh` / WebUI 显示 ZMSB 容量与 swap 使用。
- 关闭：`zmsb_enable=0`，重启；或 `swapoff /dev/zmsb0`。
- 旧内核没有 debugfs `format/start` 时，模块会回退 `mkswap`（可能被 baseband_guard 拒绝）。

## ZMS / HDDC（实验）

- `zms_loop_enable=0`（默认关闭）：设为 1 后，模块会把 `/data/adb/memcomp/zms.img`（`zms_img_mb`，默认 2048）挂到空闲 loop，并把设备路径写入 `/data/adb/memcomp/zms_loop`。
- 这一层只准备 loop；**当前内核的 `zms_blkdev` 还没有消费它**，所以不会改变 memcomp 行为，也不会自动写盘。
- `kcompressd/0,1` 由 hddc6+ 内核创建；模块 `action.sh` 会尝试列出线程名。普通 WebUI 无权读取 `/proc` 时可能显示“未检测到”，不代表线程不存在。
- 等内核接上 `zms_blkdev` 后，模块会再把 `zms_loop` 传给内核接口；在那之前开启 loop 只会多一个空闲 loop 设备。
- HDDC 的 alias/delta/双 Slab/CRC 统计目前没有 debugfs 导出，WebUI 暂不显示。

## OSense 与 NoMount

NoMount 是 KernelSU/APatch 的元模块，它扫描 `/data/adb/modules` 下每个模块的分区目录（`system/`、`system/my_stock/` 等），用 VFS 重定向把模块文件注入到真实路径，不产生 mount。标准模块不需要 `metamodule=true` 之类的标记；NoMount 只处理模块里**实际存在**的分区文件。本模块之前只有脚本和 `webroot`，没有可注入文件，所以 NoMount 没有内容可挂——不是缺“特征”。

安装时 `customize.sh` 会调用 `osense-meta.sh`：

1. 读取 stock `/my_stock/etc/extension/sys_osense_memory_config.xml`；
2. 用 `osense.awk` 只把 `swap`、`dynaZramConfig`、`cMemConfig` 的 `switch` 从 `true` 改成 `false`，其余字节原样保留；
3. 写入模块内 `system/my_stock/etc/extension/sys_osense_memory_config.xml`；
4. 重启后 NoMount 自动把该副本注入到 `/my_stock/etc/extension/sys_osense_memory_config.xml`。

因此：

- 不需要也不应该再在 `post-fs-data.sh` 里 bind mount；
- 安装/升级模块后需要**重启一次**，NoMount 才会在开机注入新副本；
- OTA 后 stock profile 可能变化，重新安装本模块或手动运行 `osense-meta.sh` 再重启；
- 如果不用 NoMount，请勿启用该注入；本模块不负责其他挂载方式。

## 构建集成

构建仓库的 `fastbuild_6.6.118_mtk.yml` 每次编译内核时，会把本模块一起打包为
`memcomp_manager_<内核版本>-<kernel_suffix>.zip`，与 `AnyKernel3_*.zip` 同批上传到
Actions artifact 并附加到同一个 Release。模块 `module.prop` 的 `version` 与描述会在
打包时替换成当次内核版本，因此每个后缀的内核都有配套模块，不需要单独维护版本。

## 卸载

卸载后重启即可撤销 NoMount 的 OSense 注入；`/data/adb/memcomp` 下的配置与日志会保留。
