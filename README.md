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

## 面向自用环境的默认关闭项与调优（刷机必读）

本固件按维护者自用环境做了一些**默认关闭、默认改写和插件精简**。如果你是普通用户直接刷入，遇到“软件源空白”“PPPoE 拿不到运营商 IPv6 DNS”“防火墙流量分载 / 数据包引导未开启”“找不到常见插件”等情况，通常属于预期设计，而非固件异常。

### 速查表

| 项目 | 固件默认状态 | 普通用户常见现象 | 能否在路由器直接开启/改回 |
| --- | --- | --- | --- |
| APK 公共软件源 | 默认关闭（[distfeeds.list](policy/distfeeds.list) 为纯注释） | LuCI 软件包列表为空，`apk update` 无在线源 | 可（建议只加同构建自建源） |
| PPPoE 派生的 `wan_6` DNS | 默认关闭 `peerdns`（`peerdns=0`） | PPPoE 有 IPv6 但不自动写入运营商 IPv6 DNS | 可（指定公共 DNS 或改建显式 `wan6`） |
| fw4 流量分载 / `packet_steering` | 启用 NSS ECM 时默认关闭 | 防火墙软件/硬件分载与数据包引导显示关闭 | 可（LuCI 切换或 UCI 命令） |
| TCP 拥塞控制 / 日志 / `rpcd` / `sysctl` | `bbr` / `1024 KiB` / `120s` / 内置网络调优 | 与上游默认值（`cubic` / `64 KiB` / `30s`）不同 | 可（UCI 或删改配置文件） |
| LuCI HTTPS（`luci-ssl`） | 未内置，仅开放 HTTP | `https://` 无法访问管理页 | 需改配置重编 |
| OpenVPN DCO | NoWiFi 含原生 `kmod-ovpn`，WiFi 使用用户态 TUN | NoWiFi 支持复用已有的同模式 ovpn 接口 | 保留配置升级后 `disable_dco=1` 仍有效 |
| NoWiFi 版无线 / 精简掉的插件 | 编译期移除（详见下方列表） | 无无线菜单，或缺少 DDNS/UPnP/USB 存储等 | 换刷 WiFi 版或 Fork 重编 |

### 1. APK 公共软件源默认关闭

自编译固件的内核版本与 ABI 和上游通用公开源不匹配，直接在线安装内核模块或系统包容易破坏依赖。因此固件默认将 `/etc/apk/repositories.d/distfeeds.list` 设为纯注释，保留配置升级时也会自动清理旧版不匹配的默认公共源。签名校验、`/etc/apk/keys/`、本地查询与 `/etc/apk/repositories.d/customfeeds.list` 均保持完整。

如果你有**与当前固件同一次构建产生**的软件源，可将其写入 `customfeeds.list`（保留配置升级时不会被覆盖）：

```sh
cat <<'EOF' >> /etc/apk/repositories.d/customfeeds.list
https://你的同构建软件源地址/packages.adb
EOF
apk update
```

> 不建议直接填回上游通用公开源；若需长期增加软件包，更稳妥的做法是 Fork 本仓库修改选包后重新编译。

### 2. PPPoE 自动派生的 `wan_6` 默认不使用运营商 IPv6 DNS（`peerdns=0`）

固件修改了 `/lib/netifd/ppp6-up`：当 `wan` 口 PPPoE 自动派生动态接口 `wan_6` 时，强制传入 `"peerdns": 0`，避免运营商 IPv6 DNS 自动混入 `dnsmasq`（`/tmp/resolv.conf.d/resolv.conf.auto`）干扰自定义 DNS 配置。IPv4 PPPoE 的 `peerdns` 以及非 `wan` 的 PPP 接口均保持上游原样。

如果你希望在 IPv6 下使用 DNS，可按需选择以下任一方式：

- **方式一（推荐）：在 `dnsmasq` 中手动指定公共 IPv6 上游 DNS**

  ```sh
  # 示例：添加阿里公共 IPv6 DNS（可替换为其他公共 DNS）
  uci add_list dhcp.@dnsmasq[0].server='2400:3200::1'
  uci commit dhcp
  /etc/init.d/dnsmasq restart
  ```

- **方式二：恢复自动接收运营商 DHCPv6 下发的 IPv6 DNS**

  将 `wan` 的 `ipv6` 设为 `1`（保留 PPP IPv6CP 协商，但停用 `ppp6-up` 的自动派生），改为显式配置 `wan6` 接口并开启 `peerdns='1'`（保留配置升级后同样有效；执行时会短时重拨 PPPoE）：

  ```sh
  uci set network.wan.ipv6='1'
  uci set network.wan6=interface
  uci set network.wan6.proto='dhcpv6'
  uci set network.wan6.device='@wan'
  uci set network.wan6.reqaddress='try'
  uci set network.wan6.reqprefix='auto'
  uci set network.wan6.peerdns='1'
  uci commit network

  # 确保 wan6 位于防火墙 wan 区域
  WAN_ZONE=$(uci show firewall | sed -n "s/^firewall\.\([^.]*\)\.name='wan'$/\1/p" | head -n1)
  if [ -n "$WAN_ZONE" ] && ! uci -q get "firewall.${WAN_ZONE}.network" | grep -qw wan6; then
    uci add_list "firewall.${WAN_ZONE}.network=wan6"
    uci commit firewall
    /etc/init.d/firewall reload
  fi

  ifdown wan && ifup wan
  ifup wan6
  ```

- **按需完全禁止自动派生 `wan_6`**：固件另外支持文件开关 `/etc/qwrt-v6.off`，**默认不包含该文件**（默认仍会自动派生 `wan_6`）。如需关闭自动派生可执行 `touch /etc/qwrt-v6.off`，恢复执行 `rm -f /etc/qwrt-v6.off`，详见 [IPv6 开关说明](ipv6/README.md)。

### 3. fw4 流量分载与 `packet_steering` 默认关闭（配合 NSS ECM）

本固件默认启用 **Qualcomm NSS ECM**（`acceleration_engine='auto'`、`accel_delay_pkts='24'`）及 NSS 硬件 RPS（`dev.nss.rps.enable=1`）。首次启动或保留配置升级时，[nss/defaults](nss/defaults) 会在 NSS 启用状态下：

- 关闭 fw4 的软件与硬件流量分载（`flow_offloading=0`、`flow_offloading_hw=0`），避免两套加速机制同时接管连接；
- 将空值或 `1` 的 `network.globals.packet_steering` 设为 `0`（不覆盖用户显式设置的 `2`），避免软件收包转向把 WAN/LAN 队列绑到单核并与 NSS 硬件 RPS 冲突导致软中断丢包。

如需手动调整：

- **停用 NSS ECM，改用 fw4 软件流量分载**：可直接在 LuCI **网络 → 防火墙** 中切换，或执行：

  ```sh
  uci set ecm.global.acceleration_engine='disabled'
  uci set firewall.@defaults[0].flow_offloading='1'
  uci set firewall.@defaults[0].flow_offloading_hw='0'
  uci commit ecm
  uci commit firewall
  /etc/init.d/qca-nss-ecm restart
  /etc/init.d/firewall restart
  ```

- **手动开启软件数据包引导（`packet_steering`）**（使用 NSS ECM 时不建议开启）：

  ```sh
  # '1' 为默认启用，'2' 为启用所有 CPU
  uci set network.globals.packet_steering='1'
  uci commit network
  /etc/init.d/packet_steering reload
  ```

- **调整 NSS ECM 延迟加速包数阈值**（默认 `24`，范围 `0–128`）：可在 LuCI 防火墙页面修改，或执行：

  ```sh
  uci set ecm.global.accel_delay_pkts='24'
  uci commit ecm
  /etc/init.d/qca-nss-ecm reload
  ```

### 4. OpenVPN 与 Tailscale 的默认行为

- **OpenVPN**：采用 `openvpn-openssl` 和 `luci-proto-openvpn`，支持 CCD 目录。NoWiFi 版集成 Linux 原生 DCO 和 [OpenVPN 既有接口复用补丁](https://gerrit.openvpn.net/c/openvpn/+/1734)（PS7，适配 2.7.10）。建议固定设备名，例如 `tun0`。已有配置中的 `disable_dco=1` 会继续关闭加速。WiFi 版保留用户态 TUN。
- **Tailscale**：采用官方 ARM64 精简二进制 + `luci-app-tailscale-community`，默认在 `/etc/init.d/tailscale` 中设置 `TS_ALLOW_ADMIN_CONSOLE_REMOTE_UPDATE=true`，允许在 Tailscale 管理台手动触发远程更新（非无人值守自动更新，详见 [Tailscale 说明](tailscale/README.md)）。如希望关闭控制台远程更新，可执行（升级固件后需重新执行）：

  ```sh
  sed -i '/TS_ALLOW_ADMIN_CONSOLE_REMOTE_UPDATE=true/d' /etc/init.d/tailscale
  /etc/init.d/tailscale restart
  ```

### 5. 其他内置默认调优与恢复方式

- **LuCI 仅提供 HTTP**：为避免 `libustream` SSL 后端冲突，未内置 `luci-ssl`，请使用 `http://<路由器IP>` 访问。如需 HTTPS，请自行在编译配置中启用对应 `luci-ssl-*`。
- **防火墙 TCP 拥塞控制默认 `bbr`**（上游默认 `cubic`）、**系统日志缓冲默认提至 `1024 KiB`**（仅在原值为空/`64`/`128` 时生效）、**`rpcd` 超时默认提至 `120s`**（避免配置备份或 `sysupgrade` 打包耗时较长时超时），并内置 [99-ap8220-tuning.conf](policy/99-ap8220-tuning.conf)（`netdev_max_backlog=4096`、`tcp_mtu_probing=1`、`tcp_slow_start_after_idle=0`）。如需改回上游默认：

  ```sh
  # 改回 TCP 拥塞控制算法 cubic
  uci set firewall.@defaults[0].tcpcca='cubic' && uci commit firewall && /etc/init.d/firewall restart

  # 改回系统日志缓冲 64 KiB
  uci set system.@system[0].log_size='64' && uci commit system && /etc/init.d/log restart

  # 改回 rpcd 超时 30 秒
  uci set rpcd.@rpcd[0].timeout='30' && uci commit rpcd && /etc/init.d/rpcd restart

  # 移除内核网络调优文件（重启后恢复内核默认）
  rm -f /etc/sysctl.d/99-ap8220-tuning.conf
  ```

### 6. 编译期精简掉的常见插件与功能

与常见 Lean LEDE 固件相比，本仓库在 [configs/disable-common.txt](configs/disable-common.txt) 中主动移除了以下默认组件，无法在路由器上直接用单条命令开启；如需使用，请按文末说明 Fork 仓库修改配置后自行编译：

- **常用插件与服务**：`CoreMark` 定时跑分（保留配置升级时也会自动清理旧的 `0 4 * * * /etc/coremark.sh` 计划任务）、动态域名 `DDNS`、`UPnP`（`miniupnpd`）、流量统计（`nlbwmon` / `bandwidthd`）、网络唤醒 `WOL`、`ARP 绑定`、定时重启（`autoreboot`）、`FTP`（`vsftpd`）。
- **USB 存储**：NoWiFi 保留 block-mount、USB 大容量存储、UAS 和 ext4。WiFi 仍排除这些组件。NoWiFi 另含 vnStat 2（pppoe-wan，每 60 分钟落盘，日统计保留 365 天，月统计保留 12 个月）和 apinger（默认关闭）。

## 其他针对 AP8220 的调整

- **有线网口**。两颗 QCA8081 PHY 均配置了 10 ms 的复位释放延时。
- **预装网络诊断工具**。内置 `mtr-json`、`bind-dig`、`tcpdump-mini`、`iperf3`、`fping`，便于排查连通性与吞吐。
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
