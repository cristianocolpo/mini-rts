import AppKit
import simd

struct GUIAtlas {
    static let atlasWidth: CGFloat = 1536
    static let atlasHeight: CGFloat = 1024
    static let image: NSImage? = {
        guard let url = GameAssets.bundle.url(forResource: "diadochi-gui-atlas", withExtension: "png") ??
                GameAssets.bundle.url(forResource: "diadochi-gui-atlas", withExtension: "png", subdirectory: "Assets/Generated/GUI") else {
            return nil
        }
        return NSImage(contentsOf: url)
    }()
    static let resourceIconImage: NSImage? = {
        guard let url = GameAssets.bundle.url(forResource: "diadochi-resource-icons", withExtension: "png") ??
                GameAssets.bundle.url(forResource: "diadochi-resource-icons", withExtension: "png", subdirectory: "Assets/Generated/GUI") else {
            return nil
        }
        return NSImage(contentsOf: url)
    }()
    static let unitIconImage = bundledImage(named: "diadochi-unit-icons")
    static let buildingIconImage = bundledImage(named: "diadochi-building-icons-v2")
    static let schoolIconImage = bundledImage(named: "diadochi-school-icon")
    static let marketIconImage = bundledImage(named: "diadochi-market-icon")
    static let diplomacyEnvoyImage = bundledImage(named: "diadochi-diplomacy-envoys")
    static let commandIconImage = bundledImage(named: "diadochi-command-icons")
    static let technologyCardImages = [
        bundledImage(named: "diadochi-technology-cards-foundations"),
        bundledImage(named: "diadochi-technology-cards-advances")
    ]

    static func bundledImage(named name: String) -> NSImage? {
        guard let url = GameAssets.bundle.url(forResource: name, withExtension: "png") ??
                GameAssets.bundle.url(forResource: name, withExtension: "png", subdirectory: "Assets/Generated/GUI") else {
            return nil
        }
        return NSImage(contentsOf: url)
    }

    enum Piece {
        case resourceBar
        case unitPanel
        case minimapFrame
        case parchmentPanel
        case cardFrame
        case cardFrameActive
        case commandButton
        case commandButtonActive
        case commandButtonDisabled
        case smallButton
        case roundButton
        case divider
        case factionRibbon(Int)
    }

    static func uv(_ x: Float, _ y: Float, _ w: Float, _ h: Float) -> SIMD4<Float> {
        SIMD4<Float>(x / Float(atlasWidth), y / Float(atlasHeight), w / Float(atlasWidth), h / Float(atlasHeight))
    }

    static func uvGrid(col: Int, row: Int, cols: Int, rows: Int, inset: Float = 0.002) -> SIMD4<Float> {
        let cellW = Float(atlasWidth) / Float(cols)
        let cellH = Float(atlasHeight) / Float(rows)
        let u0 = (Float(col) * cellW + inset) / Float(atlasWidth)
        let v0 = (Float(row) * cellH + inset) / Float(atlasHeight)
        let uW = (cellW - inset * 2) / Float(atlasWidth)
        let vH = (cellH - inset * 2) / Float(atlasHeight)
        return SIMD4<Float>(u0, v0, uW, vH)
    }

    static func draw(_ piece: Piece, in rect: NSRect, alpha: CGFloat = 1) {
        guard let image else {
            fallback(piece, in: rect, alpha: alpha)
            return
        }
        drawImage(image, in: rect, from: sourceRect(piece, image: image), alpha: alpha)
    }

    static func drawSliced(_ piece: Piece, in rect: NSRect, alpha: CGFloat = 1, cap: CGFloat = 18) {
        guard let image else {
            fallback(piece, in: rect, alpha: alpha)
            return
        }
        let source = sourceRect(piece, image: image)
        let dx = min(cap, rect.width * 0.48)
        let dy = min(cap, rect.height * 0.48)
        let sx = min(cap, source.width * 0.48)
        let sy = min(cap, source.height * 0.48)
        let sourceColumns = [
            (source.minX, sx),
            (source.minX + sx, max(0, source.width - sx * 2)),
            (source.maxX - sx, sx)
        ]
        let sourceRows = [
            (source.maxY - sy, sy),
            (source.minY + sy, max(0, source.height - sy * 2)),
            (source.minY, sy)
        ]
        let destColumns = [
            (rect.minX, dx),
            (rect.minX + dx, max(0, rect.width - dx * 2)),
            (rect.maxX - dx, dx)
        ]
        let destRows = [
            (rect.minY, dy),
            (rect.minY + dy, max(0, rect.height - dy * 2)),
            (rect.maxY - dy, dy)
        ]
        for row in 0..<3 {
            for column in 0..<3 where sourceColumns[column].1 > 0 && sourceRows[row].1 > 0 && destColumns[column].1 > 0 && destRows[row].1 > 0 {
                let from = NSRect(x: sourceColumns[column].0, y: sourceRows[row].0, width: sourceColumns[column].1, height: sourceRows[row].1)
                let to = NSRect(x: destColumns[column].0, y: destRows[row].0, width: destColumns[column].1, height: destRows[row].1)
                drawImage(image, in: to, from: from, alpha: alpha)
            }
        }
    }

    static func fillPanel(_ rect: NSRect, piece: Piece, alpha: CGFloat = 1) {
        drawSliced(piece, in: rect, alpha: alpha, cap: 26)
        NSColor.black.withAlphaComponent(0.34).setFill()
        NSBezierPath(roundedRect: rect.insetBy(dx: 4, dy: 4), xRadius: 6, yRadius: 6).fill()
    }

    static func drawCleanPanel(_ rect: NSRect, alpha: CGFloat = 1, accent: NSColor? = nil) {
        let color = accent ?? bronze
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        NSColor(white: 0.018, alpha: 0.94 * alpha).setFill()
        path.fill()

        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        let top = NSColor(red: 0.105, green: 0.095, blue: 0.080, alpha: 0.94 * alpha)
        let bottom = NSColor(red: 0.025, green: 0.028, blue: 0.031, alpha: 0.96 * alpha)
        NSGradient(starting: top, ending: bottom)?.draw(in: rect, angle: -90)
        NSColor.black.withAlphaComponent(0.20 * alpha).setFill()
        NSRect(x: rect.minX, y: rect.midY, width: rect.width, height: rect.height * 0.5).fill()
        NSGraphicsContext.restoreGraphicsState()

        color.withAlphaComponent(0.92 * alpha).setStroke()
        path.lineWidth = 1.35
        path.stroke()
        let inner = NSBezierPath(roundedRect: rect.insetBy(dx: 3.5, dy: 3.5), xRadius: 5, yRadius: 5)
        NSColor.white.withAlphaComponent(0.055 * alpha).setStroke()
        inner.lineWidth = 0.8
        inner.stroke()
        drawTopRule(in: rect, color: color, alpha: alpha)
        drawRivets(in: rect, color: color, alpha: alpha)
    }

    static func drawCleanSlot(_ rect: NSRect, active: Bool, enabled: Bool) {
        let opacity: CGFloat = enabled ? 1 : 0.44
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        let top = active ? NSColor(red: 0.18, green: 0.12, blue: 0.065, alpha: 0.96 * opacity) : NSColor(white: 0.095, alpha: 0.94 * opacity)
        let bottom = NSColor(white: active ? 0.038 : 0.028, alpha: 0.96 * opacity)
        NSGradient(starting: top, ending: bottom)?.draw(in: path, angle: -90)
        NSColor.black.withAlphaComponent(0.22 * opacity).setFill()
        NSBezierPath(roundedRect: rect.insetBy(dx: 4, dy: 4), xRadius: 4, yRadius: 4).fill()
        (active ? gold : bronze).withAlphaComponent(enabled ? 0.92 : 0.30).setStroke()
        path.lineWidth = active ? 1.7 : 1
        path.stroke()
        NSColor.white.withAlphaComponent(enabled ? 0.075 : 0.025).setStroke()
        let inner = NSBezierPath(roundedRect: rect.insetBy(dx: 3, dy: 3), xRadius: 4, yRadius: 4)
        inner.lineWidth = 0.7
        inner.stroke()
        if active {
            gold.withAlphaComponent(enabled ? 0.72 : 0.24).setFill()
            NSBezierPath(roundedRect: NSRect(x: rect.minX + 8, y: rect.minY + 2, width: max(0, rect.width - 16), height: 2), xRadius: 1, yRadius: 1).fill()
        }
    }

    static func drawCleanButton(_ rect: NSRect, active: Bool, enabled: Bool) {
        let opacity: CGFloat = enabled ? 1 : 0.40
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        let top = active ? NSColor(red: 0.34, green: 0.18, blue: 0.075, alpha: 0.96 * opacity) : NSColor(white: 0.13, alpha: 0.94 * opacity)
        let bottom = active ? NSColor(red: 0.12, green: 0.055, blue: 0.025, alpha: 0.96 * opacity) : NSColor(white: 0.038, alpha: 0.96 * opacity)
        NSGradient(starting: top, ending: bottom)?.draw(in: path, angle: -90)
        NSColor.white.withAlphaComponent(enabled ? 0.07 : 0.025).setStroke()
        let inner = NSBezierPath(roundedRect: rect.insetBy(dx: 2.5, dy: 2.5), xRadius: 4, yRadius: 4)
        inner.lineWidth = 0.7
        inner.stroke()
        (active ? gold : bronze).withAlphaComponent(enabled ? 0.88 : 0.28).setStroke()
        path.lineWidth = active ? 1.55 : 1
        path.stroke()
    }

    static func drawSectionTitle(_ title: String, in rect: NSRect, accent: NSColor? = nil) {
        let color = accent ?? bronze
        title.uppercased().draw(
            in: NSRect(x: rect.minX, y: rect.minY, width: min(112, rect.width), height: 16),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 9, weight: .bold),
                .foregroundColor: color.withAlphaComponent(0.96),
                .kern: 1.25
            ]
        )
        let lineStart = rect.minX + min(82, rect.width * 0.42)
        guard lineStart < rect.maxX else { return }
        let line = NSBezierPath()
        line.move(to: NSPoint(x: lineStart, y: rect.minY + 6))
        line.line(to: NSPoint(x: rect.maxX, y: rect.minY + 6))
        color.withAlphaComponent(0.34).setStroke()
        line.lineWidth = 0.8
        line.stroke()
    }

    static func drawCountBadge(_ text: String, in rect: NSRect, active: Bool) {
        let path = NSBezierPath(roundedRect: rect, xRadius: rect.height * 0.5, yRadius: rect.height * 0.5)
        (active ? gold : NSColor(white: 0.12, alpha: 1)).withAlphaComponent(0.96).setFill()
        path.fill()
        bronze.withAlphaComponent(0.9).setStroke()
        path.lineWidth = 1
        path.stroke()
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        text.draw(in: rect.insetBy(dx: 3, dy: 2), withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold),
            .foregroundColor: active ? NSColor(white: 0.10, alpha: 1) : NSColor(white: 0.92, alpha: 1),
            .paragraphStyle: paragraph
        ])
    }

    static func drawTopRule(in rect: NSRect, color: NSColor, alpha: CGFloat) {
        guard rect.width > 42, rect.height > 18 else { return }
        let rule = NSBezierPath()
        rule.move(to: NSPoint(x: rect.minX + 18, y: rect.minY + 3))
        rule.line(to: NSPoint(x: rect.maxX - 18, y: rect.minY + 3))
        color.withAlphaComponent(0.58 * alpha).setStroke()
        rule.lineWidth = 1
        rule.stroke()
    }

    static func drawRivets(in rect: NSRect, color: NSColor, alpha: CGFloat) {
        guard rect.width > 36, rect.height > 24 else { return }
        for x in [rect.minX + 8, rect.maxX - 11] {
            color.withAlphaComponent(0.74 * alpha).setFill()
            NSBezierPath(ovalIn: NSRect(x: x, y: rect.minY + 7, width: 3, height: 3)).fill()
        }
    }

    static func drawResourceIcon(_ kind: Int, in rect: NSRect, alpha: CGFloat = 1) {
        guard let image = resourceIconImage else {
            fallbackResourceIcon(kind, in: rect, alpha: alpha)
            return
        }
        let clamped = max(0, min(3, kind))
        let cellWidth = image.size.width / 4
        let source = NSRect(x: CGFloat(clamped) * cellWidth, y: 0, width: cellWidth, height: image.size.height)
        image.draw(
            in: rect,
            from: source,
            operation: .sourceOver,
            fraction: alpha,
            respectFlipped: true,
            hints: [.interpolation: NSImageInterpolation.high]
        )
    }

    static func drawUnitIcon(_ kind: Int, in rect: NSRect, alpha: CGFloat = 1) {
        drawAtlasIcon(unitIconImage, kind: kind, count: 4, in: rect, alpha: alpha)
    }

    static func drawBuildingIcon(_ kind: Int, in rect: NSRect, alpha: CGFloat = 1) {
        if kind == Renderer.marketKind, let image = marketIconImage {
            image.draw(in: rect, from: NSRect(origin: .zero, size: image.size), operation: .sourceOver,
                       fraction: alpha, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
            return
        }
        if kind == Renderer.schoolKind, let image = schoolIconImage {
            let source = NSRect(origin: .zero, size: image.size)
            image.draw(in: rect, from: source, operation: .sourceOver, fraction: alpha,
                       respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
            return
        }
        guard let image = buildingIconImage else { return }
        let clamped = max(0, min(9, kind))
        let cellWidth = image.size.width / 5
        let cellHeight = image.size.height / 2
        let column = clamped % 5
        let sourceRow = clamped < 5 ? 1 : 0
        let source = NSRect(x: CGFloat(column) * cellWidth, y: CGFloat(sourceRow) * cellHeight, width: cellWidth, height: cellHeight)
        image.draw(in: rect, from: source, operation: .sourceOver, fraction: alpha,
                   respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
    }

    static func drawDiplomacyEnvoy(_ faction: Int, in rect: NSRect, alpha: CGFloat = 1) {
        guard let image = diplomacyEnvoyImage else { return }
        let cellWidth = image.size.width / 4
        let column = max(0, min(3, faction))
        let source = NSRect(x: CGFloat(column) * cellWidth, y: 0, width: cellWidth, height: image.size.height)
        image.draw(in: rect, from: source, operation: .sourceOver, fraction: alpha,
                   respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
    }

    static func drawCommandIcon(_ command: Int, in rect: NSRect, alpha: CGFloat = 1) {
        drawAtlasIcon(commandIconImage, kind: command, count: 4, in: rect, alpha: alpha)
    }

    static func drawTechnologyCard(_ technology: Int, in rect: NSRect, alpha: CGFloat = 1) {
        let clamped = max(0, min(Renderer.technologies.count - 1, technology))
        let atlas = clamped / 6
        guard technologyCardImages.indices.contains(atlas), let image = technologyCardImages[atlas] else { return }
        let localTechnology = clamped % 6
        let cellWidth = image.size.width / 3
        let cellHeight = image.size.height / 2
        let column = localTechnology % 3
        let sourceRow = localTechnology < 3 ? 1 : 0
        let source = NSRect(
            x: CGFloat(column) * cellWidth,
            y: CGFloat(sourceRow) * cellHeight,
            width: cellWidth,
            height: cellHeight
        )
        image.draw(
            in: rect, from: source, operation: .sourceOver, fraction: alpha,
            respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high]
        )
    }

    static func technologyCardAspectRatio(_ technology: Int) -> CGFloat {
        let clamped = max(0, min(Renderer.technologies.count - 1, technology))
        let atlas = clamped / 6
        guard technologyCardImages.indices.contains(atlas),
              let image = technologyCardImages[atlas], image.size.height > 0 else { return 1 }
        let cellWidth = image.size.width / 3
        let cellHeight = image.size.height / 2
        return cellWidth / cellHeight
    }

    static func drawAtlasIcon(_ image: NSImage?, kind: Int, count: Int, in rect: NSRect, alpha: CGFloat) {
        guard let image else { return }
        let clamped = max(0, min(count - 1, kind))
        let cellWidth = image.size.width / CGFloat(count)
        let source = NSRect(x: CGFloat(clamped) * cellWidth, y: 0, width: cellWidth, height: image.size.height)
        image.draw(in: rect, from: source, operation: .sourceOver, fraction: alpha,
                   respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
    }

    static func drawImage(_ image: NSImage, in rect: NSRect, from source: NSRect, alpha: CGFloat) {
        image.draw(
            in: rect,
            from: source,
            operation: .sourceOver,
            fraction: alpha,
            respectFlipped: true,
            hints: [.interpolation: NSImageInterpolation.high]
        )
    }

    static func sourceRect(_ piece: Piece, image: NSImage) -> NSRect {
        let source: NSRect
        switch piece {
        case .resourceBar:
            source = topLeftRect(x: 62, y: 28, w: 1410, h: 112)
        case .unitPanel:
            source = topLeftRect(x: 370, y: 575, w: 640, h: 300)
        case .minimapFrame:
            source = topLeftRect(x: 24, y: 585, w: 310, h: 300)
        case .parchmentPanel:
            source = topLeftRect(x: 1020, y: 160, w: 440, h: 250)
        case .cardFrame:
            source = topLeftRect(x: 360, y: 150, w: 88, h: 108)
        case .cardFrameActive:
            source = topLeftRect(x: 700, y: 150, w: 88, h: 108)
        case .commandButton:
            source = topLeftRect(x: 1048, y: 790, w: 116, h: 66)
        case .commandButtonActive:
            source = topLeftRect(x: 1294, y: 790, w: 116, h: 66)
        case .commandButtonDisabled:
            source = topLeftRect(x: 1170, y: 790, w: 116, h: 66)
        case .smallButton:
            source = topLeftRect(x: 1062, y: 705, w: 112, h: 56)
        case .roundButton:
            source = topLeftRect(x: 1050, y: 455, w: 78, h: 78)
        case .divider:
            source = topLeftRect(x: 1035, y: 450, w: 450, h: 18)
        case .factionRibbon(let index):
            source = topLeftRect(x: 160 + CGFloat(max(0, min(5, index))) * 170, y: 905, w: 140, h: 88)
        }
        let scaleX = image.size.width / atlasWidth
        let scaleY = image.size.height / atlasHeight
        return NSRect(x: source.minX * scaleX, y: source.minY * scaleY, width: source.width * scaleX, height: source.height * scaleY)
    }

    static func topLeftRect(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat) -> NSRect {
        NSRect(x: x, y: atlasHeight - y - h, width: w, height: h)
    }

    static func fallback(_ piece: Piece, in rect: NSRect, alpha: CGFloat) {
        let path = NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7)
        switch piece {
        case .commandButtonActive, .cardFrameActive:
            NSColor(red: 0.28, green: 0.16, blue: 0.09, alpha: alpha).setFill()
        case .commandButtonDisabled:
            NSColor(white: 0.10, alpha: alpha * 0.5).setFill()
        case .parchmentPanel:
            NSColor(red: 0.54, green: 0.43, blue: 0.30, alpha: alpha).setFill()
        default:
            NSColor(white: 0.12, alpha: alpha).setFill()
        }
        path.fill()
        NSColor(red: 0.74, green: 0.54, blue: 0.22, alpha: alpha).setStroke()
        path.lineWidth = 1.2
        path.stroke()
    }

    static func fallbackResourceIcon(_ kind: Int, in rect: NSRect, alpha: CGFloat) {
        let colors = [
            NSColor(red: 0.74, green: 0.55, blue: 0.20, alpha: alpha),
            NSColor(red: 0.54, green: 0.30, blue: 0.14, alpha: alpha),
            NSColor(red: 0.55, green: 0.58, blue: 0.60, alpha: alpha),
            NSColor(red: 0.82, green: 0.72, blue: 0.42, alpha: alpha)
        ]
        colors[max(0, min(3, kind))].setFill()
        NSBezierPath(ovalIn: rect).fill()
    }

    static let bronze = NSColor(red: 0.68, green: 0.49, blue: 0.24, alpha: 1)
    static let gold = NSColor(red: 0.92, green: 0.70, blue: 0.28, alpha: 1)

    enum Panel: CaseIterable {
        case resourceBar
        case unitPanel
        case minimapBorder

        func uv() -> SIMD4<Float> {
            switch self {
            case .resourceBar:
                return GUIAtlas.uv(68, 42, 1400, 84)
            case .unitPanel:
                return GUIAtlas.uv(372, 590, 624, 268)
            case .minimapBorder:
                return GUIAtlas.uv(68, 590, 290, 268)
            }
        }
    }

    static func unitIconUV(_ kind: Int) -> SIMD4<Float> {
        let x: Float = 200 + Float(kind) * 310
        return GUIAtlas.uv(x, 178, 210, 190)
    }

    static func buildingIconUV(_ kind: Int) -> SIMD4<Float> {
        let x: Float = 110 + Float(kind) * 210
        return GUIAtlas.uv(x, 240, 160, 140)
    }

    static func commandButtonUV(_ command: Int) -> SIMD4<Float> {
        let row = command / 3
        let col = command % 3
        let x: Float = 820 + Float(col) * 180
        let y: Float = 600 + Float(row) * 110
        return GUIAtlas.uv(x, y, 160, 90)
    }

    static func resourceIconUV(_ kind: Int) -> SIMD4<Float> {
        let x: Float = 100 + Float(kind) * 110
        return GUIAtlas.uv(x, 400, 64, 64)
    }

    static func buttonSmallUV() -> SIMD4<Float> {
        GUIAtlas.uv(820, 820, 160, 44)
    }

    static func factionFlagUV(_ faction: Int) -> SIMD4<Float> {
        let x: Float = 80 + Float(faction) * 360
        return GUIAtlas.uv(x, 870, 300, 130)
    }
}

struct GUIInstance {
    var screenRect: SIMD4<Float>
    var atlasRect: SIMD4<Float>
    var tint: SIMD4<Float>
}
