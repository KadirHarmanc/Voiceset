import AppKit

struct AppChannel: Identifiable, Equatable {
    enum Control: Equatable { case connect, pending, denied, unavailable, ready(Int) }
    let app: DiscoveredApp
    var control: Control
    var id: String { app.id }
    var volume: Int? {
        if case let .ready(level) = control { return level }
        return nil
    }
    var usesPlayer: Bool { PlayerVolume.supports(id) }
}

enum MixerRow: Identifiable {
    enum ID: Hashable { case tab(Int), application(String), output }
    case tab(Channel), application(AppChannel), output
    var id: ID {
        switch self {
        case .tab(let tab): return .tab(tab.id)
        case .application(let row): return .application(row.id)
        case .output: return .output
        }
    }
}

protocol GainSession: AnyObject {
    var valid: Bool { get }
    func set(_ percent: Int)
    func stop()
}
extension AppGain: GainSession {}

final class AppAudio {
    struct Drivers {
        var discover: () -> [DiscoveredApp] = AppDiscovery.scan
        var read: (String,Bool) throws -> Int = { try PlayerVolume.read($0,prompt:$1) }
        var write: (String,Int) throws -> Int = { try PlayerVolume.set($0,percent:$1) }
        var connect: ([pid_t],Int) throws -> GainSession = { try AppGain(pids:$0,percent:$1) }
    }
    private struct Route {
        let session: GainSession
        let pids: [pid_t]
        var level: Int
    }
    private let drivers: Drivers
    private let queue = DispatchQueue(label:"local.sekmesesleri.players",qos:.userInitiated)
    // A permission prompt for one player must not block another route's safety checks.
    private let audio = DispatchQueue(label:"local.sekmesesleri.gain",qos:.userInitiated)
    private var routes: [String:Route] = [:]
    private var maintenance: DispatchSourceTimer?
    private var visible = false

    init(drivers: Drivers = Drivers()) { self.drivers = drivers }

    private func disconnect(_ id: String) {
        routes.removeValue(forKey:id)?.session.stop()
        if routes.isEmpty {
            maintenance?.cancel()
            maintenance = nil
        }
    }

    private func watchRoutes() {
        guard maintenance == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue:audio)
        timer.schedule(deadline:.now()+0.5, repeating:0.5, leeway:.milliseconds(60))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            for (id,route) in self.routes where !route.session.valid { self.disconnect(id) }
        }
        maintenance = timer
        timer.resume()
    }

    private func status(_ app: DiscoveredApp, prompt: Bool) -> AppChannel.Control {
        if PlayerVolume.supports(app.id) {
            do { return .ready(try drivers.read(app.id, prompt)) }
            catch PlayerVolume.Error.permissionRequired { return .connect }
            catch PlayerVolume.Error.permissionDenied { return .denied }
            catch { return .unavailable }
        }
        return audio.sync {
            if let route = routes[app.id] {
                if route.pids == app.pids && route.session.valid { return .ready(route.level) }
                disconnect(app.id)
            }
            return app.running ? .connect : .unavailable
        }
    }

    func setVisible(_ value: Bool) {
        audio.async {
            self.visible = value
            if !value {
                for (id,route) in self.routes where route.level == 100 { self.disconnect(id) }
            }
        }
    }

    func scan(_ completion: @escaping ([AppChannel]) -> Void) {
        queue.async {
            let apps = self.drivers.discover()
            let ids = Set(apps.map(\.id))
            self.audio.sync {
                for id in self.routes.keys where !ids.contains(id) { self.disconnect(id) }
            }
            let result = apps.map { AppChannel(app:$0,control:self.status($0,prompt:false)) }
            DispatchQueue.main.async { completion(result) }
        }
    }

    // Only an explicit request from a local application row may prompt.
    func connect(_ app: DiscoveredApp, completion: @escaping (AppChannel.Control) -> Void) {
        if PlayerVolume.supports(app.id) {
            queue.async {
                let control = self.status(app,prompt:true)
                DispatchQueue.main.async { completion(control) }
            }
            return
        }
        audio.async {
            var result: AppChannel.Control = .unavailable
            if app.running && self.drivers.discover().contains(app) {
                self.disconnect(app.id)
                do {
                    let gain = try self.drivers.connect(app.pids,100)
                    if gain.valid {
                        self.routes[app.id] = Route(session:gain,pids:app.pids,level:100)
                        self.watchRoutes()
                        result = .ready(100)
                    } else { gain.stop() }
                } catch { result = .unavailable }
            }
            let control = result
            DispatchQueue.main.async { completion(control) }
        }
    }

    func write(_ app: DiscoveredApp, level: Int, completion: @escaping (AppChannel.Control) -> Void) {
        let player = PlayerVolume.supports(app.id)
        (player ? queue : audio).async {
            var result: AppChannel.Control = .unavailable
            if player {
                do { result = .ready(try self.drivers.write(app.id,level)) }
                catch { result = self.status(app,prompt:false) }
            } else if let route = self.routes[app.id], route.pids == app.pids, route.session.valid {
                route.session.set(level)
                self.routes[app.id]?.level = level
                result = .ready(level)
                if level == 100 && !self.visible { self.disconnect(app.id) }
            } else {
                self.disconnect(app.id)
            }
            let control = result
            DispatchQueue.main.async { completion(control) }
        }
    }

    func release(_ id: String) { audio.async { self.disconnect(id) } }
    func shutdown() {
        audio.async {
            for id in self.routes.keys { self.disconnect(id) }
        }
    }
}
