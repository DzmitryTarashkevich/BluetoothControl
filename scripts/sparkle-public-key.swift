import CryptoKit
import Foundation

guard CommandLine.arguments.count == 2,
      let encoded = try? String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8),
      let seed = Data(base64Encoded: encoded.trimmingCharacters(in: .whitespacesAndNewlines)),
      let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: seed) else {
    FileHandle.standardError.write(Data("error: cannot read the Sparkle Ed25519 key file\n".utf8))
    exit(1)
}
print(key.publicKey.rawRepresentation.base64EncodedString())
