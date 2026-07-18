import AppKit
import MetalKit
import simd

final class FPSGraphView: NSView {
    weak var stats: FPSStats?
    weak var profiler: FrameProfiler?
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        guard let stats else { return }
        NSColor.black.withAlphaComponent(0.62).setFill()
        bounds.fill()
        drawChart(rect: NSRect(x: 12, y: 20, width: bounds.width - 24, height: 82), title: String(format: "Global   min %.0f   max %.0f   avg %.0f", stats.globalMin, stats.globalMax, stats.globalAvg), min: stats.globalMin, max: stats.globalMax, avg: stats.globalAvg, samples: [])
        drawChart(rect: NSRect(x: 12, y: 122, width: bounds.width - 24, height: 82), title: String(format: "Last 10s  min %.0f   max %.0f   avg %.0f", stats.recentMin, stats.recentMax, stats.recentAvg), min: stats.recentMin, max: stats.recentMax, avg: stats.recentAvg, samples: stats.samples.map { $0.fps })
        drawProfiler(rect: NSRect(x: 12, y: 226, width: bounds.width - 24, height: bounds.height - 238))
    }
    func drawChart(rect: NSRect, title: String, min: Float, max: Float, avg: Float, samples: [Float]) {
        NSColor.white.setStroke()
        NSBezierPath(rect: rect).stroke()
        title.draw(at: NSPoint(x: rect.minX, y: rect.minY - 16), withAttributes: textStyle(.white))
        let top = Swift.max(max, 90)
        drawLevel(rect: rect, value: max, top: top, color: .systemRed)
        drawLevel(rect: rect, value: avg, top: top, color: .systemYellow)
        drawLevel(rect: rect, value: min, top: top, color: .systemGreen)
        guard samples.count > 1 else { return }
        let path = NSBezierPath()
        for i in samples.indices {
            let x = rect.minX + CGFloat(i) / CGFloat(samples.count - 1) * rect.width
            let y = rect.maxY - CGFloat(Swift.min(samples[i], top) / top) * rect.height
            if i == 0 {
                path.move(to: NSPoint(x: x, y: y))
            } else {
                path.line(to: NSPoint(x: x, y: y))
            }
        }
        NSColor.systemCyan.setStroke()
        path.lineWidth = 2
        path.stroke()
    }
    func drawLevel(rect: NSRect, value: Float, top: Float, color: NSColor) {
        let y = rect.maxY - CGFloat(Swift.min(value, top) / top) * rect.height
        let path = NSBezierPath()
        path.move(to: NSPoint(x: rect.minX, y: y))
        path.line(to: NSPoint(x: rect.maxX, y: y))
        color.withAlphaComponent(0.7).setStroke(); path.stroke()
    }
    func drawProfiler(rect: NSRect) {
        guard let profiler else { return }
        let rows = profiler.rows()
        guard !rows.isEmpty else { return }
        NSColor.white.withAlphaComponent(0.8).setStroke()
        NSBezierPath(rect: rect).stroke()
        "CPU ms        last    avg    max".draw(at: NSPoint(x: rect.minX + 6, y: rect.minY + 6), withAttributes: textStyle(.white))
        for (index, row) in rows.prefix(11).enumerated() {
            let name = row.name.padding(toLength: 11, withPad: " ", startingAt: 0)
            let text = String(format: "%@ %5.2f  %5.2f  %5.2f", name, row.lastMs, row.avgMs, row.maxMs)
            let color = row.lastMs > 2.0 ? NSColor.systemYellow : NSColor(white: 0.82, alpha: 1)
            text.draw(at: NSPoint(x: rect.minX + 6, y: rect.minY + 24 + CGFloat(index) * 13), withAttributes: textStyle(color))
        }
    }
    func textStyle(_ color: NSColor) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular), .foregroundColor: color]
    }
}
final class CommandTooltipView: NSView {
    var text = "" { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        GUIAtlas.drawCleanPanel(bounds, alpha: 0.98, accent: GUIAtlas.gold)
        GUIAtlas.gold.withAlphaComponent(0.82).setFill()
        NSBezierPath(roundedRect: NSRect(x: 5, y: 9, width: 3, height: bounds.height - 18), xRadius: 1.5, yRadius: 1.5).fill()
        let titleEnd = text.firstIndex(of: "\n") ?? text.endIndex
        String(text[..<titleEnd]).draw(in: NSRect(x: 15, y: 9, width: bounds.width - 27, height: 20), withAttributes: style(12, .bold, GUIAtlas.gold))
        if titleEnd < text.endIndex {
            let body = String(text[text.index(after: titleEnd)...])
            body.draw(in: NSRect(x: 15, y: 31, width: bounds.width - 27, height: bounds.height - 40), withAttributes: style(10, .regular, NSColor(white: 0.82, alpha: 1)))
        }
    }
    func style(_ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]
    }
}
final class UnitSummaryView: NSView {
    weak var renderer: Renderer?
    let hoverTip = CommandTooltipView(frame: NSRect(x: 0, y: 0, width: 286, height: 92))
    var hoverWork: DispatchWorkItem?
    var hoveredTipKey = -2
    override var isFlipped: Bool { true }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        hoverTip.isHidden = true
        addSubview(hoverTip)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways], owner: self))
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let renderer else { return }
        let factionColor = Renderer.nsColor(renderer.playerFactionProfile.banner)
        GUIAtlas.drawCleanPanel(bounds, alpha: 0.97, accent: factionColor)
        if renderer.selectedBuildingIndex() != nil {
            drawSelectedBuildingHUD()
            return
        }
        GUIAtlas.drawSectionTitle("Armata", in: NSRect(x: cardAreaRect().minX, y: innerRect().minY + 1, width: cardAreaRect().width, height: 16), accent: factionColor)
        GUIAtlas.drawSectionTitle("Ordini", in: NSRect(x: commandAreaRect().minX, y: innerRect().minY + 1, width: commandAreaRect().width, height: 16), accent: factionColor)
        let unitKinds = visibleUnitKinds()
        for kind in unitKinds {
            drawCard(kind: kind, rect: cardRect(kind, in: unitKinds))
        }
        for command in 0..<Renderer.commandCount {
            drawCommand(command, rect: commandRect(command))
        }
    }
    func drawSelectedBuildingHUD() {
        drawBuildingPanel(rect: buildingInfoRect())
        let producibleKinds = visibleUnitKinds()
        for kind in producibleKinds {
            drawCard(kind: kind, rect: productionCardRect(kind, in: producibleKinds))
        }
        drawQueuePanel(rect: queuePanelRect())
    }
    func tooltipText(for command: Int) -> String {
        guard let renderer else { return "" }
        if let kind = renderer.buildKind(for: command) {
            let reason = renderer.buildCommandReason(kind)
            let status = reason.isEmpty ? "Pronto per la costruzione" : reason.capitalized
            return "Costruisci \(Renderer.buildingNames[kind])\n\(buildingDescription(kind))\n\(renderer.buildingCostText(kind)) · \(status)"
        }
        return commandToolTip(command)
    }
    func buildingDescription(_ kind: Int) -> String {
        switch kind {
        case Renderer.fieldKind: return "+2 grano/sec per worker e livello"
        case Renderer.livestockKind: return "+3 grano/sec per worker e livello"
        case Renderer.palisadeKind: return "Trascina per disegnare una palizzata; convertibile in mura"
        case Renderer.wallKind: return "Trascina per disegnare una cinta muraria in pietra"
        case Renderer.mineKind: return "+2 argento/sec per livello"
        case Renderer.depotKind: return "+25% alle risorse consegnate"
        case Renderer.portKind: return "+1 grano e argento/sec; richiede la costa"
        case Renderer.schoolKind: return "Ricerca tecnologie e miglioramenti della civiltà"
        default: return "Edificio \(Renderer.buildingNames[kind])"
        }
    }
    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let key: Int
        let text: String
        let targetRect: NSRect
        if renderer?.selectedBuildingIndex() != nil, buildingInfoRect().contains(point), let renderer {
            key = -1
            text = "\(renderer.selectedBuildingTitleText())\n\(renderer.selectedBuildingHealthText())   \(renderer.selectedBuildingCombatText())\n\(renderer.selectedBuildingGarrisonText())"
            targetRect = buildingInfoRect()
        } else if let command = (0..<Renderer.commandCount).first(where: { commandRect($0).contains(point) }) {
            key = command
            text = tooltipText(for: command)
            targetRect = commandRect(command)
        } else {
            hideHoverTip()
            return
        }
        guard key != hoveredTipKey else { return }
        hideHoverTip()
        hoveredTipKey = key
        let work = DispatchWorkItem { [weak self] in self?.showHoverTip(text, from: targetRect) }
        hoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.10, execute: work)
    }
    override func mouseExited(with event: NSEvent) { hideHoverTip() }
    func showHoverTip(_ text: String, from targetRect: NSRect) {
        hoverTip.text = text
        let tipW = hoverTip.frame.width
        let tipH = hoverTip.frame.height
        let x = max(bounds.minX + 4, min(bounds.maxX - tipW - 4, targetRect.midX - tipW * 0.5))
        let aboveY = targetRect.minY - tipH - 6
        let y = max(bounds.minY, aboveY)
        let startFrame = NSRect(x: x, y: y + 12, width: tipW, height: max(1, tipH - 12))
        let endFrame = NSRect(x: x, y: y, width: tipW, height: tipH)
        hoverTip.alphaValue = 0
        hoverTip.frame = startFrame
        hoverTip.isHidden = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            hoverTip.animator().alphaValue = 1
            hoverTip.animator().frame = endFrame
        }
    }
    func hideHoverTip() {
        hoverWork?.cancel()
        hoverWork = nil
        hoveredTipKey = -2
        hoverTip.isHidden = true
    }
    func commandToolTip(_ command: Int) -> String {
        switch command {
        case Renderer.commandStop:
            return "Stop\nInterrompe l'ordine. L'unità può reagire e inseguire nemici vicini."
        case Renderer.commandHold:
            return "Tieni posizione\nNon si sposta e attacca soltanto i bersagli già a portata."
        case Renderer.commandAttackMove:
            return "Attacca\nClicca una destinazione: le unità combattono i nemici incontrati lungo il tragitto."
        case Renderer.commandPatrol:
            return "Pattuglia\nClicca una destinazione: le unità percorrono avanti e indietro il tragitto."
        default:
            return ""
        }
    }
    func innerRect() -> NSRect {
        bounds.insetBy(dx: 12, dy: 12)
    }
    func unitContentRect() -> NSRect {
        let inner = innerRect()
        return NSRect(x: inner.minX, y: inner.minY + 20, width: inner.width, height: max(0, inner.height - 20))
    }
    func commandAreaWidth() -> CGFloat {
        let inner = unitContentRect()
        return min(188, inner.width * 0.30)
    }
    func cardAreaRect() -> NSRect {
        let inner = unitContentRect()
        return NSRect(x: inner.minX, y: inner.minY, width: inner.width - commandAreaWidth() - 10, height: inner.height)
    }
    func commandAreaRect() -> NSRect {
        let inner = unitContentRect()
        let w = commandAreaWidth()
        return NSRect(x: inner.maxX - w, y: inner.minY, width: w, height: inner.height)
    }
    func buildingInfoRect() -> NSRect {
        let inner = innerRect()
        let width = min(max(300, inner.width * 0.26), inner.width * 0.32)
        return NSRect(x: inner.minX, y: inner.minY, width: width, height: inner.height)
    }
    func queuePanelRect() -> NSRect {
        let inner = innerRect()
        let width = min(max(230, inner.width * 0.18), inner.width * 0.23)
        return NSRect(x: inner.maxX - width, y: inner.minY, width: width, height: inner.height)
    }
    func productionAreaRect() -> NSRect {
        let inner = innerRect()
        let left = buildingInfoRect().maxX + 10
        let right = queuePanelRect().minX - 10
        return NSRect(x: left, y: inner.minY, width: max(80, right - left), height: inner.height)
    }
    func visibleUnitKinds() -> [Int] {
        guard let renderer else { return [] }
        if renderer.selectedBuildingIndex() != nil {
            return (0..<Renderer.unitTypeCount).filter(renderer.selectedBuildingCanProduce)
        }
        return (0..<Renderer.unitTypeCount).filter { renderer.unitCount(kind: $0) > 0 }
    }
    func cardRect(_ kind: Int, in kinds: [Int]) -> NSRect {
        let gap: CGFloat = 10
        let area = cardAreaRect()
        let w = (area.width - gap * CGFloat(Renderer.unitTypeCount - 1)) / CGFloat(Renderer.unitTypeCount)
        let index = kinds.firstIndex(of: kind) ?? 0
        return NSRect(x: area.minX + CGFloat(index) * (w + gap), y: area.minY, width: w, height: area.height)
    }
    func productionCardRect(_ kind: Int, in kinds: [Int]) -> NSRect {
        let gap: CGFloat = 10
        let area = productionAreaRect()
        let w = max(52, (area.width - gap * CGFloat(kinds.count - 1)) / CGFloat(kinds.count))
        let index = kinds.firstIndex(of: kind) ?? 0
        return NSRect(x: area.minX + CGFloat(index) * (w + gap), y: area.minY, width: w, height: area.height)
    }
    func commandRect(_ command: Int) -> NSRect {
        let gap: CGFloat = 6
        let columns = 4
        let area = commandAreaRect()
        let w = (area.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        let rows = ceil(CGFloat(Renderer.commandCount) / CGFloat(columns))
        let h = (area.height - gap * (rows - 1)) / rows
        let col = command % columns
        let row = command / columns
        return NSRect(x: area.minX + CGFloat(col) * (w + gap), y: area.minY + CGFloat(row) * (h + gap), width: w, height: h)
    }
    func ejectButtonRect(in rect: NSRect) -> NSRect {
        NSRect(x: rect.maxX - 72, y: rect.maxY - 27, width: 64, height: 20)
    }
    func upgradeButtonRect(in rect: NSRect) -> NSRect {
        let eject = ejectButtonRect(in: rect)
        return NSRect(x: rect.minX + 8, y: eject.minY, width: max(80, eject.minX - rect.minX - 16), height: 20)
    }
    func cancelQueueButtonRect(in rect: NSRect) -> NSRect {
        NSRect(x: rect.maxX - 82, y: rect.maxY - 27, width: 74, height: 20)
    }
    func queueSlotRect(_ slot: Int, in rect: NSRect) -> NSRect {
        let gap: CGFloat = 5
        let size = min(36, (rect.width - 16 - gap * CGFloat(Renderer.productionQueueLimit - 1)) / CGFloat(Renderer.productionQueueLimit))
        return NSRect(x: rect.minX + 8 + CGFloat(slot) * (size + gap), y: rect.minY + 28, width: size, height: size)
    }
    func unitUpgradeButtonRect(in rect: NSRect) -> NSRect {
        NSRect(x: rect.minX + 8, y: rect.maxY - 28, width: max(44, rect.width - 16), height: 20)
    }
    func drawCard(kind: Int, rect: NSRect) {
        guard let renderer else { return }
        let selected = renderer.selectedCount(kind: kind) > 0
        let producing = renderer.selectedBuildingName() != nil
        let canProduce = !producing || renderer.selectedBuildingCanQueue(kind)
        let active = selected || (producing && canProduce)
        GUIAtlas.drawCleanSlot(rect, active: active, enabled: canProduce)
        renderer.unitCardColor(kind).withAlphaComponent(canProduce ? 0.78 : 0.24).setFill()
        NSBezierPath(roundedRect: NSRect(x: rect.minX + 4, y: rect.minY + 8, width: 3, height: rect.height - 16), xRadius: 1.5, yRadius: 1.5).fill()
        let iconSize = min(78, rect.width * 0.38, rect.height - 80)
        let iconRect = NSRect(x: rect.minX + 10, y: rect.minY + 12, width: iconSize, height: iconSize)
        NSColor.black.withAlphaComponent(0.30).setFill()
        NSBezierPath(roundedRect: iconRect.insetBy(dx: -2, dy: -2), xRadius: 5, yRadius: 5).fill()
        GUIAtlas.drawUnitIcon(kind, in: iconRect, alpha: canProduce ? 1 : 0.35)
        let textX = rect.minX + iconSize + 18
        let titleColor = NSColor.white.withAlphaComponent(canProduce ? 1 : 0.45)
        renderer.unitName(kind).draw(in: NSRect(x: textX, y: rect.minY + 14, width: max(40, rect.maxX - textX - 42), height: 20), withAttributes: textStyle(titleColor, 14, .semibold))
        GUIAtlas.drawCountBadge("\(renderer.unitCount(kind: kind))", in: NSRect(x: rect.maxX - 37, y: rect.minY + 10, width: 27, height: 22), active: selected)
        if renderer.selectedBuildingName() != nil {
            drawCostIcons(Renderer.unitCost[kind], at: NSPoint(x: textX, y: rect.minY + 44), alpha: canProduce ? 1 : 0.45)
            renderer.selectedBuildingProduceReason(kind).draw(in: NSRect(x: textX, y: rect.minY + 66, width: max(40, rect.maxX - textX - 10), height: 34), withAttributes: textStyle(NSColor(white: 0.75, alpha: canProduce ? 1 : 0.45), 11, .regular))
            if renderer.selectedBuildingCanProduce(kind) {
                renderer.selectedBuildingUnitUpgradeText(kind).draw(in: NSRect(x: rect.minX + 10, y: rect.maxY - 54, width: rect.width - 20, height: 16), withAttributes: textStyle(NSColor(white: 0.76, alpha: 1), 10, .regular))
                drawButton(renderer.unitUpgradeButtonText(kind), rect: unitUpgradeButtonRect(in: rect), enabled: renderer.selectedBuildingCanUpgradeUnit(kind))
            }
        } else {
            let status = "sel \(renderer.selectedCount(kind: kind))  \(renderer.unitLevelText(kind))"
            status.draw(in: NSRect(x: textX, y: rect.minY + 43, width: max(40, rect.maxX - textX - 10), height: 24), withAttributes: textStyle(NSColor(white: 0.73, alpha: 1), 11, .medium))
        }
    }
    func drawCommand(_ command: Int, rect: NSRect) {
        guard let renderer else { return }
        let enabled = renderer.commandIsEnabled(command)
        let active = renderer.commandIsHighlighted(command)
        GUIAtlas.drawCleanButton(rect, active: active, enabled: enabled)
        let iconSize = min(rect.width - 10, rect.height - 8)
        let iconRect = NSRect(x: rect.midX - iconSize / 2, y: rect.midY - iconSize / 2, width: iconSize, height: iconSize)
        if let kind = renderer.buildKind(for: command) {
            GUIAtlas.drawBuildingIcon(kind, in: iconRect, alpha: enabled ? 1 : 0.35)
            return
        }
        GUIAtlas.drawCommandIcon(command, in: iconRect, alpha: enabled ? 1 : 0.35)
    }
    func drawBuildingPanel(rect: NSRect) {
        guard let renderer, let index = renderer.selectedBuildingIndex() else { return }
        let factionColor = Renderer.nsColor(renderer.playerFactionProfile.banner)
        GUIAtlas.drawCleanPanel(rect, alpha: 0.96, accent: factionColor)
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        factionColor.withAlphaComponent(0.82).setStroke()
        path.lineWidth = 1.5
        path.stroke()
        let kind = renderer.buildings[index].kind
        let iconRect = NSRect(x: rect.minX + 10, y: rect.minY + 10, width: 92, height: 92)
        GUIAtlas.drawCleanSlot(iconRect, active: true, enabled: true)
        GUIAtlas.drawBuildingIcon(kind, in: iconRect.insetBy(dx: 4, dy: 4))
        renderer.selectedBuildingTitleText().draw(at: NSPoint(x: rect.minX + 112, y: rect.minY + 13), withAttributes: textStyle(.white, 16, .bold))
        renderer.selectedBuildingHealthText().draw(at: NSPoint(x: rect.minX + 112, y: rect.minY + 39), withAttributes: textStyle(NSColor(white: 0.84, alpha: 1), 12, .regular))
        drawHealthBar(rect: NSRect(x: rect.minX + 112, y: rect.minY + 61, width: rect.width - 126, height: 8), value: renderer.buildings[index].health)
        renderer.selectedBuildingCombatText().draw(at: NSPoint(x: rect.minX + 112, y: rect.minY + 79), withAttributes: textStyle(NSColor(white: 0.82, alpha: 1), 11, .regular))
        renderer.selectedBuildingGarrisonText().draw(at: NSPoint(x: rect.minX + 10, y: rect.minY + 112), withAttributes: textStyle(NSColor(white: 0.82, alpha: 1), 11, .regular))
        renderer.selectedBuildingUpgradeTitleText().draw(at: NSPoint(x: rect.minX + 10, y: rect.maxY - 55), withAttributes: textStyle(NSColor(white: 0.78, alpha: 1), 10, .regular))
        drawCostIcons(renderer.selectedBuildingUpgradeCost(), at: NSPoint(x: rect.minX + 100, y: rect.maxY - 53), alpha: renderer.selectedBuildingCanUpgrade() ? 1 : 0.45)
        renderer.selectedBuildingUpgradeReasonText().draw(at: NSPoint(x: rect.minX + 10, y: rect.maxY - 39), withAttributes: textStyle(NSColor(white: 0.70, alpha: 1), 9, .regular))
        drawButton(renderer.selectedBuildingUpgradeButtonText(), rect: upgradeButtonRect(in: rect), enabled: renderer.selectedBuildingCanUpgrade())
        drawEjectButton(rect: ejectButtonRect(in: rect), enabled: renderer.selectedBuildingHasGarrison())
    }
    func drawCostIcons(_ cost: [Int], at point: NSPoint, alpha: CGFloat) {
        var x = point.x
        for kind in 0..<Renderer.resourceTypeCount where cost[kind] > 0 {
            GUIAtlas.drawResourceIcon(kind, in: NSRect(x: x, y: point.y - 3, width: 16, height: 16), alpha: alpha)
            "\(cost[kind])".draw(at: NSPoint(x: x + 18, y: point.y - 2), withAttributes: textStyle(NSColor(white: 0.82, alpha: alpha), 10, .semibold))
            x += CGFloat(34 + String(cost[kind]).count * 6)
        }
    }
    func drawCostIcons(_ cost: [Int], in rect: NSRect, alpha: CGFloat) {
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: rect).addClip()
        let entries = (0..<Renderer.resourceTypeCount).filter { cost[$0] > 0 }
        let widths = entries.map { CGFloat(16 + String(cost[$0]).count * 5) }
        let total = widths.reduce(0, +) + CGFloat(max(0, entries.count - 1)) * 5
        var x = rect.minX + max(0, (rect.width - total) / 2)
        for (entry, width) in zip(entries, widths) {
            GUIAtlas.drawResourceIcon(entry, in: NSRect(x: x, y: rect.minY - 1, width: 12, height: 12), alpha: alpha)
            "\(cost[entry])".draw(at: NSPoint(x: x + 13, y: rect.minY - 1), withAttributes: textStyle(NSColor(white: 0.82, alpha: alpha), 8, .semibold))
            x += width + 5
        }
        NSGraphicsContext.restoreGraphicsState()
    }
    func drawHealthBar(rect: NSRect, value: Float) {
        let path = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
        NSColor.black.withAlphaComponent(0.78).setFill()
        path.fill()
        let clamped = CGFloat(max(0, min(1, value)))
        let fillRect = NSRect(x: rect.minX + 1, y: rect.minY + 1, width: max(0, (rect.width - 2) * clamped), height: max(0, rect.height - 2))
        let healthColor: NSColor = clamped > 0.55 ? .systemGreen : (clamped > 0.25 ? .systemOrange : .systemRed)
        if fillRect.width > 0 {
            NSGradient(starting: healthColor.withAlphaComponent(0.95), ending: healthColor.blended(withFraction: 0.42, of: .black) ?? healthColor)?.draw(in: NSBezierPath(roundedRect: fillRect, xRadius: 2, yRadius: 2), angle: 0)
        }
        GUIAtlas.bronze.withAlphaComponent(0.48).setStroke()
        path.lineWidth = 0.8
        path.stroke()
    }
    func drawQueuePanel(rect: NSRect) {
        guard let renderer else { return }
        let factionColor = Renderer.nsColor(renderer.playerFactionProfile.banner)
        GUIAtlas.drawCleanPanel(rect, alpha: 0.96, accent: factionColor)
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        factionColor.withAlphaComponent(0.82).setStroke()
        path.lineWidth = 1.5
        path.stroke()
        GUIAtlas.drawSectionTitle("Coda di produzione", in: NSRect(x: rect.minX + 10, y: rect.minY + 8, width: rect.width - 20, height: 16), accent: factionColor)
        let queue = renderer.selectedBuildingQueueKinds()
        for slot in 0..<Renderer.productionQueueLimit {
            let slotRect = queueSlotRect(slot, in: rect)
            NSColor(white: 0.07, alpha: 1).setFill()
            NSBezierPath(roundedRect: slotRect, xRadius: 4, yRadius: 4).fill()
            (slot < queue.count ? GUIAtlas.gold : GUIAtlas.bronze).withAlphaComponent(slot < queue.count ? 0.9 : 0.35).setStroke()
            NSBezierPath(roundedRect: slotRect, xRadius: 4, yRadius: 4).stroke()
            if slot < queue.count {
                GUIAtlas.drawUnitIcon(queue[slot], in: slotRect.insetBy(dx: 2, dy: 2))
            }
        }
        renderer.selectedBuildingQueueText().draw(in: NSRect(x: rect.minX + 10, y: rect.minY + 72, width: rect.width - 20, height: 18), withAttributes: textStyle(NSColor(white: 0.82, alpha: 1), 10, .regular))
        drawButton("Cancella", rect: cancelQueueButtonRect(in: rect), enabled: !queue.isEmpty)
    }
    func drawEjectButton(rect: NSRect, enabled: Bool) {
        drawButton("Esci", rect: rect, enabled: enabled)
    }
    func drawButton(_ title: String, rect: NSRect, enabled: Bool) {
        GUIAtlas.drawCleanButton(rect, active: false, enabled: enabled)
        title.draw(in: rect.insetBy(dx: 4, dy: 2), withAttributes: centeredStyle(NSColor.white.withAlphaComponent(enabled ? 1 : 0.35), 10, .semibold))
    }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if renderer?.selectedBuildingIndex() != nil {
            let info = buildingInfoRect()
            if ejectButtonRect(in: info).contains(point) {
                renderer?.ejectSelectedBuildingGarrison()
                needsDisplay = true
                return
            }
            if upgradeButtonRect(in: info).contains(point) {
                renderer?.upgradeSelectedBuilding()
                needsDisplay = true
                return
            }
            if cancelQueueButtonRect(in: queuePanelRect()).contains(point) {
                renderer?.cancelSelectedBuildingQueue()
                needsDisplay = true
                return
            }
            let producibleKinds = visibleUnitKinds()
            for kind in producibleKinds where productionCardRect(kind, in: producibleKinds).contains(point) {
                if unitUpgradeButtonRect(in: productionCardRect(kind, in: producibleKinds)).contains(point) {
                    renderer?.upgradeUnit(kind: kind)
                    needsDisplay = true
                    return
                }
                if renderer?.selectedBuildingCanQueue(kind) == true { renderer?.produceUnit(kind: kind) }
                needsDisplay = true
                return
            }
            return
        }
        if renderer?.selectedBuildingIndex() == nil {
            for command in 0..<Renderer.commandCount where commandRect(command).contains(point) {
                renderer?.useCommand(command)
                needsDisplay = true
                return
            }
        }
        let unitKinds = visibleUnitKinds()
        for kind in unitKinds where cardRect(kind, in: unitKinds).contains(point) {
            renderer?.selectUnitType(kind)
            needsDisplay = true
            break
        }
    }
    func textStyle(_ color: NSColor, _ size: CGFloat, _ weight: NSFont.Weight) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]
    }
    func centeredStyle(_ color: NSColor, _ size: CGFloat, _ weight: NSFont.Weight) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        return [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: style]
    }
}
final class MiniMapView: NSView {
    weak var renderer: Renderer?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(point) ? self : nil
    }
    override func mouseDown(with event: NSEvent) {
        handleClick(at: convert(event.locationInWindow, from: nil))
    }
    override func mouseDragged(with event: NSEvent) {
        handleClick(at: convert(event.locationInWindow, from: nil))
    }

    func handleClick(at point: NSPoint) {
        let (wx, wz) = MiniMapView.minimapToWorld(point: point, bounds: bounds)
        renderer?.cameraCenter = SIMD3<Float>(wx, 0, wz)
        renderer?.cameraChangedThisFrame = true
    }

    static func minimapToWorld(point: NSPoint, bounds: NSRect) -> (Float, Float) {
        guard bounds.width > 0, bounds.height > 0 else { return (0, 0) }
        let wx = -Renderer.terrainHalf + Float(point.x / bounds.width) * Renderer.terrainHalf * 2
        let wz = Renderer.terrainHalf - Float(point.y / bounds.height) * Renderer.terrainHalf * 2
        return (wx, wz)
    }

    override func draw(_ dirtyRect: NSRect) {
        let outer = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), xRadius: 5, yRadius: 5)
        NSColor.black.withAlphaComponent(0.68).setStroke()
        outer.lineWidth = 3
        outer.stroke()
        GUIAtlas.gold.withAlphaComponent(0.72).setStroke()
        outer.lineWidth = 1
        outer.stroke()

        let inner = NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 4), xRadius: 3, yRadius: 3)
        NSColor.white.withAlphaComponent(0.18).setStroke()
        inner.lineWidth = 0.7
        inner.stroke()

        let titleRect = NSRect(x: 9, y: 8, width: 58, height: 18)
        GUIAtlas.drawCleanButton(titleRect, active: false, enabled: true)
        "MAPPA".draw(in: titleRect.insetBy(dx: 5, dy: 3), withAttributes: [
            .font: NSFont.systemFont(ofSize: 8, weight: .bold),
            .foregroundColor: GUIAtlas.gold,
            .kern: 1.1
        ])
    }
}
final class WorldLabelView: NSView {
    weak var renderer: Renderer?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        guard let renderer, bounds.width > 1, bounds.height > 1 else { return }
        let viewProjection = renderer.viewProjection(aspect: Float(bounds.width / bounds.height))
        let attrs = textStyle(.white)
        for resource in renderer.resourceNodes {
            let point = labelPoint(for: resource.position, height: Renderer.resourceVisualHeight(resource.style) + 0.45, viewProjection: viewProjection)
            let border = resource.amount == 0 ? NSColor(white: 0.45, alpha: 1) : Renderer.resourceNSColor(resource.kind)
            let name = resource.style == Renderer.resourceFishShoal ? "pesci" : Renderer.resourceNames[resource.kind]
            drawLabel("\(name) \(resource.amount)", at: point, border: border, attrs: attrs)
        }
        if renderer.mapEditorEnabled { drawEditorHelp(renderer) }
        if renderer.pendingGarrisonBuilding >= 0, renderer.buildings.indices.contains(renderer.pendingGarrisonBuilding) {
            let building = renderer.buildings[renderer.pendingGarrisonBuilding]
            guard building.health > 0 else { return }
            let point = labelPoint(for: building.position, height: Renderer.buildingHeight + 0.8, viewProjection: viewProjection)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: .bold),
                .foregroundColor: NSColor(red: 0.3, green: 0.7, blue: 1, alpha: 1)
            ]
            drawLabel("Entra (clicca per confermare)", at: point, border: NSColor.systemCyan, attrs: attrs)
        }
    }
    func drawEditorHelp(_ renderer: Renderer) {
        let terrain = "Editor mappa  |  \(renderer.mapBrushName())  r\(renderer.mapBrushRadius)  |  1 Acqua  2 Alza  3 Giu  4 Rocce  5 Gomma"
        let resources = "6 Campo  7 Foresta  8 Pietra  9 Argento  0 Allevamento  O Frutteto  P Pesci  |  [ ] raggio  M esci"
        let attrs = textStyle(.white)
        let width = max(
            terrain.size(withAttributes: attrs).width,
            resources.size(withAttributes: attrs).width
        )
        let rect = NSRect(x: 16, y: bounds.height - 106, width: width + 18, height: 48)
        NSColor.black.withAlphaComponent(0.70).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
        NSColor.systemYellow.setStroke()
        NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).stroke()
        terrain.draw(at: NSPoint(x: rect.minX + 9, y: rect.minY + 26), withAttributes: attrs)
        resources.draw(at: NSPoint(x: rect.minX + 9, y: rect.minY + 7), withAttributes: attrs)
    }
    func labelPoint(for position: SIMD3<Float>, height: Float, viewProjection: simd_float4x4) -> NSPoint {
        let p = position + SIMD3<Float>(0, height, 0)
        let clip = viewProjection * SIMD4<Float>(p.x, p.y, p.z, 1)
        let x = CGFloat((clip.x / clip.w + 1) * 0.5) * bounds.width
        let y = CGFloat((clip.y / clip.w + 1) * 0.5) * bounds.height
        return NSPoint(x: x, y: y)
    }
    @discardableResult
    func drawLabel(_ text: String, at point: NSPoint, border: NSColor, attrs: [NSAttributedString.Key: Any]) -> Bool {
        guard bounds.insetBy(dx: -120, dy: -80).contains(point) else { return false }
        let size = text.size(withAttributes: attrs)
        let rect = NSRect(x: point.x - size.width / 2 - 6, y: point.y + 8, width: size.width + 12, height: size.height + 6)
        NSColor.black.withAlphaComponent(0.62).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
        border.setStroke()
        NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).stroke()
        text.draw(at: NSPoint(x: rect.minX + 6, y: rect.minY + 3), withAttributes: attrs)
        return true
    }
    func textStyle(_ color: NSColor) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: color]
    }
}
final class ResourceBarView: NSView {
    weak var renderer: Renderer?
    var idleButtonRect: NSRect = .zero
    var idleButtonHovered = false
    override var isFlipped: Bool { true }
    override func resetCursorRects() {
        if !idleButtonRect.isEmpty { addCursorRect(idleButtonRect, cursor: .pointingHand) }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow], owner: self))
    }
    override func mouseMoved(with event: NSEvent) {
        let hovered = idleButtonRect.contains(convert(event.locationInWindow, from: nil))
        guard hovered != idleButtonHovered else { return }
        idleButtonHovered = hovered
        needsDisplay = true
    }
    override func mouseExited(with event: NSEvent) { idleButtonHovered = false; needsDisplay = true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = convert(point, from: superview)
        return idleButtonRect.contains(localPoint) ? self : nil
    }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard idleButtonRect.contains(point) else { return }
        renderer?.selectIdleWorkers()
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let renderer else { return }
        let factionColor = Renderer.nsColor(renderer.playerFactionProfile.banner)
        GUIAtlas.drawCleanPanel(bounds, alpha: 0.97, accent: factionColor)
        let content = bounds.insetBy(dx: 8, dy: 7)
        let status = renderer.multiplayer?.statusText
        let networkWidth = status == nil ? 0 : min(152, max(118, bounds.width * 0.18))
        let mainRight = content.maxX - (networkWidth > 0 ? networkWidth + 6 : 0)
        let available = max(0, mainRight - content.minX)
        let gap: CGFloat = 6
        let idleWidth = min(110, max(92, available * 0.15))
        let populationWidth = min(108, max(88, available * 0.14))
        let resourceWidth = max(70, (available - idleWidth - populationWidth - gap * 5) / 4)
        var x = content.minX
        for kind in 0..<Renderer.resourceTypeCount {
            drawResource(kind: kind, amount: renderer.resourceStock[kind], rect: NSRect(x: x, y: content.minY, width: resourceWidth, height: content.height))
            x += resourceWidth + gap
        }
        drawIdleWorkersButton(rect: NSRect(x: x, y: content.minY, width: idleWidth, height: content.height))
        x += idleWidth + gap
        drawPopulation(text: renderer.populationText(), rect: NSRect(x: x, y: content.minY, width: populationWidth, height: content.height))
        if let status {
            drawNetworkStatus(status, rect: NSRect(x: content.maxX - networkWidth, y: content.minY, width: networkWidth, height: content.height))
        }
    }
    func drawIdleWorkersButton(rect: NSRect) {
        let idleCount = renderer?.idleWorkerCount() ?? 0
        idleButtonRect = rect
        let active = idleCount > 0
        GUIAtlas.drawCleanButton(rect, active: idleButtonHovered, enabled: true)
        let iconRect = NSRect(x: rect.minX + 5, y: rect.midY - 15, width: 30, height: 30)
        GUIAtlas.drawUnitIcon(0, in: iconRect, alpha: active ? 1 : 0.42)
        let color: NSColor = idleButtonHovered ? GUIAtlas.gold : (active ? NSColor(white: 0.92, alpha: 1) : NSColor(white: 0.52, alpha: 1))
        "INATTIVI".draw(at: NSPoint(x: rect.minX + 39, y: rect.minY + 5), withAttributes: captionStyle(color))
        (active ? "\(idleCount)" : "—").draw(at: NSPoint(x: rect.minX + 39, y: rect.minY + 17), withAttributes: valueStyle(color, 14))
    }
    func drawResource(kind: Int, amount: Int, rect: NSRect) {
        GUIAtlas.drawCleanSlot(rect, active: false, enabled: true)
        GUIAtlas.drawResourceIcon(kind, in: NSRect(x: rect.minX + 5, y: rect.midY - 15, width: 30, height: 30))
        let name = Renderer.resourceNames[kind].capitalized
        let textX = rect.minX + 40
        if rect.width >= 96 {
            name.uppercased().draw(at: NSPoint(x: textX, y: rect.minY + 5), withAttributes: captionStyle(Renderer.resourceNSColor(kind)))
            "\(amount)".draw(at: NSPoint(x: textX, y: rect.minY + 17), withAttributes: valueStyle(.white, 14))
        } else {
            "\(amount)".draw(at: NSPoint(x: textX, y: rect.minY + 12), withAttributes: valueStyle(.white, 13))
        }
    }
    func drawPopulation(text: String, rect: NSRect) {
        GUIAtlas.drawCleanSlot(rect, active: false, enabled: true)
        drawPopulationIcon(in: NSRect(x: rect.minX + 5, y: rect.midY - 15, width: 30, height: 30))
        "POPOLAZIONE".draw(at: NSPoint(x: rect.minX + 40, y: rect.minY + 5), withAttributes: captionStyle(GUIAtlas.gold))
        text.draw(at: NSPoint(x: rect.minX + 40, y: rect.minY + 17), withAttributes: valueStyle(.white, 14))
    }
    func drawNetworkStatus(_ text: String, rect: NSRect) {
        GUIAtlas.drawCleanButton(rect, active: false, enabled: true)
        NSColor.systemCyan.withAlphaComponent(0.85).setStroke()
        NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).stroke()
        "RETE".draw(at: NSPoint(x: rect.minX + 9, y: rect.minY + 5), withAttributes: captionStyle(.systemCyan))
        text.draw(in: NSRect(x: rect.minX + 9, y: rect.minY + 18, width: rect.width - 18, height: 16), withAttributes: smallTextStyle(.white))
    }
    func drawPopulationIcon(in rect: NSRect) {
        NSColor.black.withAlphaComponent(0.34).setFill()
        NSBezierPath(ovalIn: rect).fill()
        NSColor(white: 0.86, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: rect.midX - 4, y: rect.minY + 7, width: 8, height: 8)).fill()
        NSBezierPath(roundedRect: NSRect(x: rect.midX - 8, y: rect.minY + 17, width: 16, height: 7), xRadius: 4, yRadius: 4).fill()
        GUIAtlas.bronze.withAlphaComponent(0.86).setStroke()
        let outline = NSBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5))
        outline.lineWidth = 1.5
        outline.stroke()
    }
    func captionStyle(_ color: NSColor) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: 8, weight: .bold), .foregroundColor: color, .kern: 0.7]
    }
    func valueStyle(_ color: NSColor, _ size: CGFloat) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .bold), .foregroundColor: color]
    }
    func smallTextStyle(_ color: NSColor) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: color]
    }
}
final class DiplomacyPanelView: NSView {
    weak var renderer: Renderer?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { return self }

    override func draw(_ dirtyRect: NSRect) {
        guard let renderer else { return }
        let factionColor = Renderer.nsColor(renderer.playerFactionProfile.banner)
        GUIAtlas.drawCleanPanel(bounds, alpha: 0.98, accent: factionColor)

        GUIAtlas.drawSectionTitle("Diplomazia", in: NSRect(x: 14, y: 13, width: bounds.width - 28, height: 16), accent: factionColor)

        var y: CGFloat = 44
        let enemyFactions = renderer.activeEnemyFactions()
        for (index, faction) in enemyFactions.enumerated() {
            guard index < 3 else { break }
            let profile = renderer.factionProfile(for: faction)
            let relation = renderer.relation(between: Renderer.playerFaction, faction)

            let rowRect = NSRect(x: 10, y: y - 4, width: bounds.width - 20, height: 26)
            NSColor.white.withAlphaComponent(index.isMultiple(of: 2) ? 0.035 : 0.018).setFill()
            NSBezierPath(roundedRect: rowRect, xRadius: 5, yRadius: 5).fill()
            Renderer.nsColor(profile.banner).setFill()
            NSBezierPath(ovalIn: NSRect(x: 15, y: y + 3, width: 13, height: 13)).fill()
            GUIAtlas.bronze.withAlphaComponent(0.72).setStroke()
            NSBezierPath(ovalIn: NSRect(x: 15, y: y + 3, width: 13, height: 13)).stroke()
            "\(profile.name)".draw(at: NSPoint(x: 32, y: y), withAttributes: rowStyle())

            let relLabel = relation == .allied ? "Alleato" : (relation == .hostile ? "Ostile" : "Neutrale")
            let relColor: NSColor = relation == .allied ? .systemGreen : (relation == .hostile ? .systemRed : .systemGray)
            relColor.withAlphaComponent(0.9).setFill()
            relLabel.draw(at: NSPoint(x: bounds.width - 80, y: y), withAttributes: statusStyle(relColor))
            y += 28
        }

        let separatorY = y + 8
        GUIAtlas.bronze.withAlphaComponent(0.46).setStroke()
        NSBezierPath.strokeLine(from: NSPoint(x: 14, y: separatorY), to: NSPoint(x: bounds.width - 14, y: separatorY))

        "Commercio rapido".draw(at: NSPoint(x: 14, y: separatorY + 12), withAttributes: subtitleStyle())
        y = separatorY + 38
        for (_, faction) in enemyFactions.prefix(2).enumerated() {
            let profile = renderer.factionProfile(for: faction)
            let stock = renderer.factionResourceStock.indices.contains(faction) ? renderer.factionResourceStock[faction] : []
            var parts: [String] = []
            for k in 0..<Renderer.resourceTypeCount {
                if k < stock.count { parts.append("\(Renderer.resourceNames[k].capitalized) \(stock[k])") }
            }
            "\(profile.name): \(parts.joined(separator: "  "))".draw(at: NSPoint(x: 14, y: y), withAttributes: smallRowStyle())
            y += 20
        }
    }

    func titleStyle() -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: 15, weight: .bold), .foregroundColor: NSColor.systemYellow]
    }
    func subtitleStyle() -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor(white: 0.72, alpha: 1)]
    }
    func rowStyle() -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor(white: 0.9, alpha: 1)]
    }
    func smallRowStyle() -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: 10, weight: .regular), .foregroundColor: NSColor(white: 0.7, alpha: 1)]
    }
    func statusStyle(_ color: NSColor) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: color]
    }
}
final class CheatConsoleView: NSView, NSTextFieldDelegate {
    let output = NSTextField(labelWithString: "Console cheat · digita help")
    let input = NSTextField(string: "")
    var onCommand: ((String) -> String)?
    var onClose: (() -> Void)?
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.025, alpha: 0.96).cgColor
        layer?.borderColor = NSColor.systemYellow.withAlphaComponent(0.85).cgColor
        layer?.borderWidth = 1.5
        layer?.cornerRadius = 8
        output.textColor = NSColor(white: 0.84, alpha: 1)
        output.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        output.maximumNumberOfLines = 3
        input.placeholderString = "help, resources 1000, reveal…"
        input.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        input.isBordered = true
        input.drawsBackground = true
        input.backgroundColor = NSColor(white: 0.12, alpha: 1)
        input.textColor = NSColor(white: 0.92, alpha: 1)
        input.focusRingType = .none
        input.delegate = self
        for view in [output, input] { view.translatesAutoresizingMaskIntoConstraints = false; addSubview(view) }
        NSLayoutConstraint.activate([
            output.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12), output.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12), output.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            input.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10), input.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10), input.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10), input.heightAnchor.constraint(equalToConstant: 27)
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            onClose?()
            return true
        }
        guard commandSelector == #selector(NSResponder.insertNewline(_:)) else { return false }
        let command = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { return true }
        output.stringValue = "> \(command)\n\(onCommand?(command) ?? "")"
        input.stringValue = ""
        return true
    }
}
final class GameView: MTKView {
    weak var renderer: Renderer?
    var dragStart: NSPoint?
    var dragToggle = false
    var wallDragActive = false
    var selectionBox: NSView?
    var trackingArea: NSTrackingArea?
    var cheatConsole: CheatConsoleView?
    var consoleKeyMonitor: Any?
    var diplomacyPanel: DiplomacyPanelView?
    let cameraEdgeMargin: CGFloat = 24
    override var acceptsFirstResponder: Bool { true }
    static let attackCursor: NSCursor = {
        let size = NSSize(width: 28, height: 28)
        let image = NSImage(size: size)
        image.lockFocus()
        let blade = NSBezierPath()
        blade.move(to: NSPoint(x: 5, y: 23))
        blade.line(to: NSPoint(x: 20, y: 8))
        NSColor.black.withAlphaComponent(0.85).setStroke()
        blade.lineWidth = 5
        blade.lineCapStyle = .round
        blade.stroke()
        NSColor.white.setStroke()
        blade.lineWidth = 2
        blade.stroke()
        let guardPath = NSBezierPath()
        guardPath.move(to: NSPoint(x: 15, y: 8))
        guardPath.line(to: NSPoint(x: 20, y: 13))
        guardPath.lineWidth = 4
        NSColor.black.withAlphaComponent(0.85).setStroke()
        guardPath.stroke()
        guardPath.lineWidth = 2
        NSColor.systemYellow.setStroke()
        guardPath.stroke()
        let grip = NSBezierPath()
        grip.move(to: NSPoint(x: 20, y: 8))
        grip.line(to: NSPoint(x: 24, y: 4))
        grip.lineWidth = 4
        NSColor.black.withAlphaComponent(0.85).setStroke()
        grip.stroke()
        grip.lineWidth = 2
        NSColor.systemRed.setStroke()
        grip.stroke()
        image.unlockFocus()
        return NSCursor(image: image, hotSpot: NSPoint(x: 5, y: 23))
    }()
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
        if window != nil && consoleKeyMonitor == nil {
            consoleKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.renderer?.multiplayer == nil else { return event }
                let key = event.charactersIgnoringModifiers ?? ""
                guard event.keyCode == 42 || event.keyCode == 50 || key == "\\" || key == "`" else { return event }
                self.toggleCheatConsole()
                return nil
            }
        }
    }
    deinit { if let consoleKeyMonitor { NSEvent.removeMonitor(consoleKeyMonitor) } }
    override func updateTrackingAreas() {
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingArea = area
        super.updateTrackingAreas()
    }
    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        updateEdgePan(at: point)
        renderer?.updateBuildPreview(at: point, in: bounds.size)
        updateCursor(at: point)
    }
    override func mouseExited(with event: NSEvent) {
        renderer?.edgePanDirection = .zero
        renderer?.clearBuildPreview()
        NSCursor.arrow.set()
    }
    func updateEdgePan(at point: NSPoint) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let horizontal = edgePanAmount(position: point.x, length: bounds.width)
        let vertical = edgePanAmount(position: point.y, length: bounds.height)
        renderer?.edgePanDirection = SIMD2<Float>(horizontal, vertical)
    }
    func edgePanAmount(position: CGFloat, length: CGFloat) -> Float {
        if position < cameraEdgeMargin {
            return -Float(1 - position / cameraEdgeMargin)
        }
        if position > length - cameraEdgeMargin {
            return Float(1 - (length - position) / cameraEdgeMargin)
        }
        return 0
    }
    override func scrollWheel(with event: NSEvent) {
        guard let renderer else { return }
        let zoomChange = Float(event.scrollingDeltaY) * 0.12
        renderer.cameraHeight = min(90, max(18, renderer.cameraHeight - zoomChange))
        renderer.cameraChangedThisFrame = true
    }
    override func rotate(with event: NSEvent) {
        guard let renderer else { return }
        renderer.cameraYaw -= Float(event.rotation) * .pi / 180
        renderer.cameraChangedThisFrame = true
    }
    func updateCursor(at point: NSPoint) {
        if renderer?.isDefenseBuildCommandActive() == true {
            NSCursor.crosshair.set()
        } else if renderer?.shouldShowAttackCursor(at: point, in: bounds.size) == true {
            GameView.attackCursor.set()
        } else {
            NSCursor.arrow.set()
        }
    }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if renderer?.mapEditorEnabled == true {
            renderer?.paintMap(at: point, in: bounds.size)
            return
        }
        if renderer?.isDefenseBuildCommandActive() == true {
            wallDragActive = true
            dragStart = nil
            selectionBox?.removeFromSuperview(); selectionBox = nil
            renderer?.beginWallPlacement(at: point, in: bounds.size)
            return
        }
        renderer?.updateBuildPreview(at: point, in: bounds.size)
        dragStart = point
        dragToggle = event.modifierFlags.contains(.shift)
        selectionBox?.removeFromSuperview(); selectionBox = nil
    }
    override func mouseDragged(with event: NSEvent) {
        if renderer?.mapEditorEnabled == true {
            renderer?.paintMap(at: convert(event.locationInWindow, from: nil), in: bounds.size)
            return
        }
        if wallDragActive {
            renderer?.updateWallPlacement(at: convert(event.locationInWindow, from: nil), in: bounds.size)
            return
        }
        guard let start = dragStart else { return }
        let rect = dragRect(start, convert(event.locationInWindow, from: nil))
        guard max(rect.width, rect.height) > 6 else { return }
        if selectionBox == nil {
            let box = NSView(frame: rect)
            box.wantsLayer = true
            box.layer?.borderWidth = 1
            box.layer?.borderColor = NSColor.systemYellow.cgColor
            box.layer?.backgroundColor = NSColor.systemYellow.withAlphaComponent(0.16).cgColor
            addSubview(box)
            selectionBox = box
        }
        selectionBox?.frame = rect
    }
    override func mouseUp(with event: NSEvent) {
        if renderer?.mapEditorEnabled == true {
            wallDragActive = false
            dragStart = nil
            selectionBox?.removeFromSuperview(); selectionBox = nil
            return
        }
        if wallDragActive {
            wallDragActive = false
            renderer?.updateWallPlacement(at: convert(event.locationInWindow, from: nil), in: bounds.size)
            renderer?.commitWallPlacement()
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        guard let start = dragStart else { return }
        let rect = dragRect(start, point)
        selectionBox?.removeFromSuperview(); selectionBox = nil; dragStart = nil
        max(rect.width, rect.height) > 6 ? renderer?.selectUnits(in: rect, size: bounds.size, additive: dragToggle) : renderer?.click(at: point, in: bounds.size, toggle: dragToggle)
    }
    func dragRect(_ a: NSPoint, _ b: NSPoint) -> NSRect {
        NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 17, renderer?.multiplayer == nil {
            toggleDiplomacyPanel()
            return
        }
        if cheatConsole?.isHidden == false { return }
        if renderer?.handleMapEditorKey(event.charactersIgnoringModifiers) == true { return }
        if event.keyCode == 53 {
            renderer?.deselectAll()
        } else {
            renderer?.setKey(event.charactersIgnoringModifiers, down: true)
        }
    }
    override func keyUp(with event: NSEvent) { renderer?.setKey(event.charactersIgnoringModifiers, down: false) }
    func toggleCheatConsole() {
        if let cheatConsole {
            cheatConsole.isHidden.toggle()
            if !cheatConsole.isHidden { window?.makeFirstResponder(cheatConsole.input) }
            else { window?.makeFirstResponder(self) }
            return
        }
        let console = CheatConsoleView(frame: .zero)
        console.translatesAutoresizingMaskIntoConstraints = false
        console.onCommand = { [weak self] in self?.renderer?.executeCheat($0) ?? "Console non disponibile." }
        console.onClose = { [weak self] in self?.toggleCheatConsole() }
        addSubview(console)
        NSLayoutConstraint.activate([
            console.centerXAnchor.constraint(equalTo: centerXAnchor), console.topAnchor.constraint(equalTo: topAnchor, constant: 78),
            console.widthAnchor.constraint(equalToConstant: 620), console.heightAnchor.constraint(equalToConstant: 112)
        ])
        cheatConsole = console
        window?.makeFirstResponder(console.input)
    }
    func toggleDiplomacyPanel() {
        if let diplomacyPanel {
            diplomacyPanel.isHidden.toggle()
            diplomacyPanel.needsDisplay = true
            return
        }
        let panel = DiplomacyPanelView(frame: .zero)
        panel.renderer = renderer
        panel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(panel)
        NSLayoutConstraint.activate([
            panel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            panel.topAnchor.constraint(equalTo: topAnchor, constant: 76),
            panel.widthAnchor.constraint(equalToConstant: 290),
            panel.heightAnchor.constraint(equalToConstant: 230)
        ])
        diplomacyPanel = panel
    }
}
