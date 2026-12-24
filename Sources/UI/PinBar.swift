//  PinBar.swift — 置顶区:圆形头像格子(首字圆底+在线点+未读角标)与手动网格布局
import AppKit

// 置顶区圆形头像:首字圆底 + 右下在线点 + 右上未读角标(飞书式)
// 置顶格子:上圆头像(40px)+间隔+下方昵称;格子 50×62
final class PinAvatarButton: NSButton {
    let pinIP: String
    let pinName: String
    let pinOnline: Bool
    let pinUnread: Int

    init(fellow f: Fellow, display: String, unread: Int) {
        pinIP = f.ip
        pinName = display
        pinOnline = f.online
        pinUnread = unread
        super.init(frame: NSRect(x: 0, y: 0, width: 50, height: 62))
        isBordered = false
        title = ""
        toolTip = "\(display)(\(f.ip))"
        identifier = NSUserInterfaceItemIdentifier(f.ip)
        setAccessibilityElement(true)
        // 昵称用实体 label 固定在格子底部(坐标与 isFlipped 同语义,位置不会错)
        let nameL = NSTextField(labelWithString: display)
        nameL.font = .systemFont(ofSize: 11)
        nameL.textColor = .labelColor
        nameL.alignment = .center
        nameL.lineBreakMode = .byTruncatingTail
        nameL.frame = NSRect(x: 0, y: 49, width: 50, height: 13)
        nameL.autoresizingMask = [.width]
        addSubview(nameL)
    }
    required init?(coder: NSCoder) { fatalError() }

    // 无标题无图片的按钮没有固有尺寸,布局会压塌 → 显式声明
    override var intrinsicContentSize: NSSize { NSSize(width: 50, height: 62) }

    // 与 PinBarView 同为 flipped:y 从顶部往下,与昵称 label 的 frame 同语义
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        // 圆 40px 顶部居中:flipped 坐标圆占 y 4..44
        let d: CGFloat = 40
        let cx = (bounds.width - d) / 2
        let cy: CGFloat = 4
        let circle = NSBezierPath(ovalIn: NSRect(x: cx, y: cy, width: d, height: d))
        Self.color(for: pinIP).setFill()
        circle.fill()

        // 圆内首字居中
        let ch = String(pinName.prefix(1))
        let para = NSMutableParagraphStyle(); para.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: NSColor.white, .paragraphStyle: para,
        ]
        let sz = (ch as NSString).size(withAttributes: attrs)
        (ch as NSString).draw(at: NSPoint(x: cx + (d - sz.width) / 2, y: cy + (d - sz.height) / 2), withAttributes: attrs)

        // 右下在线点(骑在圆边缘:圆底 y=44,点略越界骑边)
        if pinOnline {
            let dot = NSBezierPath(ovalIn: NSRect(x: cx + d - 7, y: cy + d - 8, width: 9, height: 9))
            NSColor.systemGreen.setFill(); dot.fill()
            NSColor.white.setStroke(); dot.lineWidth = 1.5; dot.stroke()
        }

        // 右上未读角标(收在格子内)
        if pinUnread > 0 {
            let text = pinUnread > 99 ? "99+" : "\(pinUnread)"
            let battrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 9, weight: .semibold),
                .foregroundColor: NSColor.white, .paragraphStyle: para,
            ]
            let tsz = (text as NSString).size(withAttributes: battrs)
            let dw = max(14, ceil(tsz.width) + 6), dh: CGFloat = 14
            let bx = min(cx + d - dw / 2 + 3, bounds.width - dw)
            let by = max(cy - dh / 2 + 2, 0)
            let badge = NSBezierPath(roundedRect: NSRect(x: bx, y: by, width: dw, height: dh), xRadius: dh / 2, yRadius: dh / 2)
            NSColor.systemRed.setFill(); badge.fill()
            (text as NSString).draw(at: NSPoint(x: bx + (dw - tsz.width) / 2, y: by + (dh - tsz.height) / 2), withAttributes: battrs)
        }
    }

    // ip 哈希 → 固定色相(同人同色)
    static func color(for ip: String) -> NSColor {
        var h: UInt64 = 5381
        for b in ip.utf8 { h = h &* 33 &+ UInt64(b) }
        return NSColor(hue: CGFloat(h % 360) / 360, saturation: 0.55, brightness: 0.85, alpha: 1)
    }
}

// 置顶容器:手动布局每行 4 个格子(NSGridView.removeRow 会残留僵尸视图,弃用)
final class PinBarView: NSView {
    static let cellW: CGFloat = 50
    static let cellH: CGFloat = 62
    static let gapX: CGFloat = 8
    static let gapY: CGFloat = 6
    static let perRow = 4

    override var isFlipped: Bool { true }

    func set(cells: [NSView]) {
        subviews.forEach { $0.removeFromSuperview() } // 整树清理,无残留
        for c in cells { addSubview(c) }
        needsLayout = true
        invalidateIntrinsicContentSize()
    }

    override func layout() {
        super.layout()
        for (i, v) in subviews.enumerated() {
            let row = i / Self.perRow, col = i % Self.perRow
            let x = Self.gapX + CGFloat(col) * (Self.cellW + Self.gapX)
            let y = Self.gapY + CGFloat(row) * (Self.cellH + Self.gapY)
            v.frame = NSRect(x: x, y: y, width: Self.cellW, height: Self.cellH)
        }
    }

    static func contentHeight(forRows rows: Int) -> CGFloat {
        guard rows > 0 else { return 0 }
        return gapY * 2 + CGFloat(rows) * cellH + CGFloat(rows - 1) * gapY
    }

    override var intrinsicContentSize: NSSize {
        let rows = (subviews.count + Self.perRow - 1) / Self.perRow
        return NSSize(width: NSView.noIntrinsicMetric, height: Self.contentHeight(forRows: rows))
    }
}
