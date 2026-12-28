import Darwin
import Foundation

/// Chromium supplies the calling extension origin as the first argument.
/// Standard output is strictly reserved for length-prefixed native messages.
@main
struct TabBridge {
    static let maxLength = 1_048_576

    static func connectLocal() -> Int32 {
        var tmp = [CChar](repeating:0, count:Int(PATH_MAX))
        guard confstr(_CS_DARWIN_USER_TEMP_DIR, &tmp, tmp.count) > 0 else { return -1 }
        let dir = URL(fileURLWithPath:String(cString:tmp)).appendingPathComponent("tabvol-private").path
        var info = stat()
        guard lstat(dir, &info) == 0, info.st_uid == geteuid(),
              (info.st_mode & S_IFMT) == S_IFDIR, (info.st_mode & 0o077) == 0 else { return -1 }
        var addr = sockaddr_un()
        let bytes = Array((dir + "/ipc").utf8) + [UInt8(0)]
        guard bytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else { return -1 }
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return -1 }
        let size = MemoryLayout<sockaddr_un>.size
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(size)
        withUnsafeMutableBytes(of:&addr.sun_path) { $0.copyBytes(from:bytes) }
        let connected = withUnsafePointer(to:&addr) { ptr in
            ptr.withMemoryRebound(to:sockaddr.self,capacity:1) {
                Darwin.connect(fd, $0, socklen_t(size))
            }
        }
        var uid: uid_t = 0, gid: gid_t = 0
        guard connected == 0, getpeereid(fd,&uid,&gid) == 0, uid == geteuid() else {
            close(fd)
            return -1
        }
        return fd
    }

    static func writeAll(_ fd:Int32, _ data:Data) -> Bool {
        data.withUnsafeBytes { buf in
            var written = 0
            while written < buf.count {
                let n = Darwin.write(fd,buf.baseAddress! + written,buf.count - written)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { return false }
                written += n
            }
            return true
        }
    }

    static func main() {
        guard CommandLine.arguments.dropFirst().first == BrowserIdentity.origin else { exit(64) }
        signal(SIGPIPE, SIG_IGN)
        if let payload = try? Data(contentsOf:LegacyLevels.file),
           payload.count < maxLength {
            var length = UInt32(payload.count)
            var frame = Data(bytes:&length,count:4)
            frame.append(payload)
            guard writeAll(STDOUT_FILENO,frame) else {return}
        }
        var app: Int32 = -1
        var fromChrome = Data()
        var fromApp = Data()
        var latest: Data?
        var chunk = [UInt8](repeating:0, count:16_384)
        var retryAt = TimeInterval(0)
        func dropApp() {
            if app >= 0 { close(app) }
            app = -1
            fromApp = Data()
            retryAt = ProcessInfo.processInfo.systemUptime + 1
        }

        while true {
            if app < 0 && ProcessInfo.processInfo.systemUptime >= retryAt {
                app = connectLocal()
                if app < 0 {
                    retryAt = ProcessInfo.processInfo.systemUptime + 1
                } else if let initial = latest {
                    if writeAll(app,initial) { latest = nil }
                    else { dropApp() }
                }
            }
            var items = [pollfd(fd:STDIN_FILENO,events:Int16(POLLIN),revents:0),
                         pollfd(fd:app,events:Int16(POLLIN),revents:0)]
            let rc = poll(&items,2,app < 0 ? 1000 : -1)
            if rc < 0 && errno == EINTR { continue }
            if rc < 0 { return }
            if items[0].revents != 0 {
                let n = Darwin.read(STDIN_FILENO,&chunk,chunk.count)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { return }
                fromChrome.append(contentsOf:chunk.prefix(n))
                while fromChrome.count >= 4 {
                    let length = Int(fromChrome.withUnsafeBytes { $0.loadUnaligned(as:UInt32.self) })
                    guard length > 0, length < maxLength else { return }
                    if fromChrome.count < 4 + length { break }
                    var line = Data(fromChrome.dropFirst(4).prefix(length))
                    fromChrome.removeFirst(4 + length)
                    if line.count < 64,
                       let ack = try? JSONSerialization.jsonObject(with:line) as? [String:String],
                       ack["type"] == "imported" {
                        LegacyLevels.clear()
                        continue
                    }
                    if line.contains(10) {
                        guard let object = try? JSONSerialization.jsonObject(with:line),
                              let compact = try? JSONSerialization.data(withJSONObject:object) else { continue }
                        line = compact
                    }
                    line.append(10)
                    if app < 0 || !writeAll(app,line) {
                        if app >= 0 { dropApp() }
                        latest = line
                    }
                }
            }
            if app >= 0 && items[1].revents != 0 {
                let n = Darwin.read(app,&chunk,chunk.count)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { dropApp(); continue }
                fromApp.append(contentsOf:chunk.prefix(n))
                while let end = fromApp.firstIndex(of:10) {
                    let bytes = fromApp[..<end]
                    guard !bytes.isEmpty, bytes.count < maxLength else { dropApp(); break }
                    var length = UInt32(bytes.count)
                    var frame = Data(bytes:&length,count:4)
                    frame.append(bytes)
                    fromApp.removeSubrange(...end)
                    if !writeAll(STDOUT_FILENO,frame) { return }
                }
                if fromApp.count >= maxLength { dropApp() }
            }
        }
    }
}
