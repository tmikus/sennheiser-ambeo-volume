import SwiftUI

/// Observable model the HUD view renders. Updated by HUDController.
@MainActor
@Observable
final class HUDModel {
    var volume: Int = 0   // 0...100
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
        model.muted ? 0 : Double(model.volume) / 100.0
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
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .strokeBorder(.white.opacity(0.10), lineWidth: 0.5)
        )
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
