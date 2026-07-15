import Foundation

public struct GameWorld: Sendable {
    public var terrainHeights: [Int]
    public var terrainWater: [Bool]
    public var terrainObstacles: [Int]
    public var obstacleCells: [Int]
    public var buildingCells: [Int]
    public var resourceCells: [Int]
    public var blockedCells: Set<Int>
    public var buildings: [GameBuilding]
    public var resources: [GameResourceNode]
    public var units: [GameUnit]

    public init(
        terrainHeights: [Int],
        terrainWater: [Bool],
        terrainObstacles: [Int],
        obstacleCells: [Int],
        buildingCells: [Int],
        resourceCells: [Int],
        blockedCells: Set<Int>,
        buildings: [GameBuilding],
        resources: [GameResourceNode],
        units: [GameUnit]
    ) {
        self.terrainHeights = terrainHeights
        self.terrainWater = terrainWater
        self.terrainObstacles = terrainObstacles
        self.obstacleCells = obstacleCells
        self.buildingCells = buildingCells
        self.resourceCells = resourceCells
        self.blockedCells = blockedCells
        self.buildings = buildings
        self.resources = resources
        self.units = units
    }
}

public enum GameWorldBuilder {
    public static func makeWorld(initialUnitCount: Int = GameRules.defaultUnitCount) -> GameWorld {
        let terrain = makeTerrain()
        let obstacles: [Int] = []
        let buildings = makeBuildings()
        let resources = makeResourceNodes()
        let terrainBlocked = makeTerrainBlockedCells(
            heights: terrain.heights,
            water: terrain.water,
            obstacles: terrain.obstacles
        )
        let buildingCells = makeBuildingCells(buildings)
        let resourceCells = makeResourceCells(resources)
        let blocked = Set(obstacles + terrainBlocked + buildingCells + resourceCells)
        let units = makeUnits(initialUnitCount: initialUnitCount, blocked: blocked)
        return GameWorld(
            terrainHeights: terrain.heights,
            terrainWater: terrain.water,
            terrainObstacles: terrain.obstacles,
            obstacleCells: obstacles,
            buildingCells: buildingCells,
            resourceCells: resourceCells,
            blockedCells: blocked,
            buildings: buildings,
            resources: resources,
            units: units
        )
    }

    public static func index(x: Int, z: Int) -> Int {
        GamePathing.index(x: x, z: z, gridSize: GameRules.gridSize)
    }

    public static func cellX(_ cell: Int) -> Int {
        GamePathing.cellX(cell, gridSize: GameRules.gridSize)
    }

    public static func cellZ(_ cell: Int) -> Int {
        GamePathing.cellZ(cell, gridSize: GameRules.gridSize)
    }

    public static func cellCenter(_ cell: Int) -> SIMD3<Float> {
        GamePathing.center(of: cell, gridSize: GameRules.gridSize, terrainHalf: GameRules.terrainHalf)
    }

    public static func cell(for point: SIMD3<Float>) -> Int {
        GamePathing.cell(for: point, gridSize: GameRules.gridSize, terrainHalf: GameRules.terrainHalf)
    }

    public static func makeTerrain() -> (heights: [Int], water: [Bool], obstacles: [Int]) {
        var heights = Array(repeating: 0, count: GameRules.cellCount)
        var water = Array(repeating: false, count: GameRules.cellCount)
        var obstacles = Array(repeating: 0, count: GameRules.cellCount)
        paintNaturalRiver(heights: &heights, water: &water, obstacles: &obstacles)
        paintNaturalLake(
            x: 42, z: 130, radius: 14, seed: 31,
            heights: &heights, water: &water, obstacles: &obstacles
        )
        paintNaturalLake(
            x: 150, z: 60, radius: 13, seed: 47,
            heights: &heights, water: &water, obstacles: &obstacles
        )
        for mountain in [(30, 130, 13, 3), (50, 170, 15, 4), (160, 50, 15, 4),
                         (140, 170, 13, 3), (100, 110, 15, 5)] {
            paintNaturalMountain(
                x: mountain.0, z: mountain.1, radius: mountain.2, peak: mountain.3,
                heights: &heights, water: water
            )
        }
        for rock in [(50, 90), (70, 50), (130, 140), (160, 120),
                     (120, 70), (80, 160), (170, 80)] {
            let cell = index(x: rock.0, z: rock.1)
            if !water[cell] { obstacles[cell] = 1 }
        }
        carveRiverFord(x: 73, heights: &heights, water: &water, obstacles: &obstacles)
        carveRiverFord(x: 136, heights: &heights, water: &water, obstacles: &obstacles)
        for camp in [(10, 10, 9), (182, 182, 7), (10, 182, 7), (182, 10, 7)] {
            flattenTerrain(
                x: camp.0, z: camp.1, radius: camp.2,
                heights: &heights, water: &water, obstacles: &obstacles
            )
        }
        return (heights, water, obstacles)
    }

    public static func makeTerrainBlockedCells(
        heights: [Int],
        water: [Bool],
        obstacles: [Int]
    ) -> [Int] {
        var cells: [Int] = []
        for cell in 0..<GameRules.cellCount
        where water[cell] || heights[cell] >= GameRules.mountainBlockHeight || obstacles[cell] > 0 {
            cells.append(cell)
        }
        return cells
    }

    public static func makeBuildings() -> [GameBuilding] {
        [
            GameBuilding(position: cellCenter(index(x: 10, z: 10)), kind: 0),
            GameBuilding(position: cellCenter(index(x: 20, z: 12)), kind: 1),
            GameBuilding(position: cellCenter(index(x: 12, z: 20)), kind: 2)
        ]
    }

    public static func makeBuildingCells(_ buildings: [GameBuilding]) -> [Int] {
        buildings.filter { $0.health > 0 }.flatMap {
            buildingFootprintCells(kind: $0.kind, center: cell(for: $0.position), yaw: $0.rotationY)
        }
    }

    public static func buildingFootprintCells(kind: Int, center: Int, yaw: Float) -> [Int] {
        guard kind == GameRules.palisadeKind || kind == GameRules.wallKind else {
            let cells = footprintCells(center: center, footprint: GameRules.buildingFootprint)
            return cells.count == GameRules.buildingFootprint * GameRules.buildingFootprint ? cells : []
        }
        let centerX = cellX(center)
        let centerZ = cellZ(center)
        let cosine = cos(yaw)
        let sine = sin(yaw)
        let offsetX = sine * 0.5
        let offsetZ = -cosine * 0.5
        var cells: [Int] = []
        for dz in -4...4 {
            for dx in -4...4 {
                let relativeX = Float(dx) - offsetX
                let relativeZ = Float(dz) - offsetZ
                let along = cosine * relativeX + sine * relativeZ
                let across = -sine * relativeX + cosine * relativeZ
                guard abs(along) <= 2.5, abs(across) < 1 else { continue }
                let x = centerX + dx
                let z = centerZ + dz
                guard x >= 0, x < GameRules.gridSize, z >= 0, z < GameRules.gridSize else { return [] }
                cells.append(index(x: x, z: z))
            }
        }
        return cells
    }

    public static func footprintCells(center: Int, footprint: Int) -> [Int] {
        var cells: [Int] = []
        let startX = cellX(center) - footprint / 2
        let startZ = cellZ(center) - footprint / 2
        for z in startZ..<(startZ + footprint) {
            for x in startX..<(startX + footprint)
            where x >= 0 && x < GameRules.gridSize && z >= 0 && z < GameRules.gridSize {
                cells.append(index(x: x, z: z))
            }
        }
        return cells
    }

    public static func makeResourceNodes() -> [GameResourceNode] {
        let amount = GameRules.resourceAmount
        return [
            GameResourceNode(position: cellCenter(index(x: 25, z: 20)), amount: amount, kind: GameRules.food, style: GameRules.resourceField),
            GameResourceNode(position: cellCenter(index(x: 168, z: 172)), amount: amount, kind: GameRules.food, style: GameRules.resourceLivestock),
            GameResourceNode(position: cellCenter(index(x: 96, z: 96)), amount: amount, kind: GameRules.food, style: GameRules.resourceOrchard),
            GameResourceNode(position: cellCenter(index(x: 20, z: 40)), amount: amount, kind: GameRules.wood, style: GameRules.resourceForest),
            GameResourceNode(position: cellCenter(index(x: 175, z: 160)), amount: amount, kind: GameRules.stone, style: GameRules.resourceStonePile),
            GameResourceNode(position: cellCenter(index(x: 40, z: 20)), amount: amount, kind: GameRules.gold, style: GameRules.resourceGoldPile),
            GameResourceNode(position: cellCenter(index(x: 42, z: 130)), amount: amount, kind: GameRules.food, style: GameRules.resourceFishShoal),
            GameResourceNode(position: cellCenter(index(x: 150, z: 60)), amount: amount, kind: GameRules.food, style: GameRules.resourceFishShoal),
            GameResourceNode(position: cellCenter(index(x: 52, z: riverCenterZ(52))), amount: amount, kind: GameRules.food, style: GameRules.resourceFishShoal),
            GameResourceNode(position: cellCenter(index(x: 112, z: riverCenterZ(112))), amount: amount, kind: GameRules.food, style: GameRules.resourceFishShoal),
            GameResourceNode(position: cellCenter(index(x: 164, z: riverCenterZ(164))), amount: amount, kind: GameRules.food, style: GameRules.resourceFishShoal)
        ]
    }

    public static func makeResourceCells(_ resources: [GameResourceNode]) -> [Int] {
        var cells: [Int] = []
        for resource in resources where resource.style != GameRules.resourceFishShoal {
            let center = cell(for: resource.position)
            cells += footprintCells(center: center, footprint: GameRules.resourceFootprint)
        }
        return cells
    }

    public static func makeUnits(initialUnitCount: Int, blocked: Set<Int>) -> [GameUnit] {
        var units: [GameUnit] = []
        var occupied: Set<Int> = []
        let requested = min(GameRules.maxUnitCount - GameRules.enemyCount, max(0, initialUnitCount))
        if requested > 0 {
            for z in 2..<34 {
                for x in 2..<34 {
                    let cell = index(x: x, z: z)
                    guard !blocked.contains(cell) else { continue }
                    units.append(GameUnit(position: cellCenter(cell)))
                    occupied.insert(cell)
                    if units.count == requested { break }
                }
                if units.count == requested { break }
            }
        }
        var enemies = 0
        for (factionOffset, camp) in [(182, 182), (10, 182), (182, 10)].enumerated() {
            let faction = GameRules.firstEnemyFaction + factionOffset
            var campCount = 0
            for dz in -2...2 {
                for dx in -2...2 where abs(dx) + abs(dz) <= 3 {
                    let cell = index(x: camp.0 + dx, z: camp.1 + dz)
                    guard !blocked.contains(cell), !occupied.contains(cell) else { continue }
                    units.append(GameUnit(position: cellCenter(cell), enemy: true, faction: faction))
                    occupied.insert(cell)
                    enemies += 1
                    campCount += 1
                    if campCount == GameRules.enemyCount / 3 { break }
                }
                if campCount == GameRules.enemyCount / 3 { break }
            }
        }
        assert(enemies == GameRules.enemyCount)
        return units
    }

    public static func riverCenterZ(_ x: Int) -> Int {
        96 + Int(sin(Float(x) * 0.055) * 12 + sin(Float(x) * 0.17) * 3)
    }

    private static func terrainNoise(x: Int, z: Int, seed: Int) -> Float {
        var value = UInt32(truncatingIfNeeded: x &* 73_856_093 ^ z &* 19_349_663 ^ seed &* 83_492_791)
        value ^= value >> 13
        value &*= 1_274_126_177
        value ^= value >> 16
        return Float(value & 65_535) / 65_535
    }

    private static func paintNaturalRiver(
        heights: inout [Int],
        water: inout [Bool],
        obstacles: inout [Int]
    ) {
        for x in 0..<GameRules.gridSize {
            let center = riverCenterZ(x)
            let width = 2.7 + terrainNoise(x: x / 5, z: 3, seed: 11) * 2.4
            for z in max(0, center - 7)...min(GameRules.gridSize - 1, center + 7) {
                let raggedEdge = (terrainNoise(x: x, z: z, seed: 17) - 0.5) * 1.8
                if Float(abs(z - center)) <= width + raggedEdge {
                    setWater(index(x: x, z: z), heights: &heights, water: &water, obstacles: &obstacles)
                }
            }
        }
    }

    private static func paintNaturalLake(
        x centerX: Int,
        z centerZ: Int,
        radius: Int,
        seed: Int,
        heights: inout [Int],
        water: inout [Bool],
        obstacles: inout [Int]
    ) {
        for z in max(0, centerZ - radius - 2)...min(GameRules.gridSize - 1, centerZ + radius + 2) {
            for x in max(0, centerX - radius - 2)...min(GameRules.gridSize - 1, centerX + radius + 2) {
                let dx = Float(x - centerX)
                let dz = Float(z - centerZ)
                let stretch = 0.88 + terrainNoise(x: x / 3, z: z / 3, seed: seed) * 0.25
                let distance = (dx * dx * 0.82 + dz * dz * 1.12).squareRoot()
                if distance <= Float(radius) * stretch {
                    setWater(index(x: x, z: z), heights: &heights, water: &water, obstacles: &obstacles)
                }
            }
        }
    }

    private static func setWater(
        _ cell: Int,
        heights: inout [Int],
        water: inout [Bool],
        obstacles: inout [Int]
    ) {
        water[cell] = true
        heights[cell] = GameRules.terrainMinHeight
        obstacles[cell] = 0
    }

    private static func paintNaturalMountain(
        x centerX: Int,
        z centerZ: Int,
        radius: Int,
        peak: Int,
        heights: inout [Int],
        water: [Bool]
    ) {
        for z in max(0, centerZ - radius)...min(GameRules.gridSize - 1, centerZ + radius) {
            for x in max(0, centerX - radius)...min(GameRules.gridSize - 1, centerX + radius) {
                let cell = index(x: x, z: z)
                guard !water[cell] else { continue }
                let dx = Float(x - centerX)
                let dz = Float(z - centerZ)
                let distance = (dx * dx + dz * dz).squareRoot() / Float(radius)
                let roughness = (terrainNoise(x: x, z: z, seed: centerX + centerZ) - 0.5) * 0.32
                let strength = 1 - distance + roughness
                guard strength > 0.10 else { continue }
                heights[cell] = max(
                    heights[cell],
                    min(GameRules.terrainMaxHeight, max(1, Int(ceil(Float(peak) * strength))))
                )
            }
        }
    }

    private static func carveRiverFord(
        x centerX: Int,
        heights: inout [Int],
        water: inout [Bool],
        obstacles: inout [Int]
    ) {
        for x in max(0, centerX - 3)...min(GameRules.gridSize - 1, centerX + 3) {
            let centerZ = riverCenterZ(x)
            for z in max(0, centerZ - 7)...min(GameRules.gridSize - 1, centerZ + 7) {
                let cell = index(x: x, z: z)
                water[cell] = false
                heights[cell] = 0
                obstacles[cell] = 0
            }
        }
    }

    private static func flattenTerrain(
        x centerX: Int,
        z centerZ: Int,
        radius: Int,
        heights: inout [Int],
        water: inout [Bool],
        obstacles: inout [Int]
    ) {
        let radiusSquared = radius * radius
        for z in max(0, centerZ - radius)...min(GameRules.gridSize - 1, centerZ + radius) {
            for x in max(0, centerX - radius)...min(GameRules.gridSize - 1, centerX + radius) {
                let dx = x - centerX
                let dz = z - centerZ
                guard dx * dx + dz * dz <= radiusSquared else { continue }
                let cell = index(x: x, z: z)
                heights[cell] = 0
                water[cell] = false
                obstacles[cell] = 0
            }
        }
    }
}
