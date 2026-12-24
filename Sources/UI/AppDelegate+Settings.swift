//  AppDelegate+Settings.swift — 设置页(AppDelegate extension):侧栏分类页/详情面板切换/表单保存接线
import AppKit
import SwiftUI   // NSHostingView:「关于」详情内嵌 V2 AboutView

extension AppDelegate {
    // MARK: 页面切换
    /// 侧栏页面切换:0=联系人 1=设置分类列表
    func showSidebarPage(_ p: Int) {
        sidebarPage = p
        contactsPage.isHidden = p != 0
        settingsListPage.isHidden = p != 1
        syncRailHighlight()
    }

    /// 窄条当前模块高亮:聊天(侧栏联系人页)/设置(其余页)谁在当前谁着色+底色加深
    private func syncRailHighlight() {
        let chatActive = sidebarPage == 0
        railChat.contentTintColor = chatActive ? .controlAccentColor : .secondaryLabelColor
        railChat.layer?.backgroundColor = chatActive
            ? NSColor.labelColor.withAlphaComponent(0.10).cgColor : nil
        railGear.contentTintColor = chatActive ? .secondaryLabelColor : .controlAccentColor
        railGear.layer?.backgroundColor = chatActive
            ? nil : NSColor.labelColor.withAlphaComponent(0.10).cgColor
    }

    /// 聊天区两态:0=聊天 1=设置详情
    func showRightPane(_ p: Int) {
        chatArea.isHidden = p != 0
        settingsPane.isHidden = p != 1
    }

    /// 设置详情页切换:0=用户设置 1=系统设置 2=关于(V2 关于页内嵌详情区,不弹独立窗)
    func showDetailPage(_ d: Int) {
        detailPage = d
        showRightPane(1)
        detailTitle.stringValue = ["用户设置", "系统设置", "关于"][d]
        userPanel.isHidden = d != 0
        systemPanel.isHidden = d != 1
        if d == 2 { rebuildAboutPane() }
        aboutPane.isHidden = d != 2
        syncSettingsUI()
    }

    /// 「关于」详情内容:每次进入重建一次(AboutView 创建时读 GitHubSweeper 缓存,
    /// 重建=后台扫描完成后再进来,项目区/个人描述也能及时显示)
    func rebuildAboutPane() {
        guard let aboutPane else { return }
        MainActor.assumeIsolated {
            let host = NSHostingView(rootView: AboutView(config: FeiQXAbout.makeConfig()))
            host.frame = NSRect(x: 0, y: 0, width: 480, height: host.fittingSize.height)
            aboutPane.documentView = host
        }
    }

    @objc func railGearClicked(_ s: Any?) {
        showSidebarPage(sidebarPage == 0 ? 1 : 0)
    }

    /// 窄条头像:直达用户设置(侧栏切到设置列表,详情开在聊天区)
    func openUserSettings() {
        showSidebarPage(1)
        showDetailPage(0)
    }

    /// 详情页「返回」:回聊天视图 + 侧栏回联系人列表
    @objc func backToChat(_ s: Any?) {
        showRightPane(0)
        showSidebarPage(0)
    }

    /// 把 ini 里的现值回填到各输入控件
    private func syncSettingsUI() {
        userPanel.nameField.stringValue = Settings.shared.userName
        userPanel.hostField.stringValue = Settings.shared.hostName
        systemPanel.sendModePopup.selectItem(at: Settings.shared.sendByEnter ? 0 : 1)
        systemPanel.subnetField.stringValue = Settings.shared.customGroups.joined(separator: "|")
        systemPanel.saveDirLabel.stringValue = Settings.shared.saveDir.path
        userPanel.refreshAvatar(name: Settings.shared.userName, colorIndex: Settings.shared.avatarColorIndex)
        refreshRailAvatar()
    }

    private func refreshRailAvatar() {
        railAvatar.letter = String(Settings.shared.userName.prefix(1))
        railAvatar.circleColor = avatarPalette[min(Settings.shared.avatarColorIndex, avatarPalette.count - 1)]
        railAvatar.needsDisplay = true
    }

    // MARK: 表单动作
    /// 头像底色圆点点击
    @objc func avatarColorClicked(_ s: Any?) {
        guard let b = s as? NSButton, b.tag < avatarPalette.count else { return }
        let i = b.tag
        Settings.shared.setAvatarColor(i)
        userPanel.applyColor(i)
        refreshRailAvatar()
    }

    /// 保存个人资料:写 ini + 更新编解码器 + 重新广播上线包(别人列表里我的名字即时刷新)
    @objc func saveUserProfile(_ s: Any?) {
        let name = userPanel.nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        var host = userPanel.hostField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            userPanel.nameField.textColor = .systemRed
            return
        }
        userPanel.nameField.textColor = .labelColor
        if host.isEmpty { host = "Mac" }
        Settings.shared.update(name: name, host: host)
        codecInit.myName = Settings.shared.userName   // engine.codec 与 codecInit 是同一实例
        codecInit.myHost = Settings.shared.hostName
        engine.rescan()                               // 重新广播上线包
        userPanel.refreshAvatar(name: name, colorIndex: Settings.shared.avatarColorIndex)
        refreshRailAvatar()
        table.reloadData()
        Log.info("个人资料已保存并广播:name=\(name) host=\(host)")
        userPanel.saveBtn.title = "已保存 ✓"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.userPanel.saveBtn.title = "保存并广播"
        }
    }

    /// 发送方式下拉(系统设置页)
    @objc func sendModeChanged(_ s: Any?) {
        Settings.shared.setSendByEnter(systemPanel.sendModePopup.indexOfSelectedItem == 0)
        applySendKeyEquivalent()
    }

    /// 自定义网段应用
    @objc func applySubnet(_ s: Any?) {
        Settings.shared.update(customGroup: systemPanel.subnetField.stringValue.trimmingCharacters(in: .whitespaces))
        engine.setSubnets(Settings.shared.customGroups)
        systemPanel.subnetField.stringValue = Settings.shared.customGroups.joined(separator: "|")
    }

    /// 文件接收目录选择
    @objc func chooseSaveDir(_ s: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = Settings.shared.saveDir
        panel.message = "选择文件接收目录"
        panel.beginSheetModal(for: window) { [weak self] res in
            guard res == .OK, let url = panel.url else { return }
            Settings.shared.setSaveDir(url)
            self?.systemPanel.saveDirLabel.stringValue = url.path
        }
    }

    // MARK: 页面构建(装配期由主文件调用)
    /// 侧栏:设置分类列表页
    func buildSettingsPages() {
        let title = NSTextField(labelWithString: "设置")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.translatesAutoresizingMaskIntoConstraints = false
        settingsListPage.addSubview(title)

        var list: [NSView] = []
        for (t, sym, d) in [("用户设置", "person.crop.circle", 0), ("系统设置", "gearshape", 1), ("关于", "info.circle", 2)] {
            list.append(SettingRowView(title: t, symbol: sym) { [weak self] in self?.showDetailPage(d) })
            list.append(sepLine())
        }
        list.append(NSView())
        let rows = NSStackView(views: list)
        rows.orientation = .vertical
        rows.alignment = .width
        rows.spacing = 0
        rows.translatesAutoresizingMaskIntoConstraints = false
        settingsListPage.addSubview(rows)
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: settingsListPage.topAnchor, constant: 16),
            title.leadingAnchor.constraint(equalTo: settingsListPage.leadingAnchor, constant: 16),
            rows.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 12),
            rows.leadingAnchor.constraint(equalTo: settingsListPage.leadingAnchor, constant: 8),
            rows.trailingAnchor.constraint(equalTo: settingsListPage.trailingAnchor, constant: -8),
            rows.bottomAnchor.constraint(lessThanOrEqualTo: settingsListPage.bottomAnchor),
        ])
    }

    /// 设置详情面板(放右侧聊天区,宽):导航条 + 两个内容面板
    func buildSettingsPane() {
        let back = NSButton(title: "返回", target: self, action: #selector(backToChat(_:)))
        back.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: nil)
        back.imagePosition = .imageLeading
        back.isBordered = false
        back.font = .systemFont(ofSize: 13)
        back.translatesAutoresizingMaskIntoConstraints = false
        settingsPane.addSubview(back)

        detailTitle = NSTextField(labelWithString: "用户设置")
        detailTitle.font = .systemFont(ofSize: 15, weight: .semibold)
        detailTitle.alignment = .center
        detailTitle.translatesAutoresizingMaskIntoConstraints = false
        settingsPane.addSubview(detailTitle)

        let navSep = sepLine()
        settingsPane.addSubview(navSep)

        userPanel = UserSettingsPanel(userName: Settings.shared.userName, colorIndex: Settings.shared.avatarColorIndex)
        systemPanel = SystemSettingsPanel()
        // 「关于」详情 = V2 关于页内嵌(480 宽,内容超高走滚动);内容进页时重建(rebuildAboutPane)
        aboutPane = NSScrollView()
        aboutPane.hasVerticalScroller = true
        aboutPane.drawsBackground = false
        aboutPane.translatesAutoresizingMaskIntoConstraints = false
        settingsPane.addSubview(aboutPane)
        NSLayoutConstraint.activate([
            aboutPane.topAnchor.constraint(equalTo: navSep.bottomAnchor, constant: 16),
            aboutPane.centerXAnchor.constraint(equalTo: settingsPane.centerXAnchor),
            aboutPane.widthAnchor.constraint(equalToConstant: 480),
            aboutPane.bottomAnchor.constraint(equalTo: settingsPane.bottomAnchor, constant: -16),
        ])
        // 两个面板尺寸走各自 intrinsicContentSize(宽 460),只钉位置不钉宽度
        for p in [userPanel!, systemPanel!] as [NSView] {
            p.translatesAutoresizingMaskIntoConstraints = false
            settingsPane.addSubview(p)
            NSLayoutConstraint.activate([
                p.topAnchor.constraint(equalTo: navSep.bottomAnchor, constant: 16),
                p.centerXAnchor.constraint(equalTo: settingsPane.centerXAnchor),
            ])
        }
        // target/action 接线:面板类无法指回 AppDelegate,统一在这里接
        userPanel.saveBtn.target = self
        userPanel.saveBtn.action = #selector(saveUserProfile(_:))
        for d in userPanel.dots {
            d.target = self
            d.action = #selector(avatarColorClicked(_:))
        }
        systemPanel.sendModePopup.target = self
        systemPanel.sendModePopup.action = #selector(sendModeChanged(_:))
        systemPanel.applyBtn.target = self
        systemPanel.applyBtn.action = #selector(applySubnet(_:))
        systemPanel.dirBtn.target = self
        systemPanel.dirBtn.action = #selector(chooseSaveDir(_:))

        NSLayoutConstraint.activate([
            back.leadingAnchor.constraint(equalTo: settingsPane.leadingAnchor, constant: 16),
            back.centerYAnchor.constraint(equalTo: detailTitle.centerYAnchor),
            detailTitle.topAnchor.constraint(equalTo: settingsPane.topAnchor, constant: 14),
            detailTitle.centerXAnchor.constraint(equalTo: settingsPane.centerXAnchor),
            navSep.topAnchor.constraint(equalTo: detailTitle.bottomAnchor, constant: 12),
            navSep.leadingAnchor.constraint(equalTo: settingsPane.leadingAnchor),
            navSep.trailingAnchor.constraint(equalTo: settingsPane.trailingAnchor),
        ])
    }

    private func sepLine() -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.separatorColor.cgColor
        v.translatesAutoresizingMaskIntoConstraints = false
        v.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return v
    }
}
