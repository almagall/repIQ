import SwiftUI

enum RQColors {
    // Primary — repIQ's electric blue. `accentDeep` → `accentLight` is the
    // gradient on primary actions; the flat `accent` is for glows, rings and
    // marks.
    static let accent = Color(hex: "00AAFF")
    static let accentLight = Color(hex: "38C8FF")
    static let accentDark = Color(hex: "0088CC")
    static let accentDeep = Color(hex: "0A8BFF")
    /// Text and icons on an accent tint (a selected chip, a badge).
    static let accentInk = Color(hex: "7FD4FF")
    /// Text on the solid accent gradient.
    static let onAccent = Color(hex: "03121F")

    // Backgrounds. Screens draw `RQScreenBackground` — a fade from a deep
    // blue at the top to near-black — and cards are translucent glass over
    // it (`rqGlass`), so depth comes from the light, not from heavy fills.
    // These flat values remain for opaque surfaces (sheets, the tab bar).
    static let background = Color(hex: "070B10")
    static let backgroundTop = Color(hex: "0B2740")
    static let backgroundMid = Color(hex: "08131D")
    static let surfacePrimary = Color(hex: "0D1620")
    static let surfaceSecondary = Color(hex: "122030")
    static let surfaceTertiary = Color(hex: "1A2A3A")
    /// The opaque bar under the tab buttons.
    static let tabBar = Color(hex: "0A1017")

    // Glass — the translucent card over the screen gradient.
    static let glassFill = Color.white.opacity(0.04)
    static let glassStroke = Color.white.opacity(0.07)
    static let glassDivider = Color.white.opacity(0.07)
    /// The unfilled part of a ring or bar.
    static let track = Color(hex: "16283A")

    // Structure - the 1px rules the flow layout is built on. Distinct from the
    // text ramp: a border is not disabled text and should not borrow its value.
    static let hairline = Color(hex: "16232F")

    /// Inset top edge on a raised sheet — the highlight a real surface catches
    /// along its upper lip. Tinted rather than pure white so it belongs to the
    /// same ramp as everything else.
    static let edgeHighlight = Color(hex: "96CDFF").opacity(0.07)

    // Text - carries the same hue bias as the surfaces
    static let textPrimary = Color(hex: "EAF2F8")
    static let textSecondary = Color(hex: "7F93A6")
    static let textTertiary = Color(hex: "5D7083")

    // Progression state - the vocabulary behind StrengthTrend. Deliberately not
    // the semantic set below: a deload is a plan, not an error, and holding a
    // weight to bank reps is not a warning.
    static let stateAdvancing = Color(hex: "2FD48A")
    static let stateHolding = Color(hex: "E0A93B")
    static let stateBacking = Color(hex: "FF5C5C")

    // Semantic - reserved for actual confirmations, alerts and failures
    static let success = Color(hex: "00CC66")
    static let warning = Color(hex: "FF9500")
    static let error = Color(hex: "FF3B30")
    static let info = Color(hex: "5AC8FA")

    // Superset
    static let supersetGold = Color(hex: "FFD700")

    // Training Modes — two tints inside the blue family, so a mode reads as
    // a label rather than competing with the progression-state colours.
    static let hypertrophy = Color(hex: "7FD4FF")
    static let strength = Color(hex: "A9B8FF")

    // Set Types
    static let warmup = Color(hex: "FF9500")
    static let working = Color(hex: "34C759")
    static let cooldown = Color(hex: "5AC8FA")
    static let dropSet = Color(hex: "9B59B6")
    static let failure = Color(hex: "FF3B30")

    // Chart Colors
    static let chartPositive = Color(hex: "00CC66")
    static let chartNegative = Color(hex: "FF3B30")
    static let chartGrid = Color(hex: "161D26")

    // Muscle Group Colors (for balance chart)
    static let muscleGroupColors: [String: Color] = [
        "chest": Color(hex: "FF6B6B"),
        "back": Color(hex: "4ECDC4"),
        "shoulders": Color(hex: "45B7D1"),
        "biceps": Color(hex: "96CEB4"),
        "triceps": Color(hex: "FFEAA7"),
        "quads": Color(hex: "DDA0DD"),
        "hamstrings": Color(hex: "98D8C8"),
        "glutes": Color(hex: "F7DC6F"),
        "calves": Color(hex: "BB8FCE"),
        "abs": Color(hex: "85C1E9"),
        "forearms": Color(hex: "F0B27A"),
    ]
}

enum RQSpacing {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let sm: CGFloat = 6
    static let md: CGFloat = 10
    static let lg: CGFloat = 14
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 28
    static let xxxl: CGFloat = 40

    static let cardPadding: CGFloat = 16
    static let cardCornerRadius: CGFloat = 4
    static let cardSpacing: CGFloat = 10
    static let screenHorizontal: CGFloat = 16
}

enum RQRadius {
    static let small: CGFloat = 2
    static let medium: CGFloat = 4
    static let large: CGFloat = 6
    static let extraLarge: CGFloat = 12

    // MARK: - Sheet geometry (Tide)
    //
    // The rounded surface system the Progress tab is built on. Kept separate
    // from the sharp scale above so screens can migrate one at a time rather
    // than every corner in the app changing at once.
    //
    // `sheetInner` is deliberately `sheet - pad`: a nested element inside a
    // padded card needs a smaller radius or the two curves fight, which is the
    // most common tell of a layout nobody measured.

    static let sheet: CGFloat = 18
    static let sheetInner: CGFloat = 11
    static let control: CGFloat = 9
    /// Any value beyond half the height gives a capsule; this is the intent.
    static let pill: CGFloat = 999
}

// MARK: - Sheet surface

/// The raised plane the Tide layout is built from.
///
/// Two shadows rather than one: a tight contact shadow that anchors the card
/// to the page, and a wide soft one that gives it height. A single blurred
/// shadow reads as a stock component; the pair reads as an object resting on
/// a surface. The inset top edge is the highlight along the card's upper lip.
struct RQSheet: ViewModifier {
    var fill: Color = RQColors.surfacePrimary
    var radius: CGFloat = RQRadius.sheet
    /// Raised sheets sit above the page's own cards and carry a deeper shadow.
    var elevated: Bool = false

    func body(content: Content) -> some View {
        // Glass now, like the rest of the app: the screen gradient shows
        // through. `fill` and `elevated` are kept so call sites don't change;
        // an elevated sheet gets the accent-tinted highlight.
        content.rqGlass(radius: max(radius, 20), highlighted: elevated)
    }
}

extension View {
    /// Applies the Tide sheet surface. Pass `elevated` for a card that sits
    /// above the page's other cards, such as the tab's headline or its
    /// single call to action.
    func rqSheet(
        fill: Color = RQColors.surfacePrimary,
        radius: CGFloat = RQRadius.sheet,
        elevated: Bool = false
    ) -> some View {
        modifier(RQSheet(fill: fill, radius: radius, elevated: elevated))
    }
}
