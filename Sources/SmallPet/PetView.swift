// PetView.swift —— 負責「畫出寵物」以及「處理滑鼠互動」的自訂 View。
//
// 畫面由好幾層 CALayer 疊成：最底下是本體（髮型 / 衣服各自一層），上面依序是各部位的服裝。
// 每一層都換成同一個動作、同一格的圖，所以衣服會跟著身體一起動。
import AppKit

final class PetView: NSView {

    private let sprites: SpriteLibrary

    // 所有圖層的容器；面向左邊時把整個容器水平翻轉。
    private let spriteRoot = CALayer()
    private var bodyLayers: [CALayer] = []              // 本體的各層（見 SpriteLibrary.bodyLayers）
    private var outfitLayers: [String: CALayer] = [:]   // 部位 id → 圖層

    // 目前顯示的狀態，沒變就不重設圖片。
    private var shownAction: PetAction?
    private var shownFrame = -1
    private var outfits: [String: String] = [:]
    private var look: Look

    // 吃的是你拖過來的檔案：手上的胡蘿蔔換成文件 / 資料夾。nil = 平常的胡蘿蔔。
    var fileFood: FileFood? {
        didSet { if fileFood != oldValue { refreshImages() } }
    }

    // 騎在坐騎上時跟著牠上下晃（點）。
    var bob: CGFloat = 0 {
        didSet {
            guard bob != oldValue else { return }
            withoutAnimation { spriteRoot.position.y = bounds.midY + bob }
        }
    }

    var facingLeft = false {
        didSet {
            guard facingLeft != oldValue else { return }
            withoutAnimation {
                spriteRoot.transform = facingLeft ? CATransform3DMakeScale(-1, 1, 1) : CATransform3DIdentity
            }
        }
    }

    // 滑鼠事件交給外部（Pet）處理。
    var onDragBegan: (() -> Void)?
    var onDragMoved: ((_ windowOrigin: NSPoint) -> Void)?   // 視窗應該移到的螢幕座標
    var onDragEnded: (() -> Void)?
    var onClick: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var onRightClick: ((NSEvent) -> Void)?

    // 把檔案拖到她身上：onFilesHover 回傳現在吃不吃得下（吃不下的話，拖著不放時會一直再問）。
    var onFilesHover: (([URL]) -> Bool)?
    var onFilesLeave: (() -> Void)?
    var onFilesDrop: (([URL]) -> Void)?

    init(frame: NSRect, sprites: SpriteLibrary) {
        self.sprites = sprites
        self.look = sprites.defaultLook
        super.init(frame: frame)

        wantsLayer = true
        spriteRoot.frame = bounds
        layer?.addSublayer(spriteRoot)

        registerForDraggedTypes([.fileURL])

        // 本體在最下面，服裝依 manifest 的 slots 順序往上疊。
        for _ in 0..<sprites.bodyLayerCount {
            let l = CALayer()
            setupImageLayer(l)
            bodyLayers.append(l)
        }
        for slot in sprites.manifest.slots {
            let l = CALayer()
            setupImageLayer(l)
            // 錨點服裝的矩陣以畫布左下角為原點（跟產生器一樣），所以圖層的支點也放在左下角
            l.anchorPoint = .zero
            l.position = .zero
            outfitLayers[slot.id] = l
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupImageLayer(_ l: CALayer) {
        l.frame = bounds
        l.contentsGravity = .resizeAspect
        spriteRoot.addSublayer(l)
    }

    // MARK: - 更新畫面

    // 顯示某個動作的某一格。
    func show(_ action: PetAction, frame: Int) {
        guard action != shownAction || frame != shownFrame else { return }
        shownAction = action
        shownFrame = frame
        refreshImages()
    }

    // 換髮型 / 衣服。
    func setLook(_ look: Look) {
        self.look = look
        refreshImages()
    }

    // 換裝：部位 id → 服裝 id。
    func setOutfits(_ equipped: [String: String]) {
        outfits = equipped
        refreshImages()
    }

    private func refreshImages() {
        guard let action = shownAction else { return }
        withoutAnimation {
            var images = sprites.bodyLayers(look, items: outfits, action, shownFrame)
            if action == .eat, let food = fileFood, let held = sprites.fileFoodLayer(look, food, shownFrame) {
                images[images.count - 1] = held
            }
            for (i, layer) in bodyLayers.enumerated() {
                layer.contents = i < images.count ? images[i] : nil
            }
            // 視窗不是 112 點大時，矩陣的位移要跟著縮放
            let k = bounds.width / sprites.canvasSize.width
            for (slot, layer) in outfitLayers {
                // 作戰武器（hand）只有在地下城打 boss 時才拿出來
                // 插畫角色沒有對應的服裝圖，一律不畫
                let id = sprites.manifest.illustrated || (slot == "hand" && action != .attack) ? nil : outfits[slot]
                if let outfit = id.flatMap(sprites.outfit), outfit.anchor != nil {
                    // 只畫一張的服裝（帽子、眼鏡…）：套上這一格的矩陣，跟著頭 / 上半身 / 手動
                    let shown = sprites.anchored(outfit, action, shownFrame)
                    layer.contents = shown?.image
                    if let t = shown?.transform {
                        layer.setAffineTransform(CGAffineTransform(a: t.a, b: t.b, c: t.c, d: t.d, tx: t.tx * k, ty: t.ty * k))
                    }
                } else {
                    layer.setAffineTransform(.identity)
                    layer.contents = id.flatMap { sprites.outfitFrame($0, action, shownFrame) }
                }
                // 翅膀在正面時是在她身後：疊到本體下面，長髮才會蓋在翅膀前面
                layer.zPosition = id.map { sprites.isBehind($0, action, shownFrame) } == true ? -1 : 0
            }
        }
    }

    // CALayer 改屬性預設會有 0.25 秒的淡入淡出，逐格動畫不需要。
    private func withoutAnimation(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    // MARK: - 滑鼠互動

    // 按下時滑鼠在視窗內的位置，拖曳時讓這個點一直黏在游標下。
    private var grabOffset: NSPoint?
    private var didDrag = false

    override func mouseDown(with event: NSEvent) {
        grabOffset = event.locationInWindow
        didDrag = false
        if event.clickCount == 2 { onDoubleClick?() }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let grab = grabOffset else { return }
        if !didDrag {
            didDrag = true
            onDragBegan?()
        }
        // 用螢幕座標計算，視窗移動時也不會累積誤差。
        let mouse = NSEvent.mouseLocation
        onDragMoved?(NSPoint(x: mouse.x - grab.x, y: mouse.y - grab.y))
    }

    override func mouseUp(with event: NSEvent) {
        if didDrag {
            onDragEnded?()
        } else if event.clickCount == 1 {
            onClick?()
        }
        grabOffset = nil
        didDrag = false
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?(event)
    }

    // MARK: - 拖檔案進來

    private var hoveringFiles: [URL] = []
    private var acceptsFiles = false

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        hoveringFiles = Self.files(in: sender)
        acceptsFiles = false
        return draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard !hoveringFiles.isEmpty else { return [] }
        if !acceptsFiles { acceptsFiles = onFilesHover?(hoveringFiles) ?? false }
        guard acceptsFiles else { return [] }
        // 不回傳 .delete / .move：檔案由我們自己確認後再移，不讓來源 App 先動手
        return sender.draggingSourceOperationMask.contains(.generic) ? .generic
             : sender.draggingSourceOperationMask.intersection(.copy)
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        hoveringFiles = []
        acceptsFiles = false
        onFilesLeave?()
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let files = hoveringFiles
        let accepted = acceptsFiles
        hoveringFiles = []
        acceptsFiles = false
        guard accepted, !files.isEmpty else {
            onFilesLeave?()
            return false
        }
        onFilesDrop?(files)
        return true
    }

    private static func files(in info: any NSDraggingInfo) -> [URL] {
        let objects = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        return (objects as? [NSURL] ?? []).compactMap { $0.filePathURL }
    }
}
