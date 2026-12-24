// Character.swift —— 可以切換的角色。
//
// 每個角色有自己的資料夾 Resources/characters/<id>/（character.json、臉、manifest.json、phrases.json），
// 自己的存檔（等級、背包、地下城、坐騎、拉霸，見 CharacterSave）和自己的衣櫃。髮型、衣服、服裝（Resources/shared）和家具（Resources/props）大家共用。
// 新增角色：建資料夾、寫 character.json，App 會自動掃到。
// 切換角色時 App 會自動重開，所有東西重新載入成新角色的。
import AppKit

// characters/<id>/character.json：名字、選單順序、預設穿什麼（臉的畫法只有產生器用得到）。
struct CharacterInfo: Decodable {
    let id: String
    let name: String
    let order: Int?
    let skinOf: String?                // 這是哪個角色的另一種外觀（插畫版）：跟那個角色共用存檔
    let defaults: [String: String?]?   // 部位 → id：hair、clothes、ears、tail、earrings（null = 不戴）
}

// 畫風：人物和 boss 一起換（選單「特效」）。插畫風的人物是另一個角色資料夾（skinOf 指回原本的角色），
// 所以現在是哪種畫風看目前的角色就知道，不另外存。
enum ArtStyle: CaseIterable {
    case classic, illustrated

    var name: String { self == .classic ? "經典風" : "插畫風" }
    @MainActor static var current: ArtStyle { Character.info(Character.current)?.skinOf == nil ? .classic : .illustrated }
}

enum Character {
    // 所有有 character.json 的角色，依 order（再依 id）排成選單順序。id 要跟資料夾名稱一樣。
    static let infos: [CharacterInfo] = {
        guard let dir = Bundle.resources.url(forResource: "Resources", withExtension: nil)?.appendingPathComponent("characters"),
              let ids = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return [] }
        return ids.compactMap { id in
            (try? Data(contentsOf: dir.appendingPathComponent("\(id)/character.json")))
                .flatMap { try? JSONDecoder().decode(CharacterInfo.self, from: $0) }
        }
        .sorted { ($0.order ?? .max, $0.id) < ($1.order ?? .max, $1.id) }
    }()

    static let all: [(id: String, name: String)] = {
        let list = infos.map { (id: $0.id, name: $0.name) }
        return list.isEmpty ? [("amiya", "阿米婭")] : list   // 舊素材沒有 character.json
    }()

    static func info(_ id: String) -> CharacterInfo? { infos.first { $0.id == id } }

    // 存檔算在哪個角色名下：插畫版算原本的角色，其他就是自己。
    static func owner(of id: String) -> String { info(id)?.skinOf ?? id }

    // 選單列出的角色：每人一個，不分畫風。
    static var people: [(id: String, name: String)] { all.filter { info($0.id)?.skinOf == nil } }

    // 某個角色在某種畫風下的 id；沒有那種畫風就是 nil。
    static func id(of person: String, style: ArtStyle) -> String? {
        style == .classic ? person : infos.first { $0.skinOf == person }?.id
    }

    private static let defaultsKey = "character"

    // 目前的角色（存在 UserDefaults，不認識的 id 就退回第一個）。
    static let current: String = {
        migrateRenamed()
        let saved = UserDefaults.standard.string(forKey: defaultsKey) ?? ""
        return all.contains { $0.id == saved } ? saved : all[0].id
    }()

    // v1.2.0 的「カフ」(id kaf) 後來改名成「理芽」(id rim)：把選擇、存檔、衣櫃搬過去。
    private static func migrateRenamed() {
        let d = UserDefaults.standard
        let (old, new) = ("kaf", "rim")
        if d.string(forKey: defaultsKey) == old { d.set(new, forKey: defaultsKey) }
        if let outfits = d.dictionary(forKey: "equippedOutfits.\(old)") {
            if d.dictionary(forKey: "equippedOutfits.\(new)") == nil { d.set(outfits, forKey: "equippedOutfits.\(new)") }
            d.removeObject(forKey: "equippedOutfits.\(old)")
        }
        if let look = d.dictionary(forKey: "look.\(old)") {   // 外觀（髮型 / 衣服）
            if d.dictionary(forKey: "look.\(new)") == nil { d.set(look, forKey: "look.\(new)") }
            d.removeObject(forKey: "look.\(old)")
        }
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SmallPet", isDirectory: true)
        let from = dir.appendingPathComponent("save-\(old).json"), to = dir.appendingPathComponent("save-\(new).json")
        if FileManager.default.fileExists(atPath: from.path), !FileManager.default.fileExists(atPath: to.path) {
            try? FileManager.default.moveItem(at: from, to: to)
        }
    }

    // 阿米婭是原本就有的角色，沿用舊的存檔名稱（不加角色 id），升級後不會不見。
    static var isOriginal: Bool { current == all[0].id }

    // 換角色：記下來，然後重開 App。
    @MainActor
    static func switchTo(_ id: String) {
        guard id != current else { return }
        UserDefaults.standard.set(id, forKey: defaultsKey)
        relaunch()
    }

    @MainActor
    private static func relaunch() {
        let bundle = Bundle.main.bundleURL
        let task = Process()
        if bundle.pathExtension == "app" {
            // 等這個行程結束再開新的（open -n 允許同一個 App 開第二份）。
            task.executableURL = URL(fileURLWithPath: "/bin/sh")
            task.arguments = ["-c", "sleep 0.5; /usr/bin/open -n \"$0\"", bundle.path]
        } else {
            // swift run 的執行檔不是 .app，直接重新執行同一個檔案。
            task.executableURL = URL(fileURLWithPath: "/bin/sh")
            task.arguments = ["-c", "sleep 0.5; \"$0\" >/dev/null 2>&1 &", CommandLine.arguments[0]]
        }
        try? task.run()
        NSApp.terminate(nil)
    }
}
