public enum GameUnitWorkAnimation: Int, Sendable {
    case none = 0
    case construction
    case berries
    case mine
    case farm
    case livestock
    case woodcut
}

public enum GameUnitVisualAnimation: Int, Sendable {
    case idle = 0
    case move
    case attack
    case defend
    case build
    case berries
    case mine
    case farm
    case livestock
    case woodcut
}

public struct GameUnit: Sendable {
    public var position: SIMD3<Float>
    public var path: [SIMD3<Float>]
    public var kind: Int
    public var selected: Bool
    public var health: Float
    public var enemy: Bool
    public var faction: Int
    public var goal: Int
    public var order: Int
    public var lastCell: Int
    public var waitFrames: Int
    public var cooldown: Float
    public var attackMove: Bool
    public var attackTarget: Int
    public var holdPosition: Bool
    public var patrolStart: Int
    public var patrolEnd: Int
    public var resourceTarget: Int
    public var carrying: Int
    public var carryingKind: Int
    public var harvestTimer: Float
    public var returningResource: Bool
    public var garrisonedIn: Int
    public var garrisonTarget: Int
    public var constructionTarget: Int
    public var workBuilding: Int
    public var facing: Float
    public var workAnimation: Int

    public init(
        position: SIMD3<Float> = .zero,
        path: [SIMD3<Float>] = [],
        kind: Int = 0,
        selected: Bool = false,
        health: Float = 1,
        enemy: Bool = false,
        faction: Int = GameRules.playerFaction,
        goal: Int = -1,
        order: Int = 0,
        lastCell: Int = -1,
        waitFrames: Int = 0,
        cooldown: Float = 0,
        attackMove: Bool = false,
        attackTarget: Int = -1,
        holdPosition: Bool = false,
        patrolStart: Int = -1,
        patrolEnd: Int = -1,
        resourceTarget: Int = -1,
        carrying: Int = 0,
        carryingKind: Int = -1,
        harvestTimer: Float = 0,
        returningResource: Bool = false,
        garrisonedIn: Int = -1,
        garrisonTarget: Int = -1,
        constructionTarget: Int = -1,
        workBuilding: Int = -1,
        facing: Float = 0,
        workAnimation: Int = GameUnitWorkAnimation.none.rawValue
    ) {
        self.position = position
        self.path = path
        self.kind = kind
        self.selected = selected
        self.health = health
        self.enemy = enemy
        self.faction = faction
        self.goal = goal
        self.order = order
        self.lastCell = lastCell
        self.waitFrames = waitFrames
        self.cooldown = cooldown
        self.attackMove = attackMove
        self.attackTarget = attackTarget
        self.holdPosition = holdPosition
        self.patrolStart = patrolStart
        self.patrolEnd = patrolEnd
        self.resourceTarget = resourceTarget
        self.carrying = carrying
        self.carryingKind = carryingKind
        self.harvestTimer = harvestTimer
        self.returningResource = returningResource
        self.garrisonedIn = garrisonedIn
        self.garrisonTarget = garrisonTarget
        self.constructionTarget = constructionTarget
        self.workBuilding = workBuilding
        self.facing = facing
        self.workAnimation = workAnimation
    }
}

public struct GameBuilding: Sendable {
    public var position: SIMD3<Float>
    public var kind: Int
    public var level: Int
    public var selected: Bool
    public var health: Float
    public var enemy: Bool
    public var faction: Int
    public var cooldown: Float
    public var garrison: [Int]
    public var productionQueue: [Int]
    public var productionTimer: Float
    public var constructionProgress: Float
    public var rotationY: Float
    public var constructionGroup: Int

    public init(
        position: SIMD3<Float> = .zero,
        kind: Int = 0,
        level: Int = 1,
        selected: Bool = false,
        health: Float = 1,
        enemy: Bool = false,
        faction: Int = GameRules.playerFaction,
        cooldown: Float = 0,
        garrison: [Int] = [],
        productionQueue: [Int] = [],
        productionTimer: Float = 0,
        constructionProgress: Float = 1,
        rotationY: Float = 0,
        constructionGroup: Int = -1
    ) {
        self.position = position
        self.kind = kind
        self.level = level
        self.selected = selected
        self.health = health
        self.enemy = enemy
        self.faction = faction
        self.cooldown = cooldown
        self.garrison = garrison
        self.productionQueue = productionQueue
        self.productionTimer = productionTimer
        self.constructionProgress = constructionProgress
        self.rotationY = rotationY
        self.constructionGroup = constructionGroup
    }
}

public struct GameResourceNode: Sendable {
    public var position: SIMD3<Float>
    public var amount: Int
    public var kind: Int
    public var style: Int

    public init(position: SIMD3<Float> = .zero, amount: Int = 0, kind: Int = 0, style: Int = 0) {
        self.position = position
        self.amount = amount
        self.kind = kind
        self.style = style
    }
}

public struct GameFactionProfile: Sendable {
    public var name: String
    public var subtitle: String
    public var summary: String
    public var unitNames: [String]
    public var banner: SIMD4<Float>
    public var darkBanner: SIMD4<Float>

    public init(
        name: String,
        subtitle: String,
        summary: String,
        unitNames: [String],
        banner: SIMD4<Float>,
        darkBanner: SIMD4<Float>
    ) {
        self.name = name
        self.subtitle = subtitle
        self.summary = summary
        self.unitNames = unitNames
        self.banner = banner
        self.darkBanner = darkBanner
    }
}

public enum GameDiplomaticStatus: Int, CaseIterable, Sendable {
    case allied = 0
    case neutral = 1
    case hostile = 2

    public var label: String {
        switch self {
        case .allied: return "Alleato"
        case .neutral: return "Neutrale"
        case .hostile: return "Ostile"
        }
    }

    public var canAttack: Bool { self == .hostile }
    public var canTrade: Bool { self == .allied }
}

public enum GameAIDifficulty: Int, CaseIterable, Sendable {
    case facile = 0
    case medio = 1
    case difficile = 2
    case moltoDifficile = 3

    public var label: String {
        switch self {
        case .facile: return "Facile"
        case .medio: return "Medio"
        case .difficile: return "Difficile"
        case .moltoDifficile: return "Molto difficile"
        }
    }

    public var thinkInterval: Float { [3.0, 2.0, 1.35, 0.9][rawValue] }
    public var startingResourcesMultiplier: Float { [0.7, 1.0, 1.3, 1.8][rawValue] }
    public var buildTimerMultiplier: Float { [1.5, 1.0, 0.7, 0.5][rawValue] }
    public var attackDistanceThreshold: Float { [30, 50, 80, 120][rawValue] }
    public var minMilitaryForAttack: Int { [10, 6, 3, 1][rawValue] }
    public var incomeMultiplier: Float { [0.8, 1.0, 1.2, 1.5][rawValue] }
    public var attackDelay: Float { [60, 30, 15, 5][rawValue] }
    public var learningRate: Float { [0.015, 0.025, 0.035, 0.05][rawValue] }
    public var startingPopulationCap: Int { [50, 80, 110, 150][rawValue] }
}

public struct GameFlowSignature: Equatable, Sendable {
    public var goalCount: Int
    public var goalHash: Int
    public var blockedCount: Int
    public var blockedHash: Int

    public init(goalCount: Int, goalHash: Int, blockedCount: Int, blockedHash: Int) {
        self.goalCount = goalCount
        self.goalHash = goalHash
        self.blockedCount = blockedCount
        self.blockedHash = blockedHash
    }
}

public enum GameRules {
    public static let terrainHalf: Float = 96
    public static let gridSize = 192
    public static let cellCount = gridSize * gridSize
    public static let cellSize = terrainHalf * 2 / Float(gridSize)
    public static let unitGridCellSpan = 8
    public static let unitGridSize = (gridSize + unitGridCellSpan - 1) / unitGridCellSpan
    public static let unitGridBucketCount = unitGridSize * unitGridSize
    public static let terrainStep: Float = 0.28
    public static let terrainMinHeight = -1
    public static let terrainMaxHeight = 5
    public static let mountainBlockHeight = 1

    public static let defaultUnitCount = 5
    public static let maxUnitCount = 720
    public static let maxBuildingCount = 240
    public static let enemyCount = 15
    public static let unitTypeCount = 4
    public static let workerKind = 0
    public static let unitNames = ["Ergastes", "Falangita", "Ossibeles", "Hipparchos"]
    public static let unitBuildTime: [Float] = [1.0, 1.5, 2.2, 1.8]
    public static let unitCost = [
        [30, 0, 0, 0], [45, 20, 0, 0], [20, 70, 35, 10], [55, 15, 0, 35]
    ]
    public static let maxUnitUpgradeLevel = 3
    public static let unitUpgradeBaseCost = [
        [60, 80, 0, 0], [80, 60, 0, 0], [40, 110, 80, 0], [90, 60, 0, 60]
    ]

    public static let fieldKind = 3
    public static let livestockKind = 4
    public static let palisadeKind = 5
    public static let wallKind = 6
    public static let mineKind = 7
    public static let depotKind = 8
    public static let portKind = 9
    public static let schoolKind = 10
    public static let buildingNames = [
        "Oikos", "Stratopedon", "Pyrgos", "Campo", "Allevamento", "Palizzata",
        "Mura", "Miniera", "Deposito", "Porto", "Scuola"
    ]
    public static let buildingProduces = [[0], [1, 2], [3], [], [], [], [], [], [], [], []]
    public static let productionQueueLimit = 5
    public static let buildingCapacity = [8, 6, 4, 0, 0, 0, 0, 0, 4, 4, 0]
    public static let buildingHitPoints: [Float] = [1200, 900, 700, 320, 380, 520, 1100, 560, 720, 850, 780]
    public static let buildingDefense = [4, 3, 5, 1, 1, 3, 7, 2, 3, 4, 3]
    public static let buildingBaseAttack = [0, 0, 2, 0, 0, 0, 0, 0, 0, 1, 0]
    public static let buildingCost = [
        [80, 160, 80, 40], [0, 120, 40, 0], [0, 80, 80, 20],
        [40, 45, 0, 0], [55, 70, 0, 0], [0, 22, 2, 0], [0, 6, 32, 0],
        [0, 90, 45, 0], [0, 100, 35, 0], [0, 130, 90, 45], [0, 140, 80, 100]
    ]
    public static let startingPopulationCap = 200
    public static let populationUpgradeAmount = 50
    public static let maxBuildingLevel = 5
    public static let buildingUpgradeBaseCost = [
        [80, 120, 80, 40], [0, 140, 80, 40], [0, 100, 140, 60],
        [60, 70, 0, 0], [70, 90, 0, 0], [0, 120, 100, 0], [0, 80, 140, 20],
        [0, 100, 80, 20], [0, 120, 70, 20], [0, 140, 100, 60], [0, 160, 100, 120]
    ]
    public static let buildingAttackRange: Float = 9
    public static let buildingAttackCooldown: Float = 0.75
    public static let buildingDamagePerPoint: Float = 0.035
    public static let buildingFootprint = 5
    public static let defenseSegmentSpacing: Float = 4
    public static let constructionWorkSeconds: [Float] = [24, 20, 22, 8, 10, 5, 9, 13, 14, 24, 18]

    public static let resourceFootprint = 3
    public static let resourceAmount = 420
    public static let maxResourceCount = 256
    public static let resourceTypeCount = 4
    public static let food = 0
    public static let wood = 1
    public static let stone = 2
    public static let gold = 3
    public static let resourceStyleCount = 7
    public static let resourceField = 0
    public static let resourceForest = 1
    public static let resourceStonePile = 2
    public static let resourceGoldPile = 3
    public static let resourceLivestock = 4
    public static let resourceOrchard = 5
    public static let resourceFishShoal = 6
    public static let resourceNames = ["grano", "legname", "pietra", "argento"]

    public static let factionProfiles = [
        GameFactionProfile(
            name: "Seleucidi", subtitle: "Siria e Mesopotamia",
            summary: "Regno vasto: falange, coloni militari e cavalleria pesante.",
            unitNames: ["Katoikos", "Argyraspide", "Elepoli", "Hetairoi"],
            banner: SIMD4<Float>(0.58, 0.34, 0.92, 1), darkBanner: SIMD4<Float>(0.22, 0.14, 0.38, 1)
        ),
        GameFactionProfile(
            name: "Tolemaici", subtitle: "Egitto lagide",
            summary: "Ricchezza del Nilo: fanterie miste, tecnici d'assedio e guardia reale.",
            unitNames: ["Machimos", "Kleroucho", "Catapulta", "Agema"],
            banner: SIMD4<Float>(0.16, 0.56, 0.92, 1), darkBanner: SIMD4<Float>(0.07, 0.20, 0.36, 1)
        ),
        GameFactionProfile(
            name: "Macedoni", subtitle: "Antigonidi",
            summary: "Cuore della falange: sarisse compatte e comando aggressivo.",
            unitNames: ["Georgos", "Pezhetairos", "Ossibeles", "Hypaspist"],
            banner: SIMD4<Float>(0.86, 0.22, 0.18, 1), darkBanner: SIMD4<Float>(0.34, 0.08, 0.07, 1)
        ),
        GameFactionProfile(
            name: "Pergamo", subtitle: "Asia minore",
            summary: "Piccolo regno ricco: truppe flessibili, torri e mercenari.",
            unitNames: ["Kleros", "Thureophoros", "Ballista", "Galata"],
            banner: SIMD4<Float>(0.18, 0.68, 0.34, 1), darkBanner: SIMD4<Float>(0.07, 0.26, 0.14, 1)
        )
    ]

    public static let playerFaction = 0
    public static let firstEnemyFaction = 1
    public static let enemyStartingPopulationCap = 80
    public static let enemyStartingResources = [260, 320, 180, 90]
    public static let workerCapacity = 10
    public static let harvestSeconds: Float = 0.7
    public static let planHorizon = 9
    public static let maxPlansPerFrame = 32
    public static let attackRange: Float = 5
    public static let attackCooldown: Float = 0.55
    public static let targetAcquireSlices = 4
    public static let friendlyDamage: Float = 0.16
    public static let enemyDamage: Float = 0.06
}
