# AirPods Usage

一个给 iPhone 使用的耳机听觉记录查看器。它复用 Applelife-Tracker 中的 AirPodsModule.swift，并在新 App 中直接读取 HealthKit 的耳机音频暴露记录。

## 数据读取方式

- 首次打开时请求读取 HealthKit 的“耳机音频暴露”数据。授权后，应用从本机健康数据库读取记录并显示音量趋势和按间隔推算的聆听时段。
- 如果另一台设备和这台 iPhone 使用同一 Apple 账户，且 iCloud 的“健康”同步已打开，等待数据同步到本机后即可读取。授权需要在每台安装应用的设备上分别授予。
- 原有 export.xml 导入入口仍保留，可从“AirPods 数据”页选择健康 App 导出的 XML 文件补充历史记录。
- 应用不登录 Apple 账户、不联网上传健康数据；导入的数据保存在应用本机目录。

HealthKit 提供的是耳机音频暴露样本，不是 AirPods 的精确连接、佩戴或播放时长。应用沿用原模块的间隔规则，把相邻样本组成聆听时段；统计值应理解为估算。HealthKit 不会告诉应用读取权限是否被拒绝，因此空白记录也可能表示没有数据或尚未授权。

## GitHub 云构建

推送到 main 后，GitHub Actions 会在 macOS 上构建 iOS App、保留 HealthKit entitlement，并打包成供 TrollStore 安装的 IPA。也可以在仓库的 Actions → Build TrollStore IPA → Run workflow 手动启动。

在成功的工作流运行记录中下载 AirPodsUsage-IPA artifact，解压后用 TrollStore 安装 AirPodsUsage.ipa。目标系统需支持该设备上的 TrollStore；iPhone 7 Plus 的型号本身不足以判断兼容性，需看当前 iOS 版本。

## 本地项目

- Xcode 项目：AirPodsUsage.xcodeproj
- 最低 iOS：15.0，适用于 iPhone 7 Plus 可运行的 iOS 版本
- HealthKit：只请求读取耳机音频暴露；不请求写入
- GitHub Actions：.github/workflows/build-ipa.yml
