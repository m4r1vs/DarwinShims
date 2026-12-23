import AppKit
import SwiftUI

/// The `color` of an entry in `launcher.json`.
nonisolated public enum IconColor: String, CaseIterable, Sendable {
    case red, orange, yellow, green, mint, teal, cyan, blue, indigo, purple, pink, brown, gray, graphite

    /// Graphite if the name is missing or unknown.
    public init(name: String?) {
        self = name.flatMap { IconColor(rawValue: $0.lowercased()) } ?? .graphite
    }

    var color: Color {
        switch self {
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .mint: .mint
        case .teal: .teal
        case .cyan: .cyan
        case .blue: .blue
        case .indigo: .indigo
        case .purple: .purple
        case .pink: .pink
        case .brown: .brown
        case .gray: .gray
        case .graphite: Color(white: 0.36)
        }
    }
}

/// Draws a launcher entry's symbol or image like the app icons beside it.
struct IconTile: View {
    let icon: String
    let color: IconColor
    /// The slot an app icon would fill, including its transparent margin
    let size: CGFloat

    /// App icons fill 824 of 1024 points
    private var side: CGFloat { size * 824 / 1024 }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: side * 0.24, style: .continuous) }

    var body: some View {
        artwork
            .frame(width: side, height: side)
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.45), .white.opacity(0.08)],
                        startPoint: .top, endPoint: .bottom
                    ),
                    lineWidth: 0.5
                )
            )
            .shadow(color: .black.opacity(0.2), radius: 0.75, y: 0.5)
            // Dark mode's brighter colors would swallow the white symbol
            .environment(\.colorScheme, .light)
            .frame(width: size, height: size)
    }

    @ViewBuilder
    private var artwork: some View {
        if icon.hasPrefix("/") {
            AsyncThumbnailView(path: icon, targetSize: side, cornerRadius: 0)
        } else {
            ZStack {
                Rectangle().fill(color.color.gradient)
                // Symbols differ in width, so fit them into a box instead of setting a font size
                Image(systemName: symbolName)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .fontWeight(.medium)
                    .foregroundStyle(.white)
                    .frame(width: side * 0.62, height: side * 0.62)
            }
        }
    }

    /// Every entry gets a tile, even if its symbol does not exist on this macOS.
    private var symbolName: String {
        NSImage(systemSymbolName: icon, accessibilityDescription: nil) != nil ? icon : "terminal"
    }
}
