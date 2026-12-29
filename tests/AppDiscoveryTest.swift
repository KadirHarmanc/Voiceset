import Foundation

@main struct AppDiscoveryTest {
    typealias Owner = AppDiscovery.Owner
    typealias Client = AppDiscovery.Client

    static func main() {
        func app(_ pid: pid_t, _ id: String, _ name: String) -> Owner {
            Owner(pid: pid, bundleID: id, name: name, url: URL(fileURLWithPath: "/Applications/\(name).app"))
        }
        let players = [
            app(1, "com.spotify.client", "Spotify"),
            app(2, "com.apple.Music", "Müzik"),
            app(3, "org.videolan.vlc", "VLC"),
            app(4, "com.apple.TV", "TV"),
            app(5, "com.apple.QuickTimePlayerX", "QuickTime Player")
        ]
        let host = app(6, "org.example.video", "Video")
        let owners = players + [
            host, app(7, host.bundleID, host.name), app(8, "org.example.idle", "Idle"),
            app(9, "local.sekmesesleri.app", "Sekme sesleri")
        ]
        let idle = AppDiscovery.group(owners: owners, clients: [], excludingPID: 9)
        precondition(idle.count == players.count && idle.allSatisfy { !$0.running })
        precondition(Set(idle.map(\.id)) == Set(players.map(\.bundleID)))

        // Helpers need not be GUI apps themselves. Exercise both path and ID fallback.
        let helper = host.url.appendingPathComponent("Contents/Frameworks/Renderer.app")
        let clients = [
            Client(pid: 6, bundleID: nil, url: nil),
            Client(pid: 6, bundleID: nil, url: nil),
            Client(pid: 7, bundleID: nil, url: nil),
            Client(pid: 18, bundleID: "com.spotify.client.helper", url: nil),
            Client(pid: 17, bundleID: "org.example.video.helper.renderer", url: nil),
            Client(pid: 23, bundleID: "org.random", url: helper),
            Client(pid: 10, bundleID: "org.example.idle.helper2", url: nil),
            Client(pid: 14, bundleID: "com.apple.WebKit.GPU", url: nil),
            Client(pid: 45, bundleID: "com.apple.audio.coreaudiod", url: nil),
            Client(pid: 9, bundleID: host.bundleID, url: helper),
            Client(pid: 30, bundleID: "local.sekmesesleri.app.helper", url: nil)
        ]
        let rows = AppDiscovery.group(owners: owners, clients: clients, excludingPID: 9)
        precondition(rows.count == players.count + 1)
        precondition(rows.prefix(2).allSatisfy { $0.running } && rows.dropFirst(2).allSatisfy { !$0.running })
        precondition(rows.first { $0.id == host.bundleID }?.pids == [6, 7, 17, 23])
        precondition(rows.first { $0.id == players[0].bundleID }?.pids == [18])
        precondition(rows.first { $0.id == players[1].bundleID }?.name == "Müzik")
        precondition(AppDiscovery.group(owners: owners, clients: clients.reversed(), excludingPID: 9) == rows)
        precondition(AppDiscovery.group(owners: [], clients: clients).isEmpty)
        print("PASS · Etkin uygulamalar, yardımcı süreçler, boşta olan oynatıcılar ve yinelenen kayıtlar")
    }
}
