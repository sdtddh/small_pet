// Mount.swift —— 坐騎：清單、累積機率、收藏存檔，以及畫在她前後的兩個小視窗。
//
// 每個地下城一隻（id 跟地下城一樣），是那裡的王的 Q 版。機率的數字在 Dungeon.swift：
//   - 每挑戰一次（輸贏都算）下次的機率就高一點，到上限為止；打贏才抽。
//   - 挑戰到保底次數之後，下一次打贏一定拿到。
// 跟服裝、零食分開抽，不加戰鬥力。每個角色各自收集。
// 騎著出發，地下城的時間會縮短（timeCut，越難拿到的減越多）；出發時就決定，中途換坐騎不影響。
//
// 存在自己的檔案 mounts.json（其他角色 mounts-<角色>.json），不放進 save.json：
// 舊版 App 讀寫 save.json 時會丟掉不認識的欄位，分開放才不會被洗掉。
import AppKit

struct Mount: Identifiable {
    let id: String
    let name: String
    let lift: CGFloat   // 她騎著的時候視窗離地多高（產生器的 seat − 10）
    let timeCut: Double // 騎著出發，地下城時間減少的比例

    var timeCutText: String { "−\(Int((timeCut * 100).rounded()))%" }

    static let all: [Mount] = [
        Mount(id: "meadow", name: "噗噗史萊姆", lift: 24, timeCut: 0.10),
        Mount(id: "forest", name: "小樹鹿", lift: 38, timeCut: 0.15),
        Mount(id: "castle", name: "闇夜小馬", lift: 39, timeCut: 0.20),
        Mount(id: "temple", name: "星空幼龍", lift: 37, timeCut: 0.25),
        Mount(id: "volcano", name: "小火鳳", lift: 37, timeCut: 0.30),
    ]
    static func find(_ id: String) -> Mount? { all.first { $0.id == id } }

    // 騎著走路、跑步比較快。
    static let speed: CGFloat = 1.3
}

extension Dungeon {
    // 已經挑戰過 attempts 次之後，下一次打贏拿到坐騎的機率。
    func mountChance(attempts: Int) -> Double {
        if attempts + 1 >= mountPity { return 1 }
        return min(mountBase + mountStep * Double(attempts), mountCap)
    }
}

// MARK: - 收藏

@MainActor
final class Stable: ObservableObject {

    private struct State: Codable {
        var attempts: [String: Int] = [:]   // 地下城 id → 挑戰過幾次（輸贏都算，試打不算）
        var owned: [String] = []
        var riding: String?                 // 現在騎的（nil = 不騎）
    }

    @Published private var state = State()
    var onChange: (() -> Void)?
    private let saveURL: URL

    init() {
        saveURL = CharacterSave.url("mounts") { (saves: [State]) in
            var all = State()
            for s in saves {
                all.attempts.merge(s.attempts, uniquingKeysWith: +)
                for id in s.owned where !all.owned.contains(id) { all.owned.append(id) }
            }
            all.riding = saves.compactMap(\.riding).first
            return all
        }
        guard let data = try? Data(contentsOf: saveURL) else { return }
        if let saved = try? JSONDecoder().decode(State.self, from: data) {
            state = saved
        } else {
            // 讀不懂就先搬到旁邊，不要讓下次存檔蓋掉。
            let aside = saveURL.appendingPathExtension("broken-\(Int(Date().timeIntervalSince1970))")
            try? FileManager.default.moveItem(at: saveURL, to: aside)
            NSLog("坐騎存檔讀取失敗，已改名為 \(aside.lastPathComponent)")
        }
    }

    var riding: Mount? { state.riding.flatMap(Mount.find) }
    func owns(_ id: String) -> Bool { state.owned.contains(id) }
    func attempts(_ dungeon: Dungeon) -> Int { state.attempts[dungeon.id] ?? 0 }
    func chance(_ dungeon: Dungeon) -> Double { dungeon.mountChance(attempts: attempts(dungeon)) }

    // 冒險結束時呼叫一次：算一次挑戰，打贏的話抽坐騎。拿到新的就直接騎上去。roll 給測試用。
    func finishedRun(_ dungeon: Dungeon, won: Bool, roll: Double = .random(in: 0..<1)) -> Mount? {
        let chance = chance(dungeon)
        state.attempts[dungeon.id] = attempts(dungeon) + 1
        var found: Mount?
        if won, !owns(dungeon.id), roll < chance, let mount = Mount.find(dungeon.id) {
            state.owned.append(mount.id)
            state.riding = mount.id
            found = mount
        }
        save()
        return found
    }

    func ride(_ id: String?) {
        guard id == nil || owns(id!) else { return }
        state.riding = id
        save()
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: saveURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(state).write(to: saveURL, options: .atomic)
        } catch {
            NSLog("坐騎存檔失敗：\(error)")
        }
        onChange?()
    }
}

// MARK: - 圖

@MainActor
enum MountArt {
    static let size = NSSize(width: 176, height: 116)
    static let petX: CGFloat = 6                         // 她的視窗左邊在坐騎圖的哪裡（面向右時）
    static let bobs: [CGFloat] = [0, -1, 2, 0, 2, 0]     // 每一格身體上下晃多少，跟產生器的 mountPoses 一致
    private static var cache: [String: [CGImage]] = [:]

    // 一列 6 格：0、1 站著，2～5 走路。
    static func frames(_ id: String, _ layer: String) -> [CGImage] {
        let key = "mount_\(id)_\(layer)"
        if let cached = cache[key] { return cached }
        let strip = SpriteLibrary.propImage(key)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        let cell = (strip?.width ?? 0) / bobs.count
        let frames = (0..<bobs.count).compactMap { i in
            strip?.cropping(to: CGRect(x: i * cell, y: 0, width: cell, height: strip?.height ?? 0))
        }
        cache[key] = frames
        return frames
    }

    // 背包用的小圖：前後兩張疊起來的站姿。
    static func icon(_ id: String) -> NSImage {
        let layers = ["back", "front"].compactMap { frames(id, $0).first }
        return NSImage(size: size, flipped: false) { rect in
            for layer in layers { NSGraphicsContext.current?.cgContext.draw(layer, in: rect) }
            return true
        }
    }
}

// MARK: - 視窗

// 坐騎比她的視窗大，所以跟降落傘一樣另開透明視窗：一個在她後面、一個在她前面（蓋住她的腳）。
// 掛成她視窗的子視窗，移動時由系統一起搬，不會有前後差一格的抖動。不接收滑鼠。
@MainActor
final class MountWindows {

    private final class Layer: NSWindow {
        let image = CALayer()
        init() {
            super.init(contentRect: NSRect(origin: .zero, size: MountArt.size), styleMask: [.borderless], backing: .buffered, defer: false)
            isOpaque = false
            backgroundColor = .clear
            hasShadow = false
            level = .floating
            collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            isExcludedFromWindowsMenu = true
            ignoresMouseEvents = true
            let view = NSView(frame: NSRect(origin: .zero, size: MountArt.size))
            view.wantsLayer = true
            image.frame = view.bounds
            image.contentsGravity = .resizeAspect
            image.actions = ["contents": NSNull(), "transform": NSNull()]
            view.layer?.addSublayer(image)
            contentView = view
        }
    }

    private lazy var back = Layer()
    private lazy var front = Layer()
    private(set) var isShown = false
    private var shown: (id: String, frame: Int, left: Bool)?

    // 她的視窗擺好之後呼叫。
    func show(_ mount: Mount, frame: Int, facingLeft: Bool, on pet: NSWindow) {
        if shown == nil || shown! != (mount.id, frame, facingLeft) {
            shown = (mount.id, frame, facingLeft)
            for (window, layer) in [(back, "back"), (front, "front")] {
                let frames = MountArt.frames(mount.id, layer)
                window.image.contents = frames.isEmpty ? nil : frames[frame % frames.count]
                window.image.setAffineTransform(facingLeft ? CGAffineTransform(scaleX: -1, y: 1) : .identity)
            }
        }
        let x = facingLeft ? pet.frame.maxX + MountArt.petX - MountArt.size.width : pet.frame.minX - MountArt.petX
        let origin = NSPoint(x: x, y: pet.frame.minY - mount.lift)
        for window in [back, front] where window.frame.origin != origin { window.setFrameOrigin(origin) }
        guard !isShown else { return }
        isShown = true
        pet.addChildWindow(back, ordered: .below)
        pet.addChildWindow(front, ordered: .above)
    }

    func hide() {
        guard isShown else { return }
        isShown = false
        for window in [back, front] {
            window.parent?.removeChildWindow(window)
            window.orderOut(nil)
        }
    }
}
