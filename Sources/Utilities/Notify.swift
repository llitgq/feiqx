//  Notify.swift — 系统通知(经 osascript,免签名权限问题)
import Foundation

func notifyUser(title: String, body: String, sound: Bool) {
    let script = "display notification \"\(body.replacingOccurrences(of: "\"", with: "'"))\" " +
        "with title \"\(title.replacingOccurrences(of: "\"", with: "'"))\"" +
        (sound ? " sound name \"Glass\"" : "")
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    p.arguments = ["-e", script]
    try? p.run()
}
