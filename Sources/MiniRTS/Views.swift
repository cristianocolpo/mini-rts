import AppKit
import MetalKit
import simd

final class FPSGraphView: NSView {
    weak var stats: FPSStats?
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        guard let stats else { return }
        NSColor.black.withAlphaComponent(0.62).setFill()
        bounds.fill()
        drawChart(rect: NSRect(x: 12, y: 20, width: bounds.width - 24, height: 82), title: String(format: "Global   min %.0f   max %.0f   avg %.0f", stats.globalMin, stats.globalMax, stats.globalAvg), min: stats.globalMin, max: stats.globalMax, avg: stats.globalAvg, samples: [])
        drawChart(rect: NSRect(x: 12, y: 122, width: bounds.width - 24, height: 82), title: String(format: "Last 10s  min %.0f   max %.0f   avg %.0f", stats.recentMin, stats.recentMax, stats.recentAvg), min: stats.recentMin, max: stats.recentMax, avg: stats.recentAvg, samples: stats.samples.map { $0.fps })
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
    func textStyle(_ color: NSColor) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular), .foregroundColor: color]
    }
}
final class UnitSummaryView: NSView {
    weak var renderer: Renderer?
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        guard renderer != nil else { return }
        NSColor.black.withAlphaComponent(0.58).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        if renderer?.selectedBuildingIndex() != nil {
            drawSelectedBuildingHUD()
            return
        }
        for kind in 0..<Renderer.unitTypeCount {
            drawCard(kind: kind, rect: cardRect(kind))
        }
        for command in 0..<Renderer.commandCount {
            drawCommand(command, rect: commandRect(command))
        }
    }
    func drawSelectedBuildingHUD() {
        drawBuildingPanel(rect: buildingInfoRect())
        for kind in 0..<Renderer.unitTypeCount {
            drawCard(kind: kind, rect: productionCardRect(kind))
        }
        drawQueuePanel(rect: queuePanelRect())
    }
    func innerRect() -> NSRect {
        bounds.insetBy(dx: 12, dy: 12)
    }
    func commandAreaWidth() -> CGFloat {
        let inner = innerRect()
        return min(min(280, max(180, inner.width * 0.32)), inner.width * 0.45)
    }
    func cardAreaRect() -> NSRect {
        let inner = innerRect()
        return NSRect(x: inner.minX, y: inner.minY, width: inner.width - commandAreaWidth() - 10, height: inner.height)
    }
    func commandAreaRect() -> NSRect {
        let inner = innerRect()
        let w = commandAreaWidth()
        return NSRect(x: inner.maxX - w, y: inner.minY, width: w, height: inner.height)
    }
    func buildingInfoRect() -> NSRect {
        let inner = innerRect()
        let width = min(max(230, inner.width * 0.30), inner.width * 0.38)
        return NSRect(x: inner.minX, y: inner.minY, width: width, height: inner.height)
    }
    func queuePanelRect() -> NSRect {
        let inner = innerRect()
        let width = min(max(160, inner.width * 0.20), inner.width * 0.26)
        return NSRect(x: inner.maxX - width, y: inner.minY, width: width, height: inner.height)
    }
    func productionAreaRect() -> NSRect {
        let inner = innerRect()
        let left = buildingInfoRect().maxX + 10
        let right = queuePanelRect().minX - 10
        return NSRect(x: left, y: inner.minY, width: max(80, right - left), height: inner.height)
    }
    func cardRect(_ kind: Int) -> NSRect {
        let gap: CGFloat = 10
        let area = cardAreaRect()
        let w = (area.width - gap * CGFloat(Renderer.unitTypeCount - 1)) / CGFloat(Renderer.unitTypeCount)
        return NSRect(x: area.minX + CGFloat(kind) * (w + gap), y: area.minY, width: w, height: area.height)
    }
    func productionCardRect(_ kind: Int) -> NSRect {
        let gap: CGFloat = 10
        let area = productionAreaRect()
        let w = max(52, (area.width - gap * CGFloat(Renderer.unitTypeCount - 1)) / CGFloat(Renderer.unitTypeCount))
        return NSRect(x: area.minX + CGFloat(kind) * (w + gap), y: area.minY, width: w, height: area.height)
    }
    func commandRect(_ command: Int) -> NSRect {
        let gap: CGFloat = 8
        let area = commandAreaRect()
        let w = (area.width - gap) / 2
        let rows = ceil(CGFloat(Renderer.commandCount) / 2)
        let h = (area.height - gap * (rows - 1)) / rows
        let col = command % 2
        let row = command / 2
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
        let size = min(22, (rect.width - 16 - gap * CGFloat(Renderer.productionQueueLimit - 1)) / CGFloat(Renderer.productionQueueLimit))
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
        let path = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
        NSColor(white: selected || (producing && canProduce) ? 0.20 : 0.12, alpha: canProduce ? 0.92 : 0.46).setFill(); path.fill()
        (selected || (producing && canProduce) ? NSColor.systemYellow : NSColor(white: 0.38, alpha: 1)).withAlphaComponent(canProduce ? 1 : 0.45).setStroke()
        path.lineWidth = selected || (producing && canProduce) ? 2 : 1; path.stroke()
        Renderer.cardColor(kind).withAlphaComponent(canProduce ? 1 : 0.35).setFill()
        NSBezierPath(roundedRect: NSRect(x: rect.minX + 12, y: rect.minY + 16, width: 26, height: 26), xRadius: 5, yRadius: 5).fill()
        let titleColor = NSColor.white.withAlphaComponent(canProduce ? 1 : 0.45)
        Renderer.unitNames[kind].draw(at: NSPoint(x: rect.minX + 48, y: rect.minY + 14), withAttributes: textStyle(titleColor, 13, .semibold))
        "\(renderer.unitCount(kind: kind))".draw(at: NSPoint(x: rect.maxX - 40, y: rect.minY + 10), withAttributes: textStyle(titleColor, 14, .bold))
        if renderer.selectedBuildingName() != nil {
            drawCostIcons(Renderer.unitCost[kind], at: NSPoint(x: rect.minX + 48, y: rect.minY + 40), alpha: canProduce ? 1 : 0.45)
            renderer.selectedBuildingProduceReason(kind).draw(in: NSRect(x: rect.minX + 48, y: rect.minY + 60, width: max(40, rect.width - 58), height: 28), withAttributes: textStyle(NSColor(white: 0.75, alpha: canProduce ? 1 : 0.45), 11, .regular))
            if renderer.selectedBuildingCanProduce(kind) {
                renderer.selectedBuildingUnitUpgradeText(kind).draw(in: NSRect(x: rect.minX + 8, y: rect.maxY - 52, width: rect.width - 16, height: 16), withAttributes: textStyle(NSColor(white: 0.76, alpha: 1), 9, .regular))
                drawButton(renderer.unitUpgradeButtonText(kind), rect: unitUpgradeButtonRect(in: rect), enabled: renderer.selectedBuildingCanUpgradeUnit(kind))
            }
        } else {
            let status = "sel \(renderer.selectedCount(kind: kind))  \(renderer.unitLevelText(kind))"
            status.draw(in: NSRect(x: rect.minX + 48, y: rect.minY + 38, width: max(40, rect.width - 58), height: rect.height - 44), withAttributes: textStyle(NSColor(white: 0.75, alpha: 1), 11, .regular))
        }
    }
    func drawCommand(_ command: Int, rect: NSRect) {
        guard let renderer else { return }
        let enabled = renderer.commandIsEnabled(command)
        let active = renderer.commandIsHighlighted(command)
        let path = NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7)
        NSColor(white: active ? 0.22 : 0.12, alpha: enabled ? 0.95 : 0.48).setFill(); path.fill()
        (active ? NSColor.systemOrange : NSColor(white: 0.38, alpha: 1)).withAlphaComponent(enabled ? 1 : 0.45).setStroke()
        path.lineWidth = active ? 2 : 1; path.stroke()
        let color = NSColor.white.withAlphaComponent(enabled ? 1 : 0.45)
        if let kind = renderer.buildKind(for: command) {
            let titleRect = NSRect(x: rect.minX + 4, y: rect.minY + 3, width: rect.width - 8, height: min(14, rect.height - 4))
            "Costr. \(Renderer.buildingNames[kind])".draw(in: titleRect, withAttributes: centeredStyle(color, 9, .semibold))
            if rect.height > 24 {
                drawCostIcons(Renderer.buildingCost[kind], in: NSRect(x: rect.minX + 6, y: rect.minY + 17, width: rect.width - 12, height: 12), alpha: enabled ? 1 : 0.45)
            }
            return
        }
        renderer.commandText(command).draw(in: rect.insetBy(dx: 4, dy: 2), withAttributes: centeredStyle(color, 9, .semibold))
    }
    func drawBuildingPanel(rect: NSRect) {
        guard let renderer, let index = renderer.selectedBuildingIndex() else { return }
        let path = NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7)
        NSColor(white: 0.12, alpha: 0.95).setFill(); path.fill()
        NSColor.systemYellow.setStroke(); path.lineWidth = 1.5; path.stroke()
        let kind = renderer.buildings[index].kind
        Renderer.buildingNSColor(kind).setFill()
        NSBezierPath(roundedRect: NSRect(x: rect.minX + 10, y: rect.minY + 18, width: 34, height: 34), xRadius: 6, yRadius: 6).fill()
        renderer.selectedBuildingTitleText().draw(at: NSPoint(x: rect.minX + 54, y: rect.minY + 9), withAttributes: textStyle(.white, 14, .bold))
        renderer.selectedBuildingHealthText().draw(at: NSPoint(x: rect.minX + 54, y: rect.minY + 29), withAttributes: textStyle(NSColor(white: 0.84, alpha: 1), 11, .regular))
        drawHealthBar(rect: NSRect(x: rect.minX + 54, y: rect.minY + 46, width: rect.width - 68, height: 6), value: renderer.buildings[index].health)
        renderer.selectedBuildingCombatText().draw(at: NSPoint(x: rect.minX + 10, y: rect.minY + 62), withAttributes: textStyle(NSColor(white: 0.82, alpha: 1), 10, .regular))
        renderer.selectedBuildingGarrisonText().draw(at: NSPoint(x: rect.minX + 10, y: rect.minY + 80), withAttributes: textStyle(NSColor(white: 0.82, alpha: 1), 10, .regular))
        renderer.selectedBuildingUpgradeTitleText().draw(at: NSPoint(x: rect.minX + 10, y: rect.maxY - 55), withAttributes: textStyle(NSColor(white: 0.78, alpha: 1), 10, .regular))
        drawCostIcons(renderer.selectedBuildingUpgradeCost(), at: NSPoint(x: rect.minX + 100, y: rect.maxY - 53), alpha: renderer.selectedBuildingCanUpgrade() ? 1 : 0.45)
        renderer.selectedBuildingUpgradeReasonText().draw(at: NSPoint(x: rect.minX + 10, y: rect.maxY - 39), withAttributes: textStyle(NSColor(white: 0.70, alpha: 1), 9, .regular))
        drawButton(renderer.selectedBuildingUpgradeButtonText(), rect: upgradeButtonRect(in: rect), enabled: renderer.selectedBuildingCanUpgrade())
        drawEjectButton(rect: ejectButtonRect(in: rect), enabled: renderer.selectedBuildingHasGarrison())
    }
    func drawCostIcons(_ cost: [Int], at point: NSPoint, alpha: CGFloat) {
        var x = point.x
        for kind in 0..<Renderer.resourceTypeCount where cost[kind] > 0 {
            Renderer.resourceNSColor(kind).withAlphaComponent(alpha).setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: point.y, width: 10, height: 10), xRadius: 2, yRadius: 2).fill()
            "\(cost[kind])".draw(at: NSPoint(x: x + 13, y: point.y - 2), withAttributes: textStyle(NSColor(white: 0.82, alpha: alpha), 10, .semibold))
            x += CGFloat(28 + String(cost[kind]).count * 6)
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
            Renderer.resourceNSColor(entry).withAlphaComponent(alpha).setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: rect.minY + 1, width: 8, height: 8), xRadius: 2, yRadius: 2).fill()
            "\(cost[entry])".draw(at: NSPoint(x: x + 10, y: rect.minY - 1), withAttributes: textStyle(NSColor(white: 0.82, alpha: alpha), 8, .semibold))
            x += width + 5
        }
        NSGraphicsContext.restoreGraphicsState()
    }
    func drawHealthBar(rect: NSRect, value: Float) {
        NSColor(white: 0.05, alpha: 1).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).fill()
        let fill = NSRect(x: rect.minX, y: rect.minY, width: rect.width * CGFloat(max(0, min(1, value))), height: rect.height)
        NSColor.systemGreen.setFill()
        NSBezierPath(roundedRect: fill, xRadius: 3, yRadius: 3).fill()
    }
    func drawQueuePanel(rect: NSRect) {
        guard let renderer else { return }
        let path = NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7)
        NSColor(white: 0.12, alpha: 0.95).setFill(); path.fill()
        NSColor.systemYellow.setStroke(); path.lineWidth = 1.5; path.stroke()
        "Coda".draw(at: NSPoint(x: rect.minX + 10, y: rect.minY + 7), withAttributes: textStyle(.white, 12, .bold))
        let queue = renderer.selectedBuildingQueueKinds()
        for slot in 0..<Renderer.productionQueueLimit {
            let slotRect = queueSlotRect(slot, in: rect)
            NSColor(white: 0.07, alpha: 1).setFill()
            NSBezierPath(roundedRect: slotRect, xRadius: 4, yRadius: 4).fill()
            NSColor.systemYellow.withAlphaComponent(slot < queue.count ? 0.9 : 0.35).setStroke()
            NSBezierPath(roundedRect: slotRect, xRadius: 4, yRadius: 4).stroke()
            if slot < queue.count {
                Renderer.cardColor(queue[slot]).setFill()
                NSBezierPath(roundedRect: slotRect.insetBy(dx: 4, dy: 4), xRadius: 3, yRadius: 3).fill()
            }
        }
        renderer.selectedBuildingQueueText().draw(in: NSRect(x: rect.minX + 10, y: rect.minY + 55, width: rect.width - 20, height: 16), withAttributes: textStyle(NSColor(white: 0.82, alpha: 1), 10, .regular))
        drawButton("Cancella", rect: cancelQueueButtonRect(in: rect), enabled: !queue.isEmpty)
    }
    func drawEjectButton(rect: NSRect, enabled: Bool) {
        drawButton("Esci", rect: rect, enabled: enabled)
    }
    func drawButton(_ title: String, rect: NSRect, enabled: Bool) {
        let path = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
        NSColor(white: 0.20, alpha: enabled ? 0.95 : 0.35).setFill(); path.fill()
        NSColor.systemYellow.withAlphaComponent(enabled ? 1 : 0.35).setStroke()
        path.lineWidth = 1; path.stroke()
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
            for kind in 0..<Renderer.unitTypeCount where productionCardRect(kind).contains(point) {
                if unitUpgradeButtonRect(in: productionCardRect(kind)).contains(point) {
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
        for kind in 0..<Renderer.unitTypeCount where cardRect(kind).contains(point) {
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
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        guard let renderer else { return }
        NSColor.black.withAlphaComponent(0.58).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        let map = bounds.insetBy(dx: 8, dy: 8)
        NSColor(white: 0.03, alpha: 1).setFill()
        NSBezierPath(rect: map).fill()
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: map).addClip()
        drawTerrain(in: map, renderer: renderer)
        drawTerrainDetails(renderer, in: map)
        drawObstacles(renderer.obstacleCells, in: map, renderer: renderer)
        drawResources(renderer.resourceNodes, in: map, renderer: renderer)
        drawBuildings(renderer.buildings, in: map, renderer: renderer)
        drawUnits(renderer.units, in: map, renderer: renderer)
        if !renderer.mapEditorEnabled { drawFog(renderer, in: map) }
        drawViewField(renderer, in: map)
        drawCamera(renderer.cameraCenter, in: map, renderer: renderer)
        NSGraphicsContext.restoreGraphicsState()
        NSColor(white: 0.55, alpha: 0.95).setStroke()
        NSBezierPath(rect: map).stroke()
    }
    func drawTerrain(in map: NSRect, renderer: Renderer) {
        NSColor(red: 0.08, green: 0.15, blue: 0.10, alpha: 1).setFill()
        fillWorldQuad(minX: -Renderer.terrainHalf, minZ: -Renderer.terrainHalf, maxX: Renderer.terrainHalf, maxZ: Renderer.terrainHalf, in: map, renderer: renderer)
    }
    func drawTerrainDetails(_ renderer: Renderer, in map: NSRect) {
        for cell in 0..<Renderer.cellCount {
            if renderer.terrainWater[cell] {
                NSColor.systemBlue.withAlphaComponent(0.82).setFill()
                fillCells(x: Renderer.cellX(cell), z: Renderer.cellZ(cell), width: 1, height: 1, in: map, renderer: renderer)
            } else if renderer.terrainHeights[cell] > 0 {
                let t = CGFloat(renderer.terrainHeights[cell]) / CGFloat(Renderer.terrainMaxHeight)
                NSColor(red: 0.16 + 0.32 * t, green: 0.30 + 0.25 * t, blue: 0.15 + 0.32 * t, alpha: 1).setFill()
                fillCells(x: Renderer.cellX(cell), z: Renderer.cellZ(cell), width: 1, height: 1, in: map, renderer: renderer)
            } else if renderer.terrainHeights[cell] < 0 {
                NSColor(red: 0.30, green: 0.20, blue: 0.12, alpha: 1).setFill()
                fillCells(x: Renderer.cellX(cell), z: Renderer.cellZ(cell), width: 1, height: 1, in: map, renderer: renderer)
            }
            if renderer.terrainObstacles[cell] > 0 {
                NSColor(white: 0.72, alpha: 1).setFill()
                fillCells(x: Renderer.cellX(cell), z: Renderer.cellZ(cell), width: 1, height: 1, in: map, renderer: renderer)
            }
        }
    }
    func drawObstacles(_ cells: [Int], in map: NSRect, renderer: Renderer) {
        NSColor(white: 0.22, alpha: 1).setFill()
        for cell in cells {
            fillCells(x: Renderer.cellX(cell), z: Renderer.cellZ(cell), width: 1, height: 1, in: map, renderer: renderer)
        }
    }
    func drawBuildings(_ buildings: [Building], in map: NSRect, renderer: Renderer) {
        for building in buildings where building.health > 0 {
            let point = mapPoint(building.position, in: map, renderer: renderer)
            let size: CGFloat = building.selected ? 10 : 8
            let rect = NSRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size)
            (building.enemy ? NSColor.systemRed : Renderer.buildingNSColor(building.kind)).setFill()
            NSBezierPath(rect: rect).fill()
            if building.selected {
                NSColor.systemYellow.setStroke()
                NSBezierPath(rect: rect.insetBy(dx: -2, dy: -2)).stroke()
            }
        }
    }
    func drawResources(_ resources: [ResourceNode], in map: NSRect, renderer: Renderer) {
        for resource in resources where resource.amount > 0 {
            let point = mapPoint(resource.position, in: map, renderer: renderer)
            let rect = NSRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)
            Renderer.resourceNSColor(resource.kind).setFill()
            NSBezierPath(ovalIn: rect).fill()
        }
    }
    func drawUnits(_ units: [Unit], in map: NSRect, renderer: Renderer) {
        for unit in units where unit.health > 0 && unit.garrisonedIn < 0 {
            let point = mapPoint(unit.position, in: map, renderer: renderer)
            let radius: CGFloat = unit.selected ? 3 : 2
            (unit.enemy ? NSColor.systemRed : Renderer.cardColor(unit.kind)).setFill()
            NSBezierPath(ovalIn: NSRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)).fill()
            if unit.selected {
                NSColor.systemYellow.setStroke()
                let outline = NSBezierPath(ovalIn: NSRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8))
                outline.lineWidth = 1.2
                outline.stroke()
            }
        }
    }
    func drawFog(_ renderer: Renderer, in map: NSRect) {
        guard renderer.visibleCells.count == Renderer.cellCount,
              renderer.exploredCells.count == Renderer.cellCount else { return }
        let step = 3
        NSColor.black.withAlphaComponent(0.72).setFill()
        for z in stride(from: 0, to: Renderer.gridSize, by: step) {
            for x in stride(from: 0, to: Renderer.gridSize, by: step) where !blockHasExplored(x: x, z: z, size: step, renderer: renderer) {
                fillCells(x: x, z: z, width: min(step, Renderer.gridSize - x), height: min(step, Renderer.gridSize - z), in: map, renderer: renderer)
            }
        }
        NSColor.black.withAlphaComponent(0.34).setFill()
        for z in stride(from: 0, to: Renderer.gridSize, by: step) {
            for x in stride(from: 0, to: Renderer.gridSize, by: step)
            where blockHasExplored(x: x, z: z, size: step, renderer: renderer) && !blockHasVisible(x: x, z: z, size: step, renderer: renderer) {
                fillCells(x: x, z: z, width: min(step, Renderer.gridSize - x), height: min(step, Renderer.gridSize - z), in: map, renderer: renderer)
            }
        }
    }
    func blockHasVisible(x: Int, z: Int, size: Int, renderer: Renderer) -> Bool {
        let maxX = min(Renderer.gridSize, x + size)
        let maxZ = min(Renderer.gridSize, z + size)
        for zz in z..<maxZ {
            for xx in x..<maxX where renderer.visibleCells[Renderer.index(x: xx, z: zz)] {
                return true
            }
        }
        return false
    }
    func blockHasExplored(x: Int, z: Int, size: Int, renderer: Renderer) -> Bool {
        let maxX = min(Renderer.gridSize, x + size)
        let maxZ = min(Renderer.gridSize, z + size)
        for zz in z..<maxZ {
            for xx in x..<maxX where renderer.exploredCells[Renderer.index(x: xx, z: zz)] {
                return true
            }
        }
        return false
    }
    func drawViewField(_ renderer: Renderer, in map: NSRect) {
        let size = superview?.bounds.size ?? bounds.size
        guard size.width > 1, size.height > 1 else { return }
        let basis = renderer.cameraBasis()
        let viewHeight = renderer.cameraHeight
        let viewWidth = viewHeight * Float(size.width / size.height)
        let corners = [
            SIMD2<Float>(-viewWidth, -viewHeight) * 0.5,
            SIMD2<Float>(viewWidth, -viewHeight) * 0.5,
            SIMD2<Float>(viewWidth, viewHeight) * 0.5,
            SIMD2<Float>(-viewWidth, viewHeight) * 0.5
        ]
        let points = corners.compactMap { corner -> NSPoint? in
            let origin = basis.eye + basis.right * corner.x + basis.up * corner.y
            guard let hit = renderer.rayHitsPlane(origin: origin, direction: basis.forward) else { return nil }
            return mapPoint(hit, in: map, renderer: renderer)
        }
        guard points.count == 4 else { return }
        let path = polygon(points)
        NSColor.systemYellow.withAlphaComponent(0.18).setFill()
        path.fill()
        NSColor.systemYellow.withAlphaComponent(0.95).setStroke()
        path.lineWidth = 1.6
        path.stroke()
    }
    func drawCamera(_ center: SIMD3<Float>, in map: NSRect, renderer: Renderer) {
        let point = mapPoint(center, in: map, renderer: renderer)
        let path = NSBezierPath()
        path.move(to: NSPoint(x: point.x - 5, y: point.y))
        path.line(to: NSPoint(x: point.x + 5, y: point.y))
        path.move(to: NSPoint(x: point.x, y: point.y - 5))
        path.line(to: NSPoint(x: point.x, y: point.y + 5))
        NSColor.white.withAlphaComponent(0.85).setStroke()
        path.lineWidth = 1.5
        path.stroke()
    }
    func fillCells(x: Int, z: Int, width: Int, height: Int, in map: NSRect, renderer: Renderer) {
        let minX = -Renderer.terrainHalf + Float(x) * Renderer.cellSize
        let minZ = -Renderer.terrainHalf + Float(z) * Renderer.cellSize
        fillWorldQuad(minX: minX, minZ: minZ, maxX: minX + Float(width) * Renderer.cellSize, maxZ: minZ + Float(height) * Renderer.cellSize, in: map, renderer: renderer)
    }
    func fillWorldQuad(minX: Float, minZ: Float, maxX: Float, maxZ: Float, in map: NSRect, renderer: Renderer) {
        let points = [
            mapPoint(SIMD3<Float>(minX, 0, minZ), in: map, renderer: renderer),
            mapPoint(SIMD3<Float>(maxX, 0, minZ), in: map, renderer: renderer),
            mapPoint(SIMD3<Float>(maxX, 0, maxZ), in: map, renderer: renderer),
            mapPoint(SIMD3<Float>(minX, 0, maxZ), in: map, renderer: renderer)
        ]
        polygon(points).fill()
    }
    func polygon(_ points: [NSPoint]) -> NSBezierPath {
        let path = NSBezierPath()
        guard let first = points.first else { return path }
        path.move(to: first)
        for point in points.dropFirst() { path.line(to: point) }
        path.close()
        return path
    }
    func mapPoint(_ position: SIMD3<Float>, in map: NSRect, renderer: Renderer) -> NSPoint {
        let basis = minimapBasis(renderer)
        let span = Renderer.terrainHalf * 2
        let x = CGFloat((position.x * basis.right.x + position.z * basis.right.y) / span)
        let y = CGFloat((position.x * basis.forward.x + position.z * basis.forward.y) / span)
        return NSPoint(x: map.midX + x * map.width, y: map.midY - y * map.height)
    }
    func minimapBasis(_ renderer: Renderer) -> (right: SIMD2<Float>, forward: SIMD2<Float>) {
        let camera = renderer.cameraBasis()
        var forward = SIMD2<Float>(camera.forward.x, camera.forward.z)
        if simd_length(forward) < 0.001 { forward = SIMD2<Float>(0, 1) }
        forward = simd_normalize(forward)
        return (SIMD2<Float>(forward.y, -forward.x), forward)
    }
}
final class WorldLabelView: NSView {
    weak var renderer: Renderer?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        guard let renderer, bounds.width > 1, bounds.height > 1 else { return }
        let viewProjection = renderer.viewProjection(aspect: Float(bounds.width / bounds.height))
        for resource in renderer.resourceNodes {
            let point = labelPoint(for: resource.position, height: Renderer.resourceVisualHeight(resource.style) + 0.45, viewProjection: viewProjection)
            let border = resource.amount == 0 ? NSColor(white: 0.45, alpha: 1) : Renderer.resourceNSColor(resource.kind)
            drawLabel("\(Renderer.resourceNames[resource.kind]) \(resource.amount)", at: point, border: border)
        }
        for unit in renderer.units where unit.faction == Renderer.playerFaction && unit.health > 0 && unit.carrying > 0 {
            let point = labelPoint(for: unit.position, height: 1.05, viewProjection: viewProjection)
            let name = unit.carryingKind >= 0 ? Renderer.resourceNames[unit.carryingKind] : "ris"
            drawLabel("porta \(unit.carrying) \(name)", at: point, border: .systemYellow)
        }
        if renderer.mapEditorEnabled { drawEditorHelp(renderer) }
    }
    func drawEditorHelp(_ renderer: Renderer) {
        let text = "Editor mappa  |  \(renderer.mapBrushName())  r\(renderer.mapBrushRadius)  |  1 Acqua  2 Alza  3 Giu  4 Rocce  5 Gomma  [ ] raggio  M esci"
        let attrs = textStyle(.white)
        let size = text.size(withAttributes: attrs)
        let rect = NSRect(x: 16, y: bounds.height - 86, width: size.width + 18, height: 28)
        NSColor.black.withAlphaComponent(0.70).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
        NSColor.systemYellow.setStroke()
        NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).stroke()
        text.draw(at: NSPoint(x: rect.minX + 9, y: rect.minY + 7), withAttributes: attrs)
    }
    func labelPoint(for position: SIMD3<Float>, height: Float, viewProjection: simd_float4x4) -> NSPoint {
        let p = position + SIMD3<Float>(0, height, 0)
        let clip = viewProjection * SIMD4<Float>(p.x, p.y, p.z, 1)
        let x = CGFloat((clip.x / clip.w + 1) * 0.5) * bounds.width
        let y = CGFloat((clip.y / clip.w + 1) * 0.5) * bounds.height
        return NSPoint(x: x, y: y)
    }
    func drawLabel(_ text: String, at point: NSPoint, border: NSColor) {
        let attrs = textStyle(.white)
        let size = text.size(withAttributes: attrs)
        let rect = NSRect(x: point.x - size.width / 2 - 6, y: point.y + 8, width: size.width + 12, height: size.height + 6)
        NSColor.black.withAlphaComponent(0.62).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
        border.setStroke()
        NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).stroke()
        text.draw(at: NSPoint(x: rect.minX + 6, y: rect.minY + 3), withAttributes: attrs)
    }
    func textStyle(_ color: NSColor) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: color]
    }
}
final class ResourceBarView: NSView {
    weak var renderer: Renderer?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        guard let renderer else { return }
        NSColor.black.withAlphaComponent(0.66).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
        NSColor.systemYellow.withAlphaComponent(0.82).setStroke()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7).stroke()
        var x: CGFloat = 18
        for kind in 0..<Renderer.resourceTypeCount {
            drawResource(kind: kind, amount: renderer.resourceStock[kind], x: x)
            x += 126
        }
        drawPopulation(text: renderer.populationText(), x: x + 10)
        if let status = renderer.multiplayer?.statusText {
            drawNetworkStatus(status)
        }
    }
    func drawResource(kind: Int, amount: Int, x: CGFloat) {
        let y = bounds.midY - 11
        drawCube(at: NSPoint(x: x, y: y), color: Renderer.resourceNSColor(kind))
        let name = Renderer.resourceNames[kind].capitalized
        "\(name)  \(amount)".draw(at: NSPoint(x: x + 34, y: y + 2), withAttributes: textStyle(.white))
    }
    func drawPopulation(text: String, x: CGFloat) {
        let y = bounds.midY - 11
        NSColor(white: 0.86, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: x + 4, y: y + 1, width: 10, height: 10)).fill()
        NSBezierPath(roundedRect: NSRect(x: x + 1, y: y + 13, width: 16, height: 8), xRadius: 4, yRadius: 4).fill()
        "Pop  \(text)".draw(at: NSPoint(x: x + 34, y: y + 2), withAttributes: textStyle(.white))
    }
    func drawNetworkStatus(_ text: String) {
        let rect = NSRect(x: bounds.maxX - 176, y: bounds.midY - 11, width: 158, height: 22)
        NSColor(white: 0.10, alpha: 0.92).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
        NSColor.systemCyan.withAlphaComponent(0.85).setStroke()
        NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).stroke()
        text.draw(in: rect.insetBy(dx: 7, dy: 3), withAttributes: smallTextStyle(.white))
    }
    func drawCube(at point: NSPoint, color: NSColor) {
        let rect = NSRect(x: point.x, y: point.y, width: 22, height: 22)
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).fill()
        NSColor.white.withAlphaComponent(0.18).setFill()
        NSBezierPath(rect: NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: 7)).fill()
        NSColor.black.withAlphaComponent(0.18).setFill()
        NSBezierPath(rect: NSRect(x: rect.maxX - 7, y: rect.minY, width: 7, height: rect.height)).fill()
    }
    func textStyle(_ color: NSColor) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: color]
    }
    func smallTextStyle(_ color: NSColor) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: color]
    }
}
final class GameView: MTKView {
    weak var renderer: Renderer?
    var dragStart: NSPoint?
    var dragToggle = false
    var selectionBox: NSView?
    var trackingArea: NSTrackingArea?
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
    }
    override func updateTrackingAreas() {
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingArea = area
        super.updateTrackingAreas()
    }
    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        renderer?.updateBuildPreview(at: point, in: bounds.size)
        updateCursor(at: point)
    }
    override func mouseExited(with event: NSEvent) {
        renderer?.clearBuildPreview()
        NSCursor.arrow.set()
    }
    func updateCursor(at point: NSPoint) {
        if renderer?.shouldShowAttackCursor(at: point, in: bounds.size) == true {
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
            dragStart = nil
            selectionBox?.removeFromSuperview(); selectionBox = nil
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
        if renderer?.handleMapEditorKey(event.charactersIgnoringModifiers) == true { return }
        if event.keyCode == 53 {
            renderer?.deselectAll()
        } else {
            renderer?.setKey(event.charactersIgnoringModifiers, down: true)
        }
    }
    override func keyUp(with event: NSEvent) { renderer?.setKey(event.charactersIgnoringModifiers, down: false) }
}
