import Foundation

// MARK: - JSON 取值助手（设备返回的字段类型并不完全固定，这里用宽松解析）

func jStr(_ v: Any?) -> String {
    if let s = v as? String { return s }
    if let n = v as? NSNumber { return n.stringValue }
    return ""
}

func jInt(_ v: Any?) -> Int? {
    if let n = v as? NSNumber { return n.intValue }
    if let s = v as? String { return Int(s) }
    return nil
}

func jDouble(_ v: Any?) -> Double? {
    if let n = v as? NSNumber { return n.doubleValue }
    if let s = v as? String { return Double(s) }
    return nil
}

func jBool(_ v: Any?) -> Bool? {
    if let b = v as? Bool { return b }
    if let n = v as? NSNumber { return n.boolValue }
    if let s = v as? String {
        let t = s.lowercased()
        if ["1", "true", "on", "yes"].contains(t) { return true }
        if ["0", "false", "off", "no"].contains(t) { return false }
    }
    return nil
}

func jDict(_ v: Any?) -> [String: Any]? { v as? [String: Any] }

func jDicts(_ v: Any?) -> [[String: Any]] {
    (v as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
}

func jStrings(_ v: Any?) -> [String] {
    (v as? [Any])?.compactMap { $0 as? String } ?? []
}

extension Dictionary where Key == String, Value == Any {
    var isOK: Bool { jBool(self["ok"]) ?? false }
    var replyText: String { jStr(self["reply"]) }
}

// MARK: - 模型

struct ServiceFlags: Equatable {
    var wifi: Bool
    var bt: Bool
    var adb: Bool
    var ssh: Bool
    var snd: Bool
    var vib: Bool

    init(_ d: [String: Any]?) {
        let x = d ?? [:]
        wifi = jBool(x["wifi"]) ?? false
        bt = jBool(x["bt"]) ?? false
        adb = jBool(x["adb"]) ?? false
        ssh = jBool(x["ssh"]) ?? false
        snd = jBool(x["snd"]) ?? false
        // v1.3.1：vib 由设备端新增；旧响应缺失该字段时按开启处理（不影响其它字段的宽松解析）
        vib = jBool(x["vib"]) ?? true
    }

    func value(for key: String) -> Bool {
        switch key {
        case "wifi": return wifi
        case "bt": return bt
        case "adb": return adb
        case "ssh": return ssh
        case "snd": return snd
        case "vib": return vib
        default: return false
        }
    }
}

struct BatteryInfo {
    let status: String
    let capacity: Int?
    let voltageMV: Int?
    let usbOnline: Bool

    init(_ d: [String: Any]?) {
        let x = d ?? [:]
        status = jStr(x["status"])
        capacity = jInt(x["capacity"])
        voltageMV = jInt(x["voltage_mv"])
        usbOnline = jBool(x["usb_online"]) ?? false
    }

    var summary: String {
        var parts: [String] = []
        if let c = capacity { parts.append("\(c)%") }
        if let v = voltageMV { parts.append(String(format: "%.2fV", Double(v) / 1000.0)) }
        if !status.isEmpty { parts.append(status) }
        return parts.joined(separator: " · ")
    }
}

struct WifiStatus {
    let iface: String
    let connected: Bool
    let ssid: String
    let ip: String
    let gateway: String
    let signal: String
    let freq: String
    let mac: String

    init(_ d: [String: Any]?) {
        let x = d ?? [:]
        iface = jStr(x["iface"])
        connected = jBool(x["connected"]) ?? false
        ssid = jStr(x["ssid"])
        ip = jStr(x["ip"])
        gateway = jStr(x["gateway"])
        signal = jStr(x["signal"])
        freq = jStr(x["freq"])
        mac = jStr(x["mac"])
    }
}

struct WifiNetwork: Identifiable, Hashable {
    let id = UUID()
    let ssid: String
    let signal: String
    let security: String
    let freq: String
    let bssid: String

    init(_ d: [String: Any]) {
        ssid = jStr(d["ssid"])
        signal = jStr(d["signal"])
        security = jStr(d["security"])
        freq = jStr(d["freq"])
        bssid = jStr(d["bssid"])
    }
}

struct SysInfo {
    let hostname: String
    let kernel: String
    let machine: String
    let uptime: String
    let load: String
    let memTotalKB: Int
    let memAvailKB: Int
    let tempC: Double?
    let rootTotalMB: Int
    let rootFreeMB: Int
    let mmcTotalMB: Int
    let mmcFreeMB: Int
    let model: String
    let ip: String
    let wifi: WifiStatus?

    init(_ d: [String: Any]?) {
        let x = d ?? [:]
        hostname = jStr(x["hostname"])
        kernel = jStr(x["kernel"])
        machine = jStr(x["machine"])
        uptime = jStr(x["uptime"])
        load = jStr(x["load"])
        memTotalKB = jInt(x["mem_total_kb"]) ?? 0
        memAvailKB = jInt(x["mem_avail_kb"]) ?? 0
        tempC = jDouble(x["temp_c"])
        rootTotalMB = jInt(x["root_total_mb"]) ?? 0
        rootFreeMB = jInt(x["root_free_mb"]) ?? 0
        mmcTotalMB = jInt(x["mmc_total_mb"]) ?? 0
        mmcFreeMB = jInt(x["mmc_free_mb"]) ?? 0
        model = jStr(x["model"])
        ip = jStr(x["ip"])
        wifi = x["wifi"] == nil ? nil : WifiStatus(jDict(x["wifi"]))
    }
}

struct DeviceStatus {
    let host: String
    let role: String
    let handshakeText: String
    let protocols: [String]
    let battery: BatteryInfo?
    let wifiIP: String
    let wifiSSID: String
    let wifiUp: Bool
    let services: ServiceFlags
    /// /api/status 是否真的带有 services 对象；旧固件缺少该字段时服务开关保持不可用。
    let hasServices: Bool
    let btHW: Bool
    let sys: SysInfo?

    init(_ d: [String: Any]) {
        host = jStr(d["host"])
        let link = jDict(d["link"]) ?? [:]
        role = jStr(link["role"])
        let hs = jDict(link["handshake"]) ?? [:]
        handshakeText = jStr(hs["text"])
        protocols = jStrings(hs["protocols"])
        battery = link["battery"] == nil ? nil : BatteryInfo(jDict(link["battery"]))
        let lw = jDict(link["wifi"]) ?? [:]
        wifiIP = jStr(lw["ip"])
        wifiUp = jBool(lw["up"]) ?? false
        let sysDict = jDict(d["sys"]) ?? [:]
        sys = SysInfo(sysDict)
        wifiSSID = jStr(jDict(sysDict["wifi"])?["ssid"])
        let svc = jDict(d["services"])
        services = ServiceFlags(svc)
        hasServices = svc != nil
        btHW = jBool(d["bt_hw"]) ?? false
    }
}

struct StoragePartition: Identifiable {
    let id = UUID()
    let num: Int
    let dev: String
    let size: String
    let name: String
    let mount: String
    let fstype: String

    init(_ d: [String: Any]) {
        num = jInt(d["num"]) ?? 0
        dev = jStr(d["dev"])
        size = jStr(d["size"])
        name = jStr(d["name"])
        mount = jStr(d["mount"])
        fstype = jStr(d["fstype"])
    }
}

struct StorageInfo {
    let totalSize: String
    let totalBytes: Int64
    let partitions: [StoragePartition]

    init(_ d: [String: Any]) {
        totalSize = jStr(d["total_size"])
        totalBytes = (d["total_bytes"] as? NSNumber)?.int64Value ?? 0
        partitions = jDicts(d["partitions"]).map { StoragePartition($0) }
    }
}

struct BtConnection: Identifiable {
    let id = UUID()
    let addr: String
    let state: String

    init(_ d: [String: Any]) {
        addr = jStr(d["addr"])
        state = jStr(d["state"])
    }
}

struct BtStatus {
    let present: Bool
    let up: Bool
    let running: Bool
    let mac: String
    let name: String
    let connections: [BtConnection]

    init(_ d: [String: Any]?) {
        let x = d ?? [:]
        present = jBool(x["present"]) ?? false
        up = jBool(x["up"]) ?? false
        running = jBool(x["running"]) ?? false
        mac = jStr(x["mac"])
        name = jStr(x["name"])
        connections = jDicts(x["connections"]).map { BtConnection($0) }
    }
}

struct BtDevice: Identifiable, Hashable {
    let id = UUID()
    let addr: String
    let name: String

    init(_ d: [String: Any]) {
        addr = jStr(d["addr"])
        name = jStr(d["name"])
    }
}

struct VolumeState {
    let ok: Bool
    let level: Int
    let percent: Int
    let raw: Int
    let muted: Bool
    let reply: String

    init(_ d: [String: Any]) {
        ok = jBool(d["ok"]) ?? false
        level = jInt(d["level"]) ?? 0
        percent = jInt(d["percent"]) ?? 0
        raw = jInt(d["raw"]) ?? 0
        muted = jBool(d["muted"]) ?? false
        reply = jStr(d["reply"])
    }
}

struct BrightState {
    let ok: Bool
    let raw: Int
    let percent: Int
    let min: Int
    let max: Int
    let reply: String

    init(_ d: [String: Any]) {
        ok = jBool(d["ok"]) ?? false
        raw = jInt(d["raw"]) ?? 0
        percent = jInt(d["percent"]) ?? 0
        min = jInt(d["min"]) ?? 0
        max = jInt(d["max"]) ?? 255
        reply = jStr(d["reply"])
    }
}

struct ExecResult {
    let ok: Bool
    let rc: Int?
    let out: String
    let reply: String

    init(_ d: [String: Any]) {
        ok = jBool(d["ok"]) ?? false
        rc = jInt(d["rc"])
        out = jStr(d["out"])
        reply = jStr(d["reply"])
    }
}
