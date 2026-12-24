# FeiQX(飞秋 X)

macOS 局域网聊天工具,兼容飞秋(FeiQ)协议。无服务器、纯局域网,开箱即连。

## 功能

- UDP 广播自动发现局域网好友(飞秋/飞鸽传书协议族)
- 即时消息,内置 96 个经典 GIF 表情
- 点对点文件互传(TCP,支持文件夹)
- 聊天记录、文件传输记录持久化
- 开场动画、双模板关于页

## 下载成品

到 [Releases](https://gitee.com/LLITGQ/feiqx/releases) 页下载 zip,解压得到 `FeiQXV2.app`。

> 首次打开如被 Gatekeeper 拦截:App 为 ad-hoc 签名,右键 →「打开」即可。

## 从源码构建

无需 Xcode,系统自带 swiftc,一条命令:

```bash
./build.sh
```

产出 `build/FeiQXV2.app`。系统要求:macOS(AppKit)。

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

## 技术要点

- GBK 编码协议包,与飞秋(FeiQ)客户端互联互通
- BSD socket 直写:UDP 广播发现 + TCP 文件传输
- swiftc 直编 + 手工组 bundle,构建零依赖
