//  Logger.swift — 统一日志:全项目唯一日志出口
//  写 ~/Library/Logs/FeiQXV2.log(追加)+ stdout;debug 级带开关(默认关)
//  (替代备份版两套互不相通的日志:Engine 直写文件 + UI 的 /tmp/feiqx_ui.log)
import Foundation

enum Log {
    static var debugEnabled = false   // frame-dump 等调试细节的开关

    private static let df: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private static let logURL = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/Logs/FeiQXV2.log")

    /// 常规信息:引擎启动/收发事件/文件传输等,始终记录
    static func info(_ s: String) {
        write("INFO " + s)
    }

    /// 调试细节:frame dump、协议探针等,debugEnabled 才记录
    static func debug(_ s: String) {
        guard debugEnabled else { return }
        write("DEBUG " + s)
    }

    /// 错误
    static func error(_ s: String) {
        write("ERROR " + s)
    }

    private static func write(_ line: String) {
        let text = df.string(from: Date()) + " " + line + "\n"
        print("FeiQXV2 \(text)", terminator: "")
        fflush(stdout)
        if let h = try? FileHandle(forWritingTo: logURL) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            _ = try? h.write(contentsOf: Data(text.utf8))
        } else {
            try? Data(text.utf8).write(to: logURL)
        }
    }
}
