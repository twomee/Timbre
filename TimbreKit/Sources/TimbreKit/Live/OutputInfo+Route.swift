import GEQCore
import TimbreStoreObjC

extension OutputKind {
    init(_ kind: geq_device_kind) {
        self = OutputKind(rawValue: Int(kind.rawValue)) ?? .other
    }

    var deviceKind: geq_device_kind { geq_device_kind(rawValue: UInt32(rawValue)) }
}

extension OutputInfo {
    /// The output the app edits for the current route, by the pane's rules
    /// (TMBPaneSupport): no route is the speaker, and a call on the earpiece
    /// edits the speaker profile. `isCallRoute` is the route's own.
    public init(editableFor route: TMBOutput?) {
        let editable = TMBPaneSupport.editableOutput(forCurrent: route)
        self.init(
            deviceId: editable.deviceId, kind: OutputKind(editable.kind),
            displayName: TMBPaneSupport.displayName(for: editable),
            isCallRoute: TMBPaneSupport.isCallRouteOutput(route),
            portType: editable.portType, uid: editable.rawUid)
    }

    /// The TMBOutput the publisher resolves; nil if the route fields no longer
    /// give this device id.
    var tmbOutput: TMBOutput? {
        guard let rebuilt = TMBOutput(portType: portType, uid: uid, name: displayName),
            rebuilt.deviceId == deviceId
        else { return nil }
        return rebuilt
    }
}
