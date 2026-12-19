# 后续进展：XSM_Watch / W377E 解除 BootLoader 锁定状态（2026-12-19）

> 这是 [`README.md`](../README.md) 所述 Magisk root 之后的第二阶段实验记录，不是原厂官方解锁。目标机为本次实测的 XSM_Watch（用户称小苏米 S12，W377E / UWS6137，Android 8.1，构建 `XNM_W377E_..._20250430_1927`）。其他批次、S12G、其他 W377E 固件不要直接套用地址或镜像。

## 1. 最终实测结果

正常重启 **两次** 后均由 ADB 读到：

```text
ro.boot.flash.locked = 0
ro.boot.verifiedbootstate = green
sys.oem_unlock_allowed = 1
/proc/cmdline 含: androidboot.verifiedbootstate=green androidboot.flash.locked=0
su -c id      -> uid=0(root) gid=0(root) groups=0(root) context=u:r:magisk:s0
getenforce    -> Enforcing
```

主 `uboot` 分区回读 SHA-256 与写入的修补重签镜像一致；原 Magisk root 保留。这里不是官方 RSA token / 熔丝解锁，而是用公开泄露的展锐 BSP Legacy 签名材料，给 **最小修改过的 U-Boot** 重签并写入主分区，让 SPL 验签通过，并由修改后的 U-Boot 把设备判为 UNLOCK。官方解锁常见 orange state 并未出现；本机仍是 green，但 bootloader 自己传给内核的 `flash.locked` 已为 0。没有在 fastboot 模式实机执行 flash；U-Boot 反汇编显示其 fastboot 命令检查调用同一个锁状态函数并据此走放行分支。

## 2. 为什么不能只签官方 token

前一轮实验已确认：

- 本机 U-Boot/FDL2 内置 `fastboot oem get_identifier_token`、`unlock_bootloader` 和相应 RSA 校验；
- 用 `unisoc-unlock` 的 `rsa4096_vbmeta.pem` 签发 token，工具能取 token 并发送签名，但 U-Boot 返回 `FAIL: Unlock bootloader fail.`；这不是传输/解析失败，而是固件不信任那把公开的 vbmeta RSA4096 key；
- 通过 root 的 Android Binder 可以让 `sys.oem_unlock_allowed=1`，但这只改变 Android 侧策略，不足以让 U-Boot 接受错误签名。

## 3. 从 CVE-2022-38694 到本机 FDL/U-Boot 静态分析

仅把它作为恢复/研究入口：通过 `adb reboot autodloader` 进真 BROM，使用 sc9820e/sc9832e 的 `exec_addr 0x4ee8` 运行 FDL，保存原厂分区并在同轮写回 splloader。每次 `autodloader` 都会清 splloader；如果实验 FDL 没写好 splloader，可让设备继续停在 FDL2，再用不带 fdl 参数的 `spd_dump write_part splloader ... reset` attach 恢复。

从本机救援备份解包：

| 对象 | 去 DHTB 后 raw | runtime base | 说明 |
|---|---:|---:|---|
| FDL1 | 34,256 B | `0x5200` | 作为 unsigned FDL1 运行前，在 signed file offset `0x62a4` 将校验调用打桩为 `mov w0,#0` |
| FDL2 | 461,376 B | `0x9f000000` | 与 U-Boot 同源但并非相同镜像，偏移不可直接套 |
| U-Boot | 456,528 B | `0x9f000000` | 执行验证的 bootloader，也是本条路线的补丁对象 |
| splloader | 36,112 B | — | 必须是本机可用的 S12G `splloader_s12g.img`；没有拿 S12G 整包直刷 |

原厂 DHTB 镜像布局：前 `0x200` 字节是头（含 `payload_size` 等），之后是 raw payload，镜像尾部另有签名/证书数据；不能直接用整分区 1 MiB 当 raw 重签再写回（会超出 boot 分区，U-Boot 本身也需保持 DHTB payload 大小）。本机 U-Boot DHTB `payload_size=0x6f750`，raw 后补零至 1 MiB 写整分区。

### U-Boot 的最小补丁

U-Boot raw payload 对应 runtime `0x9f000000`。一个很短的锁状态路径：

- `0x9f04b000` 为 U-Boot 的 `load_lock_flag` 风格函数：读取 `miscdata` 的 512 字节，调用 `0x9f017d84`，根据返回值设置全局 `0x9f1b5810`；
- 原厂 `0x9f017d84` 是两指令桩：`mov w0,#0xffffffff; ret`（机器码 `00 00 80 12 c0 03 5f d6`），使加载函数得到 0（locked）；
- 在 raw offset `0x17d84`（加 DHTB 头后 file offset `0x17f84`）改为 `mov w0,#0; ret`（`00 00 80 52 c0 03 5f d6`），加载函数随后写入 1（UNLOCK）并返回 1；
- 反汇编中有多个调用者检查该返回值，例如 `0x9f01a9b8`、`0x9f01b450` 的 `cbnz w0` 跳过 “Flashing Lock Flag is locked” 错误，`0x9f01b704` 的 `cbnz w0` 走放行分支。`0x9f017d70` 附近的函数把 `androidboot.flash.locked=0` 放入 bootargs。

只改这 8 字节中的立即数，其它逻辑保持原厂，然后重新签名。

## 4. 用公开 BSP Legacy 签名材料重新签名 U-Boot

参见 [`action_sprd_signer`](https://github.com/ZH-XiJun/action_sprd_signer) 的 `legacy/`。实测关键点：

1. 取原厂 raw U-Boot payload 456,528 B，在副本上打补丁；修补 raw SHA-256 `fada71539408a690688e75a1e76348f020c479ebff6811038deb4115b2da9d4e`。
2. `imgheaderinsert <patched_raw> 0`：生成带空 hash 区 DHTB 头的 `*-sign.img`，大小 457,040 B。
3. 把该 wrapper **复制为文件名 `u-boot-sign.bin`**，运行 `sprd_sign u-boot-sign.bin config`。签名器的类型选择与文件名有关：含 `u-boot` 时走 `sign fdl2/uboot`，使用 `rsa2048_1`（并显示 next pubk `rsa2048_2`）；用 `boot_ready.img`/`u-boot.bin` 等名称会走 `sign boot/modem`，用 `rsa2048_2`。文件名不对即使退出码 0，产出也不是目标类型。
4. 重签产物 457,732 B，SHA-256 `6a47d48fc6859e614b9a53ba29a8f157aad317f358502eb0418d55f3fcf0a192`。用零补齐到 1,048,576 B 的整分区镜像 SHA-256 `90f11ce27fd60dad6bcf330651cfc7050e810d40e0fe609a2839eb340f838da9`。
5. 验证密钥匹配的旁证：用同一工具给未修改的原厂 raw U-Boot 重签，其输出前 457,468 字节与原厂 U-Boot（含证书、签名）逐字节一致，只在扩展尾部处出现差异；这也解释了为何旧 boot 的 BSP Legacy 签名成功不是偶然。原始分区尾部比工具产物多 80 字节，但修补版成功启动说明该扩展尾部不是本机 SPL 接受所必需的。

仓库不重新分发修补后的厂商 bootloader 二进制；持有设备原始备份的研究者可按上述步骤生成并比对哈希。

## 5. 本次实际写入

Kali root，手表 ADB 在线且电池充足。后台启动等待器（实际成功路径使用了本地实验 FDL1/FDL2；这不代表它们是重签路线的最小必要集合）：

```bash
printf "yes\nyes\n" | timeout -k 3 180 ./spd_dump_cve --verbose 1 --wait 150 \
  exec_addr 0x4ee8 custom_exec_no_verify_4ee8.bin \
  fdl w377/fdl1-dl.bin 0x5000 \
  fdl w377/fdl2-dl.bin 0x9EFFFE00 \
  write_part uboot /root/xsm/bl_research/w377/unlock_uboot/uboot_unlock_signed_payload.img \
  write_part splloader /root/xsm/s12g_fdl/splloader_s12g.img \
  reset > unlock_flash1.log 2>&1
```

约 2 秒后 `adb reboot autodloader`。结果：

```text
load_partition: uboot, target: 0x100000, written: 0x100000
load_partition: splloader, target: 0x91c4, written: 0x91c4
reset ACK -> ADB 恢复
```

每个 `write_part` 要各回一个 `yes`；少一个可能 rc=1 且停在 FDL2。本次成功日志里仍有 FDL2 对某高级命令输出的通用 `FDL2: incompatible partition`，但实际各写分区均完整写入并 reset。重启后 root 回读 `uboot` 的 SHA-256 为 `90f11ce...f838da9`，与送入镜像一致；连续两次正常重启后 `ro.boot.flash.locked` 仍为 0，root 仍有效。

## 6. 回滚与风险

- 实验前已保存完整 30 分区救砖包；主 `uboot_bak` 仍为原厂签名镜像，SHA-256 `31b4a30c7900c9e66d74e308440d3eb3afd2a5831dfa2dd00f97a599f88b12b0`。主 `uboot` 写入的是重签修补版，`boot` 是既有 Magisk 签名 boot。
- 回滚思路是把原厂 `uboot` 与兼容 splloader 写回：`write_part uboot <原厂 uboot 1MiB> write_part splloader <splloader_s12g.img> reset`。未实测回滚到 stock 后再 root，但分区内容和写入方法与之前成功写 splloader/boot 相同。不要用 S12G 的整包 uboot 替换本机分区。
- 这是依赖签名材料泄露和同型号同构建偏移的持久 bootloader 补丁，并非不可逆硬件解锁。对版本差异的 U-Boot 套用 offset `0x17d84` 可能直接无法启动；必须先 `objdump` 验证原指令与函数逻辑，并拥有可用 BROM/FDL 恢复通路。
- 本次未测试 fastboot 模式实机写入。若后续要验证，建议先准备可恢复测试点，不要一开始刷未知 bootloader 变体。底线仍是能进入 BROM 并恢复原始 `uboot`、`splloader` 与 boot。

## 7. 本地证据

所有实验产物与哈希保存在 Kali `/root/xsm/XSM_Watch_UNLOCK_ARTIFACTS_20261219/`，另有归档 `/root/xsm/XSM_Watch_UNLOCK_ARTIFACTS_20261219.tar.gz`（1,161,747 B，SHA-256 `02238c3155b17499a658068fb9f32309dbf92ff823131fb3629746d6ce138977`），副本在 Windows 工作区同名 `.tar.gz`。归档包含修补 raw/signed/padded U-Boot、实验 FDL/工具、成功日志与回读镜像/哈希，**不包含** 原始私钥、NV/IMEI 或完整个人分区备份；私人救砖包仍只离线保存，不发布。
