# 失败路线与避坑记录（2026-12-19）

记录这台 XSM_Watch（W377E/UWS6137，Android 8.1，2019-11-05 安全补丁，BL锁定）在成功刷入 Magisk boot 之前试过/评估过的路线。保留这些是为了让后来者少走弯路；不代表其他 W377E 批次情况完全相同。

## 1. Android 层直接提权基本没戏

- `adb root`：`adbd cannot run as root in production builds`。
- 初始 shell：`uid=2000(shell)`，SELinux `u:r:shell:s0`；`ro.secure=1`、`ro.debuggable=0`、`ro.build.tags=release-keys`、`ro.boot.verifiedbootstate=green`、`ro.boot.flash.locked=1`、`sys.oem_unlock_allowed=0`。
- `/system/bin/su`、`/system/xbin/su` 等不存在；没有可用现成 SUID `su`。
- `/proc/kallsyms` 可读但地址全是 0（kptr_restrict）；`/proc/modules` 等受权限限制。
- 普通 App 探针（testkey 自签，`untrusted_app` 域）可安装但同样无法读系统敏感路径或连接受保护 socket。

## 2. 旧内核 CVE 路线（评估后放弃）

- 内核是 `4.4.83`，2025 重建，但 security_patch=2019-11-05；CVE-2019-2215 binder UAF 在 2019-11 修订中已有 `remove waitqueue when thread exits` 修复，优先级低；公开 PoC 多数针对 Pixel/特定 4.4 偏移，KASLR 开、kallsyms 地址为 0，需要大量移植工作，最终未执行。
- CVE-2024-31317 Zygote hidden_api_blacklist_exemptions 注入：该机制与 hidden API denylist 是 Android 9+；本机 8.1(API27) 没有这条 Settings.Global 面。`settings get global hidden_api_blacklist_exemptions` 为 null，但评估其不适用，未注入。
- CVE-2025-31713：Unisoc 公告称 EngineerMode service 命令注入、影响 Mocor5 Android 8.1 的 UWS6137 等；搜索只找到公告/评分，无公开 PoC。逆向本机 EngineerMode APK 后没有找到足够清晰的可控汇点，最终未走通。

## 3. EngineerMode / `cmd_services` 后门：服务确实启动了，但域不对

这是研究中一度最接近“软 root”的方向，最后证明被 SELinux 卡住：

1. 导出组件 `com.sprd.engineermode/.hardware.DeSensePLLActivity` 在 `onCreate` 里执行 `SystemProperties.set("persist.sys.cmdservice.enable","enable")`。
2. `am start -n ...DeSensePLLActivity` 后，`getprop init.svc.cmd_services` 变为 `running`，`ps` 看到 root 的 `/system/bin/cmd_services`；它在 abstract UNIX socket `cmd_skt` 上等命令。
3. 但 `cmd_services` 每 2 秒日志 `0 clients connected...`；从 adb shell / adb forward 发 `id` 时连接不上。logcat 关键：

   ```text
   avc: denied { connectto } ... scontext=u:r:adbd:s0 tcontext=u:r:cmd_services:s0 tclass=unix_stream_socket permissive=0
   avc: denied { connectto } ... scontext=u:r:untrusted_app:s0:c512,c768 tcontext=u:r:cmd_services:s0 ...
   ```

   自写 aarch64 客户端 `skt` 从 shell 运行也 `connect: Permission denied`。
4. 只有 EngineerMode 自己的 `u:r:sprd_engineermode_app:s0:c512,c768`（uid system）能连。参考 `Skorpion96/unisoc-su` 的原理是靠旧版 EngineerMode 里遗留的 **Adb Shell Activity** 在受信域执行 `nc`/`cli-pie`；但本机（较旧版本）APK 的 manifest/反编译代码里没有 AdbShellActivity、AdbShellCMDActivity、PingActivity 等入口，菜单也没找到。
5. `DeSensePLLActivity` GUI 地址/数据输入框有 `android:digits` 过滤，只能输十六进制字符；通过 `input keyevent/text` 注入 `;`、`/`、空格等被拒。静态审了 145 个导出组件，没找到可靠的从 Intent extra 到 `Runtime.exec` 的路径。
6. 其他 socket 服务从 shell 也被 SELinux 拒绝；强制停 EngineerMode 可释放连接槽，但拿不到 root。

结论：老 Unisoc 后门并非“adb shell 敲个客户端就能拿 root”；没有相同的 SELinux 域白名单执行点就过不去。

## 4. 重打包成系统 App？签名不匹配

- `dumpsys package com.sprd.engineermode`：sharedUser `android.uid.system/1000`，OEM 自有平台签名，不是公开 AOSP testkey/platform 签名。
- 用 AOSP 公开 testkey 或 platform key 给带 `android:sharedUserId="android.uid.system"` 的探针重签，安装失败：

  ```text
  INSTALL_FAILED_SHARED_USER_INCOMPATIBLE: Package ... has no signatures that match those shared user android.uid.system
  ```

- 去掉 sharedUserId 的普通 testkey 探针能装，但只是 untrusted_app，仍被 SELinux 拒连 `cmd_skt`。
- 因此没有 OEM platform 私钥，无法靠公开测试密钥伪装系统共享 UID。

## 5. 其他 Unisoc 脚本后门不适用

- `standbylogcat.sh`（persist.unipnp.standby_log_path → eval 命令注入）曾在部分 Android 9/10 Unisoc 机型有效。本机无 `/system_ext/etc/init`，`/system/etc/init/ylog.rc` 只有 `/system/bin/ylog`，无 `standbylogcat` 服务、无相关 persist 属性/脚本，不适用。
- `Ghostroot` / `unisoc-su` 等仓库：需已有可信 shell/Shizuku/工程模式 Adb Shell Activity；本机无现成入口。
- DW smartwatch developer helper 等“一键工具”：实际调用 `su -c ...`，前提是已有 root，不是提权器。

## 6. 最初误判：短按充电界面的 `Gadget Serial`

在电量约 10% 的充电界面短按侧键，看到约 5 秒的 `1782:4d00 bcdDevice=24.16`、`Mfr=1 Product=2 Gadget Serial`、`spreadtrum with musb-hdrc`。做了这些最终没用的尝试：

- 写 `usbwatch.sh` 轮询抓描述符；`modprobe usbserial_generic new_id` 绑 `ttyUSB0`；把所有接口绑成 ttyUSB0–8，结果日志膨胀并干扰设备。卸载 `usbserial_generic`/`modprobe -r usbserial` 后由 libusb 直接操作。
- 原版 `spd_dump` 轮询慢，修改 `REOPEN_FREQ`；又写 `spd_dump_retry` 对首个 `0x7e` 重试 30 次，日志 `no BROM reply, retry 1/2`、`usb_send failed: LIBUSB_ERROR_TIMEOUT`。
- 开启 usbmon，抓 `1u`；写 `watch_brom.sh` 记描述符；写 `brompoke.c` 直接 libusb 持续向 EP6 OUT 发送 `0x7e`，另一线程读 EP5 IN。
- 结果：open/claim 成功，首包 OUT 偶有成功，后续 OUT 超时；EP5 IN 从未收到任何数据。usbmon 也证明主机确实发出过、前两包传输层完成，但没有协议回复。
- 总结：**5 秒 Gadget Serial 不是进入可握手 BROM 的正确方法**；不要拿它当“主机没发出去”继续堆重试。正确状态是 `adb reboot autodloader` 后的 `bcdDevice=2.02` high-speed、SPRD3。

## 7. 工具链坑（非路线错误但很耗时）

- PowerShell → ssh 的嵌套引号/`$`/反引号极易被本机或远端 shell 提前展开；远端多行脚本统一 PowerShell here-string → UTF-8 → base64 → `ssh ... "echo $b | base64 -d | bash"`。
- 某些 `adb shell` 在设备打瞌睡/弹窗/输入法时可能卡住；后续命令看起来“消失”。重要步骤拆成短命令，卡住可 `adb kill-server; adb start-server` 或加外层短超时。
- `scp` 经 Tailscale 中继有时很慢/偶发握手超时；小文件可 base64 over ssh，大文件先压缩校验，重试，不要误判设备断线。
- Magisk `su` 首次被拒并非 root 没成：解锁后在 Magisk → 超级用户里打开 `[SharedUID] Shell` 即可。

## 8. 最后成功的路线

绕开 Android 层提权，直接走硬件下载模式：`adb reboot autodloader` → 真 BROM FDL1/FDL2 → 读 boot + 同轮恢复 splloader → 主机 Magisk 修补 → DHTB Legacy 重签 → 深刷 boot + splloader → 解锁 Magisk Shell 授权。详见 [ROOT_WALKTHROUGH.md](ROOT_WALKTHROUGH.md)。
