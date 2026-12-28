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

// A pre-2.6 Chrome worker can remain alive until the browser quits. Hand off
// only its non-default levels to the next worker, even before the UI launches.
enum LegacyLevels {
    private static let directory = URL.applicationSupportDirectory
        .appendingPathComponent("SekmeSesleri",isDirectory:true)
    static let file = directory.appendingPathComponent("pending-levels.json")
    static func store(_ data:Data) throws {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,
                                               attributes:[.posixPermissions:0o700])
        try data.write(to:file,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
    }
    static func match(origin:String, title:String) -> String {
        SHA256.hash(data:Data((origin+"\0"+title).utf8)).map { String(format:"%02x",$0) }.joined()
    }
    static func clear() { try? FileManager.default.removeItem(at:file) }
}
