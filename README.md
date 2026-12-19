# XSM_Watch / 小苏米 S12（W377E / UWS6137）Magisk Root 实战

2026-12-19 对一台小苏米 XSM_Watch（用户实物称 **S12**，软件字段写成 SU12/SU12ProMax）成功取得持久 root：`adb shell su -c id` → `uid=0(root) ... context=u:r:magisk:s0`，SELinux 仍为 `Enforcing`。

本仓库是这次从零摸索到成功的完整复盘：设备识别、失败路线、BROM 深刷、主机端 Magisk 修补、Unisoc BSP Legacy 重签、只读备份与救砖。

> ⚠️ 这是高风险底层操作。`adb reboot autodloader` 会使用 Unisoc 的 autoloader 机制清掉 W377E 的 splloader；**必须准备好兼容的 FDL1/FDL2 和 splloader，并在同一次下载模式会话中写回 splloader + reset**，否则会停在下载模式/黑屏。第一次操作前先读完 [docs/BACKUP_AND_RESCUE.md](docs/BACKUP_AND_RESCUE.md)。
>
> 仓库只包含原创文字、哈希和模板脚本，**不包含**个人分区/NV/IMEI 备份，也不重新分发厂商签名二进制。

---

## 1. 成果与适用范围

成功后的关键状态：

- `/sbin/su` 存在，`magiskd` 以 root 运行；
- Magisk App 版本 v27.0（27000），Ramdisk 显示「是」；
- `adb shell 'su -c "id; getenforce"'` → `uid=0(root) gid=0(root) groups=0(root) context=u:r:magisk:s0`、`Enforcing`；
- 设备重启后仍为 root，boot 分区已实际写入并用 `reset` 退出下载模式。

本机指纹：

| 项目 | 实测值 |
|---|---|
| 产品/型号 | `ro.product.model=XSM_Watch`，`ro.product.manufacturer=SU12` |
| 软件型号字段 | `persist.sys.dw.model=SU12`，`persist.sys.dw.bt_name=SU12ProMax`；用户称 S12 |
| 平台 | `ro.board.platform=sp9832e`，`ro.boot.hardware=uws6137_1h10_64b` |
| Android / SDK | 8.1.0 / 27 |
| 内核 | 4.4.83，#1 SMP PREEMPT，aarch64，构建于 2025-04-30 |
| 构建显示 | `ro.build.display.id=XNM_W377E_EWD15CBA_V31_XSM_SU12_J0_GB_CN_ZX_IOST_435_256X10B_20250430_1927` |
| 安全状态 | user/release-keys、`ro.secure=1`、`ro.debuggable=0`、`ro.adb.secure=1` |
| Bootloader | `ro.boot.flash.locked=1`，`ro.boot.verifiedbootstate=green` |
| SELinux | Enforcing |
| 存储显示 | `ro.ramsize=4096M`，但 `persist.sys.dw.fake.5g=true`、`persist.sys.dw.fake.rom=256`、`persist.sys.rom.fake=1` 等字段明显是营销伪装，以硬件指纹为准 |

这是 W377E/UWS6137（SC9832E 系列，Android 8.1）方案。相近 W377E 手表可参考思路，但**分区表、splloader、boot 镜像、签名配置必须按自己机器核对**，不要照抄别的型号。

---

## 2. 一张图看懂成功路线

```text
未 root 的原厂系统（ADB uid=2000，BL 锁，SELinux Enforcing）
  │  安装 Magisk-v27.0.apk（此时只是普通 App，尚未有 root）
  ▼
adb reboot autodloader           ← 注意拼写：auto-dloader（多一个 d）
  ▼
真 BROM：USB 1782:4d00，bcdDevice=2.02，高速，Mfr/Product 为空
  │  主机 spd_dump + libusb：
  │  fdl fdl1-sign.bin  0x5000
  │  fdl fdl2-sign.bin  0x9EFFFE00
  ├─ 只读读出原厂 boot（36,700,160 字节，DHTB 签名）
  ├─ 同轮把已知可用的 S12G W377E splloader 写回 splloader 并 reset
  ▼
设备能正常重启回系统
  ▼
Kali 主机用 Magisk v27 的 magiskboot/boot_patch.sh 修补 boot_orig.bin
  │  输出 new-boot.img（未正确签名，不能直接刷）
  ▼
用 action_sprd_signer 的 BSP SIGN Legacy：
  │  imgheaderinsert（加 512B DHTB 头）→ sprd_sign（追加 660B 签名）
  ▼
得到 19,887,284 字节的签名 rooted boot
  ▼
再次 adb reboot autodloader
  │  spd_dump：fdl fdl1/fdl2 → write_part boot boot_ready.img
  │            → write_part splloader splloader_s12g.img → reset
  ▼
重启成功；Magisk App → 超级用户 → 打开 [SharedUID] Shell
  ▼
ADB su 成功，root 持久化完成
```

---

## 3. 三个最关键的发现

### 3.1 短按电源看到的 `Gadget Serial` 不是能握手的 BROM

在 10% 充电界面短按侧键，Kali 只看到约 5 秒的 `1782:4d00`、`bcdDevice=24.16`、`Mfr=1 Product=2 Gadget Serial`、`spreadtrum with musb-hdrc`。用 usbmon 抓到主机发出的 `0x7e` OUT 前两包传输层成功，但 EP5 IN 永远 NAK、随后 OUT 也超时；自写 libusb 程序连续探测同样没有任何回复。**这不是适合 `spd_dump` 的 BROM 状态。**

真正由 `adb reboot autodloader` 进入的是：

- `idVendor=1782 idProduct=4d00 bcdDevice=2.02`；
- USB high-speed；
- `Mfr=0 Product=0 SerialNumber=0`；
- `spd_dump` 日志返回 `BSL_REP_VER: "SPRD3\0"`，随后 `CHECK_BAUD bootrom`、`CMD_CONNECT bootrom`、`SEND fdl1 to 0x5000`、`EXEC FDL1` 等。

**认准 `bcdDevice=2.02` 和 SPRD3 握手。** 不要浪费时间让串口驱动或重试客户端去敲那个 24.16 的 gadget。

### 3.2 `autodloader` 会清 splloader，必须同轮回写

- 拼写是 `adb reboot autodloader`；写成 `autoloader` 在本次只表现为普通重启。
- W377E 的 `splloader` 分区需要恢复；刷完后要写回已知可开机的 `u-boot-spl-16k-sign.bin`（本文称 `splloader_s12g.img`，37,316 字节）。
- 实测有效的最终写入顺序：`write_part boot <已签名 rooted boot>` → `write_part splloader <splloader_s12g.img>` → `reset`。两次写入都出现在同一轮日志并成功后才重启。
- 如果只刷 boot 或中途拔线没有写 splloader，可能黑屏/只能停在下载模式。具体急救见 [docs/BACKUP_AND_RESCUE.md](docs/BACKUP_AND_RESCUE.md)。

### 3.3 本机是 **BSP SIGN Legacy / DHTB**，不是 AVB vbmeta

- 本机分区中没有可用的 AVB vbmeta 签名链；实际读出的 `vbmeta`、`vbmeta_bak` 整个分区为全 0。
- boot 头是 ASCII `DHTB`。只做 Magisk 修补得到的 new-boot.img 直接刷会校验失败/变砖；必须重签，且不是用 `SPDVbmetaSigner` 那套 AVB 流程。
- 我们使用 [ZH-XiJun/action_sprd_signer](https://github.com/ZH-XiJun/action_sprd_signer) 的 `legacy/`：`imgheaderinsert` + `sprd_sign`，使用仓库自带的 `config/rsa2048_2_pem` 配置。最终签名 boot 为 **19,887,284 字节（0x12F74B4）**，日志写到 boot 分区 `target: 0x12f74b4, written: 0x12f74b4`。

---

## 4. 详细文档

- **[docs/ROOT_WALKTHROUGH.md](docs/ROOT_WALKTHROUGH.md)** — 从准备、读原厂 boot、Magisk 主机端修补、重签、深刷到授权 Shell 的逐步命令与实测输出。
- **[docs/DEAD_ENDS.md](docs/DEAD_ENDS.md)** — 走过的弯路：假 BROM、串口驱动/重试、`cmd_skt`/EngineerMode、testkey/platform 签名、CVE 评估等。
- **[docs/BACKUP_AND_RESCUE.md](docs/BACKUP_AND_RESCUE.md)** — 原厂/已 root boot、低层分区备份、NV/IMEI 为什么不能乱写、恢复脚本设计。
- **[scripts/](scripts/)** — 脱敏后的备份、恢复与哈希模板脚本。

---

## 5. 通用资源（需要自行下载，仓库不镜像）

| 资源 | 地址/说明 |
|---|---|
| Magisk v27.0 | <https://github.com/topjohnwu/Magisk/releases/tag/v27.0>（本次 APK SHA-256 `f511bd33d3242911d05b0939f910a3133ef2ba0e0ff1e098128f9f3cd0c16610`） |
| `spd_dump`（Linux，libusb） | <https://github.com/ilyakurdyukov/spreadtrum_flash>（需要 `libusb-1.0-0-dev`、编译工具） |
| Unisoc BSP/Legacy 签名器 | <https://github.com/ZH-XiJun/action_sprd_signer> |
| W377E 公开固件线索 | AILIFE Google Drive 文件夹 <https://drive.google.com/drive/folders/1hdHJn9IWw6jFRBa3GhDNfJeGLd6YMnot>，内含 S12G 等同平台固件。**只用了其中的 FDL1/FDL2/splloader**，没有整包刷机。 |
| 视频教程（不同 spd_dump64 语法） | Bilibili BV `BV1Cyeqz2EfZ`（SU9 W377E Magisk root），核心同样是 autoloader 后读 boot + 写回 splloader，再修补/在线签名、刷 boot+splloader。 |
| W377E 只读备份讨论 | <https://discourse.fullandroidwatch.org/t/75290> |
| 已研究但未采用的 Unisoc EngineerMode 路线 | <https://github.com/Skorpion96/unisoc-su>（依赖工程模式里的 Adb Shell Activity 或同域执行点；本机旧 APK 无此入口） |

本次从 `DW_W377E_EW12EEA_V31_BDZ_S12G_H0_GB_FL_ZX_NOAPP_44_256X24B_EUR_320X385_V01_20240828_1534.pac` 提取的通用文件校验：

| 文件 | 大小 | SHA-256 |
|---|---:|---|
| `fdl1-sign.bin`（FDL1，加载地址 `0x5000`） | 35,460 | `f7ad35b8cb515bce076e167351662f6e844909985e5304d3a5e0ee60c6ce2288` |
| `fdl2-sign.bin`（FDL2，加载地址 `0x9EFFFE00`） | 462,580 | `fac25fe2950f00e2178f0ff9287ff320a65800e9484bd01009123293ef3b0bbc` |
| `splloader_s12g.img`（= PAC 的 `u-boot-spl-16k-sign.bin`） | 37,316 | `46440ea61d0727f894644f1ce5fe2bee5b58349462e805ad8a05a50632d06ed5` |

> S12G 是 EU/320×385 版本，是本机 S12 CN（368×448）的同 SoC 固件。**不要把它整包刷进另一台屏/地区/校准不同的表**；恢复通常只需要匹配的 FDL/splloader，boot 应从自己机器读出并备份。

---

## 6. 关于 U 盘里的救砖备份能不能公开发

本次另存了一套完整私有救砖包（30 个分区原始镜像、原厂 boot、已签名 root boot、FDL1/FDL2/splloader、日志、脚本与校验和），并已校验通过。**不建议、也没有把整套原始包发到公开仓库**：

1. `prodnv`、`l_fixnv1/2`、`l_runtimenv1/2`、`l_deltanv`、`l_modem`、`wcnmodem`、`persist`、`customex` 等含本机唯一 IMEI/射频校准/序列相关信息，公开会泄露自己的设备身份，写进别的表也可能导致无信号或更大故障。
2. 原厂/已签名 boot、splloader、FDL 等是设备特定的厂商代码或签名材料，可能受版权/分发条款限制，且对其他人的表未必匹配。
3. 别人的表恢复开机需要**它自己的** boot/NV 或匹配的官方固件；不能靠把一个人的 NV 备份刷到另一个人的设备上来恢复。

真正适合公开的是**方法、设备指纹、工具版本、哈希、脱敏脚本和可复用的小型加载器信息**。如果之后想公开通用 FDL/splloader，建议单独做不含个人 NV、boot、userdata 的 release，并注明来源与适用硬件名。

---

## 7. 许可

原创文字与脚本采用 MIT License；Magisk、spd_dump、action_sprd_signer 等第三方资源遵循各自许可。
