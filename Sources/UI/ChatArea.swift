//  ChatArea.swift — 聊天区行为(AppDelegate extension):消息渲染/文件卡片/表情面板/发送与选择
import AppKit

extension AppDelegate {
    // MARK: 会话选择与发送
    func select(fellow: Fellow) {
        selectedIP = fellow.ip
        engine.markRead(ip: fellow.ip)
        chatTitle.stringValue = "\(displayName(for: fellow))   (\(fellow.host) · \(fellow.ip))"
        rebuildChat()
        rebuildPinBar()   // 未读角标清零后立即重绘,否则红点气泡要等下一条消息才消失
        updateDockBadge()
        window.makeFirstResponder(input)
    }

    func sendInput() {
        guard let ip = selectedIP else { return }
        let text = input.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        input.string = ""
        engine.sendText(text, to: ip)
        SupportNudge.track()   // 支持提醒打点:文本消息真实发送
    }

    @objc func sendClicked(_ s: Any?) { sendInput() }

    // MARK: 发送方式(Enter / Cmd+Enter)
    /// 按模式设置发送按钮的键盘等效键:Enter 模式=裸 \r;Cmd+Enter 模式=Cmd+\r
    func applySendKeyEquivalent() {
        sendBtn.keyEquivalent = "\r"
        sendBtn.keyEquivalentModifierMask = Settings.shared.sendByEnter ? [] : [.command]
    }

    @objc func showSendModeMenu(_ s: Any?) {
        let m = NSMenu()
        let enter = NSMenuItem(title: "Enter 发送", action: #selector(setSendMode(_:)), keyEquivalent: "")
        enter.target = self
        enter.representedObject = true
        enter.state = Settings.shared.sendByEnter ? .on : .off
        let cmdEnter = NSMenuItem(title: "Cmd+Enter 发送", action: #selector(setSendMode(_:)), keyEquivalent: "")
        cmdEnter.target = self
        cmdEnter.representedObject = false
        cmdEnter.state = Settings.shared.sendByEnter ? .off : .on
        m.addItem(enter)
        m.addItem(cmdEnter)
        let btn = s as? NSView
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: btn?.bounds.height ?? 0), in: btn)
    }

    @objc func setSendMode(_ s: Any?) {
        guard let it = s as? NSMenuItem, let v = it.representedObject as? Bool else { return }
        Settings.shared.setSendByEnter(v)
        applySendKeyEquivalent()
    }

    // MARK: 聊天渲染
    func rebuildChat() {
        chatTable.reloadData()
        scrollToBottom()
    }

    // 当前选中会话的聊天记录
    var chatItems: [ChatItem] {
        guard let ip = selectedIP else { return [] }
        return engine.items(for: ip)
    }

    // 消息文本与颜色(行视图与行高计算共用);时间单独渲染在气泡外
    private func chatLabel(for item: ChatItem) -> (label: NSTextField, out: Bool) {
        let l: NSTextField
        var out = false
        switch item {
        case .text(out: let o, body: let body, time: _):
            out = o
            l = NSTextField(wrappingLabelWithString: body)
            l.textColor = o ? .linkColor : .labelColor
        case .file(out: let o, name: let name, size: let size, time: _, state: _, localURL: _, progress: _):
            out = o
            l = NSTextField(labelWithString: "\(o ? "发送文件" : "收到文件"): \(name)(\(fmtSize(size)))")
            l.textColor = .secondaryLabelColor
        case .knock(time: let time):
            l = NSTextField(labelWithString: "💥 窗口抖动  \(fmtTime(time))")
            l.textColor = .secondaryLabelColor
        case .image(out: let o, url: let url, size: let size, time: _):
            // 图片在 chatCell 已提前分流,此处仅为 switch 穷举兜底(实际不会走到)
            out = o
            l = NSTextField(labelWithString: "图片 \(url.lastPathComponent)(\(fmtSize(size)))")
            l.textColor = .secondaryLabelColor
        }
        l.font = .systemFont(ofSize: 13)
        return (l, out)
    }

    // 时间小字:放在气泡外,不可选中(复制消息不会带上时间)
    private func timeLabel(_ d: Date) -> NSTextField {
        let t = NSTextField(labelWithString: fmtTime(d))
        t.font = .systemFont(ofSize: 10)
        t.textColor = .secondaryLabelColor
        return t
    }

    // 文字气泡 label:正文中的飞秋表情标记(/:))渲染为行内 GIF,行高计算与渲染共用
    func makeTextBubbleLabel(body: String, out: Bool) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: "")
        let base: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: out ? NSColor.white : NSColor.labelColor,
        ]
        l.attributedStringValue = FeiqEmoji.attributed(body, base: base)
        l.font = .systemFont(ofSize: 13)
        return l
    }

    // 深浅模式判断(气泡配色用)
    private var isDark: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    // 行视图:文字=圆角气泡(自己蓝底白字靠右/对方灰底白字靠左);文件/抖动=居中灰字
    func chatCell(for item: ChatItem) -> NSView {
        let id = NSUserInterfaceItemIdentifier("chatRow")
        let cell = chatTable.makeView(withIdentifier: id, owner: self) ?? NSView()
        cell.identifier = id
        cell.subviews.forEach { $0.removeFromSuperview() }

        if case .knock = item {
            // 抖动:居中灰字
            let (l, _) = chatLabel(for: item)
            l.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(l)
            NSLayoutConstraint.activate([
                l.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
                l.topAnchor.constraint(equalTo: cell.topAnchor, constant: 5),
                l.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -5),
            ])
            return cell
        }

        if case .file(out: let o, name: let name, size: let size, time: _, state: let st, localURL: let localURL?, progress: _) = item {
            return makeFileCell(cell: cell, name: name, size: size, url: localURL, state: st, out: o)
        }

        if case .image(out: let o, url: let url, size: _, time: let time) = item {
            return makeImageCell(cell: cell, url: url, time: time, out: o)
        }

        guard case .text(out: let out, body: let body, time: let time) = item else { return cell }

        let l = makeTextBubbleLabel(body: body, out: out)
        l.isSelectable = true   // 消息文字可选中复制(时间在气泡外,不会复制进去)
        l.translatesAutoresizingMaskIntoConstraints = false
        l.preferredMaxLayoutWidth = chatTable.tableColumns[0].width * 0.7 - 36

        let bubble = NSView()
        bubble.wantsLayer = true
        bubble.layer?.cornerRadius = 10
        bubble.layer?.backgroundColor = out
            ? NSColor(red: 0.04, green: 0.42, blue: 0.99, alpha: 1).cgColor
            : (isDark ? NSColor(red: 0.17, green: 0.17, blue: 0.19, alpha: 1)
                      : NSColor(red: 0.93, green: 0.93, blue: 0.95, alpha: 1)).cgColor
        bubble.translatesAutoresizingMaskIntoConstraints = false
        bubble.addSubview(l)
        cell.addSubview(bubble)

        // 时间小字:气泡外下方,贴气泡一侧
        let tl = timeLabel(time)
        tl.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(tl)

        NSLayoutConstraint.activate([
            l.topAnchor.constraint(equalTo: bubble.topAnchor, constant: 7),
            l.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -7),
            l.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: 12),
            l.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -12),
            bubble.topAnchor.constraint(equalTo: cell.topAnchor, constant: 3),
            bubble.widthAnchor.constraint(lessThanOrEqualTo: cell.widthAnchor, multiplier: 0.7),
            out ? bubble.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -16)
                : bubble.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 16),
            tl.topAnchor.constraint(equalTo: bubble.bottomAnchor, constant: 2),
            tl.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -2),
            out ? tl.trailingAnchor.constraint(equalTo: bubble.trailingAnchor)
                : tl.leadingAnchor.constraint(equalTo: bubble.leadingAnchor),
        ])
        return cell
    }

    // 图片缩略渲染尺寸(行高与行视图共用):高 180、宽 260 上限,保比例;读不了图给占位尺寸
    func imageThumbSize(_ url: URL) -> NSSize {
        guard let img = NSImage(contentsOf: url), img.size.width > 0 else {
            return NSSize(width: 200, height: 20)
        }
        let maxW: CGFloat = 260, maxH: CGFloat = 180
        let s = img.size
        let k = min(maxW / s.width, maxH / s.height, 1)
        return NSSize(width: floor(s.width * k), height: floor(s.height * k))
    }

    // 图片消息:缩略图(单击系统「预览」打开原图)+ 时间小字,与文字气泡同侧;图片丢失显示灰字占位
    private func makeImageCell(cell: NSView, url: URL, time: Date, out: Bool) -> NSView {
        let img = NSImage(contentsOf: url)
        let sz = imageThumbSize(url)
        let tl = timeLabel(time)
        tl.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(tl)
        let body: NSView
        if let img {
            let v = TappableImageView()
            v.image = img
            v.fileURL = url
            v.wantsLayer = true
            v.layer?.cornerRadius = 6
            v.layer?.masksToBounds = true
            v.translatesAutoresizingMaskIntoConstraints = false
            v.onDoubleClick = { [weak self] in
                guard let self, let u = v.fileURL else { return }
                self.openImageURL(u)
            }
            // 右键菜单:另存为/复制(每卡片一个 menu 实例,representedObject 直接带文件 URL)
            let menu = NSMenu()
            for (t, sel) in [("另存为…", #selector(saveImageAs(_:))), ("复制图片", #selector(copyImage(_:)))] {
                let it = NSMenuItem(title: t, action: sel, keyEquivalent: "")
                it.representedObject = url
                it.target = self
                menu.addItem(it)
            }
            v.imageMenu = menu
            if TappableImageView.debugLog == nil {
                TappableImageView.debugLog = { [weak self] s in self?.engine.log(s) }
            }
            cell.addSubview(v)
            body = v
        } else {
            let l = NSTextField(labelWithString: "图片文件丢失")
            l.font = .systemFont(ofSize: 12)
            l.textColor = .secondaryLabelColor
            l.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(l)
            body = l
        }
        NSLayoutConstraint.activate([
            body.topAnchor.constraint(equalTo: cell.topAnchor, constant: 4),
            body.widthAnchor.constraint(equalToConstant: sz.width),
            body.heightAnchor.constraint(equalToConstant: sz.height),
            out ? body.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -16)
                : body.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 16),
            body.bottomAnchor.constraint(equalTo: tl.topAnchor, constant: -2),
            tl.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -2),
            out ? tl.trailingAnchor.constraint(equalTo: body.trailingAnchor)
                : tl.leadingAnchor.constraint(equalTo: body.leadingAnchor),
        ])
        return cell
    }

    // 表级双击兜底(chatTable.doubleAction 挂在 AppDelegate 装配处):双击落在图片行内空白处
    // (缩略图外)也打开全尺寸;缩略图上的双击走 TappableImageView 视图级路径,两路不会重复触发
    // (视图收到事件时表格不处理,复现实验 v5 已验证)
    @objc func chatRowDoubleClicked(_ s: Any?) {
        let row = chatTable.clickedRow
        guard row >= 0, row < chatItems.count else { return }
        if case .image(_, let url, _, _) = chatItems[row] { openImageURL(url) }
    }

    // 双击缩略图:app 内全尺寸查看窗口(可缩放,复用单窗口);另存为/复制见 makeImageCell 的右键菜单
    func openImageURL(_ url: URL) {
        guard let img = NSImage(contentsOf: url) else {
            engine.log("全尺寸查看:NSImage 加载失败 \(url.lastPathComponent)")
            return
        }
        engine.log("全尺寸查看:弹窗 \(url.lastPathComponent) \(Int(img.size.width))×\(Int(img.size.height))")
        showImageWindow(img: img, url: url)
    }

    // 图片查看窗:初始尺寸=原图钳制到屏幕 85%,窗口可调;滚轮缩放(光标锚点)+按住拖动平移,换图自动复位到铺满
    // isReleasedWhenClosed=false 以便复用(存储属性 imageViewerWin 在 AppDelegate 主类)

    func showImageWindow(img: NSImage, url: URL) {
        let sz = img.size
        let scr = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let k = min(scr.width * 0.85 / max(sz.width, 1), scr.height * 0.85 / max(sz.height, 1), 1)
        let w = max(floor(sz.width * k), 200), h = max(floor(sz.height * k), 150)
        let title = "\(url.lastPathComponent)  (\(Int(sz.width))×\(Int(sz.height)))"
        let win: NSWindow
        if let old = imageViewerWin {
            (old.contentView as? ZoomableImageView)?.setImage(img)
            old.title = title
            win = old
        } else {
            let iv = ZoomableImageView(frame: NSRect(x: 0, y: 0, width: w, height: h))
            iv.setImage(img)
            let nw = NSWindow(contentRect: NSRect(x: 0, y: 0, width: w, height: h),
                              styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: false)
            nw.contentView = iv
            nw.isReleasedWhenClosed = false
            imageViewerWin = nw
            win = nw
        }
        win.setContentSize(NSSize(width: w, height: h))
        win.center()
        win.makeKeyAndOrderFront(nil)
    }

    @objc func saveImageAs(_ s: Any?) {
        guard let it = s as? NSMenuItem, let u = it.representedObject as? URL else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = u.lastPathComponent
        panel.begin { resp in
            guard resp == .OK, let dest = panel.url else { return }
            if FileManager.default.fileExists(atPath: dest.path) {
                try? FileManager.default.removeItem(at: dest)
            }
            do {
                try FileManager.default.copyItem(at: u, to: dest)
                self.engine.log("图片已另存:\(dest.path)")
            } catch {
                self.engine.log("图片另存失败:\(error.localizedDescription)")
                let a = NSAlert()
                a.messageText = "另存失败"
                a.informativeText = error.localizedDescription
                a.runModal()
            }
        }
    }

    @objc func copyImage(_ s: Any?) {
        guard let it = s as? NSMenuItem, let u = it.representedObject as? URL, let img = NSImage(contentsOf: u) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([img])
    }

    // 文件卡片:发送=靠右浅蓝底 📤,接收=靠左灰底 📥(与文字气泡同侧,方向一眼可辨)
    // 副行按状态:pending=接收/拒绝/忽略三按钮;sending/sent/refused/receiving/declined/ignored=灰字;
    // received/failed=操作四链接(文件没了显示灰字「文件已删除/发送失败/接收失败」)
    private func makeFileCell(cell: NSView, name: String, size: UInt64, url: URL, state: FileState, out: Bool) -> NSView {
        func gray(_ s: String) -> NSTextField {
            let l = NSTextField(labelWithString: s)
            l.font = .systemFont(ofSize: 12)
            l.textColor = .secondaryLabelColor
            return l
        }
        func linkRow(_ acts: [(String, Int)], keyPath: String) -> NSStackView {
            var btns: [NSButton] = []
            for (t, tag) in acts {
                let b = NSButton(title: t, target: self, action: #selector(fileAction(_:)))
                b.isBordered = false
                b.contentTintColor = .linkColor
                b.font = .systemFont(ofSize: 12)
                b.tag = tag
                b.identifier = NSUserInterfaceItemIdentifier(keyPath)
                b.translatesAutoresizingMaskIntoConstraints = false
                btns.append(b)
            }
            let row = NSStackView(views: btns)
            row.orientation = .horizontal
            row.spacing = 12
            row.translatesAutoresizingMaskIntoConstraints = false
            return row
        }

        let card = NSView()
        card.wantsLayer = true
        card.layer?.cornerRadius = 10
        card.layer?.backgroundColor = out
            ? (isDark ? NSColor(red: 0.13, green: 0.23, blue: 0.38, alpha: 1)
                      : NSColor(red: 0.84, green: 0.91, blue: 1.0, alpha: 1)).cgColor
            : (isDark ? NSColor(red: 0.17, green: 0.17, blue: 0.19, alpha: 1)
                      : NSColor(red: 0.93, green: 0.93, blue: 0.95, alpha: 1)).cgColor
        card.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(card)

        let title = NSTextField(labelWithString: "\(out ? "📤 发送文件" : "📥 收到文件"): \(name)(\(fmtSize(size)))")
        title.font = .systemFont(ofSize: 13)
        title.textColor = out
            ? (isDark ? NSColor(red: 0.72, green: 0.84, blue: 1.0, alpha: 1)
                      : NSColor(red: 0.05, green: 0.35, blue: 0.75, alpha: 1))
            : .labelColor
        title.lineBreakMode = .byTruncatingMiddle
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(title)

        // 副行:按状态给按钮 / 灰字 / 操作链接
        let sub: NSView
        switch state {
        case .pending where !out:
            // 待确认:键 "\(ip)|文件名" 塞进按钮 identifier(点击时查 pendingOffers)
            let key = "\(selectedIP ?? "?")|\(name)"
            sub = linkRow([("接收", 10), ("拒绝", 11), ("忽略", 12)], keyPath: key)
        case .sending:
            sub = gray("等待对方接收…")
        case .sent:
            sub = gray("对方已接收")
        case .refused:
            sub = gray("对方已拒收")
        case .receiving:
            sub = gray("接收中…")
        case .declined:
            sub = gray("已拒绝(已通知对方)")
        case .ignored:
            sub = gray("已忽略")
        default:
            if FileManager.default.fileExists(atPath: url.path) {
                sub = linkRow([("打开文件", 0), ("打开所在文件夹", 1), ("删除", 2), ("永久删除", 3)], keyPath: url.path)
            } else {
                sub = gray(state == .failed ? (out ? "发送失败" : "接收失败") : "文件已删除")
            }
        }
        sub.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(sub)

        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            title.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            title.topAnchor.constraint(equalTo: card.topAnchor, constant: 7),
            sub.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            sub.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -14),
            sub.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 1),
            sub.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -5),
            card.topAnchor.constraint(equalTo: cell.topAnchor, constant: 3),
            card.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -3),
            card.widthAnchor.constraint(lessThanOrEqualTo: cell.widthAnchor, multiplier: 0.7),
            out ? card.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -16)
                : card.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 16),
        ])
        return cell
    }

    // 文件行操作:0=打开文件 1=打开所在文件夹 2=删除(移废纸篓) 3=永久删除(带确认) 10=接收 11=拒绝 12=忽略(10-12 的 identifier 存待确认键 "\(ip)|文件名")
    @objc func fileAction(_ s: Any?) {
        guard let b = s as? NSButton, let path = b.identifier?.rawValue else { return }
        switch b.tag {
        case 10, 11, 12:
            guard let sep = path.firstIndex(of: "|") else { return }
            let name = String(path[path.index(after: sep)...])
            let ok: Bool
            switch b.tag {
            case 10: ok = engine.acceptFile(key: path)
            case 11: ok = engine.declineFile(key: path)
            default: ok = engine.ignoreFile(key: path)
            }
            if !ok { showPendingHint(name: name) }
            return
        default:
            break
        }
        let url = URL(fileURLWithPath: path)
        switch b.tag {
        case 0:
            NSWorkspace.shared.open(url)
        case 1:
            NSWorkspace.shared.activateFileViewerSelecting([url])
        case 2:
            do {
                _ = try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                chatTable.reloadData()
            } catch { Log.error("移废纸篓失败 \(path):\(error)") }
        case 3:
            let a = NSAlert()
            a.messageText = "永久删除文件?"
            a.informativeText = "将直接从磁盘删除(不进废纸篓,无法恢复):\n\(path)"
            a.addButton(withTitle: "永久删除")
            a.addButton(withTitle: "取消")
            a.beginSheetModal(for: window) { [weak self] r in
                guard r == .alertFirstButtonReturn else { return }
                do {
                    try FileManager.default.removeItem(at: url)
                    self?.chatTable.reloadData()
                } catch { Log.error("永久删除失败 \(path):\(error)") }
            }
        default:
            break
        }
    }

    // 待确认按钮点击但通告已失效:按卡片实际状态提示,不冤枉已成功的点击(v1.0 08:04 实锤教训)
    private func showPendingHint(name: String) {
        guard let ip = selectedIP else { return }
        let a = NSAlert()
        switch engine.latestFileState(ip: ip, name: name) {
        case .receiving: a.messageText = "该文件正在接收中"
        case .received: a.messageText = "该文件已接收完成"
        case .declined:
            a.messageText = "该文件已拒绝过"
            a.informativeText = "如需接收请让对方重新发送。"
        case .ignored:
            a.messageText = "该文件已忽略过"
            a.informativeText = "如需接收请让对方重新发送。"
        default:
            a.messageText = "该文件请求已失效"
            a.informativeText = "请让对方重新发送。"
        }
        a.runModal()
    }

    // MARK: 发送确认框(所有文件发送入口统一先过这里,确认后才通告对方)
    func confirmAndSend(_ urls: [URL], to ip: String) {
        guard !urls.isEmpty else { return }
        var lines: [String] = []
        for u in urls {
            let sz = (try? FileManager.default.attributesOfItem(atPath: u.path))
                .flatMap { ($0[.size] as? NSNumber)?.uint64Value } ?? 0
            lines.append("• \(u.lastPathComponent)(\(fmtSize(sz)))")
        }
        var text = lines.joined(separator: "\n")
        if urls.count > 8 { text += "\n… 共 \(urls.count) 个文件" }
        let who = engine.fellows[ip].map { displayName(for: $0) } ?? ip
        let a = NSAlert()
        a.messageText = "发送 \(urls.count) 个文件给 \(who)?"
        a.informativeText = text
        a.addButton(withTitle: "发送")
        a.addButton(withTitle: "取消")
        a.beginSheetModal(for: window) { [weak self] r in
            guard r == .alertFirstButtonReturn, let self else { return }
            self.engine.sendFiles(urls, to: ip)
        }
    }

    func scrollToBottom() {
        DispatchQueue.main.async {
            let n = self.chatTable.numberOfRows
            if n > 0 { self.chatTable.scrollRowToVisible(n - 1) }
        }
    }

    // MARK: 表情面板
    // 飞秋(Windows)经典表情面板:96 个 GIF,16 列(与 Windows 原版同构);面板固定尺寸,内容超高三上滑滚动
    @objc func showEmojiPanel(_ s: Any?) {
        let grid = NSGridView()
        grid.rowSpacing = 4
        grid.columnSpacing = 4
        grid.xPlacement = .fill    // 列宽均分拉伸填满视口,格子间隔均匀无右侧空白
        grid.yPlacement = .center
        var row: [NSView] = []
        for i in 0..<FeiqEmoji.codes.count {
            let b = NSButton(title: "□", target: self, action: #selector(emojiPicked(_:)))
            b.isBordered = false
            b.imagePosition = .imageOnly
            if let img = FeiqEmoji.image(index: i) { b.image = img }
            b.identifier = NSUserInterfaceItemIdentifier(FeiqEmoji.codes[i])
            b.toolTip = "\(FeiqEmoji.names[i])  \(FeiqEmoji.codes[i])"
            b.translatesAutoresizingMaskIntoConstraints = false
            b.widthAnchor.constraint(equalToConstant: 26).isActive = true
            b.heightAnchor.constraint(equalToConstant: 24).isActive = true
            row.append(b)
            if row.count == 16 { grid.addRow(with: row); row = [] }
        }
        if !row.isEmpty { grid.addRow(with: row) }

        // flipped 容器:内容从顶部排,超出视口时纵向滚动
        let content = FlippedContainer()
        content.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(grid)
        grid.translatesAutoresizingMaskIntoConstraints = false   // 缺这行 grid 处于 autoresizing 模式,锚约束全被无视(frame 恒 0)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 6),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 6),
            grid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -6),
            grid.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -2),
        ])

        let scroll = NSScrollView()
        scroll.documentView = content
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false

        // 顶部分类栏:分类名 + 支持范围描述(后续新增分类只支持 Mac,在此扩展)
        let catBtn = NSButton(title: "经典", target: nil, action: nil)
        catBtn.isBordered = false
        catBtn.font = .systemFont(ofSize: 12, weight: .semibold)
        catBtn.contentTintColor = .labelColor
        catBtn.translatesAutoresizingMaskIntoConstraints = false
        let desc = NSTextField(labelWithString: "支持 Win/Mac 互通")
        desc.font = .systemFont(ofSize: 10)
        desc.textColor = .secondaryLabelColor
        desc.translatesAutoresizingMaskIntoConstraints = false
        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(catBtn)
        header.addSubview(desc)
        NSLayoutConstraint.activate([
            catBtn.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 8),
            catBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            desc.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -8),
            desc.centerYAnchor.constraint(equalTo: header.centerYAnchor),
        ])
        let sepLine = NSView()
        sepLine.wantsLayer = true
        sepLine.layer?.backgroundColor = NSColor.separatorColor.cgColor
        sepLine.translatesAutoresizingMaskIntoConstraints = false

        let box = NSView()
        box.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(header)
        box.addSubview(sepLine)
        box.addSubview(scroll)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: box.topAnchor),
            header.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 26),
            sepLine.topAnchor.constraint(equalTo: header.bottomAnchor),
            sepLine.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            sepLine.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            sepLine.heightAnchor.constraint(equalToConstant: 1),
            scroll.topAnchor.constraint(equalTo: sepLine.bottomAnchor),
            scroll.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -2),
            scroll.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 2),
            scroll.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -2),
            content.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),   // 宽跟随视口,仅纵向滚
            content.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor),
            // 实测校准:grid 内容 476×164(fitting),视口 = 164+6+2 = 172 → box = 26+1+2+172 = 201
            box.widthAnchor.constraint(equalToConstant: 492),
            box.heightAnchor.constraint(equalToConstant: 201),
        ])
        let vc = NSViewController()
        vc.view = box
        let p = NSPopover()
        p.contentViewController = vc
        p.behavior = .transient
        emojiPopover = p
        p.show(relativeTo: (s as? NSView)?.bounds ?? NSRect(x: 0, y: 0, width: 1, height: 1),
               of: s as? NSView ?? window.contentView!, preferredEdge: .maxY)
    }

    @objc func emojiPicked(_ s: Any?) {
        guard let b = s as? NSButton, let e = b.identifier?.rawValue else { return }
        input.insertText(e, replacementRange: NSRange(location: NSNotFound, length: 0))   // 当前插入点(非弃用 API)
        emojiPopover?.close()
        emojiPopover = nil
        window.makeFirstResponder(input)
    }

    // MARK: 消息右键
    func setupChatContextMenu() {
        let m = NSMenu()
        m.addItem(NSMenuItem(title: "复制消息", action: #selector(copyChatMsg(_:)), keyEquivalent: ""))
        m.addItem(NSMenuItem(title: "转发到…", action: #selector(forwardChatMsg(_:)), keyEquivalent: ""))
        chatTable.menu = m
    }

    @objc func copyChatMsg(_ s: Any?) {
        let row = chatTable.clickedRow
        guard row >= 0, row < chatItems.count else { return }
        var txt = ""
        if case .text(_, let body, _) = chatItems[row] { txt = body }
        else if case .file(_, let name, _, _, _, _, _) = chatItems[row] { txt = "文件:\(name)" }
        guard !txt.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(txt, forType: .string)
    }

    @objc func forwardChatMsg(_ s: Any?) {
        let row = chatTable.clickedRow
        guard row >= 0, row < chatItems.count, case .text(_, let body, _) = chatItems[row] else { return }
        let m = NSMenu()
        for f in fellowList where f.online && f.ip != selectedIP {
            let it = NSMenuItem(title: "转发给 \(displayName(for: f))", action: #selector(doForward(_:)), keyEquivalent: "")
            it.representedObject = [f.ip, body]
            m.addItem(it)
        }
        guard m.items.count > 0 else { return }
        m.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc func doForward(_ s: Any?) {
        guard let it = s as? NSMenuItem, let arr = it.representedObject as? [String], arr.count == 2 else { return }
        engine.sendText("[转发] " + arr[1], to: arr[0])
    }
}

/// 可点击图片视图:双击=app 内全尺寸查看,右键=另存为/复制(fileURL 由 makeImageCell 塞入)
/// 基类必须 NSView 而非 NSImageView:view-based NSTableView 的事件分发不给 NSImageView
/// (重写 mouseDown/双击手势/target-action 全部零到达,2026-12-23 独立复现实证),普通 NSView 可达。
/// 双击/右键都在视图级重写事件;行内空白双击由表级 doubleAction(chatRowDoubleClicked)兜底
private final class TappableImageView: NSView {
    var fileURL: URL?
    var onDoubleClick: (() -> Void)?
    var imageMenu: NSMenu?
    var image: NSImage?
    static var debugLog: ((String) -> Void)?   // 诊断通道:makeImageCell 注入 engine.log

    // 图片自绘:view 尺寸=imageThumbSize 算出的等比缩略尺寸,铺满 bounds 即等比、不裁切
    override func draw(_ dirtyRect: NSRect) {
        guard let img = image, img.size.width > 0, img.size.height > 0 else { return }
        let s = img.size
        let k = min(bounds.width / s.width, bounds.height / s.height, 1)
        img.draw(in: NSRect(x: (bounds.width - s.width * k) / 2,
                            y: (bounds.height - s.height * k) / 2,
                            width: s.width * k, height: s.height * k))
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 {
            Self.debugLog?("缩略图 mouseDown click=\(event.clickCount) cb=\(onDoubleClick != nil) url=\(fileURL?.lastPathComponent ?? "nil")")
            if let cb = onDoubleClick { cb() }
        } else {
            Self.debugLog?("缩略图 mouseDown 单击 click=\(event.clickCount)")
            super.mouseDown(with: event)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        if let m = imageMenu {
            Self.debugLog?("缩略图 rightMouseDown 弹菜单 items=\(m.items.count)")
            m.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        } else {
            Self.debugLog?("缩略图 rightMouseDown menu=nil 走super")
            super.rightMouseDown(with: event)
        }
    }
}

/// 全尺寸查看窗内容视图:滚轮缩放(光标为锚点,光标下的图像点不动)+按住拖动平移
/// zoom=1 即窗口内等比铺满;换图 setImage 自动复位
private final class ZoomableImageView: NSView {
    private var image: NSImage?
    private var zoom: CGFloat = 1
    private var panOffset = NSPoint.zero
    private var dragStart: (point: NSPoint, pan: NSPoint)?
    private let zoomRange: ClosedRange<CGFloat> = 0.25...8

    func setImage(_ img: NSImage) {
        image = img
        zoom = 1
        panOffset = .zero
        needsDisplay = true
    }

    // 等比铺满基准 × zoom 后的绘制尺寸
    private func drawSize(zoom z: CGFloat) -> NSSize {
        guard let s = image?.size, s.width > 0, s.height > 0 else { return .zero }
        let k = min(bounds.width / s.width, bounds.height / s.height) * z
        return NSSize(width: s.width * k, height: s.height * k)
    }

    private func contentRect(zoom z: CGFloat, pan: NSPoint) -> NSRect {
        let ds = drawSize(zoom: z)
        guard ds.width > 0 else { return .zero }
        return NSRect(x: bounds.midX + pan.x - ds.width / 2,
                      y: bounds.midY + pan.y - ds.height / 2,
                      width: ds.width, height: ds.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        guard let img = image else { return }
        NSGraphicsContext.current?.cgContext.saveGState()
        NSBezierPath(rect: bounds).addClip()
        img.draw(in: contentRect(zoom: zoom, pan: panOffset))
        NSGraphicsContext.current?.cgContext.restoreGState()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true   // 窗口拉伸按新 bounds 重算
    }

    // 滚轮缩放:上滚=放大(macOS 惯例);触控板按像素平滑细步,传统滚轮一格≈±25%离散步进;光标为锚点
    override func scrollWheel(with event: NSEvent) {
        guard event.momentumPhase.isEmpty else { return }   // 惯性阶段不跟:松手即停,不会自己继续缩
        let oldZoom = zoom
        if event.hasPreciseScrollingDeltas {
            let d = event.scrollingDeltaY          // 像素增量,触控板细步平滑
            guard d != 0 else { return }
            zoom = min(max(zoom * pow(1.0022, d), zoomRange.lowerBound), zoomRange.upperBound)
        } else {
            // 传统滚轮:deltaY 按行计(一格≈±1),离散步进体感可预测
            guard event.scrollingDeltaY != 0 else { return }
            let f: CGFloat = event.scrollingDeltaY > 0 ? 1.25 : 1 / 1.25
            zoom = min(max(zoom * f, zoomRange.lowerBound), zoomRange.upperBound)
        }
        guard abs(zoom - oldZoom) > 0.0001 else { return }
        let p = convert(event.locationInWindow, from: nil)
        let oldR = contentRect(zoom: oldZoom, pan: panOffset)
        let fx = oldR.width > 0 ? (p.x - oldR.minX) / oldR.width : 0.5
        let fy = oldR.height > 0 ? (p.y - oldR.minY) / oldR.height : 0.5
        let ds = drawSize(zoom: zoom)
        panOffset = NSPoint(x: p.x - fx * ds.width + ds.width / 2 - bounds.midX,
                            y: p.y - fy * ds.height + ds.height / 2 - bounds.midY)
        clampPan()
        needsDisplay = true
    }

    // 平移钳制:内容小于窗口时居中,大于窗口时边缘不越过窗口边
    private func clampPan() {
        let ds = drawSize(zoom: zoom)
        guard ds.width > 0 else { return }
        let mx = max(0, (ds.width - bounds.width) / 2)
        let my = max(0, (ds.height - bounds.height) / 2)
        panOffset.x = min(max(panOffset.x, -mx), mx)
        panOffset.y = min(max(panOffset.y, -my), my)
    }

    // 放大后按住拖动平移
    override func mouseDown(with event: NSEvent) {
        dragStart = (convert(event.locationInWindow, from: nil), panOffset)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let st = dragStart else { return }
        let p = convert(event.locationInWindow, from: nil)
        panOffset = NSPoint(x: st.pan.x + p.x - st.point.x, y: st.pan.y + p.y - st.point.y)
        clampPan()
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) { dragStart = nil }
}
