import SwiftUI

/// Observable model the HUD view renders. Updated by HUDController.
@MainActor
@Observable
final class HUDModel {
    var volume: Int = 0   // 0...cap
    var cap: Int = 100    // user's max-volume cap; the bar fills relative to this
    var muted: Bool = false
    var name: String = "Speaker"
}

/// SwiftUI overlay mimicking the macOS Tahoe volume HUD: a wide glassy card shown
/// top-right near the clock, with the output device name on top and a slider
/// flanked by low/high volume icons.
struct HUDView: View {
    let model: HUDModel

    /// Outer size of the card. The controller sizes the panel to match.
    static let size = CGSize(width: 300, height: 74)
    private static let cornerRadius: CGFloat = 18

    private var fraction: Double {
        guard !model.muted else { return 0 }
        // Fill relative to the cap, since the cap is the most the volume can
        // reach — at the cap the bar reads full.
        let denominator = Double(max(1, model.cap))
        return min(1, max(0, Double(model.volume) / denominator))
    }

    private var lowSymbol: String {
        model.muted ? "speaker.slash.fill" : "speaker.fill"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)

            HStack(spacing: 10) {
                Image(systemName: lowSymbol)
                    .frame(width: 16, alignment: .leading)
                    .contentTransition(.symbolEffect(.replace))
                slider
                Image(systemName: "speaker.wave.3.fill")
                    .frame(width: 18, alignment: .trailing)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .leading)
        .hudBackground(cornerRadius: Self.cornerRadius)
    }

    private var slider: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let knobX = max(0, min(width, width * fraction))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.quaternary)
                    .frame(height: 5)
                Capsule()
                    .fill(.primary)
                    .frame(width: knobX, height: 5)
                Circle()
                    .fill(.white)
                    .frame(width: 15, height: 15)
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
                    .offset(x: knobX - 7.5)
            }
            .frame(maxHeight: .infinity, alignment: .center)
        }
        .frame(height: 16)
    }
}

private extension View {
    /// Liquid Glass background on macOS Tahoe (matching the system volume HUD),
    /// falling back to a translucent material on older systems.
    @ViewBuilder
    func hudBackground(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self
                .background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.10), lineWidth: 0.5))
        }
    }
}
