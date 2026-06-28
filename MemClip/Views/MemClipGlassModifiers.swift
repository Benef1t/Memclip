import SwiftUI

extension View {
    func memClipGlassCircle(
        size: CGFloat = 44,
        font: Font = .title2.weight(.semibold),
        tint: Color = Color.white.opacity(0.08)
    ) -> some View {
        self
            .font(font)
            .frame(width: size, height: size)
            .glassEffect(
                .regular.tint(tint).interactive(),
                in: Circle()
            )
            .contentShape(Circle())
    }

    func memClipGlassRounded(
        cornerRadius: CGFloat,
        tint: Color
    ) -> some View {
        self
            .glassEffect(
                .regular.tint(tint).interactive(),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
    }

    func memClipGlassCapsule(
        tint: Color,
        strokeColor: Color? = nil,
        shadowColor: Color = Color.black.opacity(0.28),
        shadowRadius: CGFloat = 16,
        shadowY: CGFloat = 8
    ) -> some View {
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
    }
}
