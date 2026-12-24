<div align="center">

<img src="icon.png" width="128" alt="FeiQX" align="middle">&nbsp;&nbsp;<img src="icon.gif" height="112" alt="" align="middle">

# FeiQX(飞秋 X)

**macOS 局域网聊天工具**

无服务器 · 纯局域网 · 开箱即连 · 兼容飞秋协议

[下载安装包](https://github.com/llitgq/feiqx/releases/latest) · [Gitee 镜像](https://gitee.com/LLITGQ/feiqx/releases/latest)

</div>

---

局域网里的飞秋(FeiQ):UDP 广播自动发现好友,发消息、斗表情、传文件,全程不经过任何服务器。原生 Swift 编写,`swiftc` 直编,无需 Xcode 即可构建。

## 下载安装

从 [Releases](https://gitee.com/LLITGQ/feiqx/releases/latest) 下载最新的 dmg 安装包(如 `FeiQXV2-v2.0-macOS.dmg`)。

1. 打开 dmg,把「FeiQXV2」拖进 Applications 文件夹
2. 首次打开若提示「无法验证开发者」(ad-hoc 签名的标准拦截,只需一次):右键 →「打开」,或系统设置 → 隐私与安全性 → 「仍要打开」
3. 首次使用若弹出「本地网络」权限弹窗,点允许(局域网发现好友必需)

## 功能一览

| 功能 | 说明 |
|---|---|
| 🔍 好友发现 | UDP 广播自动发现同网段飞秋/飞鸽用户,无需配置 |
| 💬 即时消息 | 与飞秋客户端互联互通,GBK 协议包兼容 |
| 😺 GIF 表情 | 内置 96 个经典表情,聊天框即点即发 |
| 📁 文件互传 | 点对点 TCP 传输,支持文件与文件夹 |
| 📜 记录留存 | 聊天记录、文件传输记录本地持久化 |
| 🕊️ 开场动画 | 和平鸽欢迎动画 + 双模板关于页 |

## 编译

- 要求:macOS(系统自带 swiftc 即可,**无需 Xcode**)
- 一条命令:`./build.sh`
- 产出:`build/FeiQXV2.app`

## 架构

四层单向依赖,禁止反向与跨层(详见 [总体设计.md](总体设计.md)):

```
UI → Engine → Core → Utilities
```

| 层 | 职责 |
|---|---|
| UI | 界面/交互(聊天区、设置面板、钉住条) |
| Engine | 业务(发现/消息/文件/记录),含表情 LZW 解码 |
| Core | 协议(GBK 编解码、包打包/解析)、BSD socket 收发、设置 |
| Utilities | 日志、通知 |
