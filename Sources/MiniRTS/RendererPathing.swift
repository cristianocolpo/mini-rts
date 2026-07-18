import AppKit
import MetalKit
import QuartzCore
import simd

extension Renderer {
    func project(_ p: SIMD3<Float>, size: CGSize, viewProjection: simd_float4x4) -> NSPoint {
        let clip = viewProjection * SIMD4<Float>(p.x, 0.25, p.z, 1)
        return NSPoint(
            x: CGFloat((clip.x / clip.w + 1) * 0.5) * size.width,
            y: CGFloat((clip.y / clip.w + 1) * 0.5) * size.height
        )
    }
    func makeRay(from point: NSPoint, in size: CGSize) -> (origin: SIMD3<Float>, direction: SIMD3<Float>) {
        let aspect = Float(size.width / size.height)
        let viewHeight = cameraHeight
        let viewWidth = viewHeight * aspect
        let ndcX = Float(point.x / size.width) * 2 - 1
        let ndcY = Float(point.y / size.height) * 2 - 1
        let basis = cameraBasis()
        let origin = basis.eye + basis.right * ndcX * viewWidth * 0.5 + basis.up * ndcY * viewHeight * 0.5
        return (origin, basis.forward)
    }
    func hitUnit(origin: SIMD3<Float>, direction: SIMD3<Float>, enemy: Bool) -> Int? {
        var bestIndex: Int?
        var bestDistance = Float.greatestFiniteMagnitude
        for i in units.indices where units[i].enemy == enemy && units[i].health > 0 && units[i].garrisonedIn < 0 {
            let kind = Renderer.clampedUnitKind(units[i].kind)
            let halfWidths: [Float] = [0.34, 0.40, 1.28, 0.64]
            let heights: [Float] = [1.42, 1.50, 1.42, 2.08]
            if let distance = rayHitsBox(
                origin: origin,
                direction: direction,
                center: units[i].position,
                half: halfWidths[kind],
                height: heights[kind]
            ),
               distance < bestDistance {
                bestIndex = i
                bestDistance = distance
            }
        }
        return bestIndex
    }
    func hitBuilding(origin: SIMD3<Float>, direction: SIMD3<Float>, enemy: Bool? = nil) -> Int? {
        var bestIndex: Int?
        var bestDistance = Float.greatestFiniteMagnitude
        for i in buildings.indices where buildings[i].health > 0 && (enemy == nil || buildings[i].enemy == enemy) {
            if let distance = rayHitsBox(origin: origin, direction: direction, center: buildings[i].position, half: Renderer.buildingHalf, height: Renderer.buildingHeight),
               distance < bestDistance {
                bestIndex = i
                bestDistance = distance
            }
        }
        return bestIndex
    }
    func hitResource(origin: SIMD3<Float>, direction: SIMD3<Float>) -> Int? {
        var bestIndex: Int?
        var bestDistance = Float.greatestFiniteMagnitude
        for i in resourceNodes.indices where resourceNodes[i].amount > 0 {
            let height = Renderer.resourceVisualHeight(resourceNodes[i].style)
            if let distance = rayHitsBox(origin: origin, direction: direction, center: resourceNodes[i].position, half: Renderer.resourceHalf, height: height),
               distance < bestDistance {
                bestIndex = i
                bestDistance = distance
            }
        }
        return bestIndex
    }
    func rayHitsBox(origin: SIMD3<Float>, direction: SIMD3<Float>, center: SIMD3<Float>, half h: Float = 0.25, height: Float = 0.5) -> Float? {
        let minBox = center + SIMD3<Float>(-h, 0, -h)
        let maxBox = center + SIMD3<Float>(h, height, h)
        var tMin = -Float.greatestFiniteMagnitude
        var tMax = Float.greatestFiniteMagnitude
        for i in 0..<3 {
            if abs(direction[i]) < 0.0001 {
                if origin[i] < minBox[i] || origin[i] > maxBox[i] { return nil }
            } else {
                var near = (minBox[i] - origin[i]) / direction[i]
                var far = (maxBox[i] - origin[i]) / direction[i]
                if near > far { swap(&near, &far) }
                tMin = max(tMin, near)
                tMax = min(tMax, far)
                if tMin > tMax { return nil }
            }
        }
        return tMax >= 0 ? max(0, tMin) : nil
    }
    func rayHitsPlane(origin: SIMD3<Float>, direction: SIMD3<Float>) -> SIMD3<Float>? {
        guard abs(direction.y) > 0.0001 else {
            return nil
        }
        let t = -origin.y / direction.y
        guard t >= 0 else {
            return nil
        }
        var hit = origin + direction * t
        hit.x = min(Renderer.terrainHalf - 0.5, max(-Renderer.terrainHalf + 0.5, hit.x))
        hit.y = 0
        hit.z = min(Renderer.terrainHalf - 0.5, max(-Renderer.terrainHalf + 0.5, hit.z))
        return hit
    }
    func issueGroundCommand(to target: SIMD3<Float>) {
        let command = pendingCommand
        pendingCommand = -1
        clearBuildPreview()
        if let kind = buildKind(for: command) {
            placeBuilding(kind: kind, near: target)
            unitSummary?.needsDisplay = true
            return
        }
        if command == Renderer.commandAttackMove {
            setGroupPath(to: target, attackMove: true)
        } else if command == Renderer.commandPatrol {
            setGroupPath(to: target, patrol: true)
        } else {
            setGroupPath(to: target)
        }
        unitSummary?.needsDisplay = true
    }
    func stopSelectedUnits(hold: Bool) {
        pendingCommand = -1
        for i in units.indices where isFriendlyAlive(i) && units[i].selected {
            clearOrder(for: i)
            units[i].holdPosition = hold
        }
        rebuildFlows()
        updatePathBuffer()
        unitSummary?.needsDisplay = true
    }
    func acquireIdleTargets() -> Bool {
        var changed = false
        var reserved: Set<Int> = []
        var reservationsPrepared = false
        for i in liveUnitIndices where
            (i + frameIndex).isMultiple(of: Renderer.targetAcquireSlices) &&
            isFriendlyAlive(i) &&
            !units[i].holdPosition &&
            units[i].constructionTarget < 0 &&
            units[i].workBuilding < 0 &&
            units[i].goal < 0 &&
            liveTarget(i) == nil {
            guard let target = nearestHostileUnit(from: units[i].position, faction: units[i].faction, range: Float(Renderer.sightRadius)),
                  distanceSquared(units[i].position, units[target].position) > Renderer.attackRange * Renderer.attackRange else { continue }
            if !reservationsPrepared {
                reserved = occupiedCells()
                reservationsPrepared = true
            }
            guard let goal = nearestFreeCell(to: Renderer.cellFor(units[target].position), reserved: reserved) else { continue }
            units[i].goal = goal
            units[i].order = nextOrder
            nextOrder += 1
            units[i].lastCell = -1
            units[i].waitFrames = 0
            units[i].path = []
            units[i].attackMove = true
            units[i].attackTarget = target
            reserved.insert(goal)
            changed = true
        }
        return changed
    }
    func clearOrder(for i: Int) {
        units[i].goal = -1
        units[i].order = 0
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
        units[i].garrisonTarget = -1
        units[i].constructionTarget = -1
        units[i].workBuilding = -1
        units[i].workAnimation = UnitWorkAnimation.none.rawValue
    }
    func setGroupPath(to target: SIMD3<Float>, attackMove: Bool = false, attackTarget: Int = -1, patrol: Bool = false) {
        let selected = units.indices.filter { isFriendlyAlive($0) && units[$0].selected }.sorted {
            simd_distance(units[$0].position, target) < simd_distance(units[$1].position, target)
        }
        guard !selected.isEmpty else { return }
        let selectedSet = Set(selected)
        let order = nextOrder
        nextOrder += 1
        var reserved = occupiedCells(excluding: selectedSet)
        let goals = formationGoals(count: selected.count, target: target, reserved: &reserved)
        for (i, goal) in zip(selected, goals) {
            units[i].goal = goal
            units[i].order = order
            units[i].lastCell = -1
            units[i].waitFrames = 0
            units[i].path = []
            units[i].attackMove = attackMove
            units[i].attackTarget = attackTarget
            units[i].holdPosition = false
            units[i].patrolStart = patrol ? Renderer.cellFor(units[i].position) : -1
            units[i].patrolEnd = patrol ? goal : -1
            units[i].resourceTarget = -1
            units[i].carrying = 0
            units[i].carryingKind = -1
            units[i].harvestTimer = 0
            units[i].returningResource = false
            units[i].garrisonTarget = -1
            units[i].constructionTarget = -1
            units[i].workBuilding = -1
            units[i].workAnimation = UnitWorkAnimation.none.rawValue
        }
        rebuildFlows()
        updatePathBuffer()
    }
    func formationGoals(count: Int, target: SIMD3<Float>, reserved: inout Set<Int>) -> [Int] {
        let columns = max(1, Int(ceil(sqrt(Float(count)))))
        let rows = Int(ceil(Float(count) / Float(columns)))
        let center = Renderer.cellCenter(Renderer.cellFor(target))
        let axes = formationAxes()
        var slots: [(point: SIMD3<Float>, distance: Int, row: Int, column: Int)] = []
        for row in 0..<rows {
            for column in 0..<columns {
                let cx = column * 2 - columns + 1
                let rz = row * 2 - rows + 1
                let offset = axes.right * (Float(cx) * 0.5) + axes.forward * (Float(rz) * 0.5)
                let point = center + offset * Renderer.cellSize
                slots.append((point, cx * cx + rz * rz, row, column))
            }
        }
        slots.sort {
            if $0.distance != $1.distance { return $0.distance < $1.distance }
            if $0.row != $1.row { return $0.row < $1.row }
            return $0.column < $1.column
        }
        var goals: [Int] = []
        for slot in slots.prefix(count) {
            if let goal = nearestFreeCell(to: Renderer.cellFor(slot.point), reserved: reserved) {
                goals.append(goal)
                reserved.insert(goal)
            }
        }
        return goals
    }
    func formationAxes() -> (right: SIMD3<Float>, forward: SIMD3<Float>) {
        let basis = cameraBasis()
        let right = simd_normalize(SIMD3<Float>(basis.right.x, 0, basis.right.z))
        let forward = simd_normalize(SIMD3<Float>(basis.forward.x, 0, basis.forward.z))
        return (right, forward)
    }
    func rebuildFlows() {
        var goalsByOrder: [Int: [Int]] = [:]
        for i in liveUnitIndices where units[i].health > 0 && units[i].garrisonedIn < 0 && units[i].goal >= 0 {
            goalsByOrder[units[i].order, default: []].append(units[i].goal)
        }
        let activeOrders = Set(goalsByOrder.keys)
        removeInactiveFlowOrders(activeOrders)
        var blocked = blockedCells
        for i in liveUnitIndices where units[i].health > 0 && units[i].garrisonedIn < 0 && units[i].goal < 0 {
            blocked.insert(Renderer.cellFor(units[i].position))
            if let next = units[i].path.first { blocked.insert(Renderer.cellFor(next)) }
        }
        let blockedHash = unorderedCellHash(blocked)
        let blockedMap = makeBlockedMap(blocked)
        if !canBuildFlowsOnGPU {
            desiredFlowRequests.removeAll(keepingCapacity: true)
            dirtyFlowOrders.removeAll(keepingCapacity: true)
            rebuildFlowsOnCPU(goalsByOrder: goalsByOrder, blockedMap: blockedMap, blockedCount: blocked.count, blockedHash: blockedHash)
            return
        }
        desiredFlowBlockedMap = blockedMap
        for (order, goals) in goalsByOrder {
            let sortedGoals = goals.sorted()
            let signature = FlowSignature(
                goalCount: sortedGoals.count,
                goalHash: orderedCellHash(sortedGoals),
                blockedCount: blocked.count,
                blockedHash: blockedHash
            )
            desiredFlowRequests[order] = FlowRequest(goals: sortedGoals, signature: signature)
            if flowSignatures[order] == signature, flows[order] != nil {
                dirtyFlowOrders.remove(order)
                continue
            }
            flows[order] = nil
            flowSignatures[order] = nil
            if let batch = flowBatchInFlight,
               let index = batch.orders.firstIndex(of: order),
               batch.requests[index].signature == signature {
                dirtyFlowOrders.remove(order)
            } else {
                dirtyFlowOrders.insert(order)
            }
        }
        submitPendingFlowBatch()
    }
    var canBuildFlowsOnGPU: Bool {
        device.hasUnifiedMemory && multiplayer == nil && !flowGPUFailed && flowCommandQueue != nil
    }
    func removeInactiveFlowOrders(_ activeOrders: Set<Int>) {
        for order in Array(flows.keys) where !activeOrders.contains(order) { flows[order] = nil }
        for order in Array(flowSignatures.keys) where !activeOrders.contains(order) { flowSignatures[order] = nil }
        for order in Array(desiredFlowRequests.keys) where !activeOrders.contains(order) { desiredFlowRequests[order] = nil }
        dirtyFlowOrders.formIntersection(activeOrders)
    }
    func rebuildFlowsOnCPU(goalsByOrder: [Int: [Int]], blockedMap: [Bool], blockedCount: Int, blockedHash: Int) {
        for (order, goals) in goalsByOrder {
            let sortedGoals = goals.sorted()
            let signature = FlowSignature(
                goalCount: sortedGoals.count,
                goalHash: orderedCellHash(sortedGoals),
                blockedCount: blockedCount,
                blockedHash: blockedHash
            )
            if flowSignatures[order] == signature, flows[order] != nil { continue }
            flows[order] = makeFlow(goals: sortedGoals, blockedMap: blockedMap)
            flowSignatures[order] = signature
        }
    }
    func submitPendingFlowBatch() {
        guard canBuildFlowsOnGPU, flowBatchInFlight == nil,
              let flowCommandQueue else { return }
        let orders = dirtyFlowOrders.sorted().filter {
            guard let request = desiredFlowRequests[$0] else { return false }
            return flowSignatures[$0] != request.signature || flows[$0] == nil
        }.prefix(8)
        guard !orders.isEmpty else { return }
        let batchOrders = Array(orders)
        let requests = batchOrders.compactMap { desiredFlowRequests[$0] }
        guard requests.count == batchOrders.count else { return }

        let blockedBytes = desiredFlowBlockedMap.map { $0 ? UInt8(1) : UInt8(0) }
        var gpuGoals: [UInt32] = []
        gpuGoals.reserveCapacity(requests.reduce(0) { $0 + $1.goals.count })
        var jobs: [FlowGPUJob] = []
        jobs.reserveCapacity(requests.count)
        for (index, request) in requests.enumerated() {
            let goalOffset = gpuGoals.count
            gpuGoals.append(contentsOf: request.goals.map(UInt32.init))
            jobs.append(FlowGPUJob(
                goalOffset: UInt32(goalOffset),
                goalCount: UInt32(request.goals.count),
                flowOffset: UInt32(index * Renderer.cellCount),
                frontierOffset: UInt32(index * Renderer.cellCount * 2)
            ))
        }
        guard !gpuGoals.isEmpty,
              let blockedBuffer = blockedBytes.withUnsafeBytes({ bytes in
                  device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count, options: .storageModeShared)
              }),
              let goalBuffer = gpuGoals.withUnsafeBytes({ bytes in
                  device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count, options: .storageModeShared)
              }),
              let jobBuffer = jobs.withUnsafeBytes({ bytes in
                  device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count, options: .storageModeShared)
              }),
              let outputBuffer = device.makeBuffer(
                  length: requests.count * Renderer.cellCount * MemoryLayout<UInt32>.stride,
                  options: .storageModeShared
              ),
              let frontierBuffer = device.makeBuffer(
                  length: requests.count * Renderer.cellCount * 2 * MemoryLayout<UInt32>.stride,
                  options: .storageModeShared
              ),
              let commandBuffer = flowCommandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeComputeCommandEncoder() else {
            flowGPUFailed = true
            fulfillDesiredFlowsOnCPU()
            return
        }
        let batch = FlowGPUBatch(
            orders: batchOrders,
            requests: requests,
            blockedMap: desiredFlowBlockedMap,
            outputBuffer: outputBuffer
        )
        flowBatchInFlight = batch
        encoder.setComputePipelineState(flowComputePipeline)
        encoder.setBuffer(blockedBuffer, offset: 0, index: 0)
        encoder.setBuffer(goalBuffer, offset: 0, index: 1)
        encoder.setBuffer(jobBuffer, offset: 0, index: 2)
        encoder.setBuffer(outputBuffer, offset: 0, index: 3)
        encoder.setBuffer(frontierBuffer, offset: 0, index: 4)
        let executionWidth = flowComputePipeline.threadExecutionWidth
        let maximum = min(256, flowComputePipeline.maxTotalThreadsPerThreadgroup)
        let threadCount = max(executionWidth, (maximum / executionWidth) * executionWidth)
        encoder.dispatchThreadgroups(
            MTLSize(width: requests.count, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: threadCount, height: 1, depth: 1)
        )
        encoder.endEncoding()
        commandBuffer.label = "Flow fields \(batchOrders.count)"
        commandBuffer.addCompletedHandler { [weak self] completed in
            guard let self else { return }
            self.flowCompletionLock.lock()
            self.completedFlowBatch = (batch, completed.status == .completed)
            self.flowCompletionLock.unlock()
        }
        commandBuffer.commit()
    }
    func publishCompletedFlowBatch() {
        flowCompletionLock.lock()
        let completed = completedFlowBatch
        completedFlowBatch = nil
        flowCompletionLock.unlock()
        guard let completed else { return }
        if flowBatchInFlight === completed.batch { flowBatchInFlight = nil }
        guard completed.succeeded, canBuildFlowsOnGPU else {
            if !completed.succeeded { flowGPUFailed = true }
            fulfillDesiredFlowsOnCPU()
            return
        }
        let values = completed.batch.outputBuffer.contents().bindMemory(
            to: UInt32.self,
            capacity: completed.batch.orders.count * Renderer.cellCount
        )
        for (index, order) in completed.batch.orders.enumerated() {
            let request = completed.batch.requests[index]
            guard desiredFlowRequests[order]?.signature == request.signature else { continue }
            var flow = Array(repeating: Int.max, count: Renderer.cellCount)
            let offset = index * Renderer.cellCount
            for cell in 0..<Renderer.cellCount {
                let value = values[offset + cell]
                if value != UInt32.max { flow[cell] = Int(value) }
            }
            if verifyGPUFlows {
                let reference = makeFlow(goals: request.goals, blockedMap: completed.batch.blockedMap)
                precondition(reference == flow, "GPU flow field differs from CPU reference for order \(order)")
                print("[flow-gpu] parity verified for order \(order)")
            }
            flows[order] = flow
            flowSignatures[order] = request.signature
            dirtyFlowOrders.remove(order)
        }
        submitPendingFlowBatch()
    }
    func fulfillDesiredFlowsOnCPU() {
        for (order, request) in desiredFlowRequests {
            if flowSignatures[order] == request.signature, flows[order] != nil { continue }
            flows[order] = makeFlow(goals: request.goals, blockedMap: desiredFlowBlockedMap)
            flowSignatures[order] = request.signature
        }
        dirtyFlowOrders.removeAll(keepingCapacity: true)
    }
    func makeFlow(goals: [Int], blocked: Set<Int>) -> [Int] {
        makeFlow(goals: goals.sorted(), blockedMap: makeBlockedMap(blocked))
    }
    func makeBlockedMap(_ blocked: Set<Int>) -> [Bool] {
        var map = Array(repeating: false, count: Renderer.cellCount)
        for cell in blocked where cell >= 0 && cell < Renderer.cellCount {
            map[cell] = true
        }
        return map
    }
    func orderedCellHash(_ cells: [Int]) -> Int {
        var hash = 5381
        for cell in cells {
            hash = ((hash << 5) &+ hash) ^ cell
        }
        return hash
    }
    func unorderedCellHash(_ cells: Set<Int>) -> Int {
        var hash = cells.count
        for cell in cells {
            hash &+= (cell &* 1_103_515_245) &+ 12_345
            hash ^= cell &* 2_654_435_761
        }
        return hash
    }
    func makeFlow(goals: [Int], blockedMap: [Bool]) -> [Int] {
        var flow = Array(repeating: Int.max, count: Renderer.cellCount)
        var queue: [Int] = []
        queue.reserveCapacity(Renderer.cellCount)
        var head = 0
        for goal in goals where goal >= 0 && goal < Renderer.cellCount && !blockedMap[goal] {
            flow[goal] = 0
            queue.append(goal)
        }
        while head < queue.count {
            let current = queue[head]
            head += 1
            let x = current % Renderer.gridSize
            let z = current / Renderer.gridSize
            let nextCost = flow[current] + 1
            func visit(_ next: Int) {
                guard !blockedMap[next], flow[next] == Int.max else { return }
                flow[next] = nextCost
                queue.append(next)
            }
            let left = current - 1
            let right = current + 1
            let down = current - Renderer.gridSize
            let up = current + Renderer.gridSize
            if x > 0 { visit(left) }
            if x < Renderer.gridSize - 1 { visit(right) }
            if z > 0 { visit(down) }
            if z < Renderer.gridSize - 1 { visit(up) }
            if x > 0 && z > 0 && !blockedMap[left] && !blockedMap[down] { visit(down - 1) }
            if x < Renderer.gridSize - 1 && z > 0 && !blockedMap[right] && !blockedMap[down] { visit(down + 1) }
            if x > 0 && z < Renderer.gridSize - 1 && !blockedMap[left] && !blockedMap[up] { visit(up - 1) }
            if x < Renderer.gridSize - 1 && z < Renderer.gridSize - 1 && !blockedMap[right] && !blockedMap[up] { visit(up + 1) }
        }
        return flow
    }
    func nearestFreeCell(to goal: Int, reserved: Set<Int>) -> Int? {
        var queue = [goal]
        var seen: Set<Int> = [goal]
        var head = 0
        while head < queue.count {
            let cell = queue[head]
            head += 1
            if !reserved.contains(cell) { return cell }
            for next in Renderer.neighbors(of: cell) where !seen.contains(next) {
                seen.insert(next)
                queue.append(next)
            }
        }
        return nil
    }
    func nextFlowCell(from cell: Int, reserved: [Int: Int], flow: [Int], goal: Int, avoid: Int) -> Int? {
        var best = cell
        var bestCost = flow[cell]
        var bestGoalDistance = Int.max
        var nexts: [Int] = []
        nexts.reserveCapacity(8)
        let x = Renderer.cellX(cell)
        let z = Renderer.cellZ(cell)
        func blockedOrReserved(_ cell: Int) -> Bool {
            blockedCells.contains(cell) || reserved[cell] != nil
        }
        func appendIfOpen(_ cell: Int) {
            if !blockedOrReserved(cell) { nexts.append(cell) }
        }
        if x > 0 { appendIfOpen(Renderer.index(x: x - 1, z: z)) }
        if x < Renderer.gridSize - 1 { appendIfOpen(Renderer.index(x: x + 1, z: z)) }
        if z > 0 { appendIfOpen(Renderer.index(x: x, z: z - 1)) }
        if z < Renderer.gridSize - 1 { appendIfOpen(Renderer.index(x: x, z: z + 1)) }
        func appendDiagonal(dx: Int, dz: Int) {
            let nx = x + dx
            let nz = z + dz
            guard nx >= 0 && nx < Renderer.gridSize && nz >= 0 && nz < Renderer.gridSize else { return }
            let horizontal = Renderer.index(x: nx, z: z)
            let vertical = Renderer.index(x: x, z: nz)
            let diagonal = Renderer.index(x: nx, z: nz)
            if blockedOrReserved(horizontal) || blockedOrReserved(vertical) || blockedOrReserved(diagonal) { return }
            nexts.append(diagonal)
        }
        appendDiagonal(dx: -1, dz: -1)
        appendDiagonal(dx: 1, dz: -1)
        appendDiagonal(dx: -1, dz: 1)
        appendDiagonal(dx: 1, dz: 1)
        for next in nexts where next != avoid && flow[next] < flow[cell] {
            let distance = abs(Renderer.cellX(next) - Renderer.cellX(goal)) + abs(Renderer.cellZ(next) - Renderer.cellZ(goal))
            guard flow[next] < bestCost || (flow[next] == bestCost && distance < bestGoalDistance) else { continue }
            best = next
            bestCost = flow[next]
            bestGoalDistance = distance
        }
        return best == cell ? nil : best
    }
    func approachCost(_ i: Int) -> Int {
        guard let flow = flows[units[i].order] else { return Int.max }
        let cell = Renderer.cellFor(units[i].position)
        var best = flow[cell]
        var nexts: [Int] = []
        Renderer.appendOpenNeighbors(of: cell, blocked: blockedCells, to: &nexts)
        for next in nexts { best = min(best, flow[next]) }
        return best
    }
    func stateKey(_ cell: Int, _ time: Int) -> Int { time * Renderer.cellCount + cell }
    func edgeKey(_ from: Int, _ to: Int, _ time: Int) -> Int {
        (time * Renderer.cellCount + from) * Renderer.cellCount + to
    }
    func reserve(_ key: Int, in table: inout [Int: Int], delta: Int) {
        let count = (table[key] ?? 0) + delta
        table[key] = count > 0 ? count : nil
    }
    func reservePath(unit: Unit, cells: [Int], holdFinal: Bool, states: inout [Int: Int], edges: inout [Int: Int], delta: Int) {
        var previous = Renderer.cellFor(unit.position)
        reserve(stateKey(previous, 0), in: &states, delta: delta)
        for t in 1...Renderer.planHorizon {
            if t > cells.count && !holdFinal { break }
            let cell = t <= cells.count ? cells[t - 1] : previous
            reserve(stateKey(cell, t), in: &states, delta: delta)
            reserve(edgeKey(previous, cell, t - 1), in: &edges, delta: delta)
            previous = cell
        }
    }
    func planWaitingUnits() {
        publishCompletedFlowBatch()
        for i in liveUnitIndices where isMobileAlive(i) {
            units[i].waitFrames = units[i].goal >= 0 && units[i].path.isEmpty ? units[i].waitFrames + 1 : 0
        }
        let waiting = liveUnitIndices
            .filter { isMobileAlive($0) && units[$0].goal >= 0 && units[$0].path.isEmpty }
            .map { (index: $0, waitFrames: units[$0].waitFrames, cost: approachCost($0)) }
            .sorted {
                if $0.waitFrames != $1.waitFrames { return $0.waitFrames > $1.waitFrames }
                return $0.cost < $1.cost
            }
            .map { $0.index }
        guard !waiting.isEmpty else { return }
        var states: [Int: Int] = [:]
        var edges: [Int: Int] = [:]
        var reservedCells: [Int: Int] = [:]
        for i in liveUnitIndices where units[i].health > 0 && units[i].garrisonedIn < 0 {
            let cells = units[i].path.prefix(Renderer.planHorizon).map { Renderer.cellFor($0) }
            reservePath(unit: units[i], cells: cells, holdFinal: true, states: &states, edges: &edges, delta: 1)
            reserve(Renderer.cellFor(units[i].position), in: &reservedCells, delta: 1)
            if let next = units[i].path.first { reserve(Renderer.cellFor(next), in: &reservedCells, delta: 1) }
        }
        let deadline = CACurrentMediaTime() + Renderer.pathPlanBudgetSeconds
        var fullPlans = 0
        for i in waiting {
            let current = Renderer.cellFor(units[i].position)
            reserve(current, in: &reservedCells, delta: -1)
            reservePath(unit: units[i], cells: [], holdFinal: true, states: &states, edges: &edges, delta: -1)
            var path: [Int] = []
            if fullPlans < Renderer.maxPlansPerFrame && CACurrentMediaTime() < deadline {
                path = cooperativePath(for: i, states: states, edges: edges, avoidBacktrack: true)
                    ?? cooperativePath(for: i, states: states, edges: edges, avoidBacktrack: false)
                    ?? []
                fullPlans += 1
            }
            if path.isEmpty, let flow = flows[units[i].order],
               let next = nextFlowCell(from: current, reserved: reservedCells, flow: flow, goal: units[i].goal, avoid: units[i].lastCell) {
                path = [next]
            }
            if !path.isEmpty {
                units[i].waitFrames = 0
                units[i].path = path.map { Renderer.cellCenter($0) }
                reserve(path[0], in: &reservedCells, delta: 1)
            } else {
                reserve(current, in: &reservedCells, delta: 1)
            }
            reservePath(unit: units[i], cells: path, holdFinal: true, states: &states, edges: &edges, delta: 1)
        }
    }
    func cooperativePath(for i: Int, states: [Int: Int], edges: [Int: Int], avoidBacktrack: Bool) -> [Int]? {
        guard let flow = flows[units[i].order] else { return nil }
        let start = Renderer.cellFor(units[i].position)
        let goal = units[i].goal
        var queue = [(cell: start, time: 0)]
        var seen: Set<Int> = [stateKey(start, 0)]
        var parent: [Int: Int] = [:]
        var bestKey = stateKey(start, 0)
        var bestCost = flow[start]
        var bestTime = 0
        var head = 0
        var moves: [Int] = []
        moves.reserveCapacity(9)
        while head < queue.count {
            let node = queue[head]
            head += 1
            let key = stateKey(node.cell, node.time)
            if flow[node.cell] < bestCost || (flow[node.cell] == bestCost && node.time < bestTime) {
                bestKey = key; bestCost = flow[node.cell]; bestTime = node.time
            }
            if node.cell == goal { bestKey = key; break }
            guard node.time < Renderer.planHorizon else { continue }
            func moveScore(_ cell: Int) -> Int {
                let cost = flow[cell]
                return cell == node.cell && cost < Int.max - 3 ? cost + 3 : cost
            }
            moves.removeAll(keepingCapacity: true)
            moves.append(node.cell)
            Renderer.appendOpenNeighbors(of: node.cell, blocked: blockedCells, to: &moves)
            moves.sort {
                let fa = moveScore($0)
                let fb = moveScore($1)
                if fa != fb { return fa < fb }
                let da = abs(Renderer.cellX($0) - Renderer.cellX(goal)) + abs(Renderer.cellZ($0) - Renderer.cellZ(goal))
                let db = abs(Renderer.cellX($1) - Renderer.cellX(goal)) + abs(Renderer.cellZ($1) - Renderer.cellZ(goal))
                return da < db
            }
            for next in moves {
                if next == units[i].lastCell && avoidBacktrack && node.time == 0 { continue }
                if next != node.cell && flow[next] == Int.max { continue }
                let nextKey = stateKey(next, node.time + 1)
                if states[nextKey] != nil || edges[edgeKey(next, node.cell, node.time)] != nil { continue }
                if seen.insert(nextKey).inserted {
                    parent[nextKey] = key
                    queue.append((next, node.time + 1))
                }
            }
        }
        guard bestKey != stateKey(start, 0) else { return nil }
        var cells: [Int] = []
        var key = bestKey
        while let previous = parent[key] {
            cells.append(key % Renderer.cellCount)
            key = previous
        }
        return cells.reversed()
    }
    func assignWorkersToConstruction(_ workerIndices: [Int], buildingIndices: [Int]) -> Bool {
        let workers = workerIndices.filter {
            units.indices.contains($0) && units[$0].health > 0 &&
            units[$0].kind == Renderer.workerKind && units[$0].garrisonedIn < 0
        }
        let sites = buildingIndices.filter { constructionSiteIsActive($0) }
        guard !workers.isEmpty, !sites.isEmpty else { return false }
        var reserved = occupiedCells(excluding: Set(workers))
        var siteLoads: [Int: Int] = [:]
        let order = nextOrder
        var assigned = false
        for worker in workers.sorted(by: constructionWorkerOrder) {
            guard let assignment = constructionAssignment(
                for: worker,
                sites: sites,
                reserved: reserved,
                siteLoads: siteLoads
            ) else {
                clearOrder(for: worker)
                continue
            }
            startConstructionTrip(worker, building: assignment.building, goal: assignment.goal, order: order)
            reserved.insert(assignment.goal)
            siteLoads[assignment.building, default: 0] += 1
            assigned = true
        }
        if assigned { nextOrder += 1 }
        rebuildFlows()
        updatePathBuffer()
        return assigned
    }
    func constructionWorkerOrder(_ lhs: Int, _ rhs: Int) -> Bool {
        let lhsTarget = nearestConstructionDistance(from: units[lhs].position)
        let rhsTarget = nearestConstructionDistance(from: units[rhs].position)
        return lhsTarget < rhsTarget
    }
    func nearestConstructionDistance(from position: SIMD3<Float>) -> Float {
        buildings.reduce(Float.greatestFiniteMagnitude) { result, building in
            guard building.health > 0, building.constructionProgress < 1 else { return result }
            return min(result, distanceSquared(position, building.position))
        }
    }
    func constructionAssignment(
        for worker: Int,
        sites: [Int],
        reserved: Set<Int>,
        siteLoads: [Int: Int] = [:]
    ) -> (building: Int, goal: Int)? {
        let orderedSites = sites.sorted {
            let leftLoad = siteLoads[$0, default: 0]
            let rightLoad = siteLoads[$1, default: 0]
            if leftLoad != rightLoad { return leftLoad < rightLoad }
            return distanceSquared(units[worker].position, buildings[$0].position) <
                distanceSquared(units[worker].position, buildings[$1].position)
        }
        for building in orderedSites {
            if let goal = constructionApproachGoal(for: worker, building: building, reserved: reserved) {
                return (building, goal)
            }
        }
        return nil
    }
    func constructionApproachGoal(for worker: Int, building: Int, reserved: Set<Int>) -> Int? {
        let footprint = Set(Renderer.buildingFootprintCells(
            kind: buildings[building].kind,
            center: Renderer.cellFor(buildings[building].position),
            yaw: buildings[building].rotationY
        ))
        var candidates: Set<Int> = []
        for cell in footprint {
            for neighbor in Renderer.neighbors(of: cell)
                where !footprint.contains(neighbor) && !blockedCells.contains(neighbor) && !reserved.contains(neighbor) {
                candidates.insert(neighbor)
            }
        }
        return candidates.min {
            distanceSquared(units[worker].position, Renderer.cellCenter($0)) <
            distanceSquared(units[worker].position, Renderer.cellCenter($1))
        }
    }
    func startConstructionTrip(_ worker: Int, building: Int, goal: Int, order: Int) {
        clearOrder(for: worker)
        units[worker].goal = goal
        units[worker].order = order
        units[worker].constructionTarget = building
        let start = Renderer.cellFor(units[worker].position)
        let allowed = constructionFootprintGroup(for: building)
        if allowed.contains(start) {
            units[worker].path = constructionEscapePath(from: start, to: goal, allowed: allowed).map(Renderer.cellCenter)
        }
    }
    func constructionFootprintGroup(for building: Int) -> Set<Int> {
        let group = buildings[building].constructionGroup
        let indices = group >= 0 ? buildings.indices.filter {
            buildings[$0].health > 0 && buildings[$0].constructionGroup == group
        } : [building]
        var cells: Set<Int> = []
        for index in indices {
            cells.formUnion(Renderer.buildingFootprintCells(
                kind: buildings[index].kind,
                center: Renderer.cellFor(buildings[index].position),
                yaw: buildings[index].rotationY
            ))
        }
        return cells
    }
    func constructionEscapePath(from start: Int, to goal: Int, allowed: Set<Int>) -> [Int] {
        var queue = [start]
        var seen: Set<Int> = [start]
        var parent: [Int: Int] = [:]
        var head = 0
        while head < queue.count {
            let cell = queue[head]
            head += 1
            if cell == goal { break }
            for next in Renderer.neighbors(of: cell) {
                guard !seen.contains(next), !blockedCells.contains(next) || allowed.contains(next) || next == goal else { continue }
                seen.insert(next)
                parent[next] = cell
                queue.append(next)
            }
        }
        guard seen.contains(goal) else { return [] }
        var cells: [Int] = []
        var cell = goal
        while cell != start, let previous = parent[cell] {
            cells.append(cell)
            cell = previous
        }
        return cells.reversed()
    }
    func constructionSiteIsActive(_ index: Int) -> Bool {
        buildings.indices.contains(index) && buildings[index].health > 0 && buildings[index].constructionProgress < 1
    }
    func constructionWorkerIsAdjacent(_ workerCell: Int, building: Int) -> Bool {
        let footprint = Set(Renderer.buildingFootprintCells(
            kind: buildings[building].kind,
            center: Renderer.cellFor(buildings[building].position),
            yaw: buildings[building].rotationY
        ))
        return Renderer.neighbors(of: workerCell).contains { footprint.contains($0) }
    }
    func finishUnit(_ i: Int, at cell: Int) {
        let oldGoal = units[i].goal
        let order = units[i].order
        let patrolGoal = nextPatrolGoal(for: i, arrivedAt: cell)
        if cell != oldGoal {
            for j in units.indices where j != i && units[j].order == order && units[j].goal == cell {
                units[j].goal = oldGoal
                break
            }
        }
        units[i].goal = patrolGoal ?? -1
        units[i].order = patrolGoal == nil ? 0 : nextOrder
        if patrolGoal != nil { nextOrder += 1 }
        units[i].lastCell = -1
        units[i].waitFrames = 0
        units[i].path = []
        units[i].attackMove = false
        units[i].attackTarget = -1
        if patrolGoal == nil {
            units[i].patrolStart = -1
            units[i].patrolEnd = -1
        }
    }
    func finishGarrisonTrip(_ i: Int, at _: Int) -> Bool {
        let buildingIndex = units[i].garrisonTarget
        guard buildings.indices.contains(buildingIndex) else { return false }
        guard buildingIsComplete(buildingIndex) else {
            clearOrder(for: i)
            return true
        }
        let capacity = buildingCapacity(buildingIndex)
        guard buildingGarrisonCount(buildingIndex) < capacity else {
            clearOrder(for: i)
            return true
        }
        clearOrder(for: i)
        units[i].selected = false
        units[i].garrisonedIn = buildingIndex
        units[i].position = buildings[buildingIndex].position
        buildings[buildingIndex].garrison.append(i)
        selectBuilding(buildingIndex)
        unitSummary?.needsDisplay = true
        minimap?.needsDisplay = true
        return true
    }
    func finishConstructionTrip(_ i: Int, at cell: Int) -> Bool {
        let building = units[i].constructionTarget
        guard building >= 0 else { return false }
        guard constructionSiteIsActive(building) else {
            _ = releaseConstructionWorkers(from: building)
            return true
        }
        guard constructionWorkerIsAdjacent(cell, building: building) else {
            var reserved = occupiedCells(excluding: [i])
            if let goal = constructionApproachGoal(for: i, building: building, reserved: reserved) {
                let order = nextOrder
                nextOrder += 1
                startConstructionTrip(i, building: building, goal: goal, order: order)
                reserved.insert(goal)
                rebuildFlows()
                updatePathBuffer()
            } else {
                clearOrder(for: i)
            }
            return true
        }
        units[i].goal = -1
        units[i].order = 0
        units[i].lastCell = -1
        units[i].waitFrames = 0
        units[i].path = []
        units[i].attackMove = false
        units[i].attackTarget = -1
        units[i].workAnimation = UnitWorkAnimation.construction.rawValue
        let direction = buildings[building].position - units[i].position
        units[i].facing = atan2(direction.x, direction.z)
        return true
    }
    func updateConstruction(dt: Float) -> Bool {
        var builders: [Int: Int] = [:]
        var staleTargets: Set<Int> = []
        for i in liveUnitIndices where units[i].health > 0 && units[i].constructionTarget >= 0 {
            let building = units[i].constructionTarget
            guard constructionSiteIsActive(building) else {
                staleTargets.insert(building)
                continue
            }
            let cell = Renderer.cellFor(units[i].position)
            guard units[i].goal < 0, units[i].path.isEmpty,
                  constructionWorkerIsAdjacent(cell, building: building) else { continue }
            builders[building, default: 0] += 1
            units[i].workAnimation = UnitWorkAnimation.construction.rawValue
        }
        var completed: [Int] = []
        var phaseChanged = false
        var progressChanged = false
        for (building, count) in builders {
            let oldProgress = buildings[building].constructionProgress
            let work = max(0.1, Renderer.constructionWorkSeconds[buildings[building].kind])
            let progress = min(1, oldProgress + dt * Float(count) / work)
            guard progress > oldProgress else { continue }
            let oldPhase = constructionPhase(building, progress: oldProgress)
            buildings[building].constructionProgress = progress
            buildings[building].health = min(1, buildings[building].health + (progress - oldProgress) * 0.9)
            phaseChanged = phaseChanged || oldPhase != constructionPhase(building, progress: progress)
            progressChanged = true
            if progress >= 1 { completed.append(building) }
        }
        var ordersChanged = false
        for building in staleTargets.union(completed) {
            ordersChanged = releaseConstructionWorkers(from: building) || ordersChanged
        }
        if progressChanged {
            unitSummary?.needsDisplay = true
            minimap?.needsDisplay = true
        }
        return phaseChanged || ordersChanged || !completed.isEmpty
    }
    func constructionPhase(_ building: Int, progress: Float) -> Int {
        let count = max(1, Renderer.constructionStages[buildings[building].kind])
        return min(count - 1, Int(progress * Float(count)))
    }
    @discardableResult
    func releaseConstructionWorkers(from building: Int) -> Bool {
        let workers = units.indices.filter { units[$0].health > 0 && units[$0].constructionTarget == building }
        guard !workers.isEmpty else { return false }
        let group = buildings.indices.contains(building) ? buildings[building].constructionGroup : -1
        let nextSites = buildings.indices.filter {
            buildings[$0].constructionGroup == group && constructionSiteIsActive($0)
        }
        var reserved = occupiedCells(excluding: Set(workers))
        var siteLoads: [Int: Int] = [:]
        let order = nextOrder
        var reassigned = false
        for worker in workers {
            guard group >= 0,
                  let assignment = constructionAssignment(
                    for: worker,
                    sites: nextSites,
                    reserved: reserved,
                    siteLoads: siteLoads
                  ) else {
                clearOrder(for: worker)
                continue
            }
            startConstructionTrip(worker, building: assignment.building, goal: assignment.goal, order: order)
            reserved.insert(assignment.goal)
            siteLoads[assignment.building, default: 0] += 1
            reassigned = true
        }
        if reassigned { nextOrder += 1 }
        rebuildFlows()
        updatePathBuffer()
        return true
    }
    func nextPatrolGoal(for i: Int, arrivedAt cell: Int) -> Int? {
        guard units[i].patrolStart >= 0 && units[i].patrolEnd >= 0 else { return nil }
        return cell == units[i].patrolEnd ? units[i].patrolStart : units[i].patrolEnd
    }
    func updateWorkerGathering(dt: Float) -> Bool {
        var changed = false
        var reserved: Set<Int> = []
        var hasReserved = false
        for i in liveUnitIndices where isFriendlyAlive(i) && units[i].resourceTarget >= 0 && units[i].harvestTimer > 0 {
            units[i].harvestTimer = max(0, units[i].harvestTimer - dt)
            guard units[i].harvestTimer == 0 else { continue }
            let resource = units[i].resourceTarget
            guard resourceNodes.indices.contains(resource), resourceNodes[resource].amount > 0 else {
                clearOrder(for: i)
                changed = true
                continue
            }
            let amount = min(workerCapacity(for: i), resourceNodes[resource].amount)
            resourceNodes[resource].amount -= amount
            matchLogger?.logResourceNodeChange(kind: resourceNodes[resource].kind, delta: -amount, value: resourceNodes[resource].amount)
            units[i].carrying = amount
            units[i].carryingKind = resourceNodes[resource].kind
            units[i].returningResource = true
            if !hasReserved {
                reserved = occupiedCells()
                hasReserved = true
            }
            if let dropOff = resourceDropOffPosition(near: units[i].position),
               sendWorker(i, near: dropOff, resource: resource, returning: true, reserved: &reserved) {
                changed = true
            } else {
                clearOrder(for: i)
            }
        }
        if changed {
            unitSummary?.needsDisplay = true
            minimap?.needsDisplay = true
        }
        return changed
    }
    func unitCell(_ unitCell: Int, touchesBuilding building: Int) -> Bool {
        let footprint = Renderer.buildingFootprintCells(
            kind: buildings[building].kind,
            center: Renderer.cellFor(buildings[building].position),
            yaw: buildings[building].rotationY
        )
        let unitX = Renderer.cellX(unitCell)
        let unitZ = Renderer.cellZ(unitCell)
        return footprint.contains {
            abs(Renderer.cellX($0) - unitX) <= 1 && abs(Renderer.cellZ($0) - unitZ) <= 1
        }
    }
    func finishWorkerTrip(_ i: Int, at cell: Int) -> Bool {
        let workBuilding = units[i].workBuilding
        if buildings.indices.contains(workBuilding), buildingIsComplete(workBuilding) {
            units[i].goal = -1
            units[i].order = 0
            units[i].lastCell = -1
            units[i].waitFrames = 0
            units[i].path = []
            return true
        }
        let resource = units[i].resourceTarget
        guard resource >= 0 else { return false }
        if units[i].returningResource {
            let kind = units[i].carryingKind >= 0 ? units[i].carryingKind : resourceNodes[resource].kind
            if resourceStock.indices.contains(kind) {
                let deliveredToDepot = buildings.indices.contains {
                    buildings[$0].faction == Renderer.playerFaction &&
                        buildings[$0].kind == Renderer.depotKind && buildingIsComplete($0) &&
                        unitCell(cell, touchesBuilding: $0)
                }
                let depotBonus: Float = technologyIsResearched(Renderer.technologyPortWarehouses) ? 0.40 : 0.25
                let delivered = deliveredToDepot
                    ? units[i].carrying + max(1, Int(Float(units[i].carrying) * depotBonus))
                    : units[i].carrying
                resourceStock[kind] += delivered
                factionResourceStock[Renderer.playerFaction][kind] = resourceStock[kind]
                matchLogger?.logResourceChange(kind: kind, delta: delivered, value: resourceStock[kind])
            }
            units[i].carrying = 0
            units[i].carryingKind = -1
            units[i].returningResource = false
            if resourceNodes.indices.contains(resource), resourceNodes[resource].amount > 0 {
                var reserved = occupiedCells(excluding: [i])
                if !sendWorker(i, near: resourceNodes[resource].position, resource: resource, returning: false, reserved: &reserved) {
                    clearOrder(for: i)
                }
            } else {
                clearOrder(for: i)
            }
            unitSummary?.needsDisplay = true
            resourceBar?.needsDisplay = true
            return true
        }
        guard resourceNodes.indices.contains(resource), resourceNodes[resource].amount > 0 else {
            clearOrder(for: i)
            return true
        }
        units[i].goal = -1
        units[i].order = 0
        units[i].lastCell = -1
        units[i].waitFrames = 0
        units[i].path = []
        units[i].harvestTimer = harvestSeconds(for: i)
        return true
    }
    func updateProduction(dt: Float) -> Bool {
        var changed = false
        ensureContinuousProductionSlots()
        for index in buildings.indices where buildings[index].productionQueue.isEmpty {
            changed = queueContinuousUnitIfPossible(in: index) || changed
        }
        for i in buildings.indices where buildingIsComplete(i) && !buildings[i].productionQueue.isEmpty {
            buildings[i].productionTimer -= dt
            if buildings[i].productionTimer > 0 { continue }
            let kind = buildings[i].productionQueue[0]
            if spawnUnit(kind: kind, from: i) {
                buildings[i].productionQueue.removeFirst()
                changed = true
                if let next = buildings[i].productionQueue.first {
                    buildings[i].productionTimer += unitBuildTime(next, in: i)
                } else {
                    buildings[i].productionTimer = 0
                }
                changed = queueContinuousUnitIfPossible(in: i) || changed
            } else {
                buildings[i].productionTimer = 0.5
            }
        }
        if changed {
            rebuildFlows()
            unitSummary?.needsDisplay = true
            minimap?.needsDisplay = true
        }
        return changed
    }
    func updatePathBuffer() {
        pathVertices.removeAll(keepingCapacity: true)
        var previewedUnits = 0
        for index in liveUnitIndices {
            let unit = units[index]
            guard !unit.enemy && unit.health > 0 && unit.selected && unit.goal >= 0 else { continue }
            guard previewedUnits < Renderer.maxPathPreviewUnits else { break }
            previewedUnits += 1
            let color = pathColor(for: unit)
            // `path` is the cooperative plan reserved for this unit. Do not extend it
            // with the shared formation flow: that flow can choose another unit's slot.
            let points = [unit.position] + unit.path
            guard points.count > 1 else { continue }
            for i in 0..<(points.count - 1) {
                pathVertices.append(Vertex(points[i].x, 0.06, points[i].z, color))
                pathVertices.append(Vertex(points[i + 1].x, 0.06, points[i + 1].z, color))
            }
        }
        pathVertexCount = pathVertices.count
    }
    func uploadPathBuffer() {
        guard !pathVertices.isEmpty else { return }
        let vertexStride = MemoryLayout<Vertex>.stride
        let requiredLength = vertexStride * pathVertices.count
        if pathBuffers[renderBufferIndex] == nil || pathBuffers[renderBufferIndex]!.length < requiredLength {
            let currentCapacity = pathBuffers[renderBufferIndex]?.length ?? 0
            let grownCapacity = max(requiredLength, max(currentCapacity, vertexStride) * 2)
            pathBuffers[renderBufferIndex] = device.makeBuffer(length: grownCapacity)
        }
        guard let pathBuffer = pathBuffers[renderBufferIndex] else {
            pathVertexCount = 0
            return
        }
        pathVertices.withUnsafeBytes {
            pathBuffer.contents().copyMemory(from: $0.baseAddress!, byteCount: requiredLength)
            didModify(pathBuffer, byteCount: requiredLength)
        }
    }
}
