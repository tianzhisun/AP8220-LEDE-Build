# AP8220 刷机指南 · 大分区与 Web U-Boot

> [!WARNING]
> 仅适用于阿里云 **AP8220**。改过 ROM 的机器仅限 **512 MiB 及以下**，包括 512 MiB。**超过 512 MiB 的机器不适用本教程和本工具包，请勿尝试。** 这里的容量指 NAND 闪存，与运行内存 RAM 无关。

[下载刷机工具与校验文件](https://github.com/tianzhisun/AP8220-LEDE-Build/releases/tag/ap8220-flash-tools-v1) · [选择 WiFi 或 NoWiFi 固件](../README.md#先选版本)

## 先判断从哪里开始

| 设备现状 | 操作 |
| --- | --- |
| 已运行兼容的 AP8220 LEDE，日常更新 | 在 LuCI 使用同机型的 `squashfs-sysupgrade.bin`，跳过分区和引导程序写入 |
| 已有可用的 Web U-Boot，且分区已适配 | 直接看第 4 步，无需重复刷引导 |
| 原装 128 MiB 测试机或扩容 512 MiB 生产机的同款配置 | 两台实机共用随包分区表。首次改分区并安装 Web U-Boot 时按第 1 至 4 步操作 |
| 其他不超过 512 MiB 的改装配置（如 256 MiB） | 未逐一验证。先核对芯片、页大小、擦除块和分区布局，无法确认兼容时停止 |
| 容量未知或超过 512 MiB | 停止，不使用本包刷写 |

**维护者已在实机上验证本包 Web U-Boot 可正常使用。** 这项测试未覆盖所有改装芯片、原厂引导版本或每一版固件。更换 U-Boot 是可选步骤，主要用途是增加网页安装与救援入口。下面采用 Web U-Boot 路线，保留原厂引导的设备请勿照搬第 3 步。

## 1. 备份并准备串口和 TFTP

刷分区表会改变系统对闪存的解释，后续写入可能覆盖原厂双系统。写坏引导后，网页和串口都可能无法启动。先备份原厂 SPI NOR、NAND、分区表、环境变量和本机 ART 校准数据，将备份保存在电脑上并确认可恢复。没有恢复手段时不要擦写引导区。

| 工具包文件 | 用途 |
| --- | --- |
| `mibib.bin` | 分区表，65,536 字节。原装 128 MiB 和扩容 512 MiB 两台实机均可用 |
| `ap8220-uboot-web.bin` | 带网页恢复功能的引导程序，655,360 字节 |
| `tftpd64.exe` | Windows x64 TFTP 服务端，可换用其他可信 TFTP 服务端 |
| `ap8220-legacy-factory.ubi` | 旧版过渡镜像，供原有流程参考。正常安装优先选择项目对应版本的 factory |
| `SHA256SUMS` | 工具包各文件的 SHA-256，固件另用对应发布页的 `firmware.sha256` |

在下载目录中使用 PowerShell 核对每个待用文件，或在 Linux 下运行 `sha256sum -c --ignore-missing SHA256SUMS`。例如：

```powershell
Get-FileHash .\mibib.bin -Algorithm SHA256
Get-FileHash .\ap8220-uboot-web.bin -Algorithm SHA256
Get-Content .\SHA256SUMS
```

1. 使用稳定电源。电脑网线直连 AP8220 的 LAN 口，拔掉其他网线，避免与现有网关冲突。用 USB 转 Console 线连接 Console 口。
2. 打开 PuTTY，选择 Serial 和实际 COM 端口，波特率 115200，8N1，关闭流控。上电时连续输入 `@`（美式键盘 Shift + 2）中断原厂启动。
3. 在 U-Boot 依次查看 `printenv`、`help flash`、`help tftpboot`，保存串口日志。核对原厂启动日志中的容量、分区地址及名称。若无法确认写入目标，停止。
4. 原教程的电脑有线地址为 `192.168.10.1/24`，应与 `serverip` 一致，设备 `ipaddr` 应在同一网段且地址不同。Tftpd64 的 **Server interfaces** 选择该网卡，**Current Directory** 选择只放待传文件的目录，仅启用 TFTP。
5. 每次下载后检查文件名、传输完成提示和字节数。**超时、报错或长度不符时严禁继续执行 flash**，内存里可能仍有旧数据。每次写入都要等到成功且返回提示符。写入异常时保持供电，保存完整串口日志，先排查再重启。

## 2. 按需写入大分区表

**已采用匹配布局的设备跳过本步。** 维护者确认，原装 128 MiB 测试机和扩容 512 MiB 生产机使用同一份 `mibib.bin`。

表中 `rootfs` 长度为 1024 个块，按每块 128 KiB 换算为 128 MiB。要确认扩容机上系统实际识别和可写的空间，启动后分别查看 `cat /proc/mtd`、`ubinfo -a`（如已安装）和 `df -h /overlay`。

确认原机 SPI NOR 的 `0:MIBIB` 位于 `0x50000`、长度为 `0x10000`，并已核对其余引导和校准分区。先下载：

```text
tftpboot mibib.bin
```

确认收到 **65536** 字节、目标分区匹配后才执行：

```text
flash 0:MIBIB
```

写入成功后重新上电，再次中断启动，确认引导程序识别到新的 NAND 布局和正确的 SPI 分区。此时尚未安装新系统。

## 3. 安装 Web U-Boot（可选）

仅在已确认引导程序匹配硬件、`0:APPSBL` 位于 SPI NOR 的 `0x260000`、长度为 `0xA0000` 时继续。不要按固定的 Linux `/dev/mtdN` 编号擦写，编号随系统变化。

```text
tftpboot ap8220-uboot-web.bin
```

确认收到 **655360** 字节并核对目标是 `0:APPSBL`，再执行：

```text
flash 0:APPSBL
```

确认写入成功后重启，按任意键中断**新** U-Boot 的倒计时。按本包首次安装流程恢复新引导的默认环境。此操作会覆盖自定义启动参数，先确认已保存原环境，再依次执行：

```text
env default -a
saveenv
reset
```

若任一步报错，停止后续命令。不要再套用原厂引导的 `boot3`、`boot4` 或 `setup1/2` 脚本。日常升级无需重置环境。

## 4. 从网页安装项目固件

1. 退出 TFTP 服务。将电脑有线地址改为 `192.168.1.10/24`，保持单线直连。
2. 关机后按住设备复位键上电，保持至少 5 秒再松开，浏览器打开 [http://192.168.1.1](http://192.168.1.1)。确认显示的是 U-Boot 恢复页面。
3. 从目标版本的 Release 下载并校验 `openwrt-qualcommax-ipq807x-aliyun_ap8220-squashfs-factory.ubi`。两版文件同名，需要板载无线就选 Lite WiFi。
4. 选择系统固件更新入口，上传该 factory 镜像。不要选引导程序或分区表更新入口。若网页拒绝镜像，停止并核对版本及布局，勿强制写入。
5. 等待写入和首次启动完成，全程保持供电。电脑改回 DHCP，按实际获取的网关访问 LuCI。检查系统版本、可写空间、网口及重启后配置是否保留。WiFi 版还要检查无线接口。

已直接进入目标版本就不必再刷一次。若用旧版过渡镜像启动，先保持离线，确认 LuCI 的兼容性检查通过后使用目标版本的 `sysupgrade.bin` 升级，跨版本建议不保留设置。

### 排查

- **TFTP 超时**。检查 `serverip`、所选网卡、TFTP 根目录和实际文件名，先解决传输问题。
- **打不开网页**。检查电脑是否还在 `192.168.10.x` 网段，观察串口确认是否进入恢复模式。
- **反复重启或看不到 UBI 卷**。保存完整启动日志，核对 NAND 参数、分区和镜像类型，避免反复擦写 MIBIB 或 APPSBL。公开日志前移除 MAC、序列号和个人配置。

## 参考资料与实机记录

- 串口接入、TFTP 传输和大分区写入步骤参考面条实验室的[《阿里云 AP8220 刷机教程》](https://miantiao.me/posts/aliyun-ap8220/)。原文后半段使用原厂引导，本指南第 3、4 步使用 Web U-Boot，请勿混用两套启动参数。
- SPI NOR 中 MIBIB、APPSBLENV 和 APPSBL 的地址与长度可对照[数码罗记的 AP8220 分区表与刷机记录](https://godsun.pro/blog/ap8220-openwrt.html)。该文还涉及其他硬件改装，本指南的 NAND 上限仍为 512 MiB。
- Web U-Boot 操作依据随工具提供的说明整理，尚未确认这部分说明的首发出处。Web U-Boot 可用性及两台设备共用同一份 `mibib.bin` 的记录来自项目维护者实测。
