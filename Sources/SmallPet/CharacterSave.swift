// CharacterSave.swift —— 每個角色的存檔放在哪裡。
//
// 每個角色各自練等：阿米婭沿用舊檔名 save.json，其他角色是 save-<角色>.json（坐騎、拉霸同理）。
// 插畫版只是同一個角色換外觀（character.json 的 skinOf），跟原本的角色共用一份。
// 插畫版以前自己存過的話，第一次打開時合併進去：
//   - 合併前的檔案全部留一份在 SmallPet/backup-before-merge/，合併完才移走。
//   - 怎麼合併由各存檔自己決定（GameState、Stable、SlotMachine 的 merged）。
import Foundation

enum CharacterSave {
    static let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("SmallPet", isDirectory: true)

    // 目前角色的存檔位置。同一個角色的插畫版還有自己的舊存檔的話先合併進去。
    // combine 拿到的陣列至少有一份，正在用的外觀那份排最前面。
    static func url<T: Codable>(_ name: String, dates: JSONDecoder.DateDecodingStrategy = .deferredToDate,
                                combine: ([T]) -> T) -> URL {
        let owner = Character.owner(of: Character.current)
        let shared = dir.appendingPathComponent(owner == Character.all[0].id ? "\(name).json" : "\(name)-\(owner).json")
        let fm = FileManager.default
        let old = Character.infos.filter { $0.skinOf == owner }
            .map { dir.appendingPathComponent("\(name)-\($0.id).json") }
            .filter { fm.fileExists(atPath: $0.path) }
        guard !old.isEmpty else { return shared }

        let mine = dir.appendingPathComponent("\(name)-\(Character.current).json")
        let files = (old.filter { $0 == mine } + [shared] + old.filter { $0 != mine }).filter { fm.fileExists(atPath: $0.path) }
        let decoder = JSONDecoder(), encoder = JSONEncoder()
        decoder.dateDecodingStrategy = dates
        if case .iso8601 = dates { encoder.dateEncodingStrategy = .iso8601 }
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let backup = dir.appendingPathComponent("backup-before-merge", isDirectory: true)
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
            NSLog("合併插畫版的存檔失敗（\(name)）：\(error)")
        }
        return shared
    }
}
