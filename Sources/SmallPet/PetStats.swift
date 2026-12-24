// PetStats.swift —— 練等與冒險的進度：等級、經驗值、餵食次數、背包、地下城，以及存檔。
//
// 規則：
//   - 每天可以餵 2 次，每次 +20 XP，次數在當地時間 0 點重置。吃零食也 +20 XP，但不佔每天的次數。
//   - 升到下一級需要「50 × 目前等級」XP，多出來的 XP 會留到下一級。
//   - 戰鬥力 = 等級 × 10 + 身上服裝的加成。
//   - 每天最多出門冒險 3 次（規則在 Dungeon.swift）。
// 存檔是 ~/Library/Application Support/SmallPet/save.json（其他角色是 save-<角色>.json，插畫版跟原本的角色共用），重開 App 還在。
import Foundation

struct GameState: Codable {
    struct Run: Codable {
        var dungeonID: String
        var endsAt: Date
        var power: Int            // 出發時的戰鬥力（回來時用這個算成功率）
        var seconds: TimeInterval?   // 這趟總共要多久（騎坐騎會變短）；舊存檔沒有
    }
    struct LogEntry: Codable, Identifiable {
        var date: Date
        var text: String
        var id: Date { date }
    }
    // 上一次冒險的結果：等使用者在「地下城」頁按「確認」才清掉。
    struct Report: Codable {
        var date: Date
        var dungeonID: String
        var won: Bool
        var reward: String        // 拿到的東西：「「草帽」」或「零食 ×1」；失敗是空字串，或撿到的「拉霸幣 ×1」
        var power: Int            // 出發時的戰鬥力
    }

    var level = 1
    var xp = 0                // 這一級已經累積的 XP
    var feedDay = ""          // 最後一次餵食是哪一天（yyyy-MM-dd）
    var feedsUsed = 0         // 那一天已經餵了幾次
    var snacks = 0            // 背包裡的零食
    var unlocked: [String] = []   // 從地下城拿到的服裝
    var runDay = ""           // 最後一次出門是哪一天
    var runsUsed = 0          // 那一天已經出門幾次
    var run: Run?             // 正在冒險中（nil 代表在家）
    var log: [LogEntry] = []  // 戰報，新的在前面
    var report: Report?       // 還沒確認的冒險結果

    init() {}

    // 舊存檔沒有後來加的欄位，缺的就用預設值，不會整個讀不出來。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = GameState()
        level = try c.decodeIfPresent(Int.self, forKey: .level) ?? d.level
        xp = try c.decodeIfPresent(Int.self, forKey: .xp) ?? d.xp
        feedDay = try c.decodeIfPresent(String.self, forKey: .feedDay) ?? d.feedDay
        feedsUsed = try c.decodeIfPresent(Int.self, forKey: .feedsUsed) ?? d.feedsUsed
        snacks = try c.decodeIfPresent(Int.self, forKey: .snacks) ?? d.snacks
        unlocked = try c.decodeIfPresent([String].self, forKey: .unlocked) ?? d.unlocked
        runDay = try c.decodeIfPresent(String.self, forKey: .runDay) ?? d.runDay
        runsUsed = try c.decodeIfPresent(Int.self, forKey: .runsUsed) ?? d.runsUsed
        run = try c.decodeIfPresent(Run.self, forKey: .run)
        log = try c.decodeIfPresent([LogEntry].self, forKey: .log) ?? d.log
        report = try c.decodeIfPresent(Report.self, forKey: .report)
    }

    // 把同一個角色兩種外觀的舊存檔合成一份（見 CharacterSave）：經驗值、零食加起來，服裝取聯集，
    // 最近一天的餵食 / 出門次數取用掉最多的。
    static func merged(_ saves: [GameState]) -> GameState {
        var all = GameState()
        all.xp = saves.reduce(0) { sum, s in sum + s.xp + (1..<max(s.level, 1)).reduce(0) { $0 + PetStats.xpToNext(level: $1) } }
        while all.xp >= PetStats.xpToNext(level: all.level) {
            all.xp -= PetStats.xpToNext(level: all.level)
            all.level += 1
        }
        all.feedDay = saves.map(\.feedDay).max() ?? ""
        all.feedsUsed = saves.filter { $0.feedDay == all.feedDay }.map(\.feedsUsed).max() ?? 0
        all.runDay = saves.map(\.runDay).max() ?? ""
        all.runsUsed = saves.filter { $0.runDay == all.runDay }.map(\.runsUsed).max() ?? 0
        for id in saves.flatMap(\.unlocked) where !all.unlocked.contains(id) { all.unlocked.append(id) }
        // 同時只能有一場冒險：留正在用的外觀那場（排最前面），其他場各換成一包零食
        let runs = saves.compactMap(\.run)
        all.run = runs.first
        all.snacks = saves.reduce(0) { $0 + $1.snacks } + max(runs.count - 1, 0)
        all.log = Array(saves.flatMap(\.log).sorted { $0.date > $1.date }.prefix(PetStats.maxLog))
        all.report = saves.compactMap(\.report).max { $0.date < $1.date }
        return all
    }
}

@MainActor
final class PetStats: ObservableObject {

    // 可以調整的數值。
    static let feedsPerDay = 2
    static let xpPerFeed = 20
    nonisolated static func xpToNext(level: Int) -> Int { 50 * level }
    nonisolated static let maxLog = 20

    @Published private(set) var state: GameState
    // 服裝的戰鬥力加成（Wardrobe 提供：每個部位擁有的最強服裝）。不用存：拿到新服裝時 state 會變，畫面自然重算。
    var outfitBonusSource: () -> Int = { 0 }
    var outfitBonus: Int { outfitBonusSource() }

    // 拉霸拿到的額外出門次數（SlotMachine 提供）：每天的次數用完才扣。
    var extraRunsSource: () -> Int = { 0 }
    var useExtraRun: () -> Void = {}

    private let saveURL: URL

    init() {
        saveURL = CharacterSave.url("save", dates: .iso8601, combine: GameState.merged)
        if let data = try? Data(contentsOf: saveURL),
           let saved = try? Self.decoder.decode(GameState.self, from: data) {
            state = saved
        } else {
            state = GameState()
        }
    }

    // MARK: - 查詢

    var level: Int { state.level }
    var xp: Int { state.xp }
    var xpNeeded: Int { Self.xpToNext(level: state.level) }
    var power: Int { state.level * 10 + outfitBonus }
    var snacks: Int { state.snacks }
    var run: GameState.Run? { state.run }
    var report: GameState.Report? { state.report }

    // 今天還能餵幾次（跨日就自動恢復）。
    var feedsLeft: Int {
        let used = state.feedDay == Self.today() ? state.feedsUsed : 0
        return max(0, Self.feedsPerDay - used)
    }

    // 還能出門幾次：今天剩下的 + 拉霸拿到的。
    var runsLeft: Int { dailyRunsLeft + extraRunsSource() }
    var dailyRunsLeft: Int {
        let used = state.runDay == Self.today() ? state.runsUsed : 0
        return max(0, Dungeon.runsPerDay - used)
    }

    func owns(_ outfitID: String) -> Bool { state.unlocked.contains(outfitID) }

    // MARK: - 餵食

    enum FeedResult {
        case none                               // 今天已經餵滿了 / 沒有零食
        case fed(xp: Int, newLevel: Int?)       // 拿到多少 XP；有升等的話是新的等級
    }

    func feed() -> FeedResult {
        guard feedsLeft > 0 else { return .none }
        let today = Self.today()
        if state.feedDay != today {
            state.feedDay = today
            state.feedsUsed = 0
        }
        state.feedsUsed += 1
        return gainFeedXP()
    }

    // 吃一包零食：跟餵食一樣拿 XP，但不佔今天的次數。
    func eatSnack() -> FeedResult {
        guard state.snacks > 0 else { return .none }
        state.snacks -= 1
        return gainFeedXP()
    }

    // 拉霸拿到的零食。
    func addSnacks(_ count: Int) {
        state.snacks += count
        save()
    }

    private func gainFeedXP() -> FeedResult {
        let before = state.level
        state.xp += Self.xpPerFeed
        while state.xp >= xpNeeded {
            state.xp -= xpNeeded
            state.level += 1
        }
        save()
        return .fed(xp: Self.xpPerFeed, newLevel: state.level > before ? state.level : nil)
    }

    // MARK: - 地下城

    enum StartError: Error {
        case busy          // 已經在冒險中
        case noRunsLeft    // 今天出門次數用完了
    }

    // timeCut：騎著的坐騎讓時間減少的比例（Mount.timeCut）。
    func startRun(_ dungeon: Dungeon, timeCut: Double = 0) -> StartError? {
        guard state.run == nil else { return .busy }
        guard runsLeft > 0 else { return .noRunsLeft }
        let today = Self.today()
        if state.runDay != today {
            state.runDay = today
            state.runsUsed = 0
        }
        if dailyRunsLeft > 0 { state.runsUsed += 1 } else { useExtraRun() }
        let seconds = dungeon.duration * (1 - timeCut)
        state.run = GameState.Run(dungeonID: dungeon.id, endsAt: Date().addingTimeInterval(seconds), power: power, seconds: seconds)
        save()
        return nil
    }

    // 冒險時間提早 seconds 秒結束（點 boss 多砍一刀）。
    func shortenRun(by seconds: TimeInterval) {
        guard var run = state.run else { return }
        run.endsAt = run.endsAt.addingTimeInterval(-seconds)
        state.run = run
        save()
    }

    // 冒險時間到了沒。
    var runFinished: Bool {
        guard let run = state.run else { return false }
        return Date() >= run.endsAt
    }

    enum Reward {
        case outfit(id: String, name: String)
        case snack
    }
    struct RunResult {
        let dungeon: Dungeon
        let reward: Reward?     // nil 代表失敗
        let mount: Mount?       // 這次收服的坐騎
        let coin: Bool          // 有沒有撿到拉霸幣（輸了也可能有）
    }

    // 結算冒險：擲骰決定成敗、發獎品、寫戰報。
    // - outfits：目前素材裡有的服裝（還沒畫好的服裝不會掉，改給零食）。
    // - rollMount：知道輸贏之後抽坐騎（Stable.finishedRun）。
    // - rollCoin：抽拉霸幣，輸贏都抽（SlotMachine.finishedRun）。
    func finishRun(outfits: [Manifest.Outfit], rollMount: (Dungeon, Bool) -> Mount?, rollCoin: () -> Bool) -> RunResult? {
        guard let run = state.run else { return nil }
        state.run = nil
        guard let dungeon = Dungeon.find(run.dungeonID) else {
            save()
            return nil
        }

        // 抽三次：成功 / 失敗 → 新服裝 / 零食 → 哪一件服裝（只從還沒拿到、也畫好了的服裝裡抽）。
        var reward: Reward?
        if Double.random(in: 0..<1) < dungeon.successChance(power: run.power) {
            let remaining = dungeon.loot.compactMap { id in
                owns(id) ? nil : outfits.first { $0.id == id }
            }
            if !remaining.isEmpty, Double.random(in: 0..<1) < dungeon.outfitChance,
               let outfit = remaining.randomElement() {
                state.unlocked.append(outfit.id)
                reward = .outfit(id: outfit.id, name: outfit.name)
            } else {
                state.snacks += 1
                reward = .snack
            }
        }

        let mount = rollMount(dungeon, reward != nil)
        let coin = rollCoin()
        let extra = (mount.map { "、坐騎「\($0.name)」" } ?? "") + (coin ? "、拉霸幣 ×1" : "")

        let text: String
        switch reward {
        case .outfit(_, let name)?: text = "\(dungeon.name)：成功！拿到「\(name)」\(extra)"
        case .snack?: text = "\(dungeon.name)：成功！拿到零食 ×1\(extra)"
        case nil: text = "\(dungeon.name)：失敗…（出發時戰鬥力 \(run.power)）" + (coin ? "撿到拉霸幣 ×1" : "")
        }
        state.log.insert(GameState.LogEntry(date: Date(), text: text), at: 0)
        if state.log.count > Self.maxLog { state.log.removeLast(state.log.count - Self.maxLog) }
        let rewardText: String
        switch reward {
        case .outfit(_, let name)?: rewardText = "「\(name)」\(extra)"
        case .snack?: rewardText = "零食 ×1\(extra)"
        case nil: rewardText = coin ? "拉霸幣 ×1" : ""
        }
        state.report = GameState.Report(date: Date(), dungeonID: dungeon.id, won: reward != nil,
                                        reward: rewardText, power: run.power)
        save()
        return RunResult(dungeon: dungeon, reward: reward, mount: mount, coin: coin)
    }

    // 使用者在「地下城」頁看過結果、按了確認。
    func acknowledgeReport() {
        guard state.report != nil else { return }
        state.report = nil
        save()
    }

    // MARK: - 存檔

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private func save() {
        do {
            try FileManager.default.createDirectory(at: saveURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(state).write(to: saveURL, options: .atomic)
        } catch {
            NSLog("存檔失敗：\(error)")
        }
    }

    static func today() -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }
}
