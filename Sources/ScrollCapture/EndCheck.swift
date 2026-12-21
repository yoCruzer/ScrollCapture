import CoreGraphics

/// Only claim the end of the currently exposed content. Without a usable
/// scroll range or without the bottom edge in the crop, defer to the user.
struct EndCheck {
    let viewport: CGRect?
    let maximum: Double?
    let value: Double
    let selected: CGRect
    let verifiedSteps: Int
    var browserEnd = false
    var eligible: Bool {
        guard let viewport, !viewport.isEmpty, viewport.maxY.isFinite,
              verifiedSteps > 0, maximum == 1 || browserEnd, value == 1 else { return false }
        return selected.maxY >= viewport.maxY && selected.minY < viewport.maxY
            && selected.midX >= viewport.minX && selected.midX < viewport.maxX
    }
}


// Safari reports a zero AX maximum for a moving scrollbar. Require an
// independent, moving document rectangle that agrees with the viewport and
// the normalized position before accepting its bottom.
struct BrowserScrollPosition: Equatable {
    let viewport: CGRect
    let page: CGRect
    let value: Double

    private var agrees: Bool {
        let travel = page.height - viewport.height
        return travel.isFinite && travel > 1 &&
            value.isFinite && (0...1).contains(value) &&
            abs(page.minX - viewport.minX) < 0.5 && abs(page.width - viewport.width) < 0.5 &&
            abs((viewport.minY - page.minY) - value * travel) <= 1
    }

    func ends(after previous: Self) -> Bool {
        guard agrees, previous.agrees, value == 1, previous.value < value,
              previous.viewport == viewport, previous.page.size == page.size,
              previous.page.minY > page.minY else { return false }
        return abs(page.maxY - viewport.maxY) < 0.5
    }
}
