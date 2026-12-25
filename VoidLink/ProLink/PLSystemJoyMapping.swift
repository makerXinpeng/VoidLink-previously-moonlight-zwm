import Foundation

enum SystemJoyKind: String {
    case left, right, pair

    init?(category: String, name: String = "") {
        let labels = [category, name].map { $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }
        if labels.contains(where: { $0 == "al-j20-l" || $0.hasPrefix("nintendo switch joy-con (l)") }) {
            self = .left
        } else if labels.contains(where: { $0 == "al-j20-r" || $0.hasPrefix("nintendo switch joy-con (r)") }) {
            self = .right
        } else if labels.contains(where: { $0.hasPrefix("nintendo switch joy-con (l/r)") }) {
            self = .pair
        } else {
            return nil
        }
    }

    var model: PadKind {
        switch self {
        case .left: return .left
        case .right: return .right
        case .pair: return .pro
        }
    }

    var title: String {
        switch self {
        case .left: return "系统 Joy-Con 左"
        case .right: return "系统 Joy-Con 右"
        case .pair: return "系统 Joy-Con · 已合一"
        }
    }

    // A/B/X/Y on a system single are south/west/east/north. The pair is in
    // the Nintendo printed layout. Normalize to the same upright frame as BLE.
    func upright(_ frame: JoyFrame) -> JoyFrame {
        if self == .pair { return frame }
        let faces: [ProButton: ProButton] = self == .left
            ? [.a: .left, .b: .up, .x: .down, .y: .right]
            : [.a: .a, .b: .b, .x: .x, .y: .y]
        var buttons = Set<ProButton>()
        for key in frame.keys {
            if let face = faces[key] {
                buttons.insert(face)
            } else {
                switch key {
                case .l: buttons.insert(.sl)
                case .r: buttons.insert(.sr)
                case .ls: buttons.insert(self == .left ? .ls : .rs)
                case .plus: buttons.insert(self == .left ? .minus : .plus)
                case .home: buttons.insert(self == .left ? .capture : .home)
                case .zl where self == .left: buttons.insert(.zl)
                case .zr where self == .right: buttons.insert(.zr)
                default: break
                }
            }
        }
        let (x, y) = (frame.left.x, frame.left.y)
        return JoyFrame(keys: buttons,
                        left: self == .left ? SIMD2(y, -x) : .zero,
                        right: self == .right ? SIMD2(-y, x) : .zero)
    }
}
