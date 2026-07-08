import AppKit
import MetalKit
import simd

extension Renderer {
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
        for unit in units where unit.health > 0 && unit.garrisonedIn < 0 {
            let kind = Renderer.clampedUnitKind(unit.kind)
            let tint = unit.carrying > 0 ? Renderer.carryingTint(kind: kind, selected: unit.selected) : Renderer.unitTint(kind: kind, selected: unit.selected)
            unitInstancesByKind[kind].append(Instance(
                offset: SIMD4<Float>(unit.position.x, unit.position.y, unit.position.z, 0),
                tint: isHostileToPlayer(unit.faction) ? Renderer.enemyTint(health: unit.health) : tint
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
                tint: Renderer.buildingTint(kind: building.kind, selected: building.selected, enemy: building.enemy)
            ))
        }
        buildingInstanceCount = buildingInstances.count
        writeInstances(buildingInstances, to: buildingInstanceBuffers[frameIndex % Renderer.inFlightBuffers])
    }
    func updateResourceBuffer() {
        resourceInstanceCount = resourceNodes.reduce(0) { $0 + ($1.amount > 0 ? 1 : 0) }
    }
    func updateTerrainBuffer() {
        for i in terrainHeightInstances.indices {
            terrainHeightInstances[i].removeAll(keepingCapacity: true)
            terrainHeightInstanceCounts[i] = 0
        }
        terrainLowInstances.removeAll(keepingCapacity: true)
        waterInstances.removeAll(keepingCapacity: true)
        mapObstacleInstances.removeAll(keepingCapacity: true)
        for cell in 0..<Renderer.cellCount {
            let center = Renderer.cellCenter(cell)
            if terrainWater[cell] {
                waterInstances.append(Instance(offset: SIMD4<Float>(center.x, -0.02, center.z, 0), tint: Renderer.waterTint()))
            } else {
                let height = terrainHeights[cell]
                if height > 0 {
                    let level = min(Renderer.terrainMaxHeight, height)
                    terrainHeightInstances[level - 1].append(Instance(offset: SIMD4<Float>(center.x, 0, center.z, 0), tint: Renderer.terrainTint(level)))
                } else if height < 0 {
                    terrainLowInstances.append(Instance(offset: SIMD4<Float>(center.x, 0, center.z, 0), tint: Renderer.lowTerrainTint()))
                }
            }
            if terrainObstacles[cell] > 0 {
                mapObstacleInstances.append(Instance(offset: SIMD4<Float>(center.x, 0, center.z, 0), tint: Renderer.mapObstacleTint()))
            }
        }
        for i in terrainHeightInstances.indices {
            terrainHeightInstanceCounts[i] = terrainHeightInstances[i].count
            writeInstances(terrainHeightInstances[i], to: terrainHeightInstanceBuffers[i][frameIndex % Renderer.inFlightBuffers])
        }
        terrainLowInstanceCount = terrainLowInstances.count
        waterInstanceCount = waterInstances.count
        mapObstacleInstanceCount = mapObstacleInstances.count
        writeInstances(terrainLowInstances, to: terrainLowInstanceBuffers[frameIndex % Renderer.inFlightBuffers])
        writeInstances(waterInstances, to: waterInstanceBuffers[frameIndex % Renderer.inFlightBuffers])
        writeInstances(mapObstacleInstances, to: mapObstacleInstanceBuffers[frameIndex % Renderer.inFlightBuffers])
    }
    func updateFogBuffer() {
        for i in visibleCells.indices { visibleCells[i] = false }
        let radius = Renderer.sightRadius
        let radiusSquared = radius * radius
        for unit in units where !isHostileToPlayer(unit.faction) && unit.health > 0 && unit.garrisonedIn < 0 {
            let cell = Renderer.cellFor(unit.position)
            let unitX = Renderer.cellX(cell)
            let unitZ = Renderer.cellZ(cell)
            let minX = max(0, unitX - radius)
            let maxX = min(Renderer.gridSize - 1, unitX + radius)
            let minZ = max(0, unitZ - radius)
            let maxZ = min(Renderer.gridSize - 1, unitZ + radius)
            for z in minZ...maxZ {
                for x in minX...maxX where (x - unitX) * (x - unitX) + (z - unitZ) * (z - unitZ) <= radiusSquared {
                    let visible = Renderer.index(x: x, z: z)
                    visibleCells[visible] = true
                    if !exploredCells[visible] {
                        exploredCells[visible] = true
                        exploredCellCount += 1
                    }
                }
            }
        }
        logExplorationIfNeeded()
        fogInstances.removeAll(keepingCapacity: true)
        for cell in visibleCells.indices where !visibleCells[cell] {
            let center = Renderer.cellCenter(cell)
            let alpha: Float = exploredCells[cell] ? 0.38 : 0.82
            fogInstances.append(Instance(offset: SIMD4<Float>(center.x, 0, center.z, 0), tint: SIMD4<Float>(1, 1, 1, alpha)))
        }
        fogInstanceCount = fogInstances.count
        writeInstances(fogInstances, to: fogInstanceBuffers[frameIndex % Renderer.inFlightBuffers])
    }
    func updateHealthBarBuffer() {
        healthBarVertices.removeAll(keepingCapacity: true)
        let basis = cameraBasis()
        for unit in units where unit.health > 0 && unit.garrisonedIn < 0 && (unit.selected || unit.health < 0.999) {
            appendHealthBar(for: unit, basis: basis)
        }
        healthBarVertexCount = healthBarVertices.count
        writeVertices(healthBarVertices, to: healthBarBuffers[frameIndex % Renderer.inFlightBuffers])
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
    func liveTarget(_ i: Int) -> Int? {
        let target = units[i].attackTarget
        return target >= 0 && target < units.count && units[target].health > 0 && units[target].garrisonedIn < 0 ? target : nil
    }
    func nearestTarget(for i: Int, enemy: Bool, range: Float) -> Int? {
        var best = -1
        var bestDistance = range
        for j in units.indices where units[j].enemy == enemy && units[j].health > 0 && units[j].garrisonedIn < 0 {
            let distance = simd_distance(units[i].position, units[j].position)
            if distance <= bestDistance {
                best = j
                bestDistance = distance
            }
        }
        return best >= 0 ? best : nil
    }
    func nearestUnit(from position: SIMD3<Float>, enemy: Bool, range: Float) -> Int? {
        var best = -1
        var bestDistance = range
        for i in units.indices where units[i].enemy == enemy && units[i].health > 0 && units[i].garrisonedIn < 0 {
            let distance = simd_distance(position, units[i].position)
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
        var bestDistance = range
        for i in units.indices where units[i].health > 0 && units[i].garrisonedIn < 0 && factionsAreHostile(units[i].faction, faction) {
            let distance = simd_distance(position, units[i].position)
            if distance <= bestDistance {
                best = i
                bestDistance = distance
            }
        }
        return best >= 0 ? best : nil
    }
    func nearestBuilding(for unit: Int, range: Float) -> Int? {
        var best = -1
        var bestDistance = range
        for i in buildings.indices where buildings[i].health > 0 && factionsAreHostile(buildings[i].faction, units[unit].faction) {
            let distance = simd_distance(units[unit].position, buildings[i].position)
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
        for i in units.indices where units[i].health > 0 && units[i].garrisonedIn < 0 {
            units[i].cooldown = max(0, units[i].cooldown - dt)
        }
        for i in units.indices where units[i].health > 0 && units[i].garrisonedIn < 0 {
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
                if let current, simd_distance(units[i].position, units[current].position) <= Renderer.attackRange {
                    target = current
                } else {
                    target = nearestTarget(for: i, enemy: true, range: Renderer.attackRange)
                    if target == nil && current == nil { units[i].attackTarget = -1 }
                }
            }
            guard let target, simd_distance(units[i].position, units[target].position) <= Renderer.attackRange else { continue }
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
    func updateGame(dt: Float) {
        guard !matchFinished else { return }
        frameIndex += 1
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
        if multiplayer != nil && frameIndex.isMultiple(of: 30) { resourceBar?.needsDisplay = true }
        processMultiplayerCommands()
        if isNetworkClient {
            if applyPendingMultiplayerSnapshots() {
                updatePathBuffer()
                unitSummary?.needsDisplay = true
                resourceBar?.needsDisplay = true
                minimap?.needsDisplay = true
            }
            return
        }
        let workerChanged = updateWorkerGathering(dt: dt)
        let productionChanged = updateProduction(dt: dt)
        let enemyChanged = updateEnemyAI(dt: dt)
        let combat = updateCombat(dt: dt)
        if combat.died || workerChanged || productionChanged { rebuildFlows() }
        planWaitingUnits()
        var needsFlowRebuild = false
        for i in units.indices where units[i].health > 0 && units[i].garrisonedIn < 0 && !combat.holding.contains(i) {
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
        if needsFlowRebuild { rebuildFlows() }
        if combat.died || workerChanged || productionChanged || enemyChanged {
            unitSummary?.needsDisplay = true
            resourceBar?.needsDisplay = true
            minimap?.needsDisplay = true
        }
        if combat.died || workerChanged || productionChanged || enemyChanged || needsFlowRebuild || frameIndex.isMultiple(of: Renderer.pathRefreshFrames) { updatePathBuffer() }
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
        let dt = fpsStats.tick()
        if Int(fpsStats.globalCount).isMultiple(of: 6) { fpsGraph?.needsDisplay = true }
        updateGame(dt: dt)
        worldLabels?.needsDisplay = true
        if frameIndex.isMultiple(of: 3) { minimap?.needsDisplay = true }
        updateBuildingBuffer()
        updateTerrainBuffer()
        updateResourceBuffer()
        updateUnitBuffers()
        updateHealthBarBuffer()
        updateFogBuffer()
        var uniforms = Uniforms(
            viewProjection: viewProjection(aspect: Float(view.bounds.width / view.bounds.height)),
            offset: SIMD4<Float>(0, 0, 0, 0)
        )
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depthState)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setVertexBuffer(zeroInstanceBuffer, offset: 0, index: 2)
        encoder.setVertexBuffer(planeBuffer, offset: 0, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        encoder.setVertexBuffer(gridBuffer, offset: 0, index: 0)
        encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: gridVertexCount)
        for level in 0..<Renderer.terrainMaxHeight where terrainHeightInstanceCounts[level] > 0 {
            encoder.setVertexBuffer(terrainHeightBuffers[level], offset: 0, index: 0)
            encoder.setVertexBuffer(terrainHeightInstanceBuffers[level][frameIndex % Renderer.inFlightBuffers], offset: 0, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: terrainHeightVertexCounts[level], instanceCount: terrainHeightInstanceCounts[level])
        }
        if terrainLowInstanceCount > 0 {
            encoder.setVertexBuffer(terrainLowBuffer, offset: 0, index: 0)
            encoder.setVertexBuffer(terrainLowInstanceBuffers[frameIndex % Renderer.inFlightBuffers], offset: 0, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: terrainLowVertexCount, instanceCount: terrainLowInstanceCount)
        }
        if waterInstanceCount > 0 {
            encoder.setVertexBuffer(waterBuffer, offset: 0, index: 0)
            encoder.setVertexBuffer(waterInstanceBuffers[frameIndex % Renderer.inFlightBuffers], offset: 0, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: waterVertexCount, instanceCount: waterInstanceCount)
        }
        if mapObstacleInstanceCount > 0 {
            encoder.setVertexBuffer(mapObstacleBuffer, offset: 0, index: 0)
            encoder.setVertexBuffer(mapObstacleInstanceBuffers[frameIndex % Renderer.inFlightBuffers], offset: 0, index: 2)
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
                tint: Renderer.buildingTint(kind: building.kind, selected: building.selected, enemy: building.enemy)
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
        if fogInstanceCount > 0 && !mapEditorEnabled {
            encoder.setDepthStencilState(fogDepthState)
            encoder.setVertexBuffer(fogCellBuffer, offset: 0, index: 0)
            encoder.setVertexBuffer(fogInstanceBuffers[frameIndex % Renderer.inFlightBuffers], offset: 0, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: fogInstanceCount)
        }
        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()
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
