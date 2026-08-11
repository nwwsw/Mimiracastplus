# 从“只能 4K30”到真正的 2K60：小米 11 Pro Miracast R2 调试实录

> 本文记录 Mimiracastplus 的由来、Miracast R1/R2 的区别，以及在小米 11 Pro、MIUI 14、Android 13 上完成的真实验证。这里的“2K60”指手机发送端实际建立 `2560×1440p60` 编码会话并输出约 60 FPS，不是接收端把 30 FPS 画面重复显示成 60 FPS。

> 名称说明：本文沿用消费电子领域常见叫法，将 2560×1440（QHD）简称为“2K”；它不是数字电影规范中的 2048×1080。

## 起因：接收端写着 60/90/120 FPS，为什么手机还是只发 30 FPS？

最初的目标很简单：在 Windows 上做一个像 Macast 一样轻巧的投屏窗口，能够置顶、调整画面方向和分辨率，但接收的是手机原生 Miracast 屏幕镜像。

这段排查先后遇到了两个容易混在一起的问题。

第一个问题是“假 1080p 模糊”。手机实际传来的码率已经达到约 6–8 Mbps，但播放器内部的渲染表面没有按 1920×1080 初始化，低分辨率表面被放大到窗口后自然显得模糊。将 MediaPlayer 的 surface size 设置为协商分辨率后，清晰度立即恢复。这是接收端渲染问题，与 Miracast 协商无关。

第二个问题更隐蔽：即使接收端菜单提供 60、90、120 FPS，手机仍只输出约 30 FPS。原因是菜单只能改变接收端的刷新或重复绘制节奏，不能替手机生成新的编码帧。真正的分辨率和帧率由 Miracast 会话协商决定；接收端声明能力后，发送端还要愿意选择该模式，并且手机的编码配置、硬件编码器和厂商 WFD 实现都必须支持。

换句话说，最终模式取的是两端能力与厂商策略的交集：

```text
接收端声明能力
       ∩
发送端协议与编码能力
       ∩
手机厂商的模式选择策略
       ↓
实际分辨率、帧率和编码格式
```

这也是为什么“在播放器里强制 120 FPS”和“手机真的发送 120 FPS”完全不是一回事。

## R1 和 R2 到底是什么？

Miracast 的底层标准名称是 Wi-Fi Display（WFD）。工程中常说的 R1、R2，可以理解为 Wi-Fi Display 第一代和第二代能力体系，但它们不是简单的“1080p 开关”和“4K 开关”。

| 对比项 | R1 | R2 |
| --- | --- | --- |
| 对应标准代际 | 原始 Wi-Fi Display 1.x 能力路径 | Wi-Fi Display 2.x 增加的第二代能力路径 |
| 设备发现信息 | WFD Device Information | 在 R1 信息之外增加独立的 WFD R2 Device Information |
| Android 数据结构 | `mDeviceInfo` | 独立的 `mR2DeviceInfo` |
| 厂商 RTSP 实现中的常见表现 | 使用 `wfd_video_formats` 协商传统模式 | 可进一步使用 `wfd2_video_formats` 等扩展能力 |
| 与画质的关系 | 不等于永远只能 1080p | 不等于开启后自动得到 4K60 |

AOSP 的 `WifiP2pWfdInfo` 明确分别保存 R1 和 R2 device info，并把两者对应到 Wi-Fi Display 技术规范的不同章节。Android 的 Wi-Fi P2P 服务也只会在 Android 12（S）及以上、且设备声明支持 R2 时，继续调用 `setWfdR2DeviceInfo()`。在更底层的 wpa_supplicant 中，R1 与 R2 子元素同样是分开写入 WFD Information Element 的。

R2 的准确含义因此是：设备可以参与第二代 WFD 能力发现与后续协商。它为更丰富的视频能力提供通道，但最后能否出现 H.265、2K、4K 或 60 FPS，仍取决于手机和接收端的共同实现。

在本次测试的小米 11 Pro 高通 WFD 栈中，R2 正是进入 `wfd2_video_formats`、H.265 和扩展分辨率协商路径的必要条件；这个结论是对该机型和 ROM 的实测结果，不应直接推广为所有 Miracast 设备的普遍规律。

## 一次 Miracast 会话如何选出最终模式？

简化后的过程可以分成四步：

1. 手机与接收端先通过 Wi-Fi Direct/P2P 发现彼此，WFD Information Element 中会携带设备角色和 R1/R2 信息。
2. 建立 RTSP 控制会话后，接收端在能力交换中告诉手机自己可以解码哪些视频模式。
3. 手机从这些模式中选择一个自己愿意发送的组合，并在 RTSP 响应中返回最终结果。
4. 手机启动硬件编码器，将画面封装为 RTP 媒体流；接收端只能解码收到的内容，不能事后把 30 个真实帧变成 60 个真实帧。

所以，判断是否真的达到 2K60，不能只看电脑窗口大小或右键菜单，至少要同时确认：

- RTSP 最终选择的是 2560×1440p60；
- 手机创建的虚拟显示是 2560×1440、60 Hz；
- 编码器的输入和输出统计接近 60 FPS。

## 真正的阻塞点：MIUI 有 R2 代码，但 `system_server` 读不到开关

在未修复时，手机日志一直显示：

```text
WFDR2info is: 0
```

继续追踪后发现，ROM 中已经存在高通 R2 相关代码和属性 `persist.vendor.setWFDInfo.R2`，但 SELinux 拒绝 `system_server` 读取其属性类型 `vendor_wfd_sys_prop`。也就是说，硬件和厂商组件并非完全没有 R2，真正断掉的是 framework 到厂商属性之间的读取权限。

测试中加入最小权限规则：

```text
allow system_server vendor_wfd_sys_prop file { getattr open read map }
```

再将运行时属性设为：

```text
persist.vendor.setWFDInfo.R2=3
```

重启并重新建立连接后，日志变为：

```text
WFDR2info is: 3
```

这证明手机已经进入 R2 发送端路径。不过，能进入 R2 仍不等于所有模式都会被手机接受。

## 为什么声明 4K60，手机最后仍选择 4K30？

接收端曾声明 4K60 能力，但手机在 M4 阶段最终选择的是：

```text
wfd2_video_formats: ... 3840×2160p30 ...
```

也就是说，接收端提出“我能收 4K60”，手机仍可根据厂商白名单、编码器配置、功耗策略或实现上限选择 4K30。接收端不能在协议外强迫手机输出一个它没有选中的模式。

这次结果也解释了一个看似反常的现象：分辨率更高的 4K 模式只有 30 FPS，而 2K 可以达到 60 FPS。它不是带宽菜单失效，而是手机厂商预置的有效模式组合不同。

## Mimiracastplus 做了什么？

Mimiracastplus 是发送端 Magisk 兼容模块，不是电脑端 Miracast Sink。它仅面向小米 11 Pro（代号 `mars`），主要完成三件事：

1. 以运行时覆盖方式设置 `persist.vendor.setWFDInfo.R2=3`，让 ROM 启用已有的 R2 路径。
2. 添加最小 SELinux 规则，使 `system_server` 能读取 ROM 已定义的 `vendor_wfd_sys_prop`。
3. 安装时复制手机自身的 `/vendor/etc/wfdconfig.xml`，通过 Magisk systemless 挂载把三处 30 FPS 上限改为 60 FPS，并将两处 H.264 Level 5.1 调整为 Level 5.2。

模块不会直接写入 `/system`、`/product` 或 `/vendor` 分区，也不分发手机的闭源厂商文件。卸载模块并重启后，systemless 挂载消失，原始厂商配置会恢复。

需要特别强调：模块不是用插帧制造“60 FPS”，也不是无视编码器能力硬写 120 FPS。它只是补齐 ROM 中已有但被权限和配置挡住的 R2/60 FPS 路径。

## 小米 11 Pro / MIUI 14 / Android 13 实测结果

验证环境如下：

- 手机：小米 11 Pro，设备代号 `mars`
- 系统：MIUI 14，Android 13
- 模块：Mimiracastplus v1.0.0
- 接收端：能够正确声明 WFD R2 视频能力的 Miracast 接收端

当接收端采用严格 2K60 模式，只声明对应的 VESA 2560×1440p60 能力后，手机最终选择了 H.265 2K60。关键证据包括：

```text
MMStreamStarted 2560 1440
DisplayDeviceInfo: 2560 x 1440, fps=60.0
```

在持续滚动页面、保证画面不断变化的测试中，手机编码器输入/输出统计分别出现约 `60.00`、`59.98`、`60.02` FPS。这说明发送端实际产生了接近 60 个编码帧，而不是电脑端把 30 FPS 重复显示。

本次验证结论是：

- **2560×1440p60：已验证可用；**
- **3840×2160p30：已协商可用；**
- **3840×2160p60：手机仍未选择，不保证可用；**
- **90/120 FPS：未实现，当前标准/厂商路径中没有验证到可协商模式。**

手机内屏支持 120 Hz，并不代表 Miracast 编码器也支持 120 FPS。屏幕刷新率、虚拟显示刷新率和视频编码器输出帧率是三个不同层级。

## 为什么模块需要 Root？安装后还要 USB 调试吗？

修复涉及 Magisk systemless 挂载、运行时属性覆盖和 SELinux 策略，因此手机必须已解锁并安装 Magisk。Root 是模块生效的基础，不是只在制作模块时临时使用一次。

不过，模块安装完成并重启后，日常投屏不需要连接 USB，也不需要一直打开 ADB/USB 调试，更不需要额外安装投屏 APK。没有 Root、没有 Magisk 的另一部手机不会自动获得这些修改；它能否使用 R2/2K60，只取决于原厂系统本身是否已经正确实现并开放相同能力。

## 已知限制与风险

- 目前只支持小米 11 Pro（`mars`）的已验证 MIUI 14 / Android 13 配置，安装脚本会拒绝其他机型。
- 即使同为高通平台，不同 ROM 的属性、SELinux 类型和 `wfdconfig.xml` 结构也可能不同。
- 接收端必须真的支持并正确声明相同能力；仅修改手机不能让普通 R1 接收器突然支持 H.265 2K60。
- 4K60、2K90、2K120 均未在当前链路实现，软件菜单不能替代协议协商。
- DRM/HDCP 内容可能仍然黑屏或拒绝投屏。
- 修改系统行为有启动异常风险，安装前应记录现有 Magisk 模块并准备安全模式或其他恢复手段。

## 结语

这次排查最重要的收获不是“把某个数字从 30 改成 60”，而是把三个问题拆开：接收端是否渲染清晰、协议是否协商到目标模式、发送端编码器是否真的输出目标帧率。

R2 也不是一个神奇的 4K 开关。它只是让第二代 WFD 能力有机会被发现和协商。真正的结果仍由接收端声明、手机厂商实现、编码配置和硬件能力共同决定。在小米 11 Pro、MIUI 14、Android 13 这套具体环境中，Mimiracastplus 最终补齐了被 SELinux 和厂商配置挡住的路径，并完成了真实 H.265 2560×1440p60 验证；这正是项目 v1.0.0 的边界和价值。

项目源码、安装包和恢复说明：<https://github.com/nwwsw/Mimiracastplus>

## 参考资料

- AOSP `WifiP2pWfdInfo`：分别定义 R1 Device Information 与 R2 Device Information，并指向 Wi-Fi Display 1.0/2.0 规范对应章节：<https://android.googlesource.com/platform/packages/modules/Wifi/+/refs/heads/master/framework/java/android/net/wifi/p2p/WifiP2pWfdInfo.java>
- AOSP `WifiP2pServiceImpl`：在 Android S 及以上且设备声明 R2 时，向底层设置独立的 R2 device info：<https://android.googlesource.com/platform/packages/modules/Wifi/+/refs/heads/master/service/java/com/android/server/wifi/p2p/WifiP2pServiceImpl.java>
- AOSP wpa_supplicant `wifi_display.c`：分别处理 WFD Device Info 与 WFD R2 Device Info 子元素：<https://android.googlesource.com/platform/external/wpa_supplicant_8/+/refs/tags/android-15.0.0_r17/wpa_supplicant/wifi_display.c>
- Android Supplicant HAL 1.4：定义 `setWfdR2DeviceInfo()` 接口：<https://android.googlesource.com/platform/hardware/interfaces/+/b67c28b2b150ac90a37ed8e55c493872154ba3bd/wifi/supplicant/1.4/ISupplicantP2pIface.hal>
