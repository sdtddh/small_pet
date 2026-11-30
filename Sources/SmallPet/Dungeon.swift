// Dungeon.swift —— 地下城的資料與規則。
//
// 她出門 minutes 分鐘，回來時抽三次：
//   1. 成功 / 失敗：依「戰鬥力 ÷ 建議戰鬥力」決定成功率（successChance）。
//   2. 成功的話，新服裝 / 零食：新服裝的機率是 outfitChance；這個地下城的服裝都拿到了就一定是零食。
//   3. 抽到新服裝的話，從還沒拿到的服裝裡平均抽一件（不會抽到已經有的）。
import Foundation

struct Dungeon: Identifiable {
    let id: String
    let name: String
    let recommendedPower: Int
    let minutes: Double
    let loot: [String]          // 會掉的服裝 id
    let outfitChance: Double    // 成功後拿到新服裝（而不是零食）的機率
    let bossName: String        // 冒險時她在桌面上砍的 boss（圖在 Resources/props/boss_<id>_*.png）

    // outfitChance 沿用舊版「服裝格數 ÷ 總格數」的比例：第一次抽的機率不變，但拿越多不會越難拿到新的。
    static let all: [Dungeon] = [
        Dungeon(id: "meadow", name: "草原", recommendedPower: 15, minutes: 10,
                loot: ["straw_hat", "balloon", "bell_collar", "lollipop"], outfitChance: 0.8, bossName: "草原史萊姆王"),
        Dungeon(id: "forest", name: "森林", recommendedPower: 40, minutes: 30,
                loot: ["witch_hat", "cape", "goggles", "backpack", "umbrella"], outfitChance: 5.0 / 6, bossName: "古樹樹精"),
        Dungeon(id: "castle", name: "城堡", recommendedPower: 80, minutes: 60,
                loot: ["crown", "ribbon", "wings", "sword"], outfitChance: 0.8, bossName: "黑暗騎士"),
        // 最高難度：成功也只有 1/4 機會掉 VIP 翅膀，其他是零食。
        Dungeon(id: "temple", name: "星空神殿", recommendedPower: 150, minutes: 120,
                loot: ["vip_wings"], outfitChance: 0.25, bossName: "星空神龍"),
    ]

    static func find(_ id: String) -> Dungeon? { all.first { $0.id == id } }

    // 每天最多出門幾次。
    static let runsPerDay = 3

    // 測試用：環境變數 SMALLPET_FAST=1 時，分鐘變秒，不用真的等。
    static let timeScale: Double = ProcessInfo.processInfo.environment["SMALLPET_FAST"] == "1" ? 1 : 60

    var duration: TimeInterval { minutes * Self.timeScale }

    // 成功率：戰力等於建議值 70%，兩倍以上 95%，一半 20%，中間線性內插，最低 5%。
    func successChance(power: Int) -> Double {
        let r = Double(power) / Double(recommendedPower)
        switch r {
        case ..<0.5: return max(0.05, 0.2 * r / 0.5)
        case ..<1: return 0.2 + (r - 0.5) / 0.5 * 0.5
        case ..<2: return 0.7 + (r - 1) * 0.25
        default: return 0.95
        }
    }
}
