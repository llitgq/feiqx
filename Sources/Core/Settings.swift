//  Settings.swift — 读写 ~/.feiq_setting.ini(与老版飞秋兼容)+ 通知助手
import Foundation

final class Settings {
    static let shared = Settings()
    private let path: String
    private var lines: [String]

    var userName: String = "feiq"
    var hostName: String = "Mac"
    var customGroups: [String] = []
    /// 发送方式:true=Enter 发送(默认),false=Cmd+Enter 发送(Enter 换行);存 [app] send_by_enter,与老版飞秋同键名
    var sendByEnter: Bool = true
    /// 我的头像底色索引(0 起,对应 UI.swift 里 avatarPalette);存 [user] avatar_color
    var avatarColorIndex: Int = 0
    /// 文件接收目录;存 [app] save_dir,默认 ~/Downloads/feiq收文件
    var saveDir: URL = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Downloads/feiq收文件")

    private init() {
        path = NSHomeDirectory() + "/.feiq_setting.ini"
        if let s = try? String(contentsOfFile: path, encoding: .utf8) {
            lines = s.components(separatedBy: "\n")
        } else {
            lines = []
        }
        userName = value(section: "user", key: "name") ?? "feiq"
        hostName = value(section: "user", key: "host") ?? "Mac"
        sendByEnter = value(section: "app", key: "send_by_enter") != "0"
        avatarColorIndex = Int(value(section: "user", key: "avatar_color") ?? "") ?? 0
        if let sd = value(section: "app", key: "save_dir"), !sd.isEmpty {
            saveDir = URL(fileURLWithPath: sd)
        }

        var groups: [String] = []
        if let cg = value(section: "network", key: "custom_group") {
            for seg in cg.split(separator: "|") {
                var p = seg.trimmingCharacters(in: .whitespaces)
                if !p.hasSuffix(".") { p += "." }
                groups.append(p) // 形如 "192.168.31."
            }
        }
        customGroups = groups
    }

    private func value(section: String, key: String) -> String? {
        var cur = ""
        for l in lines {
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("[") && t.hasSuffix("]") { cur = String(t.dropFirst().dropLast()); continue }
            if cur == section, let eq = t.firstIndex(of: "=") {
                let k = t[..<eq].trimmingCharacters(in: .whitespaces)
                if k == key {
                    var v = t[t.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                    if let c = v.firstIndex(of: ";") { v = String(v[..<c]).trimmingCharacters(in: .whitespaces) }
                    return v.isEmpty ? nil : v
                }
            }
        }
        return nil
    }

    /// 修改键值并写回(保留原文件其他行)
    func setValue(section: String, key: String, val: String) {
        var cur = ""
        var replaced = false
        var out: [String] = []
        for l in lines {
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("[") && t.hasSuffix("]") {
                if cur == section && !replaced {
                    out.append("\(key)=\(val)")
                    replaced = true
                }
                cur = String(t.dropFirst().dropLast())
                out.append(l)
                continue
            }
            if cur == section, let eq = t.firstIndex(of: "=") {
                let k = t[..<eq].trimmingCharacters(in: .whitespaces)
                if k == key { continue } // 旧行丢弃(上面已替换或稍后补)
            }
            out.append(l)
        }
        if !replaced {
            if cur != section { out.append("[\(section)]") }
            out.append("\(key)=\(val)")
        }
        lines = out
        try? out.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }

    func update(name: String? = nil, host: String? = nil, customGroup: String? = nil) {
        if let name { userName = name; setValue(section: "user", key: "name", val: name) }
        if let host { hostName = host; setValue(section: "user", key: "host", val: host) }
        if let customGroup {
            customGroups = customGroup.split(separator: "|").map { p in
                var s = p.trimmingCharacters(in: .whitespaces)
                if !s.hasSuffix(".") { s += "." }
                return s
            }
            setValue(section: "network", key: "custom_group", val: customGroup)
        }
    }

    func setSendByEnter(_ v: Bool) {
        sendByEnter = v
        setValue(section: "app", key: "send_by_enter", val: v ? "1" : "0")
    }

    func setAvatarColor(_ idx: Int) {
        avatarColorIndex = max(0, idx)
        setValue(section: "user", key: "avatar_color", val: String(avatarColorIndex))
    }

    func setSaveDir(_ url: URL) {
        saveDir = url
        setValue(section: "app", key: "save_dir", val: url.path)
    }
}

