// build-bosses.swift —— 把 AI 生成的 boss 圖（洋紅色背景）切成插畫風的道具圖。
// 經典風的 boss 由 generate-bunny.swift 畫（boss_<地下城>_*.png），兩套並存，跟著畫風切換。
//
// 用法（在專案根目錄）：
//     swiftc -O Tools/build-bosses.swift -o /tmp/build-bosses
//     /tmp/build-bosses art/bosses_sheet.png [輸出資料夾]
//
// 圖：5 欄（草原、森林、城堡、星空神殿、火山）× 3 列（待機 1、待機 2、被打），純洋紅 (#FF00FF) 背景，全部面向左。
// 背景用洋紅色是因為史萊姆和樹精是綠的。每隻的三張圖用同一個縮放比例，換圖時才不會忽大忽小。
// 輸出 boss_<地下城>_art_{idle_0,idle_1,hit}.png：300×260 像素，畫成 150×130 點（見 BossWindow.swift）。
import AppKit

func fail(_ message: String) -> Never { print(message); exit(1) }

let args = CommandLine.arguments
guard args.count >= 2 else { fail("用法：build-bosses <圖檔> [輸出資料夾]") }
let outDir = URL(fileURLWithPath: args.count > 2 ? args[2] : "Sources/SmallPet/Resources/props")
let bosses = ["meadow", "forest", "castle", "temple", "volcano"]
let poses = ["idle_0", "idle_1", "hit"]
let canvas = (w: 300, h: 260), margin = 4

guard let image = NSImage(contentsOfFile: args[1])?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { fail("讀不到 \(args[1])") }
let W = image.width, H = image.height
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let info = CGImageAlphaInfo.premultipliedLast.rawValue
let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: space, bitmapInfo: info)!
ctx.draw(image, in: CGRect(x: 0, y: 0, width: W, height: H))
let px = ctx.data!.bindMemory(to: UInt8.self, capacity: W * H * 4)   // 第 0 列是圖的最上面

// MARK: - 去背

// 「多洋紅」：紅、藍比綠多出多少。背景大約 250；星空神龍的深紫不到 100。
func magenta(_ i: Int) -> Int { min(Int(px[i * 4]), Int(px[i * 4 + 2])) - Int(px[i * 4 + 1]) }
func neighbors(_ i: Int) -> [Int] {
    let x = i % W, y = i / W
    return [x > 0 ? i - 1 : -1, x < W - 1 ? i + 1 : -1, y > 0 ? i - W : -1, y < H - 1 ? i + W : -1].filter { $0 >= 0 }
}
// 離背景幾個像素（0 = 背景，最多算到 4）
var dist = [Int](repeating: 9, count: W * H)
// 只有星空神龍身上真的有紫色；其他幾隻的偏洋紅都是背景（手和劍、尾巴之間的小縫隙），離背景多遠都要去掉。
func isDragon(_ i: Int) -> Bool { (i % W) * 5 / W == 3 }
var queue = (0..<(W * H)).filter { magenta($0) > 200 }
for i in queue { dist[i] = 0 }
var next = 0
while next < queue.count {
    let i = queue[next]; next += 1
    guard dist[i] < 4 else { continue }
    for j in neighbors(i) where dist[j] > dist[i] + 1 { dist[j] = dist[i] + 1; queue.append(j) }
}
// 邊緣是「boss 的顏色 + 背景的洋紅」混在一起：依洋紅的程度變半透明，再把洋紅的部分扣掉。
for i in 0..<(W * H) {
    var a = 1.0
    let m = Double(magenta(i))
    if dist[i] == 0 { a = 0 } else if dist[i] <= 4 ? m > 8 : m > 45 && !isDragon(i) { a = max(0, 1 - m / 245) }
    if a < 0.08 { a = 0 }
    for c in 0..<3 {   // 預乘 alpha：原本的顏色減掉背景的份
        let v = Double(px[i * 4 + c]) - (c == 1 ? 0 : 255 * (1 - a))
        px[i * 4 + c] = UInt8(max(0, min(255 * a, v)))
    }
    px[i * 4 + 3] = UInt8((a * 255).rounded())
}
guard let whole = ctx.makeImage() else { fail("去背失敗") }

// MARK: - 切格子、縮放、存檔

struct Box { var x0 = Int.max, y0 = Int.max, x1 = -1, y1 = -1 }
for (col, boss) in bosses.enumerated() {
    let left = W * col / 5, right = W * (col + 1) / 5
    var boxes: [Box] = []
    for row in 0..<3 {
        var b = Box()
        for y in (H * row / 3)..<(H * (row + 1) / 3) { for x in left..<right where px[(y * W + x) * 4 + 3] > 100 {
            b.x0 = min(b.x0, x); b.x1 = max(b.x1, x); b.y0 = min(b.y0, y); b.y1 = max(b.y1, y)
        } }
        guard b.x1 >= 0 else { fail("\(boss) 第 \(row) 列是空的") }
        if b.x0 == left || b.x1 == right - 1 || b.y0 == H * row / 3 || b.y1 == H * (row + 1) / 3 - 1 { fail("\(boss) \(poses[row]) 超出格子了") }
        boxes.append(b)
    }
    // 三張一起看：左右照格子裡的位置，上下都踩在地上
    let x0 = boxes.map(\.x0).min()!, x1 = boxes.map(\.x1).max()! + 1
    let tall = boxes.map { $0.y1 - $0.y0 + 1 }.max()!
    let scale = min(Double(canvas.w - margin * 2) / Double(x1 - x0), Double(canvas.h - margin * 2) / Double(tall))
    print(boss, String(format: "縮放 %.2f", scale), boxes.enumerated().map { "高 \($1.y1 - $1.y0 + 1) 底 \($1.y1 - H * $0 / 3)" })
    for (row, b) in boxes.enumerated() {
        let out = CGContext(data: nil, width: canvas.w, height: canvas.h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)!
        out.interpolationQuality = .high
        let crop = CGRect(x: x0 - 2, y: b.y0 - 2, width: x1 - x0 + 4, height: b.y1 - b.y0 + 5)
            .intersection(CGRect(x: left, y: H * row / 3, width: right - left, height: H * (row + 1) / 3 - H * row / 3))
        let dx = (Double(canvas.w) - Double(x1 - x0) * scale) / 2 + (Double(crop.minX) - Double(x0)) * scale
        let dy = Double(margin) - (Double(crop.maxY) - Double(b.y1 + 1)) * scale
        out.draw(whole.cropping(to: crop)!, in: CGRect(x: dx, y: dy, width: crop.width * scale, height: crop.height * scale))
        let png = NSBitmapImageRep(cgImage: out.makeImage()!).representation(using: .png, properties: [:])!
        try! png.write(to: outDir.appendingPathComponent("boss_\(boss)_art_\(poses[row]).png"))
    }
}
