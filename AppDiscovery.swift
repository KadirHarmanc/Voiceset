import AppKit
import CoreAudio

struct DiscoveredApp: Identifiable, Equatable {
    let bundleID: String
    let pids: [pid_t]
    let name: String
    let url: URL

    var id: String { bundleID }
    /// An active output stream, not a measurement of its signal level.
    var running: Bool { !pids.isEmpty }
}

/// Reads process metadata only. No audio tap, device changes or player launches.
enum AppDiscovery {
    static let players: Set<String> = [
        "com.spotify.client", "com.apple.Music", "org.videolan.vlc",
        "com.apple.TV", "com.apple.QuickTimePlayerX"
    ]

    struct Owner {
        let pid: pid_t
        let bundleID: String
        let name: String
        let url: URL
    }

    struct Client {
        let pid: pid_t
        let bundleID: String?
        let url: URL?
    }

    static func scan() -> [DiscoveredApp] {
        let apps = NSWorkspace.shared.runningApplications
        // Only top-level hosts need a Dock presence. Keep the unfiltered list
        // for helper lookups: a renderer often runs as an agent or XPC service.
        let owners = apps.compactMap { app -> Owner? in
            guard app.activationPolicy == .regular, !app.isTerminated,
                  let id = app.bundleIdentifier, !id.isEmpty, let url = app.bundleURL,
                  url.pathExtension == "app" else { return nil }
            return Owner(pid: app.processIdentifier, bundleID: id,
                         name: app.localizedName ?? url.deletingPathExtension().lastPathComponent, url: url)
        }
        let processes = (try? AudioHardwareSystem.shared.processes) ?? []
        let clients = processes.compactMap { process -> Client? in
            // A client can quit between any two queries. Keep the remaining rows.
            guard (try? process.isRunningOutput) == true,
                  let pid = try? process.pid, pid > 0 else { return nil }
            let app = apps.first { $0.processIdentifier == pid } ?? NSRunningApplication(processIdentifier: pid)
            return Client(pid: pid, bundleID: (try? process.bundleID) ?? app?.bundleIdentifier,
                          url: app?.bundleURL ?? app?.executableURL)
        }
        return group(owners: owners, clients: clients)
    }

    static func group(owners: [Owner], clients: [Client], excludingPID: pid_t = getpid()) -> [DiscoveredApp] {
        let owners = owners.filter { $0.pid != excludingPID }
        // Prefer the most specific host when an app bundles another GUI app.
        let byPath = owners.sorted { $0.url.path.count > $1.url.path.count }
        func owner(for client: Client) -> Owner? {
            if let direct = owners.first(where: { $0.pid == client.pid }) { return direct }
            if let path = client.url?.path, let host = byPath.first(where: {
                path == $0.url.path || path.hasPrefix($0.url.path + "/Contents/")
            }) { return host }
            guard let id = client.bundleID else { return nil }
            if let direct = owners.first(where: { $0.bundleID == id }) { return direct }
            // Some Chromium/Electron helpers aren't registered with Launch Services.
            // Do not attribute shared system processes to a guessed foreground app.
            return owners.first { app in
                let helper = app.bundleID + ".helper"
                return id == helper || id.hasPrefix(helper + ".")
            }
        }

        var grouped: [String: Set<pid_t>] = [:]
        for client in clients where client.pid != excludingPID {
            guard let app = owner(for: client) else { continue }
            grouped[app.bundleID, default: []].insert(client.pid)
        }
        var seen = Set<String>()
        return owners.compactMap { app -> DiscoveredApp? in
            let id = app.bundleID
            guard (grouped[id] != nil || players.contains(id)), seen.insert(id).inserted else { return nil }
            return DiscoveredApp(bundleID: id, pids: grouped[id]?.sorted() ?? [], name: app.name, url: app.url)
        }.sorted {
            if $0.running != $1.running { return $0.running }
            if players.contains($0.id) != players.contains($1.id) { return players.contains($0.id) }
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }
}
