//  Persistence.swift — 本机私有数据:好友备注 / 置顶好友 / 聊天记录落盘
//  Engine 层三文件之三;存储属性(aliases/pins)在 FeiQEngine.swift 主体
import Foundation

extension FeiQEngine {
    // MARK: 本地备注(ip → 备注名,只存本机)
    private var aliasFile: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/FeiQX/alias.json")
    }
    func loadAliases() {
        if let d = try? Data(contentsOf: aliasFile),
           let m = try? JSONDecoder().decode([String: String].self, from: d) {
            aliases = m
            if !m.isEmpty { log("已加载 \(m.count) 条好友备注") }
        }
    }
    func alias(for ip: String) -> String? { aliases[ip] }
    func setAlias(ip: String, _ a: String) {
        let t = a.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { aliases.removeValue(forKey: ip) } else { aliases[ip] = t }
        if let d = try? JSONEncoder().encode(aliases) {
            try? d.write(to: aliasFile, options: .atomic)
        }
        notifyFellows()
    }

    // MARK: 置顶好友(有序 ip 列表,只存本机)
    private var pinFile: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/FeiQX/pins.json")
    }
    func loadPins() {
        if let d = try? Data(contentsOf: pinFile),
           let arr = try? JSONDecoder().decode([String].self, from: d) {
            pins = arr
            if !arr.isEmpty { log("已恢复 \(arr.count) 个置顶好友") }
        }
    }
    func isPinned(ip: String) -> Bool { pins.contains(ip) }
    func togglePin(ip: String) {
        if let i = pins.firstIndex(of: ip) { pins.remove(at: i) } else { pins.append(ip) }
        if let d = try? JSONEncoder().encode(pins) {
            try? d.write(to: pinFile, options: .atomic)
        }
        notifyFellows()
    }
    var pinList: [String] { pins }

    // MARK: 聊天记录持久化(~/Library/Application Support/FeiQX/chats/<稳定键>.json)
    // 稳定键 = "名字_机器名"(12-23 实锤:按 IP 存键,同事 DHCP 换 IP 后历史全对不上号;
    // name@host 协议每条消息都带且不随 IP 变,故用之作键)
    private var chatDir: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/FeiQX/chats", isDirectory: true)
    }

    func loadChats() {
        migrateLegacyChats()   // 旧 <ip>.json 先按日志映射改名成稳定键文件
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: chatDir, includingPropertiesForKeys: nil) else { return }
        let dec = JSONDecoder()
        for f in files where f.pathExtension == "json" {
            let key = f.deletingPathExtension().lastPathComponent
            if let d = try? Data(contentsOf: f),
               let items = try? dec.decode([ChatItem].self, from: d), !items.isEmpty {
                // 历史里若存有富文本标记,一并清洗
                let cleaned = items.map { item -> ChatItem in
                    if case let .text(out, body, time) = item {
                        return ChatItem.text(out: out, body: plainText(body), time: time)
                    }
                    return item
                }
                chatArchive[key] = cleaned
            }
        }
        if !chatArchive.isEmpty { log("已恢复 \(chatArchive.count) 个会话的聊天记录(按机器名键)") }
    }

    /// 旧 <ip>.json 迁移:对照日志「发现好友 ip 名字@机器名」建立 ip→稳定键,改名归档。
    /// 只改名不删数据;日志里找不到映射的保留原文件(下次启动再试)
    private func migrateLegacyChats() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: chatDir, includingPropertiesForKeys: nil) else { return }
        let ipFiles = files.filter {
            $0.pathExtension == "json" &&
            $0.deletingPathExtension().lastPathComponent.range(of: #"^\d{1,3}(\.\d{1,3}){3}$"#, options: .regularExpression) != nil
        }
        guard !ipFiles.isEmpty else { return }
        var map: [String: String] = [:]   // ip → 稳定键(日志取最后一次出现)
        let logFile = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Logs/FeiQXV2.log")
        if let s = try? String(contentsOf: logFile, encoding: .utf8),
           let re = try? NSRegularExpression(pattern: #"INFO 发现好友 (\d{1,3}(?:\.\d{1,3}){3}) (.+)@(.+)"#) {
            for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)) where m.numberOfRanges >= 4 {
                guard let ipR = Range(m.range(at: 1), in: s),
                      let nR = Range(m.range(at: 2), in: s),
                      let hR = Range(m.range(at: 3), in: s) else { continue }
                map[String(s[ipR])] = FeiQEngine.stableKey(name: String(s[nR]), host: String(s[hR]))
            }
        }
        for f in ipFiles {
            let ip = f.deletingPathExtension().lastPathComponent
            guard let sk = map[ip] else {
                log("迁移跳过 \(ip).json:日志里找不到该 IP 对应的机器名")
                continue
            }
            let dst = chatDir.appendingPathComponent("\(sk).json")
            if fm.fileExists(atPath: dst.path) {
                log("迁移跳过 \(ip).json:\(sk).json 已存在,原文件保留")
                continue
            }
            do {
                try fm.moveItem(at: f, to: dst)
                log("迁移 \(ip).json → \(sk).json")
            } catch {
                log("迁移失败 \(ip).json:\(error.localizedDescription)")
            }
        }
    }

    func saveChats(key: String, items: [ChatItem]) {
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            try? fm.createDirectory(at: self.chatDir, withIntermediateDirectories: true)
            let url = self.chatDir.appendingPathComponent("\(key).json")
            if items.isEmpty { try? fm.removeItem(at: url); return }
            let enc = JSONEncoder()
            enc.outputFormatting = [.sortedKeys]
            if let d = try? enc.encode(items) { try? d.write(to: url, options: .atomic) }
        }
    }
}
