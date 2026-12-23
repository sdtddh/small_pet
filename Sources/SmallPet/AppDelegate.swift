// AppDelegate.swift —— 把所有東西組起來：寵物、衣櫃、選單、動畫計時器。
import AppKit
import Carbon.HIToolbox

// @MainActor：宣告這個類別的所有程式都在主執行緒執行，
// 因為 AppKit 的 UI 操作都必須在主執行緒。這也消除 Swift 6 的並行性警告。
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {

    private var sprites: SpriteLibrary!
    private var pet: Pet!
    private var wardrobe: Wardrobe!
    private var wardrobeWindow: WardrobeWindowController!
    private let stats = PetStats()
    private let stable = Stable()   // 坐騎
    private let slots = SlotMachine()   // 每日拉霸
    private var statusWindow: StatusWindowController!
    private var scenery: Scenery!
    private let calculator = CalculatorWindowController()
    private let systemMonitor = SystemMonitor()
    private lazy var systemInfo = SystemInfoWindowController(monitor: systemMonitor)
    private var inputSync: InputSync!
    // 生活與專注提醒：番茄鐘、倒數計時、喝水、鬧鐘、行事曆
    private let reminders = ReminderCenter()
    private let reminderCard = ReminderCardController()
    private lazy var remindersWindow = RemindersWindowController(center: reminders)
    // 背單字：Anki 翻卡小面板與「單字本」視窗
    private let vocab = VocabCenter()
    private lazy var vocabCard = VocabCardController(center: vocab)
    private lazy var vocabWindow = VocabWindowController(center: vocab, stats: stats)
    private var boss: BossWindow?
    private var bossHidden = false   // 往下拉藏起來了，她也一起藏（只算這場戰鬥，選單上「戰鬥中」或 ⌥F 叫得回來）
    // 試打 boss：不算冒險次數、不存檔、不給戰利品，打 15 秒看看效果。
    private var trial: (dungeon: Dungeon, startedAt: Date, endsAt: Date)?
    private static let trialSeconds: TimeInterval = 15

    private let screenEffect = ScreenEffectPlayer()   // 全螢幕特效（⌥G）
    private let fileFeeding = FileFeeding()           // 拖檔案餵她

    private var statusItem: NSStatusItem!
    private var timer: Timer?
    private var lastTick = CACurrentMediaTime()

    // App 啟動完成後呼叫。
    func applicationDidFinishLaunching(_ notification: Notification) {
        sprites = SpriteLibrary()
        wardrobe = Wardrobe(sprites: sprites, stats: stats)
        stats.outfitBonusSource = { [weak self] in self?.wardrobe.powerBonus ?? 0 }
        stats.extraRunsSource = { [weak self] in self?.slots.extraRuns ?? 0 }
        stats.useExtraRun = { [weak self] in self?.slots.useExtraRun() }
        slots.addSnacks = { [weak self] in self?.stats.addSnacks($0) }
        slots.onReveal = { [weak self] in self?.slotStopped($0) }
        wardrobeWindow = WardrobeWindowController(wardrobe: wardrobe)
        inputSync = InputSync()   // 先建好：狀態視窗的「跟著我打字」開關和「權限」頁要用（onKey / onClick 等寵物建好再接）
        statusWindow = StatusWindowController(
            stats: stats, stable: stable, slots: slots, wardrobe: wardrobe, inputSync: inputSync,
            onFeed: { [weak self] in self?.feed() },
            onSnack: { [weak self] in self?.feed(snack: true) },
            onStartRun: { [weak self] dungeon in self?.startRun(dungeon) },
            onTrial: { [weak self] dungeon in self?.startTrial(dungeon) }
        )

        pet = Pet(sprites: sprites, speech: PetSpeech(resources: sprites.root))
        pet.view.setOutfits(wardrobe.equipped)
        pet.view.setLook(wardrobe.look)
        pet.mount = stable.riding
        stable.onChange = { [weak self] in
            guard let self else { return }
            self.pet.mount = self.stable.riding
        }
        wardrobe.onChange = { [weak self] in
            guard let self else { return }
            self.pet.view.setOutfits(self.wardrobe.equipped)
            self.pet.view.setLook(self.wardrobe.look)
            if self.pet.travel == .none { self.pet.speech.say("wardrobe") }
        }
        pet.view.onRightClick = { [weak self] event in
            guard let self else { return }
            NSMenu.popUpContextMenu(self.makeMenu(), with: event, for: self.pet.view)
        }

        setUpFileFeeding()

        // 放在主螢幕左下角。
        let visible = NSScreen.main?.visibleFrame ?? .zero
        pet.show(at: NSPoint(x: visible.minX + 40, y: visible.minY))
        scenery = Scenery(sprites: sprites)
        scenery.restore(below: pet.window)
        setUpPropGestures()
        // 床頭櫃擺出來、或系統資訊視窗開著時才讀 CPU / 記憶體。
        systemMonitor.isNeeded = { [weak self] in
            guard let self else { return false }
            return self.scenery.monitor.window.isVisible || self.systemInfo.isVisible
        }
        systemMonitor.onSample = { [weak self] in self?.scenery.gauge.update($0) }
        // 在時鐘視窗的「外觀」分頁換了番茄 / 南瓜
        NotificationCenter.default.addObserver(forName: ClockLook.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.scenery.setClockLook(.current)
                if self.scenery.clock.window.isVisible { self.updateClockFace() }
            }
        }
        HotKey.register(option: kVK_ANSI_F) { [weak self] in self?.toggleEverything() }
        HotKey.register(option: kVK_ANSI_G) { [weak self] in self?.toggleScreenEffect() }
        pet.onOuting = { [weak self] in self?.goOut() ?? false }
        pet.onDragHover = { [weak self] frame in self?.highlightProp(under: frame) }
        pet.onDrop = { [weak self] frame in self?.dropAction(at: frame) }
        pet.speech.follow(pet.window.frame)
        pet.onAttackHit = { [weak self] in self?.bossHit() }
        if let run = stats.run, let dungeon = Dungeon.find(run.dungeonID) {
            beginBattle(dungeon)   // 上次關掉 App 時她還在冒險：接著打，時間到了在動畫迴圈裡結算
        } else {
            pet.speech.greet()
        }

        inputSync.onKey = { [weak self] in
            guard let self, !self.pet.concealed else { return }
            self.pet.keyPressed()
        }
        inputSync.onClick = { [weak self] point in
            guard let self, !self.pet.concealed else { return }
            self.pet.mouseClicked(at: point)
        }

        setupStatusItem()
        setUpReminders()
        setUpVocab()
        startAnimating()

        // 測試用：SMALLPET_EFFECT=meteor（或 ultimate、jackpot）swift run，啟動後直接播放。
        if let name = ProcessInfo.processInfo.environment["SMALLPET_EFFECT"],
           let kind = name == "jackpot" ? .meteor : ScreenEffectKind(rawValue: name) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.playScreenEffect(kind, jackpot: name == "jackpot")
            }
        }
    }

    // MARK: - 選單

    // 選單列（右上角）圖示。每次打開前由 menuNeedsUpdate 重建，勾選狀態才會正確。
    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "🐾"
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        makeMenu().items.forEach { item in
            item.menu?.removeItem(item)
            menu.addItem(item)
        }
    }

    // 右鍵和選單列共用同一份選單。
    // 換角色會重開 App（等級、背包、衣櫃都是各角色分開的）。
    @objc private func switchCharacter(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        Character.switchTo(id)
    }

    // 右鍵選單，由上往下：狀態、衣櫃、動作、角色、家具；最後是隱藏全部、結束。
    // 「跟著我打字 / 點擊」的開關在狀態視窗的「狀態」頁，需要的權限在「權限」頁；試打 boss 在「地下城」頁。
    private func makeMenu() -> NSMenu {
        let menu = NSMenu()

        let statusMenuItem = NSMenuItem(title: "狀態 / 地下城…（Lv.\(stats.level)）", action: #selector(openStatus), keyEquivalent: "")
        statusMenuItem.target = self
        menu.addItem(statusMenuItem)

        let slotItem = NSMenuItem(title: "拉霸…（🪙 ×\(slots.coins)）", action: #selector(openSlots), keyEquivalent: "")
        slotItem.target = self
        menu.addItem(slotItem)

        let wardrobeItem = NSMenuItem(title: "衣櫃…", action: #selector(openWardrobe), keyEquivalent: "")
        wardrobeItem.target = self
        menu.addItem(wardrobeItem)

        menu.addItem(makeMountMenuItem())
        menu.addItem(makeReminderMenuItem())
        menu.addItem(makeVocabMenuItem())

        // 動作：
        //   說句話——只是讓她說一句，不會改變正在做的動作，也不影響自動行動
        //   自動行動——她自己隨機換動作
        //   其他——指定一個動作（跳躍只跳一次）
        let actionMenu = NSMenu()
        let talkItem = NSMenuItem(title: "說句話", action: #selector(talk), keyEquivalent: "")
        talkItem.target = self
        actionMenu.addItem(talkItem)
        actionMenu.addItem(.separator())
        let autoItem = NSMenuItem(title: "自動行動", action: #selector(toggleAutoMode), keyEquivalent: "")
        autoItem.target = self
        autoItem.state = pet.autoMode ? .on : .off
        actionMenu.addItem(autoItem)
        actionMenu.addItem(.separator())
        for action in PetAction.selectable {
            let item = NSMenuItem(title: action.displayName, action: #selector(performAction(_:)), keyEquivalent: "")
            item.representedObject = action.rawValue
            item.target = self
            item.state = pet.action == action ? .on : .off
            actionMenu.addItem(item)
        }
        // 沒開自動行動時，標題直接告訴你她被鎖定在哪個動作
        let actionTitle = pet.lockedAction.map { "行動（鎖定為：\($0.displayName)）" } ?? "動作"
        let actionItem = NSMenuItem(title: actionTitle, action: nil, keyEquivalent: "")
        actionItem.submenu = actionMenu
        menu.addItem(actionItem)

        let characterMenu = NSMenu()
        for character in Character.all {
            let item = NSMenuItem(title: character.name, action: #selector(switchCharacter(_:)), keyEquivalent: "")
            item.representedObject = character.id
            item.target = self
            item.state = Character.current == character.id ? .on : .off
            characterMenu.addItem(item)
        }
        let characterItem = NSMenuItem(title: "角色", action: nil, keyEquivalent: "")
        characterItem.submenu = characterMenu
        menu.addItem(characterItem)

        let sceneryMenu = NSMenu()
        let allItem = NSMenuItem(title: scenery.pinned ? "隱藏家具" : "顯示家具", action: #selector(toggleScenery), keyEquivalent: "")
        allItem.target = self
        sceneryMenu.addItem(allItem)
        sceneryMenu.addItem(.separator())
        for prop in scenery.all {
            let item = NSMenuItem(title: prop.title, action: #selector(toggleProp(_:)), keyEquivalent: "")
            item.representedObject = prop
            item.target = self
            item.state = scenery.isShown(prop) ? .on : .off
            sceneryMenu.addItem(item)
        }
        let sceneryItem = NSMenuItem(title: "家具與佈景", action: nil, keyEquivalent: "")
        sceneryItem.submenu = sceneryMenu
        menu.addItem(sceneryItem)
        menu.addItem(makeScreenEffectMenuItem())

        if !fileFeeding.lastMeal.isEmpty {
            let item = NSMenuItem(title: "吐出來（還原剛才吃的 \(fileFeeding.lastMeal.count) 個檔案）", action: #selector(spitOutFiles), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }

        if let run = stats.run, let dungeon = Dungeon.find(run.dungeonID) {
            let minutes = max(1, Int(ceil(run.endsAt.timeIntervalSinceNow / 60)))
            let item = NSMenuItem(title: "戰鬥中：\(dungeon.name)的\(dungeon.bossName)（約 \(minutes) 分鐘後分出勝負）",
                                  action: bossHidden ? #selector(showBoss) : nil, keyEquivalent: "")
            if bossHidden {
                item.title += "——點一下叫出來"
                item.target = self
            }
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let hideItem = NSMenuItem(title: pet.concealed ? "顯示全部" : "隱藏全部", action: #selector(toggleEverything), keyEquivalent: "f")
        hideItem.keyEquivalentModifierMask = [.option]
        hideItem.target = self
        menu.addItem(hideItem)

        let quitItem = NSMenuItem(title: "結束", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        return menu
    }

    // MARK: - 生活與專注提醒

    private func setUpReminders() {
        reminderCard.anchor = { [weak self] in
            guard let self, !self.pet.concealed, self.pet.travel != .away else { return nil }
            return self.pet.window.frame
        }
        reminders.onReminder = { [weak self] in self?.remind($0) }
        reminders.onTick = { [weak self] in
            guard let self else { return }
            // 選單列圖示：專注中 🍅、休息中 ☕️、倒數中 ⏰（剩下的時間在選單裡）；專注中她安靜一點。
            // 只換圖示不加字：選單列滿的時候（瀏海螢幕很常見），變寬的圖示會整個被 macOS 藏起來。
            let title = self.reminders.menuBarIcon ?? "🐾"
            if self.statusItem.button?.title != title { self.statusItem.button?.title = title }
            self.pet.speech.quiet = self.reminders.focusing
            if self.scenery.clock.window.isVisible { self.updateClockFace() }
        }
    }

    // 時鐘：指針走現在的時間；番茄鐘進行中，錶面畫出剩下的時間。
    private func updateClockFace() {
        var remaining: ClockFace.Remaining?
        if let left = reminders.pomodoroLeft() {
            let phase = reminders.pomodoro.phase
            remaining = .init(minutes: left / 60, focus: phase == .focus, paused: reminders.pomodoro.pausedLeft != nil)
        } else if let left = reminders.countdownLeft() {
            remaining = .init(minutes: left / 60, focus: false, paused: reminders.countdown?.pausedLeft != nil)
        }
        scenery.clockFace.update(now: Date(), remaining: remaining)
    }

    // 時間到：小卡片浮出來；倒數、鬧鐘一直響鈴到按下卡片上的按鈕，其他提醒輕輕響一聲。
    // 她在旁邊的話也說一句、做個小動作。
    private func remind(_ reminder: Reminder) {
        var reminder = reminder
        let ring = reminder.kind == .countdown ? reminders.countdownSound
                 : reminder.kind == .alarm ? reminders.alarmSound : nil
        if let ring {
            Ringer.shared.ring(ring)
            reminder.actions = reminder.actions.map { action in
                Reminder.Action(title: action.title) { Ringer.shared.stop(); action.run() }
            }
        } else if reminders.soundOn, let sound = NSSound(named: "Tink")?.copy() as? NSSound {
            sound.volume = 0.35
            sound.play()
        }
        reminderCard.show(reminder)

        guard !pet.concealed, pet.travel == .none else { return }
        let line: String
        switch reminder.kind {
        case .focusDone: line = ["辛苦了！休息一下吧～", "好專心！來伸個懶腰～", "完成一個番茄了 🍅"].randomElement()!
        case .breakDone: line = "休息夠了嗎？準備好再開始喔"
        case .water: line = ["一起喝水吧 💧", "咕嘟咕嘟～該補水了", "喝口水，休息一下眼睛"].randomElement()!
        case .countdown: line = "時間到囉！"
        case .alarm: line = "鬧鐘響囉～ 🔔"
        case .calendar: line = "等等有行程喔 📅"
        }
        guard pet.canAct, !pet.isBusy else {
            pet.speech.sayText(line)
            return
        }
        switch reminder.kind {
        case .focusDone: pet.interlude(.dance, duration: 2.5)
        case .water: pet.interlude(.eat, duration: 2)
        case .breakDone: pet.interlude(.idle, duration: 1)
        case .countdown, .alarm, .calendar: pet.perform(.jump)
        }
        pet.speech.sayText(line)
    }

    private func makeReminderMenuItem() -> NSMenuItem {
        let sub = NSMenu()
        func add(_ title: String, _ action: Selector, enabled: Bool = true) {
            let item = NSMenuItem(title: title, action: enabled ? action : nil, keyEquivalent: "")
            item.target = self
            sub.addItem(item)
        }
        if let text = reminders.menuBarText {
            sub.addItem(NSMenuItem(title: text, action: nil, keyEquivalent: ""))
            sub.addItem(.separator())
        }
        switch reminders.pomodoro.phase {
        case .idle:
            add("開始番茄鐘（\(reminders.focusMinutes) 分鐘）", #selector(startFocus))
        default:
            add(reminders.pomodoro.pausedLeft == nil ? "暫停番茄鐘" : "繼續番茄鐘", #selector(togglePomodoro))
            add("結束番茄鐘", #selector(stopPomodoro))
        }
        if reminders.countdown != nil {
            add("取消倒數", #selector(cancelCountdown))
        }
        if reminders.waterEnabled {
            add("喝了一杯水（今天 \(reminders.cupsToday) 杯）", #selector(drankWater))
        }
        sub.addItem(.separator())
        add("提醒設定…", #selector(openReminders))
        let item = NSMenuItem(title: "專注與提醒", action: nil, keyEquivalent: "")
        item.submenu = sub
        return item
    }

    @objc private func openReminders() { remindersWindow.show() }
    @objc private func startFocus() { reminders.startFocus(); reminders.onTick?() }
    @objc private func togglePomodoro() { reminders.togglePausePomodoro(); reminders.onTick?() }
    @objc private func stopPomodoro() { reminders.stopPomodoro(); reminders.onTick?() }
    @objc private func cancelCountdown() { reminders.cancelCountdown(); reminders.onTick?() }
    @objc private func drankWater() {
        reminders.drankWater()
        if !pet.concealed, pet.travel == .none, pet.canAct, !pet.isBusy { pet.interlude(.eat, duration: 2) }
        pet.speech.sayText("今天第 \(reminders.cupsToday) 杯 💧")
    }

    // MARK: - 背單字

    private func setUpVocab() {
        vocabCard.anchor = { [weak self] in
            guard let self, !self.pet.concealed, self.pet.travel != .away else { return nil }
            return self.pet.window.frame
        }
        vocabCard.onOpenWindow = { [weak self] in self?.vocabWindow.show() }
        vocab.canRemind = { [weak self] in
            guard let self else { return false }
            return !self.pet.concealed && self.pet.travel == .none && !self.reminders.focusing && !self.vocabCard.isVisible
        }
        vocab.onUnstudiedReminder = { [weak self] in self?.remindUnstudiedVocab() }
        vocab.onStudyEvent = { [weak self] event in self?.handleVocabEvent(event) }
    }

    private func makeVocabMenuItem() -> NSMenuItem {
        let sub = NSMenu()
        let streakText = vocab.streak > 0 ? "・🔥 \(vocab.streak) 天" : ""
        sub.addItem(NSMenuItem(title: "🎯 今日已學 \(vocab.studiedToday) / \(vocab.dailyGoal) 字\(streakText)", action: nil, keyEquivalent: ""))
        sub.addItem(.separator())

        let cardItem = NSMenuItem(title: vocabCard.isVisible ? "收起旁邊的單字卡" : "在旁邊翻卡背單字",
                                  action: #selector(toggleDesktopVocab), keyEquivalent: "")
        cardItem.target = self
        sub.addItem(cardItem)

        let windowItem = NSMenuItem(title: "單字本…", action: #selector(openVocab), keyEquivalent: "")
        windowItem.target = self
        sub.addItem(windowItem)

        let decksItem = NSMenuItem(title: "詞庫與匯入…", action: #selector(openVocabDecks), keyEquivalent: "")
        decksItem.target = self
        sub.addItem(decksItem)

        let item = NSMenuItem(title: "背單字", action: nil, keyEquivalent: "")
        item.submenu = sub
        return item
    }

    @objc private func toggleDesktopVocab() {
        if vocabCard.isVisible {
            vocabCard.hide()
        } else {
            startDesktopVocab()
        }
    }

    @objc private func openVocab() { vocabWindow.show(tab: .study) }
    @objc private func openVocabDecks() { vocabWindow.show(tab: .decks) }

    private func startDesktopVocab() {
        setEverythingConcealed(false)
        vocabCard.showStudy()
    }

    private func remindUnstudiedVocab() {
        guard !pet.concealed, pet.travel == .none else { return }
        if reminders.soundOn, let sound = NSSound(named: "Tink")?.copy() as? NSSound {
            sound.volume = 0.35
            sound.play()
        }
        vocabCard.showUnstudiedReminder()
        pet.speech.say("study_remind")
        if pet.canAct, !pet.isBusy { pet.perform(.jump) }
    }

    private func handleVocabEvent(_ event: VocabCenter.StudyEvent) {
        switch event {
        case .again:
            if !pet.concealed, pet.travel == .none {
                pet.speech.say("study_again", chance: 0.7, force: true)
            }
        case .remembered(let rating, _, let reachedDailyGoal):
            if reachedDailyGoal {
                celebrateStudyGoal()
            } else if !pet.concealed, pet.travel == .none {
                let chance = rating == .easy ? 0.45 : 0.22
                pet.speech.say("study_good", chance: chance, force: true)
            }
        case .goalReached:
            celebrateStudyGoal()
        }
    }

    // 今日單字達標：領獎（每天一次）並讓她慶祝。
    private func celebrateStudyGoal() {
        if let reward = stats.claimStudyGoalReward() {
            if !pet.concealed, pet.travel == .none {
                if let newLevel = reward.newLevel {
                    pet.speech.sayText("今日單字達標！升到 Lv.\(newLevel) 了，拿到零食 ×1 ✨")
                } else {
                    pet.speech.sayText("今日單字達標！+\(reward.xp) XP & 零食 ×1 ✨")
                }
                if pet.canAct, !pet.isBusy { pet.interlude(.dance) }
            }
        } else if !pet.concealed, pet.travel == .none {
            pet.speech.say("study_goal")
            if pet.canAct, !pet.isBusy { pet.interlude(.dance, duration: 2.5) }
        }
    }

    @objc private func performAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let action = PetAction(rawValue: raw) else { return }
        setEverythingConcealed(false)
        guard pet.canAct else { return }
        // 指定了動作就一直做這個，要再讓她自己換就勾回「自動行動」。
        // 跳躍例外：只跳一次，跳完回到原本的狀態（自動行動照舊）
        if action != .jump { pet.autoMode = false }
        pet.perform(action)
    }

    @objc private func toggleAutoMode() {
        pet.autoMode.toggle()
    }

    @objc private func talk() {
        setEverythingConcealed(false)
        pet.speech.say("click")
    }

    // ⌥F：寵物和家具全部藏起來 / 顯示回來。不記住，下次開 App 一定看得到她。
    @objc private func toggleEverything() {
        setEverythingConcealed(!pet.concealed)
    }

    private func setEverythingConcealed(_ on: Bool) {
        if !on, bossHidden { setBossHidden(false) }   // 顯示全部：連打 boss 的她和 boss 一起叫回來
        guard on != pet.concealed else { return }
        if on { vocabCard.hide(); screenEffect.stop() }
        pet.setConcealed(on)
        scenery.setConcealed(on, below: pet.window)
        if let boss {
            if on { boss.orderOut(nil) } else if !bossHidden { boss.order(.below, relativeTo: pet.window.windowNumber) }
        }
    }

    // MARK: - 坐騎

    // 還沒收服的只顯示 ??? 和在哪個地下城。
    private func makeMountMenuItem() -> NSMenuItem {
        let sub = NSMenu()
        let none = NSMenuItem(title: "不騎", action: #selector(chooseMount(_:)), keyEquivalent: "")
        none.target = self
        none.state = stable.riding == nil ? .on : .off
        sub.addItem(none)
        sub.addItem(.separator())
        for mount in Mount.all {
            let owned = stable.owns(mount.id)
            let place = Dungeon.find(mount.id)?.name ?? ""
            let item = NSMenuItem(title: owned ? mount.name : "???（\(place)）", action: owned ? #selector(chooseMount(_:)) : nil, keyEquivalent: "")
            item.representedObject = mount.id
            item.target = self
            item.state = stable.riding?.id == mount.id ? .on : .off
            sub.addItem(item)
        }
        let item = NSMenuItem(title: "坐騎", action: nil, keyEquivalent: "")
        item.submenu = sub
        return item
    }

    @objc private func chooseMount(_ sender: NSMenuItem) {
        stable.ride(sender.representedObject as? String)
    }

    // MARK: - 拉霸

    @objc private func openSlots() { statusWindow.show(tab: .slots) }

    // 大獎：放一次流星雨，她跟著跳舞。其他獎看畫面就好，不打擾她。
    private func slotStopped(_ prize: SlotPrize) {
        guard prize.isJackpot, !pet.concealed else { return }
        playScreenEffect(.meteor, jackpot: true)
        pet.speech.sayText("👑👑👑 大獎！！\(prize.text.replacingOccurrences(of: "大獎！", with: ""))")
    }

    // MARK: - 拖檔案餵她

    private func setUpFileFeeding() {
        var refused: [URL] = []   // 同一次拖曳只抱怨一次
        pet.view.onFilesHover = { [weak self] urls in
            guard let self else { return false }
            if let reason = FileFeeding.refusal(for: urls) {
                if refused != urls { self.pet.speech.sayText(reason) }
                refused = urls
                return false
            }
            guard self.pet.waitForFood() else { return false }
            self.pet.speech.sayText(["要給我吃嗎？", "啊～", "聞起來好香…"].randomElement()!)
            return true
        }
        pet.view.onFilesLeave = { [weak self] in
            refused = []
            self?.pet.stopWaitingForFood()
        }
        pet.view.onFilesDrop = { [weak self] urls in
            // 先讓拖曳結束再跳確認視窗，不然來源 App（Finder）會卡著等。
            // 用 RunLoop 而不是 DispatchQueue.main：確認視窗開著時，主佇列的工作（泡泡淡出）才不會停住。
            RunLoop.main.perform { MainActor.assumeIsolated { self?.eatFiles(urls) } }
        }
    }

    // 不算餵食次數、也不給 XP：不然一直餵空檔案就能練等。
    private func eatFiles(_ urls: [URL]) {
        guard FileFeeding.confirm(urls) else {
            pet.stopWaitingForFood()
            pet.speech.sayText("不給我吃喔…")
            return
        }
        let food = FileFeeding.food(for: urls)   // 要在移走之前看
        let (eaten, failed) = fileFeeding.eat(urls)
        guard eaten > 0 else {
            pet.stopWaitingForFood()
            pet.speech.sayText("咬不動…檔案還在原來的地方")
            return
        }
        let line = failed.isEmpty ? ["嗝～吃飽了！", "好吃！還有嗎？", "多謝招待～"].randomElement()!
                                  : "吃掉 \(eaten) 個，有 \(failed.count) 個咬不動，還在原來的地方"
        guard pet.canAct else { return pet.speech.sayText(line) }
        pet.speech.sayText("喀滋喀滋…")
        pet.interlude(.eat, food: food) { [weak self] in self?.pet.speech.sayText(line) }
    }

    @objc private func spitOutFiles() {
        let (restored, failed) = fileFeeding.spitOut()
        pet.speech.sayText(failed == 0 ? "呸！\(restored) 個檔案放回原位了"
                                       : "有 \(failed) 個放不回去，還在垃圾桶裡")
    }

    // MARK: - 全螢幕特效

    // 選一個特效：馬上播放，之後 ⌥G 也播這個（打勾的那個）。
    private func makeScreenEffectMenuItem() -> NSMenuItem {
        let sub = NSMenu()
        let playItem = NSMenuItem(title: screenEffect.isPlaying ? "停止" : "播放", action: #selector(toggleScreenEffect), keyEquivalent: "g")
        playItem.keyEquivalentModifierMask = [.option]
        playItem.target = self
        sub.addItem(playItem)
        sub.addItem(.separator())
        for kind in ScreenEffectKind.allCases {
            let item = NSMenuItem(title: kind.title, action: #selector(chooseScreenEffect(_:)), keyEquivalent: "")
            item.representedObject = kind.rawValue
            item.target = self
            item.state = ScreenEffectKind.selected == kind ? .on : .off
            sub.addItem(item)
        }
        let item = NSMenuItem(title: "全螢幕特效", action: nil, keyEquivalent: "")
        item.submenu = sub
        return item
    }

    @objc private func toggleScreenEffect() {
        if screenEffect.isPlaying { screenEffect.stop() } else { playScreenEffect(.selected) }
    }

    @objc private func chooseScreenEffect(_ sender: NSMenuItem) {
        guard let kind = (sender.representedObject as? String).flatMap(ScreenEffectKind.init) else { return }
        ScreenEffectKind.selected = kind
        playScreenEffect(kind)
    }

    // jackpot：拉霸中大獎，流星雨上面加「大当たり！！」。
    private func playScreenEffect(_ kind: ScreenEffectKind, jackpot: Bool = false) {
        switch kind {
        case .meteor:
            // 比寵物低一層：天空變暗，她和家具還是亮的，在流星下跳舞。
            screenEffect.play(level: .init(NSWindow.Level.floating.rawValue - 1)) { view, reduceMotion in
                let scene = MeteorShower.build(in: view, reduceMotion: reduceMotion)
                if jackpot, let root = view.layer { JackpotTitle.add(to: root, size: view.bounds.size, reduceMotion: reduceMotion) }
                return scene
            }
            guard !pet.concealed, pet.canAct, !pet.isBusy else { return }
            pet.speech.sayText(["哇，是流星雨！", "快許願～ 🌠", "好漂亮的星空…"].randomElement()!)
            pet.interlude(.dance, duration: MeteorShower.duration)

        case .ultimate:
            // 蓋在所有東西上面。大圖是另一個 PetView，桌面上的她照常做自己的事。
            screenEffect.play(level: .statusBar) { [sprites, wardrobe] view, reduceMotion in
                let side = view.bounds.height * 0.72
                let big = PetView(frame: NSRect(x: 0, y: 0, width: side, height: side), sprites: sprites!)
                big.setLook(wardrobe!.look)
                big.setOutfits(wardrobe!.equipped)
                return UltimateEffect.build(in: view, pet: big, characterName: Character.info(Character.current)?.name ?? "",
                                            style: .of(Character.current), reduceMotion: reduceMotion)
            }
        }
    }

    @objc private func toggleScenery() {
        scenery.toggle(below: pet.window)
        leaveHiddenProps()
    }

    @objc private func toggleProp(_ sender: NSMenuItem) {
        guard let prop = sender.representedObject as? Prop else { return }
        scenery.toggle(prop, below: pet.window)
        leaveHiddenProps()
    }

    // 按住家具往下拉：收起來；往上拉：開小工具——電腦桌是計算機，餐桌是叫她來吃飯（算一次餵食），
    // 床是關閉螢幕，床頭櫃是系統資訊，時鐘是番茄鐘。
    private func setUpPropGestures() {
        for prop in scenery.all {
            prop.window.onSwipeDown = { [weak self, unowned prop] in
                guard let self else { return }
                self.scenery.hide(prop, below: self.pet.window)
            }
        }
        scenery.computer.window.onSwipeUp = { [weak self] in
            guard let self else { return }
            self.calculator.show(above: self.scenery.computer.window.frame)
        }
        scenery.dining.window.onSwipeUp = { [weak self] in
            guard let self, self.pet.travel == .none else { return }   // 出門冒險 / 打 boss 時不能吃
            self.feed()
        }
        scenery.monitor.window.onSwipeUp = { [weak self] in
            guard let self else { return }
            self.systemInfo.show(above: self.scenery.monitor.window.frame)
        }
        scenery.clock.window.onSwipeUp = { [weak self] in
            guard let self else { return }
            self.remindersWindow.show(above: self.scenery.clock.window.frame)
        }
        scenery.bookshelf.window.onSwipeUp = { [weak self] in
            guard let self else { return }
            self.vocabWindow.show(above: self.scenery.bookshelf.window.frame)
        }
        scenery.bed.window.onSwipeUp = {
            // 等往上伸的動畫彈回來再關，看起來比較順。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { Self.turnOffDisplay() }
        }
    }

    // 關閉螢幕：電腦還醒著（下載、音樂照跑），動一下滑鼠就亮。用 macOS 內建的 pmset，不需要任何權限。
    private static func turnOffDisplay() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        task.arguments = ["displaysleepnow"]
        task.standardOutput = FileHandle.nullDevice
        do { try task.run() } catch { NSLog("關閉螢幕失敗：\(error)") }
    }

    // 她正在用的電腦桌或床被隱藏了：不用了，家具才會馬上收起來。
    // 餐桌不算：吃飯時餐桌本來就會暫時出現，吃完才收。
    private func leaveHiddenProps() {
        if [scenery.computer, scenery.bed].contains(where: { $0.inUse && !scenery.isShown($0) }) {
            pet.stopBusy()
        }
    }

    // 餵食：餐桌擺上胡蘿蔔 → 她走過去坐下吃 3 秒 → 吃完才顯示拿到的 XP；升等的話再跳一段舞慶祝。
    // 中途被抓走的話 XP 照拿，只是不會說出來（由 checkMeal 收拾餐桌）。
    // - snack：true 時吃背包裡的零食，不佔今天的餵食次數。
    private func feed(snack: Bool = false) {
        setEverythingConcealed(false)
        guard pet.canAct, !scenery.mealInProgress else { return }
        guard case let .fed(xp, newLevel) = snack ? stats.eatSnack() : stats.feed() else {
            if !snack { pet.speech.say("full") }
            return
        }
        scenery.releaseAll(below: pet.window)
        scenery.use(scenery.dining, below: pet.window)
        pet.speech.say("meal")
        pet.walk(to: scenery.dining.x, hurry: true) { [weak self] in
            guard let self else { return }
            self.pet.speech.say("eat")
            self.pet.interlude(.eat) { [weak self] in
                self?.finishMeal(xp: xp, newLevel: newLevel)
            }
        }
    }

    private func finishMeal(xp: Int, newLevel: Int?) {
        scenery.release(scenery.dining, below: pet.window)
        if let newLevel {
            pet.speech.sayText("升到 Lv.\(newLevel) 了！戰鬥力 \(stats.power) ✨")
            pet.interlude(.dance)
        } else {
            pet.speech.sayText("+\(xp) XP！（\(stats.xp)/\(stats.xpNeeded)）")
        }
    }

    // 動畫迴圈每一幀呼叫：吃飯 / 打電腦 / 上床睡覺途中被抓走或改做別的事，就把家具收拾好。
    private func checkProps() {
        if !pet.isBusy { scenery.releaseAll(below: pet.window) }
        scenery.updateBed(sleeper: pet.action == .bed ? pet.window : nil)
    }

    // MARK: - 自己找事做

    // 自動模式換動作時偶爾呼叫：去角落坐好一陣子；電腦桌、床有擺出來的話，也可能過去。
    // 回傳 true 代表已經出發了。
    private func goOut() -> Bool {
        var choices = ["corner", "corner"]
        if scenery.isShown(scenery.computer) { choices.append("computer") }
        if scenery.isShown(scenery.bed) { choices.append("bed") }
        if scenery.isShown(scenery.clock) { choices.append("clock") }
        switch choices.randomElement() {
        case "computer": visit(scenery.computer, doing: .typing)
        case "bed": visit(scenery.bed, doing: .bed)
        case "clock": waterPlant()
        default: restInCorner()
        }
        return true
    }

    // 走到比較近的螢幕角落（偶爾去遠的那邊），面向畫面坐著發呆或打瞌睡，待上一兩分鐘。
    private func restInCorner() {
        guard let visible = NSScreen.main?.visibleFrame else { return }
        let width = pet.window.frame.width
        let left = visible.minX
        let right = visible.maxX - width
        var toLeft = pet.x - left < right - pet.x
        if Double.random(in: 0..<1) < 0.3 { toLeft.toggle() }
        pet.walk(to: toLeft ? left : right, facing: toLeft ? 1 : -1) { [weak self] in
            guard let self else { return }
            let nap = Double.random(in: 0..<1) < 0.35
            self.pet.speech.say(nap ? "sleep" : "corner", chance: self.pet.chatterChance, force: false)
            self.pet.interlude(nap ? .sleep : .sit, duration: .random(in: 40...120))
        }
    }

    // MARK: - 拖到家具上

    private var highlightedProp: Prop?

    // 她在 frame（她的視窗）的位置下面是哪件家具：用她身體中間、靠腳的那一點判斷，
    // 家具範圍往上多算一點，放在家具上方一點點也算。只看有擺出來、沒在用的家具。
    private func prop(under frame: NSRect) -> Prop? {
        let point = NSPoint(x: frame.midX, y: frame.minY + 20)
        return scenery.all.first { prop in
            prop !== scenery.monitor && scenery.isShown(prop) && !prop.inUse && prop.window.isVisible
                && prop.window.frame.insetBy(dx: -6, dy: -24).contains(point)
        }
    }

    private func highlightProp(under frame: NSRect?) {
        let target = frame.flatMap { prop(under: $0) }
        guard target !== highlightedProp else { return }
        highlightedProp?.window.setHighlighted(false)
        target?.window.setHighlighted(true)
        highlightedProp = target
    }

    // 放手時：在家具上的話，回傳落地後要做的事（吃飯、打電腦、上床睡覺、幫植物澆水）。
    private func dropAction(at frame: NSRect) -> (() -> Void)? {
        guard !pet.concealed, !scenery.mealInProgress, let prop = prop(under: frame) else { return nil }
        return { [weak self] in
            guard let self else { return }
            if prop === self.scenery.dining {
                self.feed()   // 今天餵滿了的話她會說吃不下
            } else if prop === self.scenery.computer {
                self.visit(prop, doing: .typing)
            } else if prop === self.scenery.bed {
                self.visit(prop, doing: .bed)
            } else if prop === self.scenery.clock {
                self.waterPlant()
            } else if prop === self.scenery.bookshelf {
                self.startDesktopVocab()
            }
        }
    }

    // 走到家具旁邊做事（打電腦、上床睡覺），時間長短用動作預設的。
    private func visit(_ prop: Prop, doing action: PetAction) {
        scenery.releaseAll(below: pet.window)
        scenery.use(prop, below: pet.window)
        pet.walk(to: prop.x) { [weak self] in
            guard let self else { return }
            self.pet.speech.say(action.rawValue, chance: 0.6, force: false)
            self.pet.interlude(action)
        }
    }

    // 走到時鐘（番茄或南瓜）旁邊澆水。澆水壺的蓮蓬頭在她視窗左邊算起 98 點的地方（面向右時）。
    // 站在植物左邊、面向右澆；左邊沒位置的話站到右邊、面向左澆。水落在哪裡看外觀（ClockLook.waterSpots）。
    private func waterPlant() {
        guard let visible = NSScreen.main?.visibleFrame else { return }
        let clock = scenery.clock
        let spots = ClockLook.current.waterSpots
        let spout: CGFloat = 98
        let width = pet.window.frame.width
        var x = clock.x + spots.left - spout
        var facing: CGFloat = 1
        if x < visible.minX {
            x = clock.x + spots.right - (width - spout)
            facing = -1
        }
        scenery.releaseAll(below: pet.window)
        scenery.use(clock, below: pet.window)
        pet.walk(to: x, facing: facing) { [weak self] in
            guard let self else { return }
            self.pet.speech.say("water", chance: 0.6, force: false)
            self.pet.interlude(.water)
        }
    }

    // MARK: - 地下城

    private func startRun(_ dungeon: Dungeon) {
        setEverythingConcealed(false)
        guard pet.canAct else { return }
        switch stats.startRun(dungeon) {
        case .noRunsLeft?:
            pet.speech.say("tired")
        case .busy?:
            break
        case nil:
            pet.speech.sayText("出發去\(dungeon.name)！遇到了\(dungeon.bossName)，看劍！⚔️")
            beginBattle(dungeon)
        }
    }

    // 在她旁邊叫出這個地下城的 boss，讓她面向 boss 開始砍。右邊放得下就放右邊，不然放左邊。
    private func beginBattle(_ dungeon: Dungeon) {
        guard let visible = NSScreen.main?.visibleFrame else { return }
        scenery.releaseAll(below: pet.window)
        let petWidth = pet.window.frame.width
        let bossWidth = BossWindow.artSize.width
        let reach: CGFloat = 92          // 劍尖大概在她視窗左邊算起 92 點的地方
        var x = pet.x
        var bossX = x + reach
        var facing: CGFloat = 1
        if bossX + bossWidth > visible.maxX {
            bossX = x + petWidth - reach - bossWidth
            facing = -1
            if bossX < visible.minX {   // 左邊也放不下：把她挪一下
                bossX = visible.minX
                x = bossX + bossWidth + reach - petWidth
            }
        }
        if x != pet.x { pet.show(at: NSPoint(x: x, y: visible.minY)) }
        let window = BossWindow(dungeon: dungeon, sprites: sprites, facingLeft: facing > 0)
        window.onClick = { [weak self] in self?.bossClicked() }
        window.onMoved = { [weak self] x in self?.bossMoved(to: x) }
        window.onSwipeDown = { [weak self] in self?.setBossHidden(true) }
        setBossHidden(false)
        window.setFrameOrigin(NSPoint(x: bossX, y: visible.minY))
        if !pet.concealed { window.order(.below, relativeTo: pet.window.windowNumber) }
        boss?.orderOut(nil)
        boss = window
        pet.startBattle(facing: facing)
    }

    // boss 被拖到新位置：她跑過去，站在原本那一側（放不下就換邊），boss 轉過來面向她。
    private func bossMoved(to bossX: CGFloat) {
        guard let visible = NSScreen.main?.visibleFrame, let boss else { return }
        let petWidth = pet.window.frame.width
        let reach: CGFloat = 92
        let leftX = bossX - reach                                        // 站在 boss 左邊、面向右
        let rightX = bossX + BossWindow.artSize.width + reach - petWidth // 站在 boss 右邊、面向左
        let fitsLeft = leftX >= visible.minX, fitsRight = rightX + petWidth <= visible.maxX
        let wasLeft = pet.x + petWidth / 2 < boss.frame.midX
        let left = wasLeft ? fitsLeft || !fitsRight : !(fitsRight || !fitsLeft)
        let x = min(max(left ? leftX : rightX, visible.minX), visible.maxX - petWidth)
        boss.setFacing(left: left)
        pet.moveBattle(to: x, facing: left ? 1 : -1)
    }

    // boss 往下拉：boss 和她一起藏起來，戰鬥照常進行；叫回來時一起出現。
    private func setBossHidden(_ on: Bool) {
        guard on != bossHidden else { return }
        bossHidden = on
        pet.setBattleHidden(on)
        guard let boss else { return }
        if on { boss.orderOut(nil) } else if !pet.concealed { boss.order(.below, relativeTo: pet.window.windowNumber) }
    }

    // 選單上點「戰鬥中」：把藏起來的 boss 和她叫回來。
    @objc private func showBoss() {
        setEverythingConcealed(false)
    }

    // 試打：跟真的冒險一樣叫出 boss 開打，15 秒後依現在的戰鬥力算一次勝負，但什麼都不記錄。
    private func startTrial(_ dungeon: Dungeon) {
        setEverythingConcealed(false)
        guard pet.canAct, stats.run == nil, trial == nil else { return }
        let now = Date()
        trial = (dungeon, now, now.addingTimeInterval(Self.trialSeconds))
        pet.speech.sayText("試打\(dungeon.bossName)！看劍！⚔️")
        beginBattle(dungeon)
    }

    // 你點了 boss：她馬上多砍一刀，冒險時間少 1 秒（試打的話是試打時間少 1 秒）。
    private func bossClicked() {
        guard pet.travel == .fighting, let boss else { return }
        pet.quickSlash()
        bossHit()
        if let t = trial {
            trial = (t.dungeon, t.startedAt, t.endsAt.addingTimeInterval(-1))
        } else {
            stats.shortenRun(by: 1)
        }
        boss.showTimeBonus("⏱ -1 秒")
    }

    // 她砍中一刀：傷害大概是戰鬥力上下浮動。
    private func bossHit() {
        let base = max(1, stats.power)
        boss?.hit(damage: Int.random(in: max(1, base * 3 / 4)...(base * 5 / 4 + 1)))
    }

    // 每一幀：血條跟著冒險進度往下掉。
    private func updateBoss() {
        guard let boss else { return }
        // 地面高度變了（Dock 出現 / 隱藏、換螢幕）就跟著貼地，跟她站在同一條線上
        if let floor = NSScreen.main?.visibleFrame.minY, boss.frame.minY != floor {
            boss.setFrameOrigin(NSPoint(x: boss.frame.minX, y: floor))
        }
        if let trial {
            let total = trial.endsAt.timeIntervalSince(trial.startedAt)
            boss.update(progress: 1 - trial.endsAt.timeIntervalSinceNow / total, time: CACurrentMediaTime())
            return
        }
        guard let run = stats.run, let dungeon = Dungeon.find(run.dungeonID) else { return }
        let remaining = run.endsAt.timeIntervalSinceNow
        boss.update(progress: 1 - remaining / dungeon.duration, time: CACurrentMediaTime())
    }

    // 試打時間到：用跟真的冒險一樣的成功率算勝負，只講結果，不給東西。
    private func checkTrial() {
        guard let trial, pet.travel == .fighting, Date() >= trial.endsAt else { return }
        self.trial = nil
        let won = Double.random(in: 0..<1) < trial.dungeon.successChance(power: stats.power)
        setBossHidden(false)   // 藏起來時打完了：一起出現，看結果、聽她報告
        let finishing = boss
        boss = nil
        pet.endBattle()
        if won {
            pet.speech.sayText("試打成功！打倒\(trial.dungeon.bossName)了～")
            pet.interlude(.dance)
        } else {
            pet.speech.sayText("試打輸了…\(trial.dungeon.bossName)好強")
            pet.interlude(.sit, duration: 6)
        }
        finishing?.finish(won: won) { _ = finishing }
    }

    // 動畫迴圈每一幀呼叫：她在外面、時間也到了，就結算並讓她跑回來報告。
    private func checkRun() {
        if trial != nil { return checkTrial() }
        guard pet.travel == .fighting, stats.runFinished,
              let result = stats.finishRun(outfits: sprites.manifest.outfits,
                                           rollMount: { self.stable.finishedRun($0, won: $1) },
                                           rollCoin: { self.slots.finishedRun() }) else { return }
        let won = result.reward != nil
        let coin = result.coin ? "還撿到一枚拉霸幣 🪙" : ""
        setBossHidden(false)   // 藏起來時打完了：一起出現，看結果、聽她報告
        let finishing = boss
        boss = nil
        pet.endBattle()
        switch result.reward {
        case .some where result.mount != nil:
            pet.speech.sayText("打倒\(result.dungeon.bossName)了！「\(result.mount!.name)」說要跟我們一起走！🎉\(coin)")
            pet.interlude(.dance)
        case .outfit(_, let name)?:
            pet.speech.sayText("打倒\(result.dungeon.bossName)了！拿到「\(name)」✨\(coin)")
            pet.interlude(.dance)
        case .snack?:
            pet.speech.sayText("打倒\(result.dungeon.bossName)了！撿到零食～\(coin)")
            pet.interlude(.dance)
        case nil:
            if result.coin {
                pet.speech.sayText("輸給\(result.dungeon.bossName)了…不過撿到一枚拉霸幣 🪙")
            } else {
                pet.speech.say("lose")
            }
            pet.interlude(.sit, duration: 6)
        }
        if let finishing {
            finishing.finish(won: won) { _ = finishing }   // 動畫做完才放掉視窗
        }
    }

    @objc private func openStatus() {
        statusWindow.show()
    }

    @objc private func openWardrobe() {
        wardrobeWindow.show()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - 動畫迴圈

    // 動畫更新頻率：她在動（走路、跑、被拖、在空中）時每秒 30 次（跑步圖一秒 16 格，30 次夠順，又比 60 次省一半 CPU）；
    // 站著、坐著、睡覺、打字、跳舞、打 boss 時，圖一秒最多換 10 格左右，每秒 20 次就夠，省下大部分 CPU。
    private static let movingInterval = 1.0 / 30.0
    private static let stillInterval = 1.0 / 20.0
    private static let stillDelay = 0.5   // 停下來這麼久才降速，避免走走停停時一直切換
    private var stillSince: Double?

    private func startAnimating(interval: Double = movingInterval) {
        timer?.invalidate()
        // 用實際經過的時間計算，就算掉幀或降速，速度也一致。
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = CACurrentMediaTime()
                let dt = min(now - self.lastTick, 1.0 / 10.0)   // 避免卡頓後瞬移
                self.lastTick = now
                if !self.pet.concealed {   // 藏起來時暫停；冒險時間到了等顯示回來才回家
                    self.pet.tick(dt: dt)
                    if self.vocabCard.isVisible { self.vocabCard.follow(self.pet.window.frame) }
                    self.updateBoss()
                    self.checkRun()
                    self.checkProps()
                }
                self.adjustFrameRate(now: now)
            }
        }
        // .common 模式：打開選單、拖曳時動畫也不會停。
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // 她靜止一陣子（或藏起來）就降到每秒 20 次；一動起來馬上回到 30 次。
    private func adjustFrameRate(now: Double) {
        let still = pet.concealed || pet.isStill
        if still { stillSince = stillSince ?? now } else { stillSince = nil }
        let wanted = still && now - (stillSince ?? now) >= Self.stillDelay ? Self.stillInterval : Self.movingInterval
        if let timer, timer.timeInterval != wanted { startAnimating(interval: wanted) }
    }
}
