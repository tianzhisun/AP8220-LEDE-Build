# 阿里云 AP8220 · Lean LEDE 固件

基于 [coolsnowwolf/lede](https://github.com/coolsnowwolf/lede) 的社区构建，面向阿里云 AP8220（`qualcommax/ipq807x`，设备标识 `aliyun,ap8220`）。本仓库以自用为主，公开机型配置、补丁和 GitHub Actions 构建脚本，供其他 AP8220 用户参考。

[下载固件](https://github.com/tianzhisun/AP8220-LEDE-Build/releases) · [查看构建记录](https://github.com/tianzhisun/AP8220-LEDE-Build/actions) · [反馈问题](https://github.com/tianzhisun/AP8220-LEDE-Build/issues)

**[刷机说明与分区工具](docs/AP8220-FLASH.md)** · 原装 128 MiB 测试机和扩容 512 MiB 生产机使用同一份 MIBIB 分区表。**NAND 超过 512 MiB 的设备不适用。**

已运行兼容 OpenWrt / LEDE 的设备可用 `sysupgrade.bin` 升级，无需更换 U-Boot。[第三方 Web U-Boot 参考](docs/AP8220-FLASH.md#第三方引导参考)仅供有经验的用户自行验证。

## 先选版本

**两个版本的镜像文件名相同。** 下载前请看 Release 标题，镜像和校验文件要来自同一次发布。建议分目录保存，避免互相覆盖。

| 使用场景 | Release 标题关键词 | 主要区别 |
| --- | --- | --- |
| 需要 AP8220 自己提供无线覆盖 | **Lite (WiFi)** | 保留板载无线支持和对应的内存预留 |
| 已有独立 AP，AP8220 只做有线路由 | **NoWiFi (RAM97)** | 移除无线驱动、固件和服务，将 97 MiB 无线子系统预留内存交还给 Linux |

### NoWiFi 以后能打开无线吗？

需要换回 WiFi 版。RAM97 在[设备树](ram97/nowifi.dtsi)中禁用了无线子系统，并移除了它使用的内存保留区。**请勿在 NoWiFi 版上自行加载无线驱动或启动 WCSS**，这部分内存已交给 Linux 使用。软件包清单里仍有 `libiwinfo` 等 LuCI 依赖，属于正常现象。

## 针对 AP8220 做了哪些调整

- **有线网口**。两颗 QCA8081 PHY 均配置了 10 ms 的复位释放延时。
- **NSS / ECM 转发加速**。默认使用 ECM Auto，并关闭 fw4 的软件和硬件流量分载，避免两套机制同时接管连接。在 LuCI 防火墙中选择 Qualcomm NSS ECM 后，可查看并调整进入加速前的包数阈值，默认 24，范围 0–128。应用修改会重新加载 ECM。
- **PPPoE 与 IPv6**。可单独控制拨号后是否自动派生 `wan_6`，保留其他接口的 IPv6 功能。默认沿用上游行为，详见 [IPv6 开关说明](ipv6/README.md)。
- **构建可追溯**。两版分别检查上游源码和构建输入。定时检查发现输入未变时跳过编译，也可手动触发。每次发布附带软件包清单、编译配置和校验值，便于比较版本差异。

## 下载与校验

先在现有 OpenWrt 系统运行 `ubus call system board`，核对 `board_name` 是否为 `aliyun,ap8220`。首次从原厂系统迁移时，还需要确认引导程序、分区布局和可用的恢复方法。

| 文件后缀 | 用途 |
| --- | --- |
| `squashfs-sysupgrade.bin` | 已运行兼容 OpenWrt / LEDE 的设备进行系统升级 |
| `squashfs-factory.ubi` | 供明确要求 UBI 镜像的安装流程使用，请先确认当前引导环境支持 |
| `initramfs-uImage.itb` | 供兼容的 U-Boot 从内存临时启动，用于测试或救援 |

例如，只下载了升级镜像和同一 Release 的 `firmware.sha256`，可在下载目录用 Linux 校验：

```sh
sha256sum --check --ignore-missing firmware.sha256
```

确认输出中出现所下载的 `sysupgrade.bin` 完整文件名且校验通过。`--ignore-missing` 会跳过未下载的其他镜像。

升级前请备份配置并准备好有线管理和恢复手段。若系统提示镜像不兼容，请停止升级，避免强制写入。自动构建通过仅表示完成了构建与脚本检查，每个版本仍需实机验证。

## 自行编译与对比版本

Fork 本仓库后，在 Actions 中启用工作流，按需选择 [Lite WiFi](.github/workflows/build-ap8220-release-slim.yml) 或 [NoWiFi RAM97](.github/workflows/build-ap8220-release-slim-no-wifi.yml)，点击 **Run workflow**。工作流会向自己的仓库写入构建记录并发布 Release。

- 修改选包时，从 [公共配置](configs/base.config) 和 [WiFi](configs/wifi.config) / [NoWiFi](configs/nowifi.config) 差异配置入手，同时检查 [configs](configs/) 下的排除列表。
- 比较两个版本时，先对照 `*.manifest` 中的软件包及版本，再看 `config.buildinfo` 中的配置差异和 `full.config` 中的完整配置。
- 反馈问题时，请附上 Release 标签、固件变体、是否保留旧配置、复现步骤和脱敏后的相关日志。
