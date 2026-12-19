import CoreGraphics

/// Only claim the end of the currently exposed content. Without a usable
/// scroll range or without the bottom edge in the crop, defer to the user.
struct EndCheck {
    let viewport: CGRect?
    let maximum: Double?
    let value: Double
    let selected: CGRect
    let verifiedSteps: Int
    var eligible: Bool {
        guard let viewport, !viewport.isEmpty, viewport.maxY.isFinite,
              verifiedSteps > 0, maximum == 1, value == 1 else { return false }
        return selected.maxY >= viewport.maxY && selected.minY < viewport.maxY
            && selected.midX >= viewport.minX && selected.midX < viewport.maxX
    }
}
