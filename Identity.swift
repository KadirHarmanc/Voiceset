import Foundation
import CryptoKit

// Chrome uses the canonical extension directory as the identity for an
// unpacked extension. Bind this host to the companion next to this app.
enum BrowserIdentity {
    static func origin(for directory:URL) -> String {
        let path=directory.standardizedFileURL.resolvingSymlinksInPath().path
        let digest=SHA256.hash(data:Data(path.utf8))
        let letters=Array("abcdefghijklmnop")
        let id=String(digest.prefix(16).flatMap { b in [letters[Int(b>>4)],letters[Int(b & 15)]] })
        return "chrome-extension://"+id+"/"
    }
    static var companion: URL {
        let folder = Bundle.main.executableURL!.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return folder.appendingPathComponent("SekmeSesleri",isDirectory:true)
    }
    static var origin:String { origin(for:companion) }
}
