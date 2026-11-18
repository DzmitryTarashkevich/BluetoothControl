import Foundation
import CryptoKit

/// Opaque device references correlate events only within this process's lifetime.
enum DiagnosticPrivacy {
    private static let salt = UUID().uuidString
    private static let addresses = try! NSRegularExpression(pattern: "(?i)(?<![0-9a-f])(?:[0-9a-f]{2}[:-]){5}[0-9a-f]{2}(?![0-9a-f])")

    static func deviceID(_ address: String) -> String {
        let input = Data((salt + normalizeAddress(address)).utf8)
        let suffix = SHA256.hash(data: input).prefix(6).map { String(format: "%02x", $0) }.joined()
        return "device-" + suffix
    }

    static func redactAddresses(_ text: String) -> String {
        var result = text
        let matches = addresses.matches(in: text, range: NSRange(text.startIndex..., in: text))
        for match in matches.reversed() {
            guard let original = Range(match.range, in: text), let target = Range(match.range, in: result) else { continue }
            result.replaceSubrange(target, with: deviceID(String(text[original])))
        }
        return result
    }
}

func diagnosticDeviceID(_ address: String) -> String { DiagnosticPrivacy.deviceID(address) }
