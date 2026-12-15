# HDMIvolune
轻量级 macOS HDMI 音量控制工具，支持菜单栏音量调节、一键静音、音量记忆及外接显示器自动识别，低资源占用，无需安装虚拟声卡。

**HDMI 音量 1.0** · macOS 14.2 及以上 · [使用指南](docs/USAGE.md) · [开发与测试](docs/DEVELOPMENT.md)

[下载使用与开发手册（PDF）](https://github.com/TangRongJia/HDMIvolune/raw/refs/heads/main/docs/HDMI%E9%9F%B3%E9%87%8F%E4%BD%BF%E7%94%A8%E4%B8%8E%E5%BC%80%E5%8F%91%E6%89%8B%E5%86%8C.pdf) · [下载 Word 版](https://github.com/TangRongJia/HDMIvolune/raw/refs/heads/main/docs/HDMI%E9%9F%B3%E9%87%8F%E4%BD%BF%E7%94%A8%E4%B8%8E%E5%BC%80%E5%8F%91%E6%89%8B%E5%86%8C.docx)

本工具通过 Core Audio 在本机实时调整双声道 HDMI 音频。首次连接时，按系统提示允许录制系统音频。应用不保存或上传音频。

## 从源码运行

安装 Xcode 命令行工具后，在终端执行以下命令。已经下载源码的用户可进入包含 `build.sh` 的目录，从第三行开始执行。

```sh
git clone https://github.com/TangRongJia/HDMIvolune.git
cd HDMIvolune
zsh build.sh
open "build/HDMI 音量.app"
```

## 调节音量

1. 接好 HDMI 显示器，先调低外接音响的实体音量。在系统声音设置中选择对应的 HDMI 输出设备。
2. 点按菜单栏的扬声器图标，拖动滑块调节音量。新设备默认音量为 35%，之后按设备记忆设置。
3. 点按扬声器按钮可静音或恢复。若键盘音量键没有响应，请直接用滑块。

**退出前请暂停播放。** 退出后 HDMI 将恢复未经衰减的音量，声音可能突然变大。

手册以 H24T7 显示器为例。使用其他设备时请按实际名称选择。仓库提供源码，手册中提到的安装包不随源码分发。
