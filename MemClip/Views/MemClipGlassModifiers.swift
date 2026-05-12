import SwiftUI

extension View {
    @ViewBuilder
    func memClipGlassCircle(
        size: CGFloat = 44,
        font: Font = .title2.weight(.semibold),
        tint: Color = Color.white.opacity(0.08),
        fallbackStyle: AnyShapeStyle = AnyShapeStyle(.ultraThinMaterial)
    ) -> some View {
        if #available(iOS 26.0, *) {
            self
                .font(font)
                .frame(width: size, height: size)
                .glassEffect(
                    .regular.tint(tint).interactive(),
                    in: Circle()
                )
                .contentShape(Circle())
        } else {
            self
                .font(font)
                .frame(width: size, height: size)
                .background(fallbackStyle, in: Circle())
                .contentShape(Circle())
        }
    }

    @ViewBuilder
    func memClipGlassRounded(
        cornerRadius: CGFloat,
        tint: Color,
        fallbackStyle: AnyShapeStyle
    ) -> some View {
        if #available(iOS 26.0, *) {
            self
                .glassEffect(
                    .regular.tint(tint).interactive(),
                    in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                )
        } else {
            self
                .background(
                    fallbackStyle,
                    in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                )
        }
    }

    @ViewBuilder
    func memClipGlassCapsule(
        tint: Color,
        fallbackStyle: AnyShapeStyle,
        strokeColor: Color? = nil,
        shadowColor: Color = Color.black.opacity(0.28),
        shadowRadius: CGFloat = 16,
        shadowY: CGFloat = 8
    ) -> some View {
        if #available(iOS 26.0, *) {
            self
                .glassEffect(
                    .regular.tint(tint).interactive(),
                    in: Capsule(style: .continuous)
                )
                .overlay {
                    if let strokeColor {
                        Capsule(style: .continuous)
                            .stroke(strokeColor, lineWidth: 1)
                    }
                }
                .shadow(color: shadowColor, radius: shadowRadius, x: 0, y: shadowY)
                .contentShape(Capsule(style: .continuous))
        } else {
            self
                .background(
                    Capsule(style: .continuous)
                        .fill(fallbackStyle)
                        .shadow(color: shadowColor, radius: shadowRadius, x: 0, y: shadowY)
                )
                .contentShape(Capsule(style: .continuous))
        }
    }
}
