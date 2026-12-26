import AppKit
import SwiftUI

// MARK: - Liquid Glass surfaces (macOS 26+) with an optical-glass fallback for macOS 13–15
//
// Native path: SwiftUI `native glass(_:in:)` (macOS 26.0+), optionally grouped in a
// `GlassEffectContainer`. Fallback: ultra-thin material + a faint top specular hairline
// drawn with a gradient rim (never a heavy opaque white stroke) + soft ambient shadow.
// No SwiftUI macros are used anywhere in this file.

enum LiquidGlass {
    /// Card squircle radius (continuous corners).
    static let cardRadius: CGFloat = 20
    /// Concentric radius for elements inset inside a card: outer radius − inset.
    static func concentricRadius(outer: CGFloat, inset: CGFloat) -> CGFloat {
        max(4, outer - inset)
    }
}

extension View {
    /// Liquid Glass in an arbitrary shape.
    /// - Parameters:
    ///   - interactive: pointer-reactive glass (controls / hover pills).
    ///   - tint: optional subtle tint (used sparingly, e.g. a locked state).
    ///   - fallbackShadow: ambient shadow drawn by the fallback material only
    ///     (native glass draws its own shadow).
    /// IMPORTANT: the glass is ALWAYS a pure background layer (Color.clear.native glass inside
    /// .background { }). Applying .native glass directly to a view that contains content — especially
    /// an NSViewRepresentable such as NativeDragSource — lets AppKit's NSGlassEffectView
    /// composite ABOVE that content and blur it into a blank frosted square. Keeping the glass strictly
    /// behind the foreground guarantees card images / text stay crisp.
    func liquidGlass<S: Shape>(
        in shape: S,
        interactive: Bool = false,
        tint: Color? = nil,
        fallbackShadow: Bool = true
    ) -> some View {
        self.background {
            LiquidGlassBackgroundLayer(
                shape: shape,
                interactive: interactive,
                tint: tint,
                fallbackShadow: fallbackShadow
            )
        }
    }

    /// Liquid Glass squircle card.
    func liquidGlassCard(
        cornerRadius: CGFloat = LiquidGlass.cardRadius,
        tint: Color? = nil
    ) -> some View {
        liquidGlass(
            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
            tint: tint,
            fallbackShadow: false
        )
    }

    /// Liquid Glass capsule (toolbars, pills, toasts).
    func liquidGlassCapsule(interactive: Bool = false, tint: Color? = nil) -> some View {
        liquidGlass(in: Capsule(style: .continuous), interactive: interactive, tint: tint)
    }
}

/// Pure background glass layer: never contains foreground content.
/// Pure background glass layer: uses SwiftUI Material vibrancy + specular refraction rim so
/// foreground content inside transparent borderless NSPanels ALWAYS renders razor-sharp on top
/// (macOS 26/27 `.native glass()` inside transparent NSPanels composites NSGlassEffectView over
/// SwiftUI/NSViewRepresentable content and blurs it out).
struct LiquidGlassBackgroundLayer<S: Shape>: View {
    let shape: S
    var interactive: Bool = false
    var tint: Color? = nil
    var fallbackShadow: Bool = true

    var body: some View {
        LiquidGlassFallbackSurface(shape: shape, tint: tint, shadow: fallbackShadow)
            .allowsHitTesting(false)
    }
}

/// Transparent layout group for neighbouring glass surfaces.
struct LiquidGlassGroup<Content: View>: View {
    var spacing: CGFloat? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
    }
}

/// Optical glass fallback for macOS < 26.
struct LiquidGlassFallbackSurface<S: Shape>: View {
    let shape: S
    var tint: Color? = nil
    var shadow: Bool = true
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        shape
            .fill(.ultraThinMaterial)
            .overlay {
                // Gentle luminosity lift so the glass reads on both light and dark desktops.
                shape.fill(dark ? Color.white.opacity(0.05) : Color.white.opacity(0.22))
            }
            .overlay {
                if let tint {
                    shape.fill(tint.opacity(dark ? 0.20 : 0.14))
                }
            }
            .overlay {
                // Specular hairline: bright at the top edge, fading toward the bottom.
                shape.stroke(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(dark ? 0.34 : 0.70), location: 0.0),
                            .init(color: Color.white.opacity(dark ? 0.10 : 0.22), location: 0.45),
                            .init(color: Color.white.opacity(dark ? 0.04 : 0.08), location: 1.0),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
            }
            .overlay {
                // Hairline definition against very light backgrounds.
                shape.stroke(Color.black.opacity(dark ? 0.0 : 0.06), lineWidth: 0.5)
            }
            .shadow(color: Color.black.opacity(shadow ? (dark ? 0.34 : 0.14) : 0), radius: shadow ? 8 : 0, y: shadow ? 3 : 0)
    }
}

// MARK: - Small controls

private final class HoverFlag: ObservableObject {
    @Published var on = false
}

/// Circular icon button used in the mini toolbar and the empty pill:
/// 26×26 hit target, 12pt medium symbol, soft circular hover fill.
struct GlassToolbarButton: View {
    let icon: String
    let help: String
    var rotated: Bool = false
    var tint: Color = .primary
    let action: () -> Void

    @StateObject private var hover = HoverFlag()

    var body: some View {
        Button(action: action) {
            label
        }
        .buttonStyle(.plain)
        .help(help)
    }

    /// The visual label, reused by drag-source toolbar items (e.g. the drag-all stack).
    var label: some View {
        GlassToolbarIconLabel(icon: icon, rotated: rotated, tint: tint, hovering: hover.on)
            .onHover { inside in
                withAnimation(.easeOut(duration: 0.12)) { hover.on = inside }
            }
    }
}

struct GlassToolbarIconLabel: View {
    let icon: String
    var rotated: Bool = false
    var tint: Color = .primary
    var hovering: Bool = false

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(tint)
            .rotationEffect(.degrees(rotated ? 180 : 0))
            .frame(width: 26, height: 26)
            .background(
                Circle().fill(Color.primary.opacity(hovering ? 0.08 : 0))
            )
            .contentShape(Circle())
    }
}

/// Icon button inside the card hover action capsule, with its own soft hover highlight.
struct GlassPillIconButton: View {
    let icon: String
    let help: String
    var tint: Color = .primary
    let action: () -> Void

    @StateObject private var hover = HoverFlag()

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 22, height: 22)
                .background(
                    Circle().fill(Color.primary.opacity(hover.on ? 0.12 : 0))
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.12)) { hover.on = inside }
        }
    }
}
