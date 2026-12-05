# Memcomp Manager

配合 `lts-6.6.156-memcomp` 内核使用的 KernelSU 模块。

## 功能

- **压缩算法热切换**：读取 `/sys/kernel/mm/memcomp/compressor`，按配置切换 zstd/lz4。
- **状态监控**：周期性记录 memcomp `stat` 与压缩比，日志轮转。
- **OSense 兼容**：在 post-fs-data 用 `osense.awk` 生成厂商 profile 的副本，只把 `swap`、`dynaZramConfig`、`cMemConfig` 三个 `switch` 由 `true` 改为 `false`，再 bind mount 回 `/my_stock/etc/extension/sys_osense_memory_config.xml`。其余字节和厂商配置不变；无法识别的 profile 直接跳过。
- **MGLRU 保活**：若 `/sys/kernel/mm/lru_gen/enabled` 的 CORE 位被厂商脚本关闭，写回 `y`；开机与监控循环各检查一次。
- **sysctl 固化**：按 `/data/adb/memcomp/sysctl.conf` 写入并周期性纠偏，防止 OSense/厂商脚本改写；开机后前 2 分钟每 10 秒纠偏一次，之后按 `interval`。

## 配置

`/data/adb/memcomp/config`

```
compressor=zstd
monitor=1
interval=300
mglru=1
```

`/data/adb/memcomp/sysctl.conf`（每行 `key=value`，`#` 注释；删掉某行即不干预）

```
vm.swappiness=160
vm.watermark_scale_factor=61
vm.page-cluster=0
```

默认值取自本机 `PLC110 / 6.6.156-mc156g` 验证时的厂商值。需要 scene 风格时可改为
`125 / 50 / 0`，或自行增加 `vm.min_free_kbytes` 等条目。

## 构建集成

构建仓库的 `fastbuild_6.6.118_mtk.yml` 每次编译内核时，会把本模块一起打包为
`memcomp_manager_<内核版本>-<kernel_suffix>.zip`，与 `AnyKernel3_*.zip` 同批上传到
Actions artifact 并附加到同一个 Release。模块 `module.prop` 的 `version` 与描述会在
打包时替换成当次内核版本，因此每个后缀的内核都有配套模块，不需要单独维护版本。

## 卸载

卸载后重启即可撤销 OSense bind mount；`/data/adb/memcomp` 下的配置与日志会保留。
