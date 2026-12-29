import Foundation
import IOKit

/// Minimal read-only client for the Apple System Management Controller.
/// Works without root on Apple Silicon. Reads are instantaneous, unlike the
/// AppleSmartBattery registry entry, which macOS refreshes only every ~30-60 s.
final class SMC {
    struct Version { var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0, reserved: UInt8 = 0; var release: UInt16 = 0 }
    struct PLimitData { var version: UInt16 = 0, length: UInt16 = 0; var cpu: UInt32 = 0, gpu: UInt32 = 0, mem: UInt32 = 0 }
    struct KeyInfo { var dataSize: UInt32 = 0; var dataType: UInt32 = 0; var dataAttributes: UInt8 = 0 }
    struct Param {
        var key: UInt32 = 0
        var vers = Version()
        var pLimit = PLimitData()
        var keyInfo = KeyInfo()
        var padding: UInt16 = 0
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8)
            = (0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0)
    }

    struct Value {
        let type: String
        let data: [UInt8]

        /// Numeric interpretation for the types the power keys use.
        var double: Double? {
            switch type {
            case "flt ":
                guard data.count >= 4 else { return nil }
                return Double(Float(bitPattern: UInt32(data[0]) | UInt32(data[1]) << 8 | UInt32(data[2]) << 16 | UInt32(data[3]) << 24))
            case "ui8 ", "flag": return data.first.map(Double.init)
            case "si8 ": return data.first.map { Double(Int8(bitPattern: $0)) }
            case "ui16": return data.count >= 2 ? Double(UInt16(data[0]) | UInt16(data[1]) << 8) : nil
            case "si16": return data.count >= 2 ? Double(Int16(bitPattern: UInt16(data[0]) | UInt16(data[1]) << 8)) : nil
            case "ui32": return data.count >= 4 ? Double(UInt32(data[0]) | UInt32(data[1]) << 8 | UInt32(data[2]) << 16 | UInt32(data[3]) << 24) : nil
            case "si32": return data.count >= 4 ? Double(Int32(bitPattern: UInt32(data[0]) | UInt32(data[1]) << 8 | UInt32(data[2]) << 16 | UInt32(data[3]) << 24)) : nil
            default: return nil
            }
        }
    }

    private var conn: io_connect_t = 0
    private var infoCache: [UInt32: KeyInfo] = [:]

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &conn) == kIOReturnSuccess else { return nil }
    }

    deinit { if conn != 0 { IOServiceClose(conn) } }

    static func fourCC(_ s: String) -> UInt32 {
        s.utf8.prefix(4).reduce(0) { $0 << 8 | UInt32($1) }
    }

    static func string(_ code: UInt32) -> String {
        String(bytes: [UInt8(code >> 24 & 0xff), UInt8(code >> 16 & 0xff), UInt8(code >> 8 & 0xff), UInt8(code & 0xff)], encoding: .ascii) ?? "????"
    }

    private func call(_ input: inout Param) -> Param? {
        var output = Param()
        var size = MemoryLayout<Param>.stride
        let kr = IOConnectCallStructMethod(conn, 2, &input, MemoryLayout<Param>.stride, &output, &size)
        guard kr == kIOReturnSuccess, output.result == 0 else { return nil }
        return output
    }

    func read(_ key: String) -> Value? { read(SMC.fourCC(key)) }

    func read(_ key: UInt32) -> Value? {
        let info: KeyInfo
        if let cached = infoCache[key] {
            info = cached
        } else {
            var q = Param(); q.key = key; q.data8 = 9
            guard let r = call(&q) else { return nil }
            info = r.keyInfo
            infoCache[key] = info
        }
        var q = Param(); q.key = key; q.keyInfo.dataSize = info.dataSize; q.data8 = 5
        guard let r = call(&q) else { return nil }
        let all = withUnsafeBytes(of: r.bytes) { Array($0) }
        return Value(type: SMC.string(info.dataType), data: Array(all.prefix(Int(min(info.dataSize, 32)))))
    }

    func double(_ key: String) -> Double? { read(key)?.double }

    /// Every key the controller exposes (used by `--probe` for diagnostics).
    func allKeys() -> [String] {
        guard let n = read("#KEY"), n.data.count >= 4 else { return [] }
        let count = UInt32(n.data[0]) << 24 | UInt32(n.data[1]) << 16 | UInt32(n.data[2]) << 8 | UInt32(n.data[3])
        var keys: [String] = []
        for i in 0..<count {
            var q = Param(); q.data8 = 8; q.data32 = i
            if let r = call(&q) { keys.append(SMC.string(r.key)) }
        }
        return keys
    }
}
