import SwiftUI

/// Observable model the HUD view renders. Updated by HUDController.
@MainActor
@Observable
final class HUDModel {
    var volume: Int = 0   // 0...100
    var muted: Bool = false
    var cap: Int = 100
}

/// SwiftUI overlay mimicking the macOS volume HUD: a glassy rounded square with
/// a speaker glyph and a level bar.
struct HUDView: View {
    let model: HUDModel

    private var fraction: Double {
        model.muted ? 0 : Double(model.volume) / 100.0
    }

    private var symbol: String {
        if model.muted || model.volume == 0 { return "speaker.slash.fill" }
        if model.volume < 33 { return "speaker.wave.1.fill" }
        if model.volume < 66 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: symbol)
                .font(.system(size: 56, weight: .regular))
                .frame(height: 64)
                .foregroundStyle(.primary)
                .contentTransition(.symbolEffect(.replace))

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.quaternary)
                    Capsule()
                        .fill(.primary)
                        .frame(width: max(0, geo.size.width * fraction))
                }
            }
            .frame(height: 8)
            .frame(width: 140)
        }
        .padding(28)
        .frame(width: 200, height: 200)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(.white.opacity(0.08), lineWidth: 1)
        )
    }
}
