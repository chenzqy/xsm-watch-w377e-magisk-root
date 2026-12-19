# W377E / XSM_Watch S12 持久 Root 逐步实录

本文记录 2026-12-19 在本机成功的那条路线。偏「工程实录」：先解释每一步为什么做、如何判断成功，再给本次实际用过的命令。

> **适用前提**
> - 设备是 W377E/UWS6137、Android 8.1、user/release-keys、SELinux Enforcing、bootloader locked/green。
> - 已有可用 ADB（shell uid 2000）。
> - 有 Linux 主机（本次为 Kali，root 权限，libusb 可用）。
> - 已经取得**与你硬件匹配**的 FDL1/FDL2 与可恢复开机的 splloader。本次从 S12G W377E PAC 中提取，校验见根 README。
> - 第一次做前请先看 [BACKUP_AND_RESCUE.md](BACKUP_AND_RESCUE.md)，并有另一台电脑可查资料。

为便于复用，命令用变量：

```bash
SERIAL='YOUR_WATCH_SERIAL'
WORK="$HOME/xsm-root"
mkdir -p "$WORK"
cd "$WORK"
```

下文假设工具/文件布局：

```text
$WORK/
├── fdl1-sign.bin              # 35,460 字节
├── fdl2-sign.bin              # 462,580 字节
├── splloader_s12g.img         # 37,316 字节，可开机的已知好 SPL
├── spreadtrum_flash/
│   └── spd_dump
├── Magisk-v27.0.apk
├── boot_orig.bin              # 从自己手表读出
├── boot_patched_raw.img       # 签名中间产物
├── boot_ready.img             # 最终可刷 rooted boot
└── action_sprd_signer/
```

---

## 0. 先认设备，不要先刷东西

```bash
adb devices -l
SERIAL="$(adb get-serialno)"
adb -s "$SERIAL" shell 'getprop ro.product.model; getprop ro.build.display.id; getprop ro.board.platform; getprop ro.boot.hardware; getprop ro.build.version.release; getprop ro.build.version.security_patch; getprop ro.boot.flash.locked; getprop ro.boot.verifiedbootstate; getprop ro.secure; getprop ro.debuggable'
```

本机参考：

```text
XSM_Watch
XNM_W377E_EWD15CBA_V31_XSM_SU12_J0_GB_CN_ZX_IOST_435_256X10B_20250430_1927
sp9832e
uws6137_1h10_64b
8.1.0
2019-11-05
1
green
1
0
```

Magisk 版本本次用 v27.0（27000）。先在正常系统装 App，它此时只是普通应用，**不会自己给 root**：

```bash
adb -s "$SERIAL" install -r Magisk-v27.0.apk
```

期望 `Success`；`pm list packages | grep topjohnwu` 可见 `com.topjohnwu.magisk`。

> 电量建议先充到较充足；自动进入下载模式时不要拔线。第一次成功过程中，读取/修改期间电量约 47%，USB 供电，最终全程顺利。

---

## 1. 编译/准备 Linux 版 `spd_dump`

来源：<https://github.com/ilyakurdyukov/spreadtrum_flash>

```bash
apt-get update
apt-get install -y git build-essential libusb-1.0-0-dev
# 如果 apt 的 libusb 头拉取失败，可单独安装匹配的 libusb-1.0-0-dev .deb

git clone https://github.com/ilyakurdyukov/spreadtrum_flash
cd spreadtrum_flash
make
./spd_dump 2>&1 | head
```

本次试过：

- 串口 `usbserial_generic` 绑定 `Gadget Serial` 反而会干扰/占用；成功阶段已卸载或未绑定该驱动。
- 为了让等待中的进程尽快抓住刚枚举的设备，曾把源代码里的 `#define REOPEN_FREQ 2` 改成 `200`（5 ms 轮询）后重新 `make`。对真正 `bcdDevice=2.02` 的 SPRD3 BROM，主要靠提前启动等待进程；轮询快不是协议前提。
- 有些 fork（如 TomKing062 的 Windows `spd_dump64`）命令语法不同，多了 `exec`、`fdl fdl1`、`r boot` 等。本文使用的是 ilyakurdyukov Linux 版，**不要混用命令语法**。本次该版本不认 `exec` 关键字。

先确认自己的二进制支持哪些操作：

```bash
./spd_dump 2>&1 | head -n 30
# 也可看 README.md 里的 Linux 示例
```

---

## 2. 认识两个完全不同的 `1782:4d00`

### A. 短按充电界面侧键看到的（不是本次可用的 BROM）

- 仅存活约 5 秒；
- `bcdDevice=24.16`；
- `Mfr=1 Product=2`，`Gadget Serial`，`spreadtrum with musb-hdrc`；
- 可能被 `usbserial_generic` 绑成 `/dev/ttyUSB0`；
- 主机发 `0x7e` 无 SPRD3 回应。本次 usbmon 证实前两笔 OUT 传输层成功，但 IN 永远没有数据。

看到这个不要继续盲敲，它不是本次要用的状态。

### B. `adb reboot autodloader` 后看到的（本次可用）

请特别留意**拼写**：`autodloader`（auto + dloader），不是 `autoloader`。

```bash
adb -s "$SERIAL" reboot autodloader
```

正确进入后主机 dmesg/lsusb 特征：

- `idVendor=1782 idProduct=4d00 bcdDevice=2.02`；
- high-speed；
- `Mfr=0 Product=0 SerialNumber=0`；
- `spd_dump` 能看到 `BSL_REP_VER: "SPRD3\0"`，之后 `CMD_CONNECT bootrom`、`SEND fdl1 to 0x5000`、`EXEC FDL1` 等。

---

## 3. 第一轮深刷：读出原厂 boot，并立刻把 splloader 写回

### 3.1 先起等待，再让表重启进 autodloader

终端 A（Kali，root）：

```bash
cd "$WORK/spreadtrum_flash"
./spd_dump --verbose 1 --wait 120 \
  fdl ../fdl1-sign.bin 0x5000 \
  fdl ../fdl2-sign.bin 0x9EFFFE00
```

终端 B（等 A 进入等待后）：

```bash
adb -s "$SERIAL" reboot autodloader
```

本次实际现象：加载 FDL1/FDL2 成功；第一次命令末尾还误跟了 Windows 教程里的 `exec`/读取关键字，Linux 版报未知命令后退出，但 **FDL2 已驻留在手表 RAM，USB 仍枚举为 BROM**。因此后续没有重新上电，而是直接另起不带 `fdl` 的 `spd_dump`，它会连接到已运行的 FDL2。

> 复现提示：先确认日志里已经出现 FDL1/FDL2 成功加载。如果 `spd_dump` 在加载 FDL2 后不退出并停在交互/等待状态，保持该终端，另开终端发后面的 `blk_size/part_size` 命令前先确认工具行为；如它自行退出但 USB 仍是 1782:4d00 bcdDevice=2.02，也可以直接尝试下面的第二条命令。关键判据是**能连到 FDL2 并返回分区信息**。

### 3.2 查询 boot 分区大小并以只读方式读出

```bash
cd "$WORK/spreadtrum_flash"
./spd_dump --verbose 1 blk_size 0x1000 part_size boot
```

本机输出关键行：

```text
FDL2: ...
part_size boot ... 0x2300000
```

> 用 `blk_size 0xffff` 时曾出现 `bad length (81, expected 65541)`；改用 `0x1000` 后每次读取正常。读取慢一点没关系，先求稳定。

读取 boot（起始块 0，长度 `0x2300000`）：

```bash
./spd_dump --verbose 1 blk_size 0x1000 read_part boot 0 0x2300000 boot_orig.bin
ls -l boot_orig.bin
sha256sum boot_orig.bin
xxd -l 64 boot_orig.bin
```

本次结果：

- 文件大小：**36,700,160 字节 = 0x2300000**；
- 开头是 ASCII `DHTB`；
- SHA-256：`fb96aacfb1df92e69bdd36bc5ed101481579ba4a883210b0c868b00aae4352ea`；
- 内部能找到与本机内核构建版本一致的时间戳/`Linux version 4.4.83 ... Wed Apr 30 ... 2025` 特征。

顺手把这份**原厂 boot**复制到至少两个安全位置。它是“刷坏了也能回原厂”的第一道保险。

### 3.3 同一个下载模式会话里，立刻写回已知可用的 splloader 并重启

**这是防止变砖的关键。**不要读完后直接断电/拔线等；教程之所以能稳定回来，是在同一轮 R/W 会话里把 `splloader` 写回并 `reset`。

```bash
./spd_dump --verbose 1 write_part splloader ../splloader_s12g.img reset
```

本次日志关键行：

```text
load_partition: splloader, target: 0x91c4, written: 0x91c4
reset ...
```

`0x91c4 = 37,316`，与 `splloader_s12g.img` 文件大小一致。之后设备 USB 断开、重建为正常的 Android ADB 设备。

```bash
sleep 8
adb devices -l
adb -s "$SERIAL" shell getprop sys.boot_completed
```

本次约十几秒恢复启动。若一直不回来，参考 [BACKUP_AND_RESCUE.md](BACKUP_AND_RESCUE.md) 的下载模式急救，不要反复乱刷其他分区。

---

## 4. 在 Kali 主机上用 Magisk v27 修补原厂 boot

Magisk APK 内有各 ABI 的 native 库与 `boot_patch.sh`。也可以把手表 boot 传回去用 Magisk App 修补；本次采用更可控的主机端脚本修补，便于保留完整日志与哈希。

### 4.1 拆 APK，准备 `magiskboot` 等

```bash
cd "$WORK"
rm -rf magisk_apk magisk_patch
unzip -q Magisk-v27.0.apk -d magisk_apk
mkdir -p magisk_patch
cp magisk_apk/assets/boot_patch.sh magisk_apk/assets/util_functions.sh magisk_apk/assets/stub.apk magisk_patch/
cp magisk_apk/lib/x86_64/libmagiskboot.so  magisk_patch/magiskboot
cp magisk_apk/lib/arm64-v8a/libmagiskinit.so magisk_patch/magiskinit
cp magisk_apk/lib/arm64-v8a/libmagisk64.so  magisk_patch/magisk64
cp magisk_apk/lib/armeabi-v7a/libmagisk32.so magisk_patch/magisk32
chmod +x magisk_patch/magiskboot magisk_patch/magiskinit magisk_patch/magisk64 magisk_patch/magisk32
file magisk_patch/magiskboot magisk_patch/magisk64
```

`magiskboot` 必须能在 x86_64 Kali 本机运行；`magiskinit/magisk64/magisk32` 是要塞进 boot ramdisk 的 Android 侧文件，不要求 Kali 能执行。

### 4.2 让脚本为 arm64 Device 修补

`boot_patch.sh` 会调用 `api_level_arch_detect`，依赖 Android 的 `getprop`。Kali 没有该命令，若不管它可能按错误架构处理。本次直接导出了一个 `getprop` bash 函数供脚本继承；也可以创建 `fakebin/getprop`（注意 `export -f` 的函数未必能被所有子 shell/嵌入 shell 继承，fakebin 更通用）。

本次成功环境等价于：

```bash
cd "$WORK/magisk_patch"
cp ../boot_orig.bin ./boot_orig.bin

# 方式一：本次实际成功用过的函数导出
function getprop { case "$1" in ro.build.version.sdk) echo 27;; ro.product.cpu.abi) echo arm64-v8a;; ro.build.version.release) echo 8.1.0;; esac; }
export -f getprop
BOOTMODE=false OUTFD=1 bash ./boot_patch.sh boot_orig.bin 2>&1 | tee ../patch_boot.log
```

若改用 fakebin：

```bash
# 等价参考（本次未单独重跑，逻辑相同）
mkdir -p fakebin
cat > fakebin/getprop <<'EOF'
#!/bin/sh
case "$1" in
  ro.build.version.sdk) echo 27;;
  ro.product.cpu.abi) echo arm64-v8a;;
  ro.build.version.release) echo 8.1.0;;
esac
EOF
chmod +x fakebin/getprop
PATH="$PWD/fakebin:$PATH" BOOTMODE=false OUTFD=1 bash ./boot_patch.sh boot_orig.bin 2>&1 | tee ../patch_boot.log
```

成功输出为 `new-boot.img`。本次日志包含：`Parsing boot image`、`DHTB_HDR`、ramdisk 修补、生成 `new-boot.img`；大小仍为 **36,700,160 字节**，开头仍是 `DHTB`。

```bash
ls -l new-boot.img
sha256sum new-boot.img
xxd -l 64 new-boot.img
```

**此时不要直接刷 `new-boot.img`。** Magisk 修补了 payload/ramdisk，但原有厂商签名已不匹配；必须按 Unisoc BSP SIGN Legacy 重签。

---

## 5. 用 `action_sprd_signer` 的 Legacy 工具重签 DHTB boot

来源：<https://github.com/ZH-XiJun/action_sprd_signer>。W377e 对应 **BSP SIGN Legacy / DHTB**，不是 avbtool/SPDVBMETA 的 AVB 流程。

### 5.1 理解镜像结构

原厂/修补后的 boot：

```text
[0x000, 512 bytes)  DHTB header
[0x200, ...)       raw Android boot image（magic 'ANDROID!'）
```

DHTB 头偏移 `0x30` 处的小端 u32 是 payload 大小。本次 `new-boot.img` 该值为 `0x12f7014 = 19,886,100`，加 512 字节头应得 19,886,612 字节；但 `imgheaderinsert` 会把未对齐的 raw 镜像按 16 字节向上补齐 padding，所以实际生成 `19,886,624` 字节，再加 `sprd_sign` 的 660 字节证书/签名，最终为 **19,887,284 字节 = 0x12F74B4**。

不能把 Magisk 处理后的整个 36.7MB DHTB 文件再交给 `imgheaderinsert`：它会把 DHTB 当普通二进制再加 512 字节头，产出 36,700,820 字节，比 boot 分区大，而且也嵌套错了。必须只抽 payload 原始 Android boot，再让工具重建合法 DHTB。

### 5.2 抽取 DHTB payload

```bash
cd "$WORK"
python3 - <<'PY'
import struct
src = open('magisk_patch/new-boot.img','rb').read()
assert src[:4] == b'DHTB', 'not DHTB'
payload_len = struct.unpack_from('<I', src, 0x30)[0]
print('payload_len', hex(payload_len), payload_len)
raw = src[0x200:0x200+payload_len]
assert len(raw) == payload_len
assert raw[:8] == b'ANDROID!', 'payload is not Android boot image'
open('boot_patched_raw.img','wb').write(raw)
print('wrote boot_patched_raw.img', len(raw))
PY
xxd -l 32 boot_patched_raw.img   # 应看到 ANDROID!
```

本次应打印 `payload_len 0x12f7014 19886100`，生成 `boot_patched_raw.img` 大小 19,886,100 字节。

### 5.3 `imgheaderinsert` 生成新 DHTB 头

进入解压好的 action_sprd_signer/legacy 目录：

```bash
cd "$WORK/action_sprd_signer/legacy"
./imgheaderinsert "$WORK/boot_patched_raw.img" 0 2>&1 | tee "$WORK/imgheaderinsert.log"
ls -l "$WORK/boot_patched_raw-sign.img"
```

本次结果：输入 raw 19,886,100 字节；工具输出为输入文件同目录的 `<原文件名去掉.img>-sign.img`，实际文件 **19,886,624 字节**，开头 `DHTB`。

> 不要把 `-sign.img` 误以为已经完成全部签名；这只是插入了新 DHTB 头，还需要 `sprd_sign` 的 RSA 签名/CMS。

### 5.4 `sprd_sign` 追加厂商风格签名（就地修改目标文件）

先复制成最终工作文件，避免破坏上一步：

```bash
cd "$WORK/action_sprd_signer/legacy"
cp "$WORK/boot_patched_raw-sign.img" "$WORK/boot_ready.img"
./sprd_sign "$WORK/boot_ready.img" config 2>&1 | tee "$WORK/sprd_sign.log"
ls -l "$WORK/boot_ready.img"
sha256sum "$WORK/boot_ready.img"
```

本次日志摘要：

```text
sign boot ...
sign modem ...
contentcert version: 1
current pubk config/rsa2048_2_pem
...
```

注意：

- `sprd_sign` 使用仓库里 `legacy/config/` 的 `rsa2048_2`（对应公钥 `rsa2048_2_pem`）签名配置与内置私钥。这是公开项目的默认签名，不是从手表提取的 OEM 私钥。
- `sprd_sign` 会在目标文件后追加约 660 字节。不要对已经在原路径生成好的 `-sign.img` 反复重复跑多次；每次应从原始 `boot_patched_raw` 重新生成一套，避免累积追加。
- 本次最终 `boot_ready.img`：**19,887,284 字节**，SHA-256 `a4918bee3be4bed0a872f4979b70adfe2900336af392c03d72386d77c70ef3dd`。

用该 Legacy 签名器签出来的 rooted boot 能否启动，仍取决于自己设备 bootloader 是否接受该 Legacy 签名链；本机接受了，但其他批次/安全策略可能不同。

---

## 6. 第二轮深刷：写 rooted boot + 恢复 splloader + reset

先起等待进程（`printf 'yes\nyes\n'` 用于确认可能出现的写分区提示）：

```bash
cd "$WORK/spreadtrum_flash"
printf 'yes\nyes\n' | ./spd_dump --verbose 1 --wait 300 \
  fdl ../fdl1-sign.bin 0x5000 \
  fdl ../fdl2-sign.bin 0x9EFFFE00 \
  write_part boot ../boot_ready.img \
  write_part splloader ../splloader_s12g.img \
  reset 2>&1 | tee ../flash_root.log
```

另一个终端触发进入 autodloader：

```bash
adb -s "$SERIAL" reboot autodloader
```

本次实际成功日志关键行：

```text
BSL_REP_VER: "SPRD3\0"
...
EXEC FDL1
...
EXEC FDL2
load_partition: boot, target: 0x12f74b4, written: 0x12f74b4
...
load_partition: splloader, target: 0x91c4, written: 0x91c4
reset ...
```

进程返回码 0。设备断开后自动重启；十几秒后 USB 回到正常 Android，新 uptime 上升、`sys.boot_completed=1`。

> 如果你的 `spd_dump` 会在写分区时要求确认，确保输入充足的 `yes`。写完后 `reset` 或手动保持供电等待重启。

---

## 7. 首次启动后授权 ADB Shell 的 `su`

重启完成后先查：

```bash
adb -s "$SERIAL" shell 'ps -A | grep -E "magiskd|topjohnwu"'
adb -s "$SERIAL" shell 'which su; ls -l /sbin/su'
```

本次看见 root 的 `magiskd` 和 `/sbin/su`。但在锁屏/默认策略下第一次 `adb shell su` 出现 `Permission denied`，logcat 中有：

```text
Magisk : su: request rejected (2000)
```

原因是 Magisk 超级用户列表里 `[SharedUID] Shell`（`com.android.shell`，uid 2000）存在且开关是关的（可能是之前失败尝试留下的拒绝策略）。

在手表解锁后操作：

1. 打开 **Magisk** App；主页显示 `当前 27.0 (27000)`、`Ramdisk 是`。
2. 点底部 **超级用户** 标签（屏幕约 `(138, 410)`，以自己分辨率/控件为准）。
3. 找到 `[SharedUID] Shell` / `com.android.shell`。
4. 本次必须先点一下该行展开操作区（会显示通知/日志/撤销），右侧开关才容易点中；点右侧开关使其变蓝打开。

也可以 `adb shell uiautomator dump /sdcard/window.xml` 后查资源 id `com.topjohnwu.magisk:id/policy` 和 `policy_indicator` 的实际 bounds。

随后验证：

```bash
adb -s "$SERIAL" shell 'su -c "id; getenforce; echo ROOT_MARKER_OK"'
```

本次输出：

```text
uid=0(root) gid=0(root) groups=0(root) context=u:r:magisk:s0
Enforcing
ROOT_MARKER_OK
```

**SELinux 仍是 Enforcing**，这是 Magisk 正常在 `u:r:magisk:s0` 域工作的结果，不是把 SELinux 关掉。

---

## 8. 重启后的最终验收与立即备份

```bash
adb -s "$SERIAL" shell 'su -c "id; getenforce"'
adb -s "$SERIAL" shell 'su -c "ls -l /sbin/su /data/adb/magisk 2>&1 | head"'
```

本次关机重启后仍返回 `uid=0(root)`，说明不是临时 root。接下来马上备份各分区（见 [BACKUP_AND_RESCUE.md](BACKUP_AND_RESCUE.md)），尤其是原厂/rooted boot、splloader、各 NV/modem 分区与全分区哈希清单。

如果之后想卸载 root：用 Magisk App 完整卸载并恢复原厂 boot，或深刷已保存的 stock boot + splloader。不要在未备份前随便清 `data`/NV 分区。

---

## 9. 故障速查

| 症状 | 可能原因 | 处理 |
|---|---|---|
| 短按看到 5 秒 1782:4d00 bcdDevice24.16 Gadget Serial | 不是可用 BROM；或 splloader 状态不对/被串口驱动抢 | 不要用该状态盲发；改用 `adb reboot autodloader`；`modprobe -r usbserial` 排除干扰 |
| `spd_dump` 只发 `0x7e` 后 timeout / `ver expected` | 对端未应答，或握手时序/状态不对 | 看 bcdDevice 是否 2.02、Mfr/Product 是否 0、是否真 SPRD3；提前启动 wait 进程 |
| `exec` 报未知命令 | Linux `spd_dump` 不认 Windows 教程里的 exec/短语法 | 按当前工具 README；FDL2 已加载时可另起不带 `fdl` 的连接 |
| `blk_size 0xffff` → `bad length (81, expected 65541)` | 该块长/协议组合在此版本不可用 | 改 `blk_size 0x1000` |
| boot_patch 把设备当 32 位/找不到属性 | Kali 无 `getprop` | 提供 fakebin 或导出 getprop 返回 SDK 27 / arm64-v8a / 8.1.0 |
| 只刷 Magisk `new-boot.img` 后不开机 | 签名不对/没走 DHTB Legacy 重签 | 进下载模式恢复 stock 或刷已正确重签且验证大小的 boot + splloader |
| 写 boot 成功但重启无反应/黑屏 | 可能未写回 splloader | 进 BROM（1782:4d00 bcdDevice2.02）只写 splloader + reset；必要时另备匹配官方固件 |
| 有 root 但 `adb shell su` Permission denied | Magisk Shell 策略关或锁屏拦截 | 解锁，在 Magisk 超级用户里打开 `[SharedUID] Shell`；`su` 请求日志可用 logcat 观察 |
| Magisk 显示已安装但 `su` 命令不存在 | root 未真正写入 boot / 仍启动旧 boot | 检查刷写日志 written 字段、重启后 `/sbin/su` 与 `magiskd` |

---

## 10. 一句话总结

> 真正的突破口不是敲开了某个 CVE 后门，而是：**找到了正确进入 W377E BROM 的方式，读了自己机器的 boot，按 DHTB Legacy 规范重签了 Magisk 修补后的 boot，并在每次 autodloader 深刷时可靠地恢复了 splloader。**
