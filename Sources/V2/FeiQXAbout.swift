//  FeiQXAbout.swift — FeiQX v2.0 × V2 关于页/支持提醒 接线装配(唯一按 FeiQX 定参数的地方)
//  模板文件与素材库正本逐行一致(正本的模板级修订 cp 同步);素材全从 App bundle 读(Contents/Resources,build.sh 拷入)。
//  作者区沿用素材库既定真实值;projectURL 预设 github.com/llitgq/FeiQX(仓库推送后即生效)。
//  并发形态:AboutPage/SupportNudge 对外 API 均 @MainActor;本文件主路径全标 @MainActor,
//  非隔离闭包(coffeeAction/onNudge)体内用 MainActor.assumeIsolated 桥接——调用方均为主线程,前提成立。
import AppKit
import SwiftUI

enum FeiQXAbout {

    /// 当前软件开源地址(预设:仓库推送后即生效;介绍区平级点赞按钮与支持窗点赞共用)
    private static let kFeiQXProjectURL = "https://github.com/llitgq/FeiQX"

    /// Bundle 素材读取(缺失返回 nil → 界面按「空则不显示」降级,不崩)
    private static func img(_ name: String, _ ext: String) -> NSImage? {
        Bundle.main.url(forResource: name, withExtension: ext).flatMap { NSImage(contentsOf: $0) }
    }

    // MARK: 关于页装配(设置「关于」内嵌详情页用同一份;独立关于窗已移除,不再走 AboutPage.makeWindow)

    @MainActor
    static func makeConfig() -> AboutConfig {
        AboutConfig(
            appName: "FeiQX",
            appEnglish: "",   // 无独立英文名 → 不显示
            appSlogan: "老飞秋的 macOS 自用重制版:局域网即时通讯 · 文件互传 · 表情 · 群聊,开箱即用。",
            fallbackLogo: Bundle.main.url(forResource: "DoveIcon", withExtension: "icns").flatMap { NSImage(contentsOf: $0) },   // 缓存无 logo 时兜底(介绍区)= App 本尊鸽子图标
            avatar: img("avatar256", "png"),
            authorName: "Shan Ding",
            authorBadge: "LLITGQ",
            contacts: [
                ContactItem(label: "邮箱:llitgq@gmail.com", icon: nil, sfSymbol: "envelope",
                            kind: .url(URL(string: "mailto:llitgq@gmail.com")!)),
                ContactItem(label: "GitHub", icon: img("github", "png"), sfSymbol: nil,
                            kind: .url(URL(string: "https://github.com/llitgq/llitgq")!)),
                ContactItem(label: "微信:SDCEWAN", icon: img("wechat", "png"), sfSymbol: nil,
                            kind: .showQR("微信扫码加好友", img("wechat-qr", "jpg"))),
                ContactItem(label: "Bilibili", icon: img("bilibili", "ico"), sfSymbol: nil,
                            kind: .url(URL(string: "https://space.bilibili.com/43323541")!)),
                ContactItem(label: "小红书", icon: img("xhs", "ico"), sfSymbol: nil,
                            kind: .url(URL(string: "https://www.xiaohongshu.com/user/profile/62b32ecc000000001b02aa61")!)),
            ],
            credits: [
                CreditItem(name: "飞秋(feq)", note: "协议参考 · Windows 端老飞秋"),
                CreditItem(name: "飞鸽传书(IPMSG)", note: "局域网消息传输协议先行者"),
            ],
            attribution: "本项目参考的作品 · 感谢原作者",
            copyright: "© 2026 LLITGQ",
            // 咖啡按钮 → 支持作者窗口(手动打开,不带「不再提醒」footer)
            coffeeAction: { MainActor.assumeIsolated { showSupportPanel() } },
            // 当前软件的 GitHub 地址(支持面板「给本项目点个赞」跳这里;仓库推送后生效)
            projectURL: URL(string: kFeiQXProjectURL),
            // 首次没缓存时项目区空则不显示(启动页 SWEEP_GITHUB=true 后台扫描会很快填上)
            fallbackSnapshot: nil
        )
    }

    // MARK: 支持作者窗口(咖啡按钮手动打开与自动弹提醒共用;自动弹带「不再提醒」footer)

    @MainActor
    private static func showSupportPanel(withFooter: Bool = false) {
        AboutPage.showSupportPanel(
            avatar: img("avatar256", "png"),
            title: "请作者喝杯咖啡",
            subtitle: "本软件完全免费,不弹广告、不上架收费。\n如果你觉得它对你有帮助,请作者喝杯咖啡 ☕",
            qrItems: [
                SupportQRItem(label: "微信收款",
                              tint: Color(red: 0.20, green: 0.78, blue: 0.35),
                              image: img("support-wechat", "png")),
                SupportQRItem(label: "支付宝收款",
                              tint: Color(red: 0.15, green: 0.50, blue: 0.90),
                              image: img("support-alipay", "png")),
            ],
            // 点赞显式传:自动弹提醒可能发生在关于页从未打开过时(currentConfig 为 nil,
            // 模板默认动作取不到地址 → 按钮消失);显式传则任何时机都有按钮
            likeTitle: "给本项目点个赞",
            likeAction: { if let u = URL(string: kFeiQXProjectURL) { NSWorkspace.shared.open(u) } },
            footerAction: withFooter
                ? SupportFooterAction(label: "不再提醒",
                                      help: "以后不再自动弹出本窗口",
                                      handler: { SupportNudge.disableForever() })
                : nil
        )
    }

    // MARK: 支持提醒挂钩(AppDelegate 启动处调用一次,主线程)

    static func installSupportNudge() {
        SupportNudge.onNudge = { MainActor.assumeIsolated { showSupportPanel(withFooter: true) } }
        MainActor.assumeIsolated { SupportNudge.startMonitor() }
    }
}
