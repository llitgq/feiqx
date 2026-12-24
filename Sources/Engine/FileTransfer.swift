//  FileTransfer.swift — 文件与图片传输:UDP 图片分块 / 文件通告 / TCP 文件收发
//  Engine 层三文件之二;共享存储(servedFiles/imgBuf/lanInterface 等)在 FeiQEngine.swift 主体
import Foundation

extension FeiQEngine {
    // MARK: 飞秋图片分块推送(UDP 直推:cmd=CMD_FILEDATA|OPT_FILEATTACH)
    // 头部实锤格式(抓包核对):图片ID|总大小|偏移|总块数|块序号|块大小|0|1|0|<8位hex校验>#,# 后跟 1 字节 \x00,之后是 LZW 压缩数据(魔数 "LZW!")
    func handleImgChunk(_ p: FeiQPacket) {
        let raw = p.extra
        // 前 2 个包 dump 头部原始字节,核对分隔符与数据边界
        if imgChunkLogged < 2 {
            imgChunkLogged += 1
            log("IMGCHUNK ←\(p.fromIP) \(raw.count)B txt=\(String(decoding: raw.prefix(70), as: UTF8.self)) hex=\(hexOf(raw, 90))")
        }
        // 前 9 段按 | 分隔;第 10 段是 hex 校验串,以 #(0x23)结尾;数据在 # + \x00 之后
        var fields: [String] = []
        var cur: [UInt8] = []
        var consumed = -1
        let bytes = [UInt8](raw.prefix(200))
        var i = 0
        while i < bytes.count {
            let b = bytes[i]
            if b == 0x7c {   // '|'
                fields.append(String(decoding: cur, as: UTF8.self)); cur = []
                if fields.count == 9 {
                    // 第 10 段:校验串直到 #(0x23)
                    var j = i + 1
                    var v: [UInt8] = []
                    while j < bytes.count, bytes[j] != 0x23 { v.append(bytes[j]); j += 1 }
                    if j < bytes.count {
                        fields.append(String(decoding: v, as: UTF8.self))
                        // # 后固定 1 字节 \x00 再是数据;若不是 \x00 则 # 后直接是数据
                        consumed = (j + 1 < bytes.count && bytes[j + 1] == 0x00) ? j + 2 : j + 1
                    }
                    break
                }
            } else if b >= 0x21 && b < 0x7f {
                cur.append(b)
            } else {
                break   // 头部中混入非 ASCII:格式不符
            }
            i += 1
        }
        guard fields.count == 10, consumed > 0, consumed <= raw.count,
              let total = Int(fields[1]), let offset = Int(fields[2]),
              let seq = Int(fields[4]), Int(fields[5]) != nil else {   // 第 6 段须为数字(块大小,格式校验)
            log("IMGCHUNK 解析失败 fields=\(fields) raw=\(raw.count)B")
            return
        }
        let id = fields[0]
        // 0xC1 分片确认:官方飞秋收到即认为该块已送达,不再重传(GoIM/dsh-feiq-im 双重实锤:
        // 接收方逐片回 "<id>|<块号>#"。重复片、已收齐图片的重传片也回,让对方尽快停发)
        if fellows[p.fromIP] != nil {
            let ack = codec.pack(cmd: CMD_IMAGE_ACK, extra: Data("\(id)|\(seq)#".utf8),
                                 packetNo: codec.nextPacketNo())
            udp.send(to: p.fromIP, port: FEIQ_PORT, data: ack)
        }
        // 已收齐的图片:官方飞秋无确认回包会整轮重传(01:50 实测连传 8 轮+),
        // 入口直接丢弃,不再逐片拼装(防重复落盘 + 201 条/轮的日志刷屏)
        fileLock.lock()
        let done = doneImageIDs.contains(id)
        fileLock.unlock()
        if done { return }
        let payload = raw.subdata(in: consumed..<raw.count)
        guard !payload.isEmpty else {
            log("IMGCHUNK 无数据段 seq=\(seq) raw=\(raw.count)B consumed=\(consumed)")
            return
        }
        let declaredChunks = Int(fields[3]) ?? 0
        var e = imgBuf[id] ?? (total: total, got: 0, data: Data(), ip: p.fromIP, chunks: declaredChunks, seqs: Set<Int>())
        if e.data.count < offset + payload.count { e.data.count = offset + payload.count }
        e.data.replaceSubrange(offset..<(offset + payload.count), with: payload)
        e.got += payload.count
        e.seqs.insert(seq)
        imgBuf[id] = e
        log("IMGCHUNK 已收 seq=\(seq)/\(fields[3]) \(payload.count)B 累计 \(e.got)/\(total)B 块 \(e.seqs.count)/\(e.chunks)")
        // 判齐只认块数:协议头部给了总块数,每块至少收到一次即完整
        // (字节判不可靠:12-23 实测声明的 total 可能比分片和多 3B,图片大小不定,固定容差都会误判)
        if e.chunks > 0 && e.seqs.count >= e.chunks {
            imgBuf.removeValue(forKey: id)
            fileLock.lock(); doneImageIDs.insert(id); fileLock.unlock()   // 登记已收,后续重传分片在入口整轮丢弃
            let dir = Settings.shared.saveDir
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            // 按魔数分流:官方飞秋截图是裸 JPEG/PNG/GIF 直推(13:19 十样本实锤,NSImage 直接可读,零解码);
            // 贴图小图是「LZW!」压缩流(2026-12-23 破解:解出 Windows DIB,套 BMP 头系统直读)
            let d = e.data
            var payload = d
            var ext: String
            var isImage: Bool
            var kindName: String
            if d.starts(with: [0xff, 0xd8, 0xff]) {
                ext = "jpg"; isImage = true; kindName = "JPEG"                                     // JPEG(ffd8ff 系)
            } else if d.starts(with: [0x89, 0x50, 0x4e, 0x47]) {
                ext = "png"; isImage = true; kindName = "PNG"                                      // PNG
            } else if d.starts(with: Array("GIF8".utf8)) {
                ext = "gif"; isImage = true; kindName = "GIF"                                      // GIF
            } else if FeiQLZW.isLZWStream(d) {
                ext = "lzw.bin"; isImage = false; kindName = "LZW解压失败"                          // 兜底默认,成功则覆盖
                if let r = FeiQLZW.decompress(d) {
                    // 显示条件:解压无坏码且流尾缺口 ≤64B(对方飞秋 3.0.0.1 偶发声明虚高少发 1~3B,
                    // 只损顶行末尾几个像素,官方飞秋自己也不校验结尾与 CRC);CRC 命中则完美
                    if r.gap <= 64, let bmp = FeiQLZW.dibToBMP(r.data) {
                        payload = bmp; ext = "bmp"; isImage = true
                        kindName = r.crcOK ? "LZW位图(压\(d.count)B→解\(r.data.count)B)"
                                           : "LZW位图(压\(d.count)B→解\(r.data.count)B,尾缺\(r.gap)B容忍)"
                        if !r.crcOK {
                            log("LZW 容忍模式: 流尾缺 \(r.gap)B(对方声明虚高怪癖),补零显示;CRC 未校验")
                        }
                    } else {
                        log("LZW 解压后缺口 \(r.gap)B 超限或非 DIB,存 .bin 兜底")
                    }
                }
            } else {
                ext = "bin"; isImage = false; kindName = "未知格式\(hexOf(d.prefix(4), 4))"
            }
            let dest = dir.appendingPathComponent("图片-\(id).\(ext)")
            try? payload.write(to: dest)
            if isImage {
                append(item: .image(out: false, url: dest, size: UInt64(payload.count), time: Date()),
                       ip: e.ip, countAsUnread: false)
                log("← \(e.ip) 图片收齐 \(e.chunks) 块,声明 \(total)B/实收 \(d.count)B(\(kindName))→ \(dest.path)")
                if let f = fellows[e.ip] {
                    notifyUser(title: "收到图片", body: "来自 \(f.name),已保存", sound: true)
                }
            } else {
                append(item: .file(out: false, name: dest.lastPathComponent, size: UInt64(d.count),
                                   time: Date(), state: .received, localURL: dest, progress: 1),
                       ip: e.ip, countAsUnread: false)
                log("← \(e.ip) 图片数据收齐 \(e.chunks) 块,声明 \(total)B/实收 \(d.count)B(\(kindName))→ \(dest.path),等待解码显示")
                if let f = fellows[e.ip] {
                    notifyUser(title: "收到图片", body: "来自 \(f.name)(\(kindName),已保存待解码)", sound: true)
                }
            }
        }
    }

    // MARK: 发文件(通告,等对端来拉)
    func sendFiles(_ urls: [URL], to ip: String) {
        SupportNudge.track()   // 支持提醒打点:文件/图片真实发送(拖文件+粘贴图共走此口)
        DispatchQueue.global().async { [weak self] in
            guard let self else { return }
            for url in urls {
                let path = url.path
                guard let attr = try? FileManager.default.attributesOfItem(atPath: path),
                      let size = (attr[.size] as? NSNumber)?.uint64Value else { continue }
                let fid = self.nextFileId()
                let no = self.codec.nextPacketNo()
                let extra = PacketCodec.fileExtra(text: "", entries: [(fid, url.lastPathComponent, size)])
                let pkt = self.codec.pack(cmd: CMD_SENDMSG | OPT_FILEATTACH, extra: extra, packetNo: no)
                self.udp.send(to: ip, port: FEIQ_PORT, data: pkt)
                self.fileLock.lock()
                self.servedFiles["\(no)|\(fid)"] = url
                self.fileLock.unlock()
                let item = ChatItem.file(out: true, name: url.lastPathComponent, size: size,
                                         time: Date(), state: .sending, localURL: url, progress: 0)
                self.append(item: item, ip: ip, countAsUnread: false)
                self.log("→ \(ip) 文件通告 \(url.lastPathComponent) (\(size)B) fileId=\(fid) pn=\(no)")
            }
        }
    }

    private func nextFileId() -> UInt32 {
        fileLock.lock(); fileIdSeq += 1; let id = fileIdSeq; fileLock.unlock()
        return id
    }

    // MARK: 收文件(通告先挂"待确认",用户点接收才下载)
    func offerFile(from ip: String, packetNo: String, entry: FileEntry) {
        let dir = Settings.shared.saveDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // 预定落盘路径:重名自动加 (1)(2)…
        var dest = dir.appendingPathComponent(entry.name)
        var n = 1
        while FileManager.default.fileExists(atPath: dest.path) {
            let base = (entry.name as NSString).deletingPathExtension
            let ext = (entry.name as NSString).pathExtension
            dest = dir.appendingPathComponent("\(base)(\(n)).\(ext.isEmpty ? "bin" : ext)")
            n += 1
        }
        fileLock.lock()
        pendingOffers["\(ip)|\(entry.name)"] = (ip, packetNo, entry, dest)
        fileLock.unlock()
        let item = ChatItem.file(out: false, name: entry.name, size: entry.size,
                                 time: Date(), state: .pending, localURL: dest, progress: 0)
        append(item: item, ip: ip, countAsUnread: false)
        log("← \(ip) 待确认文件 \(entry.name) id=\(entry.id) size=\(entry.size)B → \(dest.path)")
        if let f = fellows[ip] {
            notifyUser(title: "收到文件请求:\(entry.name)", body: "来自 \(f.name),打开聊天窗口确认接收", sound: true)
        }
    }

    /// 用户点「接收」;返回 false=通告已失效(UI 按 latestFileState 给准确提示,不冤枉已成功的点击)
    @discardableResult
    func acceptFile(key: String) -> Bool {
        fileLock.lock()
        let o = pendingOffers.removeValue(forKey: key)
        fileLock.unlock()
        guard let o else {
            log("接收失败:通告已失效 key=\(key)")
            return false
        }
        log("用户接收文件 \(o.entry.name) ← \(o.ip)")
        downloadFile(from: o.ip, packetNo: o.packetNo, entry: o.entry, dest: o.dest)
        return true
    }

    /// 用户点「拒绝」:本地标灰 + 回 0x66 让发送方取消条目(extra 十进制 packetNo:fileId:,对端不识别也只是忽略)
    /// 返回 false=通告已失效
    @discardableResult
    func declineFile(key: String) -> Bool {
        fileLock.lock()
        let o = pendingOffers.removeValue(forKey: key)
        fileLock.unlock()
        guard let o else { return false }
        log("用户拒绝文件 \(o.entry.name) ← \(o.ip)")
        let extra = Data("\(o.packetNo):\(o.entry.id):\0".utf8)
        let pkt = codec.pack(cmd: CMD_RELEASEFILES, extra: extra)
        udp.send(to: o.ip, port: FEIQ_PORT, data: pkt)
        updateFile(ip: o.ip, name: o.entry.name, state: .declined, localURL: nil)
        return true
    }

    /// 用户点「忽略」:本地标灰,不回包(对端等自己超时)。返回 false=通告已失效
    @discardableResult
    func ignoreFile(key: String) -> Bool {
        fileLock.lock()
        let o = pendingOffers.removeValue(forKey: key)
        fileLock.unlock()
        guard let o else { return false }
        log("用户忽略文件 \(o.entry.name) ← \(o.ip)")
        updateFile(ip: o.ip, name: o.entry.name, state: .ignored, localURL: nil)
        return true
    }

    /// 该会话最新同名文件卡片的当前状态(待确认按钮失效时给准确提示用)
    func latestFileState(ip: String, name: String) -> FileState? {
        guard let list = chats[ip] else { return nil }
        for item in list.reversed() {
            if case let .file(_, n, _, _, state, _, _) = item, n == name { return state }
        }
        return nil
    }

    /// 真正下载(用户点「接收」后才走到这里)
    private func downloadFile(from ip: String, packetNo: String, entry: FileEntry, dest: URL) {
        updateFile(ip: ip, name: entry.name, state: .receiving, localURL: dest)
        DispatchQueue.global().async { [weak self] in
            guard let self else { return }
            guard let client = TCPClient(ip: ip, port: FEIQ_PORT, interface: self.lanInterface) else {
                log("TCP 连接 \(ip) 失败,接收终止 \(entry.name)")
                self.updateFile(ip: ip, name: entry.name, state: .failed, localURL: dest)
                return
            }
            defer { client.closeConn() }
            // 请求包:extra = hex(packetNo):hex(fileId):hex(offset):(官方飞秋按十六进制读写,06:33 实锤)
            var extra = Data(String(UInt32(pn64(packetNo)), radix: 16).utf8)
            extra.append(SEP_COLON)
            extra.append(Data(String(entry.id, radix: 16).utf8))
            extra.append(SEP_COLON)
            extra.append(Data("0".utf8))
            extra.append(SEP_COLON)
            let req = self.codec.pack(cmd: CMD_GETFILEDATA, extra: extra)
            guard client.send(req) else {
                log("TCP 请求发送失败 \(ip) \(entry.name)")
                self.updateFile(ip: ip, name: entry.name, state: .failed, localURL: dest)
                return
            }
            // 按通告大小读满即完成(官方送完不关连接,死等 EOF 会被 20s 超时兜底拖慢)
            let data = client.readExact(Int(entry.size))
            if data.count < Int(entry.size) {
                self.log("← \(ip) 文件不完整 \(entry.name) 收 \(data.count)/\(entry.size)B")
            }
            do {
                try data.write(to: dest)
                self.updateFile(ip: ip, name: entry.name, state: data.count >= Int(entry.size) ? .received : .failed, localURL: dest)
                self.log("← \(ip) 收到文件 \(entry.name) (\(data.count)B,通告 size=\(entry.size)) → \(dest.path)")
                if let f = self.fellows[ip] {
                    notifyUser(title: "收到文件:\(entry.name)", body: "来自 \(f.name)", sound: true)
                }
            } catch {
                self.updateFile(ip: ip, name: entry.name, state: .failed, localURL: dest)
                self.log("写文件失败 \(error)")
            }
        }
    }

    /// 对方点击了「接收」(0x77 飞秋魔改,extra 无 packetNo)→ 该会话最近一条「等待对方接收」文件标为「对方已接收」
    func markSentAcked(ip: String) {
        guard var list = chats[ip] else { log("0x77 但无会话记录 ← \(ip)"); return }
        for i in (0..<list.count).reversed() {
            if case let .file(out: true, name: n, size: s, time: t, state: .sending, localURL: u, progress: _) = list[i] {
                list[i] = .file(out: true, name: n, size: s, time: t, state: .sent, localURL: u, progress: 1)
                chats[ip] = list
                let items = list
                DispatchQueue.main.async { self.delegate?.engineDidUpdateAll(ip: ip, items: items) }
                log("对方已确认接收 \(n) ← \(ip)")
                return
            }
        }
        log("0x77 无匹配的发送中文件 ← \(ip)")
    }

    /// 对方拒绝我们发的文件(0x66 RELEASEFILES,extra=packetNo:fileId:;进制不定,先按十六进制读失败再按十进制兜底)
    func handleReleaseFiles(_ p: FeiQPacket) {
        let ip = p.fromIP
        let fields = p.extra.split(separator: SEP_COLON)
        guard fields.count >= 2 else {
            log("0x66 字段不足 ← \(ip) extra=\(p.text.prefix(60))")
            return
        }
        let s0 = gbkString(Data(fields[0])), s1 = gbkString(Data(fields[1]))
        guard let pn = UInt32(s0, radix: 16) ?? UInt32(s0),
              let fid = UInt32(s1, radix: 16) ?? UInt32(s1) else {
            log("0x66 解析失败 ← \(ip) pn字段=\(s0) fid字段=\(s1)")
            return
        }
        let key = "\(pn)|\(fid)"
        fileLock.lock()
        let hit = servedFiles.removeValue(forKey: key)
        fileLock.unlock()
        if let h = hit {
            updateFile(ip: ip, name: h.lastPathComponent, state: .refused, localURL: h)
            log("对方拒收 \(h.lastPathComponent) ← \(ip)")
        } else {
            log("对方拒收 key=\(key) ← \(ip) 无匹配通告")
        }
    }

    // MARK: TCP 文件服务(对端来拉);探针:进来的一切全量留证(表情/图片协议逆向)
    func onTCPClient(cfd: Int32, ip: String) {
        log("TCP 连接 ← \(ip)")
        let reqData = TCPIO.readNullTerminated(cfd)
        let txt = String(data: reqData.prefix(160), encoding: .gbk) ?? ""
        log("TCP← \(ip) \(reqData.count)B txt=\(txt) hex=\(hexOf(reqData, 260))")
        guard let req = PacketCodec.parse(reqData, ip: ip), req.cmdLow == CMD_GETFILEDATA else {
            log("TCP← \(ip) 非 GETFILEDATA 请求,丢弃(cmdLow 无法解析或不含 0x60)")
            close(cfd); return
        }
        let fields = req.extra.split(separator: SEP_COLON)
        // 官方飞秋请求 extra = hex(packetNo):hex(fileID):hex(offset):(misc)
        guard fields.count >= 2,
              let pn = UInt32(gbkString(Data(fields[0])), radix: 16),
              let fid = UInt32(gbkString(Data(fields[1])), radix: 16) else {
            log("TCP← \(ip) 请求字段解析失败 extra=\(gbkString(req.extra))")
            close(cfd); return
        }
        let key = "\(pn)|\(fid)"
        fileLock.lock()
        let url = servedFiles[key]
        fileLock.unlock()
        guard let url, let fileHandle = try? FileHandle(forReadingFrom: url) else {
            log("TCP← \(ip) 查不到文件 key=\(key) pn=\(pn) fid=\(fid) (表内 \(servedFiles.count) 条)")
            close(cfd); return
        }
        let offStr = fields.count >= 3 ? gbkString(Data(fields[2])) : "0"
        if let off = UInt64(offStr, radix: 16), off > 0 {
            try? fileHandle.seek(toOffset: off)
        }
        log("← \(ip) 来拉文件 \(url.lastPathComponent) pn=\(pn) fid=\(fid) offset=\(offStr)")
        var total: UInt64 = 0
        while true {
            let chunk = fileHandle.readData(ofLength: 65536)
            if chunk.isEmpty { break }
            guard TCPIO.writeAll(cfd, chunk) else {
                log("→ \(ip) 写出中断 total=\(total)B errno=\(errno)(对端断开,若对端分块拉取下一块请求会带新 offset)")
                break
            }
            total += UInt64(chunk.count)
        }
        try? fileHandle.close()
        close(cfd)
        log("→ \(ip) 文件 \(url.lastPathComponent) 已送出 \(total)B")
    }
}
