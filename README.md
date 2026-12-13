# 知时闹钟

一款按中国放假调休安排响铃的 iPhone 闹钟。给「起床」设一次 **中国工作日 07:30**，春节假期自动停响，周末补班照常响。保存前能看到接下来三次响铃的日期。

## 功能

- **指定日期响一次**：点「添加 → 指定日期」，选择北京时间的年月日和时分。指定日期默认在节假日也响，可以单独开启放假停响；首页会显示完整日期。
- 支持单次、每天、中国工作日、每周、每月和每年。每周可多选星期，其他循环也可单独开启「国务院放假期间停响」。时间按北京时间计算。
- 支持离线使用。1.2.0 内置 2026、2027 年国务院放假调休安排；每年 10 月起，从国务院政策文件库检查下一年通知，也可在「节假日日历」里手动检查。官方通知尚未收录的年份，依赖放假安排的闹钟会等待日历更新。
- 24 首可试听的音乐，分为轻柔晨光、原声与民谣、爵士与拉丁、轻快出发。也可以从「文件」或音乐资料库选择本地可导出的音频，指定起点，截取最多 28 秒作为铃声。
- 使用 Apple AlarmKit 排入系统闹钟。首页显示每个闹钟实际已排至哪一天。打开 App、关闭响铃或 iOS 安排后台刷新时，会补排后续日期。后台刷新的时机由 iOS 决定。

## 安装到自己的 iPhone

GitHub 提供可编译的源码。安装需要一台装有 Xcode 和 iOS 26 或更高版本 SDK 的 Mac，以及运行 iOS 26 或更高版本的 iPhone。本版本使用 Xcode 27.2 验证。

1. 打开[最新发布版](https://github.com/alxie-web/zhishi-alarm/releases/latest)，在 **Assets** 中下载带版本号的源码 ZIP 并解压，或使用 Git 克隆仓库。
2. 用 Xcode 打开 `Zhishi.xcodeproj`，选择 **Zhishi** scheme。若要先看界面，可选择 iPhone 模拟器并点运行。
3. 安装到真机时，在 Xcode 设置里登录自己的 Apple 账户。在 **Zhishi → Signing & Capabilities** 中启用自动签名，选择自己的 Team，并把 Bundle Identifier 改为自己账户可用的唯一标识符。
4. 连接 iPhone，根据设备提示开启开发者模式，选中该手机后按 **⌘R**。
5. 打开 App，添加第一个闹钟并允许系统闹钟权限。保存后回到首页，确认显示「下次响铃」。开发签名有有效期，到期后需重新签名安装。[Apple 真机运行指南](https://developer.apple.com/documentation/Xcode/running-your-app-on-simulated-or-physical-devices)

## 举例

2027 年 2 月 5 日至 13 日是春节假期，2 月 14 日周日补班。把起床闹钟设为「中国工作日」，它会跳过假期，在 14 日按设定时间响铃。如果只想固定周一到周五响，选「每周」并勾选这五天即可。[国务院办公厅 2027 年放假通知](https://www.gov.cn/zhengce/content/202611/content_7085101.htm)

## 运行测试

在 Xcode 选择 iPhone 模拟器，按 **⌘U** 运行界面和音乐导入测试。模拟器的系统闹钟授权会影响系统排程测试；锁屏到点播放应在真机上验证。

在项目根目录也可以单独运行日历规则测试：

```sh
swiftc App/CalendarRules.swift App/OfficialCalendar.swift Tests/CalendarChecks.swift -o /tmp/zhishi-calendar-checks
/tmp/zhishi-calendar-checks
```

加上 `--online` 可以从官网获取通知，逐日核对内置安排。

## 许可

应用代码使用 [MIT 许可证](LICENSE)。内置铃声录音由 Kevin MacLeod 提供，按 CC BY 4.0 分享。曲目原名、作者链接及剪辑说明见[音乐署名清单](MUSIC-CREDITS.md)。
