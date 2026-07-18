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
        if multiplayer != nil && key == "m" { return true }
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
        else if key == "6" { mapBrush = Renderer.mapBrushResourceField }
        else if key == "7" { mapBrush = Renderer.mapBrushResourceForest }
        else if key == "8" { mapBrush = Renderer.mapBrushResourceStone }
        else if key == "9" { mapBrush = Renderer.mapBrushResourceGold }
        else if key == "0" { mapBrush = Renderer.mapBrushResourceLivestock }
        else if key == "o" { mapBrush = Renderer.mapBrushResourceOrchard }
        else if key == "p" { mapBrush = Renderer.mapBrushResourceFish }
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
        if let style = editorResourceStyle() {
            guard placeEditorResource(style: style, at: center) else { return }
            finishMapEdit()
            return
        }
        let resourcesChanged = mapBrush == Renderer.mapBrushErase
            && removeEditorResources(around: center, radius: mapBrushRadius)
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
        guard changed || resourcesChanged else { return }
        finishMapEdit()
    }
    func finishMapEdit() {
        terrainBufferDirty = true
        fogBufferDirty = true
        refreshBlockedCells()
        rebuildFlows()
        updatePathBuffer()
        minimapTextureDirty = true
        minimap?.needsDisplay = true
        worldLabels?.needsDisplay = true
    }
    func editorResourceStyle() -> Int? {
        let style = mapBrush - Renderer.mapBrushResourceStart
        return (0..<Renderer.resourceStyleCount).contains(style) ? style : nil
    }
    func editorResourceKind(for style: Int) -> Int {
        switch style {
        case Renderer.resourceForest: return Renderer.wood
        case Renderer.resourceStonePile: return Renderer.stone
        case Renderer.resourceGoldPile: return Renderer.gold
        default: return Renderer.food
        }
    }
    func placeEditorResource(style: Int, at center: Int) -> Bool {
        guard resourceNodes.count < Renderer.maxResourceCount else { return false }
        let cells = Renderer.footprintCells(center: center, footprint: Renderer.resourceFootprint)
        guard cells.count == Renderer.resourceFootprint * Renderer.resourceFootprint else { return false }
        let occupied = Set(obstacleCells + buildingCells + resourceCells)
        guard cells.allSatisfy({ !occupied.contains($0) }),
              !units.contains(where: {
                  $0.health > 0 && $0.garrisonedIn < 0 && cells.contains(Renderer.cellFor($0.position))
              }),
              !resourceNodes.contains(where: { cells.contains(Renderer.cellFor($0.position)) }) else {
            return false
        }
        if style == Renderer.resourceFishShoal {
            guard terrainWater[center] else { return false }
        } else {
            guard cells.allSatisfy({
                !terrainWater[$0] && terrainHeights[$0] < Renderer.mountainBlockHeight
                    && terrainObstacles[$0] == 0
            }) else { return false }
        }
        var position = Renderer.cellCenter(center)
        position.y = style == Renderer.resourceFishShoal ? 0 : terrainTileHeight(center)
        resourceNodes.append(ResourceNode(
            position: position,
            amount: Renderer.resourceAmount,
            kind: editorResourceKind(for: style),
            style: style
        ))
        resourceCells = Renderer.makeResourceCells(resourceNodes)
        return true
    }
    func removeEditorResources(around center: Int, radius: Int) -> Bool {
        let centerX = Renderer.cellX(center)
        let centerZ = Renderer.cellZ(center)
        let radiusSquared = (radius + 1) * (radius + 1)
        let removed = resourceNodes.indices.filter { index in
            let cell = Renderer.cellFor(resourceNodes[index].position)
            let dx = Renderer.cellX(cell) - centerX
            let dz = Renderer.cellZ(cell) - centerZ
            return dx * dx + dz * dz <= radiusSquared
        }
        guard !removed.isEmpty else { return false }
        let removedSet = Set(removed)
        for unit in units.indices where units[unit].resourceTarget >= 0 {
            let target = units[unit].resourceTarget
            if removedSet.contains(target) {
                let carried = units[unit].carrying
                let kind = units[unit].carryingKind
                if carried > 0, resourceStock.indices.contains(kind) {
                    resourceStock[kind] += carried
                    factionResourceStock[Renderer.playerFaction][kind] = resourceStock[kind]
                    matchLogger?.logResourceChange(kind: kind, delta: carried, value: resourceStock[kind])
                    resourceBar?.needsDisplay = true
                }
                clearOrder(for: unit)
            } else {
                units[unit].resourceTarget -= removed.filter { $0 < target }.count
            }
        }
        for index in removed.reversed() { resourceNodes.remove(at: index) }
        resourceCells = Renderer.makeResourceCells(resourceNodes)
        return true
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
        if resourceNodes.contains(where: { Renderer.cellFor($0.position) == cell }) { return true }
        return units.contains { $0.health > 0 && $0.garrisonedIn < 0 && Renderer.cellFor($0.position) == cell }
    }
    func click(at point: NSPoint, in size: CGSize, toggle: Bool) {
        guard size.width > 0, size.height > 0 else {
            return
        }
        updateBuildPreview(at: point, in: size)
        if usesSharedGameplay {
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
            if hasSelectedUnits() {
                if assignSelectedWorkers(toFoodBuilding: index) { return }
                if pendingGarrisonBuilding == index {
                    pendingGarrisonBuilding = -1
                    _ = garrisonSelectedUnits(in: index)
                } else {
                    pendingGarrisonBuilding = index
                }
                return
            }
            pendingGarrisonBuilding = -1
            selectBuilding(index)
            return
        }
        pendingGarrisonBuilding = -1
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
        pendingGarrisonBuilding = -1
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
        guard let index = selectedBuildingIndex(), buildingIsComplete(index),
              selectedBuildingCanProduce(kind),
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
        if usesSharedGameplay {
            guard selectedBuildingCanUpgradeUnit(kind) else { return }
            submitGameplayCommand(MultiplayerCommand(
                kind: "unitUpgrade",
                unitKind: kind,
                building: selectedBuildingIndex() ?? -1
            ))
            return
        }
        guard selectedBuildingCanUpgradeUnit(kind) else { return }
        payCost(unitUpgradeCost(kind))
        unitUpgradeLevels[kind] += 1
        unitSummary?.needsDisplay = true
        resourceBar?.needsDisplay = true
    }
    func selectedSchoolIndex() -> Int? {
        guard let index = selectedBuildingIndex(), buildingIsComplete(index),
              buildings[index].kind == Renderer.schoolKind else { return nil }
        return index
    }
    func technologyIsResearched(_ technology: Int) -> Bool {
        researchedTechnologies.contains(technology)
    }
    func technologyCanResearch(_ technology: Int) -> Bool {
        guard Renderer.technologies.indices.contains(technology), selectedSchoolIndex() != nil,
              activeTechnology < 0, !technologyIsResearched(technology) else { return false }
        let definition = Renderer.technologies[technology]
        guard definition.prerequisites.allSatisfy(technologyIsResearched) else { return false }
        return canPayCost(definition.cost)
    }
    func technologyStatus(_ technology: Int) -> String {
        guard Renderer.technologies.indices.contains(technology) else { return "" }
        let definition = Renderer.technologies[technology]
        if technologyIsResearched(technology) { return "Completata" }
        if activeTechnology == technology {
            return String(format: "Ricerca %.0fs", max(0, technologyResearchRemaining))
        }
        if activeTechnology >= 0 { return "Scuola occupata" }
        let missingPrerequisites = definition.prerequisites.filter { !technologyIsResearched($0) }
        if !missingPrerequisites.isEmpty {
            let names = missingPrerequisites.map { Renderer.technologies[$0].name }.joined(separator: ", ")
            return "Richiede \(names)"
        }
        let missing = missingCostText(definition.cost)
        return missing.isEmpty ? "Disponibile" : missing.capitalized
    }
    func researchTechnology(_ technology: Int) {
        guard technologyCanResearch(technology), let school = selectedSchoolIndex() else { return }
        if usesSharedGameplay {
            submitGameplayCommand(MultiplayerCommand(kind: "technology", building: school, command: technology))
            return
        }
        let definition = Renderer.technologies[technology]
        payCost(definition.cost)
        activeTechnology = technology
        technologyResearchRemaining = definition.researchSeconds
        unitSummary?.needsDisplay = true
    }
    func updateTechnologyResearch(dt: Float) -> Bool {
        guard activeTechnology >= 0 else { return false }
        let speed: Float = technologyIsResearched(Renderer.technologyAntikythera) ? 1.25 : 1
        technologyResearchRemaining = max(0, technologyResearchRemaining - dt * speed)
        unitSummary?.needsDisplay = true
        guard technologyResearchRemaining == 0 else { return false }
        researchedTechnologies.insert(activeTechnology)
        activeTechnology = -1
        unitSummary?.needsDisplay = true
        return true
    }
    func friendlyDamage(kind: Int) -> Float {
        let level = unitUpgradeLevels[Renderer.clampedUnitKind(kind)]
        var damage = Renderer.friendlyDamage * (1 + Float(level - 1) * 0.25)
        if kind == 2, technologyIsResearched(Renderer.technologyChordTables) { damage *= 1.15 }
        if kind == 2, technologyIsResearched(Renderer.technologyCalibratedArtillery) { damage *= 1.25 }
        return damage
    }
    func workerCapacity(for unit: Int) -> Int {
        guard units.indices.contains(unit) else { return Renderer.workerCapacity }
        let level = unitUpgradeLevels[Renderer.clampedUnitKind(units[unit].kind)]
        let logistics = technologyIsResearched(Renderer.technologyAmphoraStamps) ? 6 : 0
        return Renderer.workerCapacity + (level - 1) * 4 + logistics
    }
    func harvestSeconds(for unit: Int) -> Float {
        guard units.indices.contains(unit) else { return Renderer.harvestSeconds }
        let level = unitUpgradeLevels[Renderer.clampedUnitKind(units[unit].kind)]
        let seconds = max(0.35, Renderer.harvestSeconds - Float(level - 1) * 0.12)
        return technologyIsResearched(Renderer.technologyCrateuasHerbal) ? seconds * 0.85 : seconds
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
    func scaledBuildingCost(kind: Int, count: Int) -> [Int] {
        Renderer.buildingCost[kind].map { $0 * count }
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
    func constructionPlacementOccupiedCells(workers: [Int]) -> Set<Int> {
        occupiedCells(excluding: Set(workers))
    }
    func refreshBlockedCells() {
        buildingCells = Renderer.makeBuildingCells(buildings)
        let terrainBlocked = Renderer.makeTerrainBlockedCells(heights: terrainHeights, water: terrainWater, obstacles: terrainObstacles)
        blockedCells = Set(obstacleCells + buildingCells + resourceCells + terrainBlocked)
        terrainBufferDirty = true
    }
    func buildCellsAreFree(kind: Int, center: Int, yaw: Float, occupied: Set<Int>) -> Bool {
        let cells = Renderer.buildingFootprintCells(kind: kind, center: center, yaw: yaw)
        guard !cells.isEmpty else { return false }
        return cells.allSatisfy { !occupied.contains($0) }
    }
    func buildCellsAreFree(center: Int, occupied: Set<Int>) -> Bool {
        buildCellsAreFree(kind: 0, center: center, yaw: 0, occupied: occupied)
    }
    func buildSiteIsValid(kind: Int, center: Int, yaw: Float, occupied: Set<Int>) -> Bool {
        if kind != Renderer.portKind {
            return buildCellsAreFree(kind: kind, center: center, yaw: yaw, occupied: occupied)
        }
        let cells = Renderer.buildingFootprintCells(kind: kind, center: center, yaw: yaw)
        guard !cells.isEmpty,
              cells.contains(where: { terrainWater[$0] }),
              cells.contains(where: { !terrainWater[$0] }) else { return false }
        return cells.allSatisfy { !occupied.contains($0) || terrainWater[$0] }
    }
    func buildSiteIsValid(kind: Int, center: Int, occupied: Set<Int>) -> Bool {
        buildSiteIsValid(kind: kind, center: center, yaw: 0, occupied: occupied)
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
        buildPreviewYaw = 0
        if kind == Renderer.palisadeKind || kind == Renderer.wallKind {
            wallPreviewCells = [cell]
            wallPreviewYaws = [0]
            wallPreviewValid = wallPlanIsValid(kind: kind, cells: wallPreviewCells, yaws: wallPreviewYaws)
            buildPreviewValid = wallPreviewValid
            return
        }
        buildPreviewValid = buildings.count < Renderer.maxBuildingCount &&
            !selectedWorkers().isEmpty &&
            canPayBuilding(kind) &&
            buildSiteIsValid(
                kind: kind,
                center: cell,
                yaw: 0,
                occupied: constructionPlacementOccupiedCells(workers: selectedWorkers())
            )
    }
    func clearBuildPreview() {
        buildPreviewCell = -1
        buildPreviewKind = -1
        buildPreviewValid = false
        buildPreviewYaw = 0
        wallPreviewStartCell = -1
        wallPreviewCells.removeAll(keepingCapacity: true)
        wallPreviewYaws.removeAll(keepingCapacity: true)
        wallPreviewValid = false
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
        let workers = selectedWorkers()
        guard buildings.count < Renderer.maxBuildingCount,
              !workers.isEmpty,
              canPayBuilding(kind),
              buildSiteIsValid(
                kind: kind,
                center: cell,
                yaw: 0,
                occupied: constructionPlacementOccupiedCells(workers: workers)
              ) else { return }
        payBuilding(kind)
        clearBuildPreview()
        clearBuildingSelection()
        var site = Building(position: Renderer.cellCenter(cell), kind: kind, selected: true)
        site.health = 0.10
        site.constructionProgress = 0
        buildings.append(site)
        let siteIndex = buildings.count - 1
        matchLogger?.logConstruction(kind: kind)
        refreshBlockedCells()
        _ = assignWorkersToConstruction(workers, buildingIndices: [siteIndex])
        for i in units.indices { units[i].selected = false }
        buildings[siteIndex].selected = true
        updatePathBuffer()
        unitSummary?.needsDisplay = true
        minimap?.needsDisplay = true
    }
    func isDefenseBuildCommandActive() -> Bool {
        guard let kind = buildKind(for: pendingCommand) else { return false }
        return kind == Renderer.palisadeKind || kind == Renderer.wallKind
    }
    func beginWallPlacement(at point: NSPoint, in size: CGSize) {
        guard isDefenseBuildCommandActive(), let cell = buildCell(at: point, in: size) else { return }
        wallPreviewStartCell = cell
        updateWallPlan(from: cell, to: cell)
    }
    func updateWallPlacement(at point: NSPoint, in size: CGSize) {
        guard isDefenseBuildCommandActive(), wallPreviewStartCell >= 0,
              let cell = buildCell(at: point, in: size) else { return }
        updateWallPlan(from: wallPreviewStartCell, to: cell)
    }
    func commitWallPlacement() {
        guard let kind = buildKind(for: pendingCommand),
              kind == Renderer.palisadeKind || kind == Renderer.wallKind,
              wallPreviewStartCell >= 0,
              buildPreviewCell >= 0 else { return }
        let start = Renderer.cellCenter(wallPreviewStartCell)
        let end = Renderer.cellCenter(buildPreviewCell)
        if usesSharedGameplay {
            if wallPreviewValid {
                submitGameplayCommand(MultiplayerCommand(
                    kind: "buildLine",
                    units: selectedWorkers(),
                    x: start.x,
                    z: start.z,
                    endX: end.x,
                    endZ: end.z,
                    unitKind: kind
                ))
            }
            pendingCommand = -1
            clearBuildPreview()
            unitSummary?.needsDisplay = true
            return
        }
        pendingCommand = -1
        _ = placeWallLine(kind: kind, from: start, to: end)
        clearBuildPreview()
    }
    @discardableResult
    func placeWallLine(kind: Int, from start: SIMD3<Float>, to end: SIMD3<Float>) -> Bool {
        guard kind == Renderer.palisadeKind || kind == Renderer.wallKind else { return false }
        let plan = wallPlan(from: Renderer.cellFor(start), to: Renderer.cellFor(end))
        let workers = selectedWorkers()
        guard wallPlanIsValid(kind: kind, cells: plan.cells, yaws: plan.yaws), !workers.isEmpty else { return false }
        payCost(scaledBuildingCost(kind: kind, count: plan.cells.count))
        let group = nextConstructionGroup
        nextConstructionGroup += 1
        clearBuildingSelection()
        let firstIndex = buildings.count
        for (cell, yaw) in zip(plan.cells, plan.yaws) {
            var site = Building(position: Renderer.cellCenter(cell), kind: kind, selected: true)
            site.health = 0.10
            site.constructionProgress = 0
            site.rotationY = yaw
            site.constructionGroup = group
            buildings.append(site)
            matchLogger?.logConstruction(kind: kind)
        }
        let indices = Array(firstIndex..<buildings.count)
        refreshBlockedCells()
        _ = assignWorkersToConstruction(workers, buildingIndices: indices)
        for i in units.indices { units[i].selected = false }
        for index in indices { buildings[index].selected = true }
        updatePathBuffer()
        unitSummary?.needsDisplay = true
        minimap?.needsDisplay = true
        return true
    }
    func buildCell(at point: NSPoint, in size: CGSize) -> Int? {
        guard size.width > 0, size.height > 0 else { return nil }
        let ray = makeRay(from: point, in: size)
        return rayHitsPlane(origin: ray.origin, direction: ray.direction).map(Renderer.cellFor)
    }
    func updateWallPlan(from start: Int, to end: Int) {
        guard let kind = buildKind(for: pendingCommand) else { return }
        let plan = wallPlan(from: start, to: end)
        wallPreviewCells = plan.cells
        wallPreviewYaws = plan.yaws
        wallPreviewValid = wallPlanIsValid(kind: kind, cells: plan.cells, yaws: plan.yaws)
        buildPreviewCell = end
        buildPreviewKind = kind
        buildPreviewYaw = plan.yaws.first ?? 0
        buildPreviewValid = wallPreviewValid
    }
    func wallPlan(from start: Int, to end: Int) -> (cells: [Int], yaws: [Float]) {
        let startX = Float(Renderer.cellX(start))
        let startZ = Float(Renderer.cellZ(start))
        let dx = Float(Renderer.cellX(end)) - startX
        let dz = Float(Renderer.cellZ(end)) - startZ
        let distance = hypot(dx, dz)
        let yaw = distance > 0.001 ? atan2(dz, dx) : 0
        let count = max(1, Int(ceil(distance / Renderer.defenseSegmentSpacing)))
        var cells: [Int] = []
        for index in 0..<count {
            let t = distance > 0.001 ? (Float(index) + 0.5) / Float(count) : 0
            let x = Int(round(startX + dx * t))
            let z = Int(round(startZ + dz * t))
            let cell = Renderer.index(x: x, z: z)
            if cells.last != cell { cells.append(cell) }
        }
        return (cells, Array(repeating: yaw, count: cells.count))
    }
    func wallPlanIsValid(kind: Int, cells: [Int], yaws: [Float]) -> Bool {
        guard !cells.isEmpty, cells.count == yaws.count,
              buildings.count + cells.count <= Renderer.maxBuildingCount,
              !selectedWorkers().isEmpty,
              canPayCost(scaledBuildingCost(kind: kind, count: cells.count)) else { return false }
        let occupied = constructionPlacementOccupiedCells(workers: selectedWorkers())
        var footprint: Set<Int> = []
        for (cell, yaw) in zip(cells, yaws) {
            let segment = Renderer.buildingFootprintCells(kind: kind, center: cell, yaw: yaw)
            guard !segment.isEmpty else { return false }
            footprint.formUnion(segment)
        }
        return footprint.allSatisfy { !occupied.contains($0) }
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
        buildings.firstIndex { $0.faction == Renderer.playerFaction && $0.selected }
    }
    func buildingIsComplete(_ index: Int) -> Bool {
        buildings.indices.contains(index) && buildings[index].health > 0 && buildings[index].constructionProgress >= 1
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
              buildingIsComplete(index),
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
        if !buildingIsComplete(index) { return "\(cost)  costruzione in corso" }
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
        if !buildingIsComplete(index) { return "costruzione in corso" }
        if buildings[index].productionQueue.count >= Renderer.productionQueueLimit { return "coda piena" }
        if !canPayUnit(unitKind) { return "risorse insufficienti" }
        if usedPopulation() >= populationCap { return "pop piena \(populationText())" }
        if units.count >= Renderer.maxUnitCount { return "limite unità" }
        return "accoda in \(name)"
    }
    func selectedBuildingTitleText() -> String {
        guard let index = selectedBuildingIndex() else { return "" }
        if !buildingIsComplete(index) {
            return "\(Renderer.buildingNames[buildings[index].kind]) · Cantiere"
        }
        return "\(Renderer.buildingNames[buildings[index].kind]) Lv \(buildings[index].level)"
    }
    func buildingUpgradeCost(_ index: Int) -> [Int] {
        let kind = buildings[index].kind
        return Renderer.buildingUpgradeBaseCost[kind].map { $0 * buildings[index].level }
    }
    func selectedBuildingUpgradeText() -> String {
        guard let index = selectedBuildingIndex() else { return "" }
        if !buildingIsComplete(index) { return "Upgrade: completa prima il cantiere" }
        if !buildingUpgradeRunIsComplete(index) { return "Upgrade: completa prima tutta la cinta" }
        if buildings[index].level >= Renderer.maxBuildingLevel { return "Upgrade: livello massimo" }
        let missing = missingCostText(selectedBuildingUpgradeCost())
        if !missing.isEmpty { return "Upgrade: \(missing)" }
        return "Upgrade Lv \(buildings[index].level + 1): \(costText(selectedBuildingUpgradeCost()))"
    }
    func selectedBuildingUpgradeTitleText() -> String {
        guard let index = selectedBuildingIndex() else { return "" }
        if !buildingIsComplete(index) { return "In costruzione" }
        if buildings[index].level >= Renderer.maxBuildingLevel { return "Upgrade" }
        return "Upgrade Lv \(buildings[index].level + 1)"
    }
    func selectedBuildingUpgradeCost() -> [Int] {
        guard let index = selectedBuildingIndex(), buildingIsComplete(index), buildings[index].level < Renderer.maxBuildingLevel else {
            return Array(repeating: 0, count: Renderer.resourceTypeCount)
        }
        let targets = buildingUpgradeTargets(index)
        let cost = buildingUpgradeCost(index)
        return cost.map { $0 * targets.count }
    }
    func selectedBuildingUpgradeReasonText() -> String {
        guard let index = selectedBuildingIndex() else { return "" }
        if !buildingIsComplete(index) { return "completa prima il cantiere" }
        if !buildingUpgradeRunIsComplete(index) { return "completa prima tutta la cinta" }
        if buildings[index].level >= Renderer.maxBuildingLevel { return "livello massimo" }
        return missingCostText(selectedBuildingUpgradeCost()).isEmpty ? "" : "risorse insufficienti"
    }
    func selectedBuildingUpgradeButtonText() -> String {
        guard let index = selectedBuildingIndex(), buildings[index].level < Renderer.maxBuildingLevel else { return "Max" }
        if buildings[index].kind == Renderer.palisadeKind { return "Converti in Mura" }
        return buildings[index].kind == 0 ? "Upgrade +Pop" : "Upgrade"
    }
    func selectedBuildingCanUpgrade() -> Bool {
        guard let index = selectedBuildingIndex(), buildingIsComplete(index), buildingUpgradeRunIsComplete(index),
              buildings[index].level < Renderer.maxBuildingLevel else { return false }
        return canPayCost(selectedBuildingUpgradeCost())
    }
    func upgradeSelectedBuilding() {
        if usesSharedGameplay {
            guard let index = selectedBuildingIndex(), selectedBuildingCanUpgrade() else { return }
            submitGameplayCommand(MultiplayerCommand(kind: "upgrade", building: index))
            return
        }
        guard let index = selectedBuildingIndex(), selectedBuildingCanUpgrade() else { return }
        let targets = buildingUpgradeTargets(index)
        let wasBase = buildings[index].kind == 0
        let wasPalisade = buildings[index].kind == Renderer.palisadeKind
        payCost(selectedBuildingUpgradeCost())
        for target in targets {
            buildings[target].level += 1
            if wasPalisade { buildings[target].kind = Renderer.wallKind }
            buildings[target].health = min(1, buildings[target].health + 0.25)
        }
        if wasBase {
            populationCap += Renderer.populationUpgradeAmount
            factionPopulationCaps[Renderer.playerFaction] = populationCap
        }
        unitSummary?.needsDisplay = true
        resourceBar?.needsDisplay = true
        minimap?.needsDisplay = true
    }
    func buildingUpgradeTargets(_ index: Int) -> [Int] {
        let building = buildings[index]
        guard building.kind == Renderer.palisadeKind, building.constructionGroup >= 0 else { return [index] }
        return buildings.indices.filter {
            buildings[$0].health > 0 &&
            buildings[$0].kind == Renderer.palisadeKind &&
            buildings[$0].constructionGroup == building.constructionGroup
        }
    }
    func buildingUpgradeRunIsComplete(_ index: Int) -> Bool {
        let building = buildings[index]
        guard building.kind == Renderer.palisadeKind, building.constructionGroup >= 0 else {
            return buildingIsComplete(index)
        }
        return !buildings.contains {
            $0.health > 0 && $0.kind == Renderer.palisadeKind &&
            $0.constructionGroup == building.constructionGroup && $0.constructionProgress < 1
        }
    }
    func selectedBuildingHealthText() -> String {
        guard let index = selectedBuildingIndex() else { return "" }
        let maxHP = Int(buildingMaxHitPoints(index))
        let hp = Int(ceil(max(0, buildings[index].health) * Float(maxHP)))
        if !buildingIsComplete(index) {
            let progress = Int(round(buildings[index].constructionProgress * 100))
            return "Costruzione \(progress)% · Vita \(hp)/\(maxHP)"
        }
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
        if usesSharedGameplay {
            guard let index = selectedBuildingIndex(), !buildings[index].productionQueue.isEmpty else { return }
            submitGameplayCommand(MultiplayerCommand(kind: "cancelQueue", building: index))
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
        guard buildingIsComplete(index) else { return 0 }
        return Renderer.buildingBaseAttack[buildings[index].kind] + buildingGarrisonCount(index) + max(0, buildings[index].level - 1)
    }
    func buildingDefensePoints(_ index: Int) -> Int {
        guard buildingIsComplete(index) else { return 0 }
        return Renderer.buildingDefense[buildings[index].kind] + max(0, buildings[index].level - 1)
    }
    func buildingCapacity(_ index: Int) -> Int {
        guard buildingIsComplete(index) else { return 0 }
        return Renderer.buildingCapacity[buildings[index].kind] + max(0, buildings[index].level - 1) * 2
    }
    func buildingMaxHitPoints(_ index: Int) -> Float {
        let kind = buildings[index].kind
        return Renderer.buildingHitPoints[kind] * (1 + Float(max(0, buildings[index].level - 1)) * 0.25)
    }
    func unitBuildTime(_ unitKind: Int, in buildingIndex: Int) -> Float {
        var speed = 1 + Float(max(0, buildings[buildingIndex].level - 1)) * 0.15
        if technologyIsResearched(Renderer.technologyPrecisionGears) { speed *= 1.15 }
        return Renderer.unitBuildTime[unitKind] / speed
    }
    func updateBuildingIncome(dt: Float) -> Bool {
        buildingIncomeTimer += dt
        guard buildingIncomeTimer >= 1 else { return false }
        buildingIncomeTimer -= 1
        var income = Array(repeating: 0, count: Renderer.resourceTypeCount)
        for index in buildings.indices where buildings[index].faction == Renderer.playerFaction && buildingIsComplete(index) {
            let building = buildings[index]
            let level = max(1, building.level)
            let workers = units.reduce(0) { count, unit in
                count + (unit.faction == Renderer.playerFaction && unit.health > 0 && unit.garrisonedIn < 0 && unit.workBuilding == index && unit.goal < 0 && unit.path.isEmpty ? 1 : 0)
            }
            let watermillMultiplier: Float = technologyIsResearched(Renderer.technologyWatermill) ? 1.2 : 1
            if building.kind == Renderer.fieldKind {
                income[Renderer.food] += Int(ceil(Float(workers * 2 * level) * watermillMultiplier))
            }
            if building.kind == Renderer.livestockKind {
                income[Renderer.food] += Int(ceil(Float(workers * 3 * level) * watermillMultiplier))
            }
            if building.kind == Renderer.mineKind { income[Renderer.gold] += 2 * level }
            if building.kind == Renderer.portKind {
                let portIncome = technologyIsResearched(Renderer.technologyPortWarehouses)
                    ? Int(ceil(Float(level) * 1.5)) : level
                income[Renderer.food] += portIncome
                income[Renderer.gold] += portIncome
            }
        }
        if technologyIsResearched(Renderer.technologyAntikythera) {
            income = income.map { $0 > 0 ? Int(ceil(Float($0) * 1.1)) : 0 }
        }
        guard income.contains(where: { $0 > 0 }) else { return false }
        for kind in 0..<Renderer.resourceTypeCount { resourceStock[kind] += income[kind] }
        resourceBar?.needsDisplay = true
        return true
    }
    func clearBuildingSelection() {
        for i in buildings.indices { buildings[i].selected = false }
    }
    func selectBuilding(_ index: Int) {
        guard buildings.indices.contains(index), buildings[index].faction == Renderer.playerFaction,
              buildings[index].health > 0 else { return }
        pendingCommand = -1
        clearBuildPreview()
        for i in units.indices { units[i].selected = false }
        let group = buildings[index].constructionGroup
        let selectsRun = group >= 0 && (buildings[index].kind == Renderer.palisadeKind || buildings[index].kind == Renderer.wallKind)
        for i in buildings.indices {
            buildings[i].selected = i == index || (selectsRun && buildings[i].health > 0 && buildings[i].constructionGroup == group)
        }
        updatePathBuffer()
        unitSummary?.needsDisplay = true
        minimap?.needsDisplay = true
    }
    func produceUnit(kind: Int) {
        if usesSharedGameplay {
            guard let buildingIndex = selectedBuildingIndex(), selectedBuildingCanQueue(kind) else { return }
            submitGameplayCommand(MultiplayerCommand(kind: "produce", unitKind: kind, building: buildingIndex))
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
    func selectedBuildingContinuousProductionKind() -> Int {
        guard let index = selectedBuildingIndex(),
              continuousProductionKinds.indices.contains(index) else { return -1 }
        return continuousProductionKinds[index]
    }
    func toggleSelectedBuildingContinuousProduction() {
        guard let index = selectedBuildingIndex() else { return }
        ensureContinuousProductionSlots()
        if usesSharedGameplay {
            guard continuousProductionKinds[index] >= 0 ||
                    !buildings[index].productionQueue.isEmpty else { return }
            submitGameplayCommand(MultiplayerCommand(kind: "continuousProduce", building: index))
            return
        }
        if continuousProductionKinds[index] >= 0 {
            continuousProductionKinds[index] = -1
        } else if let kind = buildings[index].productionQueue.first,
                  Renderer.buildingProduces[buildings[index].kind].contains(kind) {
            continuousProductionKinds[index] = kind
        }
        unitSummary?.needsDisplay = true
    }
    func ensureContinuousProductionSlots() {
        if continuousProductionKinds.count < buildings.count {
            continuousProductionKinds += Array(
                repeating: -1,
                count: buildings.count - continuousProductionKinds.count
            )
        } else if continuousProductionKinds.count > buildings.count {
            continuousProductionKinds.removeLast(continuousProductionKinds.count - buildings.count)
        }
    }
    func queueContinuousUnitIfPossible(in building: Int) -> Bool {
        guard continuousProductionKinds.indices.contains(building) else { return false }
        let kind = continuousProductionKinds[building]
        guard (0..<Renderer.unitTypeCount).contains(kind),
              buildingIsComplete(building),
              buildings[building].faction == Renderer.playerFaction,
              buildings[building].productionQueue.count < Renderer.productionQueueLimit,
              units.count < Renderer.maxUnitCount,
              usedPopulation() < populationCap,
              canPayUnit(kind) else { return false }
        payUnit(kind)
        buildings[building].productionQueue.append(kind)
        if buildings[building].productionQueue.count == 1 {
            buildings[building].productionTimer = unitBuildTime(kind, in: building)
        }
        resourceBar?.needsDisplay = true
        return true
    }
    func garrisonSelectedUnits(in buildingIndex: Int) -> Bool {
        guard buildings.indices.contains(buildingIndex), buildingIsComplete(buildingIndex) else { return false }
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
            units[i].constructionTarget = -1
            units[i].workAnimation = UnitWorkAnimation.none.rawValue
        }
        selectBuilding(buildingIndex)
        rebuildFlows()
        updatePathBuffer()
        return true
    }
    func ejectSelectedBuildingGarrison() {
        if usesSharedGameplay {
            guard let index = selectedBuildingIndex(), selectedBuildingHasGarrison() else { return }
            submitGameplayCommand(MultiplayerCommand(kind: "eject", building: index))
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
        guard units.count < Renderer.maxUnitCount, buildings.indices.contains(buildingIndex), buildingIsComplete(buildingIndex) else { return false }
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
    func idleWorkerCount() -> Int {
        units.indices.filter {
            isFriendlyAlive($0) && units[$0].kind == Renderer.workerKind &&
            units[$0].constructionTarget < 0 && units[$0].workBuilding < 0 && units[$0].goal < 0 && units[$0].path.isEmpty
        }.count
    }
    func selectIdleWorkers() {
        for i in units.indices { units[i].selected = false }
        var count = 0
        for i in units.indices where isFriendlyAlive(i) && units[i].kind == Renderer.workerKind && units[i].constructionTarget < 0 && units[i].workBuilding < 0 && units[i].goal < 0 && units[i].path.isEmpty {
            units[i].selected = true
            count += 1
        }
        print("[selectIdleWorkers] found \(count) idle workers out of \(units.indices.filter { isFriendlyAlive($0) && units[$0].kind == Renderer.workerKind }.count) total workers")
        if count == 0 {
            for i in units.indices where isFriendlyAlive(i) && units[i].kind == Renderer.workerKind {
                units[i].selected = true
            }
        }
        rebuildUnitGrid()
        updatePathBuffer()
        unitSummary?.needsDisplay = true
        resourceBar?.needsDisplay = true
    }
    func resourceDropOffPosition(near position: SIMD3<Float>) -> SIMD3<Float>? {
        buildings.indices.filter {
            buildings[$0].faction == Renderer.playerFaction && buildingIsComplete($0) &&
                (buildings[$0].kind == 0 || buildings[$0].kind == Renderer.depotKind)
        }.min {
            simd_distance_squared(buildings[$0].position, position) <
                simd_distance_squared(buildings[$1].position, position)
        }.map { buildings[$0].position }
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
        for worker in loadedWorkers {
            guard let dropOff = resourceDropOffPosition(near: units[worker].position) else { continue }
            setWorkerGoals(
                [worker], near: dropOff, resource: resource,
                returning: true, reserved: &reserved
            )
        }
        rebuildFlows()
        updatePathBuffer()
        unitSummary?.needsDisplay = true
        minimap?.needsDisplay = true
        return true
    }
    func assignSelectedWorkers(toFoodBuilding building: Int) -> Bool {
        guard buildings.indices.contains(building), buildingIsComplete(building),
              [Renderer.fieldKind, Renderer.livestockKind].contains(buildings[building].kind) else { return false }
        let workers = selectedWorkers()
        guard !workers.isEmpty else { return false }
        pendingCommand = -1
        var reserved = occupiedCells(excluding: Set(workers))
        let goals = formationGoals(count: workers.count, target: buildings[building].position, reserved: &reserved)
        for (worker, goal) in zip(workers, goals) {
            clearOrder(for: worker)
            units[worker].goal = goal
            units[worker].order = nextOrder
            units[worker].workBuilding = building
        }
        nextOrder += 1
        rebuildFlows()
        updatePathBuffer()
        unitSummary?.needsDisplay = true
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
        units[i].constructionTarget = -1
        units[i].workBuilding = -1
        units[i].workAnimation = UnitWorkAnimation.none.rawValue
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
        let kinds = [0, 1, 2, Renderer.fieldKind, Renderer.livestockKind, Renderer.palisadeKind, Renderer.wallKind, Renderer.mineKind, Renderer.depotKind, Renderer.portKind, Renderer.schoolKind, Renderer.marketKind]
        let index = command - Renderer.commandBuildBase
        return kinds.indices.contains(index) ? kinds[index] : nil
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
        if usesSharedGameplay && (command == Renderer.commandStop || command == Renderer.commandHold) {
            let kind = command == Renderer.commandHold ? "hold" : "stop"
            submitGameplayCommand(MultiplayerCommand(kind: kind, units: selectedNetworkUnits()))
            clearBuildPreview()
            unitSummary?.needsDisplay = true
            return
        }
        if command == Renderer.commandStop || command == Renderer.commandHold {
            clearBuildPreview()
            stopSelectedUnits(hold: command == Renderer.commandHold)
        } else {
            let previous = pendingCommand
            pendingCommand = pendingCommand == command ? -1 : command
            if pendingCommand != previous || buildKind(for: pendingCommand) == nil { clearBuildPreview() }
            unitSummary?.needsDisplay = true
        }
    }
    func executeCheat(_ input: String) -> String {
        guard multiplayer == nil else { return "Console non disponibile in multiplayer." }
        let parts = input.lowercased().split(separator: " ").map(String.init)
        guard let command = parts.first else { return "" }
        switch command {
        case "help":
            return "resources [n] · add <risorsa> <n> · reveal · fog · heal · win · trade <fazione> <manda> <ricevi> · ally <fazione> · enemy <fazione> · neutral <fazione>"
        case "resources":
            let amount = max(0, Int(parts.dropFirst().first ?? "1000") ?? 1000)
            for kind in resourceStock.indices { resourceStock[kind] += amount }
            factionResourceStock[Renderer.playerFaction] = resourceStock
            resourceBar?.needsDisplay = true
            return "+\(amount) a tutte le risorse."
        case "add":
            guard parts.count >= 3, let amount = Int(parts[2]), let kind = cheatResourceKind(parts[1]) else {
                return "Uso: add <grano|legname|pietra|argento> <quantità>"
            }
            resourceStock[kind] = max(0, resourceStock[kind] + amount)
            factionResourceStock[Renderer.playerFaction][kind] = resourceStock[kind]
            resourceBar?.needsDisplay = true
            return "\(Renderer.resourceNames[kind]): \(resourceStock[kind])"
        case "reveal":
            fogOfWarDisabled = true
            return "Nebbia di guerra disattivata."
        case "fog":
            fogOfWarDisabled = false
            fogBufferDirty = true
            return "Nebbia di guerra riattivata."
        case "heal":
            for i in units.indices where units[i].faction == Renderer.playerFaction { units[i].health = 1 }
            for i in buildings.indices where buildings[i].faction == Renderer.playerFaction { buildings[i].health = 1 }
            return "Unità ed edifici ripristinati."
        case "win":
            for i in units.indices where isHostileToPlayer(units[i].faction) { units[i].health = 0 }
            for i in buildings.indices where isHostileToPlayer(buildings[i].faction) { buildings[i].health = 0 }
            return "Forze nemiche eliminate."
        case "trade":
            guard parts.count >= 3, let targetFaction = Int(parts[1]), targetFaction != Renderer.playerFaction else {
                return "Uso: trade <fazione> <quantità> <risorsa>"
            }
            guard let amount = Int(parts[2]), amount > 0, parts.count >= 4, let kind = cheatResourceKind(parts[3]) else {
                return "Uso: trade <fazione> <quantità> <risorsa>"
            }
            guard resourceStock[kind] >= amount else {
                return "Risorse insufficienti per il commercio."
            }
            resourceStock[kind] -= amount
            factionResourceStock[Renderer.playerFaction][kind] = resourceStock[kind]
            ensureFaction(targetFaction)
            factionResourceStock[targetFaction][kind] += amount
            if parts.count >= 5, let recvKind = cheatResourceKind(parts[4]) {
                factionResourceStock[targetFaction][recvKind] = max(0, factionResourceStock[targetFaction][recvKind] - amount)
                resourceStock[recvKind] += amount
                factionResourceStock[Renderer.playerFaction][recvKind] = resourceStock[recvKind]
            }
            resourceBar?.needsDisplay = true
            return "\(amount) \(Renderer.resourceNames[kind]) inviati alla fazione \(targetFaction)."
        case "ally":
            guard parts.count >= 2, let target = Int(parts[1]), target != Renderer.playerFaction else { return "Uso: ally <fazione>" }
            ensureFaction(target)
            factionRelations[Renderer.playerFaction][target] = .allied
            factionRelations[target][Renderer.playerFaction] = .allied
            return "Alleanza con fazione \(target)."
        case "enemy":
            guard parts.count >= 2, let target = Int(parts[1]), target != Renderer.playerFaction else { return "Uso: enemy <fazione>" }
            ensureFaction(target)
            factionRelations[Renderer.playerFaction][target] = .hostile
            factionRelations[target][Renderer.playerFaction] = .hostile
            return "Guerra con fazione \(target)."
        case "neutral":
            guard parts.count >= 2, let target = Int(parts[1]), target != Renderer.playerFaction else { return "Uso: neutral <fazione>" }
            ensureFaction(target)
            factionRelations[Renderer.playerFaction][target] = .neutral
            factionRelations[target][Renderer.playerFaction] = .neutral
            return "Neutralità con fazione \(target)."
        default:
            return "Comando sconosciuto. Digita help."
        }
    }
    func cheatResourceKind(_ name: String) -> Int? {
        ["grano": Renderer.food, "food": Renderer.food, "legname": Renderer.wood, "wood": Renderer.wood,
         "pietra": Renderer.stone, "stone": Renderer.stone, "argento": Renderer.gold, "silver": Renderer.gold][name]
    }
}
