import Foundation

public enum GamePathing {
    public static func index(x: Int, z: Int, gridSize: Int) -> Int {
        z * gridSize + x
    }

    public static func cellX(_ cell: Int, gridSize: Int) -> Int {
        cell % gridSize
    }

    public static func cellZ(_ cell: Int, gridSize: Int) -> Int {
        cell / gridSize
    }

    public static func cell(
        for point: SIMD3<Float>,
        gridSize: Int,
        terrainHalf: Float
    ) -> Int {
        let cellSize = terrainHalf * 2 / Float(gridSize)
        let x = min(gridSize - 1, max(0, Int((point.x + terrainHalf) / cellSize)))
        let z = min(gridSize - 1, max(0, Int((point.z + terrainHalf) / cellSize)))
        return index(x: x, z: z, gridSize: gridSize)
    }

    public static func center(
        of cell: Int,
        gridSize: Int,
        terrainHalf: Float
    ) -> SIMD3<Float> {
        let cellSize = terrainHalf * 2 / Float(gridSize)
        let x = -terrainHalf + (Float(cellX(cell, gridSize: gridSize)) + 0.5) * cellSize
        let z = -terrainHalf + (Float(cellZ(cell, gridSize: gridSize)) + 0.5) * cellSize
        return SIMD3<Float>(x, 0, z)
    }

    public static func openNeighbors(
        of cell: Int,
        blocked: Set<Int>,
        gridSize: Int
    ) -> [Int] {
        var result: [Int] = []
        result.reserveCapacity(8)
        appendOpenNeighbors(of: cell, blocked: blocked, gridSize: gridSize, to: &result)
        return result
    }

    public static func appendOpenNeighbors(
        of cell: Int,
        blocked: Set<Int>,
        gridSize: Int,
        to result: inout [Int]
    ) {
        let x = cellX(cell, gridSize: gridSize)
        let z = cellZ(cell, gridSize: gridSize)

        func append(_ x: Int, _ z: Int) {
            let next = index(x: x, z: z, gridSize: gridSize)
            if !blocked.contains(next) { result.append(next) }
        }

        if x > 0 { append(x - 1, z) }
        if x < gridSize - 1 { append(x + 1, z) }
        if z > 0 { append(x, z - 1) }
        if z < gridSize - 1 { append(x, z + 1) }

        for dz in [-1, 1] {
            for dx in [-1, 1] {
                let nextX = x + dx
                let nextZ = z + dz
                guard nextX >= 0, nextX < gridSize, nextZ >= 0, nextZ < gridSize else {
                    continue
                }
                let horizontal = index(x: nextX, z: z, gridSize: gridSize)
                let vertical = index(x: x, z: nextZ, gridSize: gridSize)
                let diagonal = index(x: nextX, z: nextZ, gridSize: gridSize)
                guard !blocked.contains(horizontal),
                      !blocked.contains(vertical),
                      !blocked.contains(diagonal) else { continue }
                result.append(diagonal)
            }
        }
    }

    public static func makeFlow(
        goals: [Int],
        blocked: Set<Int>,
        gridSize: Int
    ) -> [Int] {
        let cellCount = gridSize * gridSize
        var blockedMap = Array(repeating: false, count: cellCount)
        for cell in blocked where cell >= 0 && cell < cellCount {
            blockedMap[cell] = true
        }
        return makeFlow(goals: goals, blockedMap: blockedMap, gridSize: gridSize)
    }

    public static func makeFlow(
        goals: [Int],
        blockedMap: [Bool],
        gridSize: Int
    ) -> [Int] {
        let cellCount = gridSize * gridSize
        precondition(blockedMap.count == cellCount)
        var flow = Array(repeating: Int.max, count: cellCount)
        var queue: [Int] = []
        queue.reserveCapacity(cellCount)
        var head = 0

        for goal in goals.sorted() where goal >= 0 && goal < cellCount && !blockedMap[goal] {
            guard flow[goal] == Int.max else { continue }
            flow[goal] = 0
            queue.append(goal)
        }

        while head < queue.count {
            let current = queue[head]
            head += 1
            let x = cellX(current, gridSize: gridSize)
            let z = cellZ(current, gridSize: gridSize)
            let nextCost = flow[current] + 1

            func visit(_ next: Int) {
                guard !blockedMap[next], flow[next] == Int.max else { return }
                flow[next] = nextCost
                queue.append(next)
            }

            let left = current - 1
            let right = current + 1
            let down = current - gridSize
            let up = current + gridSize
            if x > 0 { visit(left) }
            if x < gridSize - 1 { visit(right) }
            if z > 0 { visit(down) }
            if z < gridSize - 1 { visit(up) }
            if x > 0 && z > 0 && !blockedMap[left] && !blockedMap[down] { visit(down - 1) }
            if x < gridSize - 1 && z > 0 && !blockedMap[right] && !blockedMap[down] { visit(down + 1) }
            if x > 0 && z < gridSize - 1 && !blockedMap[left] && !blockedMap[up] { visit(up - 1) }
            if x < gridSize - 1 && z < gridSize - 1 && !blockedMap[right] && !blockedMap[up] { visit(up + 1) }
        }
        return flow
    }

    public static func nearestFreeCell(
        to requestedCell: Int,
        blocked: Set<Int>,
        reserved: Set<Int> = [],
        gridSize: Int
    ) -> Int? {
        let cellCount = gridSize * gridSize
        guard requestedCell >= 0, requestedCell < cellCount else { return nil }
        var queue = [requestedCell]
        var seen: Set<Int> = [requestedCell]
        var head = 0

        while head < queue.count {
            let cell = queue[head]
            head += 1
            if !blocked.contains(cell), !reserved.contains(cell) { return cell }
            for next in allNeighbors(of: cell, gridSize: gridSize) where seen.insert(next).inserted {
                queue.append(next)
            }
        }
        return nil
    }

    public static func formationGoals(
        count: Int,
        around target: SIMD3<Float>,
        blocked: Set<Int>,
        reserved: inout Set<Int>,
        gridSize: Int,
        terrainHalf: Float
    ) -> [Int] {
        guard count > 0 else { return [] }
        let columns = max(1, Int(ceil(sqrt(Float(count)))))
        let rows = Int(ceil(Float(count) / Float(columns)))
        let cellSize = terrainHalf * 2 / Float(gridSize)
        let targetCell = cell(for: target, gridSize: gridSize, terrainHalf: terrainHalf)
        let centerPoint = center(of: targetCell, gridSize: gridSize, terrainHalf: terrainHalf)
        var slots: [(point: SIMD3<Float>, score: Int, row: Int, column: Int)] = []

        for row in 0..<rows {
            for column in 0..<columns {
                let x = column * 2 - columns + 1
                let z = row * 2 - rows + 1
                let point = centerPoint + SIMD3<Float>(Float(x) * 0.5 * cellSize, 0, Float(z) * 0.5 * cellSize)
                slots.append((point, x * x + z * z, row, column))
            }
        }
        slots.sort {
            if $0.score != $1.score { return $0.score < $1.score }
            if $0.row != $1.row { return $0.row < $1.row }
            return $0.column < $1.column
        }

        var goals: [Int] = []
        goals.reserveCapacity(count)
        for slot in slots.prefix(count) {
            let requested = cell(for: slot.point, gridSize: gridSize, terrainHalf: terrainHalf)
            if let goal = nearestFreeCell(
                to: requested,
                blocked: blocked,
                reserved: reserved,
                gridSize: gridSize
            ) {
                goals.append(goal)
                reserved.insert(goal)
            }
        }
        return goals
    }

    public static func nextFlowCell(
        from cell: Int,
        goal: Int,
        flow: [Int],
        blocked: Set<Int>,
        reserved: Set<Int>,
        avoid: Int = -1,
        gridSize: Int
    ) -> Int? {
        guard cell >= 0, cell < flow.count else { return nil }
        var candidates = openNeighbors(of: cell, blocked: blocked, gridSize: gridSize)
        let currentCost = flow[cell]
        candidates.removeAll {
            reserved.contains($0) || $0 == avoid || flow[$0] == Int.max
                || (currentCost != Int.max && flow[$0] >= currentCost)
        }
        return candidates.min {
            if flow[$0] != flow[$1] { return flow[$0] < flow[$1] }
            let leftDistance = manhattanDistance($0, goal, gridSize: gridSize)
            let rightDistance = manhattanDistance($1, goal, gridSize: gridSize)
            if leftDistance != rightDistance { return leftDistance < rightDistance }
            return $0 < $1
        }
    }

    public static func lineCells(from start: Int, to end: Int, gridSize: Int) -> [Int] {
        var x = cellX(start, gridSize: gridSize)
        var z = cellZ(start, gridSize: gridSize)
        let endX = cellX(end, gridSize: gridSize)
        let endZ = cellZ(end, gridSize: gridSize)
        let deltaX = abs(endX - x)
        let deltaZ = abs(endZ - z)
        let stepX = x < endX ? 1 : -1
        let stepZ = z < endZ ? 1 : -1
        var error = deltaX - deltaZ
        var cells: [Int] = []

        while true {
            cells.append(index(x: x, z: z, gridSize: gridSize))
            if x == endX, z == endZ { break }
            let twiceError = error * 2
            if twiceError > -deltaZ {
                error -= deltaZ
                x += stepX
            }
            if twiceError < deltaX {
                error += deltaX
                z += stepZ
            }
        }
        return cells
    }

    private static func allNeighbors(of cell: Int, gridSize: Int) -> [Int] {
        let x = cellX(cell, gridSize: gridSize)
        let z = cellZ(cell, gridSize: gridSize)
        var result: [Int] = []
        result.reserveCapacity(8)
        for dz in -1...1 {
            for dx in -1...1 where dx != 0 || dz != 0 {
                let nextX = x + dx
                let nextZ = z + dz
                guard nextX >= 0, nextX < gridSize, nextZ >= 0, nextZ < gridSize else {
                    continue
                }
                result.append(index(x: nextX, z: nextZ, gridSize: gridSize))
            }
        }
        return result
    }

    private static func manhattanDistance(_ lhs: Int, _ rhs: Int, gridSize: Int) -> Int {
        abs(cellX(lhs, gridSize: gridSize) - cellX(rhs, gridSize: gridSize))
            + abs(cellZ(lhs, gridSize: gridSize) - cellZ(rhs, gridSize: gridSize))
    }
}
