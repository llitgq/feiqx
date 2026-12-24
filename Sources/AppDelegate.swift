//  AppDelegate.swift — 生命周期 + 窗口装配(窄条/侧栏/聊天区/输入条)+ 欢迎动画调度
//  聊天区行为见 UI/ChatArea.swift,设置页见 UI/AppDelegate+Settings.swift,好友列表与代理见 UI/AppDelegate+Fellows.swift
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, EngineDelegate, NSTextViewDelegate,
        NSTableViewDelegate, NSTableViewDataSource, NSWindowDelegate, NSMenuDelegate {
    var window: NSWindow!
    var splash: SplashController?
    var engine: FeiQEngine!
    let codecInit: PacketCodec = PacketCodec(name: Settings.shared.userName, host: Settings.shared.hostName)

    var fellowList: [Fellow] = []
    var selectedIP: String?
    var imageViewerWin: NSWindow?   // 图片全尺寸查看窗(单窗口复用,ChatArea.swift showImageWindow)

    // ---- 分栏骨架(装配跨方法共享)----
    var split: NSSplitView!
    var sidebar: NSVisualEffectView!
    var right: NSView!

    // ---- 侧栏(联系人列表 + 置顶区)----
    var table: NSTableView!
    var pinScroll: NSScrollView!
    var pinBar: PinBarView!
    var pinSep: NSView!
    var pinHeightC: NSLayoutConstraint!
    var contactsPage: NSView!
    var settingsListPage: NSView!

    // ---- 左窄条 ----
    var rail: NSVisualEffectView!
    var railAvatar: AvatarView!
    var railChat: NSButton!
    var railGear: NSButton!

    // ---- 右区两态:chatArea=聊天 settingsPane=设置详情(详情放聊天区,那边宽)----
    var chatTable: NSTableView!
    var chatScroll: FileDropScrollView!   // 具体类型:拖文件进聊天区发送(onFiles)
    var chatTitle: NSTextField!
    var input: InputTextView!
    var sendBtn: NSButton!
    var chatArea: NSView!
    var settingsPane: NSView!
    var sidebarPage = 0          // 0=联系人 1=设置分类列表
    var detailPage = 0           // 0=用户设置 1=系统设置 2=关于(V2 关于页内嵌详情区)
    var userPanel: UserSettingsPanel!
    var systemPanel: SystemSettingsPanel!
    var aboutPane: NSScrollView!   // 「关于」详情(V2 关于页内嵌,见 AppDelegate+Settings.rebuildAboutPane)
    var detailTitle: NSTextField!
    var emojiPopover: NSPopover?   // 表情面板(ChatArea.swift 用)

    func applicationDidFinishLaunching(_ notification: Notification) {
        guardSingleInstance()
        buildWindow()
        buildRail()
        buildSidebar()
        buildRightArea()
        applySplitRules()
        showSidebarPage(0)   // 初始同步窄条高亮:启动即聊天模块,聊天按钮加深

        // 引擎:欢迎动画期间就开始扫局域网
        engine = FeiQEngine(codec: codecInit)
        engine.delegate = self
        DispatchQueue.global().async { [weak self] in
            try? self?.engine.start()
        }

        // 启动页 V2(Sources/V2/SplashTemplate):动画 3s + 停留 2s → onFinish → 主窗口亮相;
        // launch() 内 SWEEP_GITHUB=true 即发即忘后台扫 GitHub(结果供关于页读)
        let sp = SplashController()
        sp.onFinish = { [weak self] in self?.revealMain() }
        splash = sp
        sp.launch()

        // 支持提醒 V2:启动挂钩(10s 后首查,之后每 30 分钟一查)+ 弹窗注入(支持窗带「不再提醒」)
        FeiQXAbout.installSupportNudge()
    }

    /// 单实例保护:已有 FeiQX v2.0 在跑就激活它并退出自己(两实例同绑 2425 会互抢包变聋)
    private func guardSingleInstance() {
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: "local.feiqx.v2")
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        if let existing = others.first {
            existing.activate()
            exit(0)
        }
    }

    /// 启动页 V2 动画收尾回调后,主窗口亮相(启动页先 orderOut 再释放引用)
    private func revealMain() {
        splash?.window?.orderOut(nil)
        splash = nil
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        engine?.stop()
    }

    // 关窗后点 Dock 图标把窗口叫回来(欢迎动画期间忽略)
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard splash == nil else { return true }
        if let window { window.makeKeyAndOrderFront(nil) }
        return true
    }

    func windowDidResize(_ notification: Notification) {
        syncColumnWidth()
    }

    // 好友列表列宽手动跟随侧栏宽(侧栏拖窄后 autoresizingMask 不会自动缩列,行会被裁)
    func syncColumnWidth() {
        guard let cv = table.enclosingScrollView?.contentView else { return }
        let w = max(120, cv.frame.width)
        if let col = table.tableColumns.first, abs(col.width - w) > 0.5 {
            col.width = w
        }
    }

    // MARK: 窗口装配
    private func buildWindow() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 868, height: 652),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "🕊FeiQX v2.0"
        window.minSize = NSSize(width: 868, height: 480)   // 最窄 868:窄条 48 + 侧栏 300 + 聊天区至少 519,杜绝挤压
        window.center()
        window.isReleasedWhenClosed = false
        window.delegate = self
    }

    /// 左右分栏骨架:NSSplitView 托管两侧布局(阻断约束需求穿透到窗口,窗口尺寸稳定)
    private func buildSplit() {
        split = NSSplitView()
        split.isVertical = true
        split.dividerStyle = .thin
        split.translatesAutoresizingMaskIntoConstraints = false
        let cv = window.contentView!
        cv.addSubview(split)
        NSLayoutConstraint.activate([
            split.topAnchor.constraint(equalTo: cv.topAnchor),
            split.bottomAnchor.constraint(equalTo: cv.bottomAnchor),
            split.leadingAnchor.constraint(equalTo: cv.leadingAnchor),
            split.trailingAnchor.constraint(equalTo: cv.trailingAnchor),
        ])
    }

    /// 最左窄条:我的头像(顶部)+ 设置齿轮(底部),宽 48 锁死
    private func buildRail() {
        buildSplit()
        rail = NSVisualEffectView()
        rail.material = .sidebar
        rail.blendingMode = .behindWindow
        rail.state = .active
        rail.translatesAutoresizingMaskIntoConstraints = false
        rail.wantsLayer = true
        split.addArrangedSubview(rail)

        railAvatar = AvatarView(letter: String(Settings.shared.userName.prefix(1)), size: 34)
        railAvatar.circleColor = avatarPalette[min(Settings.shared.avatarColorIndex, avatarPalette.count - 1)]
        railAvatar.toolTip = "个人设置"
        railAvatar.onClick = { [weak self] in self?.openUserSettings() }
        // 窄条子控件必须 translates=false:缺了会生成按初始 frame 钉位的 autoresizing 约束,
        // 与显式约束打架(求解器保留「齿轮顶部钉死+底部贴 rail 底」时=把窗口高度锁死成常数,实测 868×116)
        railAvatar.translatesAutoresizingMaskIntoConstraints = false
        rail.addSubview(railAvatar)

        // 聊天按钮:点头像下面,一键回正常聊天界面(高亮跟随当前模块,见 showSidebarPage)
        railChat = NSButton(image: NSImage(systemSymbolName: "message", accessibilityDescription: "聊天")!,
                            target: self, action: #selector(backToChat(_:)))
        railChat.imagePosition = .imageOnly
        railChat.bezelStyle = .regularSquare
        railChat.isBordered = false
        railChat.wantsLayer = true
        railChat.layer?.cornerRadius = 6
        railChat.contentTintColor = .secondaryLabelColor
        railChat.toolTip = "聊天"
        railChat.translatesAutoresizingMaskIntoConstraints = false
        rail.addSubview(railChat)

        railGear = NSButton(image: NSImage(systemSymbolName: "gearshape", accessibilityDescription: "设置")!,
                            target: self, action: #selector(railGearClicked(_:)))
        railGear.imagePosition = .imageOnly
        railGear.bezelStyle = .regularSquare
        railGear.isBordered = false
        railGear.wantsLayer = true
        railGear.layer?.cornerRadius = 6
        railGear.contentTintColor = .secondaryLabelColor
        railGear.toolTip = "设置"
        railGear.translatesAutoresizingMaskIntoConstraints = false
        rail.addSubview(railGear)

        let railSep = NSView()
        railSep.wantsLayer = true
        railSep.layer?.backgroundColor = NSColor.separatorColor.cgColor
        railSep.translatesAutoresizingMaskIntoConstraints = false
        rail.addSubview(railSep)

        NSLayoutConstraint.activate([
            rail.widthAnchor.constraint(equalToConstant: 48),
            railAvatar.centerXAnchor.constraint(equalTo: rail.centerXAnchor),
            railAvatar.topAnchor.constraint(equalTo: rail.topAnchor, constant: 14),
            railAvatar.widthAnchor.constraint(equalToConstant: 34),
            railAvatar.heightAnchor.constraint(equalToConstant: 34),
            railChat.centerXAnchor.constraint(equalTo: rail.centerXAnchor),
            railChat.topAnchor.constraint(equalTo: railAvatar.bottomAnchor, constant: 12),
            railChat.widthAnchor.constraint(equalToConstant: 30),
            railChat.heightAnchor.constraint(equalToConstant: 30),
            railGear.centerXAnchor.constraint(equalTo: rail.centerXAnchor),
            railGear.bottomAnchor.constraint(equalTo: rail.bottomAnchor, constant: -16),
            railGear.widthAnchor.constraint(equalToConstant: 30),
            railGear.heightAnchor.constraint(equalToConstant: 30),
            railSep.trailingAnchor.constraint(equalTo: rail.trailingAnchor),
            railSep.topAnchor.constraint(equalTo: rail.topAnchor),
            railSep.bottomAnchor.constraint(equalTo: rail.bottomAnchor),
            railSep.widthAnchor.constraint(equalToConstant: 1),
        ])
    }

    /// 侧栏:联系人列表 + 置顶头像网格(两页叠放,联系人页/设置分类页 isHidden 切换)
    private func buildSidebar() {
        sidebar = NSVisualEffectView()
        sidebar.material = .sidebar
        sidebar.blendingMode = .behindWindow
        sidebar.state = .active
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        split.addArrangedSubview(sidebar)

        table = NSTableView()
        table.headerView = nil
        table.rowHeight = 54
        table.style = .fullWidth
        table.delegate = self
        table.dataSource = self
        table.allowsEmptySelection = true
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("fellow")))
        if let col = table.tableColumns.first {
            col.width = 280
            col.resizingMask = .autoresizingMask // 列宽跟随表格宽度,撑满侧栏
        }
        table.target = self
        table.action = #selector(tableClicked(_:))

        // 侧栏页面容器:联系人页 / 设置分类页 两页叠放,isHidden 切换
        contactsPage = NSView()
        contactsPage.translatesAutoresizingMaskIntoConstraints = false
        sidebar.addSubview(contactsPage)
        settingsListPage = NSView()
        settingsListPage.translatesAutoresizingMaskIntoConstraints = false
        settingsListPage.isHidden = true
        sidebar.addSubview(settingsListPage)
        NSLayoutConstraint.activate([
            contactsPage.topAnchor.constraint(equalTo: sidebar.topAnchor),
            contactsPage.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor),
            contactsPage.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor),
            contactsPage.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            settingsListPage.topAnchor.constraint(equalTo: sidebar.topAnchor),
            settingsListPage.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor),
            settingsListPage.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor),
            settingsListPage.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor),
        ])
        buildSettingsPages()

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        contactsPage.addSubview(scroll)

        // 置顶区:圆形头像网格(PinBarView 手动布局;高度随行数)
        pinBar = PinBarView()
        pinBar.translatesAutoresizingMaskIntoConstraints = false
        pinScroll = NSScrollView()
        pinScroll.documentView = pinBar
        pinScroll.hasVerticalScroller = true
        pinScroll.autohidesScrollers = true
        pinScroll.drawsBackground = false
        pinScroll.translatesAutoresizingMaskIntoConstraints = false
        contactsPage.addSubview(pinScroll)
        pinHeightC = pinScroll.heightAnchor.constraint(equalToConstant: 0)

        pinSep = NSView()
        pinSep.wantsLayer = true
        pinSep.layer?.backgroundColor = NSColor.separatorColor.cgColor
        pinSep.translatesAutoresizingMaskIntoConstraints = false
        contactsPage.addSubview(pinSep)

        NSLayoutConstraint.activate([
            pinScroll.topAnchor.constraint(equalTo: contactsPage.topAnchor, constant: 6),
            pinScroll.leadingAnchor.constraint(equalTo: contactsPage.leadingAnchor),
            pinScroll.trailingAnchor.constraint(equalTo: contactsPage.trailingAnchor),
            pinHeightC,
            pinSep.topAnchor.constraint(equalTo: pinScroll.bottomAnchor, constant: 4),
            pinSep.leadingAnchor.constraint(equalTo: contactsPage.leadingAnchor),
            pinSep.trailingAnchor.constraint(equalTo: contactsPage.trailingAnchor),
            pinSep.heightAnchor.constraint(equalToConstant: 1),
            scroll.topAnchor.constraint(equalTo: pinSep.bottomAnchor),
            scroll.bottomAnchor.constraint(equalTo: contactsPage.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: contactsPage.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: contactsPage.trailingAnchor),
        ])
    }

    /// 右区:两态容器(聊天 ⇄ 设置详情)+ 聊天表 + 输入条
    private func buildRightArea() {
        right = NSView()
        right.wantsLayer = true
        right.layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
        right.translatesAutoresizingMaskIntoConstraints = false
        split.addArrangedSubview(right)

        chatArea = NSView()
        chatArea.translatesAutoresizingMaskIntoConstraints = false
        right.addSubview(chatArea)
        settingsPane = NSView()
        settingsPane.translatesAutoresizingMaskIntoConstraints = false
        settingsPane.isHidden = true
        right.addSubview(settingsPane)
        NSLayoutConstraint.activate([
            chatArea.topAnchor.constraint(equalTo: right.topAnchor),
            chatArea.bottomAnchor.constraint(equalTo: right.bottomAnchor),
            chatArea.leadingAnchor.constraint(equalTo: right.leadingAnchor),
            chatArea.trailingAnchor.constraint(equalTo: right.trailingAnchor),
            settingsPane.topAnchor.constraint(equalTo: right.topAnchor),
            settingsPane.bottomAnchor.constraint(equalTo: right.bottomAnchor),
            settingsPane.leadingAnchor.constraint(equalTo: right.leadingAnchor),
            settingsPane.trailingAnchor.constraint(equalTo: right.trailingAnchor),
        ])
        buildSettingsPane()

        chatTitle = NSTextField(labelWithString: "选择一位同事开始对话")
        chatTitle.font = .systemFont(ofSize: 15, weight: .semibold)
        chatTitle.alignment = .center
        chatTitle.translatesAutoresizingMaskIntoConstraints = false

        // 聊天区:表格驱动(view-based 行,与左侧列表同一渲染机制——那条路已验证可靠)
        chatTable = NSTableView()
        chatTable.headerView = nil
        chatTable.style = .fullWidth
        chatTable.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("chat")))
        if let c = chatTable.tableColumns.first {
            c.width = 400
            c.resizingMask = .autoresizingMask // 列宽随表格,行内容自动换行
        }
        chatTable.delegate = self
        chatTable.dataSource = self
        chatTable.target = self
        chatTable.doubleAction = #selector(chatRowDoubleClicked(_:))   // 表级双击兜底:图片行空白处双击也开全尺寸
        chatTable.allowsEmptySelection = true
        chatTable.backgroundColor = .clear
        chatTable.intercellSpacing = NSSize(width: 0, height: 0)

        chatScroll = FileDropScrollView()
        chatScroll.onFiles = { [weak self] urls in
            guard let self, let ip = self.selectedIP else { return }
            self.confirmAndSend(urls, to: ip)
        }
        chatScroll.documentView = chatTable
        chatScroll.hasVerticalScroller = true
        chatScroll.autohidesScrollers = true
        chatScroll.drawsBackground = false
        chatScroll.translatesAutoresizingMaskIntoConstraints = false
        chatArea.addSubview(chatTitle)
        chatArea.addSubview(chatScroll)
        NSLayoutConstraint.activate([
            chatTitle.topAnchor.constraint(equalTo: chatArea.topAnchor, constant: 12),
            chatTitle.centerXAnchor.constraint(equalTo: chatArea.centerXAnchor),
            chatScroll.topAnchor.constraint(equalTo: chatTitle.bottomAnchor, constant: 10),
            chatScroll.leadingAnchor.constraint(equalTo: chatArea.leadingAnchor),
            chatScroll.trailingAnchor.constraint(equalTo: chatArea.trailingAnchor),
        ])

        // 输入条:输入框 + 按钮排
        let inputBar = NSView()
        inputBar.translatesAutoresizingMaskIntoConstraints = false

        // 聊天区与输入区之间的分隔线
        let sep = NSView()
        sep.wantsLayer = true
        sep.layer?.backgroundColor = NSColor.separatorColor.cgColor
        sep.translatesAutoresizingMaskIntoConstraints = false

        input = InputTextView()
        input.delegate = self
        input.font = .systemFont(ofSize: 14)
        input.isRichText = false
        input.syncColors()   // 深浅模式配色:深底白字 / 白底黑字
        input.onSend = { [weak self] in self?.sendInput() }   // 回车直接发送
        // 截图/图片粘贴 → 临时 PNG → 走文件传输发给对方
        input.onImage = { [weak self] img in
            guard let self, let ip = self.selectedIP else { return }
            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent("粘贴图-\(Int(Date().timeIntervalSince1970)).png")
            if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: tmp)
                self.engine.sendFiles([tmp], to: ip)
            }
        }
        // 标准滚动容器配置:宽随容器、高度自动增长(排版区不错位,鼠标选择才准)
        input.isVerticallyResizable = true
        input.isHorizontallyResizable = false
        input.autoresizingMask = [.width]
        input.textContainer?.widthTracksTextView = true

        let inputScroll = NSScrollView()
        inputScroll.documentView = input
        inputScroll.hasVerticalScroller = true
        inputScroll.drawsBackground = false   // 背景交给输入框自己画
        inputScroll.translatesAutoresizingMaskIntoConstraints = false

        let fileBtn = NSButton(title: "发文件", target: self, action: #selector(chooseFile(_:)))
        let knockBtn = NSButton(title: "抖一抖", target: self, action: #selector(sendKnock(_:)))
        let emojiBtn = NSButton(title: "😊", target: self, action: #selector(showEmojiPanel(_:)))
        if let smile = FeiqEmoji.image(index: 0) { emojiBtn.image = smile; emojiBtn.imagePosition = .imageOnly; emojiBtn.toolTip = "飞秋表情" }
        let sendBtn = NSButton(title: "发送", target: self, action: #selector(sendClicked(_:)))
        self.sendBtn = sendBtn
        sendBtn.keyEquivalent = "\r"
        applySendKeyEquivalent()
        // 发送方式下拉箭头:Enter 发送 / Cmd+Enter 发送
        let sendArrow = NSButton(title: "▾", target: self, action: #selector(showSendModeMenu(_:)))
        sendArrow.bezelStyle = .rounded
        sendArrow.controlSize = .regular
        sendArrow.toolTip = "选择发送方式"
        for b in [fileBtn, knockBtn, emojiBtn, sendBtn] { b.bezelStyle = .rounded; b.controlSize = .regular }
        let btns = NSStackView(views: [fileBtn, knockBtn, emojiBtn, NSView(), sendBtn, sendArrow])
        btns.setCustomSpacing(2, after: sendBtn) // 箭头紧贴发送按钮
        btns.orientation = .horizontal
        btns.spacing = 8
        btns.translatesAutoresizingMaskIntoConstraints = false

        inputBar.addSubview(inputScroll)
        inputBar.addSubview(btns)
        chatArea.addSubview(sep)
        chatArea.addSubview(inputBar)
        NSLayoutConstraint.activate([
            inputScroll.topAnchor.constraint(equalTo: inputBar.topAnchor, constant: 6),
            inputScroll.leadingAnchor.constraint(equalTo: inputBar.leadingAnchor, constant: 10),
            inputScroll.trailingAnchor.constraint(equalTo: inputBar.trailingAnchor, constant: -10),
            inputScroll.bottomAnchor.constraint(equalTo: btns.topAnchor, constant: -6),
            inputScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
            btns.leadingAnchor.constraint(equalTo: inputBar.leadingAnchor, constant: 10),
            btns.trailingAnchor.constraint(equalTo: inputBar.trailingAnchor, constant: -10),
            btns.bottomAnchor.constraint(equalTo: inputBar.bottomAnchor, constant: -8),
            inputBar.leadingAnchor.constraint(equalTo: chatArea.leadingAnchor),
            inputBar.trailingAnchor.constraint(equalTo: chatArea.trailingAnchor),
            inputBar.bottomAnchor.constraint(equalTo: chatArea.bottomAnchor),
            inputBar.heightAnchor.constraint(equalToConstant: 90),
            sep.leadingAnchor.constraint(equalTo: chatArea.leadingAnchor),
            sep.trailingAnchor.constraint(equalTo: chatArea.trailingAnchor),
            sep.bottomAnchor.constraint(equalTo: inputBar.topAnchor, constant: -4),
            sep.heightAnchor.constraint(equalToConstant: 1),
            chatScroll.bottomAnchor.constraint(equalTo: sep.topAnchor, constant: -6),
        ])
    }

    /// 分栏宽度规则:只设硬性上下限(120~420)——初始 240 用「先高优先级钉住、3 秒后降级」实现,
    /// 单靠 setPosition 会被布局竞争顶回下限(实测 04:22 那轮 sidebar 掉到 120)
    private func applySplitRules() {
        let sidebarPref = sidebar.widthAnchor.constraint(equalToConstant: 240)
        sidebarPref.priority = NSLayoutConstraint.Priority(999)
        NSLayoutConstraint.activate([
            // 两侧撑满 split 高度(否则会被压到内容最小高,挤在底部一条)
            sidebar.topAnchor.constraint(equalTo: split.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: split.bottomAnchor),
            right.topAnchor.constraint(equalTo: split.topAnchor),
            right.bottomAnchor.constraint(equalTo: split.bottomAnchor),
            rail.topAnchor.constraint(equalTo: split.topAnchor),
            rail.bottomAnchor.constraint(equalTo: split.bottomAnchor),
            sidebar.widthAnchor.constraint(greaterThanOrEqualToConstant: 120),
            sidebar.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
            right.widthAnchor.constraint(greaterThanOrEqualToConstant: 500),
            sidebarPref,
        ])
        split.setHoldingPriority(NSLayoutConstraint.Priority(270), forSubviewAt: 0)  // 窄条锁死不可拖
        split.setHoldingPriority(NSLayoutConstraint.Priority(260), forSubviewAt: 1)
        // 0.2s:999 优先级还在时把 divider 摆到位;3s:降到 250(低于 holding 260),holding 会记住当前位置,拖动自由且不回弹
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.split.setPosition(288, ofDividerAt: 0)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            sidebarPref.priority = NSLayoutConstraint.Priority(250)
        }
        setupContextMenu()
        setupChatContextMenu()
    }
}
