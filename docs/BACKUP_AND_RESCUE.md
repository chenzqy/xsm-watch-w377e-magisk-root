# 备份、U盘存档与救砖

本文说明这次成功后保存了什么、U盘上的私有救砖包是什么、公开仓库为什么不原样上传它，以及自己或别人变砖时该怎么做。

## 1. 已经保存的两份东西

### 1.1 Kali 原目录

`/root/xsm/XSM_Watch_RESCUE_20261219/`（脱敏结构，真实目录约309MB，含固件副本和工具）：

```text
XSM_Watch_RESCUE_20261219/
├── README_RESCUE.md
├── raw_backup/             # root 后以 dd 只读备份的 30 个低层分区镜像（共约195MB）
├── stock_boot/
│   └── boot_orig.bin       # 从自己表读出的原厂 DHTB boot，36,700,160 字节
├── magisk/
│   ├── boot_patched_raw.img
│   ├── boot_ready.img      # 用 BSP Legacy 重签后的 rooted boot
│   └── Magisk-v27.0.apk
├── firmware/               # FDL1/FDL2/splloader_s12g.img + 适用说明 + 哈希
├── tools/                  # spd_dump（Linux）等
├── scripts/                # 本次用的辅助脚本/命令
├── logs/                   # 挂载、读分区、签名、刷写、校验日志
└── checksums/
    └── SHA256SUMS          # 全部文件 SHA-256
```

配套压缩包位于 `/root/xsm/XSM_Watch_RESCUE_20261219.tar.gz`：

- 大小：**101,783,578 字节**（约97.1 MiB /98MB）；
- SHA-256：`0dea1c69302093e30055d4be79fce61a5ab839d6d7fe06576b8d9178d1a37e2a`；
- `.sha256` 文件内容为上述哈希 + 两空格 + 文件名。

### 1.2 金士顿 U 盘（本次已校验）

U盘（vfat，卷标 `KINGSTON`，约231G，原有约80G数据未动，其中已有与手表无关的 `dsh-keys`、加密快照等）上已复制：

```text
/mnt/kingston/
├── XSM_Watch_RESCUE_20261219.tar.gz              # 与源哈希一致
├── XSM_Watch_RESCUE_20261219.tar.gz.sha256
└── XSM_Watch_RESCUE_20261219/
    └── ... 51 个文件，checksums/SHA256SUMS 的 49 项全部校验通过
```

在 U 盘上执行 `sha256sum -c checksums/SHA256SUMS`：**49 成功、0 失败**；`sync` 后 `umount` 成功，已安全弹出。

Windows 侧核验（插好后 PowerShell）：

```powershell
Get-FileHash X:\XSM_Watch_RESCUE_20261219.tar.gz -Algorithm SHA256
# 应等于 0DEA1C69302093E30055D4BE79FCE61A5AB839D6D7FE06576B8D9178D1A37E2A
Get-ChildItem X:\XSM_Watch_RESCUE_20261219 -Recurse -File | Measure-Object
# 应看到约51个文件；如装有 Git Bash/7zip 可进一步按 checksums 验证
```

## 2. 为什么 U 盘里要备份这么多低层分区

Root 后以只读方式 `dd` 了 30 个分区，覆盖启动链、系统、基带/NV/校准等。常见备份对象及作用：

| 分区类型 | 例子 | 用途/风险 |
|---|---|---|
| 启动链 | `splloader`、`uboot`/`u-boot`、`boot`、`recovery`、`trustos`/`tos`、`sml` 等 | 救黑屏/恢复原厂 boot；**写错 splloader 会开机黑屏** |
| 签名/校验 | `vbmeta`、`vbmeta_bak`（本机实测该两分区为全0，实际走 DHTB boot legacy 验签） | 备份原样，不要凭空写 AVB 镜像 |
| 系统/框架/配置 | `system`、`vendor`、`customex`、`persist` 等 | 系统损坏、调试；persist 内含传感器/显示等校准 |
| 基带/IMEI/射频校准 | `l_fixnv1`、`l_fixnv2`、`l_runtimenv1`、`l_runtimenv2`、`l_deltanv`、`l_modem`/`modem`、`wcnmodem` 及可能的备份分区 | **含唯一 IMEI/校准，敏感；写错会导致无信号/永久损坏** |
| 其他存储器/用户相关 | `misc`/`miscdata`、`prodnv`、`cache`、`userdata` 等 | 按需备份；userdata 含个人数据，绝不公开 |

准确的分区名单、每个镜像的大小与 SHA-256 在私有包的 `README_RESCUE.md` 和 `checksums/SHA256SUMS` 里。

## 3. 为什么这些原始数据不适合挂到公开 GitHub

1. **隐私/唯一身份**：`prodnv`、`l_fixnv*`、`l_runtimenv*`、`l_modem`/`wcnmodem`、`persist` 等含本机唯一 IMEI、射频校准、序列相关信息。上传公开等于把自己的设备身份交给全世界，还可能被误刷导致无信号。
2. **别人的设备不能直接刷你的 NV/boot**：即使都是 W377E，S12/S12G/SU10/其他壳厂在屏幕、分区大小、摄像头、传感器校准、地区基带上都可能不同。把本机 `boot_ready.img`/`raw_backup` 写到另一块表，轻则不开机/触屏显示异常，重则射频/存储配置不匹配。
3. **版权/许可**：原厂 `boot_orig.bin`/signed rooted boot、splloader、FDL 属于厂商固件/签名组件；仓库作者无权把整套原始厂商二进制公开再分发。
4. **公开仓库不该含个人数据**：U盘里还有与手表无关的加密快照/私钥材料（本次没有动它们）；更不应上传到GitHub。

因此本公开仓库只放：设备识别方法、成功步骤、失败路线、分区作用、哈希、脱敏模板脚本和上游工具链接。**原厂 boot / rooted boot / 30分区 raw 镜像留私有备份，不提交进仓库。**

## 4. 别人 Root 坏了，能否用这些数据恢复？

分情况：

### 4.1 能直接用的是“方法与通用启动工具”

- 仓库的 [ROOT_WALKTHROUGH.md](ROOT_WALKTHROUGH.md) 教如何判断真 BROM、读自己机器的 boot、重签、深刷并同轮回写 splloader。
- 同平台 W377E 可以借鉴我们的 FDL1/FDL2/splloader 来源线索和哈希，在自己风险判断后使用；但先核对硬件/批次。S12G 固件是 EU/320×385，本机是 CN/368×448，只用了其中的 FDL/splloader，不整包刷。
- 如果对方只是 Magisk `su` 被拒/启动loop，可以按指南打开 Shell 授权或恢复原厂/重签正确 boot。

### 4.2 不能把本机私有 NV/boot 原封不动写给别人

- 对方的 boot 最好从**他自己还没坏时的原厂分区/官方固件**来。若只是 boot 校验失败，用匹配原厂/正确重签的 boot + splloader 可救；不该刷本机 `prodnv/l_fixnv`。
- 如果真的只有下载模式，需先确认是 bcdDevice2.02 的真 BROM，有匹配 FDL1/FDL2，再只写 boot/splloader，保守方案是重刷匹配官方固件（会清数据）。
- 本机这份私有 kit 主要是给**自己这台表**救砖/回滚和留证；不是通用刷机包。

### 4.3 下次自己这台变砖时怎么用

- 情况A：还能进 Android 但 root/Magisk 有问题 → 先备份当前能读的数据，尝试 Magisk 卸载/恢复 stock boot；或直接按下面深刷恢复。
- 情况B：黑屏/无 Android，但插USB能进 autoloader BROM（可用 `adb reboot autodloader` 或断电/按键/四点线）→ 在 Linux 上用 `spd_dump` 加载已知好的 FDL1/FDL2，写回 `stock_boot/boot_orig.bin`（回原厂）或 `magisk/boot_ready.img`（回 root），然后 `write_part splloader firmware/splloader_s12g.img reset`。
- 情况C：连BROM都不进/只枚举异常 → 检查线/电源/USB口，尝试断电再上电、四点线进 BROM；不要乱短接。

> 每次深刷前确认：
> 1. 日志显示 SPRD3 / EXEC FDL1 / EXEC FDL2；
> 2. `blk_size 0x1000`；
> 3. `boot_ready.img` 大小 19,887,284（0x12F74B4），或 `boot_orig.bin` 36,700,160（0x2300000）；
> 4. 同一条命令中写完 `splloader` 再 `reset`，不要中途拔线。

## 5. 恢复原厂 boot 的模板命令

```bash
KIT="$HOME/xsm/XSM_Watch_RESCUE_20261219"
cd "$HOME/xsm/spreadtrum_flash"

printf 'yes\nyes\n' | sudo ./spd_dump --verbose 1 --wait 300 \
  fdl "$KIT/firmware/fdl1-sign.bin" 0x5000 \
  fdl "$KIT/firmware/fdl2-sign.bin" 0x9EFFFE00 \
  write_part boot "$KIT/stock_boot/boot_orig.bin" \
  write_part splloader "$KIT/firmware/splloader_s12g.img" \
  reset 2>&1 | tee "$HOME/restore_stock.log"
```

另一个终端在等待开始后 `adb reboot autodloader`；若 Android 已不能启动，则按 OFF/四点线进入下载模式后重新上电。

恢复 root 版只需把 `stock_boot/boot_orig.bin` 换成 `magisk/boot_ready.img`。

## 6. 日常应该再补的保险

1. 把 U盘整个目录再复制一份到另一块离线硬盘/加密云盘；U盘会丢也会坏。
2. 将 `boot_orig.bin`、`boot_ready.img`、`splloader_s12g.img` 的 SHA-256 另行抄在安全处。
3. 不要只留 rooted boot 不留 stock boot；刷 root 后用 Magisk 的备份/恢复功能及自己的 dd 备份双保险。
4. 如果厂商有官方完整固件包，留一份与设备硬件版本匹配的原始 PAC；记录其来源、SHA-256 和适用型号/地区/屏幕。
5. 不公开上传 `raw_backup`、个人 `userdata`、U盘无关密钥文件。

## 7. 相关模板脚本

- [scripts/backup_partitions.sh](../scripts/backup_partitions.sh)：root 后只读备份分区到电脑并生成 SHA256（需确认自己的分区清单）。
- [scripts/restore_boot.sh](../scripts/restore_boot.sh)：从私有 kit 恢复原厂或 rooted boot，并同轮恢复 splloader。
- [scripts/extract_dhtb_payload.py](../scripts/extract_dhtb_payload.py)：从 Magisk 修补后的 DHTB boot 抽出原始 Android boot payload，交给 `imgheaderinsert` 重签。

> 这些脚本是基于本次成功命令整理的模板，**未在别台设备上验证**；运行前请逐行读、按自己的型号/分区清单/路径修改。
