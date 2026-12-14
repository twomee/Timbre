import SwiftUI

extension Binding where Value == String {
    /// The same text, cut to `limit` UTF-16 units as it is typed or pasted
    /// (`TextLimits.clipped`), so a field can never hold more than the store keeps.
    func limited(to limit: Int) -> Binding<String> {
        Binding(
            get: { wrappedValue },
            set: { wrappedValue = TextLimits.clipped($0, to: limit) })
    }
}
