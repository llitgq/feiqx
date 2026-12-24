//  SettingsPanels.swift — 设置面板:我的头像色盘 / 分类行 / 用户·系统两详情面板(手动 frame 布局;「关于」详情=V2 关于页内嵌,见 AppDelegate+Settings.rebuildAboutPane)
import AppKit

/// 我的头像底色盘(用户设置页可选,顺序即 Settings.avatarColorIndex 的索引)
let avatarPalette: [NSColor] = [
    .systemBlue, .systemTeal, .systemGreen, .systemYellow,
    .systemOrange, .systemRed, .systemPink, .systemPurple,
]

/// 设置分类行:图标+标题(左)+ 箭头(右),悬停高亮;不用 NSButton(无边框按钮对齐不可控,实测文字跑右边)
final class SettingRowView: NSView {
    var onClick: (() -> Void)?
    private let icon = NSImageView()
    private let titleL: NSTextField
    private var hover = false { didSet { layer?.backgroundColor = hover ? NSColor.labelColor.withAlphaComponent(0.06).cgColor : nil } }

    init(title: String, symbol: String, action: @escaping () -> Void) {
        titleL = NSTextField(labelWithString: title)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        onClick = action
        wantsLayer = true

        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .regular))
        icon.contentTintColor = .secondaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)

        titleL.font = .systemFont(ofSize: 14)
        titleL.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleL)

        let chev = NSTextField(labelWithString: "›")
        chev.font = .systemFont(ofSize: 15)
        chev.textColor = .tertiaryLabelColor
        chev.translatesAutoresizingMaskIntoConstraints = false
        addSubview(chev)

        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleL.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            titleL.centerYAnchor.constraint(equalTo: centerYAnchor),
            chev.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            chev.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: 42),
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for ta in trackingAreas { removeTrackingArea(ta) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
}

// ============ 设置详情面板(三块)============
// 布局方式:子视图全部走 frame,layout() 手动排——不走自动布局(此前约束+autoresizing 掩码混用
// 连续四轮翻车:输入框 frame 全 0、行容器宽 0、面板内容全部叠置)。每块宽度固定 460 居中。

/// 用户设置:大头像+色盘+表单卡片(昵称/主机名)+保存
final class UserSettingsPanel: NSView {
    let avatarBig: AvatarView
    let dots: [NSButton]
    let cardBG = NSView()
    let nameLabel = NSTextField(labelWithString: "昵称")
    let nameField = NSTextField()
    let sepLine = NSView()
    let hostLabel = NSTextField(labelWithString: "主机名")
    let hostField = NSTextField()
    let saveBtn = NSButton(title: "保存并广播", target: nil, action: nil)
    let hint = NSTextField(labelWithString: "点色块换头像底色;保存后重新广播,同事列表立即刷新")

    init(userName: String, colorIndex: Int) {
        avatarBig = AvatarView(letter: String(userName.prefix(1)), size: 64)
        avatarBig.circleColor = avatarPalette[min(colorIndex, avatarPalette.count - 1)]
        var ds: [NSButton] = []
        for (i, c) in avatarPalette.enumerated() {
            let b = NSButton()
            b.wantsLayer = true
            b.layer?.backgroundColor = c.cgColor
            b.layer?.cornerRadius = 10
            b.layer?.borderWidth = i == colorIndex ? 2 : 0
            b.layer?.borderColor = NSColor.labelColor.cgColor
            b.isBordered = false
            b.title = ""
            b.tag = i
            b.toolTip = "头像颜色"
            ds.append(b)
        }
        dots = ds
        super.init(frame: .zero)
        for v: NSView in [avatarBig] + dots + [cardBG, nameLabel, nameField, sepLine, hostLabel, hostField, saveBtn, hint] {
            addSubview(v)
        }
        cardBG.wantsLayer = true
        cardBG.layer?.backgroundColor = NSColor.quaternarySystemFill.cgColor
        cardBG.layer?.cornerRadius = 8
        sepLine.wantsLayer = true
        sepLine.layer?.backgroundColor = NSColor.separatorColor.cgColor
        for f in [nameField, hostField] {
            f.font = .systemFont(ofSize: 13)
            f.isBezeled = true
            f.isEditable = true
            f.isSelectable = true
        }
        nameField.placeholderString = "昵称"
        hostField.placeholderString = "主机名"
        saveBtn.bezelStyle = .rounded
        saveBtn.font = .systemFont(ofSize: 13)
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .tertiaryLabelColor
        hint.alignment = .center
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize { NSSize(width: 460, height: 308) }

    override func layout() {
        super.layout()
        let w = max(300, bounds.width)
        avatarBig.frame = NSRect(x: (w - 64) / 2, y: 16, width: 64, height: 64)
        let dotW = 8 * 20 + 7 * 6
        let dotBaseX = (w - CGFloat(dotW)) / 2
        for (i, d) in dots.enumerated() {
            let dx = dotBaseX + CGFloat(i) * 26.0
            d.frame = NSRect(x: dx, y: 90, width: 20, height: 20)
        }
        cardBG.frame = NSRect(x: 0, y: 122, width: w, height: 92)
        nameLabel.frame = NSRect(x: 24, y: 122 + 14, width: 56, height: 18)
        nameField.frame = NSRect(x: 92, y: 122 + 9, width: w - 92 - 24, height: 28)
        sepLine.frame = NSRect(x: 24, y: 122 + 46, width: w - 48, height: 1)
        hostLabel.frame = NSRect(x: 24, y: 122 + 46 + 14, width: 56, height: 18)
        hostField.frame = NSRect(x: 92, y: 122 + 46 + 9, width: w - 92 - 24, height: 28)
        saveBtn.frame = NSRect(x: (w - 120) / 2, y: 230, width: 120, height: 30)
        hint.frame = NSRect(x: 24, y: 272, width: w - 48, height: 16)
    }

    /// 换色:大头像与选中描边一起刷
    func applyColor(_ i: Int) {
        avatarBig.circleColor = avatarPalette[min(i, avatarPalette.count - 1)]
        avatarBig.needsDisplay = true
        for (n, d) in dots.enumerated() {
            d.layer?.borderWidth = n == i ? 2 : 0
        }
    }

    func refreshAvatar(name: String, colorIndex: Int) {
        avatarBig.letter = String(name.prefix(1))
        applyColor(colorIndex)
    }
}

/// 系统设置:卡片三行(发送方式 / 网段+应用 / 接收目录+选择)+说明
final class SystemSettingsPanel: NSView {
    let sendModePopup = NSPopUpButton()
    let subnetField = NSTextField()
    let applyBtn = NSButton(title: "应用重扫", target: nil, action: nil)
    let saveDirLabel = NSTextField(labelWithString: "")
    let dirBtn = NSButton(title: "选择…", target: nil, action: nil)
    let cardBG = NSView()
    let sendLabel = NSTextField(labelWithString: "发送方式")
    let subLabel = NSTextField(labelWithString: "网段")
    let dirLabel = NSTextField(labelWithString: "接收目录")
    let sep1 = NSView()
    let sep2 = NSView()
    let note = NSTextField(labelWithString: "网段多个用 | 分隔;应用后会向新网段重新广播")

    init() {
        super.init(frame: .zero)
        for v: NSView in [cardBG, sendLabel, sendModePopup, sep1, subLabel, subnetField, applyBtn, sep2, dirLabel, saveDirLabel, dirBtn, note] {
            addSubview(v)
        }
        cardBG.wantsLayer = true
        cardBG.layer?.backgroundColor = NSColor.quaternarySystemFill.cgColor
        cardBG.layer?.cornerRadius = 8
        for s in [sep1, sep2] {
            s.wantsLayer = true
            s.layer?.backgroundColor = NSColor.separatorColor.cgColor
        }
        for l in [sendLabel, subLabel, dirLabel] {
            l.font = .systemFont(ofSize: 13)
            l.textColor = .secondaryLabelColor
        }
        sendModePopup.addItems(withTitles: ["Enter 发送", "Cmd+Enter 发送"])
        sendModePopup.font = .systemFont(ofSize: 13)
        subnetField.placeholderString = "如 192.168.31.|192.168.5."
        subnetField.font = .systemFont(ofSize: 13)
        subnetField.isBezeled = true
        subnetField.isEditable = true
        subnetField.isSelectable = true
        applyBtn.bezelStyle = .rounded
        applyBtn.font = .systemFont(ofSize: 12)
        saveDirLabel.font = .systemFont(ofSize: 12)
        saveDirLabel.textColor = .secondaryLabelColor
        saveDirLabel.lineBreakMode = .byTruncatingMiddle
        dirBtn.bezelStyle = .rounded
        dirBtn.font = .systemFont(ofSize: 12)
        note.font = .systemFont(ofSize: 11)
        note.textColor = .tertiaryLabelColor
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize { NSSize(width: 460, height: 204) }

    override func layout() {
        super.layout()
        let w = max(300, bounds.width)
        let rowH: CGFloat = 46
        cardBG.frame = NSRect(x: 0, y: 16, width: w, height: rowH * 3)
        sendLabel.frame = NSRect(x: 24, y: 16 + 14, width: 60, height: 18)
        sendModePopup.frame = NSRect(x: 96, y: 16 + 10, width: w - 96 - 24, height: 26)
        sep1.frame = NSRect(x: 24, y: 16 + rowH, width: w - 48, height: 1)
        subLabel.frame = NSRect(x: 24, y: 16 + rowH + 14, width: 60, height: 18)
        subnetField.frame = NSRect(x: 96, y: 16 + rowH + 9, width: w - 96 - 24 - 92, height: 28)
        applyBtn.frame = NSRect(x: w - 24 - 84, y: 16 + rowH + 9, width: 84, height: 28)
        sep2.frame = NSRect(x: 24, y: 16 + rowH * 2, width: w - 48, height: 1)
        dirLabel.frame = NSRect(x: 24, y: 16 + rowH * 2 + 14, width: 60, height: 18)
        saveDirLabel.frame = NSRect(x: 96, y: 16 + rowH * 2 + 14, width: w - 96 - 24 - 76, height: 18)
        dirBtn.frame = NSRect(x: w - 24 - 68, y: 16 + rowH * 2 + 9, width: 68, height: 28)
        note.frame = NSRect(x: 24, y: 16 + rowH * 3 + 12, width: w - 48, height: 16)
    }
}
