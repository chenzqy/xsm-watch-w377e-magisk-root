# 脚本说明（模板）

这三个脚本是根据 2026-12-19 本机成功流程整理的**脱敏模板**，未在其他设备重跑；请先读懂再改路径/型号/分区列表。

## extract_dhtb_payload.py

在 Kali/Python 3 上从 Magisk 修补后的 `new-boot.img`（DHTB 封装）抽出原始 `ANDROID!` payload：

```bash
python3 scripts/extract_dhtb_payload.py magisk_patch/new-boot.img boot_patched_raw.img
# 然后用 action_sprd_signer/legacy 的 imgheaderinsert + sprd_sign
```

预期该 XSM_Watch 输出的 payload 为 19,886,100 字节。

## backup_partitions.sh

需要已 root，且已在手表 Magisk → 超级用户打开 `[SharedUID] Shell`。脚本只执行 dd 读取和 adb pull，不写块设备。

```bash
chmod +x scripts/backup_partitions.sh
SERIAL=YOUR_SERIAL OUTDIR=./my_private_backup bash scripts/backup_partitions.sh
# 也可 PARTITIONS="boot splloader ..." 覆盖默认清单
```

注意：

- 默认只备份启动链、NV/基带/校准和 part/misc 等约20个较小关键分区，不会自动 dd 整个 `system/vendor/userdata`。需要完整镜像时用 `PARTITIONS` 按需添加（确保输出盘空间足够）。
- 若 `BYNAME` 路径不同，先 `adb shell 'su -c ls /dev/block/by-name'` 或查看自己设备的 by-name 目录后设置 `BYNAME=`。
- 备份含唯一 IMEI/校准信息，**只放私有离线盘，绝不要 commit/push**。

## restore_boot.sh

**会写 boot+splloader 并 reset**，只在同型号同一设备恢复时用。默认 `MODE=stock` 回原厂；`MODE=root` 回已知可用的 rooted boot。

先由 root 拥有私有 kit，并编辑/设置 `KIT`、`SPD_DUMP`：

```bash
KIT="$HOME/xsm/XSM_Watch_RESCUE_20261219"
SPD_DUMP="$HOME/xsm/spreadtrum_flash/spd_dump"
# 1) 启动等待（脚本会校验 boot 大小与 SHA-256）
sudo -E CONFIRM=YES MODE=stock KIT="$KIT" SPD_DUMP="$SPD_DUMP" bash scripts/restore_boot.sh
# 2) 在另一终端（或另一台机器）： adb -s YOUR_SERIAL reboot autodloader
```

脚本只在 root 下跑，`CONFIRM=YES` 是防误触门槛；执行前请再看 [../docs/BACKUP_AND_RESCUE.md](../docs/BACKUP_AND_RESCUE.md)。
