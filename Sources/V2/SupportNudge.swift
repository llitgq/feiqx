// ============================================================
// 支持作者提醒路由 · SupportNudge.swift — V2 接入版(V2支持提醒)
// (macOS软件开发通用素材 / V2支持提醒;单文件零依赖,直接拷入工程即可)
// 设计总述:V2-README.md(同目录)。V1 定稿正本(时机规则拍板记录):../支持提醒/
//
// 与 V1 的差异,代码一行未改(定稿原样),差异只在接入层:
//   ① 接入件集中标注(下方「跟着项目变」三点 + 参数覆盖);
//   ② 素材文件夹级自包含(assets/:收款码×2 + demo 头像,拷走即用);
//   ③ GUI 全链路 demo 收编(NudgeDemoEntry.swift,验收形态=真实弹出链路);
//   ④ 编译命令 $PWD 绝对路径规范(本模块纯逻辑零素材,不受 #filePath 坑影响;
//      联编的 AboutTemplate/GitHubSweeper 有素材,仍须绝对路径)。
//
// 「跟着项目变」(接入件):
//   1. 打点:每个功能「真实触发」处一行 SupportNudge.track()
//      (纯挂机不走这里——只有真用过才算活跃)
//   2. 挂钩:AppDelegate 启动处一行 SupportNudge.startMonitor()
//      + onNudge 注入弹窗(文案/头像/收款码/projectURL 由集成方决定)
//   3. 永久关:支持窗「不再提醒」按钮调 SupportNudge.disableForever()
//      配合关于页模板:
//      AboutPage.showSupportPanel(..., footerAction: SupportFooterAction(
//          label: "不再提醒", help: "以后不再自动弹出本窗口",
//          handler: { SupportNudge.disableForever() }))
//   参数覆盖(默认即定稿值):minActiveDays / minActions / windowSeconds /
//     checkInterval / firstCheckDelay
//   存储注入:默认标准 UserDefaults;测试换 UserDefaults(suiteName:)
// 「不动」(定稿红线):活跃日界定(真用过才算,纯挂机不涨数);四关判断流程;
//   track NSLock(读改写不丢次);startMonitor @MainActor;键名 support.*(不换)。
//
// 界定(定稿讨论拍板):菜单栏常驻应用「启动次数/挂机天数」无意义——
//   活跃日 = 当天至少真实触发过一次功能(各功能入口 track() 打点);纯挂机不涨数。
// 行业依据:Hyprland 年 2 弹、Tiled 用满 1 个月+7 次启动才弹、Bottles 每天弹被骂惨——
//   低频 + 有门槛 + 弹一次就收 + 可永久关。
// ============================================================

import Foundation

enum SupportNudge {
    // ── 拍板参数(默认即定稿值;其他项目可按需覆盖)──
    /// 首弹最少活跃日:至少 3 个不同自然日真实用过(防一天狂点凑数)
    static var minActiveDays = 3
    /// 首弹最少功能调用次数
    static var minActions = 20
    /// 弹过之后的窗口期:每 90 天一个窗口,窗口内只弹一次
    static var windowSeconds: TimeInterval = 90 * 86400
    /// 轮询间隔(常驻应用;睡眠唤醒 Timer 也能赶上)
    static var checkInterval: TimeInterval = 30 * 60
    /// 启动后首次检查的延迟(给启动让路)
    static var firstCheckDelay: TimeInterval = 10

    /// 弹出动作注入:到点弹什么由集成方决定。示例:
    ///   SupportNudge.onNudge = {
    ///       AboutPage.showSupportPanel(avatar:…, title:"请作者喝杯咖啡",
    ///           subtitle:"本软件完全免费,不弹广告、不上架收费。
    ///                     如果它帮你省过时间,请作者喝杯咖啡 ☕",
    ///           qrItems:[…], footerAction: SupportFooterAction(
    ///               label:"不再提醒", help:"以后不再自动弹出本窗口",
    ///               handler: { SupportNudge.disableForever() }))
    ///   }
    /// 未注入时到点只记时间不弹窗(先跑数据、暂不打扰的模式)。
    static var onNudge: (() -> Void)?

    /// 存储注入:默认标准 UserDefaults(每 App 独立 domain,键不冲突);
    /// 测试可换 UserDefaults(suiteName:) 临时套件,不污染真实数据。
    static var store: UserDefaults = .standard

    // 存储键(前缀固定 support.)
    private static let kActiveDays = "support.activeDays"
    private static let kActionCount = "support.actionCount"
    private static let kLastNudgedAt = "support.lastNudgedAt"
    private static let kNeverRemind = "support.neverRemind"

    private static var monitor: Timer?
    /// 打点读改写串行化锁(count+1 / 活跃日 append 是读改写,不加锁跨线程会丢次;
    /// 判断端只读不锁,读到略旧值也无伤)
    private static let trackLock = NSLock()
    private static let df: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    // ── 打点:功能真实触发处调用(NSLock 串行化读改写,任意线程调用不丢次;纯挂机不走这里)──
    static func track() {
        trackLock.lock()
        defer { trackLock.unlock() }
        store.set(store.integer(forKey: kActionCount) + 1, forKey: kActionCount)
        let today = df.string(from: Date())
        var days = store.stringArray(forKey: kActiveDays) ?? []
        if !days.contains(today) {
            days.append(today)
            store.set(days, forKey: kActiveDays)
        }
    }

    // ── 是否该弹(纯判断)──
    static func shouldNudge(now: Date = Date()) -> Bool {
        guard !store.bool(forKey: kNeverRemind) else { return false }
        guard store.integer(forKey: kActionCount) >= minActions,
              (store.stringArray(forKey: kActiveDays) ?? []).count >= minActiveDays
        else { return false }
        guard let last = store.object(forKey: kLastNudgedAt) as? Date else { return true }
        // 窗口期未到不弹;到了还要看期间有没有真用过(没用过顺延)
        return now.timeIntervalSince(last) >= windowSeconds && hasActivity(after: last)
    }

    private static func hasActivity(after date: Date) -> Bool {
        let cutoff = df.string(from: date)   // yyyy-MM-dd 字典序即时间序
        return (store.stringArray(forKey: kActiveDays) ?? []).contains { $0 > cutoff }
    }

    // ── 弹出(记录本窗口已弹)──
    @MainActor
    static func checkAndNudge() {
        guard shouldNudge() else { return }
        store.set(Date(), forKey: kLastNudgedAt)
        onNudge?()
    }

    // ── 永久关闭(支持窗「不再提醒」按钮)──
    static func disableForever() {
        store.set(true, forKey: kNeverRemind)
    }

    // ── 启动挂钩:启动后先查一次,之后每 30 分钟一查(睡眠唤醒也能赶上)──
    // Timer 必须挂主线程 runloop 才会触发,故限定 @MainActor(接线处 AppDelegate 本就在主线程)
    @MainActor
    static func startMonitor() {
        guard monitor == nil else { return }
        monitor = Timer.scheduledTimer(withTimeInterval: checkInterval, repeats: true) { _ in
            Task { @MainActor in checkAndNudge() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + firstCheckDelay) {
            Task { @MainActor in checkAndNudge() }
        }
    }
}
