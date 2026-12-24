//  Protocol.swift — 飞秋/飞鸽(lbt6)协议层
//  包格式: "1_lbt6_0#128#<MAC>#0#0#0#4001#9:<packetNo>:<name>:<host>:<cmd>:<extra>\0"
import Foundation

// MARK: - 协议常量(核准自 feiqlib/ipmsg.h)
let FEIQ_PORT: UInt16 = 2425

let CMD_BR_ENTRY: UInt32   = 0x00000001
let CMD_BR_EXIT: UInt32    = 0x00000002
let CMD_ANSENTRY: UInt32   = 0x00000003
let CMD_ABSENCE: UInt32    = 0x00000004
let CMD_SENDMSG: UInt32    = 0x00000020
let CMD_RECVMSG: UInt32    = 0x00000021
let CMD_GETFILEDATA: UInt32 = 0x00000060
let CMD_FILEDATA: UInt32   = 0x000000c0   // 图片等文件的 UDP 分块数据推送(cmd 带 OPT_FILEATTACH)
let CMD_KNOCK: UInt32      = 0x000000d1
let CMD_INPUTING: UInt32   = 0x00000079   // 对方正在输入(不需回执)
let CMD_GETPUBKEY: UInt32  = 0x00000072   // 对方请求公钥握手:extra=支持的加密算法位图(如 21003)。我们不声明加密位,正常收不到
let CMD_RELEASEFILES: UInt32 = 0x00000066  // 拒绝文件通告(ipmsg.h 官方 IPMSG_RELEASEFILES):extra=packetNo:fileId:,让发送方取消条目
let CMD_RECVFILENOTIFY: UInt32 = 0x00000077 // 飞秋魔改:对方点击了「接收」的确认信号(07:26:51 实锤 extra="0",无 packetNo,按会话最近一条发送中文件匹配)
let CMD_IMAGE_ACK: UInt32  = 0x000000c1   // 图片分片确认(飞秋私有,0x2000C0 的应答):extra="<图片id>|<块号>#"。发送方收到即认为该块送达,不再重传(GoIM/dsh-feiq-im 双重实锤)

let OPT_SENDCHECK: UInt32  = 0x00000100
let OPT_FILEATTACH: UInt32 = 0x00200000
let OPT_UTF8FLAGS: UInt32  = 0x00A00000 // 上线包能力位:UTF8(0x800000)+文件附件(0x200000)。不得含 0x400000(IPMSG_ENCRYPTOPT)——声明加密却无实现,官方飞秋会先要公钥再发消息,导致消息丢失
let OPT_UTF8: UInt32       = 0x00800000 // 正文按 UTF-8 编码(ipmsg.h: IPMSG_UTF8OPT)

let FILE_REGULAR: UInt32   = 1
let SEP_COLON: UInt8 = 0x3a   // ':'
let SEP_FILELIST: UInt8 = 0x07 // \a
let SEP_DUMMY: UInt8 = 0x08   // 名字里 ':' 的转义

// MARK: - GBK 编码
extension String.Encoding {
    static let gbk = String.Encoding(
        rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
}

func gbkData(_ s: String) -> Data { s.data(using: .gbk) ?? Data(s.utf8) }
func gbkString(_ d: Data) -> String {
    String(data: d, encoding: .gbk) ?? String(data: d, encoding: .utf8) ?? ""
}

// MARK: - 数据包
struct FeiQPacket {
    var packetNo: String = "0"
    var name: String = ""
    var host: String = ""
    var cmd: UInt32 = 0
    var extra: Data = Data()   // 原始字节(GBK),含 \0 与文件列表
    var fromIP: String = ""

    var cmdLow: UInt32 { cmd & 0xff }
    var hasOpt: (UInt32) -> Bool { { cmd & $0 != 0 } }

    /// extra 里 \0 之前的消息文本(对端带 UTF-8 标志按 UTF-8 解,否则按 GBK)
    var text: String {
        let nul = extra.firstIndex(of: 0) ?? extra.endIndex
        let d = Data(extra[..<nul])
        if cmd & OPT_UTF8 != 0, let s = String(data: d, encoding: .utf8) { return s }
        return gbkString(d)
    }

    /// extra 里 \0 之后的文件列表条目
    var fileEntries: [FileEntry] {
        guard let nul = extra.firstIndex(of: 0), nul < extra.endIndex - 1 else { return [] }
        let rest = Data(extra[extra.index(after: nul)...])
        var out: [FileEntry] = []
        for chunk in rest.split(separator: SEP_FILELIST) where !chunk.isEmpty {
            let f = chunk.split(separator: SEP_COLON, omittingEmptySubsequences: false)
            guard f.count >= 5 else { continue }
            // 官方飞秋 fileID 从 0 起(同包内定位)——实锤 06:34:57 通告 extra="0:909090.txt:00:...",
            // 之前 guard id > 0 把官方通告整条丢弃,导致对方发文件给我们静默无反应
            guard let id = UInt32(gbkString(Data(f[0])), radix: 16),
                  let size = UInt64(gbkString(Data(f[2])), radix: 16) else { continue }
            var fname = gbkString(Data(f[1]))
            fname = fname.replacingOccurrences(of: "::", with: ":")
            let mtime = Double(UInt64(gbkString(Data(f[3])), radix: 16) ?? 0)
            let ftype = UInt32(gbkString(Data(f[4]))) ?? FILE_REGULAR
            out.append(FileEntry(id: id, name: fname, size: size, mtime: mtime, type: ftype))
        }
        return out
    }
}

struct FileEntry {
    var id: UInt32
    var name: String
    var size: UInt64
    var mtime: Double
    var type: UInt32
}

// MARK: - 打包器
final class PacketCodec {
    private let lock = NSLock()
    // 包号从当前时间戳起步:IPMSG 官方约定包号=发送时刻,重启不再重复用号(重复号会被对端判重丢消息)
    private var counter: UInt32 = UInt32(Date().timeIntervalSince1970)
    let macHex: String      // 本机 MAC,无冒号大写
    var myName: String
    var myHost: String

    init(name: String, host: String) {
        myName = name
        myHost = host
        macHex = PacketCodec.localMAC() ?? "000000000000"
    }

    var version: String { "1_lbt6_73#128#\(macHex)#0#0#0#4001#9" }

    func nextPacketNo() -> String {
        lock.lock(); counter += 1; let c = counter; lock.unlock()
        return String(c)
    }

    /// 组包。extraForFileEntry: 传文件列表 Data(已含 \0 开头)
    func pack(cmd: UInt32, extra: Data = Data(), packetNo: String? = nil) -> Data {
        let no = packetNo ?? nextPacketNo()
        // 名字/主机里的 ':' 转义为 \x08
        let name = myName.replacingOccurrences(of: ":", with: String(UnicodeScalar(SEP_DUMMY)))
        let host = myHost.replacingOccurrences(of: ":", with: String(UnicodeScalar(SEP_DUMMY)))

        var d = Data()
        d.append(gbkData(version))
        d.append(SEP_COLON)
        d.append(Data(no.utf8))
        d.append(SEP_COLON)
        d.append(gbkData(name))
        d.append(SEP_COLON)
        d.append(gbkData(host))
        d.append(SEP_COLON)
        d.append(Data(String(cmd).utf8))
        d.append(SEP_COLON)
        d.append(extra)
        d.append(0)
        d.append(0)   // 对端发来包正文以两个 \0 结尾,跟齐
        return d
    }

    /// 文件列表 extra(消息文本 + \0 + 条目)
    static func fileExtra(text: String, entries: [(UInt32, String, UInt64)]) -> Data {
        var d = gbkData(text)
        d.append(0)
        for (id, fname, size) in entries {
            var safe = fname.replacingOccurrences(of: ":", with: "::")
            safe = safe.replacingOccurrences(of: "\n", with: " ")
            d.append(Data(String(id).utf8))
            d.append(SEP_COLON)
            d.append(gbkData(safe))
            d.append(SEP_COLON)
            d.append(Data(String(size, radix: 16).utf8))       // 大小:十六进制
            d.append(SEP_COLON)
            d.append(Data(String(Int(Date().timeIntervalSince1970)).utf8)) // mtime
            d.append(SEP_COLON)
            d.append(Data(String(FILE_REGULAR).utf8))
            d.append(SEP_COLON)
            d.append(SEP_FILELIST)
        }
        return d
    }

    /// 解析对端包;解析失败返回 nil
    static func parse(_ data: Data, ip: String) -> FeiQPacket? {
        var buf = data
        while let last = buf.last, last == 0 { buf = buf.dropLast() }
        var fields: [Data] = []
        var cur = Data()
        var count = 0
        for b in buf {
            if b == SEP_COLON && count < 5 {
                fields.append(cur); cur = Data(); count += 1
            } else {
                cur.append(b)
            }
        }
        fields.append(cur)
        guard fields.count == 6 else { return nil }
        var p = FeiQPacket()
        let cmdRaw = UInt32(gbkString(fields[4])) ?? 0 // cmd 是 ASCII 数字,编码无关
        p.packetNo = gbkString(fields[1])
        // 名字/主机:对端带 UTF-8 标志按 UTF-8 优先,否则 GBK(与 text 解码规则一致)
        func decode(_ d: Data) -> String {
            if cmdRaw & OPT_UTF8 != 0, let s = String(data: d, encoding: .utf8) { return s }
            return gbkString(d)
        }
        p.name = decode(fields[2]).replacingOccurrences(
            of: String(UnicodeScalar(SEP_DUMMY)), with: ":")
        p.host = decode(fields[3]).replacingOccurrences(
            of: String(UnicodeScalar(SEP_DUMMY)), with: ":")
        p.cmd = cmdRaw
        p.extra = fields[5]
        p.fromIP = ip
        return p
    }

    /// 从包头 version 字段提取 MAC
    static func macFrom(versionData: Data) -> String {
        let v = gbkString(versionData)
        let parts = v.split(separator: "#")
        return parts.count > 2 ? String(parts[2]) : ""
    }

    // MARK: 本机 MAC(en0 优先)
    static func localMAC() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var result: [String: String] = [:]
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = p {
            if let sa = cur.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_LINK),
               let name = String(validatingUTF8: cur.pointee.ifa_name) {
                // 指针重绑读取 sockaddr_dl(不能 unsafeBitCast 指针到结构体)
                let dl = sa.withMemoryRebound(to: sockaddr_dl.self, capacity: 1) { $0.pointee }
                if Int(dl.sdl_alen) == 6 {
                    let start = Int(dl.sdl_nlen)
                    let macStr = withUnsafeBytes(of: dl.sdl_data) { buf -> String? in
                        guard start + 6 <= buf.count else { return nil }
                        var octets: [String] = []
                        for i in start..<(start + 6) {
                            octets.append(String(format: "%02X", buf[i]))
                        }
                        return octets.joined()
                    }
                    if let m = macStr { result[name] = m }
                }
            }
            p = cur.pointee.ifa_next
        }
        return result["en0"] ?? result.filter { $0.key.hasPrefix("en") }.first?.value
    }
}
