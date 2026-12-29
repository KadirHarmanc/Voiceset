import SwiftUI
import AppKit
private typealias LocalState<T> = SwiftUI.State<T>

struct DragStrip: NSViewRepresentable {
    var dragging: () -> Void
    final class Grip: NSView {
        var dragging: () -> Void = {}
        override func mouseDown(with event:NSEvent) {
            dragging()
            window?.performDrag(with:event)
        }
        override func acceptsFirstMouse(for event:NSEvent?) -> Bool {true}
    }
    func makeNSView(context:Context)->Grip {Grip()}
    func updateNSView(_ nsView:Grip,context:Context) { nsView.dragging = dragging }
}

// The waveform signifies playback. No sampling or recording is involved.
private struct SoundIcon: View {
    let playing: Bool
    let muted: Bool
    let level: Int
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme
    @LocalState private var hover=false
    private var waves: Bool { playing && !muted && !hover }
    private var speaker: String {
        if muted || level == 0 { return "speaker.slash.fill" }
        return level < 50 ? "speaker.wave.1.fill" : "speaker.wave.2.fill"
    }
    var body: some View {
        ZStack {
            if waves {
                Image(systemName:"waveform")
                    .foregroundStyle(scheme == .dark ? Color(red:0.53,green:0.9,blue:0.8) : Color(red:0.01,green:0.43,blue:0.35))
                    .symbolEffect(.variableColor.iterative, options:.repeating.speed(0.7), isActive:!reduced)
            } else {
                Image(systemName:speaker)
                    .foregroundStyle(.primary.opacity(hover ? 1 : muted ? 0.46 : 0.78))
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .font(.system(size:12,weight:.medium))
        .frame(width:22,height:PanelGeometry.rowHeight)
        .contentShape(Rectangle())
        .onHover { hover=$0 }
        .animation(reduced ? nil : .easeOut(duration:0.14),value:waves)
        .animation(reduced ? nil : .smooth(duration:0.16),value:speaker)
    }
}

private struct Track: View {
    @ObservedObject var state: Mixer
    let row: MixerRow
    private var tab: Channel? { if case let .tab(value) = row { return value }; return nil }
    private var app: AppChannel? { if case let .application(value) = row { return value }; return nil }
    @LocalState private var input = ""
    @LocalState private var balance = false
    @FocusState private var typing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var id: MixerRow.ID { row.id }
    private var image: NSImage? {
        if let tab { return state.icons[tab.id] }
        if let app { return state.appIcons[app.id] }
        return nil
    }
    private var label: String { app?.app.name ?? tab.map(state.name(for:)) ?? "Mac" }
    private var muted: Bool { app.map { $0.volume == 0 } ?? tab?.muted ?? state.macMute }
    private var value: Int { muted ? 0 : (app?.volume ?? tab?.volume ?? state.macVolume) }
    private var editing: Bool { state.selected == id }
    private var saved: Bool { tab.map { state.favorites.contains($0.id) } ?? false }
    private func set(_ level:Int) {
        if let app {state.levelApp(app,level)} else if let tab {state.level(tab,level)} else {state.changeOutput(level)}
    }
    private func mute() {
        if let app {state.muteApp(app)} else if let tab {state.send("mute",tab,["muted":!tab.muted])} else {state.muteOutput()}
    }
    private func begin(_ stereo: Bool = false) {
        input = String(value)
        balance = stereo
        state.selected = id
        if !stereo { DispatchQueue.main.async { if editing { typing=true } } }
    }
    private func submit() {
        if let n=Int(input) { set(min(100,max(0,n))) }
        state.selected=nil
    }
    @Environment(\.colorScheme) private var scheme
    @LocalState private var adjusting=false
    @LocalState private var pointing=false
    private var showLevel: Bool { (pointing || adjusting) && !editing }
    private var symbol: String {
        switch tab?.host {
        case "mail.google.com", "outlook.live.com": return "envelope.fill"
        case "youtube.com", "netflix.com", "twitch.tv": return "play.rectangle.fill"
        case "music.apple.com", "music.youtube.com", "open.spotify.com", "tiktok.com": return "music.note"
        case "meet.google.com", "zoom.us": return "video.fill"
        case "instagram.com": return "camera.fill"
        case "search.google.com", "google.com": return "magnifyingglass"
        case "github.com": return "chevron.left.forwardslash.chevron.right"
        case nil: return "macbook"
        default: return "globe"
        }
    }
    private var titleWidth: CGFloat {
        guard let app else { return 109 }
        if app.volume == nil { return 144 }
        return label.count > 11 ? 128 : 109
    }
    private var title: some View {
        HStack(spacing:9) {
            ZStack {
                if let image {
                    Image(nsImage:image).resizable().interpolation(.high).scaledToFit()
                } else {
                    Image(systemName:symbol).font(.system(size:13,weight:.medium)).foregroundStyle(.secondary)
                }
            }.frame(width:17,height:17).accessibilityHidden(true)
            HStack(spacing:3) {
                if saved {Image(systemName:"star.fill").font(.system(size:7)).foregroundStyle(.secondary)}
                if let range = label.range(of:" · ", options:.backwards) {
                    Text(String(label[..<range.lowerBound])).lineLimit(1).truncationMode(.tail).minimumScaleFactor(0.88)
                    Text(String(label[range.upperBound...])).font(.system(size:10.5,weight:.medium)).monospacedDigit()
                        .foregroundStyle(.secondary).fixedSize()
                } else {
                    Text(label).lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.9)
                }
            }.foregroundStyle(.primary.opacity(muted ? 0.70 : 1))
        }.frame(width:titleWidth,height:PanelGeometry.rowHeight,alignment:.leading)
            .contentShape(Rectangle())
    }

    private var slider: some View {
        Slider(value:Binding(get:{Double(value)},set:{next in
            let n = Int(next.rounded())
            if n != value {set(n)}
        }),in:0...100,onEditingChanged:{ active in adjusting=active })
            .controlSize(.small)
            .tint(scheme == .dark ? .white : .accentColor)
            .disabled(id == .output && !state.canSet)
            .accessibilityLabel(label+" ses düzeyi")
            .accessibilityValue("%\(value)")
            .frame(height:PanelGeometry.rowHeight)
            .contentShape(Rectangle())
            .onHover{pointing=$0}
    }

    private var muteButton: some View {
        Button(action:mute) {
            ZStack(alignment:.trailing) {
                SoundIcon(playing:app?.app.running ?? tab?.audible ?? false,muted:muted,level:value)
                    .opacity(showLevel ? 0 : 1)
                if showLevel {
                    Text("%\(value)")
                        .font(.system(size:11.5,weight:.medium,design:.rounded)).monospacedDigit()
                        .foregroundStyle(.primary.opacity(0.88))
                        .contentTransition(reduced ? .identity : .numericText())
                        .animation(reduced ? nil : .linear(duration:0.08),value:value)
                        .transition(.opacity)
                }
            }
            .frame(width:40,height:PanelGeometry.rowHeight,alignment:.trailing)
            .contentShape(Rectangle())
            .animation(reduced ? nil : .easeInOut(duration:0.11),value:showLevel)
        }
        .disabled(id == .output && !state.canMute)
        .help(muted ? "Sesi aç" : "Sustur")
        .accessibilityLabel(label+(muted ? " sesini aç":" sesini kapat"))
    }

    var body: some View {
        HStack(spacing:0) {
            if let tab {
                Button {
                    if editing { state.selected=nil } else { begin() }
                } label:{title}
                    .accessibilityLabel(label+(editing ? " düzenlemeyi kapat" : " ses yüzdesini düzenle"))
                    .help(tab.title+"\nPencere \(tab.win) · Sekme \(tab.index)")
                    .onChange(of:tab.origin, initial:true) {_,_ in state.loadIcon(tab)}
            } else if let app {
                if app.volume == nil {
                    title.help(label + " · Mac uygulaması")
                } else {
                    Button {
                        if editing { state.selected=nil } else { begin() }
                    } label: { title }
                    .help(label + " · Mac uygulaması")
                    .accessibilityLabel(label+" uygulaması")
                }
            } else { title.help(state.device) }
            if let app, app.volume == nil {
                connection(app)
            } else if editing {
                editor.padding(.leading,8)
                    .transition(reduced ? .identity : .opacity.combined(with:.scale(scale:0.95)))
            } else {
                slider.padding(.leading,8)
                muteButton
            }
        }
        .font(.system(size:13,weight:.medium))
        .buttonStyle(.plain)
        .frame(height:PanelGeometry.rowHeight)
        .animation(reduced ? nil : .snappy(duration:0.18),value:editing)
        .contextMenu {
            if let tab {
                Button("Yüzde gir…") {begin()}
                Button(state.solo == tab.id ? "Diğer sesleri geri aç" : "Yalnız dinle") {state.send("solo",tab)}
                    .disabled(tab.muted && !tab.group && state.solo != tab.id)
                Button(saved ? "Sabitlemeyi kaldır":"Üste sabitle") {state.toggleFavorite(tab)}
                Divider()
                if tab.mode == "stream" {
                    Button("Sol ve sağ dengesi…"){begin(true)}
                    Button("Ses bağlantısını kes"){state.send("reset",tab)}
                } else {
                    Button("Ses çıkışını bağla"){state.send("connect",tab)}
                }
                Button("Sıfırla"){state.send("reset",tab)}
            } else if let app, app.volume != nil {
                Button("Yüzde gir…") {begin()}
                if !app.usesPlayer {
                    Button("Ses bağlantısını kes") {state.disconnectApp(app)}
                }
            }
        }
    }

    private func connection(_ app:AppChannel) -> some View {
        let waiting = app.control == .pending
        let caption = waiting ? "Bağlanıyor…" : app.control == .denied ? "İzni kontrol et" :
            app.control == .unavailable ? "Tekrar dene" : "Bağla"
        return HStack(spacing:0) {
            Spacer()
            Button { state.connectApp(app) } label: {
                Text(caption).font(.system(size:11.5,weight:.medium))
                    .padding(.horizontal,10).frame(height:21)
                    .background(.primary.opacity(0.07),in:Capsule())
            }
            .disabled(waiting)
            .help(app.usesPlayer ? "Oynatıcının sesini ayarlamak için Otomasyon izni iste" :
                   "Yalnızca bu uygulamanın sesini işle. macOS sistem sesi izni isteyebilir.")
            .accessibilityLabel(label+" · "+caption)
            Image(systemName:app.app.running ? "waveform" : "pause.fill")
                .font(.system(size:11,weight:.medium)).foregroundStyle(.secondary)
                .frame(width:22,height:PanelGeometry.rowHeight).padding(.leading,12)
                .accessibilityLabel(app.app.running ? "Ses çıkışı etkin" : "Beklemede")
        }
    }

    @ViewBuilder private var editor: some View {
        if balance, let tab, tab.mode == "stream" {
            HStack(spacing:3) {
                Slider(value:Binding(get:{Double(tab.balance)},set:{state.balance(tab,Int($0))}),in:-100...100)
                    .controlSize(.mini).accessibilityLabel("Sol ve sağ dengesi")
                Button {state.balance(tab,0)} label:{Image(systemName:"circle.lefthalf.filled")}.help("Ortala")
                Button {state.selected=nil} label:{Image(systemName:"checkmark")}.help("Bitti")
            }.font(.system(size:11))
        } else {
            HStack(spacing:9) {
                Button {set(value-1)} label:{Image(systemName:"minus")}.disabled(value==0).help("%1 azalt")
                TextField("0–100",text:$input).textFieldStyle(.plain)
                    .multilineTextAlignment(.center).monospacedDigit()
                    .focused($typing).onSubmit(submit).accessibilityLabel("Ses yüzdesi")
                    .onChange(of:value) { _,v in input=String(v) }
                    .onExitCommand {state.selected=nil}
                    .frame(height:23).background(.primary.opacity(0.08),in:Capsule())
                Button {set(value+1)} label:{Image(systemName:"plus")}.disabled(value==100).help("%1 artır")
                Button(action:submit) {Image(systemName:"checkmark")}.help("Uygula")
            }.font(.system(size:11,weight:.medium))
        }
    }
}

struct Widget:View {
    @ObservedObject var state:Mixer
    @FocusState private var field:Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    var dragging:()->Void
    var resized:()->Void
    private var restore:Bool {state.solo != 0 || state.tabs.contains(where:\.group)}
    private var motion:Animation? { reduced ? nil : .smooth(duration:0.2) }
    var body:some View {
        VStack(spacing:0) {
            if state.systemShown {Track(state:state,row:.output)}
            if !state.warning.isEmpty {
                HStack {
                    Text(state.warning).font(.system(size:11)).lineLimit(3)
                    Spacer()
                    Button{state.warning=""}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain)
                }.frame(height:44)
            }
            if state.displayed.isEmpty {
                HStack {
                    Text(!state.query.isEmpty ? "Sonuç bulunamadı" : !state.all ?
                         "Sesli veya ayarlı kaynak yok" : !state.connected ?
                         "Ses çalan uygulama yok" : "Açık uygulama veya sekme yok")
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !state.all && !state.searching {Button("Tümü"){state.all=true}.buttonStyle(.plain)}
                }.font(.system(size:12)).frame(height:PanelGeometry.rowHeight)
            } else {
                sourceList
            }
            footer.frame(height:PanelGeometry.bottom-6).padding(.bottom,6)
        }
        .padding(.horizontal,15).padding(.top,PanelGeometry.top)
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
        .glassEffect(.regular,in:RoundedRectangle(cornerRadius:21,style:.continuous))
        .onChange(of:state.height){_,_ in resized()}
        .onChange(of:state.query){_,_ in state.selected=nil}
        .onExitCommand {
            if state.selected != nil {state.selected=nil}
            else if state.searching {state.closeSearch()}
            else if state.expanded {disclose()}
            else {state.onHide()}
        }
    }
    @LocalState private var disclosureHover = false
    // Drive the reveal from the panel's actual height. Reversing the resize
    // retraces the same path without deferred changes left over from a click.
    private func reveal(_ index:Int, height:CGFloat) -> CGFloat {
        guard !reduced, !state.searching, index >= PanelGeometry.compactRows,
              index < PanelGeometry.maxRows else { return 1 }
        let portion = min(1,max(0,height / PanelGeometry.rowHeight - CGFloat(index)))
        return 1 - (1-portion)*(1-portion)
    }
    private var sourceList: some View {
        ScrollViewReader { reader in
            GeometryReader { viewport in
                let height = viewport.size.height
                let compactHeight = CGFloat(PanelGeometry.compactRows) * PanelGeometry.rowHeight
                let closing = !reduced && !state.showingList && height > compactHeight + 0.5
                let rows = closing ? state.visible : state.displayed
                ScrollView(.vertical) {
                    LazyVStack(spacing:0) {
                        ForEach(rows.enumerated(),id:\.element.id) { index,row in
                            let amount = reveal(index,height:height)
                            Track(state:state,row:row)
                                .id(row.id)
                                .opacity(amount)
                                .offset(y:7*(1-amount))
                                .allowsHitTesting(!closing || index < PanelGeometry.compactRows)
                                .accessibilityHidden(closing && index >= PanelGeometry.compactRows)
                        }
                    }
                    .animation(motion,value:rows.map(\.id))
                    // Reserve the outer margin for the macOS overlay scrollbar.
                    .padding(.trailing,12)
                }
                .padding(.trailing,-12)
                .scrollBounceBehavior(.basedOnSize)
                .scrollDisabled(!state.showingList)
                .scrollIndicators(state.showingList ? .automatic : .hidden)
                .onChange(of:state.showingList) { _,large in
                    if !large, let first=state.visible.first {
                        reader.scrollTo(first.id,anchor:.top)
                    }
                }
                .onChange(of:state.query) { _,_ in
                    if let first=state.displayed.first {reader.scrollTo(first.id,anchor:.top)}
                }
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
    }
    private func disclose() {
        state.toggleExpanded()
    }
    private var disclosure:some View {
        let label = state.expanded ? "Daha az göster" : "Tümünü gör"
        return Button(action:disclose) {
            Text(label)
                .contentTransition(reduced ? .identity : .opacity)
                .frame(width:108,height:24)
                .background(.primary.opacity(disclosureHover ? 0.075 : 0),in:Capsule())
                .contentShape(Capsule())
        }
        .onHover {disclosureHover=$0}
        .accessibilityLabel(label)
        .animation(reduced ? nil : .easeInOut(duration:0.16),value:state.expanded)
        .animation(reduced ? nil : .easeOut(duration:0.12),value:disclosureHover)
    }
    private var footer:some View {
        HStack(spacing:6) {
            if state.searching {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("Uygulama veya sekme ara",text:$state.query).textFieldStyle(.plain).focused($field)
                Text("\(state.visible.count)").monospacedDigit().foregroundStyle(.secondary)
                Button {state.closeSearch()} label:{Image(systemName:"xmark.circle.fill").frame(width:24,height:24)}
                    .help("Aramayı kapat")
            } else {
                Button {
                    state.selected=nil
                    state.searching=true
                    DispatchQueue.main.async {field=true}
                } label:{
                    Image(systemName:"magnifyingglass").frame(width:24,height:24).contentShape(Rectangle())
                }.foregroundStyle(.secondary).help("Uygulama veya sekme ara").accessibilityLabel("Uygulama veya sekme ara")
                ZStack {
                    DragStrip(dragging:dragging).help("Paneli sürükle")
                    if state.visible.count > PanelGeometry.compactRows || state.expanded {
                        disclosure.transition(reduced ? .identity : .opacity)
                    }
                }.frame(maxWidth:.infinity)
                menu.frame(width:24,height:24)
            }
        }
        .buttonStyle(.plain).font(.system(size:11.5,weight:.medium))
        .animation(motion,value:state.searching)
    }
    private var menu:some View {
        Menu {
            Button(state.all ? "Sesli ve ayarlı olanlar":"Tümünü göster"){
                state.reopen()
                state.all.toggle()
            }
            Button(restore ? "Diğer sekmeleri geri aç":"Sekmeleri sustur"){
                if restore {state.send("restore")}else{state.send("group",nil,["ids":state.tabs.filter{!$0.muted}.map(\.id)])}
            }.disabled(state.tabs.isEmpty)
            Menu("Panel") {
                Toggle("Hep üstte tut",isOn:Binding(get:{state.pinned},set:{ _ in state.setPin()}))
                Toggle("Mac sesini göster",isOn:Binding(get:{state.systemShown},set:{ _ in state.toggleOutput()}))
                Button("Simgenin altına taşı"){state.onAttach()}.disabled(state.aligned)
                Divider()
                Button("Tüm sekmeleri sıfırla"){state.send("resetAll")}.disabled(!state.connected)
            }
            Divider()
            Button("Gizle"){state.onHide()}
            Button("Çık"){NSApp.terminate(nil)}
        }label:{Image(systemName:state.all ? "ellipsis":"line.3.horizontal.decrease.circle.fill").frame(width:22,height:20)}
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Ayarlar").foregroundStyle(.secondary)
    }
}
