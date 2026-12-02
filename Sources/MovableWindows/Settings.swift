import Foundation
import CoreGraphics

final class Settings {
    static let shared = Settings()
    private let d = UserDefaults.standard

    private init() {
        d.register(defaults: [
            "snapOnDrag": true,
            "learnSizes": true,
            "stageManagerReserve": true,
            "stageSize": 190,
            "modifierDrag": true,
            "unsnapRestore": true,
            "haptics": true,
            "moveAcrossDisplays": true,
            "hideIcon": false,
        ])
    }

    var snapOnDrag: Bool { get { d.bool(forKey: "snapOnDrag") } set { d.set(newValue, forKey: "snapOnDrag") } }
    var learnSizes: Bool { get { d.bool(forKey: "learnSizes") } set { d.set(newValue, forKey: "learnSizes") } }
    var stageManagerReserve: Bool { get { d.bool(forKey: "stageManagerReserve") } set { d.set(newValue, forKey: "stageManagerReserve") } }
    var stageSize: Int { get { d.integer(forKey: "stageSize") } set { d.set(newValue, forKey: "stageSize") } }
    var modifierDrag: Bool { get { d.bool(forKey: "modifierDrag") } set { d.set(newValue, forKey: "modifierDrag") } }
    var unsnapRestore: Bool { get { d.bool(forKey: "unsnapRestore") } set { d.set(newValue, forKey: "unsnapRestore") } }
    var haptics: Bool { get { d.bool(forKey: "haptics") } set { d.set(newValue, forKey: "haptics") } }
    /// Rectangle's "subsequent execution: move across displays" (what you had set).
    var moveAcrossDisplays: Bool { get { d.bool(forKey: "moveAcrossDisplays") } set { d.set(newValue, forKey: "moveAcrossDisplays") } }

    var hideIcon: Bool { get { d.bool(forKey: "hideIcon") } set { d.set(newValue, forKey: "hideIcon") } }

    // MARK: Learned sizes — fractional rects within the usable area, keyed by action.

    func learned(_ action: WindowAction) -> CGRect? {
        guard let a = d.array(forKey: "learned.\(action.rawValue)") as? [Double], a.count == 4 else { return nil }
        return CGRect(x: a[0], y: a[1], width: a[2], height: a[3])
    }

    func setLearned(_ action: WindowAction, _ r: CGRect?) {
        if let r = r {
            d.set([r.minX, r.minY, r.width, r.height].map { Double($0) }, forKey: "learned.\(action.rawValue)")
        } else {
            d.removeObject(forKey: "learned.\(action.rawValue)")
        }
    }

    var learnedActions: [WindowAction] {
        WindowAction.allCases.filter { learned($0) != nil }
    }
}
