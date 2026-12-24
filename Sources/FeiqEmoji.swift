// 飞秋(Windows)经典表情:96 个文本标记码 + 中文名,GIF 素材在 Resources/face/N.gif(序号=下标+1)
// 标记码与飞秋官方一致,发送时嵌正文,对方 Windows 飞秋显示原图;接收时把标记渲染为本地 GIF
import AppKit

enum FeiqEmoji {
    static let codes: [String] = [
        "/:)",
        "/:~",
        "/:*",
        "/:|",
        "/8-)",
        "/:<",
        "/:$",
        "/:X",
        "/:Z",
        "/:'(",
        "/:-|",
        "/:@",
        "/:P",
        "/:D",
        "/:O",
        "/<rotate>",
        "/:(",
        "/:+",
        "/:lenhan",
        "/:Q",
        "/:T",
        "/;P",
        "/;-D",
        "/;d",
        "/;o",
        "/:g",
        "/|-)",
        "/:!",
        "/:L",
        "/:>",
        "/;bin",
        "/:fw",
        "/;fd",
        "/:-S",
        "/;?",
        "/;x",
        "/;@",
        "/:8",
        "/;!",
        "/!!!",
        "/:xx",
        "/:bye",
        "/:csweat",
        "/:knose",
        "/:applause",
        "/:cdale",
        "/:huaixiao",
        "/:shake",
        "/:lhenhen",
        "/:rhenhen",
        "/:yawn",
        "/:snooty",
        "/:chagrin",
        "/:kcry",
        "/:yinxian",
        "/:qinqin",
        "/:xiaren",
        "/:kelin",
        "/:caidao",
        "/:xig",
        "/:bj",
        "/:basketball",
        "/:pingpong",
        "/:jump",
        "/:coffee",
        "/:eat",
        "/:pig",
        "/:rose",
        "/:fade",
        "/:kiss",
        "/:heart",
        "/:break",
        "/:cake",
        "/:shd",
        "/:bomb",
        "/:dao",
        "/:footb",
        "/:piaocon",
        "/:shit",
        "/:oh",
        "/:moon",
        "/:sun",
        "/;gift",
        "/:hug",
        "/:strong",
        "/;weak",
        "/:share",
        "/:shl",
        "/:baoquan",
        "/:cajole",
        "/:quantou",
        "/:chajin",
        "/:aini",
        "/:sayno",
        "/:sayok",
        "/:love",
    ]
    static let names: [String] = [
        "微笑",
        "撇嘴",
        "色",
        "发呆",
        "得意",
        "流泪",
        "害羞",
        "闭嘴",
        "困",
        "大哭",
        "尴尬",
        "发怒",
        "调皮",
        "龇牙",
        "惊讶",
        "转圈",
        "难过",
        "酷",
        "冷汗",
        "抓狂",
        "吐",
        "偷笑",
        "可爱",
        "白眼",
        "傲慢",
        "饥饿",
        "困",
        "惊恐",
        "冷汗",
        "憨笑",
        "大兵",
        "飞吻",
        "奋斗",
        "咒骂",
        "疑问",
        "嘘……",
        "晕",
        "折磨",
        "衰",
        "骷髅",
        "敲打",
        "再见",
        "擦汗",
        "抠鼻",
        "鼓掌",
        "糗大了",
        "坏笑",
        "发抖",
        "左哼哼",
        "右哼哼",
        "哈欠",
        "鄙视",
        "委屈",
        "快哭了",
        "阴险",
        "亲亲",
        "吓",
        "可怜",
        "菜刀",
        "西瓜",
        "啤酒",
        "篮球",
        "乒乓",
        "跳",
        "咖啡",
        "吃饭",
        "猪头",
        "玫瑰",
        "枯萎",
        "示爱",
        "爱心",
        "心碎",
        "蛋糕",
        "闪电",
        "炸弹",
        "匕首",
        "足球",
        "瓢虫",
        "大便",
        "怄火",
        "月亮",
        "太阳",
        "礼物",
        "拥抱",
        "点赞",
        "弱",
        "握手",
        "胜利",
        "抱拳",
        "勾引",
        "拳头",
        "差劲",
        "爱你",
        "no",
        "ok",
        "爱情",
    ]

    // GIF 图片缓存(首帧)
    private static var cache: [Int: NSImage] = [:]

    static func image(index: Int) -> NSImage? {
        if let img = cache[index] { return img }
        guard let url = Bundle.main.url(forResource: "\(index + 1)", withExtension: "gif", subdirectory: "face") ?? Bundle.main.url(forResource: "\(index + 1)", withExtension: "gif") else { return nil }
        guard let img = NSImage(contentsOf: url) else { return nil }
        // 统一高度 22px,等比缩放
        let h: CGFloat = 22
        if img.size.height > 0 {
            let w = img.size.width * (h / img.size.height)
            img.size = NSSize(width: w, height: h)
        }
        cache[index] = img
        return img
    }

    // 把正文里的表情标记替换为行内 GIF 富文本(附件占 1 个字符 UFFFC)
    static func attributed(_ text: String, base: [NSAttributedString.Key: Any]) -> NSAttributedString {
        let out = NSMutableAttributedString(string: text, attributes: base)
        for i in 0..<codes.count {
            let code = codes[i]
            var loc = 0
            while loc < out.length {
                let cur = out.string as NSString
                let r = cur.range(of: code, options: [], range: NSRange(location: loc, length: cur.length - loc))
                if r.location == NSNotFound { break }
                if let img = image(index: i) {
                    let attach = NSTextAttachment()
                    attach.attachmentCell = NSTextAttachmentCell(imageCell: img)
                    out.replaceCharacters(in: r, with: NSAttributedString(attachment: attach))
                    loc = r.location + 1   // 附件占 1 字符,跳过它继续找
                } else {
                    loc = r.location + r.length
                }
            }
        }
        return out
    }
}
