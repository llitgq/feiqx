//  Controls.swift — 通用控件:输入框 / 头像 / 状态点 / 拖拽滚动容器 / 时间与大小格式化
import AppKit

// 供聊天区等使用的时间与文件大小格式化
func fmtSize(_ n: UInt64) -> String {
    if n >= 1 << 30 { return String(format: "%.1f GB", Double(n) / 1073741824) }
    if n >= 1 << 20 { return String(format: "%.1f MB", Double(n) / 1048576) }
    if n >= 1 << 10 { return String(format: "%.1f KB", Double(n) / 1024) }
    return "\(n) B"
}

func fmtTime(_ d: Date) -> String {
    let f = DateFormatter(); f.dateFormat = "HH:mm"
    return f.string(from: d)
}

// 输入框:发送方式可切(Enter 发送 / Cmd+Enter 发送,见 Settings.sendByEnter);配色手动跟随系统深浅模式
final class InputTextView: NSTextView {
    var onSend: (() -> Void)?
    var onImage: ((NSImage) -> Void)?
    private var currentFG: NSColor = .black   // 当前字色缓存(getter 里禁读 self.textColor,否则无限递归)
    override func insertNewline(_ sender: Any?) {
        let e = NSApp.currentEvent
        let shift = e?.modifierFlags.contains(.shift) ?? false
        let cmd = e?.modifierFlags.contains(.command) ?? false
        if Settings.shared.sendByEnter {
            // Enter 模式:Shift+Enter 换行,其余(Enter/Cmd+Enter)发送
            if shift { super.insertNewline(sender) } else { onSend?() }
        } else {
            // Cmd+Enter 模式:Cmd+Enter 发送(Cmd+\r 一般已被默认按钮截走,此处兜底),Enter/Shift+Enter 换行
            if cmd { onSend?() } else { super.insertNewline(sender) }
        }
    }
    // 截图/图片粘贴:不进输入框,直接走发送(图片 → 临时 PNG → 文件传输)
    override func paste(_ sender: Any?) {
        if let img = NSImage(pasteboard: NSPasteboard.general) {
            onImage?(img)
        } else {
            super.paste(sender)
        }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncColors()
    }
    func syncColors() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        drawsBackground = true
        backgroundColor = dark ? NSColor(red: 0.12, green: 0.12, blue: 0.14, alpha: 1)
                              : NSColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1)
        currentFG = dark ? .white : .black
        insertionPointColor = dark ? .white : .black
        wantsLayer = true
        layer?.borderColor = NSColor.separatorColor.cgColor   // 输入框描边,和聊天区分开
        layer?.borderWidth = 1
        layer?.cornerRadius = 6
        var attrs = typingAttributes
        attrs[.foregroundColor] = currentFG   // 即将输入的字色
        typingAttributes = attrs
        needsDisplay = true
    }
    // 每次取「即将输入的属性」时注入缓存字色(不碰文本流,不影响选择)
    override var typingAttributes: [NSAttributedString.Key: Any] {
        get {
            var a = super.typingAttributes
            a[.foregroundColor] = currentFG
            return a
        }
        set { super.typingAttributes = newValue }
    }
}

// 头像:圆底 + 首字母(自绘,尺寸走 intrinsic,规避列表 cell 里常量尺寸约束不生效的问题)
final class AvatarView: NSView {
    var letter: String
    let pointSize: CGFloat
    var circleColor: NSColor = .controlAccentColor
    /// 点击动作(设置页里点头像循环换色用)
    var onClick: (() -> Void)?
    init(letter: String, size: CGFloat = 28) {
        self.letter = letter
        self.pointSize = size
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func draw(_ dirtyRect: NSRect) {
        circleColor.setFill()
        NSBezierPath(ovalIn: bounds).fill()
        let p = NSMutableParagraphStyle()
        p.alignment = .center
        let fs = pointSize * 0.42
        (letter as NSString).draw(
            in: NSRect(x: 0, y: bounds.height / 2 - fs / 2, width: bounds.width, height: fs),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: fs, weight: .medium),
                .foregroundColor: NSColor.white,
                .paragraphStyle: p,
            ])
    }
    override var intrinsicContentSize: NSSize { NSSize(width: pointSize, height: pointSize) }
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// 在线状态圆点:绿=在线 灰=离线(自绘)
final class StatusDotView: NSView {
    let online: Bool
    init(online: Bool) {
        self.online = online
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func draw(_ dirtyRect: NSRect) {
        (online ? NSColor.systemGreen : NSColor.systemGray).setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 0.5, dy: 0.5)).fill()
    }
    override var intrinsicContentSize: NSSize { NSSize(width: 7, height: 7) }
}

// 聊天区滚动容器:支持把文件直接拖进来发送
final class FileDropScrollView: NSScrollView {
    var onFiles: (([URL]) -> Void)?
    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            onFiles?(urls)
            return true
        }
        return false
    }
}

// 内容从顶部排布的容器:NSScrollView 的 documentView 需要 flipped 才能从上往下显示并纵向滚动
final class FlippedContainer: NSView {
    override var isFlipped: Bool { true }
}
