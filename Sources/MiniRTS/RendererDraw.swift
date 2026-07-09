import AppKit
import MetalKit
import simd

extension Renderer {
    static func fogIndex(forCell cell: Int) -> Int {
        let x = min(fogTextureSize - 1, max(0, cellX(cell) / fogTextureScale))
        let z = min(fogTextureSize - 1, max(0, cellZ(cell) / fogTextureScale))
        return z * fogTextureSize + x
    }
    static func unitGridBucket(for cell: Int) -> Int {
        let x = min(unitGridSize - 1, max(0, cellX(cell) / unitGridCellSpan))
        let z = min(unitGridSize - 1, max(0, cellZ(cell) / unitGridCellSpan))
        return z * unitGridSize + x
    }
    func rebuildUnitGrid() {
        for i in unitGridBuckets.indices {
            unitGridBuckets[i].removeAll(keepingCapacity: true)
        }
        liveUnitIndices.removeAll(keepingCapacity: true)
        friendlyLiveUnitIndices.removeAll(keepingCapacity: true)
        hostileLiveUnitIndices.removeAll(keepingCapacity: true)
        for i in units.indices where units[i].health > 0 && units[i].garrisonedIn < 0 {
            liveUnitIndices.append(i)
            let bucket = Renderer.unitGridBucket(for: Renderer.cellFor(units[i].position))
            unitGridBuckets[bucket].append(i)
            if isHostileToPlayer(units[i].faction) {
                hostileLiveUnitIndices.append(i)
            } else {
                friendlyLiveUnitIndices.append(i)
            }
        }
    }
    func forUnitIndices(near position: SIMD3<Float>, range: Float, _ visit: (Int) -> Void) {
        let center = Renderer.cellFor(position)
        let radius = Int(ceil(range / Renderer.cellSize))
        let minX = max(0, (Renderer.cellX(center) - radius) / Renderer.unitGridCellSpan)
        let maxX = min(Renderer.unitGridSize - 1, (Renderer.cellX(center) + radius) / Renderer.unitGridCellSpan)
        let minZ = max(0, (Renderer.cellZ(center) - radius) / Renderer.unitGridCellSpan)
        let maxZ = min(Renderer.unitGridSize - 1, (Renderer.cellZ(center) + radius) / Renderer.unitGridCellSpan)
        for z in minZ...maxZ {
            for x in minX...maxX {
                for index in unitGridBuckets[z * Renderer.unitGridSize + x] {
                    visit(index)
                }
            }
        }
    }
    func pathColor(for unit: Unit) -> SIMD4<Float> {
        if unit.attackMove { return SIMD4<Float>(1.0, 0.45, 0.18, 1) }
        if unit.patrolEnd >= 0 { return SIMD4<Float>(0.74, 0.50, 1.0, 1) }
        if unit.resourceTarget >= 0 { return unit.returningResource ? SIMD4<Float>(1.0, 0.82, 0.20, 1) : SIMD4<Float>(0.20, 0.95, 0.78, 1) }
        if unit.garrisonTarget >= 0 { return SIMD4<Float>(0.36, 0.70, 1.0, 1) }
        return SIMD4<Float>(1.0, 0.9, 0.25, 1)
    }
    func updateUnitBuffers() {
        for kind in unitInstancesByKind.indices {
            unitInstancesByKind[kind].removeAll(keepingCapacity: true)
        }
        for index in liveUnitIndices {
            let unit = units[index]
            guard unit.health > 0 && unit.garrisonedIn < 0 else { continue }
            let kind = Renderer.clampedUnitKind(unit.kind)
            unitInstancesByKind[kind].append(Instance(
                offset: SIMD4<Float>(unit.position.x, unit.position.y, unit.position.z, 0),
                tint: unitTint(for: unit, kind: kind)
            ))
        }
        for kind in unitInstancesByKind.indices {
            unitInstanceCounts[kind] = unitInstancesByKind[kind].count
            writeInstances(unitInstancesByKind[kind], to: unitInstanceBuffers[kind][frameIndex % Renderer.inFlightBuffers])
        }
    }
    func updateBuildingBuffer() {
        buildingInstances.removeAll(keepingCapacity: true)
        for building in buildings where building.health > 0 {
            buildingInstances.append(Instance(
                offset: SIMD4<Float>(building.position.x, building.position.y, building.position.z, 0),
                tint: buildingTint(for: building)
            ))
        }
        buildingInstanceCount = buildingInstances.count
        writeInstances(buildingInstances, to: buildingInstanceBuffers[frameIndex % Renderer.inFlightBuffers])
    }
    func updateResourceBuffer() {
        resourceInstanceCount = resourceNodes.reduce(0) { $0 + ($1.amount > 0 ? 1 : 0) }
    }
    func updateTerrainBuffer() {
        terrainBufferIndex = frameIndex % Renderer.inFlightBuffers
        terrainTileInstances.removeAll(keepingCapacity: true)
        for i in terrainHeightInstances.indices {
            terrainHeightInstances[i].removeAll(keepingCapacity: true)
            terrainHeightInstanceCounts[i] = 0
        }
        terrainLowInstances.removeAll(keepingCapacity: true)
        waterInstances.removeAll(keepingCapacity: true)
        mapObstacleInstances.removeAll(keepingCapacity: true)
        resetTerrainVisualMaterials()
        paintTerrainVisualMaterials()
        for cell in 0..<Renderer.cellCount {
            let center = Renderer.cellCenter(cell)
            appendTerrainTile(cell, center: center)
            if terrainObstacles[cell] > 0 {
                mapObstacleInstances.append(Instance(offset: SIMD4<Float>(center.x, 0, center.z, 0), tint: Renderer.mapObstacleTint()))
            }
        }
        for i in terrainHeightInstances.indices {
            terrainHeightInstanceCounts[i] = terrainHeightInstances[i].count
            writeInstances(terrainHeightInstances[i], to: terrainHeightInstanceBuffers[i][terrainBufferIndex])
        }
        terrainLowInstanceCount = terrainLowInstances.count
        waterInstanceCount = waterInstances.count
        mapObstacleInstanceCount = mapObstacleInstances.count
        writeInstances(terrainLowInstances, to: terrainLowInstanceBuffers[terrainBufferIndex])
        writeInstances(waterInstances, to: waterInstanceBuffers[terrainBufferIndex])
        writeInstances(mapObstacleInstances, to: mapObstacleInstanceBuffers[terrainBufferIndex])
        terrainTileInstanceCount = terrainTileInstances.count
        writeTexturedInstances(terrainTileInstances, to: terrainTileInstanceBuffers[terrainBufferIndex])
        terrainBufferDirty = false
    }
    func appendTerrainTile(_ cell: Int, center: SIMD3<Float>) {
        let material = terrainTileMaterial(cell)
        let y = terrainTileHeight(cell)
        terrainTileInstances.append(TexturedInstance(
            offset: SIMD4<Float>(center.x, y, center.z, 0),
            atlasRect: terrainAtlasRect(col: material.col, row: material.row, variant: terrainTileVariant(cell))
        ))
    }
    func terrainTileMaterial(_ cell: Int) -> (col: Int, row: Int) {
        if terrainWater[cell] { return (2, 1) }
        if terrainObstacles[cell] > 0 { return (0, 1) }
        let height = terrainHeights[cell]
        if height >= Renderer.mountainBlockHeight {
            return height > 2 ? (2, 3) : (0, 1)
        }
        if height < 0 { return cellTouchesWater(cell) ? (3, 1) : (1, 3) }
        if cellTouchesWater(cell) { return (3, 1) }
        let visual = terrainVisualMaterials[cell]
        if visual >= 0 { return terrainTileFromCode(visual) }
        let hash = terrainVisualHash(cell)
        if hash % 19 == 0 { return (1, 2) }
        if hash % 13 == 0 { return (0, 2) }
        return (0, 0)
    }
    func terrainTileHeight(_ cell: Int) -> Float {
        if terrainWater[cell] { return -0.035 }
        let height = terrainHeights[cell]
        if height > 0 { return Float(min(Renderer.terrainMaxHeight, height)) * Renderer.terrainStep + 0.006 }
        if height < 0 { return -0.012 }
        return 0.004
    }
    func terrainAtlasRect(col: Int, row: Int, variant: Int) -> SIMD4<Float> {
        let tile: Float = 0.25
        let inset: Float = 0.0035
        let u0 = Float(col) * tile + inset
        let v0 = Float(row) * tile + inset
        let u1 = Float(col + 1) * tile - inset
        let v1 = Float(row + 1) * tile - inset
        let startU = variant & 1 != 0 ? u1 : u0
        let startV = variant & 2 != 0 ? v1 : v0
        let width = variant & 1 != 0 ? u0 - u1 : u1 - u0
        let height = variant & 2 != 0 ? v0 - v1 : v1 - v0
        return SIMD4<Float>(startU, startV, width, height)
    }
    func terrainTileVariant(_ cell: Int) -> Int {
        terrainVisualHash(cell) & 3
    }
    func terrainVisualHash(_ cell: Int) -> Int {
        let x = Renderer.cellX(cell)
        let z = Renderer.cellZ(cell)
        return abs((x &* 73_856_093) ^ (z &* 19_349_663) ^ 0x9E3779B9)
    }
    func cellTouchesWater(_ cell: Int) -> Bool {
        let x = Renderer.cellX(cell)
        let z = Renderer.cellZ(cell)
        if x > 0 && terrainWater[Renderer.index(x: x - 1, z: z)] { return true }
        if x < Renderer.gridSize - 1 && terrainWater[Renderer.index(x: x + 1, z: z)] { return true }
        if z > 0 && terrainWater[Renderer.index(x: x, z: z - 1)] { return true }
        if z < Renderer.gridSize - 1 && terrainWater[Renderer.index(x: x, z: z + 1)] { return true }
        return false
    }
    func resetTerrainVisualMaterials() {
        for i in terrainVisualMaterials.indices { terrainVisualMaterials[i] = -1 }
    }
    func paintTerrainVisualMaterials() {
        paintRoadTerrainMaterials()
        for resource in resourceNodes where resource.amount > 0 {
            let center = Renderer.cellFor(resource.position)
            switch resource.style {
            case Renderer.resourceField: paintTerrainMaterial(code: terrainTileCode(col: 2, row: 0), around: center, half: 6)
            case Renderer.resourceLivestock: paintTerrainMaterial(code: terrainTileCode(col: 0, row: 0), around: center, half: 5)
            case Renderer.resourceOrchard: paintTerrainMaterial(code: terrainTileCode(col: 3, row: 0), around: center, half: 6)
            case Renderer.resourceForest: paintTerrainMaterial(code: terrainTileCode(col: 2, row: 2), around: center, half: 7)
            case Renderer.resourceStonePile: paintTerrainMaterial(code: terrainTileCode(col: 1, row: 1), around: center, half: 5)
            case Renderer.resourceGoldPile: paintTerrainMaterial(code: terrainTileCode(col: 0, row: 3), around: center, half: 5)
            default: break
            }
        }
        for building in buildings where building.health > 0 {
            let center = Renderer.cellFor(building.position)
            paintTerrainMaterial(code: terrainTileCode(col: 3, row: 3), around: center, half: 6)
            paintTerrainMaterial(code: terrainTileCode(col: building.kind == 0 ? 3 : 3, row: building.kind == 0 ? 2 : 3), around: center, half: 3)
        }
    }
    func paintRoadTerrainMaterials() {
        let road = terrainTileCode(col: 1, row: 0)
        paintTerrainRect(code: road, x0: 58, z0: 87, x1: 112, z1: 89)
        paintTerrainRect(code: road, x0: 77, z0: 88, x1: 79, z1: 116)
        paintTerrainRect(code: road, x0: 89, z0: 88, x1: 91, z1: 104)
    }
    func paintTerrainMaterial(code: Int, around center: Int, half: Int) {
        let cx = Renderer.cellX(center)
        let cz = Renderer.cellZ(center)
        paintTerrainRect(code: code, x0: cx - half, z0: cz - half, x1: cx + half, z1: cz + half)
    }
    func paintTerrainRect(code: Int, x0: Int, z0: Int, x1: Int, z1: Int) {
        let minX = max(0, x0)
        let maxX = min(Renderer.gridSize - 1, x1)
        let minZ = max(0, z0)
        let maxZ = min(Renderer.gridSize - 1, z1)
        guard minX <= maxX && minZ <= maxZ else { return }
        for z in minZ...maxZ {
            for x in minX...maxX {
                terrainVisualMaterials[Renderer.index(x: x, z: z)] = code
            }
        }
    }
    func terrainTileCode(col: Int, row: Int) -> Int {
        row * 4 + col
    }
    func terrainTileFromCode(_ code: Int) -> (col: Int, row: Int) {
        (code % 4, code / 4)
    }
    func updateFogBuffer() {
        visibleCellStamp += 1
        if visibleCellStamp == Int.max {
            visibleCellStamp = 1
            for i in visibleCellMarks.indices { visibleCellMarks[i] = 0 }
        }
        fogSourceStamp += 1
        if fogSourceStamp == Int.max {
            fogSourceStamp = 1
            for i in fogSourceMarks.indices { fogSourceMarks[i] = 0 }
        }
        fogSourceCells.removeAll(keepingCapacity: true)
        for index in friendlyLiveUnitIndices {
            let unit = units[index]
            guard unit.health > 0 && unit.garrisonedIn < 0 && !isHostileToPlayer(unit.faction) else { continue }
            let cell = Renderer.fogIndex(forCell: Renderer.cellFor(unit.position))
            if fogSourceMarks[cell] != fogSourceStamp {
                fogSourceMarks[cell] = fogSourceStamp
                fogSourceCells.append(cell)
            }
        }
        let radius = Renderer.fogSightRadius
        for cell in fogSourceCells {
            let unitX = cell % Renderer.fogTextureSize
            let unitZ = cell / Renderer.fogTextureSize
            if unitX >= radius && unitX < Renderer.fogTextureSize - radius && unitZ >= radius && unitZ < Renderer.fogTextureSize - radius {
                for offset in Renderer.fogSightLinearOffsets {
                    let visible = cell + offset
                    if visibleCellMarks[visible] != visibleCellStamp {
                        visibleCellMarks[visible] = visibleCellStamp
                        markFogExplored(visible)
                    }
                }
            } else {
                for offset in Renderer.fogSightOffsets {
                    let x = unitX + offset.dx
                    let z = unitZ + offset.dz
                    guard x >= 0 && x < Renderer.fogTextureSize && z >= 0 && z < Renderer.fogTextureSize else { continue }
                    let visible = z * Renderer.fogTextureSize + x
                    if visibleCellMarks[visible] != visibleCellStamp {
                        visibleCellMarks[visible] = visibleCellStamp
                        markFogExplored(visible)
                    }
                }
            }
        }
        logExplorationIfNeeded()
        for cell in fogMask.indices {
            fogMask[cell] = visibleCellMarks[cell] == visibleCellStamp ? 0 : (fogExploredCells[cell] ? 97 : 209)
        }
        fogMask.withUnsafeBytes {
            fogTexture.replace(
                region: MTLRegionMake2D(0, 0, Renderer.fogTextureSize, Renderer.fogTextureSize),
                mipmapLevel: 0,
                withBytes: $0.baseAddress!,
                bytesPerRow: Renderer.fogTextureSize
            )
        }
        fogBufferDirty = false
    }
    func markFogExplored(_ fogCell: Int) {
        guard fogExploredCells.indices.contains(fogCell), !fogExploredCells[fogCell] else { return }
        fogExploredCells[fogCell] = true
        let startX = (fogCell % Renderer.fogTextureSize) * Renderer.fogTextureScale
        let startZ = (fogCell / Renderer.fogTextureSize) * Renderer.fogTextureScale
        let maxX = min(Renderer.gridSize, startX + Renderer.fogTextureScale)
        let maxZ = min(Renderer.gridSize, startZ + Renderer.fogTextureScale)
        for z in startZ..<maxZ {
            for x in startX..<maxX {
                let cell = Renderer.index(x: x, z: z)
                if !exploredCells[cell] {
                    exploredCells[cell] = true
                    exploredCellCount += 1
                }
            }
        }
    }
    func updateMinimapTexture() {
        let size = Renderer.minimapTextureSize
        let inset = Renderer.minimapInset
        let mapSize = size - inset * 2
        for i in stride(from: 0, to: minimapPixels.count, by: 4) {
            minimapPixels[i] = 0
            minimapPixels[i + 1] = 0
            minimapPixels[i + 2] = 0
            minimapPixels[i + 3] = 148
        }
        for y in inset..<(inset + mapSize) {
            let cellZ = (mapSize - 1 - (y - inset)) * Renderer.gridSize / mapSize
            for x in inset..<(inset + mapSize) {
                let cellX = (x - inset) * Renderer.gridSize / mapSize
                let cell = Renderer.index(x: cellX, z: cellZ)
                var color = minimapTerrainColor(cell)
                let fogCell = Renderer.fogIndex(forCell: cell)
                if !mapEditorEnabled {
                    if !fogExploredCells[fogCell] {
                        color = (3, 3, 5, 255)
                    } else if visibleCellMarks[fogCell] != visibleCellStamp {
                        color = darkened(color, factor: 0.42)
                    }
                }
                setMinimapPixel(x: x, y: y, color: color)
            }
        }
        for resource in resourceNodes where resource.amount > 0 {
            let cell = Renderer.cellFor(resource.position)
            guard mapEditorEnabled || fogExploredCells[Renderer.fogIndex(forCell: cell)] else { continue }
            drawMinimapDot(at: resource.position, radius: 2, color: minimapColor(Renderer.resourceColor(resource.kind)))
        }
        for building in buildings where building.health > 0 {
            let cell = Renderer.cellFor(building.position)
            let fogCell = Renderer.fogIndex(forCell: cell)
            let hostile = isHostileToPlayer(building.faction)
            guard !hostile || visibleCellMarks[fogCell] == visibleCellStamp || mapEditorEnabled else { continue }
            drawMinimapSquare(at: building.position, half: building.selected ? 4 : 3, color: minimapColor(factionBannerColor(for: building.faction, health: building.health)))
        }
        for index in liveUnitIndices {
            let unit = units[index]
            let cell = Renderer.cellFor(unit.position)
            let fogCell = Renderer.fogIndex(forCell: cell)
            let hostile = isHostileToPlayer(unit.faction)
            guard !hostile || visibleCellMarks[fogCell] == visibleCellStamp || mapEditorEnabled else { continue }
            let color = minimapColor(factionBannerColor(for: unit.faction, health: unit.health))
            drawMinimapDot(at: unit.position, radius: unit.selected ? 2 : 1, color: color)
            if unit.selected { drawMinimapDot(at: unit.position, radius: 3, color: (255, 218, 50, 220)) }
        }
        drawMinimapCross(at: cameraCenter, color: (255, 230, 70, 245))
        drawMinimapBorder(inset: inset - 1, mapSize: mapSize + 2)
        minimapPixels.withUnsafeBytes {
            minimapTexture.replace(
                region: MTLRegionMake2D(0, 0, size, size),
                mipmapLevel: 0,
                withBytes: $0.baseAddress!,
                bytesPerRow: size * 4
            )
        }
        minimapTextureDirty = false
    }
    func minimapTerrainColor(_ cell: Int) -> (UInt8, UInt8, UInt8, UInt8) {
        if terrainWater[cell] { return (48, 128, 190, 255) }
        if terrainObstacles[cell] > 0 { return (162, 164, 172, 255) }
        let height = terrainHeights[cell]
        if height > 0 {
            let t = Float(min(Renderer.terrainMaxHeight, height)) / Float(Renderer.terrainMaxHeight)
            return (UInt8(38 + 62 * t), UInt8(76 + 52 * t), UInt8(36 + 58 * t), 255)
        }
        if height < 0 { return (78, 52, 30, 255) }
        return (22, 58, 32, 255)
    }
    func minimapColor(_ color: SIMD4<Float>) -> (UInt8, UInt8, UInt8, UInt8) {
        (
            UInt8(max(0, min(255, Int(color.x * 255)))),
            UInt8(max(0, min(255, Int(color.y * 255)))),
            UInt8(max(0, min(255, Int(color.z * 255)))),
            UInt8(max(0, min(255, Int(color.w * 255))))
        )
    }
    func darkened(_ color: (UInt8, UInt8, UInt8, UInt8), factor: Float) -> (UInt8, UInt8, UInt8, UInt8) {
        (
            UInt8(Float(color.0) * factor),
            UInt8(Float(color.1) * factor),
            UInt8(Float(color.2) * factor),
            color.3
        )
    }
    func minimapPixel(for position: SIMD3<Float>) -> (x: Int, y: Int) {
        let size = Renderer.minimapTextureSize
        let inset = Renderer.minimapInset
        let mapSize = size - inset * 2
        let span = Renderer.terrainHalf * 2
        let nx = max(0, min(0.999, (position.x + Renderer.terrainHalf) / span))
        let nz = max(0, min(0.999, (position.z + Renderer.terrainHalf) / span))
        let x = inset + Int(nx * Float(mapSize))
        let y = inset + mapSize - 1 - Int(nz * Float(mapSize))
        return (x, y)
    }
    func setMinimapPixel(x: Int, y: Int, color: (UInt8, UInt8, UInt8, UInt8)) {
        let size = Renderer.minimapTextureSize
        guard x >= 0 && x < size && y >= 0 && y < size else { return }
        let offset = (y * size + x) * 4
        minimapPixels[offset] = color.0
        minimapPixels[offset + 1] = color.1
        minimapPixels[offset + 2] = color.2
        minimapPixels[offset + 3] = color.3
    }
    func drawMinimapDot(at position: SIMD3<Float>, radius: Int, color: (UInt8, UInt8, UInt8, UInt8)) {
        let point = minimapPixel(for: position)
        for y in (point.y - radius)...(point.y + radius) {
            for x in (point.x - radius)...(point.x + radius) where (x - point.x) * (x - point.x) + (y - point.y) * (y - point.y) <= radius * radius {
                setMinimapPixel(x: x, y: y, color: color)
            }
        }
    }
    func drawMinimapSquare(at position: SIMD3<Float>, half: Int, color: (UInt8, UInt8, UInt8, UInt8)) {
        let point = minimapPixel(for: position)
        for y in (point.y - half)...(point.y + half) {
            for x in (point.x - half)...(point.x + half) {
                setMinimapPixel(x: x, y: y, color: color)
            }
        }
    }
    func drawMinimapCross(at position: SIMD3<Float>, color: (UInt8, UInt8, UInt8, UInt8)) {
        let point = minimapPixel(for: position)
        for d in -5...5 {
            setMinimapPixel(x: point.x + d, y: point.y, color: color)
            setMinimapPixel(x: point.x, y: point.y + d, color: color)
        }
    }
    func drawMinimapBorder(inset: Int, mapSize: Int) {
        let color: (UInt8, UInt8, UInt8, UInt8) = (142, 142, 142, 240)
        let max = inset + mapSize - 1
        for i in inset...max {
            setMinimapPixel(x: i, y: inset, color: color)
            setMinimapPixel(x: i, y: max, color: color)
            setMinimapPixel(x: inset, y: i, color: color)
            setMinimapPixel(x: max, y: i, color: color)
        }
    }
    func updateHealthBarBuffer() {
        healthBarVertices.removeAll(keepingCapacity: true)
        let basis = cameraBasis()
        for index in liveUnitIndices {
            let unit = units[index]
            guard unit.health > 0 && unit.garrisonedIn < 0 && (unit.selected || unit.health < 0.999) else { continue }
            appendHealthBar(for: unit, basis: basis)
        }
        healthBarVertexCount = healthBarVertices.count
        writeVertices(healthBarVertices, to: healthBarBuffers[frameIndex % Renderer.inFlightBuffers])
    }
    func updateCarryIndicatorBuffer() {
        carryIndicatorVertices.removeAll(keepingCapacity: true)
        let basis = cameraBasis()
        for index in liveUnitIndices {
            let unit = units[index]
            guard unit.health > 0 && unit.garrisonedIn < 0 && unit.carrying > 0 else { continue }
            appendCarryIndicator(for: unit, basis: basis)
        }
        carryIndicatorVertexCount = carryIndicatorVertices.count
        writeVertices(carryIndicatorVertices, to: carryIndicatorBuffers[frameIndex % Renderer.inFlightBuffers])
    }
    func appendHealthBar(for unit: Unit, basis: (eye: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>, forward: SIMD3<Float>)) {
        let health = min(1, max(0, unit.health))
        let center = unit.position + SIMD3<Float>(0, 0.76, 0)
        let towardCamera = -basis.forward * 0.02
        let fillWidth = 0.62 * health
        appendBillboardQuad(center: center + towardCamera, width: 0.70, height: 0.13, right: basis.right, up: basis.up, color: SIMD4<Float>(0.04, 0.04, 0.04, 1))
        guard fillWidth > 0 else { return }
        let fillCenter = center + towardCamera * 2 + basis.right * ((fillWidth - 0.62) * 0.5)
        appendBillboardQuad(center: fillCenter, width: fillWidth, height: 0.07, right: basis.right, up: basis.up, color: Renderer.healthBarColor(health))
    }
    func appendCarryIndicator(for unit: Unit, basis: (eye: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>, forward: SIMD3<Float>)) {
        let kind = max(0, min(Renderer.resourceTypeCount - 1, unit.carryingKind))
        let center = unit.position + SIMD3<Float>(0, 1.08, 0)
        let towardCamera = -basis.forward * 0.03
        appendCarryQuad(center: center + towardCamera, width: 0.34, height: 0.22, right: basis.right, up: basis.up, color: SIMD4<Float>(0.02, 0.02, 0.02, 0.86))
        appendCarryQuad(center: center + towardCamera * 2, width: 0.22, height: 0.13, right: basis.right, up: basis.up, color: Renderer.resourceColor(kind))
    }
    func appendBillboardQuad(center: SIMD3<Float>, width: Float, height: Float, right: SIMD3<Float>, up: SIMD3<Float>, color: SIMD4<Float>) {
        let r = right * (width * 0.5)
        let u = up * (height * 0.5)
        let a = center - r - u
        let b = center + r - u
        let c = center - r + u
        let d = center + r + u
        healthBarVertices += [
            Vertex(a.x, a.y, a.z, color), Vertex(b.x, b.y, b.z, color), Vertex(c.x, c.y, c.z, color),
            Vertex(b.x, b.y, b.z, color), Vertex(d.x, d.y, d.z, color), Vertex(c.x, c.y, c.z, color)
        ]
    }
    func appendCarryQuad(center: SIMD3<Float>, width: Float, height: Float, right: SIMD3<Float>, up: SIMD3<Float>, color: SIMD4<Float>) {
        let r = right * (width * 0.5)
        let u = up * (height * 0.5)
        let a = center - r - u
        let b = center + r - u
        let c = center - r + u
        let d = center + r + u
        carryIndicatorVertices += [
            Vertex(a.x, a.y, a.z, color), Vertex(b.x, b.y, b.z, color), Vertex(c.x, c.y, c.z, color),
            Vertex(b.x, b.y, b.z, color), Vertex(d.x, d.y, d.z, color), Vertex(c.x, c.y, c.z, color)
        ]
    }
    func liveTarget(_ i: Int) -> Int? {
        let target = units[i].attackTarget
        return target >= 0 && target < units.count && units[target].health > 0 && units[target].garrisonedIn < 0 ? target : nil
    }
    func nearestTarget(for i: Int, enemy: Bool, range: Float) -> Int? {
        var best = -1
        var bestDistance = range * range
        forUnitIndices(near: units[i].position, range: range) { j in
            guard units[j].enemy == enemy && units[j].health > 0 && units[j].garrisonedIn < 0 else { return }
            let distance = distanceSquared(units[i].position, units[j].position)
            if distance <= bestDistance {
                best = j
                bestDistance = distance
            }
        }
        return best >= 0 ? best : nil
    }
    func nearestUnit(from position: SIMD3<Float>, enemy: Bool, range: Float) -> Int? {
        var best = -1
        var bestDistance = range * range
        forUnitIndices(near: position, range: range) { i in
            guard units[i].enemy == enemy && units[i].health > 0 && units[i].garrisonedIn < 0 else { return }
            let distance = distanceSquared(position, units[i].position)
            if distance <= bestDistance {
                best = i
                bestDistance = distance
            }
        }
        return best >= 0 ? best : nil
    }
    func nearestEnemy(from position: SIMD3<Float>, range: Float) -> Int? {
        nearestUnit(from: position, enemy: true, range: range)
    }
    func nearestHostileUnit(from position: SIMD3<Float>, faction: Int, range: Float) -> Int? {
        var best = -1
        var bestDistance = range * range
        forUnitIndices(near: position, range: range) { i in
            guard units[i].health > 0 && units[i].garrisonedIn < 0 && factionsAreHostile(units[i].faction, faction) else { return }
            let distance = distanceSquared(position, units[i].position)
            if distance <= bestDistance {
                best = i
                bestDistance = distance
            }
        }
        return best >= 0 ? best : nil
    }
    func nearestBuilding(for unit: Int, range: Float) -> Int? {
        var best = -1
        var bestDistance = range * range
        for i in buildings.indices where buildings[i].health > 0 && factionsAreHostile(buildings[i].faction, units[unit].faction) {
            let distance = distanceSquared(units[unit].position, buildings[i].position)
            if distance <= bestDistance {
                best = i
                bestDistance = distance
            }
        }
        return best >= 0 ? best : nil
    }
    func damageBuilding(_ index: Int, amount: Float) -> Bool {
        let defense = Float(buildingDefensePoints(index))
        let baseHP = Renderer.buildingHitPoints[buildings[index].kind]
        let hitPointFactor = buildingMaxHitPoints(index) / baseHP
        buildings[index].health -= amount / ((1 + defense * 0.35) * hitPointFactor)
        guard buildings[index].health <= 0 else { return false }
        buildings[index].health = 0
        buildings[index].selected = false
        buildings[index].productionQueue = []
        buildings[index].productionTimer = 0
        let killer = isHostileToPlayer(buildings[index].faction) ? "player" : "enemy"
        for unitIndex in buildings[index].garrison {
            if units[unitIndex].health > 0 {
                markUnitKilled(unitIndex, by: killer)
                units[unitIndex].garrisonedIn = -1
            }
        }
        buildings[index].garrison.removeAll()
        refreshBlockedCells()
        return true
    }
    func updateBuildingAttacks(dt: Float, shots: inout [Vertex]) -> Bool {
        var killed = false
        for i in buildings.indices where buildings[i].health > 0 {
            buildings[i].cooldown = max(0, buildings[i].cooldown - dt)
            let attack = buildingAttackPoints(i)
            guard attack > 0, buildings[i].cooldown <= 0,
                  let target = nearestHostileUnit(from: buildings[i].position, faction: buildings[i].faction, range: Renderer.buildingAttackRange) else { continue }
            buildings[i].cooldown = Renderer.buildingAttackCooldown
            units[target].health -= Float(attack) * Renderer.buildingDamagePerPoint
            let color = buildings[i].enemy ? SIMD4<Float>(1, 0.25, 0.15, 1) : SIMD4<Float>(1.0, 0.88, 0.25, 1)
            shots.append(Vertex(buildings[i].position.x, Renderer.buildingHeight, buildings[i].position.z, color))
            shots.append(Vertex(units[target].position.x, 0.75, units[target].position.z, color))
            if units[target].health <= 0 {
                killed = true
                markUnitKilled(target, by: buildings[i].enemy ? "enemy" : "player")
            }
        }
        return killed
    }
    func updateCombat(dt: Float) -> (holding: Set<Int>, died: Bool) {
        var holding: Set<Int> = []
        var died = false
        var shots: [Vertex] = []
        for i in liveUnitIndices where units[i].health > 0 && units[i].garrisonedIn < 0 {
            units[i].cooldown = max(0, units[i].cooldown - dt)
        }
        for i in liveUnitIndices where units[i].health > 0 && units[i].garrisonedIn < 0 {
            if liveTarget(i) == nil, let building = nearestBuilding(for: i, range: Renderer.attackRange) {
                holding.insert(i)
                guard units[i].cooldown <= 0 else { continue }
                units[i].cooldown = Renderer.attackCooldown
                let damage = units[i].enemy ? Renderer.enemyDamage : friendlyDamage(kind: units[i].kind)
                let deadBuilding = damageBuilding(building, amount: damage)
                let color = units[i].enemy ? SIMD4<Float>(1, 0.25, 0.15, 1) : SIMD4<Float>(1, 0.95, 0.35, 1)
                shots.append(Vertex(units[i].position.x, 0.75, units[i].position.z, color))
                shots.append(Vertex(buildings[building].position.x, Renderer.buildingHeight, buildings[building].position.z, color))
                died = died || deadBuilding
                continue
            }
            let target: Int?
            if units[i].enemy {
                target = liveTarget(i)
            } else {
                let current = liveTarget(i)
                if let current, distanceSquared(units[i].position, units[current].position) <= Renderer.attackRange * Renderer.attackRange {
                    target = current
                } else {
                    target = nearestTarget(for: i, enemy: true, range: Renderer.attackRange)
                    if target == nil && current == nil { units[i].attackTarget = -1 }
                }
            }
            guard let target, distanceSquared(units[i].position, units[target].position) <= Renderer.attackRange * Renderer.attackRange else { continue }
            holding.insert(i)
            units[i].attackTarget = target
            guard units[i].cooldown <= 0 else { continue }
            units[i].cooldown = Renderer.attackCooldown
            units[target].health -= units[i].enemy ? Renderer.enemyDamage : friendlyDamage(kind: units[i].kind)
            let color = units[i].enemy ? SIMD4<Float>(1, 0.25, 0.15, 1) : SIMD4<Float>(1, 0.95, 0.35, 1)
            shots.append(Vertex(units[i].position.x, 0.75, units[i].position.z, color))
            shots.append(Vertex(units[target].position.x, 0.75, units[target].position.z, color))
            if units[target].health <= 0 {
                died = true
                markUnitKilled(target, by: units[i].enemy ? "enemy" : "player")
            } else if units[target].enemy && !units[i].enemy {
                units[target].attackTarget = i
            }
        }
        died = updateBuildingAttacks(dt: dt, shots: &shots) || died
        shotVertexCount = shots.count
        shotBuffer = shots.isEmpty ? nil : device.makeBuffer(bytes: shots, length: MemoryLayout<Vertex>.stride * shots.count)
        return (holding, died)
    }
    func startMatchLogging(_ logger: MatchLogger) {
        matchLogger = logger
        logger.start(
            playerUnits: liveUnitCount(enemy: false),
            enemyUnits: liveUnitCount(enemy: true),
            resources: resourceTotal(),
            exploredPercent: exploredPercent()
        )
    }
    func finishMatch(reason: String) {
        guard !matchFinished else { return }
        matchFinished = true
        let summary = matchLogger?.finish(
            reason: reason,
            playerUnits: liveUnitCount(enemy: false),
            enemyUnits: liveUnitCount(enemy: true),
            resources: resourceTotal(),
            exploredPercent: exploredPercent()
        ) ?? MatchSummary(dbPath: "", reason: reason, samples: [])
        onMatchFinished?(summary)
    }
    func liveUnitCount(enemy: Bool) -> Int {
        units.reduce(0) { $0 + (isHostileToPlayer($1.faction) == enemy && $1.health > 0 ? 1 : 0) }
    }
    func resourceTotal() -> Int {
        resourceStock.reduce(0, +)
    }
    func exploredPercent() -> Double {
        Double(exploredCellCount) / Double(Renderer.cellCount) * 100
    }
    func logExplorationIfNeeded() {
        let percent = Int(exploredPercent())
        guard percent > lastLoggedExploredPercent else { return }
        lastLoggedExploredPercent = percent
        matchLogger?.logExplored(percent: percent)
    }
    func markUnitKilled(_ index: Int, by killerFaction: String) {
        let faction = isHostileToPlayer(units[index].faction) ? "enemy" : "player"
        matchLogger?.logUnitKilled(faction: faction, kind: units[index].kind, by: killerFaction)
        units[index].health = 0
        units[index].selected = false
        clearOrder(for: index)
    }
    func writeInstances(_ instances: [Instance], to buffer: MTLBuffer) {
        guard !instances.isEmpty else { return }
        instances.withUnsafeBytes {
            buffer.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count)
        }
    }
    func writeVertices(_ vertices: [Vertex], to buffer: MTLBuffer) {
        guard !vertices.isEmpty else { return }
        vertices.withUnsafeBytes {
            buffer.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count)
        }
    }
    func writeTexturedInstances(_ instances: [TexturedInstance], to buffer: MTLBuffer) {
        guard !instances.isEmpty else { return }
        instances.withUnsafeBytes {
            buffer.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count)
        }
    }
    func updateGame(dt: Float) {
        guard !matchFinished else { return }
        frameIndex += 1
        let previousCameraCenter = cameraCenter
        let previousCameraYaw = cameraYaw
        let previousCameraHeight = cameraHeight
        let cameraSpeed: Float = 22.0 * dt
        let turnSpeed: Float = 1.7 * dt
        let zoomSpeed: Float = 36.0 * dt
        if keys.contains("q") { cameraYaw -= turnSpeed }
        if keys.contains("e") { cameraYaw += turnSpeed }
        if keys.contains("z") { cameraHeight = max(18, cameraHeight - zoomSpeed) }
        if keys.contains("x") { cameraHeight = min(90, cameraHeight + zoomSpeed) }
        let basis = cameraBasis()
        let forward = simd_normalize(SIMD3<Float>(basis.forward.x, 0, basis.forward.z))
        let right = simd_normalize(SIMD3<Float>(basis.right.x, 0, basis.right.z))
        if keys.contains("w") { cameraCenter += forward * cameraSpeed }
        if keys.contains("s") { cameraCenter -= forward * cameraSpeed }
        if keys.contains("a") { cameraCenter -= right * cameraSpeed }
        if keys.contains("d") { cameraCenter += right * cameraSpeed }
        cameraChangedThisFrame = cameraCenter != previousCameraCenter || cameraYaw != previousCameraYaw || cameraHeight != previousCameraHeight
        if multiplayer != nil && frameIndex.isMultiple(of: 30) { resourceBar?.needsDisplay = true }
        processMultiplayerCommands()
        var sectionStart = profiler.start()
        rebuildUnitGrid()
        profiler.stop("grid", sectionStart)
        if isNetworkClient {
            if applyPendingMultiplayerSnapshots() {
                sectionStart = profiler.start()
                rebuildUnitGrid()
                profiler.stop("grid", sectionStart)
                sectionStart = profiler.start()
                updatePathBuffer()
                profiler.stop("pathPreview", sectionStart)
                unitSummary?.needsDisplay = true
                resourceBar?.needsDisplay = true
                minimap?.needsDisplay = true
            }
            return
        }
        sectionStart = profiler.start()
        let workerChanged = updateWorkerGathering(dt: dt)
        profiler.stop("workers", sectionStart)
        sectionStart = profiler.start()
        let productionChanged = updateProduction(dt: dt)
        profiler.stop("production", sectionStart)
        sectionStart = profiler.start()
        let enemyChanged = updateEnemyAI(dt: dt)
        profiler.stop("enemyAI", sectionStart)
        sectionStart = profiler.start()
        let combat = updateCombat(dt: dt)
        profiler.stop("combat", sectionStart)
        if combat.died { fogBufferDirty = true }
        if combat.died || workerChanged || productionChanged {
            sectionStart = profiler.start()
            rebuildFlows()
            profiler.stop("flow", sectionStart)
        }
        sectionStart = profiler.start()
        planWaitingUnits()
        profiler.stop("pathPlan", sectionStart)
        sectionStart = profiler.start()
        var needsFlowRebuild = false
        for i in liveUnitIndices where units[i].health > 0 && units[i].garrisonedIn < 0 && !combat.holding.contains(i) {
            let current = Renderer.cellFor(units[i].position)
            if units[i].path.isEmpty && units[i].goal >= 0 && current == units[i].goal && liveTarget(i) == nil {
                if !finishGarrisonTrip(i, at: current), !finishWorkerTrip(i, at: current) {
                    finishUnit(i, at: current)
                }
                needsFlowRebuild = true
            }
            guard let next = units[i].path.first else { continue }
            let fromCell = Renderer.cellFor(units[i].position)
            let delta = next - units[i].position
            let flatDelta = SIMD3<Float>(delta.x, 0, delta.z)
            let distance = simd_length(flatDelta)
            if distance < 0.03 {
                units[i].position = next
                units[i].path.removeFirst()
                units[i].lastCell = fromCell
                let arrivedCell = Renderer.cellFor(units[i].position)
                if units[i].path.isEmpty && liveTarget(i) == nil && (arrivedCell == units[i].goal || flows[units[i].order]?[arrivedCell] == 0) {
                    if !finishGarrisonTrip(i, at: arrivedCell), !finishWorkerTrip(i, at: arrivedCell) {
                        finishUnit(i, at: arrivedCell)
                    }
                    needsFlowRebuild = true
                }
            } else {
                units[i].position += simd_normalize(flatDelta) * min(5.0 * dt, distance)
            }
        }
        rebuildUnitGrid()
        profiler.stop("move", sectionStart)
        if needsFlowRebuild {
            sectionStart = profiler.start()
            rebuildFlows()
            profiler.stop("flow", sectionStart)
        }
        if combat.died || workerChanged || productionChanged || enemyChanged {
            unitSummary?.needsDisplay = true
            resourceBar?.needsDisplay = true
            minimap?.needsDisplay = true
        }
        if combat.died || workerChanged || productionChanged || enemyChanged || needsFlowRebuild || frameIndex.isMultiple(of: Renderer.pathRefreshFrames) {
            sectionStart = profiler.start()
            updatePathBuffer()
            profiler.stop("pathPreview", sectionStart)
        }
        broadcastMultiplayerSnapshot(dt: dt)
        if let matchLogger {
            let playerUnits = liveUnitCount(enemy: false)
            let enemyUnits = liveUnitCount(enemy: true)
            matchLogger.tick(dt: dt, playerUnits: playerUnits, enemyUnits: enemyUnits, resources: resourceTotal(), exploredPercent: exploredPercent())
            if enemyUnits == 0 {
                finishMatch(reason: "enemy_annihilated")
            }
        } else if onMatchFinished != nil && liveUnitCount(enemy: true) == 0 {
            finishMatch(reason: "enemy_annihilated")
        }
    }
    func cameraBasis() -> (eye: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>, forward: SIMD3<Float>) {
        let base = SIMD3<Float>(28, 26, 36)
        let rotated = SIMD3<Float>(
            base.x * cos(cameraYaw) - base.z * sin(cameraYaw),
            base.y,
            base.x * sin(cameraYaw) + base.z * cos(cameraYaw)
        )
        let eye = cameraCenter + rotated
        let forward = simd_normalize(cameraCenter - eye)
        let right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
        let up = simd_cross(right, forward)
        return (eye, right, up, forward)
    }
    func viewProjection(aspect: Float) -> simd_float4x4 {
        let basis = cameraBasis()
        let view = Renderer.lookAt(eye: basis.eye, target: cameraCenter)
        let projection = Renderer.orthographic(width: cameraHeight * aspect, height: cameraHeight, near: 0.1, far: 260)
        return projection * view
    }
    static func lookAt(eye: SIMD3<Float>, target: SIMD3<Float>) -> simd_float4x4 {
        let z = simd_normalize(eye - target)
        let x = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), z))
        let y = simd_cross(z, x)
        return simd_float4x4(columns: (
            SIMD4<Float>(x.x, y.x, z.x, 0),
            SIMD4<Float>(x.y, y.y, z.y, 0),
            SIMD4<Float>(x.z, y.z, z.z, 0),
            SIMD4<Float>(-simd_dot(x, eye), -simd_dot(y, eye), -simd_dot(z, eye), 1)
        ))
    }
    static func orthographic(width: Float, height: Float, near: Float, far: Float) -> simd_float4x4 {
        let z = 1 / (near - far)
        return simd_float4x4(columns: (
            SIMD4<Float>(2 / width, 0, 0, 0),
            SIMD4<Float>(0, 2 / height, 0, 0),
            SIMD4<Float>(0, 0, z, 0),
            SIMD4<Float>(0, 0, near * z, 1)
        ))
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable,
              let pass = view.currentRenderPassDescriptor,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            return
        }
        profiler.beginFrame()
        let dt = fpsStats.tick()
        if Int(fpsStats.globalCount).isMultiple(of: 6) { fpsGraph?.needsDisplay = true }
        var sectionStart = profiler.start()
        updateGame(dt: dt)
        profiler.stop("game", sectionStart)
        if cameraChangedThisFrame || frameIndex.isMultiple(of: Renderer.labelRefreshFrames) { worldLabels?.needsDisplay = true }
        if frameIndex.isMultiple(of: Renderer.minimapRefreshFrames) { minimapTextureDirty = true }
        if terrainBufferDirty {
            sectionStart = profiler.start()
            updateTerrainBuffer()
            profiler.stop("terrain", sectionStart)
        }
        sectionStart = profiler.start()
        updateResourceBuffer()
        updateUnitBuffers()
        profiler.stop("units", sectionStart)
        sectionStart = profiler.start()
        updateHealthBarBuffer()
        updateCarryIndicatorBuffer()
        profiler.stop("bars", sectionStart)
        var fogUpdatedThisFrame = false
        if fogBufferDirty || frameIndex.isMultiple(of: Renderer.fogRefreshFrames) {
            sectionStart = profiler.start()
            updateFogBuffer()
            profiler.stop("fog", sectionStart)
            fogUpdatedThisFrame = true
        }
        if minimapTextureDirty && !fogUpdatedThisFrame {
            sectionStart = profiler.start()
            updateMinimapTexture()
            profiler.stop("minimap", sectionStart)
        }
        sectionStart = profiler.start()
        var uniforms = Uniforms(
            viewProjection: viewProjection(aspect: Float(view.bounds.width / view.bounds.height)),
            offset: SIMD4<Float>(0, 0, 0, 0)
        )
        var texturedUniforms = TexturedUniforms(
            viewProjection: uniforms.viewProjection,
            offset: SIMD4<Float>(0, 0, 0, 0),
            atlasRect: SIMD4<Float>(0, 0, 1, 1),
            tint: SIMD4<Float>(1, 1, 1, 1)
        )
        if terrainTileInstanceCount > 0 {
            encoder.setRenderPipelineState(texturedPipeline)
            encoder.setDepthStencilState(depthState)
            encoder.setVertexBytes(&texturedUniforms, length: MemoryLayout<TexturedUniforms>.stride, index: 1)
            encoder.setFragmentBytes(&texturedUniforms, length: MemoryLayout<TexturedUniforms>.stride, index: 1)
            encoder.setVertexBuffer(terrainTileBuffer, offset: 0, index: 0)
            encoder.setVertexBuffer(terrainTileInstanceBuffers[terrainBufferIndex], offset: 0, index: 2)
            encoder.setFragmentTexture(terrainAtlasTexture, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: terrainTileVertexCount, instanceCount: terrainTileInstanceCount)
        }
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depthState)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setVertexBuffer(zeroInstanceBuffer, offset: 0, index: 2)
        encoder.setVertexBuffer(gridBuffer, offset: 0, index: 0)
        encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: gridVertexCount)
        for level in 0..<Renderer.terrainMaxHeight where terrainHeightInstanceCounts[level] > 0 {
            encoder.setVertexBuffer(terrainHeightBuffers[level], offset: 0, index: 0)
            encoder.setVertexBuffer(terrainHeightInstanceBuffers[level][terrainBufferIndex], offset: 0, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: terrainHeightVertexCounts[level], instanceCount: terrainHeightInstanceCounts[level])
        }
        if terrainLowInstanceCount > 0 {
            encoder.setVertexBuffer(terrainLowBuffer, offset: 0, index: 0)
            encoder.setVertexBuffer(terrainLowInstanceBuffers[terrainBufferIndex], offset: 0, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: terrainLowVertexCount, instanceCount: terrainLowInstanceCount)
        }
        if waterInstanceCount > 0 {
            encoder.setVertexBuffer(waterBuffer, offset: 0, index: 0)
            encoder.setVertexBuffer(waterInstanceBuffers[terrainBufferIndex], offset: 0, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: waterVertexCount, instanceCount: waterInstanceCount)
        }
        if mapObstacleInstanceCount > 0 {
            encoder.setVertexBuffer(mapObstacleBuffer, offset: 0, index: 0)
            encoder.setVertexBuffer(mapObstacleInstanceBuffers[terrainBufferIndex], offset: 0, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: mapObstacleVertexCount, instanceCount: mapObstacleInstanceCount)
        }
        if let pathBuffer {
            encoder.setVertexBuffer(pathBuffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: pathVertexCount)
        }
        if let shotBuffer {
            encoder.setVertexBuffer(shotBuffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: shotVertexCount)
        }
        encoder.setVertexBuffer(obstacleCubeBuffer, offset: 0, index: 0)
        encoder.setVertexBuffer(obstacleInstanceBuffer, offset: 0, index: 2)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 36, instanceCount: obstacleCells.count)
        for building in buildings where building.health > 0 {
            var instance = Instance(
                offset: SIMD4<Float>(building.position.x, building.position.y, building.position.z, 0),
                tint: buildingTint(for: building)
            )
            encoder.setVertexBuffer(buildingBuffers[building.kind], offset: 0, index: 0)
            encoder.setVertexBytes(&instance, length: MemoryLayout<Instance>.stride, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: buildingVertexCounts[building.kind], instanceCount: 1)
        }
        drawBuildPreview(encoder)
        if resourceInstanceCount > 0 {
            for resource in resourceNodes where resource.amount > 0 {
                let style = Renderer.clampedResourceStyle(resource.style)
                var instance = Instance(
                    offset: SIMD4<Float>(resource.position.x, resource.position.y, resource.position.z, 0),
                    tint: Renderer.resourceTint(kind: resource.kind, amount: resource.amount)
                )
                encoder.setVertexBuffer(resourceBuffers[style], offset: 0, index: 0)
                encoder.setVertexBytes(&instance, length: MemoryLayout<Instance>.stride, index: 2)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: resourceVertexCounts[style], instanceCount: 1)
            }
        }
        for kind in 0..<Renderer.unitTypeCount where unitInstanceCounts[kind] > 0 {
            encoder.setVertexBuffer(unitBuffers[kind], offset: 0, index: 0)
            encoder.setVertexBuffer(unitInstanceBuffers[kind][frameIndex % Renderer.inFlightBuffers], offset: 0, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: unitVertexCounts[kind], instanceCount: unitInstanceCounts[kind])
        }
        if healthBarVertexCount > 0 {
            encoder.setVertexBuffer(healthBarBuffers[frameIndex % Renderer.inFlightBuffers], offset: 0, index: 0)
            encoder.setVertexBuffer(zeroInstanceBuffer, offset: 0, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: healthBarVertexCount)
        }
        if carryIndicatorVertexCount > 0 {
            encoder.setVertexBuffer(carryIndicatorBuffers[frameIndex % Renderer.inFlightBuffers], offset: 0, index: 0)
            encoder.setVertexBuffer(zeroInstanceBuffer, offset: 0, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: carryIndicatorVertexCount)
        }
        if !mapEditorEnabled {
            encoder.setRenderPipelineState(fogPipeline)
            encoder.setDepthStencilState(fogDepthState)
            encoder.setVertexBuffer(planeBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentTexture(fogTexture, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        }
        drawMinimapTexture(encoder: encoder, viewSize: view.bounds.size)
        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()
        profiler.stop("encode", sectionStart)
        profiler.endFrame()
    }
    func drawMinimapTexture(encoder: MTLRenderCommandEncoder, viewSize: CGSize) {
        let size = Float(Renderer.minimapDisplaySize)
        let margin: Float = 14
        let preferredBottom = Float(14 + 156 + 12)
        let viewWidth = Float(viewSize.width)
        let viewHeight = Float(viewSize.height)
        guard viewWidth > size + margin * 2, viewHeight > size + margin * 2 else { return }
        let left = viewWidth - size - margin
        let bottom = max(margin, min(preferredBottom, viewHeight - size - margin))
        func clipX(_ x: Float) -> Float { x / viewWidth * 2 - 1 }
        func clipY(_ y: Float) -> Float { y / viewHeight * 2 - 1 }
        let x0 = clipX(left)
        let x1 = clipX(left + size)
        let y0 = clipY(bottom)
        let y1 = clipY(bottom + size)
        let vertices = [
            Vertex(x0, y0, 0, SIMD4<Float>(0, 1, 0, 1)),
            Vertex(x1, y0, 0, SIMD4<Float>(1, 1, 0, 1)),
            Vertex(x0, y1, 0, SIMD4<Float>(0, 0, 0, 1)),
            Vertex(x1, y0, 0, SIMD4<Float>(1, 1, 0, 1)),
            Vertex(x1, y1, 0, SIMD4<Float>(1, 0, 0, 1)),
            Vertex(x0, y1, 0, SIMD4<Float>(0, 0, 0, 1))
        ]
        encoder.setRenderPipelineState(minimapPipeline)
        encoder.setDepthStencilState(fogDepthState)
        vertices.withUnsafeBytes {
            encoder.setVertexBytes($0.baseAddress!, length: $0.count, index: 0)
        }
        encoder.setFragmentTexture(minimapTexture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
    }
    func drawBuildPreview(_ encoder: MTLRenderCommandEncoder) {
        guard let kind = buildKind(for: pendingCommand),
              kind == buildPreviewKind,
              buildPreviewCell >= 0,
              buildingBuffers.indices.contains(kind) else { return }
        let center = Renderer.cellCenter(buildPreviewCell)
        let tint = buildPreviewValid ? SIMD4<Float>(0.30, 1.00, 0.36, 0.56) : SIMD4<Float>(1.00, 0.20, 0.16, 0.56)
        var instance = Instance(offset: SIMD4<Float>(center.x, center.y, center.z, 0), tint: tint)
        encoder.setDepthStencilState(fogDepthState)
        encoder.setVertexBuffer(buildingBuffers[kind], offset: 0, index: 0)
        encoder.setVertexBytes(&instance, length: MemoryLayout<Instance>.stride, index: 2)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: buildingVertexCounts[kind], instanceCount: 1)
        encoder.setDepthStencilState(depthState)
    }
}
