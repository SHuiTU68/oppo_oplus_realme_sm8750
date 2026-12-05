# Memcomp Manager

配合 `lts-6.6.156-memcomp` 内核使用的 KernelSU 模块。

## 功能

- **压缩算法热切换**：读取 `/sys/kernel/mm/memcomp/compressor`，按配置切换 zstd/lz4。
- **压缩池上限**：通过内核 `limit_mb`（MiB，0=不限）限制 zsmalloc 压缩池占用；超限后新压缩分配返回 `-ENOSPC`，由上层回退。WebUI 可查看池占用/上限并保存。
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
```

`limit_mb` 是压缩池上限（MiB），`0` 表示不限；节点为 `/sys/kernel/mm/memcomp/limit_mb`，需要包含该补丁的内核。达到上限后新的压缩分配返回 `-ENOSPC`，已存在的压缩页保留；它不会主动缩小当前池，所以设置值低于当前占用时，后续压缩会直接回退。WebUI 的“保存上限”会同时改 sysfs 与 `/data/adb/memcomp/config`，重启后继续生效。

`/data/adb/memcomp/sysctl.conf`（每行 `key=value`，`#` 注释；删掉某行即不干预）

```
vm.swappiness=100
vm.watermark_scale_factor=50
vm.page-cluster=0
```

默认值 `100 / 50 / 0` 是 2 GiB 压力 + app 切换实测较稳的组合；需要更接近 scene 时可改为 `125 / 50 / 0`，想回到厂商原值则用 `160 / 61 / 0`。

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
