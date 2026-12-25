import Foundation
import CoreText

enum Host {
    static let signature = "@我就是老任"

    // Only rewrite known speaker labels. Names spoken in the quote are content.
    static func name(_ label: String) -> String {
        let key = label.trimmingCharacters(in:CharacterSet(charactersIn:"@＠ "))
            .replacingOccurrences(of:" ",with:"").lowercased()
        if ["主持人","主持","主播","host","老任","我就是老任","主持人老任","老任主持人",
            "主持人（老任）","老任（主持人）","主持人(老任)","老任(主持人)"].contains(key) {
            return signature
        }
        return label
    }

    static func defaultName(for cues: [Cue]) -> String? {
        // A named sidecar carries its own speaker turns. Never attribute a
        // guest's speech to the host just because a badge appeared on screen.
        cues.contains { $0.speaker != nil } ? nil : signature
    }
}

enum SubtitleFont: String, CaseIterable {
    case alibaba, hand, pingfang

    var title: String {
        switch self {
        case .alibaba: return "阿里巴巴普惠 Medium"
        case .hand: return "手札体"
        case .pingfang: return "苹方 Medium"
        }
    }

    var postScript: String {
        switch self {
        case .alibaba: return "AlibabaPuHuiTi_3_65_Medium"
        case .hand: return "HannotateSC-W5"
        case .pingfang: return "PingFangSC-Medium"
        }
    }

    static func parse(_ value: String) throws -> Self {
        let term = value.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        guard let option = allCases.first(where: {
            [$0.rawValue,$0.title.lowercased(),$0.postScript.lowercased()].contains(term)
        }) else { throw Problem("字幕字体应为 alibaba、hand 或 pingfang。") }
        return option
    }

    // Load the verified face directly. No font installation, system preference
    // changes or network requests. Keep command-line tests usable from source.
    private static let medium: CTFont? = {
        let asset = "AlibabaPuHuiTi-3-65-Medium"
        let url: URL
        if Bundle.main.bundleURL.pathExtension == "app" {
            guard let file = Bundle.main.url(forResource:asset,withExtension:"ttf") else { return nil }
            url = file
        } else {
            url = URL(fileURLWithPath:"Resources/\(asset).ttf")
        }
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              let desc = descriptors.first else { return nil }
        let font = CTFontCreateWithFontDescriptor(desc,36,nil)
        guard CTFontCopyPostScriptName(font) as String == SubtitleFont.alibaba.postScript else { return nil }
        return font
    }()

    func face(size: CGFloat) throws -> CTFont {
        let font: CTFont
        if self == .alibaba {
            guard let base = Self.medium else { throw Problem("应用缺少阿里巴巴普惠 Medium 字体文件，请重新构建应用。") }
            font = CTFontCreateCopyWithAttributes(base,size,nil,nil)
        } else {
            font = CTFontCreateWithName(postScript as CFString,size,nil)
        }
        guard CTFontCopyPostScriptName(font) as String == postScript else {
            throw Problem("未找到\(title)，请切换字幕字体。")
        }
        return font
    }
}
