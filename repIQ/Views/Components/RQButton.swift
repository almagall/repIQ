import SwiftUI

enum RQButtonStyle {
    case primary
    case secondary
    case destructive
}

struct RQButton: View {
    let title: String
    var style: RQButtonStyle = .primary
    var isLoading: Bool = false
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: RQSpacing.sm) {
                if isLoading {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: textColor))
                        .scaleEffect(0.8)
                }
                Text(title)
                    .font(RQTypography.button)
                    .foregroundColor(textColor)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(Capsule().fill(background))
            .overlay(Capsule().strokeBorder(borderColor, lineWidth: 1))
            .rqGlow(style == .primary ? RQColors.accent : .clear, radius: 12, opacity: isDisabled ? 0 : 0.35)
            // A disabled primary is a quiet glass capsule: half-faded gradient
            // read as a muddy teal rather than "not yet".
            .opacity(isDisabled && style != .primary ? 0.5 : 1.0)
        }
        .disabled(isDisabled || isLoading)
    }

    private var background: AnyShapeStyle {
        switch style {
        case .primary where isDisabled: return AnyShapeStyle(RQColors.glassFill)
        case .primary: return AnyShapeStyle(LinearGradient(colors: [RQColors.accentDeep, RQColors.accentLight], startPoint: .leading, endPoint: .trailing))
        case .secondary, .destructive: return AnyShapeStyle(Color.clear)
        }
    }

    private var textColor: Color {
        switch style {
        case .primary: return isDisabled ? RQColors.textTertiary : RQColors.onAccent
        case .secondary: return RQColors.textPrimary
        case .destructive: return RQColors.stateBacking
        }
    }

    private var borderColor: Color {
        switch style {
        case .primary: return isDisabled ? RQColors.glassStroke : .clear
        case .secondary: return Color.white.opacity(0.1)
        case .destructive: return RQColors.stateBacking.opacity(0.4)
        }
    }
}
