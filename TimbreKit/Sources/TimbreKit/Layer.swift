/// The two filter layers of a device profile (docs/STORE.md): the imported
/// headphone correction and the Sound preset on top of it.
public enum Layer: Equatable, CaseIterable {
    case correction
    case sound
}
