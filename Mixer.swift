import SwiftUI
import AppKit

struct Channel: Decodable, Identifiable, Equatable {
    let id: Int
    let title, origin, mode: String
    let win, index: Int
    let active, audible, empty, changed, group, from: Bool
    var volume, balance: Int
    var muted: Bool
    var host: String {
        let host = URL(string: origin)?.host ?? origin
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
    var site: String {
        let names = ["meet.google.com":"Google Meet","youtube.com":"YouTube",
                     "music.youtube.com":"YouTube Music","open.spotify.com":"Spotify",
                     "instagram.com":"Instagram","discord.com":"Discord","twitch.tv":"Twitch",
                     "tiktok.com":"TikTok","web.whatsapp.com":"WhatsApp","netflix.com":"Netflix",
                     "music.apple.com":"Apple Music","soundcloud.com":"SoundCloud"]
        return names[host] ?? host
    }
    var subtitle: String {
        let suffix = " - " + site
        let text = title.hasSuffix(suffix) ? String(title.dropLast(suffix.count)) : title
        return text == site ? "Pencere \(win) · Sekme \(index)" : text
    }
}
struct Update: Decodable {
    let type: String
    var message, origin, png: String?
    var id, solo: Int?
    var entries: [Channel]?
    var first, last, activationEvents, remembersLevels: Bool?
}

final class Mixer: ObservableObject {
    @Published var tabs = [Channel]()
    @Published var connected = false
    @Published private(set) var icons = [Int:NSImage]()
    @Published var warning = ""
    @Published var selected: MixerRow.ID?
    @Published private(set) var apps: [AppChannel] = []
    private(set) var appIcons: [String:NSImage] = [:]
    private let appAudio: AppAudio
    private(set) var scanning = false
    private(set) var busyApps = Set<String>()
    private var queuedLevels: [String:Int] = [:]
    private var lastLevels: [String:Int] = [:]

    init(appAudio:AppAudio = AppAudio()) { self.appAudio = appAudio }
    @Published var solo = 0
    @Published var all = true
    @Published var searching = false
    @Published var aligned = false
    @Published private(set) var expanded = false
    @Published var query = ""
    @Published var favorites = Set<Int>()
    @Published var pinned = UserDefaults.standard.object(forKey:"alwaysTop") as? Bool ?? true
    @Published var systemShown = UserDefaults.standard.object(forKey:"miniOutput") as? Bool ?? false
    @Published var device = ""
    @Published var macVolume = 0
    @Published var macMute = false
    @Published var canSet = false
    @Published var canMute = false
    var onShow: ()->Void = {}
    var onHide: ()->Void = {}
    var onAttach: ()->Void = {}
    var onPin: (Bool)->Void = {_ in}
    let link = ChromeLink()
    private let audio = OutputVolume()
    private var timer: Timer?
    private var panelVisible = false
    private var staged = [Channel]()
    private var previousActive: Set<Int>?
    private var requestedTab: Int?
    private var legacyWorker = false
    private var lastMigration: Data?
    private var pending = [String: [String:Any]]()
    private var localEdits = [Int:Date]()
    private var flushing = false
    private var expiration: DispatchWorkItem?

    // The bridge orders complete snapshots by last use across all windows.
    // Background playback and local level changes must never change this order.
    private var visibleTabs: [Channel] {
        let q = query.trimmingCharacters(in:.whitespacesAndNewlines)
        if !q.isEmpty {
            return tabs.filter { t in
                "\(t.title) \(t.site) \(t.host) \(t.win).\(t.index)".localizedCaseInsensitiveContains(q)
            }
        }
        let list = all ? tabs : tabs.filter {
            $0.audible || $0.changed || $0.muted || favorites.contains($0.id) || selected == .tab($0.id)
        }
        guard !favorites.isEmpty else { return list }
        return list.filter { favorites.contains($0.id) } + list.filter { !favorites.contains($0.id) }
    }
    var visible: [MixerRow] {
        let q = query.trimmingCharacters(in:.whitespacesAndNewlines)
        let native = apps.filter { row in
            if connected && !tabs.isEmpty && row.id == "com.google.Chrome" && row.volume == nil { return false }
            return q.isEmpty ? (all || row.app.running || row.volume != nil) :
                row.app.name.localizedCaseInsensitiveContains(q)
        }
        let web = visibleTabs
        if native.isEmpty { return web.map(MixerRow.tab) }
        let pinned = web.filter { favorites.contains($0.id) }
        let regular = web.filter { !favorites.contains($0.id) }
        // Leave room for the most recent tab when several players are open.
        let active = native.filter { $0.app.running }.map(MixerRow.application)
        let idle = native.filter { !$0.app.running }.map(MixerRow.application)
        var result = pinned.map(MixerRow.tab)
        let slots = max(0, PanelGeometry.compactRows - result.count - (regular.isEmpty ? 0 : 1))
        result += active.prefix(slots)
        if let first = regular.first { result.append(.tab(first)) }
        result += active.dropFirst(slots)
        result += idle
        result += regular.dropFirst().map(MixerRow.tab)
        return result
    }
    var showingList: Bool { expanded || searching }
    var displayed: [MixerRow] {
        let rows = visible
        return showingList ? rows : Array(rows.prefix(PanelGeometry.compactRows))
    }

    func toggleExpanded() {
        if expanded { selected=nil }
        expanded = !expanded && visible.count > PanelGeometry.compactRows
    }
    func closeSearch() {
        selected=nil
        searching=false
        query=""
    }
    func reopen() {
        closeSearch()
        expanded=false
    }
    func toggleFavorite(_ row:Channel) {
        if favorites.contains(row.id) { favorites.remove(row.id) }
        else { favorites.insert(row.id) }
        if !displayed.contains(where:{$0.id == selected}) { selected=nil }
    }
    func name(for row:Channel) -> String {
        let names = ["Google Meet":"Meet", "studio.youtube.com":"YT Studio",
                     "YouTube Music":"YT Music","github.com":"GitHub", "search.google.com":"Search",
                     "google.com":"Google", "mail.google.com":"Gmail", "docs.google.com":"Docs",
                     "drive.google.com":"Drive", "chatgpt.com":"ChatGPT","x.com":"X",
                     "appstoreconnect.apple.com":"App Store","collectui.com":"Collect UI", "modal.com":"Modal","claude.ai":"Claude", "reddit.com":"Reddit", "figma.com":"Figma"]
        let site = row.site
        let stem = site.hasSuffix(".com") ? String(site.dropLast(4)) : site
        let name = names[site] ?? stem.prefix(1).uppercased() + stem.dropFirst()
        // Tab labels follow their Chrome positions, never their changing recency rank.
        let siblings = tabs.filter { $0.site == site }
        guard siblings.count > 1 else {
            return apps.contains { $0.app.name.caseInsensitiveCompare(name) == .orderedSame } ? name+" · Web" : name
        }
        let number = 1 + siblings.filter { ($0.win,$0.index) < (row.win,row.index) }.count
        return "\(name.prefix(9)) · \(number)"
    }
    var height: CGFloat {
        let rows = displayed
        let count = max(1,min(PanelGeometry.maxRows,rows.count)) + (systemShown ? 1 : 0)
        return PanelGeometry.top + PanelGeometry.bottom + CGFloat(count)*PanelGeometry.rowHeight +
            (warning.isEmpty ? 0 : 44)
    }
    func setup() {
        do { try registerChrome() }
        catch { self.warning = "Chrome bağlantısı kurulamadı. \(error.localizedDescription)" }
        link.start(onMessage:{[weak self] data in self?.receive(data)},onStatus:{[weak self] live in
            guard let self else {return}
            self.connected = live
            if live { self.send("list") }
            else {
                self.previousActive=nil; self.requestedTab=nil
                self.tabs=[]; self.staged=[]; self.icons=[:]; self.solo=0
                if self.apps.isEmpty { self.reopen() } else { self.checkRows() }
            }
        })
    }
    private func registerChrome() throws {
        guard let executable = Bundle.main.executableURL else {throw CocoaError(.fileNoSuchFile)}
        let helper = executable.deletingLastPathComponent().appendingPathComponent("TabBridge")
        let name = "local.sekmesesleri.desktop"
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Google/Chrome/NativeMessagingHosts")
        let file = dir.appendingPathComponent(name+".json")
        let host: [String:Any] = [
            "name":name, "description":"Sekme sesleri", "type":"stdio", "path":helper.path,
            "allowed_origins":[BrowserIdentity.origin]
        ]
        let data = try JSONSerialization.data(withJSONObject:host,options:[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes])
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        if (try? Data(contentsOf:file)) != data { try data.write(to:file,options:.atomic) }
    }
    func setPanelVisible(_ visible:Bool) {
        panelVisible = visible
        timer?.invalidate()
        timer = nil
        appAudio.setVisible(visible)
        guard visible else {
            // A pass-through route is torn down on close, so its slider must
            // not accept input before a new connection has been requested.
            for i in apps.indices where !apps[i].usesPlayer && apps[i].volume == 100 {
                apps[i].control = .connect
            }
            return
        }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval:1.0,repeats:true) { [weak self] _ in self?.refresh() }
        timer?.tolerance = 0.15
    }

    private func checkRows() {
        if !searching && visible.count <= PanelGeometry.compactRows && expanded { expanded=false }
        if let selected, !displayed.contains(where:{$0.id == selected}) { self.selected=nil }
    }

    private func refresh() {
        if systemShown { updateOutput() }
        guard !scanning else { return }
        scanning = true
        appAudio.scan { [weak self] rows in
            guard let self else { return }
            self.scanning=false
            guard self.panelVisible else { return }
            var updated = rows
            for i in updated.indices {
                let row = updated[i]
                if self.busyApps.contains(row.id), let old = self.apps.first(where:{$0.id == row.id}) {
                    updated[i].control = old.control
                }
                if self.appIcons[row.id] == nil {
                    let icon = NSWorkspace.shared.icon(forFile:row.app.url.path)
                    icon.size = NSSize(width:20,height:20)
                    self.appIcons[row.id] = icon
                }
            }
            if self.apps != updated {
                let ids = Set(rows.map(\.id))
                self.appIcons = self.appIcons.filter { ids.contains($0.key) }
                self.apps = updated
                self.checkRows()
            }
        }
    }

    func connectApp(_ row:AppChannel) {
        guard row.volume == nil, let i=apps.firstIndex(where:{$0.id==row.id}),
              busyApps.insert(row.id).inserted else { return }
        apps[i].control = .pending
        appAudio.connect(row.app) { [weak self] result in
            guard let self else { return }
            self.busyApps.remove(row.id)
            guard let index=self.apps.firstIndex(where:{$0.id==row.id}) else {
                self.appAudio.release(row.id)
                return
            }
            self.apps[index].control = result
            switch result {
            case .denied, .connect:
                self.warn("Sistem Ayarları → Gizlilik ve Güvenlik → Otomasyon bölümünde \(row.app.name) iznini aç.")
            case .unavailable:
                self.warn(row.usesPlayer ? "Oynatıcı yanıt vermedi. Bir medya dosyası açıp tekrar dene." :
                          "Ses bağlanamadı. Sistem sesi iznini ve seçili stereo çıkışı kontrol et.")
            default: break
            }
        }
    }

    func disconnectApp(_ row:AppChannel) {
        guard !row.usesPlayer, let i=apps.firstIndex(where:{$0.id==row.id}) else { return }
        queuedLevels[row.id] = nil
        apps[i].control = .connect
        if selected == .application(row.id) { selected=nil }
        appAudio.release(row.id)
    }

    func muteApp(_ row:AppChannel) {
        guard let value = apps.first(where:{$0.id==row.id})?.volume else { return }
        levelApp(row, value > 0 ? 0 : (lastLevels[row.id] ?? 35))
    }

    // Drag optimistically. Retain only the latest trailing value while waiting
    // for the player, and never overwrite a later edit with a stale readback.
    func levelApp(_ row:AppChannel, _ requested:Int) {
        guard let i=apps.firstIndex(where:{$0.id==row.id}), let old=apps[i].volume else { return }
        let level = max(0,min(100,requested))
        guard level != old else { return }
        if old > 0 { lastLevels[row.id] = old }
        apps[i].control = .ready(level)
        if busyApps.insert(row.id).inserted {
            applyLevel(apps[i].app, level)
        } else {
            queuedLevels[row.id] = level
        }
    }

    private func applyLevel(_ app:DiscoveredApp, _ level:Int) {
        appAudio.write(app,level:level) { [weak self] result in
            guard let self else { return }
            let next=self.queuedLevels.removeValue(forKey:app.id)
            guard let i=self.apps.firstIndex(where:{$0.id==app.id}), self.apps[i].volume != nil else {
                self.busyApps.remove(app.id)
                return
            }
            if let next, case .ready = result {
                self.applyLevel(app,next)
                return
            }
            self.busyApps.remove(app.id)
            self.apps[i].control = result
            if self.apps[i].volume == nil {
                self.selected=nil
                self.warn("\(app.name) ses bağlantısı kesildi. Yeniden bağlayabilirsin.")
            } else if let actual=self.apps[i].volume, abs(actual-level)>1 {
                self.warn("\(app.name) ses düzeyini değiştirmedi.")
            }
        }
    }

    private func updateOutput() {
        let s = audio.snapshot()
        if device != s.name { device=s.name }
        if macVolume != s.volume { macVolume=s.volume }
        if macMute != s.muted { macMute=s.muted }
        if canSet != s.canSetVolume {canSet=s.canSetVolume}
        if canMute != s.canMute {canMute=s.canMute}
    }
    func changeOutput(_ value:Int) {
        guard canSet else {return}
        audio.setVolume(value)
        if macMute && canMute && value > 0 { audio.setMuted(false) }
        updateOutput()
    }
    func muteOutput() {
        if canMute { audio.setMuted(!macMute);updateOutput() }
    }
    // Ask only for visible tabs. Images live in RAM until the tab closes or
    // leaves its origin. Never pass a favicon URL to a network client on Mac.
    func loadIcon(_ tab:Channel) {
        guard connected, icons[tab.id] == nil else {return}
        send("icon",tab)
    }
    private func acceptIcon(_ message:Update) {
        guard let id=message.id, let origin=message.origin,
              tabs.contains(where:{$0.id==id && $0.origin==origin}),
              let str=message.png, str.count<=22000,
              let png=Data(base64Encoded:str), png.count>=24,
              png.prefix(8).elementsEqual([137,80,78,71,13,10,26,10]),
              (1...128).contains(png[16..<20].reduce(0){$0*256+Int($1)}),
              (1...128).contains(png[20..<24].reduce(0){$0*256+Int($1)}),
              let image=NSImage(data:png), image.isValid else {return}
        icons[id]=image
    }
    // Titles and origins from the old protocol never go to disk. Skip
    // ambiguous matches and never turn a temporary solo into a saved mute.
    static func migration(_ rows:[Channel]) -> Data? {
        let groups = Dictionary(grouping:rows,by:{ $0.origin+"\0"+$0.title })
        var values = [String:[String:Any]]()
        for group in groups.values where group.count == 1 {
            let t = group[0]
            let muted = t.muted && !t.group
            guard t.changed, t.volume != 100 || muted || t.balance != 0 else { continue }
            values[LegacyLevels.match(origin:t.origin,title:t.title)] = [
                "volume":t.volume, "muted":muted, "balance":t.balance
            ]
            if values.count >= 512 {break}
        }
        guard !values.isEmpty else {return nil}
        return try? JSONSerialization.data(withJSONObject:["op":"importLevels","values":values],options:.sortedKeys)
    }

    private func saveForUpgrade(_ rows:[Channel]) {
        guard connected, legacyWorker, !rows.isEmpty else {return}
        let data = Self.migration(rows)
        if let data {
            if data != lastMigration {
                do { try LegacyLevels.store(data) }
                catch {
                    if warning.isEmpty { warn("Önceki ses ayarları kaydedilemedi.") }
                    return
                }
            }
        } else if lastMigration != nil {
            LegacyLevels.clear()
        }
        lastMigration = data
    }

    func receive(_ data:Data) {
        guard let m = try? JSONDecoder().decode(Update.self,from:data) else {return}
        switch m.type {
        case "show": requestedTab=m.id;all=true;onShow()
        case "hide": onHide()
        case "icon":acceptIcon(m)
        case "error":
            if let id=m.id {localEdits[id]=nil}
            switch m.message {
            case "access":warn("Sekmeyi açıp Chrome’daki hoparlöre tıkla. Sonra tekrar dene.")
            case "grant":warn("Sesini bağlamak istediğin sekmede ⌥⇧A tuşlarına bas.")
            default:warn(m.message ?? "Ses değiştirilemedi.")
            }
        case "tabs":
            if m.first == true { staged=[] }
            staged.append(contentsOf:m.entries ?? [])
            guard m.last == true else {return}
            // A running pre-2.5 companion can keep its audio session until Chrome
            // restarts. Compare complete snapshots only for that older protocol.
            if m.activationEvents != true {
                let active = Set(staged.filter(\.active).map(\.id))
                if let previousActive, previousActive != active,
                   requestedTab.map({ !active.contains($0) }) ?? true {
                    onHide()
                }
                previousActive = active
            }
            requestedTab = nil
            legacyWorker = m.remembersLevels != true
            if legacyWorker { saveForUpgrade(staged) }
            let ids = Set(staged.map(\.id))
            if case .tab(let id) = selected, !ids.contains(id) { self.selected=nil }
            favorites.formIntersection(ids)
            var values = staged
            for i in values.indices {
                let id=values[i].id
                if let edit=localEdits[id], edit.timeIntervalSinceNow > -0.21,
                   let old=tabs.first(where:{$0.id==id && $0.origin==values[i].origin}) {
                    values[i].volume=old.volume;values[i].balance=old.balance;values[i].muted=old.muted
                } else {localEdits[id]=nil}
            }
            if tabs != values {
                let incoming=Dictionary(values.map {($0.id,$0.origin)},uniquingKeysWith:{_,new in new})
                for old in tabs where icons[old.id] != nil && incoming[old.id] != old.origin {
                    icons[old.id]=nil
                }
                tabs = values
                checkRows()
            }
            if solo != (m.solo ?? 0) {solo=m.solo ?? 0}
        default:break
        }
    }
    func warn(_ text:String) {
        warning=text
        DispatchQueue.main.asyncAfter(deadline:.now()+8) { [weak self] in
            if self?.warning == text {self?.warning=""}
        }
    }
    func send(_ op:String,_ row:Channel?=nil,_ props:[String:Any]=[:]) {
        if op == "resetAll" && connected {
            LegacyLevels.clear()
            lastMigration = nil
        }
        var message=props
        message["op"]=op
        if let row {message["id"]=row.id;message["origin"]=row.origin}
        if let row,op=="level" || op=="balance" {
            pending["\(row.id)-\(op)"]=message
            if !flushing {
                flushing=true
                DispatchQueue.main.asyncAfter(deadline:.now()+0.03) { [weak self] in self?.flush() }
            }
            expiration?.cancel()
            let work=DispatchWorkItem { [weak self] in self?.send("list") }
            expiration=work
            DispatchQueue.main.asyncAfter(deadline:.now()+0.31,execute:work)
            return
        }
        if op == "icon" {write(message);return}
        if let row {localEdits[row.id]=nil}
        flush()
        write(message)
    }
    private func write(_ msg:[String:Any]) {
        if let data=try? JSONSerialization.data(withJSONObject:msg) { link.send(data) }
    }
    func flush() {
        for msg in pending.values { write(msg) }
        pending.removeAll();flushing=false
    }
    func level(_ row:Channel,_ v:Int) {
        guard let i=tabs.firstIndex(where:{$0.id==row.id}) else {return}
        let v=max(0,min(100,v))
        localEdits[row.id]=Date()
        if v>0 { tabs[i].volume=v }
        tabs[i].muted = v==0
        send("level",row,["volume":v])
    }
    func balance(_ row:Channel,_ v:Int) {
        guard let i=tabs.firstIndex(where:{$0.id==row.id}) else {return}
        localEdits[row.id]=Date()
        tabs[i].balance=v
        send("balance",row,["balance":v])
    }
    func setPin() {
        pinned.toggle()
        UserDefaults.standard.set(pinned,forKey:"alwaysTop")
        onPin(pinned)
    }
    func toggleOutput() {
        systemShown.toggle()
        setPanelVisible(panelVisible)
        UserDefaults.standard.set(systemShown,forKey:"miniOutput")
    }
    func shutdown() {
        setPanelVisible(false)
        flush()
        appAudio.shutdown()
        link.stop()
    }
}
