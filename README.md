# OpenWrt IPTV Box · MT300N-V2 预览版

面向 GL.iNet 4.3.31 和 [stackia/rtp2httpd](https://rtp2httpd.com/guide/quick-start)。仅模拟测试，未在该固件或真实仓库验证。若实际软件名是 rtp2http、使用其他安装脚本或没有 /etc/config/rtp2httpd，请先核实，不要直接恢复。

## 快速开始

先在旧路由器通过 SSH 下载并验证。脚本需在交互终端运行，避免用管道直接执行。

```sh
curl -fsSL https://raw.githubusercontent.com/vmlive/OpenWrt-IPTV-Box/main/iptv.sh -o /tmp/iptv.sh && sh /tmp/iptv.sh verify
```

确认副本通过验证后，完成下方私有仓库与令牌准备，再执行备份。恢复前先核对新机网络映射及管理通道。restore 只迁移代理配置。新机可先运行 plan 预览网络调整。

## 只读验证云备份

在旧机或新机上使用只读令牌，从菜单选取配置。此操作只下载至临时目录，检查解码和 UCI 服务段，不安装或重启服务。不会访问订阅地址。

```sh
sh /tmp/iptv.sh check-restore user/iptv-config
```

## 新机初始化（实验功能）

仅适用于 GL-MT300N-V2、GL.iNet 4.3.31、WAN 为 eth0.2 DHCP、br-lan 仅有 eth0.1 的新设备。旧设备或已建 IPTV 接口时请继续使用 restore。请先完成 GL 首次开机设置，备份系统，验证 GoodCloud 管理和 Wi-Fi 应急入口。现场操作，**先拔掉 LAN 线，只接 WAN**，避免原厂 DHCP 服务接入光猫 iTV 网。不要通过即将断开的 LAN 口运行。

```sh
curl -fsSL https://raw.githubusercontent.com/vmlive/OpenWrt-IPTV-Box/main/iptv.sh -o /tmp/iptv.sh && sh /tmp/iptv.sh plan
```

plan 只在临时目录生成候选配置，不需要令牌。确认显示的家庭私网整段可信且有现场恢复手段，再执行以下命令，替换仓库名。

```sh
sh /tmp/iptv.sh init user/iptv-config
```

1. 选择配置并确认。按需运行官方安装器，建议选旧机已验证的版本。初始化不会复制 GoodCloud 绑定或开通 WAN 管理端口。
2. 脚本保留 WAN、VLAN 和无线配置，将 eth0.1 从 br-lan 移至新接口 iptv，保留原 wwan 供 GL 使用。IPTV DHCP 不接管默认路由或 DNS。独立区域允许 DHCP、IGMP 和组播 UDP，不添加跨区转发。新增 TCP 5140 规则仅允许当前 WAN 所在 IPv4 私网（/16 至 /30）。换网需复核规则。特殊认证、回看路由需单独配置。
3. **等脚本提示后**再把光猫 iTV 接到 LAN。90 秒内应取得地址。代理启动后按提示测试播放、回看、联网和 GoodCloud，180 秒内输入 KEEP 保留。最后单独确认是否关闭 Wi-Fi。
4. 失败或未确认时尝试还原配置和服务，请及时拔掉 iTV 线。软件包不卸载。网络文件会在试用时写入，断电、强制终止、会话卡死时无法保证回滚。勿同时修改配置。/tmp 中的备份在重启后消失。

开发机可在 PATH 提供 OpenWrt uci、jsonfilter 和 busybox 后运行 `python3 test_plan.py` 验证模拟网络配置和回滚。实机部署前仍需验证设备布局。

## 首次准备

1. 在 GitHub 新建专用私有仓库，勾选添加 README 完成初始化。默认分支需要允许直接提交。无需把脚本放入配置仓库。
2. 在 GitHub Settings → Developer settings → Personal access tokens → Fine-grained tokens 创建短期令牌，仅授权此仓库。备份需要 Contents 读写，恢复只需要 Contents 只读。交互输入令牌，不要发给他人。配置以 Base64 编码，未加密，仓库读者可还原订阅地址和凭据，旧提交也会保留。含敏感信息时请先脱敏。
3. 用 SCP 或 WinSCP 将 iptv.sh 复制到两台路由器的 /tmp/iptv.sh。示例管理地址按实际替换。

```sh
scp -O iptv.sh root@192.168.8.1:/tmp/
ssh root@192.168.8.1
sh /tmp/iptv.sh check
```

检查设备、剩余空间和依赖。新机没有 rtp2httpd 属正常情况。需可用的 HTTPS 证书、正确时间、可访问 GitHub API、Raw 和 Releases。缺 curl 可在固件匹配的软件源执行 opkg update && opkg install curl。脚本内置 awk 编解码，无需安装 base64 或 od。不要混用其他固件的软件源。请用交互式 SSH 终端，每次只运行一个实例。

## 备份和恢复

旧机先确认代理已启用、可播放。执行以下命令，将示例仓库名换成自己的。

```sh
sh /tmp/iptv.sh backup user/iptv-config
```

按提示输入省份、选择运营商、输入城市或线路，最后确认上传。名称用中文、字母、数字、下划线。保持省份写法一致。示例 profiles/广东--电信--广州.iptv。同名再次上传会生成新提交。每种线路都要先从可用的配置备份一次，仓库没有预置频道源。

备份包括 /etc/config/rtp2httpd。在线 M3U 只保存配置中的 URL。若使用本地 M3U，先将文件复制到 /etc/rtp2httpd-local.m3u，在插件中改为 file:///etc/rtp2httpd-local.m3u 并验证可播。只支持这一个本地文件。包编码后须小于 1 MB。其他引用的文件不随包迁移。

新机先接通 IPTV 网络，核对接口名、VLAN、组播和运营商认证。执行

```sh
sh /tmp/iptv.sh restore user/iptv-config
```

依次选择省份、运营商和城市或线路。确认后读取指定 Git 对象，校验内容和 UCI 语法。缺少程序时以 root 下载并执行官方 main 分支的 scripts/install-openwrt.sh，按官方提示选择来源和版本。建议优先使用旧机已验证的版本。已有安装会跳过，不升级。不会改写系统网络、防火墙和 Wi-Fi 配置。

恢复会覆盖代理配置，启用开机启动并重启代理。服务启动失败时尝试回滚文件和服务状态，安装的软件包不回滚。原文件保存在提示的 /tmp/iptv-old.* 目录，重启即清除。进程检查不能证明频道可播放。默认端口下可用 VLC 打开 http://192.168.8.1:5140/playlist.m3u 实测，地址和端口按实际替换。异常时查看 logread -e rtp2httpd。


## LAN 接光猫 iTV、WAN 联网的只读检查

在旧机运行 sh /tmp/iptv.sh audit。无需 GitHub 令牌，不修改配置或重启服务。摘要包含 UCI 选定字段、默认路由、接口、监听端口与防火墙部分规则。已省略订阅地址、密码、密钥和地址值。请再检查自定义接口名、区域名等是否适合分享。摘要省略部分匹配条件，不能单独证明端口可从公网访问。

在线 M3U 链接随配置备份，GitHub 仓库读者可以解码。不要上传含个人凭据的配置到共享仓库。新机恢复前先配置并核实运营商网络及管理入口，restore 不迁移 network、dhcp、wireless 或 firewall。远程操作时不要直接解除 LAN 网桥或修改防火墙。rtp2httpd-opkg 不作为运行配置导入。

## MT300N-V2 双网口部署

适用于已将 WAN（eth0.2）接家庭网、物理 LAN（eth0.1，逻辑接口 wwan）接光猫 iTV 的设备。核实 VLAN 和接口映射后再使用。新机可参阅上方初始化说明。建议在上级路由器给 WAN 设置 DHCP 地址保留，播放器使用 http://设备WAN地址:5140/playlist.m3u。

- 播放时执行 `sh /tmp/iptv.sh diagnose`，检查 wwan、IPv4、交换机端口 1、默认出口及配置可解析性。端口号依赖交换机映射。若原配置解析失败，请运行 verify 验证临时副本。
- 建议部署后关闭闲置无线。先验证 GoodCloud 或有线 SSH 可用，再单独执行 `sh /tmp/iptv.sh wifi-off`。确认后保存并重新加载无线。`wifi-on` 可重新开启射频。迁移命令不会自动关闭无线。
- 仅允许受信任的家庭网段通过 WAN 访问本机 TCP 5140。换网后重新核对地址范围。纯代理模式通常无需 WAN 到 IPTV 的跨区转发。保留 DHCP、组播和已有管理链路。变更后验证直播、回看、在线列表更新及 GoodCloud。
- 发布代码时只提交脚本、文档和测试，使用独立私有仓库存放实际备份。项目不含任何订阅、令牌或真实设备配置。

开发机模拟测试需要 Python 3、jq 和常用 Linux 命令。在项目目录运行 `python3 test.py`。测试使用临时目录及模拟服务，不访问 GitHub。

## 迁移前验证

请先执行 `sh /tmp/iptv.sh verify`。此命令只处理临时文件，无需令牌。对 rtp2httpd 3.17.2 的旧配置，脚本将单个未加引号的 option mcast-rejoin-interval 改成 mcast_rejoin_interval，随后检查 UCI 语法及服务段。重复字段、未知语法或缺少服务段会阻止迁移。备份和恢复使用同一检查。诊断读取原文件，仍可能报告旧配置有错。修正后该选项可能开始生效，请验证换台和长时间播放。

## 可选防火墙调整

仅适用于 firewall.sh 内核对过的已有规则布局。将脚本上传到 /tmp。先运行 `sh /tmp/firewall.sh preview`。确认 WAN 所在私网的所有设备都可信，且不需要家庭设备直连运营商网络，再使用 `sh /tmp/firewall.sh apply`。请保留现场管理途径。只调整匹配的 5140 放行规则为当前 IPv4 私网来源，关闭 WAN 到 IPTV 的跨区转发。保留 NAT、SSH、无线和路由。地址范围按运行时计算，换网后不会自动更新。其他规则或自定义脚本仍可能放行端口。

输入 APPLY 后试用。期间不要同时使用管理后台修改防火墙。确认实际规则、播放、回看和管理功能正常后，120 秒内输入 KEEP 保存。超时或普通退出尝试还原。强制终止进程时不能保证回滚。尚未在 GL 固件实测。请勿在唯一管理通道上试用。
