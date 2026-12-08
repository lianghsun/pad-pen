import Foundation
import Network
import CryptoKit

/// One connected tablet. USB peers (via `adb reverse`, localhost) speak plain frames;
/// Wi‑Fi peers must complete an encrypted handshake with the pairing key first. See PROTOCOL.md.
final class Peer {
    let conn: NWConnection
    let secure: Bool
    var onFrame: ((UInt8, Data) -> Void)?
    var onReady: (() -> Void)?
    var onClose: (() -> Void)?

    private let pairingKey: SymmetricKey?
    private var rx = Data()
    private(set) var lastHeard = Date()
    private var ready = false
    private var closed = false
    private var sendKey: SymmetricKey?
    private var recvKey: SymmetricKey?
    private var sendCtr: UInt64 = 0
    private var recvCtr: UInt64 = 0

    var label: String { secure ? "Wi‑Fi" : "USB" }

    init(conn: NWConnection, secure: Bool, pairingKey: SymmetricKey?) {
        self.conn = conn; self.secure = secure; self.pairingKey = pairingKey
    }

    func start() {
        conn.stateUpdateHandler = { [weak self] st in
            switch st {
            case .failed, .cancelled: self?.close()
            default: break
            }
        }
        conn.start(queue: .main)
        if !secure { ready = true; onReady?() }
        receive()
    }

    func close() {
        guard !closed else { return }
        closed = true
        conn.cancel()
        onClose?()
    }

    private func receive() {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, err in
            guard let self, !self.closed else { return }
            if let data { self.lastHeard = Date(); self.rx.append(data); self.process() }
            if done || err != nil { self.close(); return }
            self.receive()
        }
    }

    private func process() {
        if secure && !ready {
            // Handshake: "SPW1" | pairId(8) | tabletSalt(16)
            guard rx.count >= 28 else { return }
            let hello = [UInt8](rx.prefix(28)); rx.removeFirst(28)
            guard let key = pairingKey, Array(hello[0..<4]) == Array("SPW1".utf8),
                  Array(hello[4..<12]) == Pairing.pairId(key) else { NSLog("SlidePen: rejected unpaired Wi‑Fi client"); close(); return }
            let tabletSalt = Data(hello[12..<28])
            var macSalt = Data(count: 16)
            _ = macSalt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
            conn.send(content: macSalt, completion: .contentProcessed { _ in })
            let salt = tabletSalt + macSalt
            sendKey = HKDF<SHA256>.deriveKey(inputKeyMaterial: key, salt: salt, info: Data("slidepen m2t".utf8), outputByteCount: 32)
            recvKey = HKDF<SHA256>.deriveKey(inputKeyMaterial: key, salt: salt, info: Data("slidepen t2m".utf8), outputByteCount: 32)
            ready = true
            onReady?()
        }
        while !closed {
            if secure {
                // record: len:u32 | nonce(12) | ciphertext | tag(16)
                guard rx.count >= 4 else { return }
                let len = Int(be32(rx, 0))
                guard len >= 28, len < 16 << 20 else { close(); return }
                guard rx.count >= 4 + len else { return }
                let rec = rx.subdata(in: rx.startIndex + 4 ..< rx.startIndex + 4 + len)
                rx.removeFirst(4 + len)
                guard let key = recvKey,
                      let box = try? AES.GCM.SealedBox(combined: rec),
                      Data(box.nonce) == nonce(recvCtr),
                      let plain = try? AES.GCM.open(box, using: key) else { NSLog("SlidePen: bad record"); close(); return }
                recvCtr += 1
                deliver(plain)
            } else {
                guard rx.count >= 5 else { return }
                let len = Int(be32(rx, 1))
                guard rx.count >= 5 + len else { return }
                let frame = rx.subdata(in: rx.startIndex ..< rx.startIndex + 5 + len)
                rx.removeFirst(5 + len)
                deliver(frame)
            }
        }
    }

    /// `frame` is type:u8 | len:u32 | payload
    private func deliver(_ frame: Data) {
        guard frame.count >= 5 else { return }
        let type = frame[frame.startIndex]
        onFrame?(type, frame.subdata(in: frame.startIndex + 5 ..< frame.endIndex))
    }

    func send(type: UInt8, payload: Data, done: (() -> Void)? = nil) {
        guard ready, !closed else { done?(); return }
        var frame = Data([type])
        var len = UInt32(payload.count).bigEndian
        frame.append(Data(bytes: &len, count: 4))
        frame.append(payload)
        var out = frame
        if secure {
            guard let key = sendKey,
                  let sealed = try? AES.GCM.seal(frame, using: key, nonce: AES.GCM.Nonce(data: nonce(sendCtr))),
                  let combined = sealed.combined else { done?(); return }
            sendCtr += 1
            var rl = UInt32(combined.count).bigEndian
            out = Data(bytes: &rl, count: 4) + combined
        }
        conn.send(content: out, completion: .contentProcessed { _ in DispatchQueue.main.async { done?() } })
    }

    private func nonce(_ ctr: UInt64) -> Data {
        var c = ctr.bigEndian
        return Data(count: 4) + Data(bytes: &c, count: 8)
    }

    private func be32(_ d: Data, _ off: Int) -> UInt32 {
        let i = d.startIndex + off
        return UInt32(d[i]) << 24 | UInt32(d[i + 1]) << 16 | UInt32(d[i + 2]) << 8 | UInt32(d[i + 3])
    }
}
