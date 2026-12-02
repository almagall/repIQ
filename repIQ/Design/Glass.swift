import SwiftUI

// MARK: - Screen background

/// Every screen's backdrop: repIQ's blue falling from the top of the screen
/// into near-black. The light is what gives the glass cards above it depth,
/// so screens use this instead of a flat fill.
struct RQScreenBackground: View {
    var body: some View {
        LinearGradient(
            stops: [
                .init(color: RQColors.backgroundTop, location: 0),
                .init(color: RQColors.backgroundMid, location: 0.34),
                .init(color: RQColors.background, location: 0.72),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }
}

extension View {
    /// Puts the screen gradient behind this view, edge to edge.
    func rqScreenBackground() -> some View {
        background(RQScreenBackground())
    }
}

// MARK: - Glass card

/// A translucent card with a hairline edge. Sits on `RQScreenBackground`; the
/// gradient shows through, which is what makes it read as glass rather than a
/// grey box.
struct RQGlass: ViewModifier {
    var radius: CGFloat = 20
    /// An accent-tinted variant for the one card that matters most on a
    /// screen (a PR, the active program).
    var highlighted: Bool = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return content
            .background(shape.fill(highlighted ? RQColors.accent.opacity(0.08) : RQColors.glassFill))
            .overlay(shape.strokeBorder(highlighted ? RQColors.accent.opacity(0.35) : RQColors.glassStroke, lineWidth: 1))
    }
}

extension View {
    func rqGlass(radius: CGFloat = 20, highlighted: Bool = false) -> some View {
        modifier(RQGlass(radius: radius, highlighted: highlighted))
    }

    /// The soft light around accent elements — rings, the primary button, the
    /// chart line. Used sparingly: only things in the accent colour glow.
    func rqGlow(_ color: Color = RQColors.accent, radius: CGFloat = 12, opacity: Double = 0.45) -> some View {
        shadow(color: color.opacity(opacity), radius: radius)
    }
}

// MARK: - Buttons

/// The one primary action on a screen: an accent-gradient capsule that glows.
struct RQPrimaryButtonStyle: ButtonStyle {
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(RQTypography.button)
            .foregroundStyle(RQColors.onAccent)
            .frame(maxWidth: compact ? nil : .infinity)
            .padding(.vertical, compact ? 8 : 15)
            .padding(.horizontal, compact ? 16 : 20)
            .background(
                Capsule().fill(LinearGradient(colors: [RQColors.accentDeep, RQColors.accentLight], startPoint: .leading, endPoint: .trailing))
            )
            .rqGlow(radius: compact ? 8 : 14, opacity: compact ? 0.3 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Secondary actions: an outlined capsule.
struct RQOutlineButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(RQTypography.callout)
            .foregroundStyle(RQColors.textPrimary)
            .padding(.vertical, 10)
            .padding(.horizontal, 16)
            .background(Capsule().strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

extension ButtonStyle where Self == RQPrimaryButtonStyle {
    static var rqPrimary: RQPrimaryButtonStyle { RQPrimaryButtonStyle() }
    static var rqPrimaryCompact: RQPrimaryButtonStyle { RQPrimaryButtonStyle(compact: true) }
}

extension ButtonStyle where Self == RQOutlineButtonStyle {
    static var rqOutline: RQOutlineButtonStyle { RQOutlineButtonStyle() }
}

// MARK: - Small pieces

/// A rounded square holding an SF Symbol, tinted — leads insight and settings
/// rows. The tint is the icon colour; the fill is a faint wash of it.
struct RQIconBadge: View {
    let systemName: String
    var tint: Color = RQColors.accentLight
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.46, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.34, style: .continuous).fill(tint.opacity(0.14)))
    }
}

/// A round icon button on glass — back, close, bell.
struct RQCircleIcon: View {
    let systemName: String
    var size: CGFloat = 34

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.42, weight: .medium))
            .foregroundStyle(RQColors.textPrimary)
            .frame(width: size, height: size)
            .background(Circle().fill(Color.white.opacity(0.06)))
    }
}

/// A small coloured capsule label: "PR", "+ weight", "hold".
struct RQTag: View {
    let text: String
    var tint: Color = RQColors.accentLight

    var body: some View {
        Text(text)
            .font(RQTypography.tag)
            .foregroundStyle(tint == RQColors.accentLight ? RQColors.accentInk : tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(tint.opacity(0.14)))
    }
}

/// A thin progress bar on the track colour.
struct RQBar: View {
    let fraction: Double
    var tint: AnyShapeStyle = AnyShapeStyle(LinearGradient(colors: [RQColors.accentDeep, RQColors.accentLight], startPoint: .leading, endPoint: .trailing))
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(RQColors.track)
                Capsule().fill(tint).frame(width: geo.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: height)
    }
}

/// Columns of label-over-value split by hairlines, inside a glass card.
struct RQStatStrip: View {
    struct Item: Identifiable {
        let id = UUID()
        let label: String
        let value: String
        var tint: Color = RQColors.textPrimary
    }
    let items: [Item]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Rectangle().fill(RQColors.glassDivider).frame(width: 1, height: 30)
                }
                VStack(spacing: 2) {
                    Text(item.label)
                        .font(RQTypography.caption)
                        .foregroundStyle(RQColors.textSecondary)
                    Text(item.value)
                        .font(RQTypography.statValue)
                        .foregroundStyle(item.tint)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 10)
        .rqGlass(radius: 18)
    }
}

/// A glass segmented control: a track with the selected option on an accent
/// tint. Replaces the old solid-colour toggles (purple/orange per mode), which
/// coloured the container rather than the data.
struct RQSegmented<Option: Hashable>: View {
    let options: [Option]
    let selection: Option
    let title: (Option) -> String
    let onSelect: (Option) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let isOn = option == selection
                Button { if !isOn { onSelect(option) } } label: {
                    Text(title(option))
                        .font(RQTypography.caption)
                        .foregroundColor(isOn ? RQColors.accentInk : RQColors.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(
                            Capsule().fill(isOn ? RQColors.accent.opacity(0.16) : .clear)
                        )
                        .overlay(
                            Capsule().strokeBorder(isOn ? RQColors.accent.opacity(0.45) : .clear, lineWidth: 1)
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(RQColors.glassFill))
        .overlay(Capsule().strokeBorder(RQColors.glassStroke, lineWidth: 1))
    }
}
