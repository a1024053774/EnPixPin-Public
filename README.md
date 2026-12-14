# EnPixPin

Mac 菜单栏上的截图、标注、贴图、长截图与录屏工具。可以直接复制图像、从选区提取文字，也可以把一个窗口的实时画面固定在桌面上。

[下载 Apple Silicon 安装包](https://github.com/a1024053774/EnPixPin-Public/releases/latest) · [版本记录](https://github.com/a1024053774/EnPixPin-Public/releases)

## 安装

需要 macOS 15.2 或更新系统。此版本使用本机自签名，未经 Apple 公证。请核实来源，系统可能阻止打开。旧版用户请先保存贴图、结束录制并退出应用，备份原版本后再手动安装。

将 DMG 中的 EnPixPin 拖入「应用程序」。首次打开需允许屏幕录制。若要识别按钮、输入框等控件，请另行授予辅助功能权限。更换签名后系统可能要求重新授权。

## 快速使用

| 任务 | 默认操作 |
| --- | --- |
| 截图 | Control + 1 后拖动框选，回车复制，Esc 取消 |
| 选择窗口或控件 | 移入窗口后稍作停留，按 Tab 在窗口和控件间切换，滚轮选择外层或内层 |
| 切换模式 | 数字 1 至 6 依次进入截图、录制、取字、取色、滚动截图和扫码 |
| 贴图 | Control + 2 贴出剪贴板内容，Control + 3 恢复最近关闭的一张 |
| 管理分组 | 从菜单栏打开「贴图分组」，右键贴图可移动到其他组 |
| 实时窗口 | 在「实时窗口贴图」中选择源窗口，按 P 定格 |
| GIF 动图 | 拖入或复制 GIF 后贴图，空格暂停，左右键逐帧查看，上下键调速 |

框选后把指针停在工具按钮上可看用途。快捷键以设置中的实际绑定为准。长截图右侧预览的绿色框代表当前可见区域。改变拼接方向会清空当前拼接结果。

## 更新

右键菜单栏图标选择「检查更新…」，从本仓库的 Releases 获取新版本。也可选择本地 DMG。自动更新默认关闭。开启后，应用会定时检查并等待工作结束。自动替换要求同一签名且下载包通过 macOS 分发检查，否则保留当前版本，显示手动处理提示。此自签名版建议手动安装。

## 从源码构建

需要 Swift 6、包含相关 macOS API 的新版 SDK 和 Rust。以下命令构建本机版本并验证图像拼接。

```sh
cargo build --release --manifest-path rust/gifcore/Cargo.toml
swift build
.build/debug/StitcherHarness
```

应用图标由 Scripts/build-icon.sh 生成。Scripts/build-app.sh 和 Scripts/build-release.sh 用于打包。通用安装包需要额外的 Rust x86_64-apple-darwin 目标。自行分发时请配置自己的签名和更新渠道。
