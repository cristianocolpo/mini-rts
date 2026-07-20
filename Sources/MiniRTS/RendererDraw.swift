import AppKit
import MetalKit
import MiniRTSCore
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
            friendlyUnitGridBuckets[i].removeAll(keepingCapacity: true)
            hostileUnitGridBuckets[i].removeAll(keepingCapacity: true)
        }
        liveUnitIndices.removeAll(keepingCapacity: true)
        friendlyLiveUnitIndices.removeAll(keepingCapacity: true)
        hostileLiveUnitIndices.removeAll(keepingCapacity: true)
        for i in units.indices where units[i].health > 0 && units[i].garrisonedIn < 0 {
            liveUnitIndices.append(i)
            let bucket = Renderer.unitGridBucket(for: Renderer.cellFor(units[i].position))
            unitGridBuckets[bucket].append(i)
            if isHostileToPlayer(units[i].faction) {
                hostileUnitGridBuckets[bucket].append(i)
                hostileLiveUnitIndices.append(i)
            } else {
                friendlyUnitGridBuckets[bucket].append(i)
                friendlyLiveUnitIndices.append(i)
            }
        }
    }
    func forUnitIndices(
        near position: SIMD3<Float>,
        range: Float,
        hostileToPlayer: Bool? = nil,
        _ visit: (Int) -> Void
    ) {
        let center = Renderer.cellFor(position)
        let radius = Int(ceil(range / Renderer.cellSize))
        let minX = max(0, (Renderer.cellX(center) - radius) / Renderer.unitGridCellSpan)
        let maxX = min(Renderer.unitGridSize - 1, (Renderer.cellX(center) + radius) / Renderer.unitGridCellSpan)
        let minZ = max(0, (Renderer.cellZ(center) - radius) / Renderer.unitGridCellSpan)
        let maxZ = min(Renderer.unitGridSize - 1, (Renderer.cellZ(center) + radius) / Renderer.unitGridCellSpan)
        let buckets: [[Int]]
        if let hostileToPlayer {
            buckets = hostileToPlayer ? hostileUnitGridBuckets : friendlyUnitGridBuckets
        } else {
            buckets = unitGridBuckets
        }
        for z in minZ...maxZ {
            for x in minX...maxX {
                for index in buckets[z * Renderer.unitGridSize + x] {
                    visit(index)
                }
            }
        }
    }
    func pathColor(for unit: Unit) -> SIMD4<Float> {
        if unit.attackMove { return SIMD4<Float>(1.0, 0.45, 0.18, 1) }
        if unit.patrolEnd >= 0 { return SIMD4<Float>(0.74, 0.50, 1.0, 1) }
        if unit.resourceTarget >= 0 { return unit.returningResource ? SIMD4<Float>(1.0, 0.82, 0.20, 1) : SIMD4<Float>(0.20, 0.95, 0.78, 1) }
        if unit.workBuilding >= 0 { return SIMD4<Float>(0.20, 0.95, 0.78, 1) }
        if unit.garrisonTarget >= 0 { return SIMD4<Float>(0.36, 0.70, 1.0, 1) }
        return SIMD4<Float>(1.0, 0.9, 0.25, 1)
    }
    func updateUnitBuffers(viewProjection: simd_float4x4? = nil, aspect: Float = 1) {
        for kind in unitInstancesByKind.indices {
            unitInstancesByKind[kind].removeAll(keepingCapacity: true)
        }
        for index in liveUnitIndices {
            guard units[index].health > 0 && units[index].garrisonedIn < 0 else { continue }
            guard isRenderVisible(units[index].position, radius: 2, viewProjection: viewProjection, aspect: aspect) else { continue }
            let kind = Renderer.clampedUnitKind(units[index].kind)
            let animationName = unitAnimationName(for: index)
            let animation = unitAnimationFrames(named: animationName, kind: kind, unitIndex: index)
            let heading = unitHeading(for: index)
            units[index].facing = heading
            let unit = units[index]
            let groundY = terrainDisplayHeight(x: unit.position.x, z: unit.position.z)
            unitInstancesByKind[kind].append(UnitInstance(
                offset: SIMD4<Float>(unit.position.x, unit.position.y + groundY, unit.position.z, heading),
                tint: unitTint(for: unit, kind: kind),
                animation: animation
            ))
        }
        for kind in unitInstancesByKind.indices {
            unitInstanceCounts[kind] = unitInstancesByKind[kind].count
            writeUnitInstances(unitInstancesByKind[kind], to: unitInstanceBuffers[kind][renderBufferIndex])
        }
    }
    func updateUnitLOD(viewPixelHeight: Float) {
        let projectedHeight = viewPixelHeight * Renderer.unitLODReferenceHeight / max(cameraHeight, 1)
        let nearLower = Renderer.unitLODNearPixels * (1 - Renderer.unitLODHysteresis)
        let nearUpper = Renderer.unitLODNearPixels * (1 + Renderer.unitLODHysteresis)
        let farLower = Renderer.unitLODFarPixels * (1 - Renderer.unitLODHysteresis)
        let farUpper = Renderer.unitLODFarPixels * (1 + Renderer.unitLODHysteresis)
        switch activeUnitLOD {
        case 0 where projectedHeight < nearLower:
            activeUnitLOD = 1
        case 1 where projectedHeight > nearUpper:
            activeUnitLOD = 0
        case 1 where projectedHeight < farLower:
            activeUnitLOD = 2
        case 2 where projectedHeight > farUpper:
            activeUnitLOD = 1
        default:
            break
        }
    }
    func unitAnimationName(for index: Int) -> String {
        let unit = units[index]
        if unit.kind == Renderer.workerKind {
            let workingAtConstruction = unit.constructionTarget >= 0 && unit.goal < 0 && unit.path.isEmpty
            if workingAtConstruction || unit.workAnimation == UnitWorkAnimation.construction.rawValue {
                return "build"
            }
            if let gathering = activeGatheringAnimation(for: unit) { return gathering }
            if let work = explicitWorkAnimation(unit.workAnimation) { return work }
        }
        if unitIsAttacking(index) { return "attack" }
        if !unit.path.isEmpty || unit.goal >= 0 { return "move" }
        if unit.holdPosition { return "defend" }
        return "idle"
    }
    func activeGatheringAnimation(for unit: Unit) -> String? {
        if buildings.indices.contains(unit.workBuilding), !unit.returningResource,
           unit.goal < 0, unit.path.isEmpty {
            switch buildings[unit.workBuilding].kind {
            case Renderer.fieldKind: return "farm"
            case Renderer.livestockKind: return "livestock"
            default: return nil
            }
        }
        guard !unit.returningResource, unit.goal < 0, unit.path.isEmpty,
              resourceNodes.indices.contains(unit.resourceTarget) else { return nil }
        switch Renderer.clampedResourceStyle(resourceNodes[unit.resourceTarget].style) {
        case Renderer.resourceOrchard: return "berries"
        case Renderer.resourceStonePile, Renderer.resourceGoldPile: return "mine"
        case Renderer.resourceField: return "farm"
        case Renderer.resourceLivestock: return "livestock"
        case Renderer.resourceForest: return "woodcut"
        default: return nil
        }
    }
    func explicitWorkAnimation(_ rawValue: Int) -> String? {
        guard let animation = UnitWorkAnimation(rawValue: rawValue) else { return nil }
        switch animation {
        case .construction: return "build"
        case .berries: return "berries"
        case .mine: return "mine"
        case .farm: return "farm"
        case .livestock: return "livestock"
        case .woodcut: return "woodcut"
        case .none: return nil
        }
    }
    func unitIsAttacking(_ index: Int) -> Bool {
        let unit = units[index]
        guard unit.path.isEmpty else { return false }
        if unit.cooldown > 0 { return true }
        guard units.indices.contains(unit.attackTarget), units[unit.attackTarget].health > 0 else { return false }
        let delta = units[unit.attackTarget].position - unit.position
        return delta.x * delta.x + delta.z * delta.z <= Renderer.attackRange * Renderer.attackRange
    }
    func unitAnimationFrames(named name: String, kind: Int, unitIndex: Int) -> SIMD4<Float> {
        guard unitAnimationClips.indices.contains(kind) else { return SIMD4<Float>(repeating: 0) }
        let clips = unitAnimationClips[kind]
        guard let clip = clips.first(where: { $0.name == name })
                ?? clips.first(where: { $0.name == "idle" })
                ?? clips.first else { return SIMD4<Float>(repeating: 0) }
        guard clip.frameCount > 1 else {
            return SIMD4<Float>(Float(clip.firstFrame), Float(clip.firstFrame), 0, 0)
        }
        if clip.name == "attack", units[unitIndex].cooldown > 0 {
            let remaining = min(1, max(0, units[unitIndex].cooldown / Renderer.attackCooldown))
            let frame = (1 - remaining) * Float(clip.frameCount - 1)
            let localA = min(clip.frameCount - 1, Int(frame))
            let localB = min(clip.frameCount - 1, localA + 1)
            return SIMD4<Float>(
                Float(clip.firstFrame + localA),
                Float(clip.firstFrame + localB),
                frame - Float(localA),
                0
            )
        }
        let phase = Float((unitIndex * 37) % 97) / 97
        let frame = ((renderTime + phase) * clip.fps).truncatingRemainder(dividingBy: Float(clip.frameCount))
        let localA = Int(frame)
        let localB = (localA + 1) % clip.frameCount
        return SIMD4<Float>(
            Float(clip.firstFrame + localA),
            Float(clip.firstFrame + localB),
            frame - Float(localA),
            0
        )
    }
    func unitHeading(for index: Int) -> Float {
        let unit = units[index]
        var targets: [SIMD3<Float>] = []
        if let next = unit.path.first { targets.append(next) }
        if units.indices.contains(unit.attackTarget), units[unit.attackTarget].health > 0 {
            targets.append(units[unit.attackTarget].position)
        }
        if resourceNodes.indices.contains(unit.resourceTarget) {
            targets.append(resourceNodes[unit.resourceTarget].position)
        }
        if buildings.indices.contains(unit.constructionTarget), buildings[unit.constructionTarget].health > 0 {
            targets.append(buildings[unit.constructionTarget].position)
        }
        if buildings.indices.contains(unit.workBuilding), buildings[unit.workBuilding].health > 0 {
            targets.append(buildings[unit.workBuilding].position)
        }
        for target in targets {
            let delta = target - unit.position
            if delta.x * delta.x + delta.z * delta.z > 0.0001 {
                return atan2(delta.x, delta.z)
            }
        }
        return unit.facing
    }
    func updateBuildingBuffers(viewProjection: simd_float4x4? = nil, aspect: Float = 1) {
        for meshIndex in buildingInstancesByMesh.indices {
            buildingInstancesByMesh[meshIndex].removeAll(keepingCapacity: true)
        }
        for (index, building) in buildings.enumerated() where building.health > 0 {
            guard isRenderVisible(building.position, radius: 8, viewProjection: viewProjection, aspect: aspect) else { continue }
            let meshIndex = renderMeshIndex(for: building)
            guard buildingInstancesByMesh.indices.contains(meshIndex) else { continue }
            var instance = makeBuildingRenderInstance(building, meshIndex: meshIndex)
            if index == pendingGarrisonBuilding {
                instance.tint = pendingGarrisonTint(for: building)
            }
            buildingInstancesByMesh[meshIndex].append(instance)
        }
        for meshIndex in buildingInstancesByMesh.indices {
            buildingInstanceCounts[meshIndex] = buildingInstancesByMesh[meshIndex].count
            writeBuildingInstances(
                buildingInstancesByMesh[meshIndex],
                to: buildingInstanceBuffers[meshIndex][renderBufferIndex]
            )
        }
    }
    func renderMeshIndex(for building: Building) -> Int {
        guard building.constructionGroup >= 0 else { return building.kind }
        if building.kind == Renderer.palisadeKind { return Renderer.palisadeSegmentMesh }
        if building.kind == Renderer.wallKind { return Renderer.wallSegmentMesh }
        return building.kind
    }
    func renderConstructionReveal(kind: Int, progress: Float) -> Float {
        let clampedProgress = max(0, min(1, progress))
        if clampedProgress >= 0.999 { return 1 }
        let clampedKind = max(0, min(Renderer.constructionStages.count - 1, kind))
        let stageCount = max(1, Renderer.constructionStages[clampedKind])
        let stage = min(stageCount - 1, Int(clampedProgress * Float(stageCount)))
        return Float(stage + 1) / Float(stageCount + 1)
    }
    func makeBuildingRenderInstance(_ building: Building, meshIndex: Int) -> BuildingInstance {
        let progress = max(0, min(1, building.constructionProgress))
        let reveal = renderConstructionReveal(kind: building.kind, progress: progress)
        let meshHeight = buildingMeshHeights.indices.contains(meshIndex) ? buildingMeshHeights[meshIndex] : Renderer.buildingHeight
        let groundY = terrainDisplayHeight(x: building.position.x, z: building.position.z)
        return BuildingInstance(
            offset: SIMD4<Float>(building.position.x, building.position.y + groundY, building.position.z, building.rotationY),
            tint: buildingTint(for: building),
            construction: SIMD4<Float>(meshHeight * reveal, progress, reveal, 0)
        )
    }
    func updateResourceBuffer(viewProjection: simd_float4x4? = nil, aspect: Float = 1) {
        for style in resourceInstancesByStyle.indices {
            resourceInstancesByStyle[style].removeAll(keepingCapacity: true)
        }
        for (index, resource) in resourceNodes.enumerated() where resource.amount > 0 {
            guard isRenderVisible(resource.position, radius: 3, viewProjection: viewProjection, aspect: aspect) else { continue }
            let style = Renderer.clampedResourceStyle(resource.style)
            let animationPhase = style == Renderer.resourceFishShoal ? Float(index + 1) : 0
            let groundY = style == Renderer.resourceFishShoal
                ? 0
                : terrainDisplayHeight(x: resource.position.x, z: resource.position.z)
            resourceInstancesByStyle[style].append(Instance(
                offset: SIMD4<Float>(resource.position.x, groundY, resource.position.z, animationPhase),
                tint: Renderer.resourceTint(kind: resource.kind, amount: resource.amount)
            ))
        }
        for style in resourceInstancesByStyle.indices {
            resourceInstanceCounts[style] = resourceInstancesByStyle[style].count
            writeInstances(resourceInstancesByStyle[style], to: resourceInstanceBuffers[style][renderBufferIndex])
        }
    }
    func isRenderVisible(_ position: SIMD3<Float>, radius: Float, viewProjection: simd_float4x4?, aspect: Float) -> Bool {
        guard let viewProjection else { return true }
        let clip = viewProjection * SIMD4<Float>(position.x, position.y, position.z, 1)
        let marginX = radius * 2 / max(cameraHeight * aspect, 1)
        let marginY = radius * 2 / max(cameraHeight, 1)
        return clip.x >= -clip.w - marginX && clip.x <= clip.w + marginX
            && clip.y >= -clip.w - marginY && clip.y <= clip.w + marginY
    }
    func updateEditorCursor(at point: NSPoint, in size: CGSize) {
        guard mapEditorEnabled else { editorCursorCell = -1; return }
        let ray = makeRay(from: point, in: size)
        guard let hit = rayHitsPlane(origin: ray.origin, direction: ray.direction) else {
            editorCursorCell = -1
            return
        }
        editorCursorCell = Renderer.cellFor(hit)
    }
    func updateTerrainBuffer() {
        terrainBufferIndex = renderBufferIndex
        waterInstances.removeAll(keepingCapacity: true)
        mapObstacleInstances.removeAll(keepingCapacity: true)
        resetTerrainVisualMaterials()
        paintTerrainVisualMaterials()
        terrainVertexHeights = Renderer.makeTerrainVertexHeights(heights: terrainHeights, water: terrainWater)
        for cell in 0..<Renderer.cellCount {
            let packedHeight = UInt32(UInt8(bitPattern: Int8(clamping: terrainHeights[cell])))
            minimapTerrainCells[cell] = packedHeight
                | (terrainWater[cell] ? 1 << 8 : 0)
                | (terrainObstacles[cell] > 0 ? 1 << 9 : 0)
            let material = terrainTileMaterial(cell)
            terrainMaterialCodes[cell] = UInt8(terrainTileCode(col: material.col, row: material.row))
            let center = Renderer.cellCenter(cell)
            if terrainWater[cell] {
                let depth = waterDepthFactor(cell)
                waterInstances.append(Instance(
                    offset: SIMD4<Float>(center.x, 0, center.z, 0),
                    tint: SIMD4<Float>(depth, 0, 0, 1)
                ))
            }
            if terrainObstacles[cell] > 0 {
                let y = terrainDisplayHeight(x: center.x, z: center.z)
                mapObstacleInstances.append(Instance(offset: SIMD4<Float>(center.x, y, center.z, 0), tint: Renderer.mapObstacleTint()))
            }
        }
        rebuildTerrainMesh()
        waterInstanceCount = waterInstances.count
        mapObstacleInstanceCount = mapObstacleInstances.count
        writeInstances(waterInstances, to: waterInstanceBuffers[terrainBufferIndex])
        writeInstances(mapObstacleInstances, to: mapObstacleInstanceBuffers[terrainBufferIndex])
        terrainMaterialCodes.withUnsafeBytes {
            let buffer = terrainMaterialBuffers[terrainBufferIndex]
            buffer.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count)
            didModify(buffer, byteCount: $0.count)
        }
        terrainBufferDirty = false
    }
    func rebuildTerrainMesh() {
        let vertexGrid = Renderer.terrainVertexGridSize
        func heightAt(_ vx: Int, _ vz: Int) -> Float {
            let x = min(vertexGrid - 1, max(0, vx))
            let z = min(vertexGrid - 1, max(0, vz))
            return terrainVertexHeights[z * vertexGrid + x]
        }
        for vz in 0..<vertexGrid {
            for vx in 0..<vertexGrid {
                let height = terrainVertexHeights[vz * vertexGrid + vx]
                let normal = simd_normalize(SIMD3<Float>(
                    heightAt(vx - 1, vz) - heightAt(vx + 1, vz),
                    2 * Renderer.cellSize,
                    heightAt(vx, vz - 1) - heightAt(vx, vz + 1)
                ))
                let x = -Renderer.terrainHalf + Float(vx) * Renderer.cellSize
                let z = -Renderer.terrainHalf + Float(vz) * Renderer.cellSize
                terrainVertices[vz * vertexGrid + vx] = TerrainVertex(
                    position: SIMD4<Float>(x, height, z, 1),
                    normal: SIMD4<Float>(normal.x, normal.y, normal.z, 0)
                )
            }
        }
        terrainVertices.withUnsafeBytes {
            let buffer = terrainVertexBuffers[terrainBufferIndex]
            buffer.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count)
            didModify(buffer, byteCount: $0.count)
        }
    }
    func terrainDisplayHeight(x: Float, z: Float) -> Float {
        Renderer.sampleVertexHeights(terrainVertexHeights, x: x, z: z)
    }
    func terrainTileMaterial(_ cell: Int) -> (col: Int, row: Int) {
        if terrainWater[cell] { return (3, 1) }
        if terrainObstacles[cell] > 0 { return (0, 1) }
        let height = terrainHeights[cell]
        if height >= Renderer.mountainBlockHeight {
            return height > 2 ? (2, 3) : (0, 1)
        }
        if height < 0 { return cellTouchesWater(cell) ? (3, 1) : (1, 3) }
        if cellTouchesWater(cell) { return (3, 1) }
        if cellNearWater(cell, radius: 2) { return terrainVisualHash(cell) & 1 == 0 ? (0, 2) : (1, 2) }
        let visual = terrainVisualMaterials[cell]
        if visual >= 0 { return terrainTileFromCode(visual) }
        let x = Renderer.cellX(cell)
        let z = Renderer.cellZ(cell)
        let vegetation = Renderer.smoothTerrainNoise(x: x, z: z, scale: 14, seed: 71)
        if vegetation > 0.70 { return (1, 2) }
        if vegetation < 0.25 { return (0, 2) }
        return (0, 0)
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
    func cellNearWater(_ cell: Int, radius: Int) -> Bool {
        let centerX = Renderer.cellX(cell)
        let centerZ = Renderer.cellZ(cell)
        for z in max(0, centerZ - radius)...min(Renderer.gridSize - 1, centerZ + radius) {
            for x in max(0, centerX - radius)...min(Renderer.gridSize - 1, centerX + radius) {
                if terrainWater[Renderer.index(x: x, z: z)] { return true }
            }
        }
        return false
    }
    func waterDepthFactor(_ cell: Int) -> Float {
        let centerX = Renderer.cellX(cell)
        let centerZ = Renderer.cellZ(cell)
        for radius in 1...4 {
            for z in max(0, centerZ - radius)...min(Renderer.gridSize - 1, centerZ + radius) {
                for x in max(0, centerX - radius)...min(Renderer.gridSize - 1, centerX + radius) {
                    if !terrainWater[Renderer.index(x: x, z: z)] { return Float(radius - 1) / 3 }
                }
            }
        }
        return 1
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
        if visibleCellStamp == UInt32.max {
            visibleCellStamp = 1
            for i in visibleCellMarks.indices { visibleCellMarks[i] = 0 }
        }
        fogSourceStamp += 1
        if fogSourceStamp == Int.max {
            fogSourceStamp = 1
            for i in fogSourceMarks.indices { fogSourceMarks[i] = 0 }
        }
        fogSourceCells.removeAll(keepingCapacity: true)
        fogBuildingSourceCells.removeAll(keepingCapacity: true)
        for building in buildings {
            guard building.health > 0,
                  building.constructionProgress >= 1,
                  building.faction == Renderer.playerFaction else { continue }
            let cell = Renderer.fogIndex(forCell: Renderer.cellFor(building.position))
            if fogSourceMarks[cell] != fogSourceStamp {
                fogSourceMarks[cell] = fogSourceStamp
                fogBuildingSourceCells.append(cell)
            }
        }
        for index in friendlyLiveUnitIndices {
            let unit = units[index]
            guard unit.health > 0 && unit.garrisonedIn < 0 && !isHostileToPlayer(unit.faction) else { continue }
            let cell = Renderer.fogIndex(forCell: Renderer.cellFor(unit.position))
            if fogSourceMarks[cell] != fogSourceStamp {
                fogSourceMarks[cell] = fogSourceStamp
                fogSourceCells.append(cell)
            }
        }
        let extendedSight = technologyIsResearched(Renderer.technologyCelestialCoordinates)
        for cell in fogSourceCells {
            revealFog(
                from: cell,
                radius: extendedSight ? Renderer.fogTechnologySightRadius : Renderer.fogSightRadius,
                offsets: extendedSight ? Renderer.fogTechnologySightOffsets : Renderer.fogSightOffsets,
                linearOffsets: extendedSight ? Renderer.fogTechnologySightLinearOffsets : Renderer.fogSightLinearOffsets
            )
        }
        for cell in fogBuildingSourceCells {
            revealFog(from: cell, radius: Renderer.fogBuildingSightRadius,
                      offsets: Renderer.fogBuildingSightOffsets,
                      linearOffsets: Renderer.fogBuildingSightLinearOffsets)
        }
        logExplorationIfNeeded()
        fogBufferDirty = false
    }
    func revealFog(from cell: Int, radius: Int, offsets: [(dx: Int, dz: Int)], linearOffsets: [Int]) {
        let sourceX = cell % Renderer.fogTextureSize
        let sourceZ = cell / Renderer.fogTextureSize
        if sourceX >= radius && sourceX < Renderer.fogTextureSize - radius && sourceZ >= radius && sourceZ < Renderer.fogTextureSize - radius {
            for offset in linearOffsets {
                let visible = cell + offset
                if visibleCellMarks[visible] != visibleCellStamp {
                    visibleCellMarks[visible] = visibleCellStamp
                    markFogExplored(visible)
                }
            }
            return
        }
        for offset in offsets {
            let x = sourceX + offset.dx
            let z = sourceZ + offset.dz
            guard x >= 0 && x < Renderer.fogTextureSize && z >= 0 && z < Renderer.fogTextureSize else { continue }
            let visible = z * Renderer.fogTextureSize + x
            if visibleCellMarks[visible] != visibleCellStamp {
                visibleCellMarks[visible] = visibleCellStamp
                markFogExplored(visible)
            }
        }
    }
    func markFogExplored(_ fogCell: Int) {
        guard fogExploredCells.indices.contains(fogCell), !fogExploredCells[fogCell] else { return }
        fogExploredCells[fogCell] = true
        fogExploredGPU[fogCell] = 1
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
        minimapMarkers.removeAll(keepingCapacity: true)
        for resource in resourceNodes where resource.amount > 0 {
            let cell = Renderer.cellFor(resource.position)
            guard mapEditorEnabled || fogExploredCells[Renderer.fogIndex(forCell: cell)] else { continue }
            let color = resource.style == Renderer.resourceFishShoal
                ? SIMD4<Float>(0.20, 0.72, 0.92, 1)
                : Renderer.resourceColor(resource.kind)
            appendMinimapMarker(at: resource.position, radius: 2, shape: 0, color: color)
        }
        for building in buildings where building.health > 0 {
            let cell = Renderer.cellFor(building.position)
            let fogCell = Renderer.fogIndex(forCell: cell)
            let hostile = isHostileToPlayer(building.faction)
            guard !hostile || visibleCellMarks[fogCell] == visibleCellStamp || mapEditorEnabled else { continue }
            appendMinimapMarker(at: building.position, radius: building.selected ? 4 : 3, shape: 1,
                                color: factionBannerColor(for: building.faction, health: building.health))
        }
        for index in liveUnitIndices {
            let unit = units[index]
            let cell = Renderer.cellFor(unit.position)
            let fogCell = Renderer.fogIndex(forCell: cell)
            let hostile = isHostileToPlayer(unit.faction)
            guard !hostile || visibleCellMarks[fogCell] == visibleCellStamp || mapEditorEnabled else { continue }
            appendMinimapMarker(at: unit.position, radius: unit.selected ? 2 : 1, shape: 0,
                                color: factionBannerColor(for: unit.faction, health: unit.health))
            if unit.selected {
                appendMinimapMarker(at: unit.position, radius: 3, shape: 0,
                                    packedColor: packMinimapColor((255, 218, 50, 220)))
            }
        }
        appendMinimapMarker(at: cameraCenter, radius: 5, shape: 2,
                            packedColor: packMinimapColor((255, 230, 70, 245)))
        minimapMarkerCount = minimapMarkers.count
        for index in minimapComputeDirty.indices { minimapComputeDirty[index] = true }
        minimapTextureDirty = false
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
    func appendMinimapMarker(at position: SIMD3<Float>, radius: Int, shape: UInt32, color: SIMD4<Float>) {
        let rgba = (
            UInt8(max(0, min(255, Int(color.x * 255)))),
            UInt8(max(0, min(255, Int(color.y * 255)))),
            UInt8(max(0, min(255, Int(color.z * 255)))),
            UInt8(max(0, min(255, Int(color.w * 255))))
        )
        appendMinimapMarker(at: position, radius: radius, shape: shape, packedColor: packMinimapColor(rgba))
    }
    func appendMinimapMarker(at position: SIMD3<Float>, radius: Int, shape: UInt32, packedColor: UInt32) {
        let point = minimapPixel(for: position)
        minimapMarkers.append(MinimapMarker(
            position: SIMD2<UInt32>(UInt32(point.x), UInt32(point.y)),
            packedColor: packedColor,
            shapeAndRadius: shape | UInt32(radius << 8)
        ))
    }
    func packMinimapColor(_ color: (UInt8, UInt8, UInt8, UInt8)) -> UInt32 {
        UInt32(color.0) | UInt32(color.1) << 8 | UInt32(color.2) << 16 | UInt32(color.3) << 24
    }
    func prepareFogComputeBuffers() {
        writeUInt32(visibleCellMarks, to: fogVisibleBuffers[renderBufferIndex])
        writeUInt32(fogExploredGPU, to: fogExploredBuffers[renderBufferIndex])
    }
    func prepareMinimapComputeBuffers() {
        guard minimapComputeDirty[renderBufferIndex] else { return }
        writeUInt32(minimapTerrainCells, to: minimapTerrainBuffers[renderBufferIndex])
        guard !minimapMarkers.isEmpty else { return }
        minimapMarkers.withUnsafeBytes {
            let buffer = minimapMarkerBuffers[renderBufferIndex]
            guard $0.count <= buffer.length else { assertionFailure("Minimap marker buffer capacity exceeded"); return }
            buffer.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count)
            didModify(buffer, byteCount: $0.count)
        }
    }
    func writeUInt32(_ values: [UInt32], to buffer: MTLBuffer) {
        values.withUnsafeBytes {
            guard $0.count <= buffer.length else { assertionFailure("Compute buffer capacity exceeded"); return }
            buffer.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count)
            didModify(buffer, byteCount: $0.count)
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
        writeVertices(healthBarVertices, to: healthBarBuffers[renderBufferIndex])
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
        writeVertices(carryIndicatorVertices, to: carryIndicatorBuffers[renderBufferIndex])
    }
    func appendHealthBar(for unit: Unit, basis: (eye: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>, forward: SIMD3<Float>)) {
        let health = min(1, max(0, unit.health))
        let heights: [Float] = [1.42, 1.50, 1.42, 2.08]
        let groundY = terrainDisplayHeight(x: unit.position.x, z: unit.position.z)
        let center = unit.position + SIMD3<Float>(0, heights[Renderer.clampedUnitKind(unit.kind)] + groundY, 0)
        let towardCamera = -basis.forward * 0.02
        let fillWidth = 0.62 * health
        appendBillboardQuad(center: center + towardCamera, width: 0.70, height: 0.13, right: basis.right, up: basis.up, color: SIMD4<Float>(0.04, 0.04, 0.04, 1))
        guard fillWidth > 0 else { return }
        let fillCenter = center + towardCamera * 2 + basis.right * ((fillWidth - 0.62) * 0.5)
        appendBillboardQuad(center: fillCenter, width: fillWidth, height: 0.07, right: basis.right, up: basis.up, color: Renderer.healthBarColor(health))
    }
    func appendCarryIndicator(for unit: Unit, basis: (eye: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>, forward: SIMD3<Float>)) {
        let kind = max(0, min(Renderer.resourceTypeCount - 1, unit.carryingKind))
        let groundY = terrainDisplayHeight(x: unit.position.x, z: unit.position.z)
        let center = unit.position + SIMD3<Float>(0, 1.66 + groundY, 0)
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
        forUnitIndices(near: units[i].position, range: range, hostileToPlayer: enemy) { j in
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
        forUnitIndices(near: position, range: range, hostileToPlayer: enemy) { i in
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
        let searchHostileBuckets = !isHostileToPlayer(faction)
        forUnitIndices(near: position, range: range, hostileToPlayer: searchHostileBuckets) { i in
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
        _ = releaseConstructionWorkers(from: index)
        return true
    }
    func updateBuildingAttacks(dt: Float, shots: inout [Vertex]) -> Bool {
        var killed = false
        for i in buildings.indices where buildings[i].health > 0 && buildings[i].constructionProgress >= 0.999 {
            buildings[i].cooldown = max(0, buildings[i].cooldown - dt)
            let attack = buildingAttackPoints(i)
            guard attack > 0, buildings[i].cooldown <= 0,
                  let target = nearestHostileUnit(from: buildings[i].position, faction: buildings[i].faction, range: Renderer.buildingAttackRange) else { continue }
            buildings[i].cooldown = Renderer.buildingAttackCooldown
            let technologyMultiplier: Float = technologyIsResearched(Renderer.technologyCalibratedArtillery) &&
                buildings[i].faction == Renderer.playerFaction ? 1.25 : 1
            units[target].health -= Float(attack) * Renderer.buildingDamagePerPoint * technologyMultiplier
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
            var damage = units[i].enemy ? Renderer.enemyDamage : friendlyDamage(kind: units[i].kind)
            if units[target].faction == Renderer.playerFaction {
                if technologyIsResearched(Renderer.technologyCourtPharmacology) { damage *= 0.95 }
                if technologyIsResearched(Renderer.technologyMithridaticAntidotes) { damage *= 0.90 }
            }
            units[target].health -= damage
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
        shotVertices = shots
        shotVertexCount = shotVertices.count
        return (holding, died)
    }
    func uploadShotBuffer() {
        guard !shotVertices.isEmpty else { return }
        let requiredLength = MemoryLayout<Vertex>.stride * shotVertices.count
        if shotBuffers[renderBufferIndex] == nil || shotBuffers[renderBufferIndex]!.length < requiredLength {
            let currentCapacity = shotBuffers[renderBufferIndex]?.length ?? 0
            let grownCapacity = max(requiredLength, max(currentCapacity, MemoryLayout<Vertex>.stride) * 2)
            shotBuffers[renderBufferIndex] = device.makeBuffer(length: grownCapacity)
        }
        if let shotBuffer = shotBuffers[renderBufferIndex] {
            shotVertices.withUnsafeBytes {
                shotBuffer.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count)
                didModify(shotBuffer, byteCount: $0.count)
            }
        }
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
        if multiplayer?.role == .host {
            multiplayer?.sendFinalState(makeMultiplayerSnapshot(), reason: reason)
        }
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
            guard $0.count <= buffer.length else { assertionFailure("Instance buffer capacity exceeded"); return }
            buffer.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count)
            didModify(buffer, byteCount: $0.count)
        }
    }
    func writeBuildingInstances(_ instances: [BuildingInstance], to buffer: MTLBuffer) {
        guard !instances.isEmpty else { return }
        instances.withUnsafeBytes {
            guard $0.count <= buffer.length else { assertionFailure("Building buffer capacity exceeded"); return }
            buffer.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count)
            didModify(buffer, byteCount: $0.count)
        }
    }
    func writeUnitInstances(_ instances: [UnitInstance], to buffer: MTLBuffer) {
        guard !instances.isEmpty else { return }
        instances.withUnsafeBytes {
            guard $0.count <= buffer.length else { assertionFailure("Unit buffer capacity exceeded"); return }
            buffer.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count)
            didModify(buffer, byteCount: $0.count)
        }
    }
    func writeVertices(_ vertices: [Vertex], to buffer: MTLBuffer) {
        guard !vertices.isEmpty else { return }
        vertices.withUnsafeBytes {
            guard $0.count <= buffer.length else { assertionFailure("Vertex buffer capacity exceeded"); return }
            buffer.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count)
            didModify(buffer, byteCount: $0.count)
        }
    }
    func didModify(_ buffer: MTLBuffer, byteCount: Int) {
        if buffer.storageMode == .managed {
            buffer.didModifyRange(0..<byteCount)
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
        let edgePanSpeed: Float = 30.0 * dt
        cameraCenter += right * edgePanDirection.x * edgePanSpeed
        cameraCenter += forward * edgePanDirection.y * edgePanSpeed
        clampCameraToTerrain()
        cameraChangedThisFrame = cameraCenter != previousCameraCenter || cameraYaw != previousCameraYaw || cameraHeight != previousCameraHeight
        if multiplayer != nil && frameIndex.isMultiple(of: 30) { resourceBar?.needsDisplay = true }
        processMultiplayerCommands()
        if let sharedSimulation {
            updateSharedSimulation(sharedSimulation, dt: dt)
            return
        }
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
            if let matchEnd = multiplayer?.drainMatchEnds().last {
                finishMatch(reason: matchEnd.reason)
            }
            return
        }
        sectionStart = profiler.start()
        let workerChanged = updateWorkerGathering(dt: dt)
        let constructionChanged = updateConstruction(dt: dt)
        profiler.stop("workers", sectionStart)
        sectionStart = profiler.start()
        let productionChanged = updateProduction(dt: dt)
        let buildingIncomeChanged = updateBuildingIncome(dt: dt)
        let tributeChanged = updateRegularTributes()
        let technologyChanged = updateTechnologyResearch(dt: dt)
        profiler.stop("production", sectionStart)
        sectionStart = profiler.start()
        let enemyChanged = updateEnemyAI(dt: dt)
        profiler.stop("enemyAI", sectionStart)
        sectionStart = profiler.start()
        let combat = updateCombat(dt: dt)
        profiler.stop("combat", sectionStart)
        sectionStart = profiler.start()
        let idlePursuitChanged = acquireIdleTargets()
        profiler.stop("targetAcquire", sectionStart)
        if combat.died { fogBufferDirty = true }
        if combat.died || workerChanged || constructionChanged || productionChanged || buildingIncomeChanged || tributeChanged || technologyChanged || idlePursuitChanged {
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
                if !finishConstructionTrip(i, at: current), !finishGarrisonTrip(i, at: current), !finishWorkerTrip(i, at: current) {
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
                    if !finishConstructionTrip(i, at: arrivedCell), !finishGarrisonTrip(i, at: arrivedCell), !finishWorkerTrip(i, at: arrivedCell) {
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
        if combat.died || workerChanged || constructionChanged || productionChanged || technologyChanged || enemyChanged {
            unitSummary?.needsDisplay = true
            resourceBar?.needsDisplay = true
            minimap?.needsDisplay = true
        }
        if combat.died || workerChanged || constructionChanged || productionChanged || enemyChanged || needsFlowRebuild || frameIndex.isMultiple(of: Renderer.pathRefreshFrames) {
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
    func updateSharedSimulation(_ simulation: GameSimulation, dt: Float) {
        simulation.step(dt: dt)
        applyMultiplayerSnapshot(simulation.makeSnapshot())

        var sectionStart = profiler.start()
        rebuildUnitGrid()
        profiler.stop("grid", sectionStart)
        sectionStart = profiler.start()
        updatePathBuffer()
        profiler.stop("pathPreview", sectionStart)

        fogBufferDirty = true
        unitSummary?.needsDisplay = true
        resourceBar?.needsDisplay = true
        minimap?.needsDisplay = true
        broadcastMultiplayerSnapshot(dt: dt)

        let playerUnits = liveUnitCount(enemy: false)
        let enemyUnits = liveUnitCount(enemy: true)
        matchLogger?.tick(
            dt: dt,
            playerUnits: playerUnits,
            enemyUnits: enemyUnits,
            resources: resourceTotal(),
            exploredPercent: exploredPercent()
        )
        if case let .finished(reason) = simulation.match {
            finishMatch(reason: reason)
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
    func clampCameraToTerrain() {
        cameraCenter.x = min(Renderer.terrainHalf, max(-Renderer.terrainHalf, cameraCenter.x))
        cameraCenter.z = min(Renderer.terrainHalf, max(-Renderer.terrainHalf, cameraCenter.z))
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
    func makeLightViewProjection(lightDirection: SIMD3<Float>, aspect: Float) -> simd_float4x4 {
        let coverage = cameraHeight * 0.5 * sqrt(aspect * aspect + 1) + 26
        let radius = min(Renderer.terrainHalf * 1.5, coverage)
        let target = SIMD3<Float>(cameraCenter.x, 0, cameraCenter.z)
        let eye = target + lightDirection * 140
        let view = Renderer.lookAt(eye: eye, target: target)
        let projection = Renderer.orthographic(width: radius * 2, height: radius * 2, near: 1, far: 320)
        var lightViewProjection = projection * view
        let halfTexels = Float(Renderer.shadowMapSize) * 0.5
        let origin = lightViewProjection * SIMD4<Float>(0, 0, 0, 1)
        let snappedX = (origin.x * halfTexels).rounded() / halfTexels
        let snappedY = (origin.y * halfTexels).rounded() / halfTexels
        lightViewProjection.columns.3.x += snappedX - origin.x
        lightViewProjection.columns.3.y += snappedY - origin.y
        return lightViewProjection
    }
    func encodeShadowPass(
        _ commandBuffer: MTLCommandBuffer,
        uniforms mainUniforms: Uniforms,
        terrainUniforms mainTerrainUniforms: TerrainUniforms,
        lightViewProjection: simd_float4x4
    ) {
        let passDescriptor = MTLRenderPassDescriptor()
        passDescriptor.depthAttachment.texture = shadowMapTexture
        passDescriptor.depthAttachment.loadAction = .clear
        passDescriptor.depthAttachment.storeAction = .store
        passDescriptor.depthAttachment.clearDepth = 1
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: passDescriptor) else { return }
        encoder.label = "Shadow map pass"
        encoder.setDepthStencilState(depthState)
        encoder.setDepthBias(0.015, slopeScale: 5, clamp: 0.06)
        encoder.setCullMode(.none)
        var terrainUniforms = mainTerrainUniforms
        terrainUniforms.viewProjection = lightViewProjection
        encoder.setRenderPipelineState(terrainShadowPipeline)
        encoder.setVertexBytes(&terrainUniforms, length: MemoryLayout<TerrainUniforms>.stride, index: 1)
        encoder.setVertexBuffer(terrainVertexBuffers[terrainBufferIndex], offset: 0, index: 0)
        encoder.drawIndexedPrimitives(
            type: .triangle,
            indexCount: terrainIndexCount,
            indexType: .uint32,
            indexBuffer: terrainIndexBuffer,
            indexBufferOffset: 0
        )
        var uniforms = mainUniforms
        uniforms.viewProjection = lightViewProjection
        encoder.setRenderPipelineState(buildingShadowPipeline)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        for meshIndex in 0..<Renderer.buildingMeshCount where buildingInstanceCounts[meshIndex] > 0 {
            encoder.setVertexBuffer(buildingBuffers[meshIndex], offset: 0, index: 0)
            encoder.setVertexBuffer(buildingInstanceBuffers[meshIndex][renderBufferIndex], offset: 0, index: 2)
            encoder.drawIndexedPrimitives(
                type: .triangle,
                indexCount: buildingIndexCounts[meshIndex],
                indexType: .uint16,
                indexBuffer: buildingIndexBuffers[meshIndex],
                indexBufferOffset: 0,
                instanceCount: buildingInstanceCounts[meshIndex]
            )
        }
        encoder.setRenderPipelineState(unitShadowPipeline)
        let unitLOD = activeUnitLOD
        for kind in 0..<Renderer.unitTypeCount where unitInstanceCounts[kind] > 0 {
            var unitUniforms = UnitUniforms(
                viewProjection: lightViewProjection,
                lightDirection: mainUniforms.lightDirection,
                cameraPosition: mainUniforms.cameraPosition,
                parameters: SIMD4<Float>(Float(unitVertexCounts[unitLOD][kind]), 0, 0, 0),
                lightViewProjection: lightViewProjection
            )
            encoder.setVertexBytes(&unitUniforms, length: MemoryLayout<UnitUniforms>.stride, index: 1)
            encoder.setVertexBuffer(unitBuffers[unitLOD][kind], offset: 0, index: 0)
            encoder.setVertexBuffer(unitInstanceBuffers[kind][renderBufferIndex], offset: 0, index: 2)
            encoder.drawIndexedPrimitives(
                type: .triangle,
                indexCount: unitIndexCounts[unitLOD][kind],
                indexType: .uint16,
                indexBuffer: unitIndexBuffers[unitLOD][kind],
                indexBufferOffset: 0,
                instanceCount: unitInstanceCounts[kind]
            )
        }
        encoder.setRenderPipelineState(basicShadowPipeline)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        for style in 0..<Renderer.resourceStyleCount
        where style != Renderer.resourceFishShoal && resourceInstanceCounts[style] > 0 {
            encoder.setVertexBuffer(resourceBuffers[style], offset: 0, index: 0)
            encoder.setVertexBuffer(resourceInstanceBuffers[style][renderBufferIndex], offset: 0, index: 2)
            encoder.drawPrimitives(
                type: .triangle,
                vertexStart: 0,
                vertexCount: resourceVertexCounts[style],
                instanceCount: resourceInstanceCounts[style]
            )
        }
        if mapObstacleInstanceCount > 0 {
            encoder.setVertexBuffer(mapObstacleBuffer, offset: 0, index: 0)
            encoder.setVertexBuffer(mapObstacleInstanceBuffers[terrainBufferIndex], offset: 0, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: mapObstacleVertexCount, instanceCount: mapObstacleInstanceCount)
        }
        if !obstacleCells.isEmpty {
            encoder.setVertexBuffer(obstacleCubeBuffer, offset: 0, index: 0)
            encoder.setVertexBuffer(obstacleInstanceBuffer, offset: 0, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 36, instanceCount: obstacleCells.count)
        }
        encoder.endEncoding()
    }
    func encodeReflectionPass(
        _ commandBuffer: MTLCommandBuffer,
        uniforms: Uniforms,
        terrainUniforms: TerrainUniforms,
        renderViewProjection: simd_float4x4,
        renderAspect: Float
    ) {
        let reflectDesc = MTLRenderPassDescriptor()
        reflectDesc.colorAttachments[0].texture = reflectionTexture
        reflectDesc.colorAttachments[0].loadAction = .clear
        reflectDesc.colorAttachments[0].storeAction = .store
        reflectDesc.colorAttachments[0].clearColor = MTLClearColor(red: 0.22, green: 0.42, blue: 0.74, alpha: 1)
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: reflectDesc) else { return }
        encoder.label = "Reflection pass"
        let camera = cameraBasis()
        let reflectedEye = SIMD3<Float>(camera.eye.x, -camera.eye.y, camera.eye.z)
        let reflectedTarget = SIMD3<Float>(cameraCenter.x, 0, cameraCenter.z)
        let reflectView = Renderer.lookAt(eye: reflectedEye, target: reflectedTarget)
        let reflectProjection = Renderer.orthographic(width: cameraHeight * renderAspect, height: cameraHeight, near: 0.1, far: 260)
        let reflectVP = reflectProjection * reflectView
        var reflectTerrain = terrainUniforms
        reflectTerrain.viewProjection = reflectVP
        reflectTerrain.lightViewProjection = matrix_identity_float4x4
        encoder.setRenderPipelineState(terrainReflectPipeline)
        encoder.setVertexBytes(&reflectTerrain, length: MemoryLayout<TerrainUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&reflectTerrain, length: MemoryLayout<TerrainUniforms>.stride, index: 1)
        encoder.setFragmentBuffer(terrainMaterialBuffers[terrainBufferIndex], offset: 0, index: 2)
        encoder.setVertexBuffer(terrainVertexBuffers[terrainBufferIndex], offset: 0, index: 0)
        encoder.setFragmentTexture(terrainLayerTexture, index: 0)
        encoder.setFragmentTexture(shadowMapTexture, index: 3)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: terrainIndexCount, indexType: .uint32, indexBuffer: terrainIndexBuffer, indexBufferOffset: 0)
        encoder.endEncoding()
    }
    func updateGrassBuffer(viewProjection: simd_float4x4?, aspect: Float) {
        var instances: [GrassInstance] = []
        instances.reserveCapacity(Renderer.cellCount / 6)
        for cell in 0..<Renderer.cellCount {
            guard !terrainWater[cell] && terrainHeights[cell] == 0 && terrainObstacles[cell] == 0 else { continue }
            let material = terrainMaterialCodes[Int(cell)]
            guard material == 0 || material == 6 || material == 7 else { continue }
            let cx = Renderer.cellX(cell)
            let cz = Renderer.cellZ(cell)
            let seed = abs((cx &* 73856093) ^ (cz &* 19349663))
            let vegetation = Renderer.smoothTerrainNoise(x: cx, z: cz, scale: 3, seed: 71)
            guard vegetation > 0.38 else { continue }
            let center = Renderer.cellCenter(cell)
            guard isRenderVisible(SIMD3<Float>(center.x, 0, center.z), radius: 2, viewProjection: viewProjection, aspect: aspect) else { continue }
            let h = terrainDisplayHeight(x: center.x, z: center.z)
            let count = Int(abs(seed) % 5) + 3
            for i in 0..<count {
                let rand1 = Float((seed ^ (i &* 17_349_667)) & 0xFFFF) / 65535
                let rand2 = Float((seed ^ (i &* 91_334_729)) & 0xFFFF) / 65535
                let ox = (rand1 - 0.5) * Renderer.cellSize * 0.9
                let oz = (rand2 - 0.5) * Renderer.cellSize * 0.9
                let rotation = rand1 * Float.pi * 2
                let scale = 0.6 + rand2 * 0.7
                let color = 0.7 + rand2 * 0.5
                instances.append(GrassInstance(
                    offsetAndRotation: SIMD4<Float>(center.x + ox, h, center.z + oz, rotation),
                    scaleAndColor: SIMD4<Float>(scale, scale * 0.75, scale, color)
                ))
            }
        }
        grassInstanceCount = instances.count
        guard !instances.isEmpty else { return }
        instances.withUnsafeBytes {
            grassInstanceBuffer.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count)
            didModify(grassInstanceBuffer, byteCount: $0.count)
        }
    }
    func drawBrushCursorRing(encoder: MTLRenderCommandEncoder, uniforms: Uniforms) {
        var u = uniforms
        let center = Renderer.cellCenter(editorCursorCell)
        let y = terrainDisplayHeight(x: center.x, z: center.z) + 0.06
        let segments = 64
        let radius = Float(mapBrushRadius) * Renderer.cellSize * 0.94
        let color = SIMD4<Float>(1.0, 0.82, 0.18, 1)
        var vertices: [Vertex] = []
        vertices.reserveCapacity(segments + 1)
        for i in 0...segments {
            let angle = Float(i) / Float(segments) * Float.pi * 2
            vertices.append(Vertex(center.x + cos(angle) * radius, y, center.z + sin(angle) * radius, color))
        }
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depthState)
        encoder.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setVertexBuffer(zeroInstanceBuffer, offset: 0, index: 2)
        vertices.withUnsafeBytes {
            encoder.setVertexBytes($0.baseAddress!, length: $0.count, index: 0)
        }
        encoder.drawPrimitives(type: .lineStrip, vertexStart: 0, vertexCount: vertices.count)
    }
    func encodeGeneratedTextures(_ commandBuffer: MTLCommandBuffer) {
        guard let encoder = commandBuffer.makeComputeCommandEncoder() else { return }
        let fogSize = Renderer.fogTextureSize
        var fogParameters = SIMD2<UInt32>(visibleCellStamp, 0)
        encoder.setComputePipelineState(fogComputePipeline)
        encoder.setBuffer(fogVisibleBuffers[renderBufferIndex], offset: 0, index: 0)
        encoder.setBuffer(fogExploredBuffers[renderBufferIndex], offset: 0, index: 1)
        encoder.setBytes(&fogParameters, length: MemoryLayout<SIMD2<UInt32>>.stride, index: 2)
        encoder.setTexture(fogTextures[renderBufferIndex], index: 0)
        dispatchCompute2D(encoder, pipeline: fogComputePipeline, width: fogSize, height: fogSize)
        if minimapComputeDirty[renderBufferIndex] {
            var parameters = SIMD4<UInt32>(UInt32(minimapMarkerCount), visibleCellStamp, mapEditorEnabled ? 1 : 0, 0)
            encoder.setComputePipelineState(minimapComputePipeline)
            encoder.setBuffer(minimapTerrainBuffers[renderBufferIndex], offset: 0, index: 0)
            encoder.setBuffer(fogVisibleBuffers[renderBufferIndex], offset: 0, index: 1)
            encoder.setBuffer(fogExploredBuffers[renderBufferIndex], offset: 0, index: 2)
            encoder.setBuffer(minimapMarkerBuffers[renderBufferIndex], offset: 0, index: 3)
            encoder.setBytes(&parameters, length: MemoryLayout<SIMD4<UInt32>>.stride, index: 4)
            encoder.setTexture(minimapTextures[renderBufferIndex], index: 0)
            let size = Renderer.minimapTextureSize
            dispatchCompute2D(encoder, pipeline: minimapComputePipeline, width: size, height: size)
            minimapComputeDirty[renderBufferIndex] = false
        }
        encoder.endEncoding()
    }
    func dispatchCompute2D(_ encoder: MTLComputeCommandEncoder, pipeline: MTLComputePipelineState, width: Int, height: Int) {
        let threadWidth = pipeline.threadExecutionWidth
        let threadHeight = max(1, pipeline.maxTotalThreadsPerThreadgroup / threadWidth)
        encoder.dispatchThreads(
            MTLSize(width: width, height: height, depth: 1),
            threadsPerThreadgroup: MTLSize(width: threadWidth, height: threadHeight, depth: 1)
        )
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        inFlightSemaphore.wait()
        renderBufferIndex = (renderBufferIndex + 1) % Renderer.inFlightBuffers
        profiler.beginFrame()
        let dt = fpsStats.tick()
        renderTime += min(dt, 0.05)
        if Int(fpsStats.globalCount).isMultiple(of: 6) { fpsGraph?.needsDisplay = true }
        var sectionStart = profiler.start()
        updateGame(dt: dt)
        profiler.stop("game", sectionStart)
        uploadPathBuffer()
        uploadShotBuffer()
        if cameraChangedThisFrame || frameIndex.isMultiple(of: Renderer.labelRefreshFrames) { worldLabels?.needsDisplay = true }
        if frameIndex.isMultiple(of: Renderer.minimapRefreshFrames) { minimapTextureDirty = true }
        if terrainBufferDirty {
            sectionStart = profiler.start()
            updateTerrainBuffer()
            profiler.stop("terrain", sectionStart)
        }
        let renderAspect = Float(view.bounds.width / max(view.bounds.height, 1))
        let renderViewProjection = viewProjection(aspect: renderAspect)
        updateUnitLOD(viewPixelHeight: Float(view.drawableSize.height))
        sectionStart = profiler.start()
        updateResourceBuffer(viewProjection: renderViewProjection, aspect: renderAspect)
        updateBuildingBuffers(viewProjection: renderViewProjection, aspect: renderAspect)
        updateUnitBuffers(viewProjection: renderViewProjection, aspect: renderAspect)
        profiler.stop("units", sectionStart)
        sectionStart = profiler.start()
        updateHealthBarBuffer()
        updateCarryIndicatorBuffer()
        updateGrassBuffer(viewProjection: renderViewProjection, aspect: renderAspect)
        profiler.stop("bars", sectionStart)
        if fogBufferDirty || frameIndex.isMultiple(of: Renderer.fogRefreshFrames) {
            sectionStart = profiler.start()
            updateFogBuffer()
            profiler.stop("fog", sectionStart)
        }
        prepareFogComputeBuffers()
        if minimapTextureDirty {
            sectionStart = profiler.start()
            updateMinimapTexture()
            profiler.stop("minimap", sectionStart)
        }
        prepareMinimapComputeBuffers()
        sectionStart = profiler.start()
        updateGUI(viewSize: view.bounds.size)
        profiler.stop("gui", sectionStart)
        sectionStart = profiler.start()
        let camera = cameraBasis()
        let lightDirection = simd_normalize(SIMD3<Float>(-0.46, 0.82, -0.34))
        let lightViewProjection = makeLightViewProjection(lightDirection: lightDirection, aspect: renderAspect)
        var uniforms = Uniforms(
            viewProjection: renderViewProjection,
            offset: SIMD4<Float>(0, 0, 0, 0),
            lightDirection: SIMD4<Float>(lightDirection.x, lightDirection.y, lightDirection.z, 0),
            cameraPosition: SIMD4<Float>(camera.eye.x, camera.eye.y, camera.eye.z, 1),
            lighting: SIMD4<Float>(renderTime, 0.72, 0.36, 0),
            lightViewProjection: lightViewProjection
        )
        var terrainUniforms = TerrainUniforms(
            viewProjection: renderViewProjection,
            lightViewProjection: lightViewProjection,
            lightDirection: uniforms.lightDirection,
            cameraPosition: uniforms.cameraPosition,
            parameters: SIMD4<Float>(renderTime, Float(Renderer.gridSize), Renderer.cellSize, Renderer.terrainHalf)
        )
        guard let drawable = view.currentDrawable,
              let pass = view.currentRenderPassDescriptor,
              let commandBuffer = commandQueue.makeCommandBuffer() else {
            inFlightSemaphore.signal()
            profiler.endFrame()
            return
        }
        encodeGeneratedTextures(commandBuffer)
        encodeShadowPass(commandBuffer, uniforms: uniforms, terrainUniforms: terrainUniforms, lightViewProjection: lightViewProjection)
        encodeReflectionPass(commandBuffer, uniforms: uniforms, terrainUniforms: terrainUniforms, renderViewProjection: renderViewProjection, renderAspect: renderAspect)
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            inFlightSemaphore.signal()
            profiler.endFrame()
            return
        }
        let semaphore = inFlightSemaphore
        commandBuffer.addCompletedHandler { [weak self] completedBuffer in
            let gpuDuration = completedBuffer.gpuEndTime - completedBuffer.gpuStartTime
            semaphore.signal()
            guard gpuDuration > 0 else { return }
            DispatchQueue.main.async {
                self?.profiler.recordSample("gpu", value: gpuDuration)
            }
        }
        encoder.setFragmentTexture(shadowMapTexture, index: 3)
        encoder.setRenderPipelineState(skyPipeline)
        encoder.setDepthStencilState(fogDepthState)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setVertexBuffer(skyDomeBuffer, offset: 0, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: skyDomeVertexCount)
        encoder.setRenderPipelineState(terrainPipeline)
        encoder.setDepthStencilState(depthState)
        encoder.setVertexBytes(&terrainUniforms, length: MemoryLayout<TerrainUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&terrainUniforms, length: MemoryLayout<TerrainUniforms>.stride, index: 1)
        encoder.setFragmentBuffer(terrainMaterialBuffers[terrainBufferIndex], offset: 0, index: 2)
        encoder.setVertexBuffer(terrainVertexBuffers[terrainBufferIndex], offset: 0, index: 0)
        encoder.setFragmentTexture(terrainLayerTexture, index: 0)
        encoder.drawIndexedPrimitives(
            type: .triangle,
            indexCount: terrainIndexCount,
            indexType: .uint32,
            indexBuffer: terrainIndexBuffer,
            indexBufferOffset: 0
        )
        if mapEditorEnabled {
            encoder.setRenderPipelineState(pipeline)
            encoder.setDepthStencilState(depthState)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setVertexBuffer(zeroInstanceBuffer, offset: 0, index: 2)
            encoder.setVertexBuffer(gridBuffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: gridVertexCount)
            if editorCursorCell >= 0 {
                drawBrushCursorRing(encoder: encoder, uniforms: uniforms)
            }
        }
        if waterInstanceCount > 0 {
            var waterUniforms = WaterUniforms(
                viewProjection: uniforms.viewProjection,
                cameraPosition: uniforms.cameraPosition,
                lightDirection: uniforms.lightDirection,
                parameters: SIMD4<Float>(renderTime, 0, 0, 0)
            )
            encoder.setRenderPipelineState(waterPipeline)
            encoder.setDepthStencilState(depthState)
            encoder.setVertexBytes(&waterUniforms, length: MemoryLayout<WaterUniforms>.stride, index: 1)
            encoder.setFragmentBytes(&waterUniforms, length: MemoryLayout<WaterUniforms>.stride, index: 1)
            encoder.setVertexBuffer(waterBuffer, offset: 0, index: 0)
            encoder.setVertexBuffer(waterInstanceBuffers[terrainBufferIndex], offset: 0, index: 2)
            encoder.setFragmentTexture(reflectionTexture, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: waterVertexCount, instanceCount: waterInstanceCount)
        }
        if grassInstanceCount > 0 {
            encoder.setRenderPipelineState(grassPipeline)
            encoder.setDepthStencilState(depthState)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setVertexBuffer(grassBuffer, offset: 0, index: 0)
            encoder.setVertexBuffer(grassInstanceBuffer, offset: 0, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: grassVertexCount, instanceCount: grassInstanceCount)
        }
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depthState)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        if mapObstacleInstanceCount > 0 {
            encoder.setVertexBuffer(mapObstacleBuffer, offset: 0, index: 0)
            encoder.setVertexBuffer(mapObstacleInstanceBuffers[terrainBufferIndex], offset: 0, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: mapObstacleVertexCount, instanceCount: mapObstacleInstanceCount)
        }
        encoder.setVertexBuffer(zeroInstanceBuffer, offset: 0, index: 2)
        if let pathBuffer = pathBuffers[renderBufferIndex] {
            encoder.setVertexBuffer(pathBuffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: pathVertexCount)
        }
        if let shotBuffer = shotBuffers[renderBufferIndex] {
            encoder.setVertexBuffer(shotBuffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: shotVertexCount)
        }
        if !obstacleCells.isEmpty {
            encoder.setVertexBuffer(obstacleCubeBuffer, offset: 0, index: 0)
            encoder.setVertexBuffer(obstacleInstanceBuffer, offset: 0, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 36, instanceCount: obstacleCells.count)
        }
        encoder.setRenderPipelineState(buildingPipeline)
        encoder.setDepthStencilState(depthState)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentTexture(buildingMaterialTexture, index: 0)
        encoder.setFragmentTexture(buildingNormalTexture, index: 1)
        encoder.setFragmentTexture(buildingORMTexture, index: 2)
        encoder.setCullMode(.none)
        for meshIndex in 0..<Renderer.buildingMeshCount where buildingInstanceCounts[meshIndex] > 0 {
            encoder.setVertexBuffer(buildingBuffers[meshIndex], offset: 0, index: 0)
            encoder.setVertexBuffer(buildingInstanceBuffers[meshIndex][renderBufferIndex], offset: 0, index: 2)
            encoder.drawIndexedPrimitives(
                type: .triangle,
                indexCount: buildingIndexCounts[meshIndex],
                indexType: .uint16,
                indexBuffer: buildingIndexBuffers[meshIndex],
                indexBufferOffset: 0,
                instanceCount: buildingInstanceCounts[meshIndex]
            )
        }
        encoder.setCullMode(.none)
        drawBuildPreview(encoder, uniforms: uniforms)
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        for style in 0..<Renderer.resourceStyleCount where resourceInstanceCounts[style] > 0 {
            encoder.setVertexBuffer(resourceBuffers[style], offset: 0, index: 0)
            encoder.setVertexBuffer(resourceInstanceBuffers[style][renderBufferIndex], offset: 0, index: 2)
            encoder.drawPrimitives(
                type: .triangle,
                vertexStart: 0,
                vertexCount: resourceVertexCounts[style],
                instanceCount: resourceInstanceCounts[style]
            )
        }
        encoder.setRenderPipelineState(unitPipeline)
        encoder.setDepthStencilState(depthState)
        encoder.setFragmentTexture(unitMaterialTexture, index: 0)
        encoder.setFragmentTexture(unitNormalTexture, index: 1)
        encoder.setFragmentTexture(unitORMTexture, index: 2)
        encoder.setCullMode(.back)
        let unitLOD = activeUnitLOD
        for kind in 0..<Renderer.unitTypeCount where unitInstanceCounts[kind] > 0 {
            let vertexCount = unitVertexCounts[unitLOD][kind]
            var unitUniforms = UnitUniforms(
                viewProjection: uniforms.viewProjection,
                lightDirection: uniforms.lightDirection,
                cameraPosition: uniforms.cameraPosition,
                parameters: SIMD4<Float>(Float(vertexCount), 0, 0, 0),
                lightViewProjection: uniforms.lightViewProjection
            )
            encoder.setVertexBytes(&unitUniforms, length: MemoryLayout<UnitUniforms>.stride, index: 1)
            encoder.setFragmentBytes(&unitUniforms, length: MemoryLayout<UnitUniforms>.stride, index: 1)
            encoder.setVertexBuffer(unitBuffers[unitLOD][kind], offset: 0, index: 0)
            encoder.setVertexBuffer(unitInstanceBuffers[kind][renderBufferIndex], offset: 0, index: 2)
            encoder.drawIndexedPrimitives(
                type: .triangle,
                indexCount: unitIndexCounts[unitLOD][kind],
                indexType: .uint16,
                indexBuffer: unitIndexBuffers[unitLOD][kind],
                indexBufferOffset: 0,
                instanceCount: unitInstanceCounts[kind]
            )
        }
        encoder.setCullMode(.none)
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depthState)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        if healthBarVertexCount > 0 {
            encoder.setVertexBuffer(healthBarBuffers[renderBufferIndex], offset: 0, index: 0)
            encoder.setVertexBuffer(zeroInstanceBuffer, offset: 0, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: healthBarVertexCount)
        }
        if carryIndicatorVertexCount > 0 {
            encoder.setVertexBuffer(carryIndicatorBuffers[renderBufferIndex], offset: 0, index: 0)
            encoder.setVertexBuffer(zeroInstanceBuffer, offset: 0, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: carryIndicatorVertexCount)
        }
        if !mapEditorEnabled && !fogOfWarDisabled {
            encoder.setRenderPipelineState(fogPipeline)
            encoder.setDepthStencilState(fogDepthState)
            encoder.setVertexBuffer(planeBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentTexture(fogTextures[renderBufferIndex], index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        }
        if guiInstanceCount > 0 {
            encoder.setRenderPipelineState(guiPipeline)
            encoder.setDepthStencilState(fogDepthState)
            encoder.setVertexBuffer(guiVertexBuffer, offset: 0, index: 0)
            encoder.setVertexBuffer(guiInstanceBuffers[renderBufferIndex], offset: 0, index: 1)
            encoder.setFragmentTexture(guiAtlasTexture, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: guiInstanceCount)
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
        let viewWidth = Float(viewSize.width)
        let viewHeight = Float(viewSize.height)
        guard viewWidth > size + margin * 2, viewHeight > size + margin * 2 else { return }
        let left = viewWidth - size - margin
        let bottom = viewHeight - size - margin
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
        encoder.setFragmentTexture(minimapTextures[renderBufferIndex], index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
        drawMinimapCameraOutline(encoder: encoder, viewSize: viewSize, left: left, bottom: bottom, size: size)
    }
    func drawMinimapCameraOutline(encoder: MTLRenderCommandEncoder, viewSize: CGSize, left: Float, bottom: Float, size: Float) {
        let aspect = Float(viewSize.width / viewSize.height)
        let basis = cameraBasis()
        let halfWidth = cameraHeight * aspect * 0.5
        let halfHeight = cameraHeight * 0.5
        let screenCorners: [(Float, Float)] = [(-1, -1), (1, -1), (1, 1), (-1, 1), (-1, -1)]
        let color = SIMD4<Float>(1.0, 0.88, 0.22, 0.96)
        let vertices = screenCorners.map { x, y -> Vertex in
            let rayOrigin = basis.eye + basis.right * x * halfWidth + basis.up * y * halfHeight
            let distance = -rayOrigin.y / basis.forward.y
            let ground = rayOrigin + basis.forward * distance
            let mapX = max(0, min(1, (ground.x + Renderer.terrainHalf) / (Renderer.terrainHalf * 2)))
            let mapZ = max(0, min(1, (ground.z + Renderer.terrainHalf) / (Renderer.terrainHalf * 2)))
            let pixelX = left + mapX * size
            let pixelY = bottom + mapZ * size
            let ndcX = pixelX / Float(viewSize.width) * 2 - 1
            let ndcY = pixelY / Float(viewSize.height) * 2 - 1
            return Vertex(ndcX, ndcY, 0, color)
        }
        var uniforms = Uniforms(
            viewProjection: matrix_identity_float4x4,
            offset: .zero,
            lightDirection: SIMD4<Float>(0, 1, 0, 0),
            cameraPosition: .zero,
            lighting: .zero,
            lightViewProjection: matrix_identity_float4x4
        )
        var instance = Instance(offset: .zero, tint: SIMD4<Float>(repeating: 1))
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(fogDepthState)
        vertices.withUnsafeBytes {
            encoder.setVertexBytes($0.baseAddress!, length: $0.count, index: 0)
        }
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setVertexBytes(&instance, length: MemoryLayout<Instance>.stride, index: 2)
        encoder.drawPrimitives(type: .lineStrip, vertexStart: 0, vertexCount: vertices.count)
    }
    func drawBuildPreview(_ encoder: MTLRenderCommandEncoder, uniforms: Uniforms) {
        guard let kind = buildKind(for: pendingCommand) else { return }
        var previewUniforms = uniforms
        encoder.setRenderPipelineState(buildingPreviewPipeline)
        encoder.setDepthStencilState(fogDepthState)
        encoder.setVertexBytes(&previewUniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentBytes(&previewUniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentTexture(buildingMaterialTexture, index: 0)
        encoder.setFragmentTexture(buildingNormalTexture, index: 1)
        encoder.setFragmentTexture(buildingORMTexture, index: 2)

        if !wallPreviewCells.isEmpty {
            let meshIndex = kind == Renderer.wallKind ? Renderer.wallSegmentMesh : Renderer.palisadeSegmentMesh
            let tint = wallPreviewValid ? SIMD4<Float>(0.30, 1.00, 0.36, 0.56) : SIMD4<Float>(1.00, 0.20, 0.16, 0.56)
            for (index, cell) in wallPreviewCells.enumerated() {
                let yaw = wallPreviewYaws.indices.contains(index) ? wallPreviewYaws[index] : buildPreviewYaw
                drawBuildPreviewMesh(encoder, meshIndex: meshIndex, cell: cell, yaw: yaw, tint: tint)
            }
        } else if kind == buildPreviewKind, buildPreviewCell >= 0 {
            let tint = buildPreviewValid ? SIMD4<Float>(0.30, 1.00, 0.36, 0.56) : SIMD4<Float>(1.00, 0.20, 0.16, 0.56)
            drawBuildPreviewMesh(encoder, meshIndex: kind, cell: buildPreviewCell, yaw: buildPreviewYaw, tint: tint)
        }
        encoder.setDepthStencilState(depthState)
    }
    func drawBuildPreviewMesh(_ encoder: MTLRenderCommandEncoder, meshIndex: Int, cell: Int, yaw: Float, tint: SIMD4<Float>) {
        guard buildingBuffers.indices.contains(meshIndex),
              buildingIndexBuffers.indices.contains(meshIndex),
              buildingIndexCounts.indices.contains(meshIndex),
              buildingMeshHeights.indices.contains(meshIndex) else { return }
        let center = Renderer.cellCenter(cell)
        let groundY = terrainDisplayHeight(x: center.x, z: center.z)
        var instance = BuildingInstance(
            offset: SIMD4<Float>(center.x, center.y + groundY, center.z, yaw),
            tint: tint,
            construction: SIMD4<Float>(buildingMeshHeights[meshIndex], 1, 1, 0)
        )
        encoder.setVertexBuffer(buildingBuffers[meshIndex], offset: 0, index: 0)
        encoder.setVertexBytes(&instance, length: MemoryLayout<BuildingInstance>.stride, index: 2)
        encoder.drawIndexedPrimitives(
            type: .triangle,
            indexCount: buildingIndexCounts[meshIndex],
            indexType: .uint16,
            indexBuffer: buildingIndexBuffers[meshIndex],
            indexBufferOffset: 0,
            instanceCount: 1
        )
    }
    static func pixelToNDC(_ rect: NSRect, viewSize: CGSize) -> SIMD4<Float> {
        let vw = Float(viewSize.width)
        let vh = Float(viewSize.height)
        let ndcX = (Float(rect.minX) / vw) * 2 - 1
        let ndcY = (Float(rect.minY) / vh) * 2 - 1
        let ndcW = (Float(rect.width) / vw) * 2
        let ndcH = (Float(rect.height) / vh) * 2
        return SIMD4<Float>(ndcX, ndcY, ndcW, ndcH)
    }
    func updateGUI(viewSize: CGSize) {
        var instances: [GUIInstance] = []
        let vh = Float(viewSize.height)
        let vw = Float(viewSize.width)
        let margin: Float = 14

        let minimapSize = Float(Renderer.minimapDisplaySize)
        guard vw > minimapSize + margin * 2, vh > minimapSize + margin * 2 else {
            guiInstanceCount = 0
            return
        }
        let framePadding: Float = 10
        let left = vw - minimapSize - margin
        let bottom = vh - minimapSize - margin
        let panelRect = NSRect(x: CGFloat(left - framePadding), y: CGFloat(bottom - framePadding),
                               width: CGFloat(minimapSize + framePadding * 2), height: CGFloat(minimapSize + framePadding * 2))
        instances.append(GUIInstance(
            screenRect: Renderer.pixelToNDC(panelRect, viewSize: viewSize),
            atlasRect: GUIAtlas.Panel.minimapBorder.uv(),
            tint: SIMD4<Float>(1, 1, 1, 1)
        ))

        guiInstanceCount = instances.count
        let buf = guiInstanceBuffers[renderBufferIndex]
        instances.withUnsafeBytes {
            guard $0.count <= buf.length else { assertionFailure("GUI buffer capacity exceeded"); return }
            buf.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count)
            didModify(buf, byteCount: $0.count)
        }
    }
}
