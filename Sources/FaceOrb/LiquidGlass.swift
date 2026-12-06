import AppKit
import SwiftUI

// Liquid Glass (macOS 26) with a material fallback, and the monospace type FaceOrb's wording is set in.
//
// Everything that names a macOS 26 symbol sits behind `#if compiler(>=6.2)` as well as `#available`:
// CI also builds with Xcode 16 (Swift 6.1), whose SDK doesn't have those symbols at all.

extension View {
    /// A glass surface behind this view: Liquid Glass on macOS 26, a translucent material with a
    /// lit top edge and a soft shadow before that. `interactive` makes the glass react to the pointer;
    /// `tint` colours it.
    func orbGlass<S: Shape>(in shape: S = Capsule(), interactive: Bool = false, tint: Color? = nil) -> some View {
        modifier(OrbGlass(shape: shape, interactive: interactive, tint: tint))
    }

    /// A glass card with continuous rounded corners, for banners, bars and grouped content.
    func orbGlassCard(cornerRadius: CGFloat = 14) -> some View {
        orbGlass(in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    /// A glass button: `.glass` / `.glassProminent` on macOS 26, `.bordered` / `.borderedProminent` before.
    func orbGlassButton(prominent: Bool = false) -> some View {
        modifier(OrbGlassButton(prominent: prominent))
    }

    /// Sets every label, button and caption below this view in the system monospace face.
    func orbMono() -> some View {
        fontDesign(.monospaced)
    }
}

private struct OrbGlass<S: Shape>: ViewModifier {
    var shape: S
    var interactive: Bool
    var tint: Color?

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            content.glassEffect(Glass.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content
            .background {
                shape.fill(.ultraThinMaterial)
                    .shadow(color: .black.opacity(0.16), radius: 6, y: 2)
            }
            .background { if let tint { shape.fill(tint) } }
            // The specular rim: bright along the top edge, fading out, with a faint dark lip underneath.
            .overlay {
                shape.stroke(LinearGradient(stops: [.init(color: .white.opacity(0.55), location: 0),
                                                    .init(color: .white.opacity(0.08), location: 0.45),
                                                    .init(color: .black.opacity(0.1), location: 1)],
                                            startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}

private struct OrbGlassButton: ViewModifier {
    var prominent: Bool

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            if prominent {
                content.buttonStyle(.glassProminent)
            } else {
                content.buttonStyle(.glass)
            }
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    @ViewBuilder private func fallback(_ content: Content) -> some View {
        if prominent {
            content.buttonStyle(.borderedProminent)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}

/// The backing view for the menu bar dropdown: a Liquid Glass pane on macOS 26, the popover
/// material before that. `content` fills it and is clipped to its rounded corners.
@MainActor
enum OrbGlassPanel {
    static func backing(for content: NSView, size: NSSize) -> NSView {
        let frame = NSRect(origin: .zero, size: size)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: frame)
            glass.cornerRadius = 18
            content.frame = glass.bounds
            content.autoresizingMask = [.width, .height]
            glass.contentView = content
            return glass
        }
        #endif
        let effect = NSVisualEffectView(frame: frame)
        effect.material = .popover
        effect.state = .active
        effect.blendingMode = .behindWindow
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        content.frame = effect.bounds
        content.autoresizingMask = [.width, .height]
        effect.addSubview(content)
        return effect
    }
}

/// A row of pills on a glass capsule, one of them selected: the dropdown's tabs and pile switcher.
/// (A segmented `Picker` is drawn by AppKit and ignores the monospace design.)
struct OrbPillBar<Value: Hashable>: View {
    struct Item {
        var value: Value
        var title: String
        var symbol: String?
    }

    var items: [Item]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.value) { item in
                let on = item.value == selection
                Button { selection = item.value } label: {
                    HStack(spacing: 4) {
                        if let symbol = item.symbol { Image(systemName: symbol) }
                        Text(item.title)
                    }
                    .font(.caption.weight(on ? .semibold : .regular))
                    .lineLimit(1)
                    .foregroundStyle(on ? .primary : .secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 4).padding(.vertical, 6)
                    .background(on ? Color.accentColor.opacity(0.28) : Color.clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .orbGlass()
        .animation(.easeOut(duration: 0.15), value: selection)
    }
}
