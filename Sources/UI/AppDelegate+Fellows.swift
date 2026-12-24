//  AppDelegate+Fellows.swift — 好友列表(AppDelegate extension):表格渲染/置顶/备注/EngineDelegate 回调/动效角标
import AppKit

extension AppDelegate {
    // MARK: 好友列表动作
    @objc func tableClicked(_ s: Any?) {
        if sidebarPage != 0 { showSidebarPage(0) }   // 在设置页时点同事,侧栏切回联系人列表
        showRightPane(0)                             // 详情开着的话关掉,回到聊天视图
        let row = table.selectedRow
        guard row >= 0, row < fellowList.count else { return }
        select(fellow: fellowList[row])
    }

    // 显示名:本机备注优先,否则协议名(昵称/账号)
    func displayName(for f: Fellow) -> String {
        engine.alias(for: f.ip) ?? f.name
    }

    // MARK: 右键菜单(置顶/备注)
    func setupContextMenu() {
        let pinItem = NSMenuItem(title: "置顶到顶部", action: #selector(togglePinFromList(_:)), keyEquivalent: "")
        pinItem.target = self
        let aliasItem = NSMenuItem(title: "设置备注…", action: #selector(editAlias(_:)), keyEquivalent: "")
        aliasItem.target = self
        let menu = NSMenu()
        menu.addItem(pinItem)
        menu.addItem(aliasItem)
        menu.delegate = self
        table.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        guard row >= 0, row < fellowList.count,
              let pinItem = menu.item(at: 0) else { return }
        let ip = fellowList[row].ip
        pinItem.representedObject = ip
        pinItem.title = engine.isPinned(ip: ip) ? "取消置顶" : "置顶到顶部"
    }

    @objc func togglePinFromList(_ s: Any?) {
        guard let it = s as? NSMenuItem, let ip = it.representedObject as? String else { return }
        engine.togglePin(ip: ip)
    }

    @objc func editAlias(_ s: Any?) {
        let row = table.clickedRow
        guard row >= 0, row < fellowList.count else { return }
        let f = fellowList[row]
        let alert = NSAlert()
        alert.messageText = "设置备注 — \(f.name)"
        alert.informativeText = "备注只保存在本机,对方看不到。留空保存则清除备注。"
        let tf = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        tf.stringValue = engine.alias(for: f.ip) ?? ""
        alert.accessoryView = tf
        alert.window.initialFirstResponder = tf
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn {
            engine.setAlias(ip: f.ip, tf.stringValue)
        }
    }

    // MARK: 置顶区(侧栏顶部圆形头像网格)
    func rebuildPinBar() {
        guard pinBar != nil else { return }
        var cells: [NSView] = []
        for ip in engine.pinList {
            guard let f = fellowList.first(where: { $0.ip == ip }) else { continue }
            let b = PinAvatarButton(fellow: f, display: displayName(for: f), unread: engine.unreadCount(for: ip))
            b.target = self
            b.action = #selector(pinClicked(_:))
            let m = NSMenu()
            let it = NSMenuItem(title: "取消置顶", action: #selector(unpinFromAvatar(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = ip
            m.addItem(it)
            b.menu = m
            cells.append(b)
        }
        pinBar.set(cells: cells)
        if cells.isEmpty {
            pinHeightC.constant = 0
            pinScroll.isHidden = true
            pinSep.isHidden = true
        } else {
            pinScroll.isHidden = false
            pinSep.isHidden = false
            let rows = (cells.count + PinBarView.perRow - 1) / PinBarView.perRow
            let h = PinBarView.contentHeight(forRows: rows)
            pinHeightC.constant = h
            // documentView 必须有真实高度,否则鼠标命中测试失效(按钮点不动)
            pinBar.frame = NSRect(x: 0, y: 0, width: pinScroll.contentView.bounds.width, height: h)
            pinBar.needsLayout = true
        }
    }

    @objc func pinClicked(_ s: Any?) {
        guard let b = s as? NSButton, let ip = b.identifier?.rawValue,
              let f = fellowList.first(where: { $0.ip == ip }) else { return }
        if let row = fellowList.firstIndex(where: { $0.ip == ip }) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            table.scrollRowToVisible(row)
        }
        select(fellow: f)
    }

    @objc func unpinFromAvatar(_ s: Any?) {
        guard let it = s as? NSMenuItem, let ip = it.representedObject as? String else { return }
        engine.togglePin(ip: ip)
    }

    // MARK: 发送类动作
    @objc func sendKnock(_ s: Any?) {
        guard let ip = selectedIP else { return }
        engine.sendKnock(to: ip)
        SupportNudge.track()   // 支持提醒打点:抖一抖真实触发
    }

    @objc func chooseFile(_ s: Any?) {
        guard selectedIP != nil else { return }
        let p = NSOpenPanel()
        p.canChooseFiles = true
        p.canChooseDirectories = false
        p.allowsMultipleSelection = true
        p.begin { [weak self] r in
            guard r == .OK, let self, let ip = self.selectedIP else { return }
            self.confirmAndSend(p.urls, to: ip)
        }
    }

    // MARK: EngineDelegate
    func engineDidUpdate(fellows: [Fellow]) {
        fellowList = fellows.sorted {
            if $0.online != $1.online { return $0.online }
            return $0.name < $1.name
        }
        syncColumnWidth()
        table.reloadData()
        rebuildPinBar()
        updateDockBadge()
    }

    func engineDidAdd(item: ChatItem, to ip: String) {
        if ip == selectedIP {
            chatTable.reloadData()
            scrollToBottom()
            if window.isKeyWindow { engine.markRead(ip: ip) }
        }
        table.reloadData()
        rebuildPinBar() // 置顶头像未读角标
    }

    func engineDidUpdateAll(ip: String, items: [ChatItem]) {
        if ip == selectedIP { rebuildChat() }
    }

    func engineDidReceiveKnock(from: Fellow) {
        shakeWindow()
    }

    // MARK: 动效与角标
    // 窗口抖动:左右交替偏移、幅度衰减(收/发抖一抖都晃)
    private func shakeWindow() {
        guard let w = window else { return }
        let orig = w.frame.origin
        let seq: [CGFloat] = [-10, 10, -8, 8, -5, 5, 0]
        for (i, dx) in seq.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.05) {
                w.setFrameOrigin(NSPoint(x: orig.x + dx, y: orig.y))
            }
        }
    }

    // Dock 图标未读角标:总数>0 显示红点数字,否则清掉
    func updateDockBadge() {
        let n = engine.totalUnread()
        NSApp.dockTile.badgeLabel = n > 0 ? "\(n)" : nil
    }

    // 窗口回前台(key):当前会话立即清未读并刷新角标——后台收的消息在查看后角标不再残留
    func windowDidBecomeKey(_ notification: Notification) {
        guard notification.object as? NSWindow == window, let ip = selectedIP else { return }
        engine.markRead(ip: ip)
        table.reloadData()
        rebuildPinBar()
        updateDockBadge()
    }

    // MARK: NSTableView 代理(左:好友列表 右:聊天记录)
    func numberOfRows(in tableView: NSTableView) -> Int {
        tableView == chatTable ? chatItems.count : fellowList.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard tableView == chatTable, row < chatItems.count else { return 54 }
        let item = chatItems[row]
        if case .text(out: let o, body: let body, time: _) = item {
            let l = makeTextBubbleLabel(body: body, out: o)
            l.preferredMaxLayoutWidth = chatTable.tableColumns[0].width * 0.7 - 36
            return l.fittingSize.height + 34   // 气泡内边距14 + 行距6 + 时间行14
        }
        if case .file = item { return 56 }   // 文件卡片:标题行 + 操作链接行
        if case .image(_, let url, _, _) = item {
            return imageThumbSize(url).height + 22   // 图(4)+空隙(2)+时间行(14)+下边(2)
        }
        return 26   // 抖动单行
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if tableView == chatTable {
            guard row < chatItems.count else { return nil }
            return chatCell(for: chatItems[row])
        }
        guard row < fellowList.count else { return nil }
        let f = fellowList[row]
        let cell = NSView()
        // 悬停整行显示完整信息(列表宽度有限,名字/设备名可能省略)
        cell.toolTip = "\(f.name)\n\(f.host)\n\(f.ip)"

        let shown = displayName(for: f)
        let avatar = AvatarView(letter: String(shown.prefix(1).uppercased()))
        // 置顶好友:列表头像用置顶区同款 ip-hash 色,保证两处观感一致
        if engine.isPinned(ip: f.ip) { avatar.circleColor = PinAvatarButton.color(for: f.ip) }
        let nameL = NSTextField(labelWithString: shown + (f.online ? "" : "  (离线)"))
        nameL.font = .systemFont(ofSize: 13)
        nameL.lineBreakMode = .byTruncatingTail
        let hostL = NSTextField(labelWithString: (shown != f.name ? f.name + " · " : "") + f.ip)
        hostL.font = .systemFont(ofSize: 10)
        hostL.textColor = .secondaryLabelColor
        hostL.lineBreakMode = .byTruncatingTail

        let nameCol = NSStackView(views: [nameL, hostL])
        nameCol.orientation = .vertical
        nameCol.alignment = .leading
        nameCol.spacing = 2

        let unreadN = engine.unreadCount(for: f.ip)
        let badge = NSTextField(labelWithString: "\(unreadN)")
        badge.wantsLayer = true
        badge.layer?.backgroundColor = NSColor.systemRed.cgColor
        badge.layer?.cornerRadius = 8
        badge.textColor = .white
        badge.font = .systemFont(ofSize: 10, weight: .semibold)
        badge.alignment = .center
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.widthAnchor.constraint(equalToConstant: 16).isActive = true
        badge.heightAnchor.constraint(equalToConstant: 16).isActive = true
        badge.isHidden = unreadN == 0

        let dot = StatusDotView(online: f.online)
        dot.identifier = NSUserInterfaceItemIdentifier("dot")

        // 布局:在线点在最左(名字前),头像随后,角标靠右(尺寸由自绘视图 intrinsic 提供)
        cell.addSubview(dot); cell.addSubview(avatar); cell.addSubview(nameCol); cell.addSubview(badge)
        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
            dot.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            avatar.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 7),
            avatar.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            nameCol.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 7),
            nameCol.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            nameCol.trailingAnchor.constraint(lessThanOrEqualTo: badge.leadingAnchor, constant: -5),
            badge.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
            badge.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}
