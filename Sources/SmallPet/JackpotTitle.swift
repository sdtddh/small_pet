// JackpotTitle.swift —— 拉霸中大獎時，疊在流星雨上的日文大字「大当たり！！」。
//
// 一個字一個字砸下來，落定後一起輕輕跳動，背後有轉動的金色光芒。跟流星雨同時淡出。
// 開了「減少動態效果」時只有淡入。
import AppKit

@MainActor
enum JackpotTitle {
    static let text = "大当たり！！"
    static let subtitle = "おめでとう！"

    static func add(to root: CALayer, size: CGSize, reduceMotion: Bool) {
        let group = CALayer()
        group.position = CGPoint(x: size.width / 2, y: size.height * 0.62)
        root.addSublayer(group)

        let fontSize = min(size.height * 0.22, size.width * 0.8 / CGFloat(text.count))
        if !reduceMotion { addRays(to: group, radius: fontSize * 2.6) }

        // 用真正的字寬排，置中。全形「！」左右留白多，收窄一點。
        let letters = text.map { letter(String($0), size: fontSize) }
        let widths = text.map { $0 == "！" ? fontSize * 0.55 : fontSize * 1.08 }
        var x = -widths.reduce(0, +) / 2
        for (i, layer) in letters.enumerated() {
            layer.position = CGPoint(x: x + widths[i] / 2, y: 0)
            x += widths[i]
            group.addSublayer(layer)
            guard !reduceMotion else {
                layer.animate("opacity", [0, 1], at: 0.4, duration: 0.6)
                continue
            }
            let at = 0.35 + Double(i) * 0.12
            layer.animate("opacity", [0, 1], at: at, duration: 0.1)
            layer.animate("transform.scale", [3, 0.88, 1.06, 1], at: at, duration: 0.4, keyTimes: [0, 0.55, 0.8, 1], timing: .easeOut)
            layer.animate("transform.translation.y", [0, fontSize * 0.12, 0], at: 1.6 + Double(i) * 0.08, duration: 0.6,
                          timing: .easeInEaseOut, repeats: 5)
        }

        let small = letter(subtitle, size: fontSize * 0.3)
        small.position = CGPoint(x: 0, y: -fontSize * 0.88)
        group.addSublayer(small)
        small.animate("opacity", [0, 1], at: reduceMotion ? 0.4 : 1.3, duration: 0.4)
    }

    // 金色漸層、深紅外框、最外圈白邊。指定日文字型，「当」才是日文字形。
    private static func letter(_ string: String, size: CGFloat) -> CALayer {
        let font = NSFont(name: "HiraginoSans-W9", size: size) ?? NSFont(name: "HiraginoSans-W8", size: size)
            ?? .systemFont(ofSize: size, weight: .black)
        let body = NSAttributedString(string: string, attributes: [.font: font])
        let line = CTLineCreateWithAttributedString(body)
        let pad = size * 0.2
        let width = body.size().width, height = font.ascender - font.descender
        let image = NSImage(size: NSSize(width: ceil(width + pad * 2), height: ceil(height + pad * 2)), flipped: false) { rect in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.setLineJoin(.round)
            func draw(_ mode: CGTextDrawingMode, _ color: NSColor?, _ lineWidth: CGFloat) {
                c.setTextDrawingMode(mode)
                c.setLineWidth(lineWidth)
                if let color { c.setStrokeColor(color.cgColor) }
                c.textPosition = CGPoint(x: pad, y: pad - font.descender)
                CTLineDraw(line, c)
            }
            draw(.stroke, .white, size * 0.2)
            draw(.stroke, NSColor(srgbRed: 0.72, green: 0.05, blue: 0.12, alpha: 1), size * 0.12)
            draw(.clip, nil, 0)
            let colors = [NSColor(srgbRed: 1, green: 0.98, blue: 0.72, alpha: 1).cgColor,
                          NSColor(srgbRed: 1, green: 0.84, blue: 0.22, alpha: 1).cgColor,
                          NSColor(srgbRed: 1, green: 0.55, blue: 0.10, alpha: 1).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 0.5, 1]) {
                c.drawLinearGradient(gradient, start: CGPoint(x: 0, y: rect.maxY - pad), end: CGPoint(x: 0, y: pad),
                                     options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            return true
        }
        let layer = CALayer()
        layer.bounds = CGRect(origin: .zero, size: image.size)
        layer.contents = image.layerContents(forContentsScale: 2)
        return layer
    }

    // 從中心往外散的金色光芒，慢慢轉。
    private static func addRays(to group: CALayer, radius: CGFloat) {
        let path = CGMutablePath()
        for i in 0..<16 {
            let a = CGFloat(i) / 16 * 2 * .pi, half = CGFloat.pi / 40
            path.move(to: .zero)
            path.addLine(to: CGPoint(x: cos(a - half) * radius, y: sin(a - half) * radius))
            path.addLine(to: CGPoint(x: cos(a + half) * radius, y: sin(a + half) * radius))
            path.closeSubpath()
        }
        let mask = CAShapeLayer()
        mask.path = path
        mask.position = CGPoint(x: radius, y: radius)

        let glow = CAGradientLayer()   // 外圈淡掉
        glow.type = .radial
        glow.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        let gold = NSColor(srgbRed: 1, green: 0.86, blue: 0.4, alpha: 1)
        glow.colors = [gold.withAlphaComponent(0.6).cgColor, gold.withAlphaComponent(0).cgColor]
        glow.mask = mask
        group.addSublayer(glow)
        glow.animate("opacity", [0, 1], at: 1.0, duration: 0.5)
        glow.animate("transform.rotation.z", [0, CGFloat.pi / 3], at: 0, duration: MeteorShower.duration)
    }
}
