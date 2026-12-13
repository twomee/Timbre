#if canImport(GEQCore)
    import GEQCore
#endif
#if canImport(TimbreStoreObjC)
    import TimbreStoreObjC
#endif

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
            isCallRoute: TMBPaneSupport.isCallRouteOutput(route))
    }
}
