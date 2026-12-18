# CineDeckTV

Apple TV 4K（tvOS 17+）局域网直连影音播放器，真机自动模式优先 KSPlayer，保留 FSPlayer 与系统 AVPlayer。

## 0.6.1 · 原片实时预览

直接选择原视频播放即可，不用建索引、转码或准备预览文件。按住左右键快进或快退，松开按当前预览时间精确定位；返回取消。打开播放栏中的「统计」后，预览条显示最近不同时间戳的更新速率和请求耗时（不是电视面板刷新率）。

- SMB：独立随机读取句柄，WebDAV：原片 HTTP Range；仅在打开的文件上按需取数据。每条读路径的压缩数据窗口从 256 KiB 渐增到 2 MiB，合计上限 8 MiB，和正常播放缓存分离。
- 真机独立预览解码器优先 VideoToolbox，不可用时回退软件解码。低速回退时从前一个关键帧向前短暂解码，保留最多 10 张小图供反向回看。高速、远跳直接找关键帧，不写入 NAS。实际刷新取决于片源 GOP、索引、硬解支持、带宽及随机读延迟。
- scripts/cinedeck_media.py 仅是可选的 SDR 兼容副本工具，不参与播放器工作。
- GitHub Actions 校验实际解析的依赖；模拟器用现场生成的 MP4 测试原片 URL 的前进、后退取帧。模拟器不加载 KSPlayer，不能替代真实设备上的吞吐、画质和掉帧测试。

## 结构

| 路径 | 说明 |
| :--- | :--- |
| `Packages/MediaCoreKit` | 纯 Swift 跨平台核心层（Linux 可 `swift test`）：NetworkVFS / LocalStreamProxy / SubtitleKit / AppPreferences |
| `Sources/PlaybackEngine` | 播放引擎适配层：PlayerEngineProtocol / FSPlayerEngineAdapter |
| `Sources/TVAdapters` | tvOS 平台适配（AMSMB2 / Keychain / Bonjour） |
| `Sources/TVApp` | 10-foot UI（SwiftUI） |
| `.github/workflows/tvos-ci.yml` | Ubuntu 单测 + macOS(xcode-27) tvOS Release 无签名 IPA + Payload 门禁 |

## 依赖版本（已核对，非臆造）

- KSPlayer 5.6.2（真机）与 FSPlayer-SPM 1.1.5（官方预编译包），AVPlayer 随 tvOS 提供。
- FSPlayer 1.1.5 xcframework 切片：ios-arm64 / ios-arm64_x86_64-simulator / macos-arm64_x86_64 / **tvos-arm64** / tvos-arm64_x86_64-simulator
- AMSMB2：Phase 2 引入（源码编译 + 本地补丁，需 `embed: true`）

## 本地能力边界

开发机为 Linux，无 `xcodebuild`。本地只做：代码编辑、`swift test`（MediaCoreKit）、隐私正则审计；tvOS 编译与 IPA 由 GitHub Actions `xcode-27` runner 产出。

## 安装

云端产物为无签名 `CineDeckTV-Unsigned.ipa`，用 Sideloadly / atvloadly 等工具自签后安装到 Apple TV。
