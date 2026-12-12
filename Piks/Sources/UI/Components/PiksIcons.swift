import SwiftUI

// MARK: - Brand & Navigation Multi-Tone Vector Icons (ported 1:1 from Android PiksIcons.kt / Piks Web)

public struct PiksIconPhotos: View {
    @Environment(\.piksColors) private var c
    public let active: Bool
    public var size: CGFloat = 20
    public var inactiveTint: Color? = nil

    public init(active: Bool, size: CGFloat = 20, inactiveTint: Color? = nil) {
        self.active = active
        self.size = size
        self.inactiveTint = inactiveTint
    }

    public var body: some View {
        let strokeColor = active ? c.accent : (inactiveTint ?? c.muted)
        let fillColor = active ? c.accent.opacity(0.20) : strokeColor.opacity(0.08)
        let sunColor = active ? Color(hex: 0xFBBF24) : strokeColor.opacity(0.85)
        let hillFill = active ? c.accent.opacity(0.72) : strokeColor.opacity(0.26)

        Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 24.0
            let frame = Path(
                roundedRect: CGRect(x: 3 * s, y: 4 * s, width: 18 * s, height: 16 * s),
                cornerRadius: 3.25 * s
            )
            context.fill(frame, with: .color(fillColor))
            context.stroke(frame, with: .color(strokeColor), style: StrokeStyle(lineWidth: 1.7 * s))

            let sun = Path(
                ellipseIn: CGRect(
                    x: (8.5 - 1.65) * s,
                    y: (9.25 - 1.65) * s,
                    width: 3.3 * s,
                    height: 3.3 * s
                )
            )
            context.fill(sun, with: .color(sunColor))

            var hill = Path()
            hill.move(to: CGPoint(x: 3.8 * s, y: 17.5 * s))
            hill.addLine(to: CGPoint(x: 9.2 * s, y: 12.4 * s))
            hill.addLine(to: CGPoint(x: 14.1 * s, y: 15.8 * s))
            hill.addLine(to: CGPoint(x: 16.7 * s, y: 13.8 * s))
            hill.addLine(to: CGPoint(x: 20.2 * s, y: 17.2 * s))
            hill.addLine(to: CGPoint(x: 20.2 * s, y: 18.8 * s))
            hill.addLine(to: CGPoint(x: 3.8 * s, y: 18.8 * s))
            hill.closeSubpath()
            context.fill(hill, with: .color(hillFill))

            var ridge = Path()
            ridge.move(to: CGPoint(x: 4.2 * s, y: 16.9 * s))
            ridge.addLine(to: CGPoint(x: 9.2 * s, y: 12.4 * s))
            ridge.addLine(to: CGPoint(x: 14.1 * s, y: 15.6 * s))
            ridge.addLine(to: CGPoint(x: 16.7 * s, y: 13.7 * s))
            ridge.addLine(to: CGPoint(x: 20.1 * s, y: 16.6 * s))
            context.stroke(
                ridge,
                with: .color(strokeColor),
                style: StrokeStyle(lineWidth: 1.5 * s, lineCap: .round, lineJoin: .round)
            )
        }
        .frame(width: size, height: size)
    }
}

public struct PiksIconPlaces: View {
    @Environment(\.piksColors) private var c
    public let active: Bool
    public var size: CGFloat = 20
    public var inactiveTint: Color? = nil

    public init(active: Bool, size: CGFloat = 20, inactiveTint: Color? = nil) {
        self.active = active
        self.size = size
        self.inactiveTint = inactiveTint
    }

    public var body: some View {
        let strokeColor = active ? c.accent : (inactiveTint ?? c.muted)
        let fillColor = active ? c.accent.opacity(0.22) : strokeColor.opacity(0.08)

        Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 24.0
            var pin = Path()
            pin.move(to: CGPoint(x: 12 * s, y: 21 * s))
            pin.addCurve(
                to: CGPoint(x: 5.2 * s, y: 9.8 * s),
                control1: CGPoint(x: 12 * s, y: 21 * s),
                control2: CGPoint(x: 5.2 * s, y: 14.6 * s)
            )
            pin.addCurve(
                to: CGPoint(x: 12 * s, y: 3.0 * s),
                control1: CGPoint(x: 5.2 * s, y: 6.0 * s),
                control2: CGPoint(x: 8.2 * s, y: 3.0 * s)
            )
            pin.addCurve(
                to: CGPoint(x: 18.8 * s, y: 9.8 * s),
                control1: CGPoint(x: 15.8 * s, y: 3.0 * s),
                control2: CGPoint(x: 18.8 * s, y: 6.0 * s)
            )
            pin.addCurve(
                to: CGPoint(x: 12 * s, y: 21 * s),
                control1: CGPoint(x: 18.8 * s, y: 14.6 * s),
                control2: CGPoint(x: 12 * s, y: 21 * s)
            )
            pin.closeSubpath()
            context.fill(pin, with: .color(fillColor))
            context.stroke(pin, with: .color(strokeColor), style: StrokeStyle(lineWidth: 1.75 * s, lineJoin: .round))

            let inner = Path(
                ellipseIn: CGRect(
                    x: (12 - 2.4) * s,
                    y: (9.8 - 2.4) * s,
                    width: 4.8 * s,
                    height: 4.8 * s
                )
            )
            context.stroke(
                inner,
                with: .color(active ? strokeColor : strokeColor.opacity(0.85)),
                style: StrokeStyle(lineWidth: 1.6 * s)
            )
        }
        .frame(width: size, height: size)
    }
}

public struct PiksIconFavorites: View {
    @Environment(\.piksColors) private var c
    public let active: Bool
    public var size: CGFloat = 20
    public var inactiveTint: Color? = nil

    public init(active: Bool, size: CGFloat = 20, inactiveTint: Color? = nil) {
        self.active = active
        self.size = size
        self.inactiveTint = inactiveTint
    }

    public var body: some View {
        let rose = Color(hex: 0xF43F5E)
        let strokeColor = active ? rose : (inactiveTint ?? c.muted)
        let fillColor = active ? rose.opacity(0.24) : strokeColor.opacity(0.08)

        Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 24.0
            var heart = Path()
            heart.move(to: CGPoint(x: 12 * s, y: 19.6 * s))
            heart.addCurve(
                to: CGPoint(x: 4 * s, y: 9.25 * s),
                control1: CGPoint(x: 12 * s, y: 19.6 * s),
                control2: CGPoint(x: 4 * s, y: 14.7 * s)
            )
            heart.addCurve(
                to: CGPoint(x: 8.65 * s, y: 4.5 * s),
                control1: CGPoint(x: 4 * s, y: 6.55 * s),
                control2: CGPoint(x: 6.1 * s, y: 4.5 * s)
            )
            heart.addCurve(
                to: CGPoint(x: 12 * s, y: 6.45 * s),
                control1: CGPoint(x: 10.22 * s, y: 4.5 * s),
                control2: CGPoint(x: 11.42 * s, y: 5.3 * s)
            )
            heart.addCurve(
                to: CGPoint(x: 15.35 * s, y: 4.5 * s),
                control1: CGPoint(x: 12.58 * s, y: 5.3 * s),
                control2: CGPoint(x: 13.78 * s, y: 4.5 * s)
            )
            heart.addCurve(
                to: CGPoint(x: 20 * s, y: 9.25 * s),
                control1: CGPoint(x: 17.9 * s, y: 4.5 * s),
                control2: CGPoint(x: 20 * s, y: 6.55 * s)
            )
            heart.addCurve(
                to: CGPoint(x: 12 * s, y: 19.6 * s),
                control1: CGPoint(x: 20 * s, y: 14.7 * s),
                control2: CGPoint(x: 12 * s, y: 19.6 * s)
            )
            heart.closeSubpath()
            context.fill(heart, with: .color(fillColor))
            context.stroke(heart, with: .color(strokeColor), style: StrokeStyle(lineWidth: 1.75 * s, lineJoin: .round))

            var sheen = Path()
            sheen.move(to: CGPoint(x: 7.5 * s, y: 8.3 * s))
            sheen.addQuadCurve(
                to: CGPoint(x: 9.6 * s, y: 7.0 * s),
                control: CGPoint(x: 8.3 * s, y: 7.0 * s)
            )
            context.stroke(
                sheen,
                with: .color(active ? Color(hex: 0xFB7185) : strokeColor.opacity(0.5)),
                style: StrokeStyle(lineWidth: 1.5 * s, lineCap: .round)
            )
        }
        .frame(width: size, height: size)
    }
}

public struct PiksIconAlbums: View {
    @Environment(\.piksColors) private var c
    public let active: Bool
    public var size: CGFloat = 20
    public var inactiveTint: Color? = nil

    public init(active: Bool, size: CGFloat = 20, inactiveTint: Color? = nil) {
        self.active = active
        self.size = size
        self.inactiveTint = inactiveTint
    }

    public var body: some View {
        let strokeColor = active ? c.accent : (inactiveTint ?? c.muted)
        let fillColor = active ? c.accent.opacity(0.20) : strokeColor.opacity(0.08)

        Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 24.0
            var topTab = Path()
            topTab.move(to: CGPoint(x: 6.25 * s, y: 6.75 * s))
            topTab.addLine(to: CGPoint(x: 6.25 * s, y: 5.2 * s))
            topTab.addQuadCurve(
                to: CGPoint(x: 8.2 * s, y: 3.6 * s),
                control: CGPoint(x: 6.25 * s, y: 3.6 * s)
            )
            topTab.addLine(to: CGPoint(x: 15.8 * s, y: 3.6 * s))
            topTab.addQuadCurve(
                to: CGPoint(x: 17.75 * s, y: 5.2 * s),
                control: CGPoint(x: 17.75 * s, y: 3.6 * s)
            )
            topTab.addLine(to: CGPoint(x: 17.75 * s, y: 6.75 * s))
            context.stroke(
                topTab,
                with: .color(strokeColor.opacity(active ? 0.8 : 0.6)),
                style: StrokeStyle(lineWidth: 1.65 * s, lineCap: .round)
            )

            let card = Path(
                roundedRect: CGRect(x: 3.25 * s, y: 6.75 * s, width: 17.5 * s, height: 13.5 * s),
                cornerRadius: 3.25 * s
            )
            context.fill(card, with: .color(fillColor))
            context.stroke(card, with: .color(strokeColor), style: StrokeStyle(lineWidth: 1.7 * s))

            let thumb = Path(
                roundedRect: CGRect(x: 6.5 * s, y: 10 * s, width: 4.5 * s, height: 4.5 * s),
                cornerRadius: 1.1 * s
            )
            context.fill(thumb, with: .color(active ? c.accent : strokeColor.opacity(0.4)))

            let lineColor = active ? c.accent : strokeColor.opacity(0.65)
            let lineStyle = StrokeStyle(lineWidth: 1.5 * s, lineCap: .round)
            var lines = Path()
            lines.move(to: CGPoint(x: 13.25 * s, y: 11 * s))
            lines.addLine(to: CGPoint(x: 17.5 * s, y: 11 * s))
            lines.move(to: CGPoint(x: 13.25 * s, y: 14 * s))
            lines.addLine(to: CGPoint(x: 16.25 * s, y: 14 * s))
            lines.move(to: CGPoint(x: 6.5 * s, y: 17 * s))
            lines.addLine(to: CGPoint(x: 17.5 * s, y: 17 * s))
            context.stroke(lines, with: .color(lineColor), style: lineStyle)
        }
        .frame(width: size, height: size)
    }
}

public struct PiksIconTrash: View {
    @Environment(\.piksColors) private var c
    public let active: Bool
    public var size: CGFloat = 20
    public var inactiveTint: Color? = nil

    public init(active: Bool, size: CGFloat = 20, inactiveTint: Color? = nil) {
        self.active = active
        self.size = size
        self.inactiveTint = inactiveTint
    }

    public var body: some View {
        let strokeColor = active ? c.danger : (inactiveTint ?? c.muted)
        let fillColor = active ? c.danger.opacity(0.18) : strokeColor.opacity(0.08)

        Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 24.0
            let handle = Path(
                roundedRect: CGRect(x: 8.5 * s, y: 4.25 * s, width: 7 * s, height: 2.25 * s),
                cornerRadius: 1 * s
            )
            context.stroke(handle, with: .color(strokeColor), style: StrokeStyle(lineWidth: 1.6 * s))

            var lid = Path()
            lid.move(to: CGPoint(x: 4.5 * s, y: 6.5 * s))
            lid.addLine(to: CGPoint(x: 19.5 * s, y: 6.5 * s))
            context.stroke(lid, with: .color(strokeColor), style: StrokeStyle(lineWidth: 1.75 * s, lineCap: .round))

            var bin = Path()
            bin.move(to: CGPoint(x: 6.4 * s, y: 6.5 * s))
            bin.addLine(to: CGPoint(x: 17.6 * s, y: 6.5 * s))
            bin.addLine(to: CGPoint(x: 16.75 * s, y: 18.2 * s))
            bin.addQuadCurve(
                to: CGPoint(x: 14.5 * s, y: 20.2 * s),
                control: CGPoint(x: 16.6 * s, y: 20.2 * s)
            )
            bin.addLine(to: CGPoint(x: 9.5 * s, y: 20.2 * s))
            bin.addQuadCurve(
                to: CGPoint(x: 7.25 * s, y: 18.2 * s),
                control: CGPoint(x: 7.4 * s, y: 20.2 * s)
            )
            bin.closeSubpath()
            context.fill(bin, with: .color(fillColor))
            context.stroke(bin, with: .color(strokeColor), style: StrokeStyle(lineWidth: 1.7 * s, lineJoin: .round))

            let fluteColor = active ? c.danger : strokeColor.opacity(0.6)
            var flutes = Path()
            flutes.move(to: CGPoint(x: 10.2 * s, y: 10.5 * s))
            flutes.addLine(to: CGPoint(x: 10.2 * s, y: 16.4 * s))
            flutes.move(to: CGPoint(x: 13.8 * s, y: 10.5 * s))
            flutes.addLine(to: CGPoint(x: 13.8 * s, y: 16.4 * s))
            context.stroke(flutes, with: .color(fluteColor), style: StrokeStyle(lineWidth: 1.55 * s, lineCap: .round))
        }
        .frame(width: size, height: size)
    }
}

public struct PiksIconSettings: View {
    @Environment(\.piksColors) private var c
    public let active: Bool
    public var size: CGFloat = 20
    public var inactiveTint: Color? = nil

    public init(active: Bool, size: CGFloat = 20, inactiveTint: Color? = nil) {
        self.active = active
        self.size = size
        self.inactiveTint = inactiveTint
    }

    public var body: some View {
        let strokeColor = active ? c.accent : (inactiveTint ?? c.muted)
        let fillColor = active ? c.accent.opacity(0.18) : strokeColor.opacity(0.08)

        Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 24.0
            let outer = Path(
                ellipseIn: CGRect(
                    x: (12 - 8.75) * s,
                    y: (12 - 8.75) * s,
                    width: 17.5 * s,
                    height: 17.5 * s
                )
            )
            context.fill(outer, with: .color(fillColor))
            context.stroke(outer, with: .color(strokeColor), style: StrokeStyle(lineWidth: 1.7 * s))

            var hex = Path()
            hex.move(to: CGPoint(x: 12 * s, y: 8.4 * s))
            hex.addLine(to: CGPoint(x: 15.1 * s, y: 10.2 * s))
            hex.addLine(to: CGPoint(x: 15.1 * s, y: 13.8 * s))
            hex.addLine(to: CGPoint(x: 12 * s, y: 15.6 * s))
            hex.addLine(to: CGPoint(x: 8.9 * s, y: 13.8 * s))
            hex.addLine(to: CGPoint(x: 8.9 * s, y: 10.2 * s))
            hex.closeSubpath()
            if active {
                context.fill(hex, with: .color(c.accent.opacity(0.28)))
            }
            context.stroke(hex, with: .color(strokeColor), style: StrokeStyle(lineWidth: 1.45 * s, lineJoin: .round))

            let spokeColor = strokeColor.opacity(active ? 0.7 : 0.55)
            var spokes = Path()
            spokes.move(to: CGPoint(x: 12 * s, y: 8.4 * s))
            spokes.addLine(to: CGPoint(x: 14.5 * s, y: 3.8 * s))
            spokes.move(to: CGPoint(x: 15.1 * s, y: 10.2 * s))
            spokes.addLine(to: CGPoint(x: 20.1 * s, y: 10.2 * s))
            spokes.move(to: CGPoint(x: 15.1 * s, y: 13.8 * s))
            spokes.addLine(to: CGPoint(x: 17.6 * s, y: 18.4 * s))
            spokes.move(to: CGPoint(x: 12 * s, y: 15.6 * s))
            spokes.addLine(to: CGPoint(x: 9.5 * s, y: 20.2 * s))
            spokes.move(to: CGPoint(x: 8.9 * s, y: 13.8 * s))
            spokes.addLine(to: CGPoint(x: 3.9 * s, y: 13.8 * s))
            spokes.move(to: CGPoint(x: 8.9 * s, y: 10.2 * s))
            spokes.addLine(to: CGPoint(x: 6.4 * s, y: 5.6 * s))
            context.stroke(spokes, with: .color(spokeColor), style: StrokeStyle(lineWidth: 1.3 * s, lineCap: .round))
        }
        .frame(width: size, height: size)
    }
}

public struct PiksIconAdmin: View {
    @Environment(\.piksColors) private var c
    public let active: Bool
    public var size: CGFloat = 20
    public var inactiveTint: Color? = nil

    public init(active: Bool, size: CGFloat = 20, inactiveTint: Color? = nil) {
        self.active = active
        self.size = size
        self.inactiveTint = inactiveTint
    }

    public var body: some View {
        let strokeColor = active ? c.accent : (inactiveTint ?? c.muted)

        Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 24.0
            let topRack = Path(
                roundedRect: CGRect(x: 3.25 * s, y: 4.25 * s, width: 17.5 * s, height: 6.5 * s),
                cornerRadius: 2 * s
            )
            context.fill(topRack, with: .color(active ? c.accent.opacity(0.2) : strokeColor.opacity(0.08)))
            context.stroke(topRack, with: .color(strokeColor), style: StrokeStyle(lineWidth: 1.7 * s))

            let bottomRack = Path(
                roundedRect: CGRect(x: 3.25 * s, y: 13.25 * s, width: 17.5 * s, height: 6.5 * s),
                cornerRadius: 2 * s
            )
            context.fill(bottomRack, with: .color(active ? c.accent.opacity(0.14) : strokeColor.opacity(0.06)))
            context.stroke(bottomRack, with: .color(strokeColor), style: StrokeStyle(lineWidth: 1.7 * s))

            let topLed = Path(
                ellipseIn: CGRect(x: (7.2 - 1.2) * s, y: (7.5 - 1.2) * s, width: 2.4 * s, height: 2.4 * s)
            )
            context.fill(topLed, with: .color(c.success))

            let bottomLed = Path(
                ellipseIn: CGRect(x: (7.2 - 1.2) * s, y: (16.5 - 1.2) * s, width: 2.4 * s, height: 2.4 * s)
            )
            let lineColor = active ? c.accent : strokeColor.opacity(0.65)
            context.fill(bottomLed, with: .color(lineColor))

            var bars = Path()
            bars.move(to: CGPoint(x: 10.8 * s, y: 7.5 * s))
            bars.addLine(to: CGPoint(x: 17.2 * s, y: 7.5 * s))
            bars.move(to: CGPoint(x: 10.8 * s, y: 16.5 * s))
            bars.addLine(to: CGPoint(x: 17.2 * s, y: 16.5 * s))
            context.stroke(bars, with: .color(lineColor), style: StrokeStyle(lineWidth: 1.6 * s, lineCap: .round))
        }
        .frame(width: size, height: size)
    }
}

public struct PiksIconVaultShield: View {
    @Environment(\.piksColors) private var c
    public var active: Bool = true
    public var size: CGFloat = 19

    public init(active: Bool = true, size: CGFloat = 19) {
        self.active = active
        self.size = size
    }

    public var body: some View {
        Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 24.0
            var shield = Path()
            shield.move(to: CGPoint(x: 12 * s, y: 2.8 * s))
            shield.addLine(to: CGPoint(x: 19.2 * s, y: 5.75 * s))
            shield.addLine(to: CGPoint(x: 19.2 * s, y: 11.6 * s))
            shield.addCurve(
                to: CGPoint(x: 12 * s, y: 21.25 * s),
                control1: CGPoint(x: 19.2 * s, y: 16.25 * s),
                control2: CGPoint(x: 16.15 * s, y: 19.8 * s)
            )
            shield.addCurve(
                to: CGPoint(x: 4.8 * s, y: 11.6 * s),
                control1: CGPoint(x: 7.85 * s, y: 19.8 * s),
                control2: CGPoint(x: 4.8 * s, y: 16.25 * s)
            )
            shield.addLine(to: CGPoint(x: 4.8 * s, y: 5.75 * s))
            shield.closeSubpath()
            context.fill(shield, with: .color(c.success.opacity(active ? 0.24 : 0.14)))
            context.stroke(shield, with: .color(c.success), style: StrokeStyle(lineWidth: 1.75 * s, lineJoin: .round))

            var check = Path()
            check.move(to: CGPoint(x: 9 * s, y: 12.1 * s))
            check.addLine(to: CGPoint(x: 11.05 * s, y: 14.15 * s))
            check.addLine(to: CGPoint(x: 15.3 * s, y: 9.85 * s))
            context.stroke(
                check,
                with: .color(c.success),
                style: StrokeStyle(lineWidth: 1.9 * s, lineCap: .round, lineJoin: .round)
            )
        }
        .frame(width: size, height: size)
    }
}

public struct PiksIconVaultLocked: View {
    @Environment(\.piksColors) private var c
    public var size: CGFloat = 19

    public init(size: CGFloat = 19) {
        self.size = size
    }

    public var body: some View {
        Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 24.0
            var shackle = Path()
            shackle.move(to: CGPoint(x: 8.25 * s, y: 10.25 * s))
            shackle.addLine(to: CGPoint(x: 8.25 * s, y: 7.75 * s))
            shackle.addCurve(
                to: CGPoint(x: 12 * s, y: 4 * s),
                control1: CGPoint(x: 8.25 * s, y: 5.68 * s),
                control2: CGPoint(x: 9.93 * s, y: 4 * s)
            )
            shackle.addCurve(
                to: CGPoint(x: 15.75 * s, y: 7.75 * s),
                control1: CGPoint(x: 14.07 * s, y: 4 * s),
                control2: CGPoint(x: 15.75 * s, y: 5.68 * s)
            )
            shackle.addLine(to: CGPoint(x: 15.75 * s, y: 10.25 * s))
            context.stroke(shackle, with: .color(c.warning), style: StrokeStyle(lineWidth: 1.8 * s, lineCap: .round))

            let lockBody = Path(
                roundedRect: CGRect(x: 4.75 * s, y: 10 * s, width: 14.5 * s, height: 10.5 * s),
                cornerRadius: 2.75 * s
            )
            context.fill(lockBody, with: .color(c.warning.opacity(0.18)))
            context.stroke(lockBody, with: .color(c.warning), style: StrokeStyle(lineWidth: 1.75 * s))

            let keyholeDot = Path(
                ellipseIn: CGRect(x: (12 - 1.45) * s, y: (14.4 - 1.45) * s, width: 2.9 * s, height: 2.9 * s)
            )
            context.fill(keyholeDot, with: .color(c.warning))

            var stem = Path()
            stem.move(to: CGPoint(x: 12 * s, y: 15.6 * s))
            stem.addLine(to: CGPoint(x: 12 * s, y: 17.4 * s))
            context.stroke(stem, with: .color(c.warning), style: StrokeStyle(lineWidth: 1.75 * s, lineCap: .round))
        }
        .frame(width: size, height: size)
    }
}

public struct PiksIconDriveStorage: View {
    @Environment(\.piksColors) private var c
    public var size: CGFloat = 16

    public init(size: CGFloat = 16) {
        self.size = size
    }

    public var body: some View {
        Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 24.0
            var cloud = Path()
            cloud.move(to: CGPoint(x: 6.8 * s, y: 18.5 * s))
            cloud.addLine(to: CGPoint(x: 17.4 * s, y: 18.5 * s))
            cloud.addCurve(
                to: CGPoint(x: 21.25 * s, y: 14.75 * s),
                control1: CGPoint(x: 19.65 * s, y: 18.5 * s),
                control2: CGPoint(x: 21.25 * s, y: 16.85 * s)
            )
            cloud.addCurve(
                to: CGPoint(x: 17.8 * s, y: 10.95 * s),
                control1: CGPoint(x: 21.25 * s, y: 12.75 * s),
                control2: CGPoint(x: 19.75 * s, y: 11.15 * s)
            )
            cloud.addCurve(
                to: CGPoint(x: 11.15 * s, y: 5.4 * s),
                control1: CGPoint(x: 17.25 * s, y: 7.75 * s),
                control2: CGPoint(x: 14.45 * s, y: 5.4 * s)
            )
            cloud.addCurve(
                to: CGPoint(x: 4.55 * s, y: 11.35 * s),
                control1: CGPoint(x: 7.7 * s, y: 5.4 * s),
                control2: CGPoint(x: 4.85 * s, y: 8 * s)
            )
            cloud.addCurve(
                to: CGPoint(x: 2.5 * s, y: 14.65 * s),
                control1: CGPoint(x: 3.35 * s, y: 12 * s),
                control2: CGPoint(x: 2.5 * s, y: 13.25 * s)
            )
            cloud.addCurve(
                to: CGPoint(x: 6.8 * s, y: 18.5 * s),
                control1: CGPoint(x: 2.5 * s, y: 16.85 * s),
                control2: CGPoint(x: 4.35 * s, y: 18.5 * s)
            )
            cloud.closeSubpath()
            context.fill(cloud, with: .color(c.accent.opacity(0.16)))
            context.stroke(cloud, with: .color(c.accent), style: StrokeStyle(lineWidth: 1.75 * s, lineJoin: .round))

            var bar = Path()
            bar.move(to: CGPoint(x: 9.2 * s, y: 14.5 * s))
            bar.addLine(to: CGPoint(x: 14.8 * s, y: 14.5 * s))
            context.stroke(bar, with: .color(c.accent), style: StrokeStyle(lineWidth: 1.7 * s, lineCap: .round))
        }
        .frame(width: size, height: size)
    }
}

/// Crisp upward-arrow + tray upload glyph matching Android Material Icons.Outlined.Upload.
public struct PiksIconUpload: View {
    public var size: CGFloat = 18
    public var color: Color = .white

    public init(size: CGFloat = 18, color: Color = .white) {
        self.size = size
        self.color = color
    }

    public var body: some View {
        Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 24.0
            let stroke = StrokeStyle(lineWidth: 2.0 * s, lineCap: .round, lineJoin: .round)

            var arrow = Path()
            arrow.move(to: CGPoint(x: 12 * s, y: 15.2 * s))
            arrow.addLine(to: CGPoint(x: 12 * s, y: 5.2 * s))
            arrow.move(to: CGPoint(x: 7.5 * s, y: 9.7 * s))
            arrow.addLine(to: CGPoint(x: 12 * s, y: 5.2 * s))
            arrow.addLine(to: CGPoint(x: 16.5 * s, y: 9.7 * s))
            context.stroke(arrow, with: .color(color), style: stroke)

            var tray = Path()
            tray.move(to: CGPoint(x: 4.5 * s, y: 15.2 * s))
            tray.addLine(to: CGPoint(x: 4.5 * s, y: 17.8 * s))
            tray.addQuadCurve(
                to: CGPoint(x: 6.2 * s, y: 19.5 * s),
                control: CGPoint(x: 4.5 * s, y: 19.5 * s)
            )
            tray.addLine(to: CGPoint(x: 17.8 * s, y: 19.5 * s))
            tray.addQuadCurve(
                to: CGPoint(x: 19.5 * s, y: 17.8 * s),
                control: CGPoint(x: 19.5 * s, y: 19.5 * s)
            )
            tray.addLine(to: CGPoint(x: 19.5 * s, y: 15.2 * s))
            context.stroke(tray, with: .color(color), style: stroke)
        }
        .frame(width: size, height: size)
    }
}

/// Compact photo-album glyph matching Android's Icons.Outlined.PhotoAlbum for gallery tile badges.
public struct PiksIconAlbumBadge: View {
    public var size: CGFloat = 12
    public var color: Color = .white.opacity(0.72)

    public init(size: CGFloat = 12, color: Color = .white.opacity(0.72)) {
        self.size = size
        self.color = color
    }

    public var body: some View {
        Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 24.0
            let cover = Path(
                roundedRect: CGRect(x: 4.5 * s, y: 2.5 * s, width: 15 * s, height: 19 * s),
                cornerRadius: 2.2 * s
            )
            context.stroke(cover, with: .color(color), style: StrokeStyle(lineWidth: 2.0 * s))

            var ribbon = Path()
            ribbon.move(to: CGPoint(x: 11 * s, y: 2.5 * s))
            ribbon.addLine(to: CGPoint(x: 11 * s, y: 10.5 * s))
            ribbon.addLine(to: CGPoint(x: 13.5 * s, y: 9.0 * s))
            ribbon.addLine(to: CGPoint(x: 16 * s, y: 10.5 * s))
            ribbon.addLine(to: CGPoint(x: 16 * s, y: 2.5 * s))
            context.fill(ribbon, with: .color(color))

            var mountain = Path()
            mountain.move(to: CGPoint(x: 7.2 * s, y: 18.2 * s))
            mountain.addLine(to: CGPoint(x: 10.2 * s, y: 14.5 * s))
            mountain.addLine(to: CGPoint(x: 12.2 * s, y: 16.9 * s))
            mountain.addLine(to: CGPoint(x: 14.3 * s, y: 14.8 * s))
            mountain.addLine(to: CGPoint(x: 16.8 * s, y: 18.2 * s))
            mountain.closeSubpath()
            context.fill(mountain, with: .color(color))
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Editorial Empty-State Artwork (ported 1:1 from Android PiksIcons.kt / Piks Web)

public enum EmptyStateKind {
    case photos
    case favorites
    case albums
    case trash
    case search
}

public struct EmptyStateArtwork: View {
    @Environment(\.piksColors) private var c
    public let kind: EmptyStateKind
    public var size: CGFloat = 112

    public init(kind: EmptyStateKind, size: CGFloat = 112) {
        self.kind = kind
        self.size = size
    }

    private var glowColor: Color {
        switch kind {
        case .favorites: return Color(hex: 0xF43F5E)
        case .albums: return Color(hex: 0x6366F1)
        case .trash: return Color(hex: 0x94A3B8)
        case .photos, .search: return c.accent
        }
    }

    public var body: some View {
        Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 112.0

            // Subtle ambient glow circle
            let glow = Path(
                ellipseIn: CGRect(x: (56 - 38) * s, y: (56 - 38) * s, width: 76 * s, height: 76 * s)
            )
            context.fill(glow, with: .color(glowColor.opacity(c.isDark ? 0.18 : 0.12)))

            // Viewfinder corner ticks
            var ticks = Path()
            ticks.move(to: CGPoint(x: 16 * s, y: 27 * s))
            ticks.addLine(to: CGPoint(x: 16 * s, y: 19 * s))
            ticks.addQuadCurve(to: CGPoint(x: 19 * s, y: 16 * s), control: CGPoint(x: 16 * s, y: 16 * s))
            ticks.addLine(to: CGPoint(x: 27 * s, y: 16 * s))

            ticks.move(to: CGPoint(x: 85 * s, y: 16 * s))
            ticks.addLine(to: CGPoint(x: 93 * s, y: 16 * s))
            ticks.addQuadCurve(to: CGPoint(x: 96 * s, y: 19 * s), control: CGPoint(x: 96 * s, y: 16 * s))
            ticks.addLine(to: CGPoint(x: 96 * s, y: 27 * s))

            ticks.move(to: CGPoint(x: 16 * s, y: 85 * s))
            ticks.addLine(to: CGPoint(x: 16 * s, y: 93 * s))
            ticks.addQuadCurve(to: CGPoint(x: 19 * s, y: 96 * s), control: CGPoint(x: 16 * s, y: 96 * s))
            ticks.addLine(to: CGPoint(x: 27 * s, y: 96 * s))

            ticks.move(to: CGPoint(x: 85 * s, y: 96 * s))
            ticks.addLine(to: CGPoint(x: 93 * s, y: 96 * s))
            ticks.addQuadCurve(to: CGPoint(x: 96 * s, y: 93 * s), control: CGPoint(x: 96 * s, y: 96 * s))
            ticks.addLine(to: CGPoint(x: 96 * s, y: 85 * s))

            context.stroke(
                ticks,
                with: .color(c.borderStrong),
                style: StrokeStyle(lineWidth: 1.5 * s, lineCap: .round, lineJoin: .round)
            )

            // Rotated back architectural plate (-6 degrees around top-left pivot 23, 27)
            var backCtx = context
            backCtx.translateBy(x: 23 * s, y: 27 * s)
            backCtx.rotate(by: .degrees(-6))
            backCtx.translateBy(x: -23 * s, y: -27 * s)
            let backPlate = Path(
                roundedRect: CGRect(x: 23 * s, y: 27 * s, width: 58 * s, height: 46 * s),
                cornerRadius: 10 * s
            )
            backCtx.fill(backPlate, with: .color(c.surfaceSubtle))
            backCtx.stroke(backPlate, with: .color(c.borderStrong), style: StrokeStyle(lineWidth: 1.4 * s))

            // Primary elevated front plate
            let frontPlate = Path(
                roundedRect: CGRect(x: 30 * s, y: 31 * s, width: 60 * s, height: 48 * s),
                cornerRadius: 10 * s
            )
            context.fill(frontPlate, with: .color(c.surfaceRaised))
            context.stroke(frontPlate, with: .color(c.borderStrong), style: StrokeStyle(lineWidth: 1.5 * s))

            // Variant foreground emblem
            switch kind {
            case .photos:
                let sun = Path(
                    ellipseIn: CGRect(x: (46.5 - 5) * s, y: (46.5 - 5) * s, width: 10 * s, height: 10 * s)
                )
                context.fill(sun, with: .color(Color(hex: 0xFBBF24).opacity(0.9)))

                var mountain = Path()
                mountain.move(to: CGPoint(x: 35 * s, y: 72 * s))
                mountain.addLine(to: CGPoint(x: 51.8 * s, y: 56.2 * s))
                mountain.addLine(to: CGPoint(x: 61 * s, y: 63.8 * s))
                mountain.addLine(to: CGPoint(x: 69 * s, y: 57.6 * s))
                mountain.addLine(to: CGPoint(x: 85 * s, y: 71.5 * s))
                mountain.addLine(to: CGPoint(x: 85 * s, y: 73.5 * s))
                mountain.addLine(to: CGPoint(x: 35 * s, y: 73.5 * s))
                mountain.closeSubpath()
                context.fill(mountain, with: .color(c.accent.opacity(0.78)))

            case .favorites:
                var heart = Path()
                heart.move(to: CGPoint(x: 60 * s, y: 67.5 * s))
                heart.addCurve(
                    to: CGPoint(x: 46.5 * s, y: 50.8 * s),
                    control1: CGPoint(x: 60 * s, y: 67.5 * s),
                    control2: CGPoint(x: 46.5 * s, y: 59.5 * s)
                )
                heart.addCurve(
                    to: CGPoint(x: 53.6 * s, y: 43.5 * s),
                    control1: CGPoint(x: 46.5 * s, y: 46.7 * s),
                    control2: CGPoint(x: 49.7 * s, y: 43.5 * s)
                )
                heart.addCurve(
                    to: CGPoint(x: 60 * s, y: 46.8 * s),
                    control1: CGPoint(x: 56.1 * s, y: 43.5 * s),
                    control2: CGPoint(x: 58.3 * s, y: 44.8 * s)
                )
                heart.addCurve(
                    to: CGPoint(x: 66.4 * s, y: 43.5 * s),
                    control1: CGPoint(x: 61.7 * s, y: 44.8 * s),
                    control2: CGPoint(x: 63.9 * s, y: 43.5 * s)
                )
                heart.addCurve(
                    to: CGPoint(x: 73.5 * s, y: 50.8 * s),
                    control1: CGPoint(x: 70.3 * s, y: 43.5 * s),
                    control2: CGPoint(x: 73.5 * s, y: 46.7 * s)
                )
                heart.addCurve(
                    to: CGPoint(x: 60 * s, y: 67.5 * s),
                    control1: CGPoint(x: 73.5 * s, y: 59.5 * s),
                    control2: CGPoint(x: 60 * s, y: 67.5 * s)
                )
                heart.closeSubpath()
                context.fill(heart, with: .color(Color(hex: 0xF43F5E).opacity(0.85)))

            case .albums:
                let leftCard = Path(
                    roundedRect: CGRect(x: 40 * s, y: 41 * s, width: 17 * s, height: 17 * s),
                    cornerRadius: 4 * s
                )
                context.fill(leftCard, with: .color(c.accent.opacity(0.82)))

                let rightCard = Path(
                    roundedRect: CGRect(x: 61 * s, y: 41 * s, width: 19 * s, height: 17 * s),
                    cornerRadius: 4 * s
                )
                context.fill(rightCard, with: .color(Color(hex: 0x06B6D4).opacity(0.65)))

                let bar = Path(
                    roundedRect: CGRect(x: 40 * s, y: 63 * s, width: 40 * s, height: 5 * s),
                    cornerRadius: 2.5 * s
                )
                context.fill(bar, with: .color(c.borderStrong))

            case .trash:
                let lid = Path(
                    roundedRect: CGRect(x: 48 * s, y: 44 * s, width: 24 * s, height: 3.6 * s),
                    cornerRadius: 1.8 * s
                )
                context.fill(lid, with: .color(c.danger.opacity(0.82)))

                var bin = Path()
                bin.move(to: CGPoint(x: 51 * s, y: 49.5 * s))
                bin.addLine(to: CGPoint(x: 69 * s, y: 49.5 * s))
                bin.addLine(to: CGPoint(x: 67.4 * s, y: 65.5 * s))
                bin.addQuadCurve(
                    to: CGPoint(x: 64.7 * s, y: 67.1 * s),
                    control: CGPoint(x: 67 * s, y: 67.1 * s)
                )
                bin.addLine(to: CGPoint(x: 55.3 * s, y: 67.1 * s))
                bin.addQuadCurve(
                    to: CGPoint(x: 52.6 * s, y: 65.5 * s),
                    control: CGPoint(x: 53 * s, y: 67.1 * s)
                )
                bin.closeSubpath()
                context.fill(bin, with: .color(c.muted.opacity(0.5)))

            case .search:
                let lens = Path(
                    ellipseIn: CGRect(x: (57 - 9.5) * s, y: (53 - 9.5) * s, width: 19 * s, height: 19 * s)
                )
                context.fill(lens, with: .color(c.accent.opacity(0.15)))
                context.stroke(lens, with: .color(c.accent), style: StrokeStyle(lineWidth: 2.4 * s))

                var handle = Path()
                handle.move(to: CGPoint(x: 64 * s, y: 60 * s))
                handle.addLine(to: CGPoint(x: 71 * s, y: 67 * s))
                context.stroke(handle, with: .color(c.accent), style: StrokeStyle(lineWidth: 2.8 * s, lineCap: .round))
            }
        }
        .frame(width: size, height: size)
    }
}
