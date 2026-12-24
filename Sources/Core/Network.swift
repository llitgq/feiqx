//  Network.swift — BSD socket 封装(UDP 收发/广播 + TCP 服务/客户端)
import Foundation

enum NetError: Error, CustomStringConvertible {
    case bindFailed(String)
    var description: String {
        switch self {
        case .bindFailed(let s): return "绑定失败:\(s)"
        }
    }
}

// MARK: - sockaddr 辅助
func makeAddr(ip: String, port: UInt16) -> sockaddr_in {
    var addr = sockaddr_in()
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = port.bigEndian
    inet_pton(AF_INET, ip, &addr.sin_addr)
    return addr
}

func ipFrom(_ addr: sockaddr_in) -> String {
    var a = addr.sin_addr
    var buf = [Int8](repeating: 0, count: Int(INET_ADDRSTRLEN))
    inet_ntop(AF_INET, &a, &buf, socklen_t(INET_ADDRSTRLEN))
    return String(cString: buf)
}

// MARK: - UDP
final class UDPChannel {
    private var fd: Int32 = -1
    private let q = DispatchQueue(label: "feiqx.udp.recv")
    private(set) var lastSendErrno: Int32 = 0   // 最近一次 sendto 失败的 errno

    /// 绑定 0.0.0.0:2425 并启动收包循环
    func bind(port: UInt16, onPacket: @escaping (Data, String, UInt16) -> Void) throws {
        fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { throw NetError.bindFailed("socket") }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &one, socklen_t(MemoryLayout<Int32>.size))
        // 不设 SO_REUSEADDR:两实例同绑 2425 会互抢包导致一方变聋,宁可 bind 失败早暴露
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

        var addr = makeAddr(ip: "0.0.0.0", port: port)
        let r = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard r == 0 else { throw NetError.bindFailed("port \(port), errno \(errno)") }

        q.async { [weak self] in
            guard let self else { return }
            var buf = [UInt8](repeating: 0, count: 65536)
            while true {
                var from = sockaddr()
                var len = socklen_t(MemoryLayout<sockaddr>.size)
                let n = recvfrom(self.fd, &buf, buf.count, 0, &from, &len)
                if n <= 0 { continue }
                var inAddr = sockaddr_in()
                memcpy(&inAddr, &from, MemoryLayout<sockaddr_in>.size)
                let ip = ipFrom(inAddr)
                let sp = inAddr.sin_port.bigEndian
                onPacket(Data(buf[0..<n]), ip, sp)
            }
        }
    }

    /// 强绑物理接口(IP_BOUND_IF)。VPN 全隧道会摘掉局域网直连路由,
    /// 0.0.0.0 的 socket 发局域网单播会被丢进 ppp0 → EHOSTUNREACH;绑接口后直走物理网卡。
    /// IP_BOUND_IF = 25(IPPROTO_IP 层,netinet/in.h 的宏,Swift 导不进来)
    @discardableResult
    func bindToInterface(_ ifname: String) -> Bool {
        let idx = if_nametoindex(ifname)
        guard fd >= 0, idx != 0 else { return false }
        var i = idx
        return setsockopt(fd, IPPROTO_IP, 25, &i, socklen_t(MemoryLayout<UInt32>.size)) == 0
    }

    @discardableResult
    func send(to ip: String, port: UInt16, data: Data) -> Bool {
        guard fd >= 0 else { return false }
        var addr = makeAddr(ip: ip, port: port)
        let r = data.withUnsafeBytes { raw in
            withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, raw.baseAddress, data.count, 0, $0,
                           socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        if r < 0 { lastSendErrno = errno }
        return r >= 0
    }

    func closeChan() { if fd >= 0 { close(fd); fd = -1 } }
}

// MARK: - TCP 服务端(文件服务,端口 2425)
final class TCPServer {
    private var listenFD: Int32 = -1
    private let q = DispatchQueue(label: "feiqx.tcp.server")

    func bind(port: UInt16) throws {
        listenFD = socket(AF_INET, SOCK_STREAM, 0)
        guard listenFD >= 0 else { throw NetError.bindFailed("tcp socket") }
        var one: Int32 = 1
        setsockopt(listenFD, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        var addr = makeAddr(ip: "0.0.0.0", port: port)
        let r = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(listenFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard r == 0 else { throw NetError.bindFailed("tcp port \(port), errno \(errno)") }
        guard listen(listenFD, 8) == 0 else { throw NetError.bindFailed("listen") }
    }

    func acceptLoop(onClient: @escaping (Int32, String) -> Void) {
        q.async { [weak self] in
            guard let self else { return }
            while true {
                var from = sockaddr()
                var len = socklen_t(MemoryLayout<sockaddr>.size)
                let cfd = accept(self.listenFD, &from, &len)
                if cfd < 0 { continue }
                var one: Int32 = 1
                setsockopt(cfd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
                var tv = timeval(tv_sec: 30, tv_usec: 0)
                setsockopt(cfd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
                var inAddr = sockaddr_in()
                memcpy(&inAddr, &from, MemoryLayout<sockaddr_in>.size)
                onClient(cfd, ipFrom(inAddr))
            }
        }
    }

    func closeChan() { if listenFD >= 0 { close(listenFD); listenFD = -1 } }
}

// MARK: - TCP 客户端(请求对端文件)
final class TCPClient {
    let fd: Int32
    let ip: String
    init?(ip: String, port: UInt16, interface: String? = nil) {
        self.ip = ip
        fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 20, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        // VPN 场景:局域网目标强绑物理接口
        if let name = interface {
            let idx = if_nametoindex(name)
            if idx != 0 {
                var i = idx
                setsockopt(fd, IPPROTO_IP, 25 /*IP_BOUND_IF*/, &i, socklen_t(MemoryLayout<UInt32>.size))
            }
        }
        var addr = makeAddr(ip: ip, port: port)
        let r = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if r != 0 { close(fd); return nil }
    }

    func send(_ data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            write(fd, raw.baseAddress, data.count) >= 0
        }
    }

    /// 读取到对端关闭为止
    func readAll() -> Data {
        var out = Data()
        var buf = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = read(fd, &buf, buf.count)
            if n <= 0 { break }
            out.append(Data(buf[0..<n]))
        }
        return out
    }

    /// 读满 n 字节(或对端 EOF 提前结束)。下载文件必须用这个:官方飞秋送完文件**不关连接**,
    /// 旧 readAll 死等 EOF,被 SO_RCVTIMEO 20s 兜底——v1.0 08:04 实锤每次下载固定拖 20 秒才落盘。
    func readExact(_ n: Int) -> Data {
        var out = Data()
        var buf = [UInt8](repeating: 0, count: 65536)
        while out.count < n {
            let want = min(buf.count, n - out.count)
            let cnt = read(fd, &buf, want)
            if cnt <= 0 { break }   // EOF/超时
            out.append(Data(buf[0..<cnt]))
        }
        return out
    }

    func closeConn() { close(fd) }
}

// MARK: - TCP 收包小工具
enum TCPIO {
    /// 读一个请求包。官方飞秋的 TCP 文件请求**没有 \0 结尾**(v1.0 07:55:39 实锤:91B 发完就静默等文件流),
    /// 旧实现逐字节死等 \0/EOF,每次连接都白等满 30 秒 SO_RCVTIMEO 才解析——对方窗口「速度 0」的根因。
    /// 策略:首块阻塞读(30s 兜底);之后块间静默 0.4s(或遇 \0)即认为包完整。
    static func readNullTerminated(_ cfd: Int32) -> Data {
        var out = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        var shortTV = timeval(tv_sec: 0, tv_usec: 400_000)
        var longTV = timeval(tv_sec: 30, tv_usec: 0)
        func setTO(_ tv: inout timeval) {
            setsockopt(cfd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        }
        setTO(&longTV)
        let first = read(cfd, &buf, buf.count)
        if first <= 0 { return out }
        let head = buf[0..<first]
        if let z = head.firstIndex(of: 0) {          // 显式 \0 结尾:截断即完整
            out.append(contentsOf: head[..<z])
            return out
        }
        out.append(contentsOf: head)
        setTO(&shortTV)
        while out.count < 8192 {
            let n = read(cfd, &buf, buf.count)
            if n <= 0 { break }                       // 0.4s 无后续数据 = 请求已发完
            let chunk = buf[0..<n]
            if let z = chunk.firstIndex(of: 0) {
                out.append(contentsOf: chunk[..<z])
                break
            }
            out.append(contentsOf: chunk)
        }
        setTO(&longTV)
        return out
    }

    static func writeAll(_ cfd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            var off = 0
            while off < data.count {
                let n = write(cfd, raw.baseAddress!.advanced(by: off), data.count - off)
                if n <= 0 { return false }
                off += n
            }
            return true
        }
    }
}
