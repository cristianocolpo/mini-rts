import AppKit
import MetalKit
import MiniRTSCore
import simd

struct MinimapMarker {
    var position: SIMD2<UInt32>
    var packedColor: UInt32
    var shapeAndRadius: UInt32
}

struct FlowGPUJob {
    var goalOffset: UInt32
    var goalCount: UInt32
    var flowOffset: UInt32
    var frontierOffset: UInt32
}

struct FlowRequest {
    var goals: [Int]
    var signature: FlowSignature
}

final class FlowGPUBatch {
    let orders: [Int]
    let requests: [FlowRequest]
    let blockedMap: [Bool]
    let outputBuffer: MTLBuffer

    init(orders: [Int], requests: [FlowRequest], blockedMap: [Bool], outputBuffer: MTLBuffer) {
        self.orders = orders
        self.requests = requests
        self.blockedMap = blockedMap
        self.outputBuffer = outputBuffer
    }
}

final class Renderer: NSObject, MTKViewDelegate {
    static let terrainHalf: Float = 96
    static let gridSize = 192
    static let cellCount = gridSize * gridSize
    static let cellSize = terrainHalf * 2 / Float(gridSize)
    static let unitGridCellSpan = 8
    static let unitGridSize = (gridSize + unitGridCellSpan - 1) / unitGridCellSpan
    static let unitGridBucketCount = unitGridSize * unitGridSize
    static let terrainHeightScale: Float = 0.42
    static let terrainVertexGridSize = gridSize + 1
    static let terrainVertexCount = terrainVertexGridSize * terrainVertexGridSize
    static let shadowMapSize = 2048
    static let reflectionSize = 512
    static let terrainMinHeight = -1
    static let terrainMaxHeight = 5
    static let mountainBlockHeight = 1
    static let mapBrushWater = 0
    static let mapBrushRaise = 1
    static let mapBrushLower = 2
    static let mapBrushRock = 3
    static let mapBrushErase = 4
    static let mapBrushResourceStart = 5
    static let mapBrushResourceField = 5
    static let mapBrushResourceForest = 6
    static let mapBrushResourceStone = 7
    static let mapBrushResourceGold = 8
    static let mapBrushResourceLivestock = 9
    static let mapBrushResourceOrchard = 10
    static let mapBrushResourceFish = 11
    static let mapBrushNames = [
        "Acqua", "Alza", "Abbassa", "Rocce", "Gomma",
        "Campo", "Foresta", "Pietra", "Argento", "Allevamento", "Frutteto", "Pesci"
    ]
    static let unitCount: Int = {
        let arguments = CommandLine.arguments
        return arguments.contains("--stress-test") || arguments.contains("--stress-test-strict") ? 480 : 5
    }()
    static let maxUnitCount = 720
    static let maxBuildingCount = 240
    static let enemyCount = 15
    static let unitTypeCount = 4
    static let unitLODCount = 3
    static let unitLODNearPixels: Float = 110
    static let unitLODFarPixels: Float = 45
    static let unitLODHysteresis: Float = 0.12
    static let unitLODReferenceHeight: Float = 2.2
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
    static let fieldKind = 3
    static let livestockKind = 4
    static let palisadeKind = 5
    static let wallKind = 6
    static let mineKind = 7
    static let depotKind = 8
    static let portKind = 9
    static let schoolKind = 10
    static let marketKind = 11
    static let technologyChordTables = GameRules.technologyChordTables
    static let technologyWatermill = GameRules.technologyWatermill
    static let technologyGlassblowing = GameRules.technologyGlassblowing
    static let technologyCourtPharmacology = GameRules.technologyCourtPharmacology
    static let technologyCelestialCoordinates = GameRules.technologyCelestialCoordinates
    static let technologyPrecisionGears = GameRules.technologyPrecisionGears
    static let technologyAmphoraStamps = GameRules.technologyAmphoraStamps
    static let technologyCrateuasHerbal = GameRules.technologyCrateuasHerbal
    static let technologyAntikythera = GameRules.technologyAntikythera
    static let technologyCalibratedArtillery = GameRules.technologyCalibratedArtillery
    static let technologyPortWarehouses = GameRules.technologyPortWarehouses
    static let technologyMithridaticAntidotes = GameRules.technologyMithridaticAntidotes
    static let technologies = GameRules.technologies
    static let buildingNames = ["Oikos", "Stratopedon", "Pyrgos", "Campo", "Allevamento", "Palizzata", "Mura", "Miniera", "Deposito", "Porto", "Scuola", "Mercato"]
    static let buildingMeshCount = buildingNames.count + 2
    static let buildingProduces = [[0], [1, 2], [3], [], [], [], [], [], [], [], [], []]
    static let productionQueueLimit = 5
    static let buildingCapacity = [8, 6, 4, 0, 0, 0, 0, 0, 4, 4, 0, 2]
    static let buildingHitPoints: [Float] = [1200, 900, 700, 320, 380, 520, 1100, 560, 720, 850, 780, 760]
    static let buildingDefense = [4, 3, 5, 1, 1, 3, 7, 2, 3, 4, 3, 3]
    static let buildingBaseAttack = [0, 0, 2, 0, 0, 0, 0, 0, 0, 1, 0, 0]
    static let buildingCost = [
        [80, 160, 80, 40],
        [0, 120, 40, 0],
        [0, 80, 80, 20],
        [40, 45, 0, 0],
        [55, 70, 0, 0],
        [0, 22, 2, 0],
        [0, 6, 32, 0],
        [0, 90, 45, 0],
        [0, 100, 35, 0],
        [0, 130, 90, 45],
        [0, 140, 80, 100],
        [40, 150, 70, 60]
    ]
    static let startingPopulationCap = 200
    static let populationUpgradeAmount = 50
    static let maxBuildingLevel = 5
    static let buildingUpgradeBaseCost = [
        [80, 120, 80, 40],
        [0, 140, 80, 40],
        [0, 100, 140, 60],
        [60, 70, 0, 0],
        [70, 90, 0, 0],
        [0, 120, 100, 0],
        [0, 80, 140, 20],
        [0, 100, 80, 20],
        [0, 120, 70, 20],
        [0, 140, 100, 60],
        [0, 160, 100, 120],
        [60, 170, 90, 90]
    ]
    static let buildingAttackRange: Float = 9
    static let buildingAttackCooldown: Float = 0.75
    static let buildingDamagePerPoint: Float = 0.035
    static let buildingFootprint = 5
    static let buildingHalf: Float = 2.2
    static let buildingHeight: Float = 3.2
    static let defenseSegmentSpacing: Float = 4
    static let constructionStages = [3, 3, 3, 2, 2, 2, 3, 3, 3, 3, 3, 3]
    static let constructionWorkSeconds: [Float] = [24, 20, 22, 8, 10, 5, 9, 13, 14, 24, 18, 20]
    static let palisadeSegmentMesh = 12
    static let wallSegmentMesh = 13
    static let resourceFootprint = 3
    static let resourceHalf: Float = 1.55
    static let resourceAmount = 420
    static let maxResourceCount = 256
    static let resourceTypeCount = 4
    static let food = 0
    static let wood = 1
    static let stone = 2
    static let gold = 3
    static let resourceStyleCount = 7
    static let resourceField = 0
    static let resourceForest = 1
    static let resourceStonePile = 2
    static let resourceGoldPile = 3
    static let resourceLivestock = 4
    static let resourceOrchard = 5
    static let resourceFishShoal = 6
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
    static let commandCount = 16
    static let commandNames = ["Stop", "Tieni", "Attacca", "Pattuglia", "Oikos", "Stratopedon", "Pyrgos", "Campo", "Allevamento", "Palizzata", "Mura", "Miniera", "Deposito", "Porto", "Scuola", "Mercato"]
    static let sightRadius = 11
    static let technologySightRadius = sightRadius + 3
    static let buildingSightRadius = 18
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
    static let fogTechnologySightRadius = (technologySightRadius + fogTextureScale - 1) / fogTextureScale
    static let fogTechnologySightOffsets: [(dx: Int, dz: Int)] = {
        var offsets: [(dx: Int, dz: Int)] = []
        let r2 = fogTechnologySightRadius * fogTechnologySightRadius
        for dz in -fogTechnologySightRadius...fogTechnologySightRadius {
            for dx in -fogTechnologySightRadius...fogTechnologySightRadius where dx * dx + dz * dz <= r2 {
                offsets.append((dx, dz))
            }
        }
        return offsets
    }()
    static let fogTechnologySightLinearOffsets = fogTechnologySightOffsets.map {
        $0.dz * fogTextureSize + $0.dx
    }
    static let fogBuildingSightRadius = (buildingSightRadius + fogTextureScale - 1) / fogTextureScale
    static let fogBuildingSightOffsets: [(dx: Int, dz: Int)] = {
        var offsets: [(dx: Int, dz: Int)] = []
        let r2 = fogBuildingSightRadius * fogBuildingSightRadius
        for dz in -fogBuildingSightRadius...fogBuildingSightRadius {
            for dx in -fogBuildingSightRadius...fogBuildingSightRadius where dx * dx + dz * dz <= r2 {
                offsets.append((dx, dz))
            }
        }
        return offsets
    }()
    static let fogBuildingSightLinearOffsets = fogBuildingSightOffsets.map { $0.dz * fogTextureSize + $0.dx }
    static let minimapTextureSize = 128
    static let minimapDisplaySize = 184
    static let minimapInset = 6
    static let inFlightBuffers = 3
    static let healthBarVerticesPerUnit = 12
    static let carryIndicatorVerticesPerUnit = 12
    static let attackRange: Float = 5.0
    static let attackCooldown: Float = 0.55
    static let targetAcquireSlices = 4
    static let friendlyDamage: Float = 0.16
    static let enemyDamage: Float = 0.06
    let playerFactionChoice: Int
    let playerFactionProfile: FactionProfile
    let enemyFactionProfile: FactionProfile
    let device: MTLDevice
    let commandQueue: MTLCommandQueue
    let flowCommandQueue: MTLCommandQueue?
    let inFlightSemaphore = DispatchSemaphore(value: Renderer.inFlightBuffers)
    let pipeline: MTLRenderPipelineState
    let terrainPipeline: MTLRenderPipelineState
    let terrainReflectPipeline: MTLRenderPipelineState
    let skyPipeline: MTLRenderPipelineState
    let grassPipeline: MTLRenderPipelineState
    let buildingPipeline: MTLRenderPipelineState
    let buildingPreviewPipeline: MTLRenderPipelineState
    let unitPipeline: MTLRenderPipelineState
    let waterPipeline: MTLRenderPipelineState
    let terrainShadowPipeline: MTLRenderPipelineState
    let buildingShadowPipeline: MTLRenderPipelineState
    let unitShadowPipeline: MTLRenderPipelineState
    let basicShadowPipeline: MTLRenderPipelineState
    let fogPipeline: MTLRenderPipelineState
    let minimapPipeline: MTLRenderPipelineState
    let fogComputePipeline: MTLComputePipelineState
    let minimapComputePipeline: MTLComputePipelineState
    let flowComputePipeline: MTLComputePipelineState
    let guiPipeline: MTLRenderPipelineState
    let depthState: MTLDepthStencilState
    let fogDepthState: MTLDepthStencilState
    let planeBuffer: MTLBuffer
    let terrainVertexBuffers: [MTLBuffer]
    let terrainIndexBuffer: MTLBuffer
    let terrainIndexCount: Int
    let terrainMaterialBuffers: [MTLBuffer]
    let terrainLayerTexture: MTLTexture
    let shadowMapTexture: MTLTexture
    let reflectionTexture: MTLTexture
    let buildingMaterialTexture: MTLTexture
    let buildingNormalTexture: MTLTexture
    let buildingORMTexture: MTLTexture
    let unitMaterialTexture: MTLTexture
    let unitNormalTexture: MTLTexture
    let unitORMTexture: MTLTexture
    let guiAtlasTexture: MTLTexture
    let gridBuffer: MTLBuffer
    let gridVertexCount: Int
    let waterBuffer: MTLBuffer
    let waterVertexCount: Int
    let mapObstacleBuffer: MTLBuffer
    let mapObstacleVertexCount: Int
    let fogTextures: [MTLTexture]
    let minimapTextures: [MTLTexture]
    let fogVisibleBuffers: [MTLBuffer]
    let fogExploredBuffers: [MTLBuffer]
    let minimapTerrainBuffers: [MTLBuffer]
    let minimapMarkerBuffers: [MTLBuffer]
    let unitBuffers: [[MTLBuffer]]
    let unitIndexBuffers: [[MTLBuffer]]
    let unitVertexCounts: [[Int]]
    let unitIndexCounts: [[Int]]
    let unitAnimationClips: [[UnitAnimationClip]]
    let buildingBuffers: [MTLBuffer]
    let buildingIndexBuffers: [MTLBuffer]
    let buildingIndexCounts: [Int]
    let buildingMeshHeights: [Float]
    let resourceBuffers: [MTLBuffer]
    let resourceVertexCounts: [Int]
    let obstacleCubeBuffer: MTLBuffer
    let zeroInstanceBuffer: MTLBuffer
    let obstacleInstanceBuffer: MTLBuffer
    let buildingInstanceBuffers: [[MTLBuffer]]
    let resourceInstanceBuffers: [[MTLBuffer]]
    let waterInstanceBuffers: [MTLBuffer]
    let mapObstacleInstanceBuffers: [MTLBuffer]
    let unitInstanceBuffers: [[MTLBuffer]]
    let healthBarBuffers: [MTLBuffer]
    let carryIndicatorBuffers: [MTLBuffer]
    let guiVertexBuffer: MTLBuffer
    let guiInstanceBuffers: [MTLBuffer]
    let skyDomeBuffer: MTLBuffer
    let skyDomeVertexCount: Int
    let grassBuffer: MTLBuffer
    let grassVertexCount: Int
    let grassInstanceBuffer: MTLBuffer
    let obstacleCells: [Int]
    var buildingCells: [Int]
    var resourceCells: [Int]
    var blockedCells: Set<Int>
    var pathBuffers: [MTLBuffer?] = Array(repeating: nil, count: Renderer.inFlightBuffers)
    var pathVertexCount = 0
    var pathVertices: [Vertex] = []
    var shotBuffers: [MTLBuffer?] = Array(repeating: nil, count: Renderer.inFlightBuffers)
    var shotVertexCount = 0
    var shotVertices: [Vertex] = []
    var renderBufferIndex = 0
    var buildingInstanceCounts = Array(repeating: 0, count: Renderer.buildingMeshCount)
    var resourceInstanceCounts = Array(repeating: 0, count: Renderer.resourceStyleCount)
    var waterInstanceCount = 0
    var mapObstacleInstanceCount = 0
    var grassInstanceCount = 0
    var healthBarVertexCount = 0
    var carryIndicatorVertexCount = 0
    var guiInstanceCount = 0
    var terrainBufferDirty = true
    var terrainBufferIndex = 0
    var fogBufferDirty = true
    var minimapTextureDirty = true
    var unitInstanceCounts = Array(repeating: 0, count: Renderer.unitTypeCount)
    var visibleCellMarks = Array(repeating: UInt32(0), count: Renderer.fogTextureCellCount)
    var visibleCellStamp: UInt32 = 0
    var fogSourceCells: [Int] = []
    var fogBuildingSourceCells: [Int] = []
    var fogSourceMarks = Array(repeating: 0, count: Renderer.fogTextureCellCount)
    var fogSourceStamp = 0
    var fogExploredCells = Array(repeating: false, count: Renderer.fogTextureCellCount)
    var fogExploredGPU = Array(repeating: UInt32(0), count: Renderer.fogTextureCellCount)
    var terrainHeights: [Int]
    var terrainWater: [Bool]
    var terrainObstacles: [Int]
    var terrainVertexHeights: [Float]
    var terrainMaterialCodes = Array(repeating: UInt8(0), count: Renderer.cellCount)
    var terrainVertices = Array(
        repeating: TerrainVertex(position: SIMD4<Float>(0, 0, 0, 1), normal: SIMD4<Float>(0, 1, 0, 0)),
        count: Renderer.terrainVertexCount
    )
    var waterInstances: [Instance] = []
    var mapObstacleInstances: [Instance] = []
    var buildingInstancesByMesh = Array(repeating: [BuildingInstance](), count: Renderer.buildingMeshCount)
    var resourceInstancesByStyle = Array(repeating: [Instance](), count: Renderer.resourceStyleCount)
    var terrainVisualMaterials = Array(repeating: -1, count: Renderer.cellCount)
    var minimapTerrainCells = Array(repeating: UInt32(0), count: Renderer.cellCount)
    var minimapMarkers: [MinimapMarker] = []
    var minimapMarkerCount = 0
    var minimapComputeDirty = Array(repeating: true, count: Renderer.inFlightBuffers)
    var activeUnitLOD = 1
    var unitInstancesByKind = Array(repeating: [UnitInstance](), count: Renderer.unitTypeCount)
    var healthBarVertices: [Vertex] = []
    var carryIndicatorVertices: [Vertex] = []
    var unitGridBuckets = Array(repeating: [Int](), count: Renderer.unitGridBucketCount)
    var friendlyUnitGridBuckets = Array(repeating: [Int](), count: Renderer.unitGridBucketCount)
    var hostileUnitGridBuckets = Array(repeating: [Int](), count: Renderer.unitGridBucketCount)
    var liveUnitIndices: [Int] = []
    var friendlyLiveUnitIndices: [Int] = []
    var hostileLiveUnitIndices: [Int] = []
    var buildings: [Building]
    var continuousProductionKinds: [Int] = []
    var resourceNodes: [ResourceNode]
    var resourceStock = Array(repeating: 0, count: Renderer.resourceTypeCount)
    var factionTeams = [0, 1, 1, 1]
    var factionRelations: [[DiplomaticStatus]] = [
        [.allied, .hostile, .hostile, .hostile],
        [.hostile, .allied, .neutral, .neutral],
        [.hostile, .neutral, .allied, .neutral],
        [.hostile, .neutral, .neutral, .allied]
    ]
    var factionMapKnowledge = Array(repeating: 0, count: MultiplayerProtocol.maxSnapshotFactions)
    var tributeAgreements: [GameTributeAgreement] = []
    var diplomacyMessage = "Scegli un interlocutore e prepara i termini dell'accordo."
    var factionResourceStock = [
        Array(repeating: 0, count: Renderer.resourceTypeCount),
        Renderer.enemyStartingResources
    ]
    var factionPopulationCaps = [Renderer.startingPopulationCap, Renderer.enemyStartingPopulationCap]
    var factionBuildTimers: [Float] = [0, 2.5]
    var unitUpgradeLevels = Array(repeating: 1, count: Renderer.unitTypeCount)
    var researchedTechnologies = Set<Int>()
    var activeTechnology = -1
    var technologyResearchRemaining: Float = 0
    var populationCap = Renderer.startingPopulationCap
    var units: [Unit]
    var flows: [Int: [Int]] = [:]
    var flowSignatures: [Int: FlowSignature] = [:]
    var desiredFlowRequests: [Int: FlowRequest] = [:]
    var desiredFlowBlockedMap = Array(repeating: false, count: Renderer.cellCount)
    var dirtyFlowOrders = Set<Int>()
    var flowBatchInFlight: FlowGPUBatch?
    var completedFlowBatch: (batch: FlowGPUBatch, succeeded: Bool)?
    let flowCompletionLock = NSLock()
    var flowGPUFailed = false
    let verifyGPUFlows = ProcessInfo.processInfo.environment["MINIRTS_VERIFY_GPU_FLOW"] == "1"
    var nextOrder = 1
    var pendingCommand = -1
    var pendingGarrisonBuilding = -1
    var buildingIncomeTimer: Float = 0
    var buildPreviewCell = -1
    var buildPreviewKind = -1
    var buildPreviewValid = false
    var buildPreviewYaw: Float = 0
    var wallPreviewStartCell = -1
    var wallPreviewCells: [Int] = []
    var wallPreviewYaws: [Float] = []
    var wallPreviewValid = false
    var nextConstructionGroup = 1
    var frameIndex = 0
    var renderTime: Float = 0
    var mapEditorEnabled = false
    var editorCursorCell = -1
    var mapBrush = Renderer.mapBrushWater
    var mapBrushRadius = 2
    var cameraCenter = SIMD3<Float>(0, 0, 0)
    var cameraYaw: Float = 0
    var cameraHeight: Float = 44
    var edgePanDirection = SIMD2<Float>(repeating: 0)
    var cameraChangedThisFrame = true
    var keys = Set<String>()
    var fpsStats = FPSStats()
    var profiler = FrameProfiler()
    var enemyAIEnabled = true
    var enemyAI = EnemyAIState()
    var aiDifficulty: AIDifficulty = .medio
    var enemyAttackTimer: Float = 0
    var matchLogger: MatchLogger?
    var multiplayer: MultiplayerSession?
    var sharedSimulation: GameSimulation?
    var multiplayerVisibility = Array(
        repeating: MultiplayerProtocol.visibilityUnseen,
        count: Renderer.cellCount
    )
    var multiplayerKnownResourceAmounts: [Int] = []
    var multiplayerSnapshotTimer: Float = 0
    var matchFinished = false
    var fogOfWarDisabled = false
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
        self.flowCommandQueue = device.makeCommandQueue()
        let shaderURL = GameAssets.bundle.url(forResource: "Shaders", withExtension: "metal")!
        let shaderSource = try! String(contentsOf: shaderURL)
        let library = try! device.makeLibrary(source: shaderSource, options: nil)
        let sampleCount = view.sampleCount
        let pipelineDescriptor = MTLRenderPipelineDescriptor()
        pipelineDescriptor.rasterSampleCount = sampleCount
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
        let terrainPipelineDescriptor = MTLRenderPipelineDescriptor()
        terrainPipelineDescriptor.rasterSampleCount = sampleCount
        terrainPipelineDescriptor.vertexFunction = library.makeFunction(name: "terrain_vertex")
        terrainPipelineDescriptor.fragmentFunction = library.makeFunction(name: "terrain_fragment")
        terrainPipelineDescriptor.colorAttachments[0].pixelFormat = view.colorPixelFormat
        terrainPipelineDescriptor.depthAttachmentPixelFormat = view.depthStencilPixelFormat
        self.terrainPipeline = try! device.makeRenderPipelineState(descriptor: terrainPipelineDescriptor)
        let terrainReflectDescriptor = MTLRenderPipelineDescriptor()
        terrainReflectDescriptor.vertexFunction = library.makeFunction(name: "terrain_vertex")
        terrainReflectDescriptor.fragmentFunction = library.makeFunction(name: "terrain_fragment")
        terrainReflectDescriptor.colorAttachments[0].pixelFormat = .rgba8Unorm
        self.terrainReflectPipeline = try! device.makeRenderPipelineState(descriptor: terrainReflectDescriptor)
        let skyPipelineDescriptor = MTLRenderPipelineDescriptor()
        skyPipelineDescriptor.rasterSampleCount = sampleCount
        skyPipelineDescriptor.vertexFunction = library.makeFunction(name: "sky_vertex")
        skyPipelineDescriptor.fragmentFunction = library.makeFunction(name: "sky_fragment")
        skyPipelineDescriptor.colorAttachments[0].pixelFormat = view.colorPixelFormat
        skyPipelineDescriptor.depthAttachmentPixelFormat = view.depthStencilPixelFormat
        let skyVertexDescriptor = MTLVertexDescriptor()
        skyVertexDescriptor.attributes[0].format = .float4
        skyVertexDescriptor.attributes[0].offset = 0
        skyVertexDescriptor.attributes[0].bufferIndex = 0
        skyVertexDescriptor.layouts[0].stride = MemoryLayout<Vertex>.stride
        skyVertexDescriptor.layouts[0].stepFunction = .perVertex
        skyPipelineDescriptor.vertexDescriptor = skyVertexDescriptor
        self.skyPipeline = try! device.makeRenderPipelineState(descriptor: skyPipelineDescriptor)
        let grassPipelineDescriptor = MTLRenderPipelineDescriptor()
        grassPipelineDescriptor.rasterSampleCount = sampleCount
        grassPipelineDescriptor.vertexFunction = library.makeFunction(name: "grass_vertex")
        grassPipelineDescriptor.fragmentFunction = library.makeFunction(name: "grass_fragment")
        grassPipelineDescriptor.colorAttachments[0].pixelFormat = view.colorPixelFormat
        grassPipelineDescriptor.colorAttachments[0].isBlendingEnabled = true
        grassPipelineDescriptor.colorAttachments[0].sourceAlphaBlendFactor = .sourceAlpha
        grassPipelineDescriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        grassPipelineDescriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        grassPipelineDescriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        grassPipelineDescriptor.depthAttachmentPixelFormat = view.depthStencilPixelFormat
        self.grassPipeline = try! device.makeRenderPipelineState(descriptor: grassPipelineDescriptor)
        let buildingPipelineDescriptor = MTLRenderPipelineDescriptor()
        buildingPipelineDescriptor.rasterSampleCount = sampleCount
        buildingPipelineDescriptor.vertexFunction = library.makeFunction(name: "building_vertex")
        buildingPipelineDescriptor.fragmentFunction = library.makeFunction(name: "building_fragment")
        buildingPipelineDescriptor.colorAttachments[0].pixelFormat = view.colorPixelFormat
        buildingPipelineDescriptor.depthAttachmentPixelFormat = view.depthStencilPixelFormat
        self.buildingPipeline = try! device.makeRenderPipelineState(descriptor: buildingPipelineDescriptor)
        let buildingPreviewPipelineDescriptor = MTLRenderPipelineDescriptor()
        buildingPreviewPipelineDescriptor.rasterSampleCount = sampleCount
        buildingPreviewPipelineDescriptor.vertexFunction = library.makeFunction(name: "building_vertex")
        buildingPreviewPipelineDescriptor.fragmentFunction = library.makeFunction(name: "building_fragment")
        buildingPreviewPipelineDescriptor.colorAttachments[0].pixelFormat = view.colorPixelFormat
        buildingPreviewPipelineDescriptor.colorAttachments[0].isBlendingEnabled = true
        buildingPreviewPipelineDescriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        buildingPreviewPipelineDescriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        buildingPreviewPipelineDescriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
        buildingPreviewPipelineDescriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        buildingPreviewPipelineDescriptor.depthAttachmentPixelFormat = view.depthStencilPixelFormat
        self.buildingPreviewPipeline = try! device.makeRenderPipelineState(descriptor: buildingPreviewPipelineDescriptor)
        let unitPipelineDescriptor = MTLRenderPipelineDescriptor()
        unitPipelineDescriptor.rasterSampleCount = sampleCount
        unitPipelineDescriptor.vertexFunction = library.makeFunction(name: "unit_vertex")
        unitPipelineDescriptor.fragmentFunction = library.makeFunction(name: "unit_fragment")
        unitPipelineDescriptor.colorAttachments[0].pixelFormat = view.colorPixelFormat
        unitPipelineDescriptor.depthAttachmentPixelFormat = view.depthStencilPixelFormat
        self.unitPipeline = try! device.makeRenderPipelineState(descriptor: unitPipelineDescriptor)
        let waterPipelineDescriptor = MTLRenderPipelineDescriptor()
        waterPipelineDescriptor.rasterSampleCount = sampleCount
        waterPipelineDescriptor.vertexFunction = library.makeFunction(name: "water_vertex")
        waterPipelineDescriptor.fragmentFunction = library.makeFunction(name: "water_fragment")
        waterPipelineDescriptor.colorAttachments[0].pixelFormat = view.colorPixelFormat
        waterPipelineDescriptor.colorAttachments[0].isBlendingEnabled = true
        waterPipelineDescriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        waterPipelineDescriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        waterPipelineDescriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
        waterPipelineDescriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        waterPipelineDescriptor.depthAttachmentPixelFormat = view.depthStencilPixelFormat
        self.waterPipeline = try! device.makeRenderPipelineState(descriptor: waterPipelineDescriptor)
        func makeShadowCasterPipeline(vertexFunction: String) -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertexFunction)
            descriptor.fragmentFunction = nil
            descriptor.depthAttachmentPixelFormat = .depth32Float
            return try! device.makeRenderPipelineState(descriptor: descriptor)
        }
        self.terrainShadowPipeline = makeShadowCasterPipeline(vertexFunction: "terrain_vertex")
        self.buildingShadowPipeline = makeShadowCasterPipeline(vertexFunction: "building_vertex")
        self.unitShadowPipeline = makeShadowCasterPipeline(vertexFunction: "unit_vertex")
        self.basicShadowPipeline = makeShadowCasterPipeline(vertexFunction: "vertex_main")
        let fogPipelineDescriptor = MTLRenderPipelineDescriptor()
        fogPipelineDescriptor.rasterSampleCount = sampleCount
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
        minimapPipelineDescriptor.rasterSampleCount = sampleCount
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
        self.fogComputePipeline = try! device.makeComputePipelineState(function: library.makeFunction(name: "fog_compose")!)
        self.minimapComputePipeline = try! device.makeComputePipelineState(function: library.makeFunction(name: "minimap_compose")!)
        self.flowComputePipeline = try! device.makeComputePipelineState(function: library.makeFunction(name: "flow_field_build")!)
        let guiPipelineDescriptor = MTLRenderPipelineDescriptor()
        guiPipelineDescriptor.rasterSampleCount = sampleCount
        guiPipelineDescriptor.vertexFunction = library.makeFunction(name: "gui_vertex")
        guiPipelineDescriptor.fragmentFunction = library.makeFunction(name: "gui_fragment")
        guiPipelineDescriptor.colorAttachments[0].pixelFormat = view.colorPixelFormat
        guiPipelineDescriptor.colorAttachments[0].isBlendingEnabled = true
        guiPipelineDescriptor.colorAttachments[0].rgbBlendOperation = .add
        guiPipelineDescriptor.colorAttachments[0].alphaBlendOperation = .add
        guiPipelineDescriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        guiPipelineDescriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        guiPipelineDescriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
        guiPipelineDescriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        guiPipelineDescriptor.depthAttachmentPixelFormat = view.depthStencilPixelFormat
        self.guiPipeline = try! device.makeRenderPipelineState(descriptor: guiPipelineDescriptor)
        let depthDescriptor = MTLDepthStencilDescriptor()
        depthDescriptor.depthCompareFunction = .lessEqual
        depthDescriptor.isDepthWriteEnabled = true
        self.depthState = device.makeDepthStencilState(descriptor: depthDescriptor)!
        let fogDepthDescriptor = MTLDepthStencilDescriptor()
        fogDepthDescriptor.depthCompareFunction = .always
        fogDepthDescriptor.isDepthWriteEnabled = false
        self.fogDepthState = device.makeDepthStencilState(descriptor: fogDepthDescriptor)!
        let plane = Renderer.makePlane()
        let terrainIndices = Renderer.makeTerrainIndices()
        let grid = Renderer.makeGrid()
        let waterMesh = Renderer.makeWaterMesh()
        let mapObstacleMesh = Renderer.makeMapObstacleMesh()
        let skyDomeVertices = Renderer.makeSkyDome()
        let grassVertices = Renderer.makeGrassMesh()
        let unitMeshAssetsByLOD = (0..<Renderer.unitLODCount).map { Renderer.loadUnitMeshAssets(lod: $0) }
        for lod in 1..<Renderer.unitLODCount {
            for kind in 0..<Renderer.unitTypeCount {
                let base = unitMeshAssetsByLOD[0][kind]
                let asset = unitMeshAssetsByLOD[lod][kind]
                precondition(asset.frameCount == base.frameCount, "Unit LOD frame counts must match")
                precondition(asset.clips.count == base.clips.count, "Unit LOD clip counts must match")
                for (clip, baseClip) in zip(asset.clips, base.clips) {
                    precondition(
                        clip.name == baseClip.name &&
                        clip.firstFrame == baseClip.firstFrame &&
                        clip.frameCount == baseClip.frameCount &&
                        clip.fps == baseClip.fps,
                        "Unit LOD animation clips must match"
                    )
                }
            }
        }
        let buildingMeshes = Renderer.loadBuildingMeshes()
        precondition(buildingMeshes.count == Renderer.buildingMeshCount, "Buildings need primary meshes plus two defensive segments")
        let resourceMeshes = Renderer.makeResourceMeshes()
        precondition(resourceMeshes.count == Renderer.resourceStyleCount, "Every resource style needs one runtime mesh")
        let obstacleCube = Renderer.makeObstacleCube()
        let world = GameWorldBuilder.makeWorld(initialUnitCount: Renderer.unitCount)
        let buildings = world.buildings
        let buildingCells = world.buildingCells
        let resources = world.resources
        let resourceCells = world.resourceCells
        let obstacles = world.obstacleCells
        let terrain = (
            heights: world.terrainHeights,
            water: world.terrainWater,
            obstacles: world.terrainObstacles
        )
        for resource in resources where resource.style == Renderer.resourceFishShoal {
            precondition(terrain.water[Renderer.cellFor(resource.position)], "Fish shoals must start in water")
        }
        let blockedCells = world.blockedCells
        let units = world.units
        let vertexHeights = Renderer.makeTerrainVertexHeights(heights: terrain.heights, water: terrain.water)
        let zeroOffset = [Instance(offset: SIMD4<Float>(0, 0, 0, 0), tint: SIMD4<Float>(1, 1, 1, 1))]
        let obstacleOffsets = obstacles.isEmpty ? zeroOffset : obstacles.map { cell -> Instance in
            let center = Renderer.cellCenter(cell)
            let y = Renderer.sampleVertexHeights(vertexHeights, x: center.x, z: center.z)
            return Instance(offset: SIMD4<Float>(center.x, y, center.z, 0), tint: SIMD4<Float>(1, 1, 1, 1))
        }
        let guiQuad = Renderer.makeGUIQuad()
        guard let staticUploadCommandBuffer = queue.makeCommandBuffer(),
              let staticUploadEncoder = staticUploadCommandBuffer.makeBlitCommandEncoder() else {
            fatalError("Could not create the static asset upload")
        }
        staticUploadCommandBuffer.label = "Static asset upload"
        staticUploadEncoder.label = "Static asset copies"
        var staticStagingBuffers: [MTLBuffer] = []
        func makePrivateStaticBuffer<Element>(_ elements: [Element], label: String) -> MTLBuffer {
            let length = MemoryLayout<Element>.stride * elements.count
            guard length > 0,
                  let stagingBuffer = device.makeBuffer(length: length, options: .storageModeShared),
                  let privateBuffer = device.makeBuffer(length: length, options: .storageModePrivate) else {
                fatalError("Could not allocate static buffer \(label)")
            }
            elements.withUnsafeBytes { bytes in
                stagingBuffer.contents().copyMemory(from: bytes.baseAddress!, byteCount: length)
            }
            stagingBuffer.label = "\(label) staging"
            privateBuffer.label = label
            staticStagingBuffers.append(stagingBuffer)
            staticUploadEncoder.copy(
                from: stagingBuffer,
                sourceOffset: 0,
                to: privateBuffer,
                destinationOffset: 0,
                size: length
            )
            return privateBuffer
        }
        precondition(MemoryLayout<PackedUnitVertex>.stride == 36, "Packed unit vertex layout changed")
        precondition(MemoryLayout<PackedBuildingVertex>.stride == 32, "Packed building vertex layout changed")
        self.planeBuffer = makePrivateStaticBuffer(plane, label: "Plane vertices")
        self.terrainIndexBuffer = makePrivateStaticBuffer(terrainIndices, label: "Terrain indices")
        self.terrainIndexCount = terrainIndices.count
        self.gridVertexCount = grid.count
        self.gridBuffer = makePrivateStaticBuffer(grid, label: "Grid vertices")
        self.waterBuffer = makePrivateStaticBuffer(waterMesh, label: "Water vertices")
        self.waterVertexCount = waterMesh.count
        self.mapObstacleBuffer = makePrivateStaticBuffer(mapObstacleMesh, label: "Map obstacle vertices")
        self.mapObstacleVertexCount = mapObstacleMesh.count
        self.unitBuffers = unitMeshAssetsByLOD.enumerated().map { lod, assets in
            assets.enumerated().map { kind, asset in
                makePrivateStaticBuffer(asset.vertices.map(PackedUnitVertex.init), label: "Unit LOD \(lod) kind \(kind) vertices")
            }
        }
        self.unitIndexBuffers = unitMeshAssetsByLOD.enumerated().map { lod, assets in
            assets.enumerated().map { kind, asset in
                makePrivateStaticBuffer(asset.indices, label: "Unit LOD \(lod) kind \(kind) indices")
            }
        }
        self.unitVertexCounts = unitMeshAssetsByLOD.map { $0.map(\.vertexCount) }
        self.unitIndexCounts = unitMeshAssetsByLOD.map { $0.map { $0.indices.count } }
        self.unitAnimationClips = unitMeshAssetsByLOD[0].map(\.clips)
        self.buildingBuffers = buildingMeshes.enumerated().map { index, mesh in
            makePrivateStaticBuffer(mesh.vertices.map(PackedBuildingVertex.init), label: "Building \(index) vertices")
        }
        self.buildingIndexBuffers = buildingMeshes.enumerated().map { index, mesh in
            makePrivateStaticBuffer(mesh.indices, label: "Building \(index) indices")
        }
        self.buildingIndexCounts = buildingMeshes.map { $0.indices.count }
        self.buildingMeshHeights = buildingMeshes.map { mesh in
            mesh.vertices.reduce(Float(0)) { max($0, $1.position.y) }
        }
        self.resourceBuffers = resourceMeshes.enumerated().map { index, mesh in
            makePrivateStaticBuffer(mesh, label: "Resource \(index) vertices")
        }
        self.resourceVertexCounts = resourceMeshes.map(\.count)
        self.obstacleCubeBuffer = makePrivateStaticBuffer(obstacleCube, label: "Obstacle cube vertices")
        self.zeroInstanceBuffer = makePrivateStaticBuffer(zeroOffset, label: "Zero instance")
        self.obstacleInstanceBuffer = makePrivateStaticBuffer(obstacleOffsets, label: "Obstacle instances")
        self.guiVertexBuffer = makePrivateStaticBuffer(guiQuad, label: "GUI vertices")
        self.skyDomeVertexCount = skyDomeVertices.count
        self.skyDomeBuffer = makePrivateStaticBuffer(skyDomeVertices, label: "Skydome vertices")
        self.grassVertexCount = grassVertices.count
        self.grassBuffer = makePrivateStaticBuffer(grassVertices, label: "Grass vertices")
        staticUploadEncoder.endEncoding()
        let retainedStagingBuffers = staticStagingBuffers
        staticUploadCommandBuffer.addCompletedHandler { _ in
            _ = retainedStagingBuffers
        }
        staticUploadCommandBuffer.commit()
        self.terrainVertexBuffers = (0..<Renderer.inFlightBuffers).map { _ in
            device.makeBuffer(length: MemoryLayout<TerrainVertex>.stride * Renderer.terrainVertexCount)!
        }
        self.terrainMaterialBuffers = (0..<Renderer.inFlightBuffers).map { _ in
            device.makeBuffer(length: MemoryLayout<UInt8>.stride * Renderer.cellCount)!
        }
        let shadowMapDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float,
            width: Renderer.shadowMapSize,
            height: Renderer.shadowMapSize,
            mipmapped: false
        )
        shadowMapDescriptor.usage = [.renderTarget, .shaderRead]
        shadowMapDescriptor.storageMode = .private
        self.shadowMapTexture = device.makeTexture(descriptor: shadowMapDescriptor)!
        self.shadowMapTexture.label = "Shadow map"
        let reflectDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: Renderer.reflectionSize, height: Renderer.reflectionSize, mipmapped: false)
        reflectDesc.usage = [.renderTarget, .shaderRead]
        reflectDesc.storageMode = .private
        self.reflectionTexture = device.makeTexture(descriptor: reflectDesc)!
        self.reflectionTexture.label = "Reflection"
        let textureLoader = MTKTextureLoader(device: device)
        guard let terrainAtlasURL = Renderer.assetURL(name: "diadochi-terrain-atlas", extension: "png", subdirectory: "Assets/Generated/Textures") else {
            fatalError("Missing terrain texture asset")
        }
        let terrainAtlasTexture = try! textureLoader.newTexture(URL: terrainAtlasURL, options: [
            .SRGB: true,
            .textureStorageMode: MTLStorageMode.private.rawValue,
            .textureUsage: MTLTextureUsage.shaderRead.rawValue
        ])
        self.terrainLayerTexture = Renderer.makeTerrainLayerTexture(device: device, queue: queue, atlas: terrainAtlasTexture)
        guard let buildingMaterialsURL = Renderer.assetURL(name: "diadochi-building-material-atlas-v2", extension: "png", subdirectory: "Assets/Generated/Textures") else {
            fatalError("Missing building material atlas")
        }
        let buildingTextureOrigin = MTKTextureLoader.Origin.bottomLeft.rawValue
        self.buildingMaterialTexture = try! textureLoader.newTexture(
            URL: buildingMaterialsURL,
            options: [.SRGB: true, .origin: buildingTextureOrigin, .generateMipmaps: true,
                      .textureStorageMode: MTLStorageMode.private.rawValue, .textureUsage: MTLTextureUsage.shaderRead.rawValue]
        )
        guard let buildingNormalURL = Renderer.assetURL(name: "diadochi-building-normal-atlas-v2", extension: "png", subdirectory: "Assets/Generated/Textures") else {
            fatalError("Missing building normal atlas")
        }
        self.buildingNormalTexture = try! textureLoader.newTexture(
            URL: buildingNormalURL,
            options: [.SRGB: false, .origin: buildingTextureOrigin, .generateMipmaps: true,
                      .textureStorageMode: MTLStorageMode.private.rawValue, .textureUsage: MTLTextureUsage.shaderRead.rawValue]
        )
        guard let buildingORMURL = Renderer.assetURL(name: "diadochi-building-orm-atlas-v2", extension: "png", subdirectory: "Assets/Generated/Textures") else {
            fatalError("Missing building ORM atlas")
        }
        self.buildingORMTexture = try! textureLoader.newTexture(
            URL: buildingORMURL,
            options: [.SRGB: false, .origin: buildingTextureOrigin, .generateMipmaps: true,
                      .textureStorageMode: MTLStorageMode.private.rawValue, .textureUsage: MTLTextureUsage.shaderRead.rawValue]
        )
        guard let unitMaterialsURL = Renderer.assetURL(name: "diadochi-unit-material-atlas-v2", extension: "png", subdirectory: "Assets/Generated/Textures") else {
            fatalError("Missing unit material atlas")
        }
        let unitTextureOrigin = MTKTextureLoader.Origin.bottomLeft.rawValue
        self.unitMaterialTexture = try! textureLoader.newTexture(
            URL: unitMaterialsURL,
            options: [.SRGB: true, .origin: unitTextureOrigin, .generateMipmaps: true,
                      .textureStorageMode: MTLStorageMode.private.rawValue, .textureUsage: MTLTextureUsage.shaderRead.rawValue]
        )
        guard let unitNormalURL = Renderer.assetURL(name: "diadochi-unit-normal-atlas-v2", extension: "png", subdirectory: "Assets/Generated/Textures") else {
            fatalError("Missing unit normal atlas")
        }
        self.unitNormalTexture = try! textureLoader.newTexture(
            URL: unitNormalURL,
            options: [.SRGB: false, .origin: unitTextureOrigin, .generateMipmaps: true,
                      .textureStorageMode: MTLStorageMode.private.rawValue, .textureUsage: MTLTextureUsage.shaderRead.rawValue]
        )
        guard let unitORMURL = Renderer.assetURL(name: "diadochi-unit-orm-atlas-v2", extension: "png", subdirectory: "Assets/Generated/Textures") else {
            fatalError("Missing unit ORM atlas")
        }
        self.unitORMTexture = try! textureLoader.newTexture(
            URL: unitORMURL,
            options: [.SRGB: false, .origin: unitTextureOrigin, .generateMipmaps: true,
                      .textureStorageMode: MTLStorageMode.private.rawValue, .textureUsage: MTLTextureUsage.shaderRead.rawValue]
        )
        guard let guiAtlasURL = Renderer.assetURL(name: "diadochi-gui-atlas", extension: "png", subdirectory: "Assets/Generated/GUI") else {
            fatalError("Missing GUI texture asset")
        }
        self.guiAtlasTexture = try! textureLoader.newTexture(URL: guiAtlasURL, options: [
            .SRGB: false,
            .textureStorageMode: MTLStorageMode.private.rawValue,
            .textureUsage: MTLTextureUsage.shaderRead.rawValue
        ])
        let fogTextureDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: Renderer.fogTextureSize, height: Renderer.fogTextureSize, mipmapped: false)
        fogTextureDescriptor.usage = [.shaderRead, .shaderWrite]
        fogTextureDescriptor.storageMode = .private
        self.fogTextures = (0..<Renderer.inFlightBuffers).map { _ in
            device.makeTexture(descriptor: fogTextureDescriptor)!
        }
        let minimapTextureDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: Renderer.minimapTextureSize, height: Renderer.minimapTextureSize, mipmapped: false)
        minimapTextureDescriptor.usage = [.shaderRead, .shaderWrite]
        minimapTextureDescriptor.storageMode = .private
        self.minimapTextures = (0..<Renderer.inFlightBuffers).map { _ in
            device.makeTexture(descriptor: minimapTextureDescriptor)!
        }
        self.fogVisibleBuffers = (0..<Renderer.inFlightBuffers).map { _ in
            device.makeBuffer(length: MemoryLayout<UInt32>.stride * Renderer.fogTextureCellCount)!
        }
        self.fogExploredBuffers = (0..<Renderer.inFlightBuffers).map { _ in
            device.makeBuffer(length: MemoryLayout<UInt32>.stride * Renderer.fogTextureCellCount)!
        }
        self.minimapTerrainBuffers = (0..<Renderer.inFlightBuffers).map { _ in
            device.makeBuffer(length: MemoryLayout<UInt32>.stride * Renderer.cellCount)!
        }
        let minimapMarkerCapacity = Renderer.maxResourceCount + Renderer.maxBuildingCount + Renderer.maxUnitCount * 2 + 8
        self.minimapMarkerBuffers = (0..<Renderer.inFlightBuffers).map { _ in
            device.makeBuffer(length: MemoryLayout<MinimapMarker>.stride * minimapMarkerCapacity)!
        }
        self.buildingInstanceBuffers = (0..<Renderer.buildingMeshCount).map { _ in
            (0..<Renderer.inFlightBuffers).map { _ in
                device.makeBuffer(length: MemoryLayout<BuildingInstance>.stride * Renderer.maxBuildingCount)!
            }
        }
        self.resourceInstanceBuffers = (0..<Renderer.resourceStyleCount).map { _ in
            (0..<Renderer.inFlightBuffers).map { _ in
                device.makeBuffer(length: MemoryLayout<Instance>.stride * Renderer.maxResourceCount)!
            }
        }
        self.waterInstanceBuffers = (0..<Renderer.inFlightBuffers).map { _ in device.makeBuffer(length: MemoryLayout<Instance>.stride * Renderer.cellCount)! }
        self.mapObstacleInstanceBuffers = (0..<Renderer.inFlightBuffers).map { _ in device.makeBuffer(length: MemoryLayout<Instance>.stride * Renderer.cellCount)! }
        self.grassInstanceBuffer = device.makeBuffer(length: MemoryLayout<GrassInstance>.stride * Renderer.cellCount, options: .storageModeShared)!
        self.unitInstanceBuffers = (0..<Renderer.unitTypeCount).map { _ in
            (0..<Renderer.inFlightBuffers).map { _ in device.makeBuffer(length: MemoryLayout<UnitInstance>.stride * Renderer.maxUnitCount)! }
        }
        self.healthBarBuffers = (0..<Renderer.inFlightBuffers).map { _ in
            device.makeBuffer(length: MemoryLayout<Vertex>.stride * Renderer.maxUnitCount * Renderer.healthBarVerticesPerUnit)!
        }
        self.carryIndicatorBuffers = (0..<Renderer.inFlightBuffers).map { _ in
            device.makeBuffer(length: MemoryLayout<Vertex>.stride * Renderer.maxUnitCount * Renderer.carryIndicatorVerticesPerUnit)!
        }
        self.guiInstanceBuffers = (0..<Renderer.inFlightBuffers).map { _ in
            device.makeBuffer(length: MemoryLayout<GUIInstance>.stride * 128)!
        }
        self.obstacleCells = obstacles
        self.buildingCells = buildingCells
        self.resourceCells = resourceCells
        self.blockedCells = blockedCells
        self.terrainHeights = terrain.heights
        self.terrainWater = terrain.water
        self.terrainObstacles = terrain.obstacles
        self.terrainVertexHeights = vertexHeights
        self.buildings = buildings
        self.resourceNodes = resources
        self.units = units
        self.populationCap = max(Renderer.startingPopulationCap, units.filter { $0.faction == Renderer.playerFaction && $0.health > 0 }.count + 20)
        self.factionPopulationCaps[Renderer.playerFaction] = self.populationCap
        let diffMult = aiDifficulty.startingResourcesMultiplier
        self.factionResourceStock[Renderer.firstEnemyFaction] = Renderer.enemyStartingResources.map { Int(Float($0) * diffMult) }
        self.factionPopulationCaps[Renderer.firstEnemyFaction] = aiDifficulty.startingPopulationCap
        super.init()
        waterInstances.reserveCapacity(Renderer.cellCount / 16)
        mapObstacleInstances.reserveCapacity(Renderer.cellCount / 32)
        minimapMarkers.reserveCapacity(resources.count + Renderer.maxBuildingCount + Renderer.maxUnitCount * 2 + 8)
        for i in buildingInstancesByMesh.indices {
            buildingInstancesByMesh[i].reserveCapacity(buildings.count / Renderer.buildingMeshCount + 8)
        }
        for i in resourceInstancesByStyle.indices {
            resourceInstancesByStyle[i].reserveCapacity(resources.count / Renderer.resourceStyleCount + 8)
        }
        for i in unitInstancesByKind.indices {
            unitInstancesByKind[i].reserveCapacity(Renderer.maxUnitCount / Renderer.unitTypeCount + 32)
        }
        healthBarVertices.reserveCapacity(Renderer.maxUnitCount * Renderer.healthBarVerticesPerUnit)
        carryIndicatorVertices.reserveCapacity(Renderer.maxUnitCount * Renderer.carryIndicatorVerticesPerUnit)
        pathVertices.reserveCapacity(Renderer.maxPathPreviewUnits * Renderer.maxPathPreviewSteps * 2)
        shotVertices.reserveCapacity(Renderer.maxUnitCount * 2)
        for i in unitGridBuckets.indices {
            unitGridBuckets[i].reserveCapacity(8)
            friendlyUnitGridBuckets[i].reserveCapacity(8)
            hostileUnitGridBuckets[i].reserveCapacity(8)
        }
        liveUnitIndices.reserveCapacity(Renderer.maxUnitCount)
        friendlyLiveUnitIndices.reserveCapacity(Renderer.maxUnitCount)
        hostileLiveUnitIndices.reserveCapacity(Renderer.maxUnitCount / 2)
        fogSourceCells.reserveCapacity(Renderer.maxUnitCount)
        fogBuildingSourceCells.reserveCapacity(Renderer.maxBuildingCount)
        rebuildUnitGrid()
        enemyAttackTimer = aiDifficulty.attackDelay
        if let base = buildings.first(where: { !$0.enemy && $0.kind == 0 }) {
            cameraCenter = base.position
        }
        updateTerrainBuffer()
        updateFogBuffer()
        updateMinimapTexture()
    }

    static func assetURL(name: String, extension ext: String, subdirectory: String) -> URL? {
        GameAssets.bundle.url(forResource: name, withExtension: ext, subdirectory: subdirectory) ??
            GameAssets.bundle.url(forResource: name, withExtension: ext)
    }
}
