import Foundation
#if canImport(TimbreStoreObjC)
    import TimbreStoreObjC
#endif

/// `OutputProviding` over TMBOutputs: the current route, mapped to the output
/// the app edits (`OutputInfo(editableFor:)`), and a callback on every
/// AVAudioSession route change. The notification is observed by name, so
/// TimbreKit never links AVFAudio (TMBOutputs reaches AVAudioSession at runtime).
///
/// Thin glue, untested by design: the mapping is tested in AppModelTests and
/// the route lookup needs a device.
public final class TMBOutputsAdapter: OutputProviding {
    private static let routeChange = Notification.Name("AVAudioSessionRouteChangeNotification")

    public var onChange: (() -> Void)?
    private let center: NotificationCenter
    private var observer: NSObjectProtocol?

    public init(center: NotificationCenter = .default) {
        self.center = center
        observer = center.addObserver(forName: Self.routeChange, object: nil, queue: .main) {
            [weak self] _ in self?.onChange?()
        }
    }

    deinit {
        if let observer { center.removeObserver(observer) }
    }

    public func current() -> OutputInfo {
        OutputInfo(editableFor: TMBOutputs.currentOutput())
    }
}
