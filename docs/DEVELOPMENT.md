# HDMI 音量 1.0 开发与测试

## 开发说明与音频处理

这套扩展坞连接在测试时没有返回显示器音量值，macOS 也未提供可写的 HDMI 音量。组件用 Objective-C、AppKit 和 Core Audio 实现软件调音。显示器与音响上的实体音量由设备本身控制。

## 源码入口

| 文件 | 查找或修改的位置 |
| --- | --- |
| Menu.m | MenuController 管理菜单、媒体键、设备切换、睡眠与唤醒。改默认音量时检查 startDevice 和恢复音量的默认值。 |
| Audio.h | GainState 存放增益与计数器。levelGain 将百分比换算为线性振幅系数。 |
| Audio.m | VolumeEngine 建立和释放音频通道。render 调用 scaleStereo 处理左右声道。 |
| Tests.m | 用合成样本检查边界值、声道排列、平滑过渡、静音与异常缓冲区。 |
| build.sh、Icon.m、Info.plist | 构建脚本运行测试、生成图标并签名。配置文件声明最低系统版本、菜单栏模式及音频权限用途。 |

## 从应用声音到 HDMI 输出

组件读取默认输出的设备标识，只连接在线且传输类型为 HDMI 的设备。它为目标设备的第一个输出流创建私有音频抽头（tap），排除自身进程，避免把处理后的声音再次送入输入端。[Apple Core Audio 示例](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps)

私有聚合设备将抽头和物理输出接在一起。CATapMutedWhenTapped 让系统在读取抽头期间暂停原声直通。音频回调按同一系数缩放左右声道，再送回 HDMI。断开时依次停止回调、销毁聚合设备、释放抽头。

## 音量曲线与平滑过渡

增益 =（音量百分数 ÷ 100）²。 例如，35% 对应 0.1225，50% 对应 0.25，100% 保留原信号振幅。静音的目标增益为 0。听感还取决于音响旋钮和原始节目音量。

控制线程以原子方式写入目标值。音频线程用约 8 毫秒过渡到新值，48 kHz 下为 384 帧。回调支持交错和分离的双声道 32 位浮点 PCM。遇到帧数不匹配时，组件把该块输出清零并记录一次异常。

## 从源码构建与验证

## 编译并运行

在仓库根目录打开终端。需要 Clang 和 macOS 14.2 或更新版 SDK。缺少命令行工具时，先运行 xcode-select --install。

```sh
zsh build.sh
codesign --verify --strict --deep "build/HDMI 音量.app"
```

PASS 表示离线测试通过。脚本随后打包应用并执行本机临时签名。校验成功后，暂停播放并退出已安装版，再启动新构建的版本。

```sh
open "build/HDMI 音量.app"
```

## 用诊断模式复查声音路径

退出当前实例，从同一源码目录运行以下两行。选中 H24T7，播放一小段音乐，拖动滑块，再测试静音和恢复。用 Control + C 停止查看日志。

```sh
open --stderr "$PWD/hdmi.log" "build/HDMI 音量.app" --args --diagnose
tail -f hdmi.log
```

| 日志字段 | 如何判断 |
| --- | --- |
| ready、callbacks | ready=1 表示引擎已启动。比较相邻两行，callbacks 持续增加表示回调在运行。 |
| nonzero、reduced | 播放期间 nonzero 会增加。音量介于 0% 和 100% 之间时，reduced 应随有声输入增加。 |
| silenced、gain | 正常播放时点静音，gain 应降至 0，silenced 会累计被完全静音的有声块数。 |
| invalid | 正常值为 0。持续增加时，检查双声道格式和设备连接，再重新连接。 |

启动时输出一次状态，随后约每 5 秒报告一次，单次进程最多追加 36 次定时报告。重新建立音频通道后，音频块计数从零开始。

## 本机验证记录

M1 MacBook Pro 连接 H24T7，35% 音量下的半秒测试产生 48 个有声块，全部衰减，异常为 0。滑块已实际试用。应用约 1 MB，运行时抽样约 17 MB 内存。键盘媒体键和睡眠唤醒仍需在目标设备上验证。
