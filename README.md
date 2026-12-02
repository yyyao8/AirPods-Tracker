# AirPods-Tracker

查看 AirPods 耳机使用情况的 iOS App。

## 计划

- 目标设备：iPhone 7 Plus（iOS 15），通过 TrollStore 安装带 HealthKit 权限的 IPA
- 数据来源：HealthKit 里的耳机音量记录（headphone audio exposure），同一 Apple ID 下 iCloud 健康同步
- 构建路线：代码同步到 GitHub，用云构建（GitHub Actions 的 macOS）编译验证后导出未签 IPA，再注入 HealthKit entitlement 后装到 7 Plus

## 状态

刚建仓，项目骨架待搭建。
