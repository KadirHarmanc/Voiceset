import Foundation
import Darwin

/// Local, single-client channel for the TabBridge helper shipped inside this app.
/// One serial queue owns all descriptors and partial reads/writes.
final class ChromeLink: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.tabvolume.unix")
    private var report: ((Bool) -> Void)?
    private var receive: ((Data) -> Void)?
    private var listener: DispatchSourceRead?
    private var reader: DispatchSourceRead?
    private var writer: DispatchSourceWrite?
    private var lock: Int32 = -1
    private var socketFile: String?
    private var input = Data()
    private var output = Data()
    private let limit = 1_048_576

    func start(onMessage: @escaping (Data) -> Void, onStatus: @escaping (Bool) -> Void) {
        queue.async {
            self.receive = onMessage
            self.report = onStatus
            if self.listener == nil { self.startListener() }
            self.status(self.reader != nil)
        }
    }

    func send(_ data: Data) {
        guard !data.isEmpty, data.count < limit else { return }
        queue.async {
            guard self.reader != nil else { return }
            var payload = data
            if data.contains(10) {
                guard let object = try? JSONSerialization.jsonObject(with: data),
                      let compact = try? JSONSerialization.data(withJSONObject: object) else { return }
                payload = compact
            }
            guard self.output.count + payload.count < self.limit * 2 else {
                self.disconnect()
                return
            }
            self.output.append(payload)
            self.output.append(10)
            self.flush()
        }
    }

    func stop() {
        queue.sync { self.shutdown() }
    }

    private func status(_ value: Bool) {
        guard let callback = report else { return }
        DispatchQueue.main.async { callback(value) }
    }

    private func startListener() {
        // Use the per-user Darwin directory, independent of the launcher's TMPDIR.
        var tmp = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(_CS_DARWIN_USER_TEMP_DIR, &tmp, tmp.count) > 0 else { return }
        let dir = URL(fileURLWithPath: String(cString: tmp)).appendingPathComponent("tabvol-private").path
        guard mkdir(dir, 0o700) == 0 || errno == EEXIST else { return }
        var info = stat()
        guard lstat(dir, &info) == 0, info.st_uid == geteuid(),
              (info.st_mode & S_IFMT) == S_IFDIR, (info.st_mode & 0o077) == 0 else { return }

        let fd = open(dir + "/lock", O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); return }
        lock = fd
        let path = dir + "/ipc"
        let socket = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        var addr = sockaddr_un()
        let size = MemoryLayout<sockaddr_un>.size
        addr.sun_len = UInt8(size)
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8) + [0]
        guard socket >= 0, bytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else {
            if socket >= 0 { close(socket) }
            shutdown()
            return
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: bytes) }
        // The lock guarantees that an existing socket is stale.
        unlink(path)
        socketFile = path
        let bound = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(socket, $0, socklen_t(size))
            }
        }
        guard bound == 0, chmod(path, 0o600) == 0, listen(socket, 4) == 0,
              fcntl(socket, F_SETFL, O_NONBLOCK) == 0 else {
            close(socket)
            shutdown()
            return
        }
        _ = fcntl(socket, F_SETFD, FD_CLOEXEC)
        let source = DispatchSource.makeReadSource(fileDescriptor: socket, queue: queue)
        source.setCancelHandler { close(socket) }
        source.setEventHandler { [weak self] in self?.acceptClient(socket) }
        listener = source
        source.resume()
    }

    private func isHelper(_ fd: Int32) -> Bool {
        var uid: uid_t = 0, gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0, uid == geteuid() else { return false }
        var pid: pid_t = 0, size = socklen_t(MemoryLayout<pid_t>.size)
        var path = [CChar](repeating: 0, count: 4096)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0, pid > 0,
              proc_pidpath(pid, &path, UInt32(path.count)) > 0,
              let app = Bundle.main.executableURL else { return false }
        let expected = app.deletingLastPathComponent().appendingPathComponent("TabBridge")
        return expected.resolvingSymlinksInPath().path ==
            URL(fileURLWithPath: String(cString: path)).resolvingSymlinksInPath().path
    }

    private func acceptClient(_ socket: Int32) {
        let fd = accept(socket, nil, nil)
        guard fd >= 0 else { return }
        var yes: Int32 = 1
        guard isHelper(fd), fcntl(fd, F_SETFL, O_NONBLOCK) == 0,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4) == 0 else { close(fd); return }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        disconnect()
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setCancelHandler { close(fd) }
        source.setEventHandler { [weak self] in self?.readFromHelper(fd) }
        reader = source
        source.resume()
        status(true)
    }

    private func readFromHelper(_ fd: Int32) {
        guard reader?.handle == UInt(fd) else { return }
        var bytes = [UInt8](repeating: 0, count: 16_384)
        while true {
            let n = Darwin.read(fd, &bytes, bytes.count)
            if n < 0 && errno == EINTR { continue }
            if n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) { return }
            guard n > 0 else { disconnect(); return }
            input.append(contentsOf: bytes.prefix(n))
            while let end = input.firstIndex(of: 10) {
                let line = Data(input[..<end])
                input.removeSubrange(...end)
                if !line.isEmpty, line.count < limit, let callback = receive {
                    DispatchQueue.main.async { callback(line) }
                }
            }
            guard input.count < limit else { disconnect(); return }
        }
    }

    private func flush() {
        guard let handle = reader?.handle else { return }
        let fd = Int32(handle)
        while !output.isEmpty {
            let n = output.withUnsafeBytes { Darwin.write(fd, $0.baseAddress!, $0.count) }
            if n < 0 && errno == EINTR { continue }
            if n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) {
                if writer == nil {
                    let source = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: queue)
                    source.setEventHandler { [weak self] in self?.flush() }
                    writer = source
                    source.resume()
                }
                return
            }
            guard n > 0 else { disconnect(); return }
            output.removeFirst(n)
        }
        writer?.cancel()
        writer = nil
    }

    private func disconnect() {
        writer?.cancel()
        writer = nil
        if let source = reader {
            reader = nil
            source.cancel()
            status(false)
        }
        input = Data()
        output = Data()
    }

    private func shutdown() {
        disconnect()
        listener?.cancel()
        listener = nil
        if let file = socketFile { unlink(file); socketFile = nil }
        if lock >= 0 { close(lock); lock = -1 }
    }
}
