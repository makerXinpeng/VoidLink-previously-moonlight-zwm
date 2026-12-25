import Foundation

@main struct SystemJoyTests {
    static func main() {
        let lhs = UUID(), rhs = UUID(), pro = UUID(), newer = UUID()
        precondition(SystemJoyKind(category: "Nintendo Switch Joy-Con (L) v1") == .left)
        precondition(SystemJoyKind(category: "Nintendo Switch Joy-Con (R)") == .right)
        precondition(SystemJoyKind(category: "Nintendo Switch Joy-Con (L/R)") == .pair)
        precondition(SystemJoyKind(category: "Nintendo Switch Pro Controller") == nil)
        precondition(SystemJoyKind(category: "Nintendo Switch Joy-Con 2 (L)") == nil)
        precondition(SystemJoyKind(category: "Generic Gamepad", name: "AL-J20-L") == .left)
        let physicalLeft = SystemJoyKind.left.upright(JoyFrame(keys: [.a,.b,.x,.y,.l,.r,.plus,.ls], left: SIMD2(0.5,-0.8)))
        let physicalRight = SystemJoyKind.right.upright(JoyFrame(keys: [.a,.zr,.plus,.ls,.home], left: SIMD2(-1,0)))
        precondition(physicalLeft.keys == [.up,.down,.left,.right,.sl,.sr,.minus,.ls])
        precondition(physicalRight.keys == [.a,.zr,.plus,.rs,.home])
        let l = PhysicalPad(id: lhs, kind: .left, frame: physicalLeft, family: .systemJoy)
        let r = PhysicalPad(id: rhs, kind: .right, frame: physicalRight, family: .systemJoy)
        let p = PhysicalPad(id: pro, kind: .pro, frame: JoyFrame(keys: [.gl]))
        let n = PhysicalPad(id: newer, kind: .right, frame: JoyFrame(keys: [.c]))
        let leftOnly = JoyRouting.players([l],joined:true)[0].frame
        precondition(leftOnly.left == SIMD2(0.5,-0.8) && leftOnly.keys.isSuperset(of:[.a,.b,.x,.y,.plus,.l,.r]))
        let rightOnly = JoyRouting.players([r],joined:true)[0].frame
        precondition(rightOnly.left == SIMD2(-1,0) && rightOnly.keys.contains(.ls) && rightOnly.keys.contains(.b))
        let together = JoyRouting.players([l,r,p], joined: true)
        precondition(together.map(\.ids) == [[lhs,rhs],[pro]])
        precondition(together[0].frame.left == SIMD2(-0.8,-0.5) && together[0].frame.right == SIMD2(0,-1))
        precondition(together[0].frame.keys.contains(.minus) && !together[0].frame.keys.contains(.sl))
        precondition(together[1].frame.keys == [.gl])
        let independent = JoyRouting.players([l,r,p], joined: false)
        precondition(independent.map(\.ids) == [[lhs],[rhs],[pro]])
        precondition(independent[0].frame == leftOnly && independent[1].frame == rightOnly)
        precondition(JoyRouting.players([l,n,p],joined:true).map(\.ids) == [[lhs],[newer],[pro]])
        let opaquePair = PhysicalPad(id: lhs, kind: .pro, frame: SystemJoyKind.pair.upright(together[0].frame), family: .systemJoy)
        precondition(JoyRouting.players([opaquePair,p],joined:false).map(\.ids) == [[lhs],[pro]])
        print("PASS: J20 system identity, horizontal remapping, single L/R, joined/split, system combined, Pro 2 coexistence")
    }
}
