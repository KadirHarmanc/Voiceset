import AppKit
import Carbon

/// Inspect descriptors locally. No player, permissions or Apple Event delivery needed.
@main
enum PlayerVolumeTest {
    typealias Descriptor = NSAppleEventDescriptor

    static func code(_ text: String) -> OSType {
        text.utf8.reduce(0) { $0 * 256 + UInt32($1) }
    }

    static func main() throws {
        precondition(!PlayerVolume.supports("com.spotify.client.helper"))
        precondition(!PlayerVolume.supports("com.google.Chrome"))
        for (status, expected): (Int, PlayerVolume.Error) in [
            (errAEEventWouldRequireUserConsent, .permissionRequired), (errAEEventNotPermitted, .permissionDenied),
            (procNotFound, .unavailable), (errAENoSuchObject, .unavailable), (errAETimeout, .failed)
        ] {
            do { try PlayerVolume.check(OSStatus(status)); fatalError("Missed Apple Event error") }
            catch { precondition(error as? PlayerVolume.Error == expected) }
        }
        let target = Descriptor(processIdentifier: getpid())
        for (player, major, prop, mute, scale): (PlayerVolume.Player, Int?, String, String?, Double) in [
            (.spotify, nil, "pVol", nil, 100), (.music, nil, "pVol", "pMut", 100),
            (.tv, nil, "pVol", "pMut", 100), (.quickTime, nil, "volu", "mute", 1),
            (.vlc, 3, "AAAV", "AAMU", 256), (.vlc, 4, "AAAV", "AAMU", 1)
        ] {
            precondition(PlayerVolume.supports(player.rawValue))
            var muted = mute != nil
            var volume = scale * 0.88
            var writes = 0
            func control(_ percent: Int?) throws -> Int {
                try PlayerVolume.control(player, major: major, target: target, percent: percent) { event in
                    if event.eventClass == code("VLC#") {
                        precondition(player == .vlc && event.eventID == code("VLC6") && muted)
                        muted = false
                        writes += 1
                        return nil
                    }
                    precondition(event.eventClass == code("core"))
                    let object = event.paramDescriptor(forKeyword: code("----"))!
                    precondition(object.descriptorType == code("obj "))
                    let container = object.forKeyword(code("from"))!
                    if player == .quickTime {
                        precondition(container.forKeyword(code("want"))?.typeCodeValue == code("docu"))
                        precondition(container.forKeyword(code("seld"))?.int32Value == 1)
                    } else { precondition(container.descriptorType == code("null")) }
                    let key = object.forKeyword(code("seld"))!.typeCodeValue
                    precondition(key == code(prop) || key == mute.map(code))
                    if event.eventID == code("setd") {
                        let data = event.paramDescriptor(forKeyword: code("data"))!
                        writes += 1
                        if key == code(prop) { volume = data.doubleValue }
                        else { precondition(player != .vlc); muted = data.booleanValue }
                        return nil
                    }
                    precondition(event.eventID == code("getd"))
                    if key != code(prop) { return Descriptor(boolean: muted) }
                    return scale == 1 ? Descriptor(double: volume) : Descriptor(int32: Int32(volume.rounded()))
                }
            }
            let initial = try control(nil)
            precondition(initial == (muted ? 0 : 88) && writes == 0)
            for n in [27, 35, 0, 42, -10, 200] {
                let applied = try control(n)
                precondition(applied == min(100, max(0, n)))
                precondition(n <= 0 || !muted)
                let count = writes
                let refreshed = try control(nil)
                precondition(refreshed == applied && writes == count)
            }
        }
        do {
            _ = try PlayerVolume.control(.spotify, major: nil, target: target, percent: nil) { _ in nil }
            fatalError("A missing reply must not be mistaken for silence")
        } catch PlayerVolume.Error.unavailable {}
        print("Player volume descriptor and authorization tests passed.")
    }
}
