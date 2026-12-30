import SwiftUI

extension View {
    /// Liquid Glass where the system has it, frosted material before that.
    @ViewBuilder func glass(_ radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            frosted(shape)
        }
        #else
        frosted(shape)
        #endif
    }

    private func frosted(_ shape: RoundedRectangle) -> some View {
        background(.ultraThinMaterial, in: shape).overlay(shape.strokeBorder(.white.opacity(0.25), lineWidth: 0.8))
    }
}
