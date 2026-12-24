// UltimateEffect.swift —— 角色必殺技：她的大圖從左邊滑入、招式名從右邊飛入，接著斬擊和角色專屬的光效。
//
// 用的是她現在的髮型、衣服和作戰武器。每個角色的招式名、顏色、光效在 UltimateStyle.of(_:)，
// 新增角色沒有寫的話用預設招式。
import AppKit

struct UltimateStyle {
    enum Burst { case crystals, soundWaves, magicCircle }

    var name: String        // 招式名
    var main: NSColor       // 主色：色帶、文字外框
    var light: NSColor      // 亮色：斬擊、光效
    var burst: Burst

    static func of(_ character: String) -> UltimateStyle {
        switch character {
        case "rim", "rim_art":
            .init(name: "終章共鳴", main: rgb(0x2B2FA8), light: rgb(0x8FA8FF), burst: .soundWaves)
        case "kyaru", "kyaru_art":
            .init(name: "翠雷喵喵爆", main: rgb(0x4B2A7A), light: rgb(0x9BF25A), burst: .magicCircle)
        case "amiya", "amiya_art":
            .init(name: "蒼晶連斬", main: rgb(0x0E4A6E), light: rgb(0x6FE3FF), burst: .crystals)
        default:
            .init(name: "全力一擊", main: rgb(0x7A2A3A), light: rgb(0xFFD37A), burst: .crystals)
        }
    }

    private static func rgb(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

enum UltimateEffect {

    static let duration = 4.2
    private static let slashAt = 1.7   // 砍下去的時間

    // pet：已經穿好衣服的大張 PetView（見 AppDelegate.playScreenEffect）。
    @MainActor
    static func build(in view: NSView, pet: PetView, characterName: String, style: UltimateStyle,
                      reduceMotion: Bool) -> ScreenEffectScene {
        let size = view.bounds.size
        // 三層：背景（暗幕、色帶、光效、斬擊）→ 她 → 招式名。斬擊放在後面，才不會蓋住臉和字
        let back = addPane(to: view), stage = addPane(to: view), front = addPane(to: view)

        let dim = CALayer()
        dim.frame = view.bounds
        dim.backgroundColor = NSColor.black.withAlphaComponent(0.6).cgColor
        back.addSublayer(dim)
        dim.animate("opacity", [0, 1], at: 0, duration: 0.3)

        addBand(to: back, size: size, style: style, still: reduceMotion)
        let center = CGPoint(x: size.width * 0.64, y: size.height * 0.5)
        if !reduceMotion {
            switch style.burst {
            case .crystals: addCrystals(to: back, at: center, size: size, style: style)
            case .soundWaves: addSoundWaves(to: back, at: center, size: size, style: style)
            case .magicCircle: addMagicCircle(to: back, at: center, size: size, style: style)
            }
        }

        addSlashes(to: back, at: center, size: size, style: style, still: reduceMotion)

        // 她：從左邊衝進來，停住後慢慢往前移，砍的時候往前一撲
        pet.setFrameOrigin(NSPoint(x: size.width * 0.21 - pet.frame.width / 2, y: size.height * 0.5 - pet.frame.height * 0.48))
        view.subviews[1].addSubview(pet)
        pet.show(.attack, frame: 0)
        // 揮武器的殘影會畫到畫布右緣，放大後看得出被切掉：讓最右邊淡出
        let fade = CAGradientLayer()
        fade.frame = pet.bounds
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        fade.colors = [NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        fade.locations = [0, 0.93, 1]
        pet.layer?.mask = fade
        if reduceMotion {
            stage.animate("opacity", [0, 1], at: 0.2, duration: 0.5)
        } else {
            stage.animate("transform.translation.x", [-size.width * 0.6, 0, 26, 90, 100], at: 0.2, duration: duration - 0.2,
                          keyTimes: [0, 0.09, 0.375, 0.40, 1], timing: .easeOut)
        }

        addTitle(to: front, size: size, style: style, characterName: characterName, still: reduceMotion)

        // 揮武器的 6 格：0～2 舉起來，第 3 格砍中
        let frames: [(Double, Int)] = reduceMotion
            ? [(slashAt, 3)]
            : [(slashAt - 0.24, 1), (slashAt - 0.12, 2), (slashAt, 3), (slashAt + 0.2, 4), (slashAt + 0.6, 5)]
        return .init(duration: duration, steps: frames.map { at, frame in
            .init(at: at) { pet.show(.attack, frame: frame) }
        })
    }

    @MainActor
    private static func addPane(to view: NSView) -> CALayer {
        let pane = NSView(frame: view.bounds)
        pane.wantsLayer = true
        view.addSubview(pane)
        return pane.layer!
    }

    // MARK: - 背景

    // 斜斜橫過螢幕的色帶，上面有往左跑的速度線。
    private static func addBand(to root: CALayer, size: CGSize, style: UltimateStyle, still: Bool) {
        let height = size.height * 0.5
        let band = CALayer()
        band.bounds = CGRect(x: 0, y: 0, width: size.width * 1.3, height: height)
        band.position = CGPoint(x: size.width / 2, y: size.height / 2)
        band.setAffineTransform(CGAffineTransform(rotationAngle: 0.07))
        band.masksToBounds = true

        let fill = CAGradientLayer()
        fill.frame = band.bounds
        fill.startPoint = CGPoint(x: 0, y: 0.5)
        fill.endPoint = CGPoint(x: 1, y: 0.5)
        fill.colors = [style.light.withAlphaComponent(0.85).cgColor, style.main.withAlphaComponent(0.92).cgColor,
                       style.main.withAlphaComponent(0.75).cgColor]
        fill.locations = [0, 0.45, 1]
        band.addSublayer(fill)
        for y in [0, height - 6] {
            let edge = CALayer()
            edge.frame = CGRect(x: 0, y: y, width: band.bounds.width, height: 6)
            edge.backgroundColor = NSColor.white.cgColor
            band.addSublayer(edge)
        }
        if !still {
            for _ in 0..<26 {
                let line = CALayer()
                let w = CGFloat.random(in: 200...600)
                line.bounds = CGRect(x: 0, y: 0, width: w, height: .random(in: 1.5...5))
                line.backgroundColor = NSColor.white.withAlphaComponent(.random(in: 0.12...0.4)).cgColor
                band.addSublayer(line)
                let y = CGFloat.random(in: 12...height - 12)
                line.animate("position", [NSValue(point: CGPoint(x: band.bounds.width + w, y: y)), NSValue(point: CGPoint(x: -w, y: y))],
                             at: .random(in: 0...0.7), duration: .random(in: 0.5...0.9), repeats: 8)
            }
        }
        root.addSublayer(band)
        if still {
            band.animate("opacity", [0, 1], at: 0.1, duration: 0.5)
        } else {
            band.animate("bounds.size.height", [0, height], at: 0.05, duration: 0.25, timing: .easeOut)
        }
    }

    // 阿米婭：晶體碎片往四周飛散。
    private static func addCrystals(to root: CALayer, at center: CGPoint, size: CGSize, style: UltimateStyle) {
        for i in 0..<36 {
            let w = CGFloat.random(in: 12...38), h = w * .random(in: 1.8...3)
            let path = CGMutablePath()
            path.addLines(between: [CGPoint(x: 0, y: h / 2), CGPoint(x: w / 2, y: h * 0.15),
                                    CGPoint(x: 0, y: -h / 2), CGPoint(x: -w / 2, y: h * 0.15)])
            path.closeSubpath()
            let shard = CAShapeLayer()
            shard.path = path
            shard.fillColor = (i % 3 == 0 ? NSColor(white: 0.08, alpha: 0.95) : style.light.withAlphaComponent(0.85)).cgColor
            shard.strokeColor = NSColor.white.cgColor
            shard.lineWidth = 1.5
            shard.opacity = 0
            root.addSublayer(shard)

            let angle = Double(i) / 36 * 2 * .pi + .random(in: -0.1...0.1)
            let distance = size.width * .random(in: 0.18...0.55)
            let end = CGPoint(x: center.x + cos(angle) * distance, y: center.y + sin(angle) * distance)
            let at = slashAt + .random(in: 0...0.25)
            shard.animate("position", [NSValue(point: center), NSValue(point: end)], at: at, duration: 1.9, timing: .easeOut)
            shard.animate("transform.rotation.z", [angle, angle + .random(in: -3...3)], at: at, duration: 1.9, timing: .easeOut)
            shard.animate("opacity", [0, 1, 1, 0], at: at, duration: 1.9, keyTimes: [0, 0.05, 0.6, 1])
        }
    }

    // 理芽：聲波一圈圈擴散，音符飄上來。
    private static func addSoundWaves(to root: CALayer, at center: CGPoint, size: CGSize, style: UltimateStyle) {
        let r = size.width * 0.5
        for i in 0..<7 {
            let ring = circle(radius: r, color: i % 2 == 0 ? style.light : .white, width: i % 2 == 0 ? 14 : 5)
            ring.position = center
            ring.opacity = 0
            root.addSublayer(ring)
            let at = slashAt + Double(i) * 0.17
            ring.animate("transform.scale", [0.02, 1.1], at: at, duration: 1.3, timing: .easeOut)
            ring.animate("opacity", [0, 0.9, 0], at: at, duration: 1.3, keyTimes: [0, 0.1, 1])
        }
        for i in 0..<22 {
            let fontSize = CGFloat.random(in: 44...96)
            let note = text(["♪", "♫", "♬", "♩"][i % 4], size: fontSize, fill: i % 2 == 0 ? .white : style.light, stroke: style.main)
            note.opacity = 0
            root.addSublayer(note)
            let x = size.width * .random(in: 0.38...0.98), y = size.height * .random(in: 0.05...0.6)
            let at = slashAt + .random(in: 0...0.8)
            note.animate("position", [NSValue(point: CGPoint(x: x, y: y)), NSValue(point: CGPoint(x: x + 30, y: y + size.height * 0.2)),
                                      NSValue(point: CGPoint(x: x - 10, y: y + size.height * 0.4))], at: at, duration: 1.7)
            note.animate("opacity", [0, 1, 1, 0], at: at, duration: 1.7, keyTimes: [0, 0.15, 0.6, 1])
        }
    }

    // 凱留：魔法陣轉出來，砍下去時落下閃電。
    private static func addMagicCircle(to root: CALayer, at center: CGPoint, size: CGSize, style: UltimateStyle) {
        let r = size.height * 0.42
        let magic = CALayer()
        magic.position = center
        for (scale, width) in [(1.0, 6.0), (0.9, 2.5), (0.52, 4.0)] as [(CGFloat, CGFloat)] {
            magic.addSublayer(circle(radius: r * scale, color: style.light, width: width))
        }
        for turn in [0.0, Double.pi / 3] {   // 兩個三角形疊成六芒星
            let path = CGMutablePath()
            path.addLines(between: (0..<3).map { i in
                let a = turn + Double(i) * 2 * .pi / 3 + .pi / 2
                return CGPoint(x: cos(a) * r * 0.9, y: sin(a) * r * 0.9)
            })
            path.closeSubpath()
            magic.addSublayer(line(path, color: style.light, width: 4))
        }
        for i in 0..<12 {
            let a = Double(i) * .pi / 6
            let dot = CAShapeLayer()
            dot.path = CGPath(ellipseIn: CGRect(x: cos(a) * r * 0.95 - 6, y: sin(a) * r * 0.95 - 6, width: 12, height: 12), transform: nil)
            dot.fillColor = NSColor.white.cgColor
            magic.addSublayer(dot)
        }
        root.addSublayer(magic)
        magic.animate("transform.rotation.z", [0, Double.pi * 1.2], at: 0.5, duration: duration - 0.5)
        magic.animate("transform.scale", [0.01, 1, 1, 1.25], at: 0.5, duration: duration - 0.5, keyTimes: [0, 0.12, 0.33, 1], timing: .easeOut)
        magic.animate("opacity", [0, 0.95], at: 0.5, duration: 0.3)

        for i in 0..<7 {
            let x: CGFloat = size.width * (0.42 + 0.085 * CGFloat(i)) + CGFloat.random(in: -20...20)
            let bottom = size.height * .random(in: 0.05...0.3)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: x + 60, y: size.height + 10))
            let joints = 8
            for j in 1...joints {
                let k = CGFloat(j) / CGFloat(joints)
                path.addLine(to: CGPoint(x: x + 60 * (1 - k) + (j % 2 == 0 ? -1 : 1) * .random(in: 14...42),
                                         y: size.height + (bottom - size.height) * k))
            }
            for (color, width) in [(style.light.withAlphaComponent(0.45), 20.0), (style.light, 9.0), (NSColor.white, 3.5)] {
                let bolt = line(path, color: color, width: width)
                root.addSublayer(bolt)
                let at = slashAt + Double((i * 3) % 7) * 0.12
                // 只亮一次再慢慢變暗，不閃爍
                bolt.animate("strokeEnd", [0, 1], at: at, duration: 0.12)
                bolt.animate("opacity", [1, 1, 0], at: at, duration: 1.1, keyTimes: [0, 0.35, 1])
            }
        }
    }

    // 斬擊：細長的梭形光刃，一刀一刀劃過。
    private static func addSlashes(to root: CALayer, at center: CGPoint, size: CGSize, style: UltimateStyle, still: Bool) {
        let angles: [Double] = still ? [0.45] : [0.45, -0.55, 0.08]
        for (i, angle) in angles.enumerated() {
            let length = size.width * 1.1
            let slash = CALayer()
            slash.position = center
            slash.setAffineTransform(CGAffineTransform(rotationAngle: angle))
            for (width, color) in [(46.0, style.light.withAlphaComponent(0.55)), (18.0, NSColor.white)] {
                let path = CGMutablePath()
                path.move(to: CGPoint(x: -length / 2, y: 0))
                path.addQuadCurve(to: CGPoint(x: length / 2, y: 0), control: CGPoint(x: 0, y: width))
                path.addQuadCurve(to: CGPoint(x: -length / 2, y: 0), control: CGPoint(x: 0, y: -width))
                let blade = CAShapeLayer()
                blade.path = path
                blade.fillColor = color.cgColor
                slash.addSublayer(blade)
            }
            slash.opacity = 0
            root.addSublayer(slash)
            let at = slashAt + Double(i) * 0.16
            if still {
                slash.animate("opacity", [0, 0.8, 0], at: at, duration: 1.6)
            } else {
                slash.animate("transform.scale.x", [0.02, 1], at: at, duration: 0.14, timing: .easeOut)
                slash.animate("transform.scale.y", [1, 1, 0.05], at: at, duration: 0.8, keyTimes: [0, 0.3, 1])
                slash.animate("opacity", [0, 1, 1, 0], at: at, duration: 0.8, keyTimes: [0, 0.05, 0.5, 1])
            }
        }
    }

    // MARK: - 招式名

    // 從右邊飛進來，停在色帶上直到結束。字多的話縮小，不要壓到她。
    private static func addTitle(to root: CALayer, size: CGSize, style: UltimateStyle, characterName: String, still: Bool) {
        let title = text(style.name, size: min(size.height * 0.15, size.width * 0.42 / CGFloat(max(style.name.count, 1))), fill: .white, stroke: style.main)
        let label = text(characterName, size: size.height * 0.042, fill: style.light, stroke: style.main)
        let group = CALayer()
        group.position = CGPoint(x: size.width * 0.7, y: size.height * 0.5)
        group.setAffineTransform(CGAffineTransform(rotationAngle: 0.07))
        label.position = CGPoint(x: -title.bounds.width / 2 + label.bounds.width / 2, y: title.bounds.height * 0.62)
        group.addSublayer(title)
        group.addSublayer(label)
        root.addSublayer(group)
        if still {
            group.animate("opacity", [0, 1], at: 0.5, duration: 0.5)
        } else {
            group.animate("transform.translation.x", [size.width * 0.8, 0, -24], at: 0.55, duration: duration - 0.55,
                          keyTimes: [0, 0.08, 1], timing: .easeOut)
        }
    }

    // MARK: - 畫圖小工具

    private static func circle(radius r: CGFloat, color: NSColor, width: CGFloat) -> CAShapeLayer {
        line(CGPath(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2), transform: nil), color: color, width: width)
    }

    private static func line(_ path: CGPath, color: NSColor, width: CGFloat) -> CAShapeLayer {
        let l = CAShapeLayer()
        l.path = path
        l.fillColor = nil
        l.strokeColor = color.cgColor
        l.lineWidth = width
        l.lineJoin = .round
        return l
    }

    // 有外框的粗體字，畫成一張圖。外框先畫、字再蓋上去，筆畫才不會被外框吃掉。
    private static func text(_ string: String, size: CGFloat, fill: NSColor, stroke: NSColor) -> CALayer {
        let font = NSFont.systemFont(ofSize: size, weight: .black)
        let outline = NSAttributedString(string: string, attributes: [.font: font, .strokeColor: stroke, .strokeWidth: 16])
        let body = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: fill])
        let pad = size * 0.12
        let box = body.size()
        let image = NSImage(size: NSSize(width: ceil(box.width + pad * 2), height: ceil(box.height + pad * 2)), flipped: false) { _ in
            outline.draw(at: NSPoint(x: pad, y: pad))
            body.draw(at: NSPoint(x: pad, y: pad))
            return true
        }
        let l = CALayer()
        l.bounds = CGRect(origin: .zero, size: image.size)
        l.contents = image.layerContents(forContentsScale: 2)
        return l
    }
}
