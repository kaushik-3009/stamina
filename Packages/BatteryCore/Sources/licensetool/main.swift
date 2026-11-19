// Issues license keys. The private key never enters the repo.
//   licensetool keygen                 create the signing key pair (once)
//   licensetool issue EMAIL            print a Pro key for EMAIL
//   licensetool verify KEY             check a key against the built-in public key

import CryptoKit
import Foundation
import Licensing

let keyFile = FileManager.default.homeDirectoryForCurrentUser
    .appending(path: ".config/battery-toolkit/license-signing.key")

func loadPrivateKey() -> Curve25519.Signing.PrivateKey {
    guard let d = try? Data(contentsOf: keyFile), let raw = Data(base64Encoded: d),
          let k = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else {
        print("no signing key at \(keyFile.path) — run: licensetool keygen"); exit(1)
    }
    return k
}

let args = CommandLine.arguments.dropFirst()
switch args.first {
case "keygen":
    guard !FileManager.default.fileExists(atPath: keyFile.path) else {
        print("key already exists at \(keyFile.path) — refusing to overwrite"); exit(1)
    }
    let k = Curve25519.Signing.PrivateKey()
    try FileManager.default.createDirectory(at: keyFile.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(k.rawRepresentation.base64EncodedString().utf8).write(to: keyFile)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyFile.path)
    print("private key: \(keyFile.path)  (back it up somewhere safe — losing it invalidates future keys)")
    print("public key (put in LicenseCodec.publicKeyBase64):")
    print(k.publicKey.rawRepresentation.base64EncodedString())
case "issue":
    guard let email = args.dropFirst().first else { print("usage: licensetool issue EMAIL"); exit(2) }
    print(try LicenseCodec.issue(License(email: email), privateKey: loadPrivateKey()))
case "verify":
    guard let key = args.dropFirst().first else { print("usage: licensetool verify KEY"); exit(2) }
    do {
        let l = try LicenseCodec.verify(key)
        print("valid: \(l.email)  plan \(l.plan)  issued \(l.issued)  id \(l.id)")
    } catch { print("invalid: \(error)"); exit(1) }
default:
    print("usage: licensetool keygen | issue EMAIL | verify KEY"); exit(2)
}
