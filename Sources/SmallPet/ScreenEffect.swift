// ScreenEffect.swift —— 全螢幕特效：⌥G 或選單「全螢幕特效」播放，再按一次就停。
//
// 特效畫在一個蓋住主螢幕的透明視窗上，不接收滑鼠、不搶焦點，播放時照樣可以打字和點東西。
// 視窗播放時才建立，播完就關掉，平常不佔資源。動畫全部交給 Core Animation，不用自己逐幀更新。
// macOS 開了「減少動態效果」時，每種特效都改用只有淡入淡出的版本。
import AppKit

// 有哪些特效。rawValue 會存進 UserDefaults，不要隨便改。
enum ScreenEffectKind: String, CaseIterable {
    case meteor, ultimate

    var title: String {
        switch self {
        case .meteor: "星空流星雨"
        case .ultimate: "角色必殺技"
        }
    }

    // ⌥G 播放的特效：上次從選單選的那個。
    private static let key = "screenEffect"
    static var selected: ScreenEffectKind {
        get { UserDefaults.standard.string(forKey: key).flatMap(Self.init) ?? .meteor }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
}

// 一個特效的內容：畫面加進 view 之後，回傳總長度和中途要做的事（例如換姿勢）。
struct ScreenEffectScene {
    struct Step {
        var at: Double   // 開始播放後幾秒
        var run: @MainActor () -> Void
    }
    var duration: Double
    var steps: [Step] = []
}

@MainActor
final class ScreenEffectPlayer {

    private var window: NSWindow?
    private var sequence: Task<Void, Never>?
    private static let fadeOut = 0.6

    var isPlaying: Bool { window != nil }

    // build：把圖層加進 view；第二個參數是「減少動態效果」有沒有打開。
    func play(level: NSWindow.Level, build: (NSView, Bool) -> ScreenEffectScene) {
        stop()
        guard let screen = NSScreen.main else { return }
        let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = level
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isExcludedFromWindowsMenu = true
        window.ignoresMouseEvents = true

        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        window.contentView = view
        let scene = build(view, NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        window.orderFrontRegardless()
        self.window = window

        let ending = ScreenEffectScene.Step(at: scene.duration - Self.fadeOut) { [weak self] in self?.stop() }
        let steps = (scene.steps + [ending]).sorted { $0.at < $1.at }
        sequence = Task { @MainActor in
            let start = CACurrentMediaTime()
            for step in steps {
                try? await Task.sleep(for: .seconds(max(0, step.at - (CACurrentMediaTime() - start))))
                if Task.isCancelled { return }
                step.run()
            }
        }
    }

    // 淡出後關掉視窗。播完、再按一次 ⌥G、按 ⌥F 藏起來都走這裡。
    func stop() {
        sequence?.cancel()
        sequence = nil
        guard let closing = window else { return }
        window = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = Self.fadeOut
            closing.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated { closing.close() }
        })
    }
}

// MARK: - 動畫小工具

extension CALayer {
    // 從現在起 delay 秒後開始的動畫；開始前停在第一個值，結束後停在最後一個值。
    func animate(_ keyPath: String, _ values: [Any], at delay: Double, duration: Double,
                 keyTimes: [NSNumber]? = nil, timing: CAMediaTimingFunctionName = .linear, repeats: Float = 1) {
        let a = CAKeyframeAnimation(keyPath: keyPath)
        a.values = values
        a.keyTimes = keyTimes
        a.beginTime = CACurrentMediaTime() + delay
        a.duration = duration
        a.repeatCount = repeats
        a.timingFunctions = Array(repeating: CAMediaTimingFunction(name: timing), count: max(1, values.count - 1))
        a.fillMode = .both
        a.isRemovedOnCompletion = false
        add(a, forKey: "\(keyPath)-\(delay)")
    }
}

// MARK: - 星空流星雨

enum MeteorShower {

    static let duration = 5.6

    @MainActor
    static func build(in view: NSView, reduceMotion: Bool) -> ScreenEffectScene {
        guard let root = view.layer else { return .init(duration: 0) }
        let size = view.bounds.size

        // 夜空：上面深、下面淡，底下的視窗還看得到。
        let sky = CAGradientLayer()
        sky.frame = view.bounds
        sky.colors = [NSColor(srgbRed: 0.02, green: 0.03, blue: 0.15, alpha: 0.88).cgColor,
                      NSColor(srgbRed: 0.10, green: 0.08, blue: 0.30, alpha: 0.72).cgColor,
                      NSColor(srgbRed: 0.28, green: 0.16, blue: 0.42, alpha: 0.45).cgColor]
        sky.startPoint = CGPoint(x: 0.5, y: 1)
        sky.endPoint = CGPoint(x: 0.5, y: 0)
        root.addSublayer(sky)
        sky.animate("opacity", [0, 1], at: 0, duration: 0.7, timing: .easeOut)

        addStars(to: root, size: size, twinkle: !reduceMotion)
        if !reduceMotion {
            for i in 0..<34 { addMeteor(to: root, size: size, index: i) }
        }
        return .init(duration: duration)
    }

    // 星星分成 4 組，每組一個圖層，各自慢慢變亮變暗（一顆一個圖層太浪費）。
    private static func addStars(to root: CALayer, size: CGSize, twinkle: Bool) {
        for group in 0..<4 {
            let path = CGMutablePath()
            for _ in 0..<45 {
                let r = CGFloat.random(in: 0.8...2.6)
                // 越靠近地面越少
                let y = size.height * (1 - pow(CGFloat.random(in: 0...1), 1.5) * 0.9)
                path.addEllipse(in: CGRect(x: .random(in: 0...size.width), y: y, width: r * 2, height: r * 2))
            }
            let stars = CAShapeLayer()
            stars.path = path
            stars.fillColor = [NSColor.white, .init(srgbRed: 0.8, green: 0.9, blue: 1, alpha: 1),
                               .init(srgbRed: 1, green: 0.93, blue: 0.78, alpha: 1), .white][group].cgColor
            root.addSublayer(stars)
            let fadeIn = 0.3 + Double(group) * 0.15
            stars.animate("opacity", [0, 0.9], at: fadeIn, duration: 0.6)
            if twinkle {
                stars.animate("opacity", [0.9, 0.35, 0.9], at: fadeIn + 0.6, duration: 1.3 + Double(group) * 0.3,
                              timing: .easeInEaseOut, repeats: 5)
            }
        }
    }

    // 一顆流星：從右上往左下飛。尾巴是一條漸層，頭是一團光。每 7 顆有一顆特別大、飛得比較慢。
    private static func addMeteor(to root: CALayer, size: CGSize, index: Int) {
        let big = index % 7 == 3
        let length = big ? CGFloat.random(in: 380...520) : .random(in: 130...280)
        let thickness: CGFloat = big ? 5 : .random(in: 1.5...3)
        let angle = CGFloat.pi * (1 + 0.19)
        let tint = [NSColor(srgbRed: 0.55, green: 0.85, blue: 1, alpha: 1),
                    NSColor(srgbRed: 0.80, green: 0.70, blue: 1, alpha: 1),
                    NSColor(srgbRed: 1, green: 0.88, blue: 0.65, alpha: 1)][index % 3]

        let meteor = CALayer()
        meteor.bounds = CGRect(x: 0, y: 0, width: length, height: thickness)
        meteor.anchorPoint = CGPoint(x: 1, y: 0.5)   // 以頭為準
        meteor.setAffineTransform(CGAffineTransform(rotationAngle: angle))
        meteor.opacity = 0

        let tail = CAGradientLayer()
        tail.frame = meteor.bounds
        tail.cornerRadius = thickness / 2
        tail.startPoint = CGPoint(x: 0, y: 0.5)
        tail.endPoint = CGPoint(x: 1, y: 0.5)
        tail.colors = [tint.withAlphaComponent(0).cgColor, tint.withAlphaComponent(0.6).cgColor, NSColor.white.cgColor]
        tail.locations = [0, 0.75, 1]
        meteor.addSublayer(tail)

        let r = thickness * 4
        let glow = CAGradientLayer()
        glow.type = .radial
        glow.frame = CGRect(x: length - r, y: thickness / 2 - r, width: r * 2, height: r * 2)
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        glow.colors = [NSColor.white.cgColor, tint.withAlphaComponent(0.45).cgColor, tint.withAlphaComponent(0).cgColor]
        glow.locations = [0, 0.3, 1]
        meteor.addSublayer(glow)
        root.addSublayer(meteor)

        let start = CGPoint(x: .random(in: size.width * 0.25...size.width * 1.25),
                            y: .random(in: size.height * 0.7...size.height * 1.1))
        let distance = size.width * .random(in: 0.5...0.8)
        let end = CGPoint(x: start.x + cos(angle) * distance, y: start.y + sin(angle) * distance)
        let flight = big ? Double.random(in: 1.3...1.6) : .random(in: 0.7...1.1)
        // 平均分散在 0.5～4 秒之間出發，再加一點隨機
        let delay = 0.5 + Double(index) / 34 * 3.3 + .random(in: 0...0.2)
        meteor.animate("position", [NSValue(point: start), NSValue(point: end)], at: delay, duration: flight)
        meteor.animate("opacity", [0, 1, 1, 0], at: delay, duration: flight, keyTimes: [0, 0.15, 0.65, 1])
    }
}
