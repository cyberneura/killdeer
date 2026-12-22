// Checks a Sparkle EdDSA signature against a public key, the way an installed
// Killdeer will check the download.
//
//   swift scripts/verify-ed25519.swift <public key (base64)> <file> <signature (base64)>
//
// sign_update --verify cannot stand in for this: it derives the public key from
// the private key it signs with, so a secret that does not match SUPublicEDKey
// would pass there and fail on every user's Mac.
import CryptoKit
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 4 else {
    FileHandle.standardError.write(Data("Usage: verify-ed25519.swift <public key> <file> <signature>\n".utf8))
    exit(2)
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("Error: \(message)\n".utf8))
    exit(1)
}

guard let keyData = Data(base64Encoded: arguments[1]), keyData.count == 32,
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData) else {
    fail("the public key is not 32 bytes of base64")
}
guard let signature = Data(base64Encoded: arguments[3]), signature.count == 64 else {
    fail("the signature is not 64 bytes of base64")
}
guard let file = try? Data(contentsOf: URL(fileURLWithPath: arguments[2]), options: .alwaysMapped) else {
    fail("cannot read \(arguments[2])")
}
guard key.isValidSignature(signature, for: file) else {
    fail("the signature does not match \(arguments[2]) under that public key")
}
print("EdDSA signature verified: \(arguments[2])")
