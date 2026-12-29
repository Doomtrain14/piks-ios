import SwiftUI
import UIKit
import PiksCore

// MARK: - Unified Haptics Helper

public enum PiksHaptics {
    @MainActor
    public static func tap() {
        let gen = UIImpactFeedbackGenerator(style: .light)
        gen.impactOccurred()
    }

    @MainActor
    public static func medium() {
        let gen = UIImpactFeedbackGenerator(style: .medium)
        gen.impactOccurred()
    }

    @MainActor
    public static func tick() {
        let gen = UISelectionFeedbackGenerator()
        gen.selectionChanged()
    }

    @MainActor
    public static func success() {
        let gen = UINotificationFeedbackGenerator()
        gen.notificationOccurred(.success)
    }

    @MainActor
    public static func error() {
        let gen = UINotificationFeedbackGenerator()
        gen.notificationOccurred(.error)
    }
}

// MARK: - 4-Blade Geometric Piks Shutter Logo (Static, Animated Activity & Android 3-Stage Splash Morph)

public struct PiksShutterLogo: View {
    public var size: CGFloat = 28
    public var animating: Bool = false

    public init(size: CGFloat = 28, animating: Bool = false) {
        self.size = size
        self.animating = animating
    }

    public var body: some View {
        if animating {
            UploadingPiksLogo(size: size)
        } else {
            StaticPiksLogo(size: size)
        }
    }
}

private struct StaticPiksLogo: View {
    let size: CGFloat

    var body: some View {
        Canvas { ctx, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 512.0
            let ox = (canvasSize.width - 512.0 * s) / 2.0
            let oy = (canvasSize.height - 512.0 * s) / 2.0

            func rect(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> CGRect {
                CGRect(x: ox + x0 * s, y: oy + y0 * s, width: (x1 - x0) * s, height: (y1 - y0) * s)
            }

            let r = 24.0 * s
            ctx.fill(Path(roundedRect: rect(40, 40, 316, 176), cornerRadius: r), with: .color(Color(hex: 0xEA4335)))
            ctx.fill(Path(roundedRect: rect(336, 40, 472, 316), cornerRadius: r), with: .color(Color(hex: 0xFBBC04)))
            ctx.fill(Path(roundedRect: rect(196, 336, 472, 472), cornerRadius: r), with: .color(Color(hex: 0x34A853)))
            ctx.fill(Path(roundedRect: rect(40, 196, 176, 472), cornerRadius: r), with: .color(Color(hex: 0x448AFF)))
        }
        .frame(width: size, height: size)
    }
}

/// Looping splash-inspired Piks mark shown beside the search bar while background tasks run (matches Android UploadingPiksLogo 1:1).
public struct UploadingPiksLogo: View {
    public var size: CGFloat = 28

    public init(size: CGFloat = 28) {
        self.size = size
    }

    public var body: some View {
        TimelineView(.animation) { timeline in
            let secs = timeline.date.timeIntervalSinceReferenceDate
            let phase = (secs.truncatingRemainder(dividingBy: 2.2)) / 2.2
            let morphT = min(1.0, max(0.0, (1.0 - cos(phase * 2.0 * .pi)) * 0.5))
            let spinDeg = phase * 360.0

            Canvas { ctx, canvasSize in
                let s = min(canvasSize.width, canvasSize.height) / 512.0
                let ox = (canvasSize.width - 512.0 * s) / 2.0
                let oy = (canvasSize.height - 512.0 * s) / 2.0

                func lerp(_ a: CGFloat, _ b: CGFloat, _ f: CGFloat) -> CGFloat { a + (b - a) * f }
                let t = CGFloat(morphT)
                let corner = lerp(24, 44, t) * s
                let contractedLong: CGFloat = 216

                func drawLoopBlade(
                    _ color: Color,
                    x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat,
                    nudgeX: CGFloat, nudgeY: CGFloat
                ) {
                    let isHorizontal = w > h
                    let bladeCx = x + w * 0.5
                    let bladeCy = y + h * 0.5
                    let cx = bladeCx + nudgeX * t
                    let cy = bladeCy + nudgeY * t
                    let cw = isHorizontal ? lerp(w, contractedLong, t) : w
                    let ch = isHorizontal ? h : lerp(h, contractedLong, t)
                    let r = CGRect(x: ox + (cx - cw * 0.5) * s, y: oy + (cy - ch * 0.5) * s, width: cw * s, height: ch * s)
                    ctx.fill(Path(roundedRect: r, cornerRadius: corner), with: .color(color))
                }

                drawLoopBlade(Color(hex: 0xEA4335), x: 40, y: 40, w: 276, h: 136, nudgeX: 16, nudgeY: 14)
                drawLoopBlade(Color(hex: 0xFBBC04), x: 336, y: 40, w: 136, h: 276, nudgeX: -14, nudgeY: 16)
                drawLoopBlade(Color(hex: 0x34A853), x: 196, y: 336, w: 276, h: 136, nudgeX: -16, nudgeY: -14)
                drawLoopBlade(Color(hex: 0x448AFF), x: 40, y: 196, w: 136, h: 276, nudgeX: 14, nudgeY: -16)
            }
            .frame(width: size, height: size)
            .rotationEffect(.degrees(spinDeg))
        }
    }
}

/// Outro counterpart to AnimatedPiksLogo used on App Lock unlock (matches Android PiksLogoTransformOut 1:1).
/// At rest renders the crisp 4-blade mark; when `transformingOut` becomes true, pulses briefly,
/// then morphs the 4 blades back into 4 circular color dots orbiting (+120°) and expanding outward as they dissolve.
public struct PiksLogoTransformOut: View {
    public let transformingOut: Bool
    public var size: CGFloat = 64

    @State private var triggerDate: Date? = nil

    public init(transformingOut: Bool, size: CGFloat = 64) {
        self.transformingOut = transformingOut
        self.size = size
    }

    public var body: some View {
        Group {
            if transformingOut, let start = triggerDate {
                TimelineView(.animation) { timeline in
                    let elapsed = max(0, timeline.date.timeIntervalSince(start))

                    // Brief anticipation pulse (0 -> 95ms: 1.0 -> 1.12), then expand (95ms -> 535ms: 1.12 -> 1.32)
                    let scale: Double = {
                        if elapsed < 0.095 {
                            return 1.0 + 0.12 * fastOutSlowIn(elapsed / 0.095)
                        } else {
                            let p = fastOutSlowIn(min(1, (elapsed - 0.095) / 0.44))
                            return 1.12 + 0.20 * p
                        }
                    }()

                    let morphT = elapsed < 0.095 ? 0.0 : fastOutSlowIn(min(1, (elapsed - 0.095) / 0.39))
                    let spinDeg = elapsed < 0.095 ? 0.0 : 120.0 * fastOutSlowIn(min(1, (elapsed - 0.095) / 0.46))
                    let spread = elapsed < 0.095 ? 0.0 : 155.0 * fastOutSlowIn(min(1, (elapsed - 0.095) / 0.45))
                    let logoAlpha = elapsed < 0.295 ? 1.0 : (1.0 - fastOutSlowIn(min(1, (elapsed - 0.295) / 0.26)))

                    Canvas { ctx, canvasSize in
                        let s = min(canvasSize.width, canvasSize.height) / 512.0
                        let ox = (canvasSize.width - 512.0 * s) / 2.0
                        let oy = (canvasSize.height - 512.0 * s) / 2.0
                        let t = CGFloat(morphT)
                        let outOffset = CGFloat(spread)

                        func lerp(_ a: CGFloat, _ b: CGFloat, _ f: CGFloat) -> CGFloat { a + (b - a) * f }
                        let corner = lerp(24, 56, t) * s
                        let dotShrink = min(1, max(0, (t - 0.35) / 0.65))
                        let dotSize = lerp(112, 76, dotShrink)

                        func drawUnmorphBlade(
                            _ color: Color,
                            startX: CGFloat, startY: CGFloat, startW: CGFloat, startH: CGFloat,
                            dotCx: CGFloat, dotCy: CGFloat,
                            dirX: CGFloat, dirY: CGFloat
                        ) {
                            let startCx = startX + startW * 0.5
                            let startCy = startY + startH * 0.5
                            let cx = lerp(startCx, dotCx, t) + dirX * outOffset
                            let cy = lerp(startCy, dotCy, t) + dirY * outOffset
                            let w = lerp(startW, dotSize, t)
                            let h = lerp(startH, dotSize, t)
                            let r = CGRect(
                                x: ox + (cx - w * 0.5) * s,
                                y: oy + (cy - h * 0.5) * s,
                                width: w * s,
                                height: h * s
                            )
                            ctx.fill(Path(roundedRect: r, cornerRadius: corner), with: .color(color))
                        }

                        drawUnmorphBlade(Color(hex: 0xEA4335), startX: 40, startY: 40, startW: 276, startH: 136, dotCx: 210, dotCy: 166, dirX: -0.45, dirY: -0.89)
                        drawUnmorphBlade(Color(hex: 0xFBBC04), startX: 336, startY: 40, startW: 136, startH: 276, dotCx: 346, dotCy: 210, dirX: 0.89, dirY: -0.45)
                        drawUnmorphBlade(Color(hex: 0x34A853), startX: 196, startY: 336, startW: 276, startH: 136, dotCx: 302, dotCy: 346, dirX: 0.45, dirY: 0.89)
                        drawUnmorphBlade(Color(hex: 0x448AFF), startX: 40, startY: 196, startW: 136, startH: 276, dotCx: 166, dotCy: 302, dirX: -0.89, dirY: 0.45)
                    }
                    .frame(width: size, height: size)
                    .opacity(logoAlpha)
                    .scaleEffect(scale)
                    .rotationEffect(.degrees(spinDeg))
                }
            } else {
                StaticPiksLogo(size: size)
            }
        }
        .onChange(of: transformingOut) { _, active in
            triggerDate = active ? Date() : nil
        }
        .onAppear {
            if transformingOut && triggerDate == nil {
                triggerDate = Date()
            }
        }
    }

    private func fastOutSlowIn(_ x: Double) -> Double {
        let clamped = min(1, max(0, x))
        return clamped < 0.5
            ? 4.0 * clamped * clamped * clamped
            : 1.0 - pow(-2.0 * clamped + 2.0, 3.0) / 2.0
    }
}

/// Exact 1:1 port of Android's 3-stage AnimatedPiksLogo (~1.35s geometric transformation):
/// Stage 1 (0–300ms): Four circular viewfinder dots appear around the center.
/// Stage 2 (240–1120ms): Dots orbit (-110° -> 0°) while morphing width, height, and corner radius into the 4 interlocking shutter blades.
/// Stage 3 (1120–1360ms): Crisp spring settle lock-in + optional gentle continuous breathing pulse.
public struct AnimatedPiksLogo: View {
    public var size: CGFloat = 84
    public var continuousPulse: Bool = true

    @State private var startDate: Date = Date()

    public init(size: CGFloat = 84, continuousPulse: Bool = true) {
        self.size = size
        self.continuousPulse = continuousPulse
    }

    public var body: some View {
        TimelineView(.animation) { timeline in
            let elapsed = max(0, timeline.date.timeIntervalSince(startDate))

            // Stage 1: Appear (0 -> 0.30s)
            let appearT = fastOutSlowIn(min(1, elapsed / 0.30))

            // Stage 2: Orbit & Dots-to-Blades Morph (0.24s -> 1.12s)
            let spinT = fastOutSlowIn(min(1, max(0, (elapsed - 0.24) / 0.86)))
            let morphT = fastOutSlowIn(min(1, max(0, (elapsed - 0.24) / 0.88)))
            let spinDeg = -110.0 * (1.0 - spinT)

            // Scale: 0.84 -> 1.04 (0 -> 0.42s), then crisp settle 1.04 -> 1.00 (1.12s -> 1.36s)
            let baseScale: Double = {
                if elapsed < 0.42 {
                    let t = fastOutSlowIn(elapsed / 0.42)
                    return 0.84 + 0.20 * t
                } else if elapsed < 1.12 {
                    return 1.04
                } else if elapsed < 1.42 {
                    let t = min(1, (elapsed - 1.12) / 0.30)
                    // Slight spring overshoot settle matching Spring.DampingRatioMediumBouncy
                    let settle = 1.0 - exp(-6.5 * t) * cos(9.0 * t)
                    return 1.04 - 0.04 * settle
                } else {
                    return 1.0
                }
            }()

            // Continuous gentle breathe (0.985 <-> 1.025, period 2.1s) after settle
            let breatheScale: Double = {
                guard continuousPulse && elapsed >= 1.36 else { return 1.0 }
                let bPhase = (elapsed - 1.36) / 1.05
                return 1.005 + 0.02 * sin(bPhase * .pi - .pi / 2.0)
            }()

            let finalScale = baseScale * breatheScale

            Canvas { ctx, canvasSize in
                let s = min(canvasSize.width, canvasSize.height) / 512.0
                let ox = (canvasSize.width - 512.0 * s) / 2.0
                let oy = (canvasSize.height - 512.0 * s) / 2.0
                let t = CGFloat(morphT)

                func lerp(_ a: CGFloat, _ b: CGFloat, _ f: CGFloat) -> CGFloat { a + (b - a) * f }
                let corner = lerp(56, 24, t) * s
                let dotSize: CGFloat = 112

                func drawMorphBlade(
                    _ color: Color,
                    startCx: CGFloat, startCy: CGFloat,
                    endX: CGFloat, endY: CGFloat, endW: CGFloat, endH: CGFloat
                ) {
                    let endCx = endX + endW * 0.5
                    let endCy = endY + endH * 0.5
                    let cx = lerp(startCx, endCx, t)
                    let cy = lerp(startCy, endCy, t)
                    let w = lerp(dotSize, endW, t)
                    let h = lerp(dotSize, endH, t)
                    let r = CGRect(
                        x: ox + (cx - w * 0.5) * s,
                        y: oy + (cy - h * 0.5) * s,
                        width: w * s,
                        height: h * s
                    )
                    ctx.fill(Path(roundedRect: r, cornerRadius: corner), with: .color(color))
                }

                drawMorphBlade(Color(hex: 0xEA4335), startCx: 210, startCy: 166, endX: 40, endY: 40, endW: 276, endH: 136)
                drawMorphBlade(Color(hex: 0xFBBC04), startCx: 346, startCy: 210, endX: 336, endY: 40, endW: 136, endH: 276)
                drawMorphBlade(Color(hex: 0x34A853), startCx: 302, startCy: 346, endX: 196, endY: 336, endW: 276, endH: 136)
                drawMorphBlade(Color(hex: 0x448AFF), startCx: 166, startCy: 302, endX: 40, endY: 196, endW: 136, endH: 276)
            }
            .frame(width: size, height: size)
            .opacity(appearT)
            .scaleEffect(finalScale)
            .rotationEffect(.degrees(spinDeg))
        }
        .onAppear {
            startDate = Date()
        }
    }

    private func fastOutSlowIn(_ x: Double) -> Double {
        let clamped = min(1, max(0, x))
        // Smooth cubic approximation of Material FastOutSlowInEasing
        return clamped < 0.5
            ? 4.0 * clamped * clamped * clamped
            : 1.0 - pow(-2.0 * clamped + 2.0, 3.0) / 2.0
    }
}

// MARK: - Uniform Compact 42pt Inputs & Big-Dot Password Field

public struct PiksTextField: View {
    @Environment(\.piksColors) private var c
    let placeholder: String
    @Binding var text: String
    var keyboard: UIKeyboardType = .default
    var autocapitalization: TextInputAutocapitalization = .never
    var leadingIcon: String? = nil

    public init(
        _ placeholder: String,
        text: Binding<String>,
        keyboard: UIKeyboardType = .default,
        autocapitalization: TextInputAutocapitalization = .never,
        leadingIcon: String? = nil
    ) {
        self.placeholder = placeholder
        self._text = text
        self.keyboard = keyboard
        self.autocapitalization = autocapitalization
        self.leadingIcon = leadingIcon
    }

    public var body: some View {
        HStack(spacing: 8) {
            if let icon = leadingIcon {
                Image(systemName: icon)
                    .font(.piks(14, weight: .medium))
                    .foregroundStyle(c.muted)
            }
            TextField(placeholder, text: $text)
                .font(.piks(14))
                .foregroundStyle(c.ink)
                .keyboardType(keyboard)
                .textInputAutocapitalization(autocapitalization)
                .autocorrectionDisabled()
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background(c.surfaceSubtle)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(c.borderStrong, lineWidth: 1)
        )
    }
}

public struct PiksPasswordField: View {
    @Environment(\.piksColors) private var c
    let placeholder: String
    @Binding var text: String
    var onSubmitAction: (() -> Void)? = nil
    @State private var revealed = false

    public init(_ placeholder: String, text: Binding<String>, onSubmit: (() -> Void)? = nil) {
        self.placeholder = placeholder
        self._text = text
        self.onSubmitAction = onSubmit
    }

    public var body: some View {
        HStack(spacing: 8) {
            if revealed {
                TextField(placeholder, text: $text)
                    .font(.piks(14))
                    .foregroundStyle(c.ink)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { onSubmitAction?() }
            } else {
                SecureField(placeholder, text: $text)
                    .font(.piks(16, weight: .semibold))
                    .foregroundStyle(c.ink)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { onSubmitAction?() }
            }
            Button {
                revealed.toggle()
            } label: {
                Image(systemName: revealed ? "eye.slash" : "eye")
                    .font(.piks(14))
                    .foregroundStyle(c.muted)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background(c.surfaceSubtle)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(c.borderStrong, lineWidth: 1)
        )
    }
}

/// Masked numeric PIN field (4–6 ASCII digits only) for App Lock setup, change, and verification.
public struct PiksPinField: View {
    @Environment(\.piksColors) private var c
    let placeholder: String
    @Binding var text: String
    var leadingIcon: String? = "lock"
    var onSubmitAction: (() -> Void)? = nil
    @State private var revealed = false

    public init(
        _ placeholder: String,
        text: Binding<String>,
        leadingIcon: String? = "lock",
        onSubmit: (() -> Void)? = nil
    ) {
        self.placeholder = placeholder
        self._text = text
        self.leadingIcon = leadingIcon
        self.onSubmitAction = onSubmit
    }

    public var body: some View {
        HStack(spacing: 8) {
            if let icon = leadingIcon {
                Image(systemName: icon)
                    .font(.piks(14, weight: .medium))
                    .foregroundStyle(c.muted)
            }
            if revealed {
                TextField(placeholder, text: $text)
                    .font(.piks(15, weight: .semibold))
                    .foregroundStyle(c.ink)
                    .keyboardType(.numberPad)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { onSubmitAction?() }
            } else {
                SecureField(placeholder, text: $text)
                    .font(.piks(16, weight: .semibold))
                    .foregroundStyle(c.ink)
                    .keyboardType(.numberPad)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { onSubmitAction?() }
            }
            Button {
                revealed.toggle()
            } label: {
                Image(systemName: revealed ? "eye.slash" : "eye")
                    .font(.piks(14))
                    .foregroundStyle(c.muted)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background(c.surfaceSubtle)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(c.borderStrong, lineWidth: 1)
        )
        .onChange(of: text) { _, updated in
            let sanitized = PinHasher.sanitizePinInput(updated)
            if sanitized != updated {
                text = sanitized
            }
        }
    }
}

// MARK: - Adaptive Grid Columns (iPad & landscape)

/// Grid column count that keeps tiles about phone-sized: the configured count on phone-width
/// containers, proportionally more on iPad and in landscape.
public enum PiksAdaptiveGrid {
    /// Widest iPhone in portrait.
    private static let phoneReferenceWidth: CGFloat = 440
    private static let maxColumns = 16

    public static func columns(base: Int, width: CGFloat) -> Int {
        guard width > 0 else { return base }
        let scaled = Int((width * CGFloat(base) / phoneReferenceWidth).rounded(.down))
        return min(max(base, scaled), max(base, maxColumns))
    }
}

// MARK: - Crisp Spring Bubble-Grow Grid Reveal

public struct PiksBubbleRevealModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let itemKey: String
    let revealKey: String
    let staggerIndex: Int
    let isFastScrolling: () -> Bool
    let isDeleting: Bool

    @State private var revealed = false
    @State private var fastReveal = false

    public func body(content: Content) -> some View {
        let initialScale: CGFloat = fastReveal ? 0.86 : 0.62
        let initialOpacity: Double = fastReveal ? 0.25 : 0.0
        let targetScale: CGFloat = {
            if reduceMotion { return isDeleting ? 0.85 : 1.0 }
            if isDeleting { return 0.42 }
            return revealed ? 1.0 : initialScale
        }()
        let targetOpacity: Double = {
            if isDeleting { return 0.0 }
            if reduceMotion { return 1.0 }
            return revealed ? 1.0 : initialOpacity
        }()
        content
            .scaleEffect(targetScale)
            .opacity(targetOpacity)
            .animation(.easeIn(duration: 0.21), value: isDeleting)
            .task(id: "\(itemKey)_\(revealKey)") {
                if reduceMotion {
                    revealed = true
                    return
                }
                let fast = isFastScrolling()
                fastReveal = fast
                revealed = false
                if !fast && staggerIndex > 0 && staggerIndex <= 14 {
                    try? await Task.sleep(nanoseconds: UInt64(staggerIndex) * 24_000_000)
                }
                guard !Task.isCancelled else { return }
                let anim: Animation = fast
                    ? .spring(response: 0.22, dampingFraction: 0.85)
                    : .spring(response: 0.38, dampingFraction: 0.64)
                withAnimation(anim) {
                    revealed = true
                }
            }
    }
}

public extension View {
    func piksBubbleReveal(
        itemKey: String,
        revealKey: String,
        staggerIndex: Int = 0,
        isFastScrolling: @escaping () -> Bool = { false },
        isDeleting: Bool = false
    ) -> some View {
        modifier(PiksBubbleRevealModifier(
            itemKey: itemKey,
            revealKey: revealKey,
            staggerIndex: staggerIndex,
            isFastScrolling: isFastScrolling,
            isDeleting: isDeleting
        ))
    }
}

// MARK: - Buttons & Cards

public struct PiksPrimaryButton: View {
    @Environment(\.piksColors) private var c
    let title: String
    var icon: String? = nil
    var loading: Bool = false
    var danger: Bool = false
    var disabled: Bool = false
    let action: () -> Void

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if loading {
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(0.8)
                } else if let icon {
                    Image(systemName: icon)
                        .font(.piks(14, weight: .semibold))
                }
                Text(title)
                    .font(.piks(14, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .background((danger ? c.danger : c.accent).opacity(disabled || loading ? 0.5 : 1.0))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .disabled(disabled || loading)
        .buttonStyle(.plain)
    }
}

public struct PiksSecondaryButton: View {
    @Environment(\.piksColors) private var c
    let title: String
    var icon: String? = nil
    var danger: Bool = false
    let action: () -> Void

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.piks(13, weight: .semibold))
                }
                Text(title)
                    .font(.piks(13.5, weight: .semibold))
            }
            .foregroundStyle(danger ? c.danger : c.ink)
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .background(danger ? c.dangerSoft : c.surfaceSubtle)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(danger ? c.danger.opacity(0.35) : c.borderStrong, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }
}

public struct PiksSegmentedBar<Value: Hashable>: View {
    public let options: [(Value, String)]
    public let selected: Value
    public let onSelect: (Value) -> Void

    public init(options: [(Value, String)], selected: Value, onSelect: @escaping (Value) -> Void) {
        self.options = options
        self.selected = selected
        self.onSelect = onSelect
    }

    public var body: some View {
        Picker("", selection: Binding(
            get: { selected },
            set: { next in
                if next != selected { PiksHaptics.tick() }
                onSelect(next)
            }
        )) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, pair in
                Text(pair.1).tag(pair.0)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }
}

public struct PiksCard<Content: View>: View {
    @Environment(\.piksColors) private var c
    let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(c.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(c.border, lineWidth: 1)
        )
    }
}

// MARK: - Media Thumbnail & Avatar Views

public struct PiksAvatarView: View {
    @Environment(\.piksColors) private var c
    let userId: String
    let displayName: String
    let hasAvatar: Bool
    let avatarVersion: String?
    let prefetcher: MediaPrefetcher
    var size: CGFloat = 36

    @State private var image: UIImage?

    public var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    c.accentSoft
                    Text(FormatUtils.initials(displayName))
                        .font(.piks(size * 0.38, weight: .bold))
                        .foregroundStyle(c.accentInk)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(c.borderStrong, lineWidth: 1))
        .task(id: "\(userId)_\(avatarVersion ?? "")_\(hasAvatar)") {
            guard hasAvatar else { image = nil; return }
            image = await prefetcher.loadAvatar(userId: userId, version: avatarVersion)
        }
    }
}

public struct PiksMediaThumbView: View {
    @Environment(\.piksColors) private var c
    let item: MediaItem
    let prefetcher: MediaPrefetcher
    let vaultUnlocked: Bool
    var shareKeyVersion: Int64 = 0
    var maxPixelSize: Int = 360

    @State private var uiImage: UIImage?
    @State private var loaded = false

    public var body: some View {
        let isLocked = item.isEncrypted && !vaultUnlocked
        let resolvedImage: UIImage? = isLocked
            ? nil
            : (uiImage ?? prefetcher.cachedThumbnail(mediaId: item.id, isEncrypted: item.isEncrypted))

        Color.clear
            .background(isLocked ? c.surfaceRaised : c.surfaceSubtle)
            .overlay {
                if isLocked {
                    Image(systemName: "lock")
                        .font(.piks(22, weight: .medium))
                        .foregroundStyle(c.warning)
                        .accessibilityLabel("Locked encrypted item")
                } else if let resolvedImage {
                    Image(uiImage: resolvedImage)
                        .resizable()
                        .scaledToFill()
                } else if loaded {
                    Image(systemName: item.isVideo ? "video.fill" : "photo")
                        .font(.piks(20))
                        .foregroundStyle(c.subtle)
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .task(id: "\(item.id)_\(vaultUnlocked)_\(shareKeyVersion)") {
                if item.isEncrypted && !vaultUnlocked {
                    uiImage = nil
                    loaded = true
                    return
                }
                if let cached = prefetcher.cachedThumbnail(mediaId: item.id, isEncrypted: item.isEncrypted) {
                    if uiImage !== cached { uiImage = cached }
                    loaded = true
                    return
                }
                loaded = false
                let fetched = await prefetcher.loadThumbnail(for: item, maxPixelSize: maxPixelSize)
                guard !Task.isCancelled else { return }
                uiImage = fetched
                loaded = true
            }
    }
}

public struct PiksAlbumCoverView: View {
    @Environment(\.piksColors) private var c
    let coverMediaId: String
    let isEncrypted: Bool
    let prefetcher: MediaPrefetcher
    let vaultUnlocked: Bool
    var shareKeyVersion: Int64 = 0
    var maxPixelSize: Int = 420

    @State private var uiImage: UIImage?
    @State private var loaded = false

    public var body: some View {
        let isLocked = isEncrypted && !vaultUnlocked
        let resolvedImage: UIImage? = isLocked
            ? nil
            : (uiImage ?? prefetcher.cachedThumbnail(mediaId: coverMediaId, isEncrypted: isEncrypted))

        Color.clear
            .background(isLocked ? c.surfaceRaised : c.surfaceSubtle)
            .overlay {
                if isLocked {
                    Image(systemName: "lock")
                        .font(.piks(24, weight: .medium))
                        .foregroundStyle(c.warning)
                        .accessibilityLabel("Locked encrypted album cover")
                } else if let resolvedImage {
                    Image(uiImage: resolvedImage)
                        .resizable()
                        .scaledToFill()
                } else if loaded {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.piks(24))
                        .foregroundStyle(c.subtle)
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .task(id: "\(coverMediaId)_\(vaultUnlocked)_\(shareKeyVersion)") {
                if isEncrypted && !vaultUnlocked {
                    uiImage = nil
                    loaded = true
                    return
                }
                if let cached = prefetcher.cachedThumbnail(mediaId: coverMediaId, isEncrypted: isEncrypted) {
                    if uiImage !== cached { uiImage = cached }
                    loaded = true
                    return
                }
                loaded = false
                let fetched = await prefetcher.loadAlbumCover(
                    coverMediaId: coverMediaId,
                    isEncrypted: isEncrypted,
                    maxPixelSize: maxPixelSize
                )
                guard !Task.isCancelled else { return }
                uiImage = fetched
                loaded = true
            }
    }
}

public struct ShimmerBlock: View {
    @Environment(\.piksColors) private var c
    @State private var phase: CGFloat = -1

    public var body: some View {
        Rectangle()
            .fill(
                LinearGradient(
                    colors: [c.surfaceSubtle, c.surfaceRaised.opacity(0.9), c.surfaceSubtle],
                    startPoint: UnitPoint(x: phase, y: 0),
                    endPoint: UnitPoint(x: phase + 1, y: 1)
                )
            )
            .onAppear {
                withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) {
                    phase = 1.5
                }
            }
    }
}

// MARK: - Global 5-Second Undo Countdown Toast Banner

public struct ToastBannerState: Equatable, Identifiable {
    public let id: Int64
    public let message: String
    public let undoLabel: String?
    public let durationMs: Int64
    public let expiresAtMs: Int64
    public let onUndo: (() -> Void)?

    public static func == (lhs: ToastBannerState, rhs: ToastBannerState) -> Bool {
        lhs.id == rhs.id && lhs.message == rhs.message && lhs.expiresAtMs == rhs.expiresAtMs
    }
}

public struct PiksToastBanner: View {
    @Environment(\.piksColors) private var c
    let toast: ToastBannerState
    let onDismiss: () -> Void

    @State private var remainingSec: Int = 5

    private var hasUndo: Bool {
        toast.undoLabel != nil && toast.onUndo != nil
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(toast.message)
                    .font(.piks(13.5, weight: .medium))
                    .foregroundStyle(c.ink)
                    .lineLimit(2)
                Spacer(minLength: 4)
                if let undoLabel = toast.undoLabel, let onUndo = toast.onUndo {
                    Button {
                        PiksHaptics.tap()
                        onDismiss()
                        onUndo()
                    } label: {
                        Text("\(undoLabel) (\(max(1, remainingSec))s)")
                            .font(.piks(12.5, weight: .bold))
                            .foregroundStyle(c.accentInk)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(c.accentSoft)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(c.accent.opacity(0.35), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    PiksHaptics.tap()
                    onDismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.piks(13, weight: .semibold))
                        .foregroundStyle(c.subtle)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
            }
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .padding(.vertical, 10)

            // Smooth 60-120fps GPU-driven linear countdown bar
            if hasUndo {
                TimelineView(.animation) { timeline in
                    let nowMs = timeline.date.timeIntervalSince1970 * 1000.0
                    let remMs = max(0.0, Double(toast.expiresAtMs) - nowMs)
                    let frac = min(1.0, max(0.0, remMs / Double(max(1, toast.durationMs))))
                    ZStack(alignment: .leading) {
                        Rectangle().fill(c.surfaceSubtle)
                        Rectangle()
                            .fill(c.accent)
                            .scaleEffect(x: CGFloat(frac), y: 1.0, anchor: .leading)
                    }
                    .frame(height: 3)
                }
            }
        }
        .background(c.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(c.borderStrong, lineWidth: 1))
        .shadow(color: .black.opacity(0.24), radius: 10, y: 4)
        .padding(.horizontal, 14)
        .task(id: toast.id) {
            while !Task.isCancelled {
                let now = Int64(Date().timeIntervalSince1970 * 1000)
                let rem = max(0, toast.expiresAtMs - now)
                let nextSec = max(1, Int(ceil(Double(rem) / 1000.0)))
                if remainingSec != nextSec { remainingSec = nextSec }
                if rem <= 0 {
                    onDismiss()
                    break
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
    }
}

// MARK: - Smart Tag Editor (PiksTagEditorSection + TagEditorSheet, matches Android TagEditorComponents.kt 1:1)

public enum PiksTagContextSuggestions {
    public static let starterTags: [String] = [
        "family",
        "travel",
        "friends",
        "food",
        "nature",
        "pets",
        "work",
        "receipts",
        "memories",
        "favorites",
    ]

    public static func forItem(
        _ item: MediaItem,
        decryptedMeta: EncryptedMediaMetadata? = nil,
        placeName: String? = nil
    ) -> [String] {
        var out: [String] = []
        let exif = item.isEncrypted ? decryptedMeta?.exif : item.exif

        if let rawPlace = placeName ?? item.placeName {
            let primary = rawPlace.split(separator: ",").first.map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
            if primary.count >= 2 && primary.count <= 28 {
                out.append(primary)
            }
        }

        let year = String(item.takenAt.prefix(4))
        if year.count == 4 && year.allSatisfy(\.isNumber) {
            out.append(year)
        }

        if let model = exif?.cameraModel?.trimmingCharacters(in: .whitespacesAndNewlines),
           model.count >= 2 && model.count <= 32 {
            out.append(model)
        }

        if item.isVideo {
            out.append("video")
        }

        return out
    }
}

/// Shared smart tagging UI with live filtering, recently used tags, 10 starter tags, and context-aware suggestions.
public struct PiksTagEditorSection: View {
    @Environment(\.piksColors) private var c

    public let currentTags: [String]
    public let recentTags: [String]
    public let libraryTags: [String]
    public var contextSuggestions: [String] = []
    public var placeholder: String = "Add a tag (e.g. travel)"
    public let onAddTag: (String) -> Void
    public var onRemoveTag: ((String) -> Void)? = nil

    @State private var inputText: String = ""

    public init(
        currentTags: [String],
        recentTags: [String],
        libraryTags: [String],
        contextSuggestions: [String] = [],
        placeholder: String = "Add a tag (e.g. travel)",
        onAddTag: @escaping (String) -> Void,
        onRemoveTag: ((String) -> Void)? = nil
    ) {
        self.currentTags = currentTags
        self.recentTags = recentTags
        self.libraryTags = libraryTags
        self.contextSuggestions = contextSuggestions
        self.placeholder = placeholder
        self.onAddTag = onAddTag
        self.onRemoveTag = onRemoveTag
    }

    private var query: String {
        inputText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var currentLower: Set<String> {
        Set(currentTags.map { $0.lowercased() })
    }

    private var filteredRecent: [String] {
        recentTags
            .filter { !currentLower.contains($0.lowercased()) }
            .filter { query.isEmpty || $0.lowercased().contains(query) }
            .prefix(8)
            .map { $0 }
    }

    private var filteredSuggestions: [String] {
        let recentLower = Set(filteredRecent.map { $0.lowercased() })
        var seen = Set<String>()
        var merged: [String] = []

        func appendCandidate(_ raw: String, minLen: Int = 1, maxLen: Int = 32) {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard clean.count >= minLen && clean.count <= maxLen else { return }
            let key = clean.lowercased()
            guard !seen.contains(key) else { return }
            seen.insert(key)
            merged.append(clean)
        }

        for tag in contextSuggestions { appendCandidate(tag, minLen: 2, maxLen: 32) }
        for tag in libraryTags { appendCandidate(tag, minLen: 1, maxLen: 32) }
        for tag in PiksTagContextSuggestions.starterTags { appendCandidate(tag, minLen: 1, maxLen: 32) }

        return merged
            .filter { !currentLower.contains($0.lowercased()) && !recentLower.contains($0.lowercased()) }
            .filter { query.isEmpty || $0.lowercased().contains(query) }
            .prefix(10)
            .map { $0 }
    }

    private func submitInput() {
        let clean = inputText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !currentLower.contains(clean.lowercased()) else { return }
        PiksHaptics.tap()
        onAddTag(clean)
        inputText = ""
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !currentTags.isEmpty {
                FlowChipsView(items: currentTags) { tag in
                    HStack(spacing: 4) {
                        Text("#\(tag)")
                            .font(.piks(12.5, weight: .semibold))
                        if let onRemoveTag {
                            Button {
                                PiksHaptics.tap()
                                onRemoveTag(tag)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.piks(10.5, weight: .bold))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove \(tag)")
                        }
                    }
                    .foregroundStyle(c.accentInk)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(c.accentSoft)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(c.accent.opacity(0.28), lineWidth: 1))
                }
            }

            HStack(spacing: 8) {
                PiksTextField(placeholder, text: $inputText, leadingIcon: "tag")
                    .onSubmit { submitInput() }
                let canAdd = !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button {
                    submitInput()
                } label: {
                    Image(systemName: "plus")
                        .font(.piks(16, weight: .bold))
                        .foregroundStyle(canAdd ? .white : c.subtle)
                        .frame(width: 42, height: 42)
                        .background(canAdd ? c.accent : c.surfaceSubtle)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(!canAdd)
                .accessibilityLabel("Add tag")
            }

            if !filteredRecent.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.piks(12, weight: .semibold))
                            .foregroundStyle(c.muted)
                        Text("Recently used")
                            .font(.piks(11.5, weight: .semibold))
                            .foregroundStyle(c.muted)
                    }
                    FlowChipsView(items: filteredRecent) { tag in
                        suggestionPill(label: tag, highlighted: true)
                    }
                }
            }

            if !filteredSuggestions.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: "tag")
                            .font(.piks(12, weight: .semibold))
                            .foregroundStyle(c.muted)
                        Text("Suggested")
                            .font(.piks(11.5, weight: .semibold))
                            .foregroundStyle(c.muted)
                    }
                    FlowChipsView(items: filteredSuggestions) { tag in
                        suggestionPill(label: tag, highlighted: false)
                    }
                }
            }
        }
    }

    private func suggestionPill(label: String, highlighted: Bool) -> some View {
        Button {
            PiksHaptics.tap()
            onAddTag(label)
            inputText = ""
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "plus")
                    .font(.piks(10.5, weight: .bold))
                    .foregroundStyle(highlighted ? c.accent : c.muted)
                Text(label)
                    .font(.piks(12, weight: .medium))
                    .foregroundStyle(highlighted ? c.accentInk : c.ink)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(highlighted ? c.accentSoft : c.surfaceSubtle)
            .clipShape(Capsule())
            .overlay(
                Capsule().stroke(highlighted ? c.accent.opacity(0.28) : c.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

public struct TagEditorSheet: View {
    @Environment(\.piksColors) private var c
    @Environment(\.dismiss) private var dismiss

    let title: String
    let initialTags: [String]
    let recentTags: [String]
    let suggestedTags: [String]
    let contextSuggestions: [String]
    let onSave: ([String]) -> Void

    @State private var tags: [String] = []

    public init(
        title: String,
        initialTags: [String],
        recentTags: [String],
        suggestedTags: [String],
        contextSuggestions: [String] = [],
        onSave: @escaping ([String]) -> Void
    ) {
        self.title = title
        self.initialTags = initialTags
        self.recentTags = recentTags
        self.suggestedTags = suggestedTags
        self.contextSuggestions = contextSuggestions
        self.onSave = onSave
        self._tags = State(initialValue: initialTags)
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                PiksTagEditorSection(
                    currentTags: tags,
                    recentTags: recentTags,
                    libraryTags: suggestedTags,
                    contextSuggestions: contextSuggestions,
                    onAddTag: { tag in
                        if !tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
                            tags.append(tag)
                        }
                    },
                    onRemoveTag: { tag in
                        tags.removeAll { $0.caseInsensitiveCompare(tag) == .orderedSame }
                    }
                )
                .padding(16)
            }
            .background(c.canvas)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(tags)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

public struct FlowChipsView<Item: Hashable, Content: View>: View {
    let items: [Item]
    let content: (Item) -> Content

    public init(items: [Item], @ViewBuilder content: @escaping (Item) -> Content) {
        self.items = items
        self.content = content
    }

    public var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(items, id: \.self) { item in
                content(item)
            }
        }
    }
}

public struct FlowLayout: Layout {
    public var spacing: CGFloat = 8

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowH: CGFloat = 0
        for sv in subviews {
            let sz = sv.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW {
                x = 0
                y += rowH + spacing
                rowH = 0
            }
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
        return CGSize(width: maxW.isFinite ? maxW : x, height: y + rowH)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowH: CGFloat = 0
        for sv in subviews {
            let sz = sv.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX {
                x = bounds.minX
                y += rowH + spacing
                rowH = 0
            }
            sv.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}

// MARK: - Native UIActivityViewController Share Presenter

/// Presents `UIActivityViewController` directly on the topmost active `UIViewController`
/// instead of wrapping it inside a SwiftUI `.sheet`, which can silently fail to present or
/// leave SwiftUI's root modal state stuck and block subsequent sheets (such as Tagging).
@MainActor
public enum PiksSharePresenter {
    public static func present(items: [Any], onComplete: (() -> Void)? = nil) {
        guard !items.isEmpty else {
            onComplete?()
            return
        }
        guard let topVC = topViewController() else {
            onComplete?()
            return
        }
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        vc.completionWithItemsHandler = { _, _, _, _ in
            DispatchQueue.main.async {
                onComplete?()
            }
        }
        if let pop = vc.popoverPresentationController {
            pop.sourceView = topVC.view
            pop.sourceRect = CGRect(
                x: topVC.view.bounds.midX,
                y: topVC.view.bounds.midY,
                width: 1,
                height: 1
            )
            pop.permittedArrowDirections = []
        }
        topVC.present(vc, animated: true)
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .sorted { a, _ in a.activationState == .foregroundActive }
        let window = scenes
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
            ?? scenes.first?.windows.first
        guard var current = window?.rootViewController else { return nil }
        while let next = current.presentedViewController, !next.isBeingDismissed {
            current = next
        }
        return current
    }
}
