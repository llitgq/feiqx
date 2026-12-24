//  FeiQLZW.swift — 飞秋 3.0.0.1「LZW!」压缩流解码器(2026-12-23 破解并验证)
//  容器: "LZW!" + u32LE 解压后长度 + u32LE CRC-32(IEEE,同 zlib) + 位流
//  算法: 9~12bit 变宽;字节内 MSB 在前取位、码位 LSB-first 填充(code |= bit << i);
//        4096 词条(0x100~0xFFF)环形覆盖(满 0xF00 个后 dictHead 从 0x100 环进,覆盖最旧);
//        词条=(off,len) 指向输出缓冲,即时词条(处理完码 k 立即建词条 = 短语k+下一字节,
//        末字节由后续输出延迟补上);
//        ★KwKwK:引用刚建词条时短语末字节悬在未写内存,必须取词条首字节——
//        GoIM 原版没有此修复(照抄出雪花图),本机两样本各命中 1333 处,CRC 修复后全通过。
//  解压产物是 Windows DIB(BITMAPINFOHEADER 起),套 14B BMP 头后系统直读。
//  验证记录: 参考项目/feiq-lzw-decode-验证版.py(样本 CRC 全命中)
import Foundation

enum FeiQLZW {
    static let magic: [UInt8] = Array("LZW!".utf8)

    static func isLZWStream(_ d: Data) -> Bool {
        d.starts(with: magic)
    }

    private static func le32(_ b: [UInt8], _ off: Int) -> Int {
        Int(b[off]) | Int(b[off + 1]) << 8 | Int(b[off + 2]) << 16 | Int(b[off + 3]) << 24
    }

    /// 解压;返回解压产物与完整性信息。
    /// gap = 流尾缺口字节数:对方飞秋 3.0.0.1 偶发「声明 total 比实际分片多 1~3B」,
    /// 缺的是压缩流结尾真字节(仅顶行末尾几个像素),官方飞秋自己也不校验结尾,容忍补零即可。
    /// 仅结构性坏码返回 nil;crcOK 只在零缺口且校验命中时为 true
    static func decompress(_ src: Data) -> (data: Data, crcOK: Bool, gap: Int)? {
        let b = [UInt8](src)
        guard b.count > 12, b[0] == magic[0], b[1] == magic[1], b[2] == magic[2], b[3] == magic[3] else { return nil }
        let origLen = le32(b, 4)
        let wantCRC = UInt32(le32(b, 8))   // CRC 无符号值域 0..0xFFFFFFFF,直接转 UInt32;经 Int32 中转会在高位 CRC 上触发运行时 trap(03:21 崩溃根因)
        guard origLen > 0, origLen <= 16 << 20 else { return nil }
        var out = [UInt8](repeating: 0, count: origLen)
        var dOff = [Int](repeating: 0, count: 4096)
        var dLen = [Int](repeating: 0, count: 4096)
        for i in 0..<256 { dLen[i] = 1 }
        var bytePos = 12, bitIdx = 0, width = 9
        var dictHead = 0x100, dictLen = 0, outPos = 0
        while outPos < origLen {
            guard bytePos < b.count else { break }   // 位流耗尽:容忍(见函数头注释)
            var code = 0
            var bitsOK = true
            for i in 0..<width {
                if bytePos >= b.count { bitsOK = false; break }
                if b[bytePos] & (UInt8(1) << (7 - bitIdx)) != 0 { code |= 1 << i }
                bitIdx += 1
                if bitIdx == 8 { bitIdx = 0; bytePos += 1 }
            }
            if !bitsOK { break }                     // 最后一个码读到一半流尽:容忍
            var phraseLen = 1
            if code <= 0xff {
                out[outPos] = UInt8(code)
            } else {
                let eOff = dOff[code], eLen = dLen[code]
                guard eLen > 0, eOff + eLen <= origLen, outPos + eLen <= origLen else { return nil }
                if eOff + eLen > outPos {
                    // KwKwK:词条尾字节悬在未写内存 → 尾字节=词条首字节
                    for j in 0..<(eLen - 1) { out[outPos + j] = out[eOff + j] }
                    out[outPos + eLen - 1] = out[eOff]
                } else {
                    for j in 0..<eLen { out[outPos + j] = out[eOff + j] }
                }
                phraseLen = eLen
            }
            if dictLen == 0xf00 {
                dictHead += 1
                if dictHead >= 0x1000 { dictHead = 0x100 }
            }
            let slot: Int
            if dictLen < 0xf00 {
                slot = dictHead + dictLen
            } else {
                slot = dictHead - 1 == 0xff ? dictHead - 1 + 0xf00 : dictHead - 1
            }
            dOff[slot] = outPos
            dLen[slot] = phraseLen + 1
            if dictLen < 0xf00 { dictLen += 1 }
            outPos += phraseLen
            if (0x100 + dictLen) == (1 << width) && width < 12 { width += 1 }
        }
        let gap = origLen - outPos
        let gotCRC = crc32(out)
        return (Data(out), gap == 0 && gotCRC == wantCRC, gap)
    }

    /// 裸 Windows DIB 套上 14 字节 BMP 文件头(macOS NSImage/NSBitmapImageRep 即可直读);
    /// 已带 "BM" 头的原样返回。仅支持 hdrSize≥40 的 BITMAPINFOHEADER 系 DIB
    static func dibToBMP(_ raw: Data) -> Data? {
        let b = [UInt8](raw)
        if b.count > 54, b[0] == 0x42, b[1] == 0x4d { return raw }   // 已是完整 BMP
        guard b.count >= 40 else { return nil }
        let hdrSize = le32(b, 0)
        guard hdrSize >= 40, hdrSize < b.count else { return nil }
        let fileSize = 14 + b.count
        let off = 14 + hdrSize
        var out = Data(capacity: fileSize)
        out.append(contentsOf: [0x42, 0x4d])                          // "BM"
        appendLE32(&out, UInt32(fileSize))
        out.append(contentsOf: [0, 0, 0, 0])                          // 保留位
        appendLE32(&out, UInt32(off))
        out.append(contentsOf: raw)
        return out
    }

    private static func appendLE32(_ d: inout Data, _ v: UInt32) {
        d.append(UInt8(v & 0xff)); d.append(UInt8((v >> 8) & 0xff))
        d.append(UInt8((v >> 16) & 0xff)); d.append(UInt8((v >> 24) & 0xff))
    }

    private static let crcTable: [UInt32] = {
        (0..<256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0..<8 { c = (c & 1) != 0 ? (0xedb88320 ^ (c >> 1)) : (c >> 1) }
            return c
        }
    }()

    static func crc32(_ data: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xffffffff
        for byte in data { c = crcTable[Int((c ^ UInt32(byte)) & 0xff)] ^ (c >> 8) }
        return c ^ 0xffffffff
    }
}
