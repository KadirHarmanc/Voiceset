import AppKit
import Carbon

/// Control a running player's own volume without launching it or capturing audio.
/// Call from a serial background queue. A consent prompt can block until answered.
enum PlayerVolume {
    enum Error: Swift.Error, Equatable {
        case permissionRequired, permissionDenied, unavailable, failed
    }

    enum Player: String {
        case spotify = "com.spotify.client"
        case music = "com.apple.Music"
        case tv = "com.apple.TV"
        case quickTime = "com.apple.QuickTimePlayerX"
        case vlc = "org.videolan.vlc"
    }

    static func supports(_ bundleID: String) -> Bool { Player(rawValue: bundleID) != nil }

    static func read(_ bundleID: String, prompt: Bool) throws -> Int {
        try access(bundleID, prompt: prompt, percent: nil)
    }

    static func set(_ bundleID: String, percent: Int) throws -> Int {
        try access(bundleID, prompt: false, percent: percent)
    }

    private static func access(_ id: String, prompt: Bool, percent: Int?) throws -> Int {
        guard let player = Player(rawValue: id),
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: id)
                .first(where: { !$0.isTerminated && $0.isFinishedLaunching && $0.processIdentifier > 0 })
        else { throw Error.unavailable }

        var major: Int?
        if player == .vlc, let url = app.bundleURL,
           let version = Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            major = version.split(separator: ".").first.flatMap { Int($0) }
        }
        let target = Descriptor(processIdentifier: app.processIdentifier)
        try check(AEDeterminePermissionToAutomateTarget(target.aeDesc, AEEventClass(typeWildCard),
                                                        AEEventID(typeWildCard), prompt))
        return try control(player, major: major, target: target, percent: percent) { event in
            guard !app.isTerminated else { throw Error.unavailable }
            // Never allow an ordinary refresh or a slider write to raise a prompt,
            // even if permission was reset between checking it and sending.
            let mode = AESendMode(kAEWaitReply | kAENeverInteract | kAEDoNotPromptForUserConsent)
            var raw = AppleEvent()
            try check(AESendMessage(event.aeDesc, &raw, mode, 36)) // 0.6 seconds at 60 ticks/sec
            let reply = Descriptor(aeDescNoCopy: &raw)
            try check(reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value ?? 0)
            return reply.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))
        }
    }

    static func check(_ status: OSStatus) throws {
        switch Int(status) {
        case 0: return
        case errAEEventWouldRequireUserConsent: throw Error.permissionRequired
        case errAEEventNotPermitted: throw Error.permissionDenied
        case procNotFound, connectionInvalid, errAENoSuchObject, errAEIllegalIndex: throw Error.unavailable
        default: throw Error.failed
        }
    }

    typealias Descriptor = NSAppleEventDescriptor

    private static func code(_ name: String) -> OSType {
        name.utf8.reduce(0) { ($0 << 8) | OSType($1) }
    }

    private static func object(_ kind: OSType, _ form: OSType, key: Descriptor,
                               container: Descriptor = .null()) throws -> Descriptor {
        let record = Descriptor.record()
        record.setDescriptor(.init(typeCode: kind), forKeyword: AEKeyword(keyAEDesiredClass))
        record.setDescriptor(.init(enumCode: form), forKeyword: AEKeyword(keyAEKeyForm))
        record.setDescriptor(key, forKeyword: AEKeyword(keyAEKeyData))
        record.setDescriptor(container, forKeyword: AEKeyword(keyAEContainer))
        guard let specifier = record.coerce(toDescriptorType: DescType(typeObjectSpecifier))
        else { throw Error.failed }
        return specifier
    }

    /// The transport is injected so the full descriptor exchange can be tested offline.
    static func control(_ player: Player, major: Int?, target: Descriptor, percent: Int?,
                        send: (Descriptor) throws -> Descriptor?) throws -> Int {
        func event(_ suite: OSType, _ command: OSType) -> Descriptor {
            Descriptor(eventClass: suite, eventID: command, targetDescriptor: target,
                       returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        }

        // QuickTime exposes volume on the front movie. The other players use app properties.
        let container = player == .quickTime
            ? try object(OSType(cDocument), OSType(formAbsolutePosition), key: .init(int32: 1))
            : Descriptor.null()
        func property(_ id: String, set value: Descriptor? = nil) throws -> Descriptor? {
            let request = event(OSType(kAECoreSuite), OSType(value == nil ? kAEGetData : kAESetData))
            let prop = try object(OSType(cProperty), OSType(formPropertyID),
                                  key: .init(typeCode: code(id)), container: container)
            request.setParam(prop, forKeyword: AEKeyword(keyDirectObject))
            if let value { request.setParam(value, forKeyword: AEKeyword(keyAEData)) }
            return try send(request)
        }

        let volume: String
        let mute: String?
        let scale: Double
        switch player {
        case .spotify: (volume, mute, scale) = ("pVol", nil, 100)
        case .music, .tv: (volume, mute, scale) = ("pVol", "pMut", 100)
        case .quickTime: (volume, mute, scale) = ("volu", "mute", 1)
        case .vlc:
            // VLC 3 uses AOUT_VOLUME_DEFAULT, VLC 4 exposes a normalized float.
            guard major == 3 || major == 4 else { throw Error.unavailable }
            (volume, mute, scale) = ("AAAV", "AAMU", major == 3 ? 256 : 1)
        }
        func muted() throws -> Bool {
            guard let mute else { return false }
            guard let value = try property(mute)?.coerce(toDescriptorType: DescType(typeBoolean))
            else { throw Error.unavailable }
            return value.booleanValue
        }
        if let percent {
            let level = Double(min(100, max(0, percent))) * scale / 100
            if level == 0, let mute, player != .vlc {
                _ = try property(mute, set: .init(boolean: true))
            } else {
                let value = scale == 1 ? Descriptor(double: level) : Descriptor(int32: Int32(level.rounded()))
                _ = try property(volume, set: value)
                // Set the requested level before unmuting to avoid a burst at the old volume.
                if level > 0, let mute, try muted() {
                    if player == .vlc {
                        // VLC's AAMU is read-only. Only toggle if still muted.
                        _ = try send(event(code("VLC#"), code("VLC6")))
                    } else {
                        _ = try property(mute, set: .init(boolean: false))
                    }
                }
            }
        }
        if try muted() { return 0 }
        guard let value = try property(volume)?.coerce(toDescriptorType: DescType(typeIEEE64BitFloatingPoint)),
              value.doubleValue.isFinite, value.doubleValue >= 0 else { throw Error.unavailable }
        return Int((min(scale, value.doubleValue) * 100 / scale).rounded())
    }
}
