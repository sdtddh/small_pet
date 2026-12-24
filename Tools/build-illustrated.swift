// build-illustrated.swift —— 把 AI 生成的角色動作表（綠幕）做成插畫角色的 sprite sheet。
//
// 用法（在專案根目錄）：
//     swiftc -O Tools/build-illustrated.swift -o /tmp/build-illustrated
//     /tmp/build-illustrated art/kyaru_art.json [Resources 資料夾]
//
// 動作表：每列 4 格、純綠色 (#00FF00) 背景，由左到右、由上到下是第 0、1、2… 格，每格一張全身圖，不能超出格子。
// 設定檔（art/<角色>.json）：
//   id       角色資料夾名稱
//   noGreen  角色身上完全沒有綠色（眼睛也不是）就填 true：整張圖殘留的綠都去掉
//   sheets   動作表：file 圖檔（跟設定檔同一個資料夾）、head 兩耳尖的距離（像素，用來把每張表縮放成一樣大的頭；
//            不是貓耳的角色就填 82.5 ÷ 想要的縮放倍率）、rows 有幾列（沒寫是 2）
//   actions  每個動作：
//     sheet、frames  用哪張表的哪幾格（可以重複，重複就是停久一點）
//     x              身體中心在格子裡的 x（像素），會對到畫布中間
//     fps、loop      播放速度、要不要循環
//     bob            0 = 每格都腳踩地；1 = 完全照圖上的高低（跑步騰空）；中間值是折衷
//     lift、shift    整個動作往上 / 往右移幾點（坐在凳子上、躺在床上）
//     flip           左右翻轉
//     straps         降落傘的繩子：格號 → 兩隻手在格子裡的位置 [[x, y], [x, y]]（左、右；y 從上往下），一路畫到畫布頂端接上傘
//
// 每一格都直接用畫好的圖，只做等比例縮放和平移，不旋轉、不拉長壓扁（插畫一變形就很詭異）。
import AppKit

struct Config: Decodable {
    struct Sheet: Decodable { let file: String; let head: Double; let rows: Int? }
    struct Action: Decodable {
        let sheet: String; let frames: [Int]; let x: Double; let fps: Double
        let loop: Bool?; let bob: Double?; let lift: Double?; let shift: Double?; let flip: Bool?
        let straps: [String: [[Double]]]?
    }
    let id: String
    let noGreen: Bool?
    let sheets: [String: Sheet]
    let actions: [String: Action]
}

func fail(_ message: String) -> Never { print(message); exit(1) }

let args = CommandLine.arguments
guard args.count >= 2 else { fail("用法：build-illustrated <設定檔.json> [Resources]") }
let configURL = URL(fileURLWithPath: args[1])
let config = try! JSONDecoder().decode(Config.self, from: Data(contentsOf: configURL))
let resources = URL(fileURLWithPath: args.count > 2 ? args[2] : "Sources/SmallPet/Resources")
let outDir = resources.appendingPathComponent("characters/\(config.id)")
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let info = CGImageAlphaInfo.premultipliedLast.rawValue

// MARK: - 讀圖、去綠幕、切成一格一格

// 一格：image 是整個格子大小（位置照原圖），bottom 是最低的不透明像素離格子上緣多遠
struct Pose { let image: CGImage; let bottom: Int }

func loadSheet(_ url: URL, rows: Int) -> [Pose] {
    guard let srcImage = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        fail("讀不到 \(url.path)")
    }
    let W = srcImage.width, H = srcImage.height
    let src = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: space, bitmapInfo: info)!
    src.draw(srcImage, in: CGRect(x: 0, y: 0, width: W, height: H))
    let px = src.data!.bindMemory(to: UInt8.self, capacity: W * H * 4)   // 第 0 列是圖的最上面

    // 「多綠」：綠色比紅、藍多出多少。背景大約 200 以上；眼睛的綠色不到 100。
    func greenness(_ i: Int) -> Int { Int(px[i * 4 + 1]) - max(Int(px[i * 4]), Int(px[i * 4 + 2])) }

    var isBG = [Bool](repeating: false, count: W * H)
    for i in 0..<(W * H) where greenness(i) > 110 && px[i * 4 + 1] > 150 { isBG[i] = true }
    // 從確定的背景往外長：連著背景、還算綠的像素（壓縮後變暗的綠幕、頭髮縫隙）也算背景。
    // 眼睛的綠不跟背景相連，不會被吃掉。
    var grow = (0..<(W * H)).filter { isBG[$0] }
    while let i = grow.popLast() {
        let x = i % W, y = i / W
        for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
            let nx = x + dx, ny = y + dy
            guard nx >= 0, nx < W, ny >= 0, ny < H else { continue }
            let j = ny * W + nx
            if !isBG[j] && greenness(j) > 60 { isBG[j] = true; grow.append(j) }
        }
    }
    // 每個像素離背景多遠（8 方向，最多算到 6）
    var dist = [UInt8](repeating: 255, count: W * H)
    var queue = (0..<(W * H)).filter { isBG[$0] }
    for i in queue { dist[i] = 0 }
    var head = 0
    while head < queue.count {
        let i = queue[head]; head += 1
        let d = dist[i]
        guard d < 6 else { continue }
        let x = i % W, y = i / W
        for dy in -1...1 { for dx in -1...1 {
            let nx = x + dx, ny = y + dy
            guard nx >= 0, nx < W, ny >= 0, ny < H else { continue }
            let j = ny * W + nx
            if dist[j] > d + 1 { dist[j] = d + 1; queue.append(j) }
        } }
    }
    // 邊緣：離背景 2 像素內依綠的程度變半透明；6 像素內去掉反射到的綠色（despill）。
    // 眼睛離背景遠，不會被去色。
    var alpha = [UInt8](repeating: 255, count: W * H)
    for i in 0..<(W * H) {
        if isBG[i] { alpha[i] = 0; continue }
        // 白色的部分（尾巴尖端）染到的淡綠：不管離背景多遠都去掉。眼睛的紅、藍沒有這麼亮，不受影響。
        if min(px[i * 4], px[i * 4 + 2]) > 150, greenness(i) > 8 { px[i * 4 + 1] = max(px[i * 4], px[i * 4 + 2]) }
        guard dist[i] <= 6 || config.noGreen == true else { continue }
        let g = greenness(i)
        guard g > 12 else { continue }
        if dist[i] <= 2 { alpha[i] = UInt8(max(0, min(255, 255 - (g - 12) * 255 / 60))) }
        px[i * 4 + 1] = max(px[i * 4], px[i * 4 + 2])   // 綠色壓到跟紅 / 藍一樣
    }

    for i in 0..<(W * H) {   // 換成預乘 alpha
        let a = Int(alpha[i])
        for c in 0..<3 { px[i * 4 + c] = UInt8(Int(px[i * 4 + c]) * a / 255) }
        px[i * 4 + 3] = alpha[i]
    }
    let whole = src.makeImage()!
    let w = W / 4, h = H / rows
    return (0..<(4 * rows)).map { k in
        let x0 = (k % 4) * w, y0 = (k / 4) * h
        var bottom = 0
        for y in 0..<h { for x in 0..<w where alpha[(y0 + y) * W + x0 + x] > 128 {
            bottom = y
            if x == 0 || x == w - 1 { fail("\(url.lastPathComponent) 第 \(k) 格超出格子了") }
        } }
        return Pose(image: whole.cropping(to: CGRect(x: x0, y: y0, width: w, height: h))!, bottom: bottom)
    }
}

let sheets = config.sheets.mapValues { loadSheet(configURL.deletingLastPathComponent().appendingPathComponent($0.file), rows: $0.rows ?? 2) }

// MARK: - 組每一格

let cell = 224                  // 跟向量角色一樣：112 點畫布、2 倍解析度
let groundPx = 8.0              // 腳底離畫布底部 4 點
let headPx = 82.5               // 兩耳尖的距離；這個大小時站姿高約 94 點，舉手跳起來也不會超出畫布

let required = ["idle", "walk", "run", "jump", "sit", "sleep", "fall", "dragged", "dance", "parachute", "eat", "typing", "bed", "water", "attack"]
// 可有可無：站著吃檔案、吃資料夾、喝水。跟 eat 同時播，所以格數要一樣。
let extras = ["eat_paper", "eat_folder", "eat_drink"].filter { config.actions[$0] != nil }
for name in extras where config.actions[name]!.frames.count != config.actions["eat"]?.frames.count { fail("\(name) 的格數要跟 eat 一樣") }
for name in required where config.actions[name] == nil { fail("設定檔少了動作 \(name)") }

let order = required + extras

struct ActionInfo: Codable { let frames: Int; let fps: Double; let loop: Bool }
var start: [String: Int] = [:]
var actions: [String: ActionInfo] = [:]
var total = 0
for name in order {
    let a = config.actions[name]!
    start[name] = total
    actions[name] = ActionInfo(frames: a.frames.count, fps: a.fps, loop: a.loop ?? true)
    total += a.frames.count
}

let columns = 8
let rows = (total + columns - 1) / columns
let sheet = CGContext(data: nil, width: columns * cell, height: rows * cell, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)!
sheet.interpolationQuality = .high
for name in order {
    let a = config.actions[name]!
    guard let poses = sheets[a.sheet] else { fail("\(name)：沒有動作表 \(a.sheet)") }
    let scale = headPx / config.sheets[a.sheet]!.head
    let ground = a.frames.map { poses[$0].bottom }.max()!   // 這個動作裡最低的腳 = 地面
    for (i, k) in a.frames.enumerated() {
        let n = start[name]! + i, p = poses[k]
        // CG 的原點在左下：第 row 列在 sheet 上是從上面數下來
        let origin = CGPoint(x: Double(n % columns * cell), y: Double((rows - 1 - n / columns) * cell))
        let air = Double(ground - p.bottom) * (a.bob ?? 0) * scale
        let h = Double(p.image.height), w = Double(p.image.width)
        sheet.saveGState()
        sheet.clip(to: CGRect(origin: origin, size: CGSize(width: cell, height: cell)))
        let foot = CGPoint(x: origin.x + Double(cell) / 2 + (a.shift ?? 0) * 2, y: origin.y + groundPx + (a.lift ?? 0) * 2 + air)
        // 繩子先畫，手蓋在上面。頂端的位置、粗細、顏色要跟 generate-bunny.swift 的降落傘一致（strapTop：中線左右各 28 點）。
        for (hand, side) in zip(a.straps?[String(k)] ?? [], [-1.0, 1.0]) {
            sheet.move(to: CGPoint(x: foot.x + (hand[0] - a.x) * scale, y: foot.y + (Double(p.bottom) - hand[1]) * scale))
            sheet.addLine(to: CGPoint(x: origin.x + Double(cell) / 2 + side * 56, y: origin.y + Double(cell)))
            sheet.setStrokeColor(CGColor(srgbRed: 0x2B / 255.0, green: 0x22 / 255.0, blue: 0x30 / 255.0, alpha: 1))
            sheet.setLineWidth(2.6)
            sheet.strokePath()
        }
        sheet.translateBy(x: foot.x, y: foot.y)
        sheet.scaleBy(x: a.flip == true ? -scale : scale, y: scale)
        sheet.draw(p.image, in: CGRect(x: -a.x, y: -(h - 1 - Double(p.bottom)), width: w, height: h))
        sheet.restoreGState()
    }
}

let png = NSBitmapImageRep(cgImage: sheet.makeImage()!).representation(using: .png, properties: [:])!
try! png.write(to: outDir.appendingPathComponent("body.png"))
struct SheetInfo: Codable { let columns: Int; let cell: Int; let start: [String: Int] }
struct Canvas: Codable { let width: Double; let height: Double }
struct OutManifest: Codable {
    let canvas: Canvas; let actions: [String: ActionInfo]; let sheet: SheetInfo; let illustrated: Bool; let backFrames: [String: [Int]]
}
let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
try! enc.encode(OutManifest(canvas: Canvas(width: 112, height: 112), actions: actions,
                            sheet: SheetInfo(columns: columns, cell: cell, start: start), illustrated: true, backFrames: [:]))
    .write(to: outDir.appendingPathComponent("manifest.json"))
print("已產生 \(total) 格，放在 \(outDir.path)")
