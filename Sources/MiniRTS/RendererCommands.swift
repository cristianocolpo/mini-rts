import AppKit
import simd

extension Renderer {
    func setKey(_ text: String?, down: Bool) {
        guard let key = text?.lowercased(), ["w", "a", "s", "d", "q", "e", "z", "x"].contains(key) else {
            return
        }
        if down {
            keys.insert(key)
        } else {
            keys.remove(key)
        }
    }
    func handleMapEditorKey(_ text: String?) -> Bool {
        guard let key = text?.lowercased(), !key.isEmpty else { return false }
        if isNetworkClient && key == "m" { return true }
        if key == "m" {
            mapEditorEnabled.toggle()
            pendingCommand = -1
            clearBuildPreview()
            unitSummary?.needsDisplay = true
            minimap?.needsDisplay = true
            worldLabels?.needsDisplay = true
            return true
        }
        guard mapEditorEnabled else { return false }
        if key == "1" { mapBrush = Renderer.mapBrushWater }
        else if key == "2" { mapBrush = Renderer.mapBrushRaise }
        else if key == "3" { mapBrush = Renderer.mapBrushLower }
        else if key == "4" { mapBrush = Renderer.mapBrushRock }
        else if key == "5" { mapBrush = Renderer.mapBrushErase }
        else if key == "[" { mapBrushRadius = max(1, mapBrushRadius - 1) }
        else if key == "]" { mapBrushRadius = min(8, mapBrushRadius + 1) }
        else { return false }
        worldLabels?.needsDisplay = true
        return true
    }
    func mapBrushName() -> String {
        Renderer.mapBrushNames[max(0, min(Renderer.mapBrushNames.count - 1, mapBrush))]
    }
    func paintMap(at point: NSPoint, in size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let ray = makeRay(from: point, in: size)
        guard let hit = rayHitsPlane(origin: ray.origin, direction: ray.direction) else { return }
        let center = Renderer.cellFor(hit)
        let cx = Renderer.cellX(center)
        let cz = Renderer.cellZ(center)
        var changed = false
        let r2 = mapBrushRadius * mapBrushRadius
        for z in max(0, cz - mapBrushRadius)...min(Renderer.gridSize - 1, cz + mapBrushRadius) {
            for x in max(0, cx - mapBrushRadius)...min(Renderer.gridSize - 1, cx + mapBrushRadius) {
                let dx = x - cx
                let dz = z - cz
                if dx * dx + dz * dz <= r2 {
                    changed = applyMapBrush(to: Renderer.index(x: x, z: z)) || changed
                }
            }
        }
        guard changed else { return }
        terrainBufferDirty = true
        fogBufferDirty = true
        refreshBlockedCells()
        rebuildFlows()
        updatePathBuffer()
        minimap?.needsDisplay = true
        worldLabels?.needsDisplay = true
    }
    func applyMapBrush(to cell: Int) -> Bool {
        guard terrainHeights.indices.contains(cell), !mapCellIsProtected(cell) else { return false }
        let oldHeight = terrainHeights[cell]
        let oldWater = terrainWater[cell]
        let oldObstacle = terrainObstacles[cell]
        if mapBrush == Renderer.mapBrushWater {
            terrainWater[cell] = true
            terrainHeights[cell] = Renderer.terrainMinHeight
            terrainObstacles[cell] = 0
        } else if mapBrush == Renderer.mapBrushRaise {
            terrainWater[cell] = false
            terrainHeights[cell] = min(Renderer.terrainMaxHeight, terrainHeights[cell] + 1)
        } else if mapBrush == Renderer.mapBrushLower {
            terrainWater[cell] = false
            terrainHeights[cell] = max(Renderer.terrainMinHeight, terrainHeights[cell] - 1)
            if terrainHeights[cell] < 0 { terrainObstacles[cell] = 0 }
        } else if mapBrush == Renderer.mapBrushRock {
            terrainWater[cell] = false
            terrainHeights[cell] = max(0, terrainHeights[cell])
            terrainObstacles[cell] = 1
        } else if mapBrush == Renderer.mapBrushErase {
            terrainWater[cell] = false
            terrainHeights[cell] = 0
            terrainObstacles[cell] = 0
        }
        return oldHeight != terrainHeights[cell] || oldWater != terrainWater[cell] || oldObstacle != terrainObstacles[cell]
    }
    func mapCellIsProtected(_ cell: Int) -> Bool {
        if buildingCells.contains(cell) || resourceCells.contains(cell) || obstacleCells.contains(cell) { return true }
        return units.contains { $0.health > 0 && $0.garrisonedIn < 0 && Renderer.cellFor($0.position) == cell }
    }
    func click(at point: NSPoint, in size: CGSize, toggle: Bool) {
        guard size.width > 0, size.height > 0 else {
            return
        }
        updateBuildPreview(at: point, in: size)
        if isNetworkClient {
            networkClick(at: point, in: size, toggle: toggle)
            return
        }
        let ray = makeRay(from: point, in: size)
        if keys.contains("a"), hasSelectedUnits() {
            pendingCommand = -1
            clearBuildPreview()
            if let enemy = hitUnit(origin: ray.origin, direction: ray.direction, enemy: true) {
                setGroupPath(to: units[enemy].position, attackMove: true, attackTarget: enemy)
            } else if let target = rayHitsPlane(origin: ray.origin, direction: ray.direction) {
                setGroupPath(to: target, attackMove: true)
            }
            return
        }
        if hasSelectedUnits(), let enemy = hitUnit(origin: ray.origin, direction: ray.direction, enemy: true) {
            pendingCommand = -1
            clearBuildPreview()
            setGroupPath(to: units[enemy].position, attackMove: true, attackTarget: enemy)
            return
        }
        if hasSelectedUnits(), let enemyBuilding = hitBuilding(origin: ray.origin, direction: ray.direction, enemy: true) {
            pendingCommand = -1
            clearBuildPreview()
            setGroupPath(to: buildings[enemyBuilding].position, attackMove: true)
            return
        }
        if let index = hitUnit(origin: ray.origin, direction: ray.direction, enemy: false),
           units[index].faction == Renderer.playerFaction {
            pendingCommand = -1
            clearBuildPreview()
            clearBuildingSelection()
            if toggle {
                units[index].selected.toggle()
            } else {
                for i in units.indices where units[i].faction == Renderer.playerFaction { units[i].selected = i == index }
            }
            updatePathBuffer()
            unitSummary?.needsDisplay = true
            return
        }
        if pendingCommand >= 0, hasSelectedUnits(),
           let target = rayHitsPlane(origin: ray.origin, direction: ray.direction) {
            issueGroundCommand(to: target)
            return
        }
        if let resource = hitResource(origin: ray.origin, direction: ray.direction),
           assignSelectedWorkers(to: resource) {
            return
        }
        if let index = hitBuilding(origin: ray.origin, direction: ray.direction, enemy: false) {
            if hasSelectedUnits(), garrisonSelectedUnits(in: index) {
                return
            }
            selectBuilding(index)
            return
        }
        if hasSelectedUnits(),
           let target = rayHitsPlane(origin: ray.origin, direction: ray.direction) {
            issueGroundCommand(to: target)
        }
    }
    func selectUnits(in rect: NSRect, size: CGSize, additive: Bool) {
        let vp = viewProjection(aspect: Float(size.width / size.height))
        pendingCommand = -1
        clearBuildPreview()
        clearBuildingSelection()
        if !additive { for i in units.indices { units[i].selected = false } }
        for i in units.indices where isFriendlyAlive(i) {
            if rect.contains(project(units[i].position, size: size, viewProjection: vp)) {
                units[i].selected = true
            }
        }
        updatePathBuffer()
        unitSummary?.needsDisplay = true
    }
    func selectUnitType(_ kind: Int) {
        pendingCommand = -1
        clearBuildPreview()
        clearBuildingSelection()
        let selected = units.indices.filter { isFriendlyAlive($0) && units[$0].selected }
        if selected.contains(where: { units[$0].kind == kind }) {
            let selectedSet = Set(selected)
            for i in units.indices { units[i].selected = selectedSet.contains(i) && units[i].kind == kind }
        } else {
            for i in units.indices { units[i].selected = isFriendlyAlive(i) && units[i].kind == kind }
        }
        updatePathBuffer()
        unitSummary?.needsDisplay = true
    }
    func deselectAll() {
        pendingCommand = -1
        clearBuildPreview()
        for i in units.indices { units[i].selected = false }
        clearBuildingSelection()
        updatePathBuffer()
        unitSummary?.needsDisplay = true
        minimap?.needsDisplay = true
    }
    func unitCount(kind: Int) -> Int {
        units.reduce(0) { $0 + ($1.faction == Renderer.playerFaction && $1.health > 0 && $1.kind == kind ? 1 : 0) }
    }
    func selectedCount(kind: Int) -> Int {
        units.reduce(0) { $0 + ($1.faction == Renderer.playerFaction && $1.health > 0 && $1.garrisonedIn < 0 && $1.kind == kind && $1.selected ? 1 : 0) }
    }
    func selectedUnitCount() -> Int {
        units.reduce(0) { $0 + ($1.faction == Renderer.playerFaction && $1.health > 0 && $1.garrisonedIn < 0 && $1.selected ? 1 : 0) }
    }
    func currentPopulation() -> Int {
        units.reduce(0) { $0 + ($1.faction == Renderer.playerFaction && $1.health > 0 ? 1 : 0) }
    }
    func queuedPopulation() -> Int {
        buildings.reduce(0) { $0 + ($1.faction == Renderer.playerFaction ? $1.productionQueue.count : 0) }
    }
    func usedPopulation() -> Int {
        currentPopulation() + queuedPopulation()
    }
    func populationText() -> String {
        "\(usedPopulation())/\(populationCap)"
    }
    func resourceStockText() -> String {
        Renderer.resourceNames.indices.map { "\(Renderer.resourceNames[$0]) \(resourceStock[$0])" }.joined(separator: " ")
    }
    func costText(_ cost: [Int]) -> String {
        cost.indices.compactMap { cost[$0] > 0 ? "\(cost[$0]) \(Renderer.resourceNames[$0])" : nil }.joined(separator: " ")
    }
    func missingCostText(_ cost: [Int]) -> String {
        let parts = cost.indices.compactMap { index -> String? in
            let missing = cost[index] - resourceStock[index]
            return missing > 0 ? "\(missing) \(Renderer.resourceNames[index])" : nil
        }
        return parts.isEmpty ? "" : "manca \(parts.joined(separator: " "))"
    }
    func canPayCost(_ cost: [Int]) -> Bool {
        for i in 0..<Renderer.resourceTypeCount where resourceStock[i] < cost[i] {
            return false
        }
        return true
    }
    func payCost(_ cost: [Int]) {
        for i in 0..<Renderer.resourceTypeCount {
            resourceStock[i] -= cost[i]
            factionResourceStock[Renderer.playerFaction][i] = resourceStock[i]
            matchLogger?.logResourceChange(kind: i, delta: -cost[i], value: resourceStock[i])
        }
        resourceBar?.needsDisplay = true
    }
    func refundCost(_ cost: [Int]) {
        for i in 0..<Renderer.resourceTypeCount {
            resourceStock[i] += cost[i]
            factionResourceStock[Renderer.playerFaction][i] = resourceStock[i]
            matchLogger?.logResourceChange(kind: i, delta: cost[i], value: resourceStock[i])
        }
        resourceBar?.needsDisplay = true
    }
    func unitCostText(_ kind: Int) -> String {
        costText(Renderer.unitCost[kind])
    }
    func canPayUnit(_ kind: Int) -> Bool {
        canPayCost(Renderer.unitCost[kind])
    }
    func payUnit(_ kind: Int) {
        payCost(Renderer.unitCost[kind])
    }
    func unitLevelText(_ kind: Int) -> String {
        "Lv \(unitUpgradeLevels[Renderer.clampedUnitKind(kind)])"
    }
    func unitUpgradeCost(_ kind: Int) -> [Int] {
        let level = unitUpgradeLevels[Renderer.clampedUnitKind(kind)]
        return Renderer.unitUpgradeBaseCost[Renderer.clampedUnitKind(kind)].map { $0 * level }
    }
    func unitUpgradeCostText(_ kind: Int) -> String {
        costText(unitUpgradeCost(kind))
    }
    func selectedBuildingCanUpgradeUnit(_ kind: Int) -> Bool {
        let kind = Renderer.clampedUnitKind(kind)
        guard selectedBuildingCanProduce(kind),
              unitUpgradeLevels[kind] < Renderer.maxUnitUpgradeLevel else { return false }
        return canPayCost(unitUpgradeCost(kind))
    }
    func selectedBuildingUnitUpgradeText(_ kind: Int) -> String {
        let kind = Renderer.clampedUnitKind(kind)
        guard selectedBuildingCanProduce(kind) else { return "" }
        if unitUpgradeLevels[kind] >= Renderer.maxUnitUpgradeLevel { return "Upgrade: livello massimo" }
        let cost = unitUpgradeCostText(kind)
        let missing = missingCostText(unitUpgradeCost(kind))
        return missing.isEmpty ? "Upgrade Lv \(unitUpgradeLevels[kind] + 1): \(cost)" : "Upgrade: \(missing)"
    }
    func unitUpgradeButtonText(_ kind: Int) -> String {
        let kind = Renderer.clampedUnitKind(kind)
        return unitUpgradeLevels[kind] >= Renderer.maxUnitUpgradeLevel ? "Max" : "Upg Lv \(unitUpgradeLevels[kind] + 1)"
    }
    func upgradeUnit(kind: Int) {
        let kind = Renderer.clampedUnitKind(kind)
        if isNetworkClient {
            guard selectedBuildingCanUpgradeUnit(kind) else { return }
            multiplayer?.sendCommand(MultiplayerCommand(kind: "unitUpgrade", unitKind: kind, building: selectedBuildingIndex() ?? -1))
            return
        }
        guard selectedBuildingCanUpgradeUnit(kind) else { return }
        payCost(unitUpgradeCost(kind))
        unitUpgradeLevels[kind] += 1
        unitSummary?.needsDisplay = true
        resourceBar?.needsDisplay = true
    }
    func friendlyDamage(kind: Int) -> Float {
        let level = unitUpgradeLevels[Renderer.clampedUnitKind(kind)]
        return Renderer.friendlyDamage * (1 + Float(level - 1) * 0.25)
    }
    func workerCapacity(for unit: Int) -> Int {
        guard units.indices.contains(unit) else { return Renderer.workerCapacity }
        let level = unitUpgradeLevels[Renderer.clampedUnitKind(units[unit].kind)]
        return Renderer.workerCapacity + (level - 1) * 4
    }
    func harvestSeconds(for unit: Int) -> Float {
        guard units.indices.contains(unit) else { return Renderer.harvestSeconds }
        let level = unitUpgradeLevels[Renderer.clampedUnitKind(units[unit].kind)]
        return max(0.35, Renderer.harvestSeconds - Float(level - 1) * 0.12)
    }
    func buildingCostText(_ kind: Int) -> String {
        costText(Renderer.buildingCost[kind])
    }
    func canPayBuilding(_ kind: Int) -> Bool {
        canPayCost(Renderer.buildingCost[kind])
    }
    func payBuilding(_ kind: Int) {
        payCost(Renderer.buildingCost[kind])
    }
    func occupiedCells(excluding excluded: Set<Int> = []) -> Set<Int> {
        var cells = blockedCells
        for i in units.indices where units[i].health > 0 && units[i].garrisonedIn < 0 && !excluded.contains(i) {
            cells.insert(Renderer.cellFor(units[i].position))
            if let next = units[i].path.first { cells.insert(Renderer.cellFor(next)) }
            if units[i].goal >= 0 { cells.insert(units[i].goal) }
        }
        return cells
    }
    func refreshBlockedCells() {
        buildingCells = Renderer.makeBuildingCells(buildings)
        let terrainBlocked = Renderer.makeTerrainBlockedCells(heights: terrainHeights, water: terrainWater, obstacles: terrainObstacles)
        blockedCells = Set(obstacleCells + buildingCells + resourceCells + terrainBlocked)
        terrainBufferDirty = true
    }
    func buildCellsAreFree(center: Int, occupied: Set<Int>) -> Bool {
        let cells = Renderer.footprintCells(center: center, footprint: Renderer.buildingFootprint)
        guard cells.count == Renderer.buildingFootprint * Renderer.buildingFootprint else { return false }
        return cells.allSatisfy { !occupied.contains($0) }
    }
    func updateBuildPreview(at point: NSPoint, in size: CGSize) {
        guard let kind = buildKind(for: pendingCommand),
              size.width > 0,
              size.height > 0,
              !mapEditorEnabled else {
            clearBuildPreview()
            return
        }
        let ray = makeRay(from: point, in: size)
        guard let hit = rayHitsPlane(origin: ray.origin, direction: ray.direction) else {
            clearBuildPreview()
            return
        }
        let cell = Renderer.cellFor(hit)
        buildPreviewKind = kind
        buildPreviewCell = cell
        buildPreviewValid = buildings.count < Renderer.maxBuildingCount &&
            !selectedWorkers().isEmpty &&
            canPayBuilding(kind) &&
            buildCellsAreFree(center: cell, occupied: occupiedCells())
    }
    func clearBuildPreview() {
        buildPreviewCell = -1
        buildPreviewKind = -1
        buildPreviewValid = false
    }
    func nearestBuildCell(to point: SIMD3<Float>) -> Int? {
        let start = Renderer.cellFor(point)
        let occupied = occupiedCells()
        var queue = [start]
        var seen: Set<Int> = [start]
        var head = 0
        while head < queue.count {
            let cell = queue[head]
            head += 1
            if buildCellsAreFree(center: cell, occupied: occupied) { return cell }
            for next in Renderer.neighbors(of: cell) where !seen.contains(next) {
                seen.insert(next)
                queue.append(next)
            }
        }
        return nil
    }
    func placeBuilding(kind: Int, near point: SIMD3<Float>) {
        placeBuilding(kind: kind, at: Renderer.cellFor(point))
    }
    func placeBuilding(kind: Int, at cell: Int) {
        guard buildings.count < Renderer.maxBuildingCount,
              !selectedWorkers().isEmpty,
              canPayBuilding(kind),
              buildCellsAreFree(center: cell, occupied: occupiedCells()) else { return }
        payBuilding(kind)
        clearBuildPreview()
        clearBuildingSelection()
        for i in units.indices { units[i].selected = false }
        buildings.append(Building(position: Renderer.cellCenter(cell), kind: kind, selected: true))
        matchLogger?.logConstruction(kind: kind)
        refreshBlockedCells()
        rebuildFlows()
        updatePathBuffer()
        unitSummary?.needsDisplay = true
        minimap?.needsDisplay = true
    }
    func isFriendlyAlive(_ i: Int) -> Bool {
        units[i].faction == Renderer.playerFaction && units[i].health > 0 && units[i].garrisonedIn < 0
    }
    func hasSelectedUnits() -> Bool {
        units.contains { $0.faction == Renderer.playerFaction && $0.health > 0 && $0.selected }
    }
    func shouldShowAttackCursor(at point: NSPoint, in size: CGSize) -> Bool {
        guard !mapEditorEnabled, size.width > 0, size.height > 0, hasSelectedUnits() else {
            return false
        }
        if pendingCommand == Renderer.commandAttackMove { return true }
        let ray = makeRay(from: point, in: size)
        return hitUnit(origin: ray.origin, direction: ray.direction, enemy: true) != nil
    }
    func selectedBuildingIndex() -> Int? {
        buildings.firstIndex { !$0.enemy && $0.selected }
    }
    func selectedBuildingName() -> String? {
        guard let index = selectedBuildingIndex() else { return nil }
        return Renderer.buildingNames[buildings[index].kind]
    }
    func selectedBuildingCanProduce(_ unitKind: Int) -> Bool {
        guard let index = selectedBuildingIndex() else { return false }
        return Renderer.buildingProduces[buildings[index].kind].contains(unitKind)
    }
    func producerName(for unitKind: Int) -> String {
        for kind in Renderer.buildingProduces.indices where Renderer.buildingProduces[kind].contains(unitKind) {
            return Renderer.buildingNames[kind]
        }
        return "edificio"
    }
    func selectedBuildingCanQueue(_ unitKind: Int) -> Bool {
        guard let index = selectedBuildingIndex(),
              selectedBuildingCanProduce(unitKind),
              buildings[index].health > 0,
              buildings[index].productionQueue.count < Renderer.productionQueueLimit,
              units.count < Renderer.maxUnitCount,
              canPayUnit(unitKind) else { return false }
        return usedPopulation() < populationCap
    }
    func selectedBuildingProduceStatus(_ unitKind: Int) -> String {
        guard let index = selectedBuildingIndex(), let name = selectedBuildingName() else { return "" }
        let cost = unitCostText(unitKind)
        if !selectedBuildingCanProduce(unitKind) { return "\(cost)  serve \(producerName(for: unitKind))" }
        if buildings[index].health <= 0 { return "\(cost)  edificio distrutto" }
        if buildings[index].productionQueue.count >= Renderer.productionQueueLimit { return "\(cost)  coda piena" }
        if !canPayUnit(unitKind) { return "\(cost)  \(missingCostText(Renderer.unitCost[unitKind]))" }
        if usedPopulation() >= populationCap { return "\(cost)  pop piena \(populationText())" }
        if units.count >= Renderer.maxUnitCount { return "\(cost)  limite unità" }
        return "\(cost)  accoda in \(name)"
    }
    func selectedBuildingProduceReason(_ unitKind: Int) -> String {
        guard let index = selectedBuildingIndex(), let name = selectedBuildingName() else { return "" }
        if !selectedBuildingCanProduce(unitKind) { return "serve \(producerName(for: unitKind))" }
        if buildings[index].health <= 0 { return "edificio distrutto" }
        if buildings[index].productionQueue.count >= Renderer.productionQueueLimit { return "coda piena" }
        if !canPayUnit(unitKind) { return "risorse insufficienti" }
        if usedPopulation() >= populationCap { return "pop piena \(populationText())" }
        if units.count >= Renderer.maxUnitCount { return "limite unità" }
        return "accoda in \(name)"
    }
    func selectedBuildingTitleText() -> String {
        guard let index = selectedBuildingIndex() else { return "" }
        return "\(Renderer.buildingNames[buildings[index].kind]) Lv \(buildings[index].level)"
    }
    func buildingUpgradeCost(_ index: Int) -> [Int] {
        let kind = buildings[index].kind
        return Renderer.buildingUpgradeBaseCost[kind].map { $0 * buildings[index].level }
    }
    func selectedBuildingUpgradeText() -> String {
        guard let index = selectedBuildingIndex() else { return "" }
        if buildings[index].level >= Renderer.maxBuildingLevel { return "Upgrade: livello massimo" }
        let missing = missingCostText(buildingUpgradeCost(index))
        if !missing.isEmpty { return "Upgrade: \(missing)" }
        return "Upgrade Lv \(buildings[index].level + 1): \(costText(buildingUpgradeCost(index)))"
    }
    func selectedBuildingUpgradeTitleText() -> String {
        guard let index = selectedBuildingIndex() else { return "" }
        if buildings[index].level >= Renderer.maxBuildingLevel { return "Upgrade" }
        return "Upgrade Lv \(buildings[index].level + 1)"
    }
    func selectedBuildingUpgradeCost() -> [Int] {
        guard let index = selectedBuildingIndex(), buildings[index].level < Renderer.maxBuildingLevel else {
            return Array(repeating: 0, count: Renderer.resourceTypeCount)
        }
        return buildingUpgradeCost(index)
    }
    func selectedBuildingUpgradeReasonText() -> String {
        guard let index = selectedBuildingIndex() else { return "" }
        if buildings[index].level >= Renderer.maxBuildingLevel { return "livello massimo" }
        return missingCostText(buildingUpgradeCost(index)).isEmpty ? "" : "risorse insufficienti"
    }
    func selectedBuildingUpgradeButtonText() -> String {
        guard let index = selectedBuildingIndex(), buildings[index].level < Renderer.maxBuildingLevel else { return "Max" }
        return buildings[index].kind == 0 ? "Upgrade +Pop" : "Upgrade"
    }
    func selectedBuildingCanUpgrade() -> Bool {
        guard let index = selectedBuildingIndex(), buildings[index].level < Renderer.maxBuildingLevel else { return false }
        return canPayCost(buildingUpgradeCost(index))
    }
    func upgradeSelectedBuilding() {
        if isNetworkClient {
            guard let index = selectedBuildingIndex(), selectedBuildingCanUpgrade() else { return }
            multiplayer?.sendCommand(MultiplayerCommand(kind: "upgrade", building: index))
            return
        }
        guard let index = selectedBuildingIndex(), selectedBuildingCanUpgrade() else { return }
        let wasBase = buildings[index].kind == 0
        payCost(buildingUpgradeCost(index))
        buildings[index].level += 1
        buildings[index].health = min(1, buildings[index].health + 0.25)
        if wasBase {
            populationCap += Renderer.populationUpgradeAmount
            factionPopulationCaps[Renderer.playerFaction] = populationCap
        }
        unitSummary?.needsDisplay = true
        resourceBar?.needsDisplay = true
        minimap?.needsDisplay = true
    }
    func selectedBuildingHealthText() -> String {
        guard let index = selectedBuildingIndex() else { return "" }
        let maxHP = Int(buildingMaxHitPoints(index))
        let hp = Int(ceil(max(0, buildings[index].health) * Float(maxHP)))
        return "Vita \(hp)/\(maxHP)"
    }
    func selectedBuildingCombatText() -> String {
        guard let index = selectedBuildingIndex() else { return "" }
        return "Dif \(buildingDefensePoints(index))  Att \(buildingAttackPoints(index))"
    }
    func selectedBuildingGarrisonText() -> String {
        guard let index = selectedBuildingIndex() else { return "" }
        let count = buildingGarrisonCount(index)
        return "Dentro \(count)/\(buildingCapacity(index))"
    }
    func selectedBuildingQueueText() -> String {
        guard let index = selectedBuildingIndex() else { return "" }
        let queue = buildings[index].productionQueue.map { unitName($0) }.joined(separator: ", ")
        if queue.isEmpty { return "Coda: -" }
        return String(format: "Coda %.1fs: %@", max(0, buildings[index].productionTimer), queue)
    }
    func selectedBuildingQueueKinds() -> [Int] {
        guard let index = selectedBuildingIndex() else { return [] }
        return buildings[index].productionQueue
    }
    func cancelSelectedBuildingQueue() {
        if isNetworkClient {
            guard let index = selectedBuildingIndex(), !buildings[index].productionQueue.isEmpty else { return }
            multiplayer?.sendCommand(MultiplayerCommand(kind: "cancelQueue", building: index))
            return
        }
        guard let index = selectedBuildingIndex(), !buildings[index].productionQueue.isEmpty else { return }
        let kind = buildings[index].productionQueue.removeLast()
        refundCost(Renderer.unitCost[kind])
        if buildings[index].productionQueue.isEmpty { buildings[index].productionTimer = 0 }
        unitSummary?.needsDisplay = true
        resourceBar?.needsDisplay = true
    }
    func selectedBuildingHasGarrison() -> Bool {
        guard let index = selectedBuildingIndex() else { return false }
        return buildingGarrisonCount(index) > 0
    }
    func buildingGarrisonCount(_ index: Int) -> Int {
        buildings[index].garrison.reduce(0) { $0 + (units[$1].health > 0 && units[$1].garrisonedIn == index ? 1 : 0) }
    }
    func buildingGarrisonSummary(_ index: Int) -> String {
        var counts = Array(repeating: 0, count: Renderer.unitTypeCount)
        for unitIndex in buildings[index].garrison where units[unitIndex].health > 0 && units[unitIndex].garrisonedIn == index {
            counts[units[unitIndex].kind] += 1
        }
        let parts = counts.indices.compactMap { counts[$0] > 0 ? "\(unitName($0)) \(counts[$0])" : nil }
        return parts.isEmpty ? "-" : parts.joined(separator: ", ")
    }
    func buildingAttackPoints(_ index: Int) -> Int {
        Renderer.buildingBaseAttack[buildings[index].kind] + buildingGarrisonCount(index) + max(0, buildings[index].level - 1)
    }
    func buildingDefensePoints(_ index: Int) -> Int {
        Renderer.buildingDefense[buildings[index].kind] + max(0, buildings[index].level - 1)
    }
    func buildingCapacity(_ index: Int) -> Int {
        Renderer.buildingCapacity[buildings[index].kind] + max(0, buildings[index].level - 1) * 2
    }
    func buildingMaxHitPoints(_ index: Int) -> Float {
        let kind = buildings[index].kind
        return Renderer.buildingHitPoints[kind] * (1 + Float(max(0, buildings[index].level - 1)) * 0.25)
    }
    func unitBuildTime(_ unitKind: Int, in buildingIndex: Int) -> Float {
        let speed = 1 + Float(max(0, buildings[buildingIndex].level - 1)) * 0.15
        return Renderer.unitBuildTime[unitKind] / speed
    }
    func clearBuildingSelection() {
        for i in buildings.indices { buildings[i].selected = false }
    }
    func selectBuilding(_ index: Int) {
        guard buildings.indices.contains(index), !buildings[index].enemy, buildings[index].health > 0 else { return }
        pendingCommand = -1
        clearBuildPreview()
        for i in units.indices { units[i].selected = false }
        for i in buildings.indices { buildings[i].selected = i == index }
        updatePathBuffer()
        unitSummary?.needsDisplay = true
        minimap?.needsDisplay = true
    }
    func produceUnit(kind: Int) {
        if isNetworkClient {
            guard let buildingIndex = selectedBuildingIndex(), selectedBuildingCanQueue(kind) else { return }
            multiplayer?.sendCommand(MultiplayerCommand(kind: "produce", unitKind: kind, building: buildingIndex))
            return
        }
        guard let buildingIndex = selectedBuildingIndex(),
              selectedBuildingCanQueue(kind) else { return }
        payUnit(kind)
        buildings[buildingIndex].productionQueue.append(kind)
        if buildings[buildingIndex].productionQueue.count == 1 {
            buildings[buildingIndex].productionTimer = unitBuildTime(kind, in: buildingIndex)
        }
        unitSummary?.needsDisplay = true
        resourceBar?.needsDisplay = true
    }
    func garrisonSelectedUnits(in buildingIndex: Int) -> Bool {
        guard buildings.indices.contains(buildingIndex), buildings[buildingIndex].health > 0 else { return false }
        let capacity = buildingCapacity(buildingIndex)
        let space = capacity - buildingGarrisonCount(buildingIndex)
        guard space > 0 else { return false }
        let selected = units.indices.filter { isFriendlyAlive($0) && units[$0].selected }.sorted {
            simd_distance(units[$0].position, buildings[buildingIndex].position) < simd_distance(units[$1].position, buildings[buildingIndex].position)
        }
        guard !selected.isEmpty else { return false }
        let chosen = Array(selected.prefix(space))
        let order = nextOrder
        nextOrder += 1
        var reserved = occupiedCells(excluding: Set(chosen))
        let goals = formationGoals(count: chosen.count, target: buildings[buildingIndex].position, reserved: &reserved)
        guard !goals.isEmpty else { return false }
        for (i, goal) in zip(chosen, goals) {
            units[i].goal = goal
            units[i].order = order
            units[i].lastCell = -1
            units[i].waitFrames = 0
            units[i].path = []
            units[i].attackMove = false
            units[i].attackTarget = -1
            units[i].holdPosition = false
            units[i].patrolStart = -1
            units[i].patrolEnd = -1
            units[i].resourceTarget = -1
            units[i].carrying = 0
            units[i].carryingKind = -1
            units[i].harvestTimer = 0
            units[i].returningResource = false
            units[i].garrisonTarget = buildingIndex
        }
        selectBuilding(buildingIndex)
        rebuildFlows()
        updatePathBuffer()
        return true
    }
    func ejectSelectedBuildingGarrison() {
        if isNetworkClient {
            guard let index = selectedBuildingIndex(), selectedBuildingHasGarrison() else { return }
            multiplayer?.sendCommand(MultiplayerCommand(kind: "eject", building: index))
            return
        }
        guard let buildingIndex = selectedBuildingIndex() else { return }
        var remaining: [Int] = []
        var reserved = occupiedCells()
        var ejected: [Int] = []
        let from = Renderer.cellFor(buildings[buildingIndex].position)
        for unitIndex in buildings[buildingIndex].garrison {
            guard units.indices.contains(unitIndex),
                  units[unitIndex].health > 0,
                  units[unitIndex].garrisonedIn == buildingIndex else { continue }
            guard let cell = nearestFreeCell(to: from, reserved: reserved) else {
                remaining.append(unitIndex)
                continue
            }
            units[unitIndex].garrisonedIn = -1
            clearOrder(for: unitIndex)
            units[unitIndex].position = Renderer.cellCenter(cell)
            units[unitIndex].selected = true
            reserved.insert(cell)
            ejected.append(unitIndex)
        }
        guard !ejected.isEmpty else {
            buildings[buildingIndex].garrison = remaining
            unitSummary?.needsDisplay = true
            return
        }
        buildings[buildingIndex].garrison = remaining
        clearBuildingSelection()
        for i in units.indices where !ejected.contains(i) { units[i].selected = false }
        rebuildFlows()
        updatePathBuffer()
        unitSummary?.needsDisplay = true
        minimap?.needsDisplay = true
    }
    func spawnUnit(kind: Int, from buildingIndex: Int) -> Bool {
        guard units.count < Renderer.maxUnitCount, buildings.indices.contains(buildingIndex), buildings[buildingIndex].health > 0 else { return false }
        let spawnFrom = Renderer.cellFor(buildings[buildingIndex].position)
        guard let cell = nearestFreeCell(to: spawnFrom, reserved: occupiedCells()) else { return false }
        var unit = Unit(position: Renderer.cellCenter(cell), kind: kind)
        unit.faction = buildings[buildingIndex].faction
        unit.enemy = isHostileToPlayer(unit.faction)
        units.append(unit)
        matchLogger?.logRecruit(kind: kind, faction: unit.enemy ? "enemy" : "player")
        return true
    }
    func selectedWorkers() -> [Int] {
        units.indices.filter { isFriendlyAlive($0) && units[$0].selected && units[$0].kind == Renderer.workerKind }
    }
    func basePosition() -> SIMD3<Float>? {
        buildings.first { !$0.enemy && $0.kind == 0 && $0.health > 0 }?.position
    }
    func assignSelectedWorkers(to resource: Int) -> Bool {
        guard resourceNodes.indices.contains(resource), resourceNodes[resource].amount > 0 else { return false }
        let workers = selectedWorkers()
        guard !workers.isEmpty else { return false }
        pendingCommand = -1
        let workerSet = Set(workers)
        var reserved = occupiedCells(excluding: workerSet)
        let emptyWorkers = workers.filter { units[$0].carrying == 0 }
        let loadedWorkers = workers.filter { units[$0].carrying > 0 }
        setWorkerGoals(emptyWorkers, near: resourceNodes[resource].position, resource: resource, returning: false, reserved: &reserved)
        if let base = basePosition() {
            setWorkerGoals(loadedWorkers, near: base, resource: resource, returning: true, reserved: &reserved)
        }
        rebuildFlows()
        updatePathBuffer()
        unitSummary?.needsDisplay = true
        minimap?.needsDisplay = true
        return true
    }
    func setWorkerGoals(_ workers: [Int], near target: SIMD3<Float>, resource: Int, returning: Bool, reserved: inout Set<Int>) {
        guard !workers.isEmpty else { return }
        let sorted = workers.sorted { distanceSquared(units[$0].position, target) < distanceSquared(units[$1].position, target) }
        let goals = formationGoals(count: sorted.count, target: target, reserved: &reserved)
        guard !goals.isEmpty else { return }
        let order = workerOrder(resource: resource, returning: returning)
        for (i, goal) in zip(sorted, goals) {
            startWorkerGoal(i, goal: goal, order: order, resource: resource, returning: returning)
        }
    }
    func sendWorker(_ i: Int, near target: SIMD3<Float>, resource: Int, returning: Bool, reserved: inout Set<Int>) -> Bool {
        guard let goal = nearestFreeCell(to: Renderer.cellFor(target), reserved: reserved) else { return false }
        let order = workerOrder(resource: resource, returning: returning)
        startWorkerGoal(i, goal: goal, order: order, resource: resource, returning: returning)
        reserved.insert(goal)
        return true
    }
    func workerOrder(resource: Int, returning: Bool) -> Int {
        -10_000 - resource * 2 - (returning ? 0 : 1)
    }
    func startWorkerGoal(_ i: Int, goal: Int, order: Int, resource: Int, returning: Bool) {
        units[i].goal = goal
        units[i].order = order
        units[i].lastCell = -1
        units[i].waitFrames = 0
        units[i].path = []
        units[i].attackMove = false
        units[i].attackTarget = -1
        units[i].holdPosition = false
        units[i].patrolStart = -1
        units[i].patrolEnd = -1
        units[i].resourceTarget = resource
        units[i].harvestTimer = 0
        units[i].returningResource = returning
        units[i].garrisonTarget = -1
    }
    func commandIsHighlighted(_ command: Int) -> Bool {
        if pendingCommand == command { return true }
        if command == Renderer.commandHold {
            return units.contains { !$0.enemy && $0.health > 0 && $0.selected && $0.holdPosition }
        }
        if command == Renderer.commandAttackMove {
            return (keys.contains("a") && hasSelectedUnits()) || units.contains { !$0.enemy && $0.health > 0 && $0.selected && $0.attackMove }
        }
        if command == Renderer.commandPatrol {
            return units.contains { !$0.enemy && $0.health > 0 && $0.selected && $0.patrolEnd >= 0 }
        }
        return false
    }
    func buildKind(for command: Int) -> Int? {
        if command == Renderer.commandBuildBase { return 0 }
        if command == Renderer.commandBuildBarracks { return 1 }
        if command == Renderer.commandBuildTower { return 2 }
        return nil
    }
    func commandIsEnabled(_ command: Int) -> Bool {
        if let kind = buildKind(for: command) {
            return buildings.count < Renderer.maxBuildingCount && !selectedWorkers().isEmpty && canPayBuilding(kind)
        }
        return selectedUnitCount() > 0
    }
    func buildCommandStatusText(_ kind: Int) -> String {
        let cost = buildingCostText(kind)
        if buildings.count >= Renderer.maxBuildingCount { return "limite edifici" }
        let missing = missingCostText(Renderer.buildingCost[kind])
        if selectedWorkers().isEmpty {
            return missing.isEmpty ? "\(cost) serve worker" : "\(cost) worker + \(missing)"
        }
        if !missing.isEmpty { return "\(cost) \(missing)" }
        return cost
    }
    func buildCommandReason(_ kind: Int) -> String {
        if buildings.count >= Renderer.maxBuildingCount { return "limite edifici" }
        let missing = missingCostText(Renderer.buildingCost[kind])
        if selectedWorkers().isEmpty {
            return missing.isEmpty ? "serve worker" : "worker + risorse"
        }
        return missing.isEmpty ? "" : "risorse insufficienti"
    }
    func commandText(_ command: Int) -> String {
        if let kind = buildKind(for: command) {
            return "Costr. \(Renderer.buildingNames[kind])\n\(buildCommandStatusText(kind))"
        }
        return Renderer.commandNames[command]
    }
    func useCommand(_ command: Int) {
        guard commandIsEnabled(command) else {
            pendingCommand = -1
            clearBuildPreview()
            unitSummary?.needsDisplay = true
            return
        }
        if isNetworkClient && (command == Renderer.commandStop || command == Renderer.commandHold) {
            let kind = command == Renderer.commandHold ? "hold" : "stop"
            multiplayer?.sendCommand(MultiplayerCommand(kind: kind, units: selectedNetworkUnits()))
            clearBuildPreview()
            unitSummary?.needsDisplay = true
            return
        }
        if command == Renderer.commandStop || command == Renderer.commandHold {
            clearBuildPreview()
            stopSelectedUnits(hold: command == Renderer.commandHold)
        } else {
            pendingCommand = pendingCommand == command ? -1 : command
            if buildKind(for: pendingCommand) == nil { clearBuildPreview() }
            unitSummary?.needsDisplay = true
        }
    }
}
