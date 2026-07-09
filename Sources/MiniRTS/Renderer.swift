import AppKit
import MetalKit
import simd

final class Renderer: NSObject, MTKViewDelegate {
    static let terrainHalf: Float = 96
    static let gridSize = 192
    static let cellCount = gridSize * gridSize
    static let cellSize = terrainHalf * 2 / Float(gridSize)
    static let unitGridCellSpan = 8
    static let unitGridSize = (gridSize + unitGridCellSpan - 1) / unitGridCellSpan
    static let unitGridBucketCount = unitGridSize * unitGridSize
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
    static let unitNames = ["Ergastes", "Falangita", "Ossibeles", "Hipparchos"]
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
    static let buildingNames = ["Oikos", "Stratopedon", "Pyrgos"]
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
    static let resourceNames = ["grano", "legname", "pietra", "argento"]
    static let factionProfiles = [
        FactionProfile(
            name: "Seleucidi",
            subtitle: "Siria e Mesopotamia",
            summary: "Regno vasto: falange, coloni militari e cavalleria pesante.",
            unitNames: ["Katoikos", "Argyraspide", "Elepoli", "Hetairoi"],
            banner: SIMD4<Float>(0.58, 0.34, 0.92, 1),
            darkBanner: SIMD4<Float>(0.22, 0.14, 0.38, 1)
        ),
        FactionProfile(
            name: "Tolemaici",
            subtitle: "Egitto lagide",
            summary: "Ricchezza del Nilo: fanterie miste, tecnici d'assedio e guardia reale.",
            unitNames: ["Machimos", "Kleroucho", "Catapulta", "Agema"],
            banner: SIMD4<Float>(0.16, 0.56, 0.92, 1),
            darkBanner: SIMD4<Float>(0.07, 0.20, 0.36, 1)
        ),
        FactionProfile(
            name: "Macedoni",
            subtitle: "Antigonidi",
            summary: "Cuore della falange: sarisse compatte e comando aggressivo.",
            unitNames: ["Georgos", "Pezhetairos", "Ossibeles", "Hypaspist"],
            banner: SIMD4<Float>(0.86, 0.22, 0.18, 1),
            darkBanner: SIMD4<Float>(0.34, 0.08, 0.07, 1)
        ),
        FactionProfile(
            name: "Pergamo",
            subtitle: "Asia minore",
            summary: "Piccolo regno ricco: truppe flessibili, torri e mercenari.",
            unitNames: ["Kleros", "Thureophoros", "Ballista", "Galata"],
            banner: SIMD4<Float>(0.18, 0.68, 0.34, 1),
            darkBanner: SIMD4<Float>(0.07, 0.26, 0.14, 1)
        )
    ]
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
    static let commandNames = ["Stop", "Tieni", "Attacca", "Pattuglia", "Oikos", "Stratopedon", "Pyrgos"]
    static let sightRadius = 11
    static let sightOffsets: [(dx: Int, dz: Int)] = {
        var offsets: [(dx: Int, dz: Int)] = []
        let r2 = sightRadius * sightRadius
        for dz in -sightRadius...sightRadius {
            for dx in -sightRadius...sightRadius where dx * dx + dz * dz <= r2 {
                offsets.append((dx, dz))
            }
        }
        return offsets
    }()
    static let sightLinearOffsets = sightOffsets.map { $0.dz * gridSize + $0.dx }
    static let planHorizon = 9
    static let maxPlansPerFrame = 32
    static let pathPlanBudgetSeconds = 0.0015
    static let pathRefreshFrames = 12
    static let maxPathPreviewUnits = 24
    static let maxPathPreviewSteps = 120
    static let fogRefreshFrames = 3
    static let labelRefreshFrames = 12
    static let minimapRefreshFrames = 12
    static let fogTextureSize = 96
    static let fogTextureScale = gridSize / fogTextureSize
    static let fogTextureCellCount = fogTextureSize * fogTextureSize
    static let fogSightRadius = (sightRadius + fogTextureScale - 1) / fogTextureScale
    static let fogSightOffsets: [(dx: Int, dz: Int)] = {
        var offsets: [(dx: Int, dz: Int)] = []
        let r2 = fogSightRadius * fogSightRadius
        for dz in -fogSightRadius...fogSightRadius {
            for dx in -fogSightRadius...fogSightRadius where dx * dx + dz * dz <= r2 {
                offsets.append((dx, dz))
            }
        }
        return offsets
    }()
    static let fogSightLinearOffsets = fogSightOffsets.map { $0.dz * fogTextureSize + $0.dx }
    static let minimapTextureSize = 128
    static let minimapDisplaySize = 184
    static let minimapInset = 6
    static let inFlightBuffers = 3
    static let healthBarVerticesPerUnit = 12
    static let carryIndicatorVerticesPerUnit = 12
    static let attackRange: Float = 5.0
    static let attackCooldown: Float = 0.55
    static let friendlyDamage: Float = 0.16
    static let enemyDamage: Float = 0.06
    let playerFactionChoice: Int
    let playerFactionProfile: FactionProfile
    let enemyFactionProfile: FactionProfile
    let device: MTLDevice
    let commandQueue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    let texturedPipeline: MTLRenderPipelineState
    let fogPipeline: MTLRenderPipelineState
    let minimapPipeline: MTLRenderPipelineState
    let depthState: MTLDepthStencilState
    let fogDepthState: MTLDepthStencilState
    let planeBuffer: MTLBuffer
    let terrainTileBuffer: MTLBuffer
    let terrainTileVertexCount: Int
    let terrainTileInstanceBuffers: [MTLBuffer]
    let terrainAtlasTexture: MTLTexture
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
    let fogTexture: MTLTexture
    let minimapTexture: MTLTexture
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
    let unitInstanceBuffers: [[MTLBuffer]]
    let healthBarBuffers: [MTLBuffer]
    let carryIndicatorBuffers: [MTLBuffer]
    let obstacleCells: [Int]
    var buildingCells: [Int]
    let resourceCells: [Int]
    var blockedCells: Set<Int>
    var pathBuffer: MTLBuffer?
    var pathVertexCount = 0
    var shotBuffer: MTLBuffer?
    var shotVertexCount = 0
    var terrainTileInstanceCount = 0
    var buildingInstanceCount = 0
    var resourceInstanceCount = 0
    var terrainHeightInstanceCounts = Array(repeating: 0, count: Renderer.terrainMaxHeight)
    var terrainLowInstanceCount = 0
    var waterInstanceCount = 0
    var mapObstacleInstanceCount = 0
    var healthBarVertexCount = 0
    var carryIndicatorVertexCount = 0
    var terrainBufferDirty = true
    var terrainBufferIndex = 0
    var fogBufferDirty = true
    var minimapTextureDirty = true
    var unitInstanceCounts = Array(repeating: 0, count: Renderer.unitTypeCount)
    var visibleCellMarks = Array(repeating: 0, count: Renderer.fogTextureCellCount)
    var visibleCellStamp = 0
    var fogSourceCells: [Int] = []
    var fogSourceMarks = Array(repeating: 0, count: Renderer.fogTextureCellCount)
    var fogSourceStamp = 0
    var fogExploredCells = Array(repeating: false, count: Renderer.fogTextureCellCount)
    var terrainHeights: [Int]
    var terrainWater: [Bool]
    var terrainObstacles: [Int]
    var terrainHeightInstances = Array(repeating: [Instance](), count: Renderer.terrainMaxHeight)
    var terrainLowInstances: [Instance] = []
    var waterInstances: [Instance] = []
    var mapObstacleInstances: [Instance] = []
    var buildingInstances: [Instance] = []
    var terrainVisualMaterials = Array(repeating: -1, count: Renderer.cellCount)
    var terrainTileInstances: [TexturedInstance] = []
    var fogMask = Array(repeating: UInt8(209), count: Renderer.fogTextureCellCount)
    var minimapPixels = Array(repeating: UInt8(0), count: Renderer.minimapTextureSize * Renderer.minimapTextureSize * 4)
    var unitInstancesByKind = Array(repeating: [Instance](), count: Renderer.unitTypeCount)
    var healthBarVertices: [Vertex] = []
    var carryIndicatorVertices: [Vertex] = []
    var unitGridBuckets = Array(repeating: [Int](), count: Renderer.unitGridBucketCount)
    var liveUnitIndices: [Int] = []
    var friendlyLiveUnitIndices: [Int] = []
    var hostileLiveUnitIndices: [Int] = []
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
    var flowSignatures: [Int: FlowSignature] = [:]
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
    var cameraChangedThisFrame = true
    var keys = Set<String>()
    var fpsStats = FPSStats()
    var profiler = FrameProfiler()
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
    init(view: MTKView, playerFactionChoice: Int = 0) {
        let choice = Renderer.clampedFactionChoice(playerFactionChoice)
        self.playerFactionChoice = choice
        self.playerFactionProfile = Renderer.factionProfiles[choice]
        self.enemyFactionProfile = Renderer.factionProfiles[(choice + 1) % Renderer.factionProfiles.count]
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
        let texturedPipelineDescriptor = MTLRenderPipelineDescriptor()
        texturedPipelineDescriptor.vertexFunction = library.makeFunction(name: "textured_vertex")
        texturedPipelineDescriptor.fragmentFunction = library.makeFunction(name: "textured_fragment")
        texturedPipelineDescriptor.colorAttachments[0].pixelFormat = view.colorPixelFormat
        texturedPipelineDescriptor.depthAttachmentPixelFormat = view.depthStencilPixelFormat
        self.texturedPipeline = try! device.makeRenderPipelineState(descriptor: texturedPipelineDescriptor)
        let fogPipelineDescriptor = MTLRenderPipelineDescriptor()
        fogPipelineDescriptor.vertexFunction = library.makeFunction(name: "fog_vertex")
        fogPipelineDescriptor.fragmentFunction = library.makeFunction(name: "fog_fragment")
        fogPipelineDescriptor.colorAttachments[0].pixelFormat = view.colorPixelFormat
        fogPipelineDescriptor.colorAttachments[0].isBlendingEnabled = true
        fogPipelineDescriptor.colorAttachments[0].rgbBlendOperation = .add
        fogPipelineDescriptor.colorAttachments[0].alphaBlendOperation = .add
        fogPipelineDescriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        fogPipelineDescriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        fogPipelineDescriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
        fogPipelineDescriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        fogPipelineDescriptor.depthAttachmentPixelFormat = view.depthStencilPixelFormat
        self.fogPipeline = try! device.makeRenderPipelineState(descriptor: fogPipelineDescriptor)
        let minimapPipelineDescriptor = MTLRenderPipelineDescriptor()
        minimapPipelineDescriptor.vertexFunction = library.makeFunction(name: "minimap_vertex")
        minimapPipelineDescriptor.fragmentFunction = library.makeFunction(name: "minimap_fragment")
        minimapPipelineDescriptor.colorAttachments[0].pixelFormat = view.colorPixelFormat
        minimapPipelineDescriptor.colorAttachments[0].isBlendingEnabled = true
        minimapPipelineDescriptor.colorAttachments[0].rgbBlendOperation = .add
        minimapPipelineDescriptor.colorAttachments[0].alphaBlendOperation = .add
        minimapPipelineDescriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        minimapPipelineDescriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        minimapPipelineDescriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
        minimapPipelineDescriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        minimapPipelineDescriptor.depthAttachmentPixelFormat = view.depthStencilPixelFormat
        self.minimapPipeline = try! device.makeRenderPipelineState(descriptor: minimapPipelineDescriptor)
        let depthDescriptor = MTLDepthStencilDescriptor()
        depthDescriptor.depthCompareFunction = .lessEqual
        depthDescriptor.isDepthWriteEnabled = true
        self.depthState = device.makeDepthStencilState(descriptor: depthDescriptor)!
        let fogDepthDescriptor = MTLDepthStencilDescriptor()
        fogDepthDescriptor.depthCompareFunction = .always
        fogDepthDescriptor.isDepthWriteEnabled = false
        self.fogDepthState = device.makeDepthStencilState(descriptor: fogDepthDescriptor)!
        let plane = Renderer.makePlane()
        let terrainTileMesh = Renderer.makeTerrainTileMesh()
        let grid = Renderer.makeGrid()
        let terrainHeightMeshes = Renderer.makeTerrainHeightMeshes()
        let terrainLowMesh = Renderer.makeTerrainLowMesh()
        let waterMesh = Renderer.makeWaterMesh()
        let mapObstacleMesh = Renderer.makeMapObstacleMesh()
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
        self.terrainTileVertexCount = terrainTileMesh.count
        self.terrainTileBuffer = device.makeBuffer(bytes: terrainTileMesh, length: MemoryLayout<TexturedVertex>.stride * terrainTileMesh.count)!
        self.terrainTileInstanceBuffers = (0..<Renderer.inFlightBuffers).map { _ in
            device.makeBuffer(length: MemoryLayout<TexturedInstance>.stride * Renderer.cellCount)!
        }
        let textureLoader = MTKTextureLoader(device: device)
        guard let terrainAtlasURL = Renderer.assetURL(name: "diadochi-terrain-atlas", extension: "png", subdirectory: "Assets/Generated/Textures") else {
            fatalError("Missing terrain texture asset")
        }
        self.terrainAtlasTexture = try! textureLoader.newTexture(URL: terrainAtlasURL, options: [.SRGB: false])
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
        let fogTextureDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: Renderer.fogTextureSize, height: Renderer.fogTextureSize, mipmapped: false)
        fogTextureDescriptor.usage = [.shaderRead]
        fogTextureDescriptor.storageMode = .shared
        self.fogTexture = device.makeTexture(descriptor: fogTextureDescriptor)!
        let minimapTextureDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: Renderer.minimapTextureSize, height: Renderer.minimapTextureSize, mipmapped: false)
        minimapTextureDescriptor.usage = [.shaderRead]
        minimapTextureDescriptor.storageMode = .shared
        self.minimapTexture = device.makeTexture(descriptor: minimapTextureDescriptor)!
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
        self.unitInstanceBuffers = (0..<Renderer.unitTypeCount).map { _ in
            (0..<Renderer.inFlightBuffers).map { _ in device.makeBuffer(length: MemoryLayout<Instance>.stride * Renderer.maxUnitCount)! }
        }
        self.healthBarBuffers = (0..<Renderer.inFlightBuffers).map { _ in
            device.makeBuffer(length: MemoryLayout<Vertex>.stride * Renderer.maxUnitCount * Renderer.healthBarVerticesPerUnit)!
        }
        self.carryIndicatorBuffers = (0..<Renderer.inFlightBuffers).map { _ in
            device.makeBuffer(length: MemoryLayout<Vertex>.stride * Renderer.maxUnitCount * Renderer.carryIndicatorVerticesPerUnit)!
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
        terrainTileInstances.reserveCapacity(Renderer.cellCount)
        buildingInstances.reserveCapacity(buildings.count)
        for i in unitInstancesByKind.indices {
            unitInstancesByKind[i].reserveCapacity(Renderer.maxUnitCount / Renderer.unitTypeCount + 32)
        }
        healthBarVertices.reserveCapacity(Renderer.maxUnitCount * Renderer.healthBarVerticesPerUnit)
        carryIndicatorVertices.reserveCapacity(Renderer.maxUnitCount * Renderer.carryIndicatorVerticesPerUnit)
        for i in unitGridBuckets.indices {
            unitGridBuckets[i].reserveCapacity(8)
        }
        liveUnitIndices.reserveCapacity(Renderer.maxUnitCount)
        friendlyLiveUnitIndices.reserveCapacity(Renderer.maxUnitCount)
        hostileLiveUnitIndices.reserveCapacity(Renderer.maxUnitCount / 2)
        fogSourceCells.reserveCapacity(Renderer.maxUnitCount)
        rebuildUnitGrid()
    }

    static func assetURL(name: String, extension ext: String, subdirectory: String) -> URL? {
        Bundle.module.url(forResource: name, withExtension: ext, subdirectory: subdirectory) ??
            Bundle.module.url(forResource: name, withExtension: ext)
    }
}
