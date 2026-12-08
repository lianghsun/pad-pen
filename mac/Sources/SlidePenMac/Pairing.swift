import AppKit
import CryptoKit
import CoreImage.CIFilterBuiltins

/// The pairing secret shared with tablets. A tablet gets it over USB (automatically) or by scanning a QR code.
enum Pairing {
    static let wifiPort: UInt16 = 7789
    private static let defaultsKey = "pairingKey"

    static var key: SymmetricKey {
        if let b64 = UserDefaults.standard.string(forKey: defaultsKey), let d = Data(base64Encoded: b64), d.count == 32 {
            return SymmetricKey(data: d)
        }
        return reset()
    }

    @discardableResult static func reset() -> SymmetricKey {
        let k = SymmetricKey(size: .bits256)
        UserDefaults.standard.set(k.withUnsafeBytes { Data($0) }.base64EncodedString(), forKey: defaultsKey)
        return k
    }

    /// Public identifier of a key (first 8 bytes of SHA-256), so the Mac can reject strangers early.
    static func pairId(_ k: SymmetricKey) -> [UInt8] {
        Array(k.withUnsafeBytes { Data(SHA256.hash(data: Data($0))) }.prefix(8))
    }

    static var macName: String { Host.current().localizedName ?? "Mac" }

    /// IPv4 addresses on Wi‑Fi / Ethernet, used as a fallback when Bonjour discovery fails.
    static func localIPv4() -> [String] {
        var out: [String] = []
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return out }
        defer { freeifaddrs(ifap) }
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = p.pointee
            guard let sa = ifa.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET),
                  (ifa.ifa_flags & UInt32(IFF_UP)) != 0, (ifa.ifa_flags & UInt32(IFF_LOOPBACK)) == 0 else { continue }
            let name = String(cString: ifa.ifa_name)
            guard name.hasPrefix("en") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                out.append(String(cString: host))
            }
        }
        return out
    }

    /// JSON given to the tablet (over USB, or inside the QR code).
    static func payload() -> Data {
        let obj: [String: Any] = [
            "v": 1,
            "name": macName,
            "key": key.withUnsafeBytes { Data($0) }.base64EncodedString(),
            "hosts": localIPv4(),
            "port": Int(wifiPort),
        ]
        return (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
    }

    static func qrImage(size: CGFloat) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data("slidepen:".utf8) + payload()
        f.correctionLevel = "M"
        guard let ci = f.outputImage else { return nil }
        let scaled = ci.transformed(by: CGAffineTransform(scaleX: size / ci.extent.width, y: size / ci.extent.height))
        let rep = NSCIImageRep(ciImage: scaled)
        let img = NSImage(size: rep.size); img.addRepresentation(rep)
        return img
    }
}

/// Small window showing the pairing QR code.
final class PairingWindow: NSWindowController {
    convenience init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 470),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = L("SlidePen — Wi‑Fi pairing")
        w.isReleasedWhenClosed = false
        self.init(window: w)
        let v = NSStackView()
        v.orientation = .vertical; v.alignment = .centerX; v.spacing = 14
        v.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
        let img = NSImageView(image: Pairing.qrImage(size: 300) ?? NSImage())
        img.imageScaling = .scaleNone
        let t = NSTextField(labelWithString: L("On the tablet, tap ⚙ → “Scan QR code”"))
        t.font = .systemFont(ofSize: 14, weight: .medium)
        let ips = Pairing.localIPv4().joined(separator: ", ")
        let s = NSTextField(wrappingLabelWithString: L("The tablet and the Mac must be on the same Wi‑Fi.") + "\n\(Pairing.macName)  ·  \(ips.isEmpty ? L("not connected to a network") : ips)")
        s.font = .systemFont(ofSize: 12); s.textColor = .secondaryLabelColor; s.alignment = .center
        [img, t, s].forEach(v.addArrangedSubview)
        w.contentView = v
        w.center()
    }
}
