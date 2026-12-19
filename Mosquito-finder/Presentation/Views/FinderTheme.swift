import SwiftUI

// The accent asset is sampled from the yellow field of the app icon.
extension Color {
    static let scanYellow = Color("AccentColor")
    static let scanInk = Color(red: 0.043, green: 0.043, blue: 0.039)
    static let scanPanel = Color(red: 0.115, green: 0.115, blue: 0.11)
    static let scanRaised = Color(red: 0.165, green: 0.165, blue: 0.155)
    static let scanSecondary = Color(white: 0.73)
    static let scanOverlay = scanInk.opacity(0.89)
}

struct FinderMark: View {
    let side: CGFloat

    var body: some View {
        Image("FinderMark").resizable().scaledToFit()
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: side * 0.235, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Static ornament, used only before the camera opens.
struct FinderEmblem: View {
    var body: some View {
        ZStack {
            Circle().fill(
                RadialGradient(
                    colors: [.scanYellow.opacity(0.14), .clear],
                    center: .center, startRadius: 34, endRadius: 145))
            Circle().stroke(Color.scanYellow.opacity(0.12), lineWidth: 1).padding(12)
            Circle().stroke(
                Color.scanYellow.opacity(0.32),
                style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [1, 7])
            ).padding(30)
            FinderMark(side: 146)
                .shadow(color: .black.opacity(0.25), radius: 12, y: 10)
        }
        .frame(width: 284, height: 284)
        .accessibilityHidden(true)
    }
}

struct FinderShutter: View {
    var compact: Bool
    var action: () -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        let side: CGFloat = compact ? 64 : 82
        Button(action: action) {
            ZStack {
                Circle().fill(Color.scanInk)
                Circle().strokeBorder(Color.scanYellow, lineWidth: 2.5)
                Circle().fill(Color.scanYellow).padding(6)
                FinderMark(side: side * 0.60)
            }
            .frame(width: side, height: side)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(locale.scan("定格位置", "Freeze position"))
        .accessibilityIdentifier("freezePosition")
    }
}

struct ScanTool: View {
    let icon: String
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 19, weight: .semibold))
                    .frame(width: 46, height: 46)
                    .background(Color.scanPanel, in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.17)))
                Text(label).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .foregroundStyle(.white)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
