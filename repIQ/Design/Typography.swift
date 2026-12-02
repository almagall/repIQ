import SwiftUI

/// Outfit, bundled in four static weights (Resources/Fonts, SIL OFL). Every
/// size scales with the user's text-size setting via `relativeTo`.
enum RQFont {
    enum Weight: String {
        case light = "Outfit-Light"
        case regular = "Outfit-Regular"
        case medium = "Outfit-Medium"
        case semibold = "Outfit-SemiBold"
    }

    static func outfit(_ size: CGFloat, _ weight: Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(weight.rawValue, size: size, relativeTo: style)
    }
}

enum RQTypography {
    // Titles. Medium weight, not bold: Outfit's geometry carries hierarchy
    // through size, and heavy weights make it look like a poster.
    static let largeTitle = RQFont.outfit(30, .medium, relativeTo: .largeTitle)
    static let title1 = RQFont.outfit(24, .medium, relativeTo: .title)
    static let title2 = RQFont.outfit(20, .medium, relativeTo: .title2)
    static let title3 = RQFont.outfit(17, .medium, relativeTo: .title3)

    // Body
    static let headline = RQFont.outfit(16, .medium, relativeTo: .headline)
    static let body = RQFont.outfit(15, .regular, relativeTo: .body)
    static let callout = RQFont.outfit(14, .regular, relativeTo: .callout)
    static let subheadline = RQFont.outfit(13, .regular, relativeTo: .subheadline)
    static let footnote = RQFont.outfit(12, .regular, relativeTo: .footnote)
    static let caption = RQFont.outfit(11, .regular, relativeTo: .caption)

    // Numbers — weights, reps, RPE. Pair with `.monospacedDigit()` so figures
    // hold their column as they change.
    static let numbers = RQFont.outfit(22, .regular, relativeTo: .title2)
    static let numbersSmall = RQFont.outfit(15, .medium, relativeTo: .body)
    static let statValue = RQFont.outfit(15, .regular, relativeTo: .body)

    // Display numerals are Light: at 40pt and up a thin weight is what reads
    // as premium; heavy display digits read as a scoreboard.
    static let targetWeight = RQFont.outfit(44, .light, relativeTo: .largeTitle)
    /// The set prescription, read at rack distance mid-set. One per screen.
    static let poster = RQFont.outfit(64, .light, relativeTo: .largeTitle)
    /// The progression answer on Home and Progress. One per screen.
    static let hero = RQFont.outfit(46, .light, relativeTo: .largeTitle)

    static let button = RQFont.outfit(15, .medium, relativeTo: .body)
    static let tag = RQFont.outfit(10, .medium, relativeTo: .caption2)

    /// Section label. Sentence case at the call site is preferred now; screens
    /// not yet redesigned still uppercase it, so the tracking stays modest.
    static let label = RQFont.outfit(11, .medium, relativeTo: .caption)
    static let labelTracking: CGFloat = 0.6

    // MARK: - Tide (Progress tab) — same family, kept as named tokens so the
    // existing call sites keep working.

    static let figureXL = RQFont.outfit(52, .light, relativeTo: .largeTitle)
    static let figureL = RQFont.outfit(32, .light, relativeTo: .largeTitle)
    static let figureM = RQFont.outfit(20, .regular, relativeTo: .title3)

    static let sheetTitle = RQFont.outfit(16, .medium, relativeTo: .headline)
    static let sheetBody = RQFont.outfit(13, .regular, relativeTo: .subheadline)
    static let sheetCaption = RQFont.outfit(11, .regular, relativeTo: .caption)

    static let sheetLabel = RQFont.outfit(11, .medium, relativeTo: .caption)
    static let sheetLabelTracking: CGFloat = 0.4

    /// Large light numerals want slightly tighter spacing.
    static let figureTracking: CGFloat = -1
}

extension View {
    /// Uppercase technical label: the font and the tracking it depends on.
    /// SwiftUI's `Font` cannot carry tracking, so the pair has to travel as a
    /// modifier rather than a single token.
    func rqLabel() -> some View {
        // No letter-spacing: tracked small labels were one of the
        // "generated UI" tells the redesign removed.
        font(RQTypography.label)
    }

    /// Sheet-layout section header. Uppercased at the call site so the string
    /// stays readable in code.
    func rqSheetLabel() -> some View {
        font(RQTypography.sheetLabel)
    }

    /// Display figure: tightened tracking plus tabular digits, which together
    /// are the difference between a number that looks set and one that looks
    /// typed.
    // No .monospacedDigit(): Outfit's tabular "1" has a slab foot that reads
    // as a typewriter face at display size. Static figures don't need
    // fixed-width digits; only ticking ones (timers) do.
    func rqFigure(_ font: Font) -> some View {
        self.font(font)
            .tracking(RQTypography.figureTracking)
    }
}
