import AppKit
import MetalKit
import simd

final class Renderer: NSObject, MTKViewDelegate {
    static let terrainHalf: Float = 96
    static let gridSize = 192
    static let cellCount = gridSize * gridSize
    static let cellSize = terrainHalf * 2 / Float(gridSize)
    static let terrainStep: Float = 0.28
    static let terrainMinHeight = -1
    static let terrainMaxHeight = 5
    static let mountainBlockHeight = 1
    static let mapBrushWater = 0
    static let mapBrushRaise = 1
    static let mapBrushLower = 2
    static let mapBrushRock = 3
    static let mapBrushErase = 4
    static let mapBrushNames = ["Acqua", "Alza", "Abbassa", "Rocce", "Gomma"]
    static let unitCount = 480
    static let maxUnitCount = 720
    static let maxBuildingCount = 80
    static let enemyCount = 36
    static let unitTypeCount = 4
    static let workerKind = 0
    static let unitNames = ["Worker", "Fanteria", "Assedio", "Supporto"]
    static let unitBuildTime: [Float] = [1.0, 1.5, 2.2, 1.8]
    static let unitCost = [
        [30, 0, 0, 0],
        [45, 20, 0, 0],
        [20, 70, 35, 10],
        [55, 15, 0, 35]
    ]
    static let maxUnitUpgradeLevel = 3
    static let unitUpgradeBaseCost = [
        [60, 80, 0, 0],
        [80, 60, 0, 0],
        [40, 110, 80, 0],
        [90, 60, 0, 60]
    ]
    static let buildingNames = ["Base", "Caserma", "Torre"]
    static let buildingProduces = [[0], [1, 2], [3]]
    static let productionQueueLimit = 5
    static let buildingCapacity = [8, 6, 4]
    static let buildingHitPoints: [Float] = [1200, 900, 700]
    static let buildingDefense = [4, 3, 5]
    static let buildingBaseAttack = [0, 0, 2]
    static let buildingCost = [
        [80, 160, 80, 40],
        [0, 120, 40, 0],
        [0, 80, 80, 20]
    ]
    static let startingPopulationCap = 200
    static let populationUpgradeAmount = 50
    static let maxBuildingLevel = 5
    static let buildingUpgradeBaseCost = [
        [80, 120, 80, 40],
        [0, 140, 80, 40],
        [0, 100, 140, 60]
    ]
    static let buildingAttackRange: Float = 9
    static let buildingAttackCooldown: Float = 0.75
    static let buildingDamagePerPoint: Float = 0.035
    static let buildingFootprint = 5
    static let buildingHalf: Float = 2.2
    static let buildingHeight: Float = 3.2
    static let resourceFootprint = 3
    static let resourceHalf: Float = 1.55
    static let resourceAmount = 420
    static let resourceTypeCount = 4
    static let food = 0
    static let wood = 1
    static let stone = 2
    static let gold = 3
    static let resourceStyleCount = 6
    static let resourceField = 0
    static let resourceForest = 1
    static let resourceStonePile = 2
    static let resourceGoldPile = 3
    static let resourceLivestock = 4
    static let resourceOrchard = 5
    static let resourceNames = ["food", "wood", "stone", "gold"]
    static let playerFaction = 0
    static let firstEnemyFaction = 1
    static let enemyStartingPopulationCap = 80
    static let enemyStartingResources = [260, 320, 180, 90]
    static let workerCapacity = 10
    static let harvestSeconds: Float = 0.7
    static let commandStop = 0
    static let commandHold = 1
    static let commandAttackMove = 2
    static let commandPatrol = 3
    static let commandBuildBase = 4
    static let commandBuildBarracks = 5
    static let commandBuildTower = 6
    static let commandCount = 7
    static let commandNames = ["Stop", "Hold", "Attack", "Patrol", "Base", "Caserma", "Torre"]
    static let sightRadius = 11
    static let planHorizon = 9
    static let maxPlansPerFrame = 240
    static let pathRefreshFrames = 12
    static let inFlightBuffers = 3
    static let healthBarVerticesPerUnit = 12
    static let attackRange: Float = 5.0
    static let attackCooldown: Float = 0.55
    static let friendlyDamage: Float = 0.16
    static let enemyDamage: Float = 0.06
    let device: MTLDevice
    let commandQueue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    let depthState: MTLDepthStencilState
    let fogDepthState: MTLDepthStencilState
    let planeBuffer: MTLBuffer
    let gridBuffer: MTLBuffer
    let gridVertexCount: Int
    let terrainHeightBuffers: [MTLBuffer]
    let terrainHeightVertexCounts: [Int]
    let terrainLowBuffer: MTLBuffer
    let terrainLowVertexCount: Int
    let waterBuffer: MTLBuffer
    let waterVertexCount: Int
    let mapObstacleBuffer: MTLBuffer
    let mapObstacleVertexCount: Int
    let fogCellBuffer: MTLBuffer
    let unitBuffers: [MTLBuffer]
    let unitVertexCounts: [Int]
    let buildingBuffers: [MTLBuffer]
    let buildingVertexCounts: [Int]
    let resourceBuffers: [MTLBuffer]
    let resourceVertexCounts: [Int]
    let obstacleCubeBuffer: MTLBuffer
    let zeroInstanceBuffer: MTLBuffer
    let obstacleInstanceBuffer: MTLBuffer
    let buildingInstanceBuffers: [MTLBuffer]
    let terrainHeightInstanceBuffers: [[MTLBuffer]]
    let terrainLowInstanceBuffers: [MTLBuffer]
    let waterInstanceBuffers: [MTLBuffer]
    let mapObstacleInstanceBuffers: [MTLBuffer]
    let fogInstanceBuffers: [MTLBuffer]
    let unitInstanceBuffers: [[MTLBuffer]]
    let healthBarBuffers: [MTLBuffer]
    let obstacleCells: [Int]
    var buildingCells: [Int]
    let resourceCells: [Int]
    var blockedCells: Set<Int>
    var pathBuffer: MTLBuffer?
    var pathVertexCount = 0
    var shotBuffer: MTLBuffer?
    var shotVertexCount = 0
    var buildingInstanceCount = 0
    var resourceInstanceCount = 0
    var terrainHeightInstanceCounts = Array(repeating: 0, count: Renderer.terrainMaxHeight)
    var terrainLowInstanceCount = 0
    var waterInstanceCount = 0
    var mapObstacleInstanceCount = 0
    var fogInstanceCount = 0
    var healthBarVertexCount = 0
    var unitInstanceCounts = Array(repeating: 0, count: Renderer.unitTypeCount)
    var visibleCells = Array(repeating: false, count: Renderer.cellCount)
    var terrainHeights: [Int]
    var terrainWater: [Bool]
    var terrainObstacles: [Int]
    var terrainHeightInstances = Array(repeating: [Instance](), count: Renderer.terrainMaxHeight)
    var terrainLowInstances: [Instance] = []
    var waterInstances: [Instance] = []
    var mapObstacleInstances: [Instance] = []
    var buildingInstances: [Instance] = []
    var fogInstances: [Instance] = []
    var unitInstancesByKind = Array(repeating: [Instance](), count: Renderer.unitTypeCount)
    var healthBarVertices: [Vertex] = []
    var buildings: [Building]
    var resourceNodes: [ResourceNode]
    var resourceStock = Array(repeating: 0, count: Renderer.resourceTypeCount)
    var factionTeams = [0, 1]
    var factionResourceStock = [
        Array(repeating: 0, count: Renderer.resourceTypeCount),
        Renderer.enemyStartingResources
    ]
    var factionPopulationCaps = [Renderer.startingPopulationCap, Renderer.enemyStartingPopulationCap]
    var factionBuildTimers: [Float] = [0, 2.5]
    var unitUpgradeLevels = Array(repeating: 1, count: Renderer.unitTypeCount)
    var populationCap = Renderer.startingPopulationCap
    var units: [Unit]
    var flows: [Int: [Int]] = [:]
    var nextOrder = 1
    var pendingCommand = -1
    var buildPreviewCell = -1
    var buildPreviewKind = -1
    var buildPreviewValid = false
    var frameIndex = 0
    var mapEditorEnabled = false
    var mapBrush = Renderer.mapBrushWater
    var mapBrushRadius = 2
    var cameraCenter = SIMD3<Float>(0, 0, 0)
    var cameraYaw: Float = 0
    var cameraHeight: Float = 44
    var keys = Set<String>()
    var fpsStats = FPSStats()
    var enemyAIEnabled = true
    var enemyAI = EnemyAIState()
    var matchLogger: MatchLogger?
    var multiplayer: MultiplayerSession?
    var multiplayerSnapshotTimer: Float = 0
    var matchFinished = false
    var exploredCells = Array(repeating: false, count: Renderer.cellCount)
    var exploredCellCount = 0
    var lastLoggedExploredPercent = -1
    var onMatchFinished: ((MatchSummary) -> Void)?
    weak var fpsGraph: FPSGraphView?
    weak var unitSummary: UnitSummaryView?
    weak var resourceBar: ResourceBarView?
    weak var minimap: MiniMapView?
    weak var worldLabels: WorldLabelView?
    init(view: MTKView) {
        guard let device = view.device,
              let queue = device.makeCommandQueue() else {
            fatalError("Metal is not available")
        }
        self.device = device
        self.commandQueue = queue
        let shaderURL = Bundle.module.url(forResource: "Shaders", withExtension: "metal")!
        let shaderSource = try! String(contentsOf: shaderURL)
        let library = try! device.makeLibrary(source: shaderSource, options: nil)
        let pipelineDescriptor = MTLRenderPipelineDescriptor()
        pipelineDescriptor.vertexFunction = library.makeFunction(name: "vertex_main")
        pipelineDescriptor.fragmentFunction = library.makeFunction(name: "fragment_main")
        pipelineDescriptor.colorAttachments[0].pixelFormat = view.colorPixelFormat
        pipelineDescriptor.colorAttachments[0].isBlendingEnabled = true
        pipelineDescriptor.colorAttachments[0].rgbBlendOperation = .add
        pipelineDescriptor.colorAttachments[0].alphaBlendOperation = .add
        pipelineDescriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        pipelineDescriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        pipelineDescriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
        pipelineDescriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        pipelineDescriptor.depthAttachmentPixelFormat = view.depthStencilPixelFormat
        self.pipeline = try! device.makeRenderPipelineState(descriptor: pipelineDescriptor)
        let depthDescriptor = MTLDepthStencilDescriptor()
        depthDescriptor.depthCompareFunction = .lessEqual
        depthDescriptor.isDepthWriteEnabled = true
        self.depthState = device.makeDepthStencilState(descriptor: depthDescriptor)!
        let fogDepthDescriptor = MTLDepthStencilDescriptor()
        fogDepthDescriptor.depthCompareFunction = .always
        fogDepthDescriptor.isDepthWriteEnabled = false
        self.fogDepthState = device.makeDepthStencilState(descriptor: fogDepthDescriptor)!
        let plane = Renderer.makePlane()
        let grid = Renderer.makeGrid()
        let terrainHeightMeshes = Renderer.makeTerrainHeightMeshes()
        let terrainLowMesh = Renderer.makeTerrainLowMesh()
        let waterMesh = Renderer.makeWaterMesh()
        let mapObstacleMesh = Renderer.makeMapObstacleMesh()
        let fogCell = Renderer.makeFogCell()
        let unitMeshes = Renderer.makeUnitMeshes()
        let buildingMeshes = Renderer.makeBuildingMeshes()
        let resourceMeshes = Renderer.makeResourceMeshes()
        let obstacleCube = Renderer.makeObstacleCube()
        let buildings = Renderer.makeBuildings()
        let buildingCells = Renderer.makeBuildingCells(buildings)
        let resources = Renderer.makeResourceNodes()
        let resourceCells = Renderer.makeResourceCells(resources)
        let obstacles = Renderer.makeObstacleCells()
        let terrain = Renderer.makeTerrain()
        let terrainBlocked = Renderer.makeTerrainBlockedCells(heights: terrain.heights, water: terrain.water, obstacles: terrain.obstacles)
        let blockedCells = Set(obstacles + buildingCells + resourceCells + terrainBlocked)
        let units = Renderer.makeUnits(blocked: blockedCells)
        let zeroOffset = [Instance(offset: SIMD4<Float>(0, 0, 0, 0), tint: SIMD4<Float>(1, 1, 1, 1))]
        let obstacleOffsets = obstacles.isEmpty ? zeroOffset : obstacles.map { cell -> Instance in
            let center = Renderer.cellCenter(cell)
            return Instance(offset: SIMD4<Float>(center.x, center.y, center.z, 0), tint: SIMD4<Float>(1, 1, 1, 1))
        }
        self.planeBuffer = device.makeBuffer(bytes: plane, length: MemoryLayout<Vertex>.stride * plane.count)!
        self.gridVertexCount = grid.count
        self.gridBuffer = device.makeBuffer(bytes: grid, length: MemoryLayout<Vertex>.stride * grid.count)!
        self.terrainHeightBuffers = terrainHeightMeshes.map { device.makeBuffer(bytes: $0, length: MemoryLayout<Vertex>.stride * $0.count)! }
        self.terrainHeightVertexCounts = terrainHeightMeshes.map(\.count)
        self.terrainLowBuffer = device.makeBuffer(bytes: terrainLowMesh, length: MemoryLayout<Vertex>.stride * terrainLowMesh.count)!
        self.terrainLowVertexCount = terrainLowMesh.count
        self.waterBuffer = device.makeBuffer(bytes: waterMesh, length: MemoryLayout<Vertex>.stride * waterMesh.count)!
        self.waterVertexCount = waterMesh.count
        self.mapObstacleBuffer = device.makeBuffer(bytes: mapObstacleMesh, length: MemoryLayout<Vertex>.stride * mapObstacleMesh.count)!
        self.mapObstacleVertexCount = mapObstacleMesh.count
        self.fogCellBuffer = device.makeBuffer(bytes: fogCell, length: MemoryLayout<Vertex>.stride * fogCell.count)!
        self.unitBuffers = unitMeshes.map { device.makeBuffer(bytes: $0, length: MemoryLayout<Vertex>.stride * $0.count)! }
        self.unitVertexCounts = unitMeshes.map(\.count)
        self.buildingBuffers = buildingMeshes.map { device.makeBuffer(bytes: $0, length: MemoryLayout<Vertex>.stride * $0.count)! }
        self.buildingVertexCounts = buildingMeshes.map(\.count)
        self.resourceBuffers = resourceMeshes.map { device.makeBuffer(bytes: $0, length: MemoryLayout<Vertex>.stride * $0.count)! }
        self.resourceVertexCounts = resourceMeshes.map(\.count)
        self.obstacleCubeBuffer = device.makeBuffer(bytes: obstacleCube, length: MemoryLayout<Vertex>.stride * obstacleCube.count)!
        self.zeroInstanceBuffer = device.makeBuffer(bytes: zeroOffset, length: MemoryLayout<Instance>.stride)!
        self.obstacleInstanceBuffer = device.makeBuffer(bytes: obstacleOffsets, length: MemoryLayout<Instance>.stride * obstacleOffsets.count)!
        self.buildingInstanceBuffers = (0..<Renderer.inFlightBuffers).map { _ in device.makeBuffer(length: MemoryLayout<Instance>.stride * Renderer.maxBuildingCount)! }
        self.terrainHeightInstanceBuffers = (0..<Renderer.terrainMaxHeight).map { _ in
            (0..<Renderer.inFlightBuffers).map { _ in device.makeBuffer(length: MemoryLayout<Instance>.stride * Renderer.cellCount)! }
        }
        self.terrainLowInstanceBuffers = (0..<Renderer.inFlightBuffers).map { _ in device.makeBuffer(length: MemoryLayout<Instance>.stride * Renderer.cellCount)! }
        self.waterInstanceBuffers = (0..<Renderer.inFlightBuffers).map { _ in device.makeBuffer(length: MemoryLayout<Instance>.stride * Renderer.cellCount)! }
        self.mapObstacleInstanceBuffers = (0..<Renderer.inFlightBuffers).map { _ in device.makeBuffer(length: MemoryLayout<Instance>.stride * Renderer.cellCount)! }
        self.fogInstanceBuffers = (0..<Renderer.inFlightBuffers).map { _ in device.makeBuffer(length: MemoryLayout<Instance>.stride * Renderer.cellCount)! }
        self.unitInstanceBuffers = (0..<Renderer.unitTypeCount).map { _ in
            (0..<Renderer.inFlightBuffers).map { _ in device.makeBuffer(length: MemoryLayout<Instance>.stride * Renderer.maxUnitCount)! }
        }
        self.healthBarBuffers = (0..<Renderer.inFlightBuffers).map { _ in
            device.makeBuffer(length: MemoryLayout<Vertex>.stride * Renderer.maxUnitCount * Renderer.healthBarVerticesPerUnit)!
        }
        self.obstacleCells = obstacles
        self.buildingCells = buildingCells
        self.resourceCells = resourceCells
        self.blockedCells = blockedCells
        self.terrainHeights = terrain.heights
        self.terrainWater = terrain.water
        self.terrainObstacles = terrain.obstacles
        self.buildings = buildings
        self.resourceNodes = resources
        self.units = units
        self.populationCap = max(Renderer.startingPopulationCap, units.filter { $0.faction == Renderer.playerFaction && $0.health > 0 }.count + 20)
        self.factionPopulationCaps[Renderer.playerFaction] = self.populationCap
        super.init()
        for i in terrainHeightInstances.indices {
            terrainHeightInstances[i].reserveCapacity(Renderer.cellCount / 8)
        }
        terrainLowInstances.reserveCapacity(Renderer.cellCount / 16)
        waterInstances.reserveCapacity(Renderer.cellCount / 16)
        mapObstacleInstances.reserveCapacity(Renderer.cellCount / 32)
        buildingInstances.reserveCapacity(buildings.count)
        fogInstances.reserveCapacity(Renderer.cellCount)
        for i in unitInstancesByKind.indices {
            unitInstancesByKind[i].reserveCapacity(Renderer.maxUnitCount / Renderer.unitTypeCount + 32)
        }
        healthBarVertices.reserveCapacity(Renderer.maxUnitCount * Renderer.healthBarVerticesPerUnit)
    }
}
