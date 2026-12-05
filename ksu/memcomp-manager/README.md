# Memcomp Manager

配合 `lts-6.6.156-memcomp` 内核使用的 KernelSU 模块。

## 功能

- **压缩算法热切换**：读取 `/sys/kernel/mm/memcomp/compressor`，按配置切换 zstd/lz4。
- **压缩池上限**：通过内核 `limit_mb`（MiB，0=不限）限制 zsmalloc 压缩池占用；超限后新压缩分配返回 `-ENOSPC`，由上层回退。WebUI 可查看池占用/上限并保存。
- **状态监控**：周期性记录 memcomp `stat` 与压缩比，日志轮转。
- **OSense 兼容**：本模块不再自带挂载；由用户的元模块负责把 `sys_osense_memory_config.xml` 的 `swap`、`dynaZramConfig`、`cMemConfig` 三个开关改为 `false`。
- **MGLRU 保活**：若 `/sys/kernel/mm/lru_gen/enabled` 的 CORE 位被厂商脚本关闭，写回 `y`；开机与监控循环各检查一次。
- **sysctl 固化**：按 `/data/adb/memcomp/sysctl.conf` 写入并周期性纠偏，防止 OSense/厂商脚本改写；开机后前 2 分钟每 10 秒纠偏一次，之后按 `interval`。

## 配置

`/data/adb/memcomp/config`

```
compressor=zstd
monitor=1
interval=300
mglru=1
limit_mb=0
```

`limit_mb` 是压缩池上限（MiB），`0` 表示不限；节点为 `/sys/kernel/mm/memcomp/limit_mb`，需要包含该补丁的内核。WebUI 的“保存上限”会同时改 sysfs 与 `/data/adb/memcomp/config`，重启后继续生效。

`/data/adb/memcomp/sysctl.conf`（每行 `key=value`，`#` 注释；删掉某行即不干预）

```
vm.swappiness=100
vm.watermark_scale_factor=50
vm.page-cluster=0
```

默认值 `100 / 50 / 0` 是 2 GiB 压力 + app 切换实测较稳的组合；需要更接近 scene 时可改为 `125 / 50 / 0`，想回到厂商原值则用 `160 / 61 / 0`。

## 构建集成

构建仓库的 `fastbuild_6.6.118_mtk.yml` 每次编译内核时，会把本模块一起打包为
`memcomp_manager_<内核版本>-<kernel_suffix>.zip`，与 `AnyKernel3_*.zip` 同批上传到
Actions artifact 并附加到同一个 Release。模块 `module.prop` 的 `version` 与描述会在
打包时替换成当次内核版本，因此每个后缀的内核都有配套模块，不需要单独维护版本。

## 卸载

卸载后重启即可撤销元模块的 OSense bind mount；`/data/adb/memcomp` 下的配置与日志会保留。
