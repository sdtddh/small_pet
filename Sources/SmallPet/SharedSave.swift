// SharedSave.swift —— 所有角色共用一份進度：換角色只是換外觀。
//
// v1.9.1 以前每個角色各自存檔（save.json、save-kyaru.json…）。第一次用新版打開時合併成一份：
//   - 原本的檔案全部留一份在 SmallPet/backup-per-character/，合併完才移走。
//   - 怎麼合併由各存檔自己決定（GameState、Stable、SlotMachine 的 merged）。
// 身上的髮型、衣服還是每個角色各自記（見 Wardrobe）。
import Foundation

enum SharedSave {
    static let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("SmallPet", isDirectory: true)

    // 共用存檔 <name>.json 的位置。還有各角色的舊存檔（<name>-<角色>.json）的話先合併進去。
    // combine 拿到的陣列至少有一份，目前角色的排最前面。
    static func url<T: Codable>(_ name: String, dates: JSONDecoder.DateDecodingStrategy = .deferredToDate,
                                combine: ([T]) -> T) -> URL {
        let shared = dir.appendingPathComponent("\(name).json")
        let current = Character.current   // 先問，舊角色改名（kaf → rim）會在這時搬檔案
        let fm = FileManager.default
        let old = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { $0.hasPrefix("\(name)-") && $0.hasSuffix(".json") }.sorted()
            .map(dir.appendingPathComponent)
        guard !old.isEmpty else { return shared }

        let mine = Character.isOriginal ? shared : dir.appendingPathComponent("\(name)-\(current).json")
        let files = ([mine] + ([shared] + old).filter { $0 != mine }).filter { fm.fileExists(atPath: $0.path) }
        let decoder = JSONDecoder(), encoder = JSONEncoder()
        decoder.dateDecodingStrategy = dates
        if case .iso8601 = dates { encoder.dateEncodingStrategy = .iso8601 }
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let backup = dir.appendingPathComponent("backup-per-character", isDirectory: true)
            try fm.createDirectory(at: backup, withIntermediateDirectories: true)
            for file in files {
                var copy = backup.appendingPathComponent(file.lastPathComponent)
                if fm.fileExists(atPath: copy.path) {   // 以前備份過同名的：不要蓋掉
                    copy = backup.appendingPathComponent("\(Int(Date().timeIntervalSince1970))-\(file.lastPathComponent)")
                }
                try fm.copyItem(at: file, to: copy)
            }
            // 讀不懂的跳過，檔案還在備份裡
            let saves = files.compactMap { file in (try? Data(contentsOf: file)).flatMap { try? decoder.decode(T.self, from: $0) } }
            if !saves.isEmpty { try encoder.encode(combine(saves)).write(to: shared, options: .atomic) }
            for file in old { try fm.removeItem(at: file) }
        } catch {
            NSLog("合併各角色的存檔失敗（\(name)）：\(error)")
        }
        return shared
    }
}
