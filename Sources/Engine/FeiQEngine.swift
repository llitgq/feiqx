//  FeiQEngine.swift — 飞秋引擎主体:好友发现 / 消息收发 / 网段管理
//  Engine 层三文件之一:文件收发在 FileTransfer.swift,本地存储在 Persistence.swift
import Foundation

struct Fellow: Identifiable {
    var id: String { ip }
    let ip: String
    var name: String
    var host: String
    var mac: String
    var online: Bool = true
    var lastSeen: Date = Date()
}

enum ChatItem: Codable {
    case text(out: Bool, body: String, time: Date)
    case file(out: Bool, name: String, size: UInt64, time: Date,
              state: FileState, localURL: URL?, progress: Double)
    case image(out: Bool, url: URL, size: UInt64, time: Date)   // IMGCHUNK 收齐的图片(裸 JPEG/PNG/GIF 直接落盘,单击预览)
    case knock(time: Date)
}

enum FileState: Codable {
    case sending               // 我发:等待对方接收(通告已发,对端来拉才算成功)
    case sent                  // 我发:对方已接收(收到 0x77 确认)
    case refused               // 我发:对方已拒收(收到 0x66)
    case pending               // 我收:待确认(用户点接收才下载)
    case receiving, received   // 我收:接收中 / 已完成
    case declined              // 我收:已拒绝(已回 0x66 通知对方)
    case ignored               // 我收:已忽略(不回包,对端等自己超时)
    case failed
}

/// 去掉飞秋富文本标记:正文"\r{/font;...;}"、"\n{...}"或内联"{/font;...;}"都只留正文
func plainText(_ s: String) -> String {
    var t = s
    if let r = t.range(of: "\r{") { t = String(t[..<r.lowerBound]) }
    if let r = t.range(of: "\n{") { t = String(t[..<r.lowerBound]) }
    if let re = try? NSRegularExpression(pattern: "\\{/?font;[^}]*;\\}") {
        t = re.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: "")
    }
    // 飞秋内嵌图片标记 /~#>4503a021<B~ → [图片]
    if let re = try? NSRegularExpression(pattern: "/~#>[0-9a-fA-F]+<B~") {
        t = re.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: "[图片]")
    }
    return t.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// 前 limit 字节转 hex 串(协议 dump 留证用,统一出口)
func hexOf(_ data: Data, _ limit: Int) -> String {
    data.prefix(limit).map { String(format: "%02x", $0) }.joined()
}

protocol EngineDelegate: AnyObject {
    func engineDidUpdate(fellows: [Fellow])
    func engineDidAdd(item: ChatItem, to ip: String)
    func engineDidReceiveKnock(from: Fellow)
    func engineDidUpdateAll(ip: String, items: [ChatItem])   // 整体刷新某会话(文件状态变更)
}

extension EngineDelegate {
    func engineDidUpdateAll(ip: String, items: [ChatItem]) {}
}

final class FeiQEngine {
    weak var delegate: EngineDelegate?

    // —— 跨文件 extension 共享的存储(FileTransfer / Persistence 使用,故为 internal)——
    let udp = UDPChannel()
    let tcp = TCPServer()
    let codec: PacketCodec
    var servedFiles: [String: URL] = [:]   // 我发出去待对端来拉的文件,键 "packetNo|fid"(官方飞秋 fileID 可为 0,同包多文件靠包号区分)
    let fileLock = NSLock()
    var fileIdSeq: UInt32 = 0x100
    var lanInterface: String?              // UDP/TCP 强绑的物理网卡(绕 VPN 路由)
    var imgBuf: [String: (total: Int, got: Int, data: Data, ip: String, chunks: Int, seqs: Set<Int>)] = [:]
    // ↑ chunks/seqs:头部声明的总块数 + 已收块序号集合——判齐只认块数(12-23 实锤:声明的总大小可能比分片和多 3B,按字节判齐不可靠)
    var doneImageIDs: Set<String> = []     // 已收齐落盘的图片 ID:官方飞秋无确认回包会整轮重传(15s 一轮),按 ID 去重防重复卡片
    var chatArchive: [String: [ChatItem]] = [:]   // 稳定键「名字_机器名」→历史记录(机器名不随 DHCP 换 IP 变,12-23 实锤)
    var imgChunkLogged = 0
    var aliases: [String: String] = [:]    // ip → 备注名(只存本机)
    var pins: [String] = []                // 置顶好友(有序 ip,只存本机)
    // 待确认文件通告(键 "\(ip)|文件名";同名重发时旧通告自然作废)。内存态,重启即失效(UI 有过期提示)
    var pendingOffers: [String: (ip: String, packetNo: String, entry: FileEntry, dest: URL)] = [:]

    // —— 主文件私有 ——
    private(set) var fellows: [String: Fellow] = [:]   // key: ip(UI 读,引擎写后回调主线程)
    var chats: [String: [ChatItem]] = [:]              // UI 读;写入在主文件与 Persistence(loadChats)
    private var unread: [String: Int] = [:]
    private var subnetPrefixes: [String] = []
    private var sweepTimer: Timer?
    private var started = false

    init(codec: PacketCodec) { self.codec = codec }

    // MARK: 启动/停止
    func start() throws {
        try udp.bind(port: FEIQ_PORT) { [weak self] data, ip, _ in
            self?.onUDPPacket(data: data, ip: ip)
        }
        try tcp.bind(port: FEIQ_PORT)
        tcp.acceptLoop { [weak self] cfd, ip in
            self?.onTCPClient(cfd: cfd, ip: ip)
        }
        started = true

        loadChats()   // 恢复历史聊天记录(后台线程,start 本就在后台跑)
        loadAliases() // 恢复好友备注
        loadPins()    // 恢复置顶好友

        // 子网前缀,来自 ini 的 custom_group(形如 "192.168.31." 或 "a.|b.")
        subnetPrefixes = Settings.shared.customGroups
        bindLANInterface()
        sendEntry(sweep: true)
        log("引擎启动 ok,广播网段:\(subnetPrefixes.isEmpty ? "未配置" : subnetPrefixes.joined(separator: " "))")
        DispatchQueue.main.async { self.armSweep() }
        // 启动补扫:首轮一个都没发现时,3 秒、8 秒后再扫(ARP 表项过期、权限刚放行等都会让首轮落空)
        for delay in [3.0, 8.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.started, self.fellows.isEmpty else { return }
                self.sendEntry(sweep: true)
                self.log("启动补扫(首轮未发现同事)")
            }
        }
    }

    func stop() {
        started = false
        sweepTimer?.invalidate()
        let exit = codec.pack(cmd: CMD_BR_EXIT, extra: gbkData(codec.myName))
        udp.send(to: "255.255.255.255", port: FEIQ_PORT, data: exit)
        for p in subnetPrefixes { udp.send(to: p + "255", port: FEIQ_PORT, data: exit) }
        udp.closeChan(); tcp.closeChan()
        log("引擎已停止")
    }

    private func armSweep() {
        sweepTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.sendEntry(sweep: true)
        }
    }

    /// 上线包:全局广播尽力发 + 自定义网段定向广播 + 全网段逐 IP 单播
    private func sendEntry(sweep: Bool) {
        let entry = codec.pack(cmd: CMD_BR_ENTRY | OPT_UTF8FLAGS, extra: gbkData(codec.myName))
        let mine = Set(FeiQEngine.availableSubnets().map { $0.ip })   // 单播跳过本机自己的地址
        var fail = 0, offline = 0
        func put(_ ip: String) {
            if udp.send(to: ip, port: FEIQ_PORT, data: entry) { return }
            // 64=EHOSTDOWN / 65=EHOSTUNREACH:该地址 ARP 无应答 = 主机不在线,属正常,不算故障
            if udp.lastSendErrno == 64 || udp.lastSendErrno == 65 { offline += 1 } else { fail += 1 }
        }
        put("255.255.255.255")
        for p in subnetPrefixes {
            put(p + "255")
            if sweep {
                for last in 2...254 where !mine.contains(p + String(last)) {
                    put(p + String(last))
                }
            }
        }
        let bad = fail > 0 ? "(发送失败\(fail)个,errno=\(udp.lastSendErrno))" : ""
        if sweep {
            log("已发上线广播+全网段单播" + (offline > 0 ? "(\(offline)个地址不在线)" : ""))
        } else {
            log("已发上线广播" + bad)
        }
    }

    // MARK: UDP 收包分发
    /// 原始包 dump(hex + 可读 ASCII),收发对照定位格式差异
    private func dumpPacket(_ tag: String, _ ip: String, _ data: Data) {
        var txt = ""
        for b in data.prefix(220) { txt += (b >= 0x20 && b < 0x7f) ? String(UnicodeScalar(b)) : "." }
        log("PKTDUMP[\(tag)] ←\(ip) \(data.count)B")
        log("  txt=\(txt)")
        log("  hex=\(hexOf(data, 220))")
    }

    private func onUDPPacket(data: Data, ip: String) {
        guard let p = PacketCodec.parse(data, ip: ip) else {
            log("收到 \(ip) 的 \(data.count) 字节非协议包,忽略")
            return
        }
        // MAC 从包头 version 字段取(第一个 ':' 之前)
        let mac = PacketCodec.macFrom(versionData: Data(data.prefix { $0 != SEP_COLON }))
        if mac == codec.macHex && p.name == codec.myName { return } // 屏蔽自己的包
        if ip == localIP() { return }

        switch p.cmdLow {
        case CMD_BR_ENTRY:
            if fellows[ip] == nil { log("\(p.name)(\(ip)) 上线通告") }
            addFellow(ip: ip, name: p.name, host: p.host, mac: mac, nick: decodeNick(p))
            let ans = codec.pack(cmd: CMD_ANSENTRY | OPT_UTF8FLAGS, extra: gbkData(codec.myName))
            udp.send(to: ip, port: FEIQ_PORT, data: ans)
        case CMD_ANSENTRY, CMD_ABSENCE:
            addFellow(ip: ip, name: p.name, host: p.host, mac: mac, nick: decodeNick(p))
        case CMD_BR_EXIT:
            markOffline(ip: ip)
        case CMD_SENDMSG:
            dumpPacket("收消息", ip, data)
            handleSendMsg(p, mac: mac)
        case CMD_KNOCK:
            if let f = addFellow(ip: ip, name: p.name, host: p.host, mac: mac, updateName: false) {
                let item = ChatItem.knock(time: Date())
                append(item: item, ip: ip, countAsUnread: false)
                DispatchQueue.main.async { self.delegate?.engineDidReceiveKnock(from: f) }
            }
        case CMD_RECVMSG:
            log("送达回执 ← \(p.name)(\(ip)) packetNo=\(p.text.prefix(24))")
        case CMD_FILEDATA:
            handleImgChunk(p)
        case CMD_GETPUBKEY:
            // 公钥握手请求:我们上线包不声明加密位,官方飞秋不应发此包;万一收到,忽略(它重试几次会放弃并降级明文)
            log("公钥握手请求 ← \(p.name)(\(ip)) 算法位图=\(p.text) packetNo=\(p.packetNo)(忽略,不声明加密)")
        case CMD_INPUTING:
            // 正在输入:不显示不需回执;但探针记录(表情期间的 extra 内容是协议线索)
            if !p.text.isEmpty {
                log("输入中 ← \(p.name)(\(ip)) extra=\(p.text) hex=\(hexOf(data, 160))")
            }
        case CMD_RELEASEFILES:
            handleReleaseFiles(p)
        case CMD_RECVFILENOTIFY:
            markSentAcked(ip: ip)

        default:
            // 尚未支持的指令:整包 hex dump 留证(格式逆向用),按需补
            log("未支持指令 cmd=0x\(String(p.cmd, radix: 16)) ← \(p.name)(\(ip)) extra=\(p.text.prefix(40)) len=\(data.count)B hex=\(hexOf(data, 300))")
        }
    }

    // MARK: 消息
    private func handleSendMsg(_ p: FeiQPacket, mac: String) {
        let ip = p.fromIP
        addFellow(ip: ip, name: p.name, host: p.host, mac: mac, updateName: false)

        // 已读回执(SENDMSG|SENDCHECKOPT → RECVMSG)
        if p.hasOpt(OPT_SENDCHECK) {
            let ans = codec.pack(cmd: CMD_RECVMSG, extra: Data(p.packetNo.utf8))
            udp.send(to: ip, port: FEIQ_PORT, data: ans)
        }

        let item0 = ChatItem.text(out: false, body: plainText(p.text), time: Date())
        append(item: item0, ip: ip, countAsUnread: true)

        // 文件附件:挂待确认,用户点接收才下载
        // 官方飞秋部分入口发 SENDMSG 不带 FILEATTACH 标志但 extra 照带文件条目(11:58:11 实锤 cmd=288 带下载.jpg),
        // 判据放宽:标志位或解析出条目,任一成立即走待确认(纯文本消息解析不出条目,不会误触发)
        let entries = p.fileEntries
        if p.hasOpt(OPT_FILEATTACH) || !entries.isEmpty {
            let tag = p.hasOpt(OPT_FILEATTACH) ? "" : "(无 FILEATTACH 标志,按条目识别)"
            log("← \(ip) 文件通告 \(entries.count) 个条目\(tag)")
            for entry in entries {
                log("  条目 id=\(entry.id) name=\(entry.name) size=\(entry.size)B")
                offerFile(from: ip, packetNo: p.packetNo, entry: entry)
            }
            if entries.isEmpty {
                log("← \(ip) FILEATTACH 但条目解析为空 extra前120=\(gbkString(p.extra.prefix(120)))")
            }
        }
    }

    func sendText(_ text: String, to ip: String) {
        let no = codec.nextPacketNo()
        // emoji 等 GBK 编不了的字符:整体改用 UTF-8 + OPT_UTF8 标志(对端按 UTF-8 解码,否则显示 ??)
        let g = gbkData(text)
        let utf8Needed = gbkString(g) != text
        let pkt = utf8Needed
            ? codec.pack(cmd: CMD_SENDMSG | OPT_SENDCHECK | OPT_UTF8, extra: Data(text.utf8), packetNo: no)
            : codec.pack(cmd: CMD_SENDMSG | OPT_SENDCHECK, extra: g, packetNo: no)
        dumpPacket("发消息", ip, pkt)
        udp.send(to: ip, port: FEIQ_PORT, data: pkt)
        append(item: .text(out: true, body: text, time: Date()), ip: ip, countAsUnread: false)
        log("→ \(ip) 文本「\(text.prefix(30))」")
    }

    func sendKnock(to ip: String) {
        let pkt = codec.pack(cmd: CMD_KNOCK)
        udp.send(to: ip, port: FEIQ_PORT, data: pkt)
        append(item: .knock(time: Date()), ip: ip, countAsUnread: false)
    }

    /// 手动重新扫描
    func rescan() {
        sendEntry(sweep: true)
        log("手动重新扫描")
    }

    /// 切换工作网段(多网段机器用)
    func setSubnets(_ prefixes: [String]) {
        subnetPrefixes = prefixes
        bindLANInterface()
        sendEntry(sweep: true)
        log("网段已切换为:\(prefixes.isEmpty ? "无" : prefixes.joined(separator: " "))")
    }

    /// 把 UDP(及后续 TCP)强绑到工作网段对应的物理接口,绕开 VPN 接管的路由表
    private func bindLANInterface() {
        guard let pfx = subnetPrefixes.first,
              let lan = FeiQEngine.availableSubnets().first(where: { $0.prefix == pfx }) else { return }
        if udp.bindToInterface(lan.iface) {
            lanInterface = lan.iface
            log("已强绑接口 \(lan.iface)(\(lan.ip))绕过 VPN 路由")
        }
    }

    // MARK: 本机网段检测(多网段选择用)
    struct SubnetInfo {
        let iface: String
        let ip: String
        let prefix: String   // "192.168.31."
    }

    static func availableSubnets() -> [SubnetInfo] {
        var out: [SubnetInfo] = []
        var seen = Set<String>()
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0 else { return out }
        defer { freeifaddrs(ifaddr) }
        var p: UnsafeMutablePointer<ifaddrs>? = ifaddr
        while let cur = p {
            p = cur.pointee.ifa_next
            guard let sa = cur.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET),
                  let nm = cur.pointee.ifa_netmask,
                  let name = String(validatingUTF8: cur.pointee.ifa_name),
                  !name.hasPrefix("lo"), !name.hasPrefix("utun"), !name.hasPrefix("awdl"),
                  !name.hasPrefix("llw"), !name.hasPrefix("bridge"), !name.hasPrefix("ap")
            else { continue }
            var inAddr = sockaddr_in()
            memcpy(&inAddr, sa, MemoryLayout<sockaddr_in>.size)
            var nmAddr = sockaddr_in()
            memcpy(&nmAddr, nm, MemoryLayout<sockaddr_in>.size)
            let ipHost = UInt32(bigEndian: inAddr.sin_addr.s_addr)
            let maskHost = UInt32(bigEndian: nmAddr.sin_addr.s_addr)
            let net = ipHost & maskHost
            let prefix = "\((net >> 24) & 0xff).\((net >> 16) & 0xff).\((net >> 8) & 0xff)."
            if seen.insert("\(name)|\(prefix)").inserted {
                out.append(SubnetInfo(iface: name, ip: ipFrom(inAddr), prefix: prefix))
            }
        }
        return out
    }

    // MARK: 好友增改
    /// 上线包 extra 里的昵称(如 28011 的「胡文君」藏在 extra,name 字段只是账号)
    private func decodeNick(_ p: FeiQPacket) -> String {
        let s: String
        if p.cmd & OPT_UTF8 != 0, let u = String(data: p.extra, encoding: .utf8) {
            s = u
        } else {
            s = gbkString(p.extra)
        }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count <= 24 ? t : String(t.prefix(24))
    }

    @discardableResult
    private func addFellow(ip: String, name: String, host: String, mac: String, nick: String = "", updateName: Bool = true) -> Fellow? {
        var changed = false
        let f: Fellow
        // 显示名:昵称(extra)优先于账号(name);两者都空保持旧名
        // updateName=false(消息类包):包里 name 是账号(如 28011),不得覆盖上线时登记的昵称
        let best = nick.isEmpty ? name : nick
        if var old = fellows[ip] {
            if updateName || !nick.isEmpty, old.name != best, !best.isEmpty {
                old.name = best
                changed = true
            }
            if old.host != host { old.host = host; changed = true }
            if !old.online { old.online = true; changed = true }
            old.lastSeen = Date()
            f = old
            fellows[ip] = old
        } else {
            let nf = Fellow(ip: ip, name: best.isEmpty ? ip : best, host: host, mac: mac)
            fellows[ip] = nf
            f = nf
            changed = true
            log("发现好友 \(ip) \(best)@\(host)")
        }
        // 换 IP 自动接回:同一台机器(名字_机器名)的历史挂到当前 ip,DHCP 换 IP 不再"丢"聊天记录
        let sk = Self.stableKey(name: f.name, host: f.host)
        if chats[ip] == nil, let hist = chatArchive[sk], !hist.isEmpty {
            let clean = dropImagePlaceholders(hist)   // 历史占位清理:已有图片对应的「[图片]」chip 不再显示
            chats[ip] = clean
            let items = clean
            DispatchQueue.main.async { self.delegate?.engineDidUpdateAll(ip: ip, items: items) }
            log("\(f.name) 按 \(sk) 接回 \(clean.count) 条历史记录(当前 ip \(ip))")
        }
        if changed { notifyFellows() }
        return f
    }

    private func markOffline(ip: String) {
        if var f = fellows[ip], f.online {
            f.online = false
            fellows[ip] = f
            notifyFellows()
        }
    }

    func notifyFellows() {
        let list = Array(fellows.values)
        DispatchQueue.main.async { self.delegate?.engineDidUpdate(fellows: list) }
    }

    // MARK: 会话条目
    /// 聊天记录落盘稳定键:名字_机器名(不随 DHCP 换 IP 变;加载与保存、好友合并共用同一规则)
    static func stableKey(name: String, host: String) -> String {
        "\(name.isEmpty ? "?" : name)_\(host.isEmpty ? "?" : host)"
    }

    func append(item: ChatItem, ip: String, countAsUnread: Bool) {
        chats[ip, default: []].append(item)
        // 图片到达后清掉它之前 60s 内的「[图片]」文字占位(对方发图前先发一条带图片标记的文字),
        // 否则聊天区里 chip 与缩略图并存,用户会误把 chip 当图片消息来双击/右键
        if case .image(out: false, _, _, _) = item, var list = chats[ip] {
            list = dropImagePlaceholders(list)
            chats[ip] = list
        }
        if countAsUnread { unread[ip, default: 0] += 1 }
        // 落盘用稳定键;好友信息尚未登记时兜底 ip(下次上线合并仍能靠迁移正则找回)
        let sk = fellows[ip].map { Self.stableKey(name: $0.name, host: $0.host) } ?? ip
        saveChats(key: sk, items: chats[ip] ?? [])   // 落盘(消息已入快照)
        let it = item
        DispatchQueue.main.async {
            self.delegate?.engineDidAdd(item: it, to: ip)
        }
    }

    /// 去除已完成的「[图片]」占位:凡 60s 内有图片到达的占位删除;没有图片对应的(图片丢了)保留痕迹
    func dropImagePlaceholders(_ list: [ChatItem]) -> [ChatItem] {
        var stale = Set<Int>()
        for (i, it) in list.enumerated() {
            if case .image(out: false, _, _, let imgTime) = it {
                for j in (0..<i).reversed() {
                    if case .text(out: false, body: "[图片]", time: let t) = list[j] {
                        let dt = imgTime.timeIntervalSince(t)
                        if dt >= 0, dt < 60 { stale.insert(j) }
                    }
                }
            }
        }
        guard !stale.isEmpty else { return list }
        var out: [ChatItem] = []
        for (i, it) in list.enumerated() where !stale.contains(i) { out.append(it) }
        return out
    }

    func markRead(ip: String) {
        unread[ip] = 0
    }

    func unreadCount(for ip: String) -> Int { unread[ip] ?? 0 }
    func totalUnread() -> Int { unread.values.reduce(0, +) }

    /// 更新某会话最新同名文件卡片的状态;localURL 传 nil=保留原路径(拒绝/忽略只改状态不丢路径)
    func updateFile(ip: String, name: String, state: FileState, localURL: URL? = nil) {
        guard var list = chats[ip] else { return }
        for i in (0..<list.count).reversed() {
            if case let .file(out: out, name: n, size: size, time: time, state: _, localURL: oldURL, progress: _) = list[i], n == name {
                list[i] = .file(out: out, name: n, size: size, time: time,
                                state: state, localURL: localURL ?? oldURL, progress: 1)
                break
            }
        }
        chats[ip] = list
        let items = list
        DispatchQueue.main.async { self.delegate?.engineDidUpdateAll(ip: ip, items: items) }
    }

    func items(for ip: String) -> [ChatItem] { chats[ip] ?? [] }

    // MARK: 杂项
    func localIP() -> String {
        var out = "127.0.0.1"
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0 else { return out }
        defer { freeifaddrs(ifaddr) }
        var p = ifaddr
        while let cur = p {
            if let sa = cur.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET),
               let name = String(validatingUTF8: cur.pointee.ifa_name), name.hasPrefix("en") {
                var addr = sockaddr_in()
                memcpy(&addr, sa, MemoryLayout<sockaddr_in>.size)
                let ip = ipFrom(addr)
                if ip.hasPrefix("192.168.") || ip.hasPrefix("10.") { return ip }
                if ip != "127.0.0.1" { out = ip }
            }
            p = cur.pointee.ifa_next
        }
        return out
    }

    /// 引擎日志统一走 Log(调用点保持简短)
    func log(_ line: String) {
        Log.info(line)
    }
}

func pn64(_ s: String) -> UInt64 { UInt64(s) ?? 0 }
