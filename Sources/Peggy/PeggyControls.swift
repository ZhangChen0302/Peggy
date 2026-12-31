import SwiftUI

/// The same symbol proportions at library, quick bar and board sizes.
struct PegGlyph: View {
    let symbol: String
    let tint: Color
    let side: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.28, style: .continuous)
        Image(systemName: symbol)
            .font(.system(size: side * 0.54, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(tint.gradient, in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.23), lineWidth: 0.7))
            .shadow(color: tint.opacity(0.19), radius: 2, y: 1)
            .accessibilityHidden(true)
    }
}

struct PeggyMark: View {
    var body: some View {
        VStack(spacing: 3) {
            ForEach(0..<2) { row in
                HStack(spacing: 3) {
                    ForEach(0..<3) { col in
                        Circle().fill(row == 0 && col == 2 ? Color.peggyAccent : .peggyInk)
                            .frame(width: 5.5, height: 5.5)
                    }
                }
            }
        }.accessibilityHidden(true)
    }
}

extension View {
    func pegCard(fill: Color = .tile, targeted: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        return background {
            shape.fill(fill.opacity(0.82))
                .overlay(shape.strokeBorder(targeted ? Color.peggyAccent : Color.rim.opacity(0.74),
                                            lineWidth: targeted ? 1.5 : 0.75))
                .shadow(color: .black.opacity(0.075), radius: 1.5, y: 1)
                .allowsHitTesting(false)
        }
    }
}

struct PeggyButtonStyle: ButtonStyle {
    enum Kind { case icon, tile, shortcut, primary }
    var kind: Kind = .icon
    var selected = false
    func makeBody(configuration: Configuration) -> some View {
        Feedback(label: configuration.label, pressed: configuration.isPressed, style: self)
    }

    private struct Feedback: View {
        let label: ButtonStyleConfiguration.Label
        let pressed: Bool
        let style: PeggyButtonStyle
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var inside = false

        var body: some View {
            let hover = inside && enabled
            let tile = style.kind == .tile
            let shape = RoundedRectangle(cornerRadius: tile ? 15 : style.kind == .shortcut ? 12 : 8, style: .continuous)
            let tint = Color.peggyAccent
            label
                .foregroundStyle(style.kind == .primary ? Color.onAccent : style.selected ? tint : .peggyInk)
                .background {
                    if style.kind == .primary { shape.fill(tint.opacity(pressed ? 0.76 : hover ? 0.88 : 1)) }
                    else if style.selected { shape.fill(tint.opacity(hover ? 0.23 : 0.14)) }
                    else if !tile { shape.fill(Color.peggyInk.opacity(pressed ? 0.14 : hover ? 0.085 : 0)) }
                }
                .overlay {
                    if tile && hover {
                        shape.strokeBorder(tint.opacity(0.55), lineWidth: 1).allowsHitTesting(false)
                    }
                }
                .opacity(enabled ? 1 : 0.55)
                .scaleEffect(reduceMotion || !pressed ? 1 : 0.96)
                .offset(y: !reduceMotion && tile && hover && !pressed ? -1 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hover)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.09), value: pressed)
                .contentShape(Rectangle())
                .onHover { inside = $0 }
        }
    }
}

extension View {
    func editorToolbar() -> some View {
        font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 14).frame(height: 46)
            .background(Color.paired(0xFAF9F7, 0x29292C))
    }

    func editorFooter() -> some View {
        font(.caption).foregroundStyle(.secondary).lineLimit(1)
            .padding(.horizontal, 16).frame(maxWidth: .infinity).frame(height: 34)
            .background(Color.paired(0xFAF9F7, 0x29292C))
    }
}

struct EditorAction: View {
    let symbol: String
    let title: String
    var primary = false
    var iconOnly = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                if !iconOnly { Text(title).lineLimit(1) }
            }.padding(.horizontal, primary ? 11 : 7).frame(height: 28)
        }.buttonStyle(PeggyButtonStyle(kind: primary ? .primary : .icon))
            .accessibilityLabel(title).actionHint(title)
    }
}
