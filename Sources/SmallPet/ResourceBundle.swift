// ResourceBundle.swift —— 找到裝著圖片和台詞的資源包。
//
// make-app.sh 把 SmallPet_SmallPet.bundle 放在 SmallPet.app/Contents/Resources。SwiftPM 自動產生的 Bundle.module
// 會不會去那裡找，要看編譯用的 Swift 版本；有的版本只找 .app 最外層，打包後一啟動就當掉。
// 所以先自己找 Contents/Resources，找不到（swift run）才用 Bundle.module。
import Foundation

extension Bundle {
    static let resources: Bundle = {
        if let url = Bundle.main.resourceURL?.appendingPathComponent("SmallPet_SmallPet.bundle"),
           let bundle = Bundle(url: url) {
            return bundle
        }
        return .module
    }()
}
