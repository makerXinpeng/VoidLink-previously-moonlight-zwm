import Foundation
import CoreBluetooth

// Service discovery for the documented J20 configuration endpoint. No payloads
// are sent, and detected services are never registered as a player.
final class J20Probe: NSObject, Identifiable, CBPeripheralDelegate {
    static let config = CBUUID(string: "D7F010E0-660D-46E9-96C3-19C4148BDAB5")
    static let alternateConfig = CBUUID(string: "00010203-0405-0607-0809-0A0B0C0D1912")
    static let hid = CBUUID(string: "1812")
    let device: CBPeripheral
    let name: String
    var id: UUID { device.identifier }
    var detail: String
    private weak var central: CBCentralManager?
    private var timer: Timer?
    private var servicesToCheck = Set<CBUUID>()
    private var findings = [String]()
    private(set) var finished = false

    static func recognizes(_ name: String?) -> Bool {
        guard let name else { return false }
        return ["AL-J20-L", "AL-J20-R"].contains(name.uppercased().trimmingCharacters(in: .whitespacesAndNewlines))
    }

    init(_ device: CBPeripheral, name: String, advertised: [CBUUID]) {
        self.device = device
        self.name = name
        if advertised.contains(Self.config) || advertised.contains(Self.alternateConfig) {
            detail = "广播包含 KeyLinker 配置服务"
        } else if advertised.contains(Self.hid) {
            detail = "广播包含标准 HID 服务，待确认"
        } else {
            detail = "已发现广播，待检查服务"
        }
    }

    func start(_ central: CBCentralManager) {
        guard timer == nil, device.state == .disconnected || device.state == .connected else { return }
        self.central = central
        finished = false
        findings.removeAll()
        servicesToCheck.removeAll()
        detail = "正在读取蓝牙服务…"
        device.delegate = self
        let clock = Timer(timeInterval: 8, repeats: false) { [weak self] _ in
            self?.complete("探测超时。让 J20 重新进入配对模式再试。")
        }
        timer = clock
        RunLoop.main.add(clock, forMode: .common)
        if device.state == .connected { connected() }
        else { central.connect(device) }
    }

    func connected() {
        guard timer != nil else { return }
        device.discoverServices(nil)
    }

    func lost(_ explanation: String) {
        if !finished && timer != nil { complete(explanation) }
    }

    func finish() {
        if timer != nil { complete("已停止探测") }
    }

    private func complete(_ result: String) {
        detail = result
        finished = true
        timer?.invalidate()
        timer = nil
        if device.delegate === self { device.delegate = nil }
        if central?.state == .poweredOn && device.state != .disconnected {
            central?.cancelPeripheralConnection(device)
        }
        central = nil
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === device, timer != nil else { return }
        guard error == nil else { complete("系统未允许读取蓝牙服务。"); return }
        let ids = (peripheral.services ?? []).map(\.uuid)
        let config = ids.contains(Self.config) || ids.contains(Self.alternateConfig)
        let hid = ids.contains(Self.hid)
        var note: String
        if hid {
            note = "发现标准 HID 服务。游戏输入仍需系统识别或实测。"
        } else if config {
            note = "已连接 KeyLinker 配置通道，未发现标准 HID 输入服务。"
        } else {
            note = "已读取服务，未发现标准 HID 或已知 KeyLinker 服务。"
        }
        if !ids.isEmpty { note += "\n" + ids.map(\.uuidString).joined(separator: ", ") }
        findings = [note]
        let selected = (peripheral.services ?? []).filter { [Self.hid, Self.config, Self.alternateConfig].contains($0.uuid) }
        servicesToCheck = Set(selected.map(\.uuid))
        if selected.isEmpty {
            complete(note)
        } else {
            for service in selected { peripheral.discoverCharacteristics(nil, for: service) }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === device, timer != nil, servicesToCheck.remove(service.uuid) != nil else { return }
        if error != nil {
            findings.append("\(service.uuid) · 无法读取特征列表")
        } else if service.uuid == Self.hid {
            let chars = service.characteristics ?? []
            let map = chars.contains { $0.uuid == CBUUID(string: "2A4B") }
            let reports = chars.filter { $0.uuid == CBUUID(string: "2A4D") && $0.properties.contains(.notify) }.count
            findings.append("HID 报告描述可见：\(map ? "是" : "否") · 可通知的报告特征：\(reports)")
        } else {
            let chars = service.characteristics ?? []
            let ids = chars.map { $0.uuid.uuidString }.joined(separator: ", ")
            findings.append("配置特征：\(ids.isEmpty ? "不可见" : ids)")
        }
        if servicesToCheck.isEmpty { complete(findings.joined(separator: "\n")) }
    }
}
