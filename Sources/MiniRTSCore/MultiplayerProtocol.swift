import Foundation

public enum MultiplayerProtocol {
    public static let version = 1
    public static let maxPayloadBytes = 1_000_000
    public static let maxCommandUnits = 720
    public static let maxCommandKindBytes = 64
    public static let maxClientNameBytes = 64
    public static let maxRejectionReasonBytes = 256
    public static let maxMatchEndReasonBytes = 64
    public static let maxSnapshotUnits = 720
    public static let maxSnapshotBuildings = 240
    public static let maxSnapshotResources = 256
    public static let maxSnapshotFactions = 4
    public static let maxUnitKinds = 4
    public static let maxBuildingKinds = 12
    public static let maxResourceKinds = 4
    public static let maxResourceStyles = 7
    public static let maxBuildingLevel = 5
    public static let maxUnitUpgradeLevel = 3
    public static let maxBuildingGarrison = 32
    public static let maxProductionQueue = 5
    public static let mapGridSize = 192
    public static let maxMapCells = mapGridSize * mapGridSize
    public static let visibilityUnseen: UInt8 = 0
    public static let visibilityExplored: UInt8 = 1
    public static let visibilityVisible: UInt8 = 2
    public static let terrainHalf: Float = 96
    public static let maxWorldHeight: Float = 128
    public static let maxFrame = 1_000_000_000
    public static let minimumUnitOrder = -11_000
    public static let maxResourceAmount = 1_000_000_000
    public static let maxPopulation = 1_000_000
    public static let maxProductionTimer: Float = 3_600
    public static let maxDiplomacyMessageBytes = 512
    public static let maxTributeAgreements = 12
}

public enum MultiplayerRole: Sendable {
    case host
    case client
}

public enum MultiplayerProtocolError: Error, Equatable, Sendable {
    case unsupportedVersion(Int)
    case invalidEnvelopePayloadCount(Int)
    case emptyCommandKind
    case commandKindTooLong(Int)
    case tooManyCommandUnits(Int)
    case invalidUnitID(Int)
    case invalidCommandValue(field: String, value: Int)
    case nonFiniteCoordinate(String)
    case tooManySnapshotUnits(Int)
    case tooManySnapshotBuildings(Int)
    case tooManySnapshotResources(Int)
    case tooManySnapshotValues(field: String, count: Int)
    case invalidSnapshotValue(String)
    case invalidHandshakeValue(String)
    case stringTooLong(field: String, count: Int)
}

public struct MultiplayerHello: Codable, Equatable, Sendable {
    public var protocolVersion: Int
    public var clientName: String

    public init(protocolVersion: Int = MultiplayerProtocol.version, clientName: String) {
        self.protocolVersion = protocolVersion
        self.clientName = clientName
    }

    fileprivate var validationError: MultiplayerProtocolError? {
        if clientName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .invalidHandshakeValue("clientName")
        }
        if clientName.utf8.count > MultiplayerProtocol.maxClientNameBytes {
            return .stringTooLong(field: "clientName", count: clientName.utf8.count)
        }
        return nil
    }
}

public struct MultiplayerWelcome: Codable, Equatable, Sendable {
    public var protocolVersion: Int
    public var playerID: Int

    public init(protocolVersion: Int = MultiplayerProtocol.version, playerID: Int) {
        self.protocolVersion = protocolVersion
        self.playerID = playerID
    }

    fileprivate var validationError: MultiplayerProtocolError? {
        playerID > 0 ? nil : .invalidHandshakeValue("playerID")
    }
}

public struct MultiplayerRejection: Codable, Equatable, Sendable {
    public var protocolVersion: Int
    public var reason: String

    public init(protocolVersion: Int = MultiplayerProtocol.version, reason: String) {
        self.protocolVersion = protocolVersion
        self.reason = reason
    }

    fileprivate var validationError: MultiplayerProtocolError? {
        if reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .invalidHandshakeValue("rejection.reason")
        }
        if reason.utf8.count > MultiplayerProtocol.maxRejectionReasonBytes {
            return .stringTooLong(field: "rejection.reason", count: reason.utf8.count)
        }
        return nil
    }
}

public struct MultiplayerMatchEnd: Codable, Equatable, Sendable {
    public var reason: String
    public var finalFrame: Int

    public init(reason: String, finalFrame: Int) {
        self.reason = reason
        self.finalFrame = finalFrame
    }

    fileprivate var validationError: MultiplayerProtocolError? {
        if reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .invalidHandshakeValue("matchEnd.reason")
        }
        if reason.utf8.count > MultiplayerProtocol.maxMatchEndReasonBytes {
            return .stringTooLong(field: "matchEnd.reason", count: reason.utf8.count)
        }
        if !(0...MultiplayerProtocol.maxFrame).contains(finalFrame) {
            return .invalidSnapshotValue("matchEnd.finalFrame")
        }
        return nil
    }
}

public struct MultiplayerCommand: Codable, Equatable, Sendable {
    public var kind: String
    public var units: [Int]
    public var x: Float
    public var z: Float
    public var endX: Float
    public var endZ: Float
    public var target: Int
    public var unitKind: Int
    public var building: Int
    public var command: Int

    public init(
        kind: String,
        units: [Int] = [],
        x: Float = 0,
        z: Float = 0,
        endX: Float = 0,
        endZ: Float = 0,
        target: Int = -1,
        unitKind: Int = -1,
        building: Int = -1,
        command: Int = -1
    ) {
        self.kind = kind
        self.units = units
        self.x = x
        self.z = z
        self.endX = endX
        self.endZ = endZ
        self.target = target
        self.unitKind = unitKind
        self.building = building
        self.command = command
    }

    public var validationError: MultiplayerProtocolError? {
        if kind.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .emptyCommandKind
        }
        if kind.utf8.count > MultiplayerProtocol.maxCommandKindBytes {
            return .commandKindTooLong(kind.utf8.count)
        }
        if units.count > MultiplayerProtocol.maxCommandUnits {
            return .tooManyCommandUnits(units.count)
        }
        if let invalidID = units.first(where: { $0 < 0 }) {
            return .invalidUnitID(invalidID)
        }
        for (name, value) in coordinates where !value.isFinite {
            return .nonFiniteCoordinate(name)
        }
        for (name, value) in optionalIndices where value < -1 {
            return .invalidCommandValue(field: name, value: value)
        }
        return nil
    }

    public var isValid: Bool { validationError == nil }

    public func validate() throws {
        if let validationError {
            throw validationError
        }
    }

    private var coordinates: [(String, Float)] {
        [("x", x), ("z", z), ("endX", endX), ("endZ", endZ)]
    }

    private var optionalIndices: [(String, Int)] {
        [("target", target), ("unitKind", unitKind), ("building", building), ("command", command)]
    }
}

public struct MultiplayerUnitState: Codable, Equatable, Sendable {
    public var x: Float
    public var y: Float
    public var z: Float
    public var kind: Int
    public var health: Float
    public var enemy: Bool
    public var faction: Int
    public var goal: Int
    public var order: Int
    public var attackMove: Bool
    public var attackTarget: Int
    public var holdPosition: Bool
    public var patrolStart: Int
    public var patrolEnd: Int
    public var resourceTarget: Int
    public var carrying: Int
    public var carryingKind: Int
    public var returningResource: Bool
    public var garrisonedIn: Int
    public var garrisonTarget: Int
    public var constructionTarget: Int
    public var workBuilding: Int?
    public var facing: Float?
    public var workAnimation: Int?
    public var visualAnimation: Int?

    public init(
        x: Float,
        y: Float,
        z: Float,
        kind: Int,
        health: Float,
        enemy: Bool,
        faction: Int,
        goal: Int,
        order: Int,
        attackMove: Bool,
        attackTarget: Int,
        holdPosition: Bool,
        patrolStart: Int,
        patrolEnd: Int,
        resourceTarget: Int,
        carrying: Int,
        carryingKind: Int,
        returningResource: Bool,
        garrisonedIn: Int,
        garrisonTarget: Int,
        constructionTarget: Int,
        workBuilding: Int? = nil,
        facing: Float? = nil,
        workAnimation: Int? = nil,
        visualAnimation: Int? = nil
    ) {
        self.x = x
        self.y = y
        self.z = z
        self.kind = kind
        self.health = health
        self.enemy = enemy
        self.faction = faction
        self.goal = goal
        self.order = order
        self.attackMove = attackMove
        self.attackTarget = attackTarget
        self.holdPosition = holdPosition
        self.patrolStart = patrolStart
        self.patrolEnd = patrolEnd
        self.resourceTarget = resourceTarget
        self.carrying = carrying
        self.carryingKind = carryingKind
        self.returningResource = returningResource
        self.garrisonedIn = garrisonedIn
        self.garrisonTarget = garrisonTarget
        self.constructionTarget = constructionTarget
        self.workBuilding = workBuilding
        self.facing = facing
        self.workAnimation = workAnimation
        self.visualAnimation = visualAnimation
    }

    fileprivate func validationError(
        unitCount: Int,
        buildingCount: Int,
        resourceCount: Int
    ) -> MultiplayerProtocolError? {
        let floats = [("unit.x", x), ("unit.y", y), ("unit.z", z), ("unit.health", health)]
            + (facing.map { [("unit.facing", $0)] } ?? [])
        if let invalid = floats.first(where: { !$0.1.isFinite }) {
            return .invalidSnapshotValue(invalid.0)
        }
        if let facing, abs(facing) > 10_000 {
            return .invalidSnapshotValue("unit.facing")
        }
        guard validWorldPosition(x: x, y: y, z: z) else {
            return .invalidSnapshotValue("unit.position")
        }
        guard (0...1).contains(health) else {
            return .invalidSnapshotValue("unit.health")
        }
        guard (0..<MultiplayerProtocol.maxUnitKinds).contains(kind) else {
            return .invalidSnapshotValue("unit.kind")
        }
        guard (0..<MultiplayerProtocol.maxSnapshotFactions).contains(faction) else {
            return .invalidSnapshotValue("unit.faction")
        }
        guard validOptionalIndex(attackTarget, count: unitCount),
              validOptionalIndex(resourceTarget, count: resourceCount),
              validOptionalIndex(garrisonedIn, count: buildingCount),
              validOptionalIndex(garrisonTarget, count: buildingCount),
              validOptionalIndex(constructionTarget, count: buildingCount),
              workBuilding.map({ validOptionalIndex($0, count: buildingCount) }) ?? true else {
            return .invalidSnapshotValue("unit.target")
        }
        guard validOptionalIndex(goal, count: MultiplayerProtocol.maxMapCells),
              validOptionalIndex(patrolStart, count: MultiplayerProtocol.maxMapCells),
              validOptionalIndex(patrolEnd, count: MultiplayerProtocol.maxMapCells),
              (MultiplayerProtocol.minimumUnitOrder...MultiplayerProtocol.maxFrame).contains(order),
              (0...MultiplayerProtocol.maxResourceAmount).contains(carrying),
              carryingKind == -1 || (0..<MultiplayerProtocol.maxResourceKinds).contains(carryingKind),
              workAnimation.map({ (0...GameUnitWorkAnimation.woodcut.rawValue).contains($0) }) ?? true,
              visualAnimation.map({ (0...GameUnitVisualAnimation.woodcut.rawValue).contains($0) }) ?? true else {
            return .invalidSnapshotValue("unit.order")
        }
        return nil
    }
}

public struct MultiplayerBuildingState: Codable, Equatable, Sendable {
    public var x: Float
    public var y: Float
    public var z: Float
    public var kind: Int
    public var level: Int
    public var health: Float
    public var enemy: Bool
    public var faction: Int
    public var garrison: [Int]
    public var productionQueue: [Int]
    public var productionTimer: Float
    public var constructionProgress: Float
    public var rotationY: Float
    public var constructionGroup: Int

    public init(
        x: Float,
        y: Float,
        z: Float,
        kind: Int,
        level: Int,
        health: Float,
        enemy: Bool,
        faction: Int,
        garrison: [Int],
        productionQueue: [Int],
        productionTimer: Float,
        constructionProgress: Float,
        rotationY: Float,
        constructionGroup: Int
    ) {
        self.x = x
        self.y = y
        self.z = z
        self.kind = kind
        self.level = level
        self.health = health
        self.enemy = enemy
        self.faction = faction
        self.garrison = garrison
        self.productionQueue = productionQueue
        self.productionTimer = productionTimer
        self.constructionProgress = constructionProgress
        self.rotationY = rotationY
        self.constructionGroup = constructionGroup
    }

    fileprivate func validationError(unitCount: Int) -> MultiplayerProtocolError? {
        let floats = [
            ("building.x", x), ("building.y", y), ("building.z", z),
            ("building.health", health), ("building.productionTimer", productionTimer),
            ("building.constructionProgress", constructionProgress), ("building.rotationY", rotationY)
        ]
        if let invalid = floats.first(where: { !$0.1.isFinite }) {
            return .invalidSnapshotValue(invalid.0)
        }
        guard validWorldPosition(x: x, y: y, z: z) else {
            return .invalidSnapshotValue("building.position")
        }
        guard (0...1).contains(health),
              (0...1).contains(constructionProgress),
              (0...MultiplayerProtocol.maxProductionTimer).contains(productionTimer),
              abs(rotationY) <= 10_000 else {
            return .invalidSnapshotValue("building.state")
        }
        guard (0..<MultiplayerProtocol.maxBuildingKinds).contains(kind),
              (0..<MultiplayerProtocol.maxSnapshotFactions).contains(faction),
              (1...MultiplayerProtocol.maxBuildingLevel).contains(level),
              (-1...MultiplayerProtocol.maxFrame).contains(constructionGroup) else {
            return .invalidSnapshotValue("building.kind")
        }
        if garrison.count > MultiplayerProtocol.maxBuildingGarrison {
            return .tooManySnapshotValues(field: "building.garrison", count: garrison.count)
        }
        if productionQueue.count > MultiplayerProtocol.maxProductionQueue {
            return .tooManySnapshotValues(field: "building.productionQueue", count: productionQueue.count)
        }
        guard garrison.allSatisfy({ (0..<unitCount).contains($0) }),
              productionQueue.allSatisfy({ (0..<MultiplayerProtocol.maxUnitKinds).contains($0) }) else {
            return .invalidSnapshotValue("building.contents")
        }
        return nil
    }
}

public struct MultiplayerResourceState: Codable, Equatable, Sendable {
    public var x: Float
    public var y: Float
    public var z: Float
    public var amount: Int
    public var kind: Int
    public var style: Int

    public init(x: Float, y: Float, z: Float, amount: Int, kind: Int, style: Int) {
        self.x = x
        self.y = y
        self.z = z
        self.amount = amount
        self.kind = kind
        self.style = style
    }

    fileprivate var validationError: MultiplayerProtocolError? {
        guard x.isFinite, y.isFinite, z.isFinite,
              validWorldPosition(x: x, y: y, z: z) else {
            return .invalidSnapshotValue("resource.position")
        }
        guard (0...MultiplayerProtocol.maxResourceAmount).contains(amount),
              (0..<MultiplayerProtocol.maxResourceKinds).contains(kind),
              (0..<MultiplayerProtocol.maxResourceStyles).contains(style) else {
            return .invalidSnapshotValue("resource.kind")
        }
        return nil
    }
}

public struct MultiplayerSnapshot: Codable, Equatable, Sendable {
    public var frame: Int
    public var units: [MultiplayerUnitState]
    public var buildings: [MultiplayerBuildingState]
    public var continuousProductionKinds: [Int]
    public var resourceAmounts: [Int]
    public var resourceStock: [Int]
    public var factionResourceStock: [[Int]]
    public var factionPopulationCaps: [Int]
    public var factionTeams: [Int]
    public var factionRelations: [[Int]]
    public var factionMapKnowledge: [Int]
    public var tributeAgreements: [GameTributeAgreement]
    public var diplomacyMessage: String
    public var unitUpgradeLevels: [Int]
    public var populationCap: Int
    public var resources: [MultiplayerResourceState]
    public var visibilityViewerFaction: Int
    public var visibilityWidth: Int
    public var visibilityHeight: Int
    public var visibility: [UInt8]
    public var researchedTechnologies: [Int]
    public var activeTechnology: Int
    public var technologyResearchRemaining: Float

    public init(
        frame: Int,
        units: [MultiplayerUnitState],
        buildings: [MultiplayerBuildingState],
        continuousProductionKinds: [Int] = [],
        resourceAmounts: [Int],
        resourceStock: [Int],
        factionResourceStock: [[Int]],
        factionPopulationCaps: [Int],
        factionTeams: [Int],
        factionRelations: [[Int]] = [],
        factionMapKnowledge: [Int] = [],
        tributeAgreements: [GameTributeAgreement] = [],
        diplomacyMessage: String = "",
        unitUpgradeLevels: [Int],
        populationCap: Int,
        resources: [MultiplayerResourceState] = [],
        visibilityViewerFaction: Int = -1,
        visibilityWidth: Int = 0,
        visibilityHeight: Int = 0,
        visibility: [UInt8] = [],
        researchedTechnologies: [Int] = [],
        activeTechnology: Int = -1,
        technologyResearchRemaining: Float = 0
    ) {
        self.frame = frame
        self.units = units
        self.buildings = buildings
        self.continuousProductionKinds = continuousProductionKinds
        self.resourceAmounts = resourceAmounts
        self.resourceStock = resourceStock
        self.factionResourceStock = factionResourceStock
        self.factionPopulationCaps = factionPopulationCaps
        self.factionTeams = factionTeams
        self.factionRelations = factionRelations
        self.factionMapKnowledge = factionMapKnowledge
        self.tributeAgreements = tributeAgreements
        self.diplomacyMessage = diplomacyMessage
        self.unitUpgradeLevels = unitUpgradeLevels
        self.populationCap = populationCap
        self.resources = resources
        self.visibilityViewerFaction = visibilityViewerFaction
        self.visibilityWidth = visibilityWidth
        self.visibilityHeight = visibilityHeight
        self.visibility = visibility
        self.researchedTechnologies = researchedTechnologies
        self.activeTechnology = activeTechnology
        self.technologyResearchRemaining = technologyResearchRemaining
    }

    private enum CodingKeys: String, CodingKey {
        case frame
        case units
        case buildings
        case continuousProductionKinds
        case resourceAmounts
        case resourceStock
        case factionResourceStock
        case factionPopulationCaps
        case factionTeams
        case factionRelations
        case factionMapKnowledge
        case tributeAgreements
        case diplomacyMessage
        case unitUpgradeLevels
        case populationCap
        case resources
        case visibilityViewerFaction
        case visibilityWidth
        case visibilityHeight
        case visibility
        case researchedTechnologies
        case activeTechnology
        case technologyResearchRemaining
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        frame = try values.decode(Int.self, forKey: .frame)
        units = try values.decode([MultiplayerUnitState].self, forKey: .units)
        buildings = try values.decode([MultiplayerBuildingState].self, forKey: .buildings)
        continuousProductionKinds = try values.decodeIfPresent(
            [Int].self, forKey: .continuousProductionKinds
        ) ?? []
        resourceAmounts = try values.decode([Int].self, forKey: .resourceAmounts)
        resourceStock = try values.decode([Int].self, forKey: .resourceStock)
        factionResourceStock = try values.decode([[Int]].self, forKey: .factionResourceStock)
        factionPopulationCaps = try values.decode([Int].self, forKey: .factionPopulationCaps)
        factionTeams = try values.decode([Int].self, forKey: .factionTeams)
        factionRelations = try values.decodeIfPresent([[Int]].self, forKey: .factionRelations) ?? []
        factionMapKnowledge = try values.decodeIfPresent([Int].self, forKey: .factionMapKnowledge) ?? []
        tributeAgreements = try values.decodeIfPresent(
            [GameTributeAgreement].self, forKey: .tributeAgreements
        ) ?? []
        diplomacyMessage = try values.decodeIfPresent(String.self, forKey: .diplomacyMessage) ?? ""
        unitUpgradeLevels = try values.decode([Int].self, forKey: .unitUpgradeLevels)
        populationCap = try values.decode(Int.self, forKey: .populationCap)
        resources = try values.decodeIfPresent([MultiplayerResourceState].self, forKey: .resources) ?? []
        visibilityViewerFaction = try values.decodeIfPresent(
            Int.self, forKey: .visibilityViewerFaction
        ) ?? -1
        visibilityWidth = try values.decodeIfPresent(Int.self, forKey: .visibilityWidth) ?? 0
        visibilityHeight = try values.decodeIfPresent(Int.self, forKey: .visibilityHeight) ?? 0
        visibility = try values.decodeIfPresent([UInt8].self, forKey: .visibility) ?? []
        researchedTechnologies = try values.decodeIfPresent([Int].self, forKey: .researchedTechnologies) ?? []
        activeTechnology = try values.decodeIfPresent(Int.self, forKey: .activeTechnology) ?? -1
        technologyResearchRemaining = try values.decodeIfPresent(Float.self, forKey: .technologyResearchRemaining) ?? 0
    }

    public var validationError: MultiplayerProtocolError? {
        if units.count > MultiplayerProtocol.maxSnapshotUnits {
            return .tooManySnapshotUnits(units.count)
        }
        if buildings.count > MultiplayerProtocol.maxSnapshotBuildings {
            return .tooManySnapshotBuildings(buildings.count)
        }
        if continuousProductionKinds.count > buildings.count ||
            continuousProductionKinds.count > MultiplayerProtocol.maxSnapshotBuildings ||
            continuousProductionKinds.contains(where: {
                $0 < -1 || $0 >= MultiplayerProtocol.maxUnitKinds
            }) {
            return .invalidSnapshotValue("continuousProductionKinds")
        }
        if resources.count > MultiplayerProtocol.maxSnapshotResources {
            return .tooManySnapshotResources(resources.count)
        }
        if let visibilityError { return visibilityError }
        let resourceCount = resources.isEmpty ? resourceAmounts.count : resources.count
        if resourceAmounts.count > MultiplayerProtocol.maxSnapshotResources {
            return .tooManySnapshotValues(field: "resourceAmounts", count: resourceAmounts.count)
        }
        if resourceStock.count > MultiplayerProtocol.maxResourceKinds {
            return .tooManySnapshotValues(field: "resourceStock", count: resourceStock.count)
        }
        if factionResourceStock.count > MultiplayerProtocol.maxSnapshotFactions {
            return .tooManySnapshotValues(field: "factionResourceStock", count: factionResourceStock.count)
        }
        if factionResourceStock.contains(where: { $0.count > MultiplayerProtocol.maxResourceKinds }) {
            return .tooManySnapshotValues(field: "factionResourceStock row", count: factionResourceStock.map(\.count).max() ?? 0)
        }
        if factionPopulationCaps.count > MultiplayerProtocol.maxSnapshotFactions {
            return .tooManySnapshotValues(field: "factionPopulationCaps", count: factionPopulationCaps.count)
        }
        if factionTeams.count > MultiplayerProtocol.maxSnapshotFactions {
            return .tooManySnapshotValues(field: "factionTeams", count: factionTeams.count)
        }
        if factionRelations.count > MultiplayerProtocol.maxSnapshotFactions ||
            factionRelations.contains(where: { $0.count > MultiplayerProtocol.maxSnapshotFactions }) {
            return .tooManySnapshotValues(
                field: "factionRelations",
                count: max(factionRelations.count, factionRelations.map(\.count).max() ?? 0)
            )
        }
        if factionRelations.joined().contains(where: { !(0...2).contains($0) }) {
            return .invalidSnapshotValue("factionRelations")
        }
        if factionMapKnowledge.count > MultiplayerProtocol.maxSnapshotFactions ||
            factionMapKnowledge.contains(where: { $0 < 0 || $0 >= (1 << MultiplayerProtocol.maxSnapshotFactions) }) {
            return .invalidSnapshotValue("factionMapKnowledge")
        }
        if tributeAgreements.count > MultiplayerProtocol.maxTributeAgreements {
            return .tooManySnapshotValues(field: "tributeAgreements", count: tributeAgreements.count)
        }
        if tributeAgreements.contains(where: {
            !(0..<MultiplayerProtocol.maxSnapshotFactions).contains($0.payer) ||
                !(0..<MultiplayerProtocol.maxSnapshotFactions).contains($0.recipient) ||
                $0.payer == $0.recipient ||
                !(0..<MultiplayerProtocol.maxResourceKinds).contains($0.resourceKind) ||
                !(1...MultiplayerProtocol.maxResourceAmount).contains($0.amount) ||
                !(0...MultiplayerProtocol.maxFrame).contains($0.nextPaymentFrame)
        }) {
            return .invalidSnapshotValue("tributeAgreements")
        }
        if diplomacyMessage.utf8.count > MultiplayerProtocol.maxDiplomacyMessageBytes {
            return .stringTooLong(field: "diplomacyMessage", count: diplomacyMessage.utf8.count)
        }
        if unitUpgradeLevels.count > MultiplayerProtocol.maxUnitKinds {
            return .tooManySnapshotValues(field: "unitUpgradeLevels", count: unitUpgradeLevels.count)
        }
        if researchedTechnologies.count > 32 ||
            researchedTechnologies.contains(where: { $0 < 0 || $0 >= 32 }) {
            return .invalidSnapshotValue("researchedTechnologies")
        }
        if activeTechnology < -1 || activeTechnology >= 32 ||
            !technologyResearchRemaining.isFinite || technologyResearchRemaining < 0 {
            return .invalidSnapshotValue("technologyResearch")
        }
        let validResourceAmount = 0...MultiplayerProtocol.maxResourceAmount
        if !(0...MultiplayerProtocol.maxFrame).contains(frame) ||
            !(0...MultiplayerProtocol.maxPopulation).contains(populationCap) ||
            resourceAmounts.contains(where: { !validResourceAmount.contains($0) }) ||
            resourceStock.contains(where: { !validResourceAmount.contains($0) }) ||
            factionResourceStock.joined().contains(where: { !validResourceAmount.contains($0) }) ||
            factionPopulationCaps.contains(where: { !(0...MultiplayerProtocol.maxPopulation).contains($0) }) ||
            factionTeams.contains(where: { !(0..<MultiplayerProtocol.maxSnapshotFactions).contains($0) }) ||
            unitUpgradeLevels.contains(where: { !(0...MultiplayerProtocol.maxUnitUpgradeLevel).contains($0) }) {
            return .invalidSnapshotValue("snapshot totals")
        }
        for unit in units {
            if let error = unit.validationError(
                unitCount: units.count,
                buildingCount: buildings.count,
                resourceCount: resourceCount
            ) { return error }
        }
        for building in buildings {
            if let error = building.validationError(unitCount: units.count) { return error }
        }
        if let error = resources.lazy.compactMap(\.validationError).first { return error }
        return nil
    }

    private var visibilityError: MultiplayerProtocolError? {
        if visibility.isEmpty {
            guard visibilityViewerFaction == -1, visibilityWidth == 0, visibilityHeight == 0 else {
                return .invalidSnapshotValue("visibility.empty")
            }
            return nil
        }
        guard visibilityViewerFaction >= 0,
              visibilityViewerFaction < MultiplayerProtocol.maxSnapshotFactions else {
            return .invalidSnapshotValue("visibility.viewerFaction")
        }
        guard visibilityWidth == MultiplayerProtocol.mapGridSize,
              visibilityHeight == MultiplayerProtocol.mapGridSize,
              visibilityWidth == GameRules.gridSize,
              visibilityHeight == GameRules.gridSize else {
            return .invalidSnapshotValue("visibility.dimensions")
        }
        if visibility.count > MultiplayerProtocol.maxMapCells {
            return .tooManySnapshotValues(field: "visibility", count: visibility.count)
        }
        guard visibility.count == visibilityWidth * visibilityHeight else {
            return .invalidSnapshotValue("visibility.count")
        }
        guard visibility.allSatisfy({ $0 <= MultiplayerProtocol.visibilityVisible }) else {
            return .invalidSnapshotValue("visibility.value")
        }
        return nil
    }

    public var isValid: Bool { validationError == nil }
}

private func validOptionalIndex(_ value: Int, count: Int) -> Bool {
    value == -1 || (0..<count).contains(value)
}

private func validWorldPosition(x: Float, y: Float, z: Float) -> Bool {
    abs(x) <= MultiplayerProtocol.terrainHalf &&
        abs(z) <= MultiplayerProtocol.terrainHalf &&
        abs(y) <= MultiplayerProtocol.maxWorldHeight
}

public struct MultiplayerEnvelope: Codable, Equatable, Sendable {
    public var protocolVersion: Int
    public var sequence: UInt32
    public var hello: MultiplayerHello?
    public var welcome: MultiplayerWelcome?
    public var rejection: MultiplayerRejection?
    public var command: MultiplayerCommand?
    public var snapshot: MultiplayerSnapshot?
    public var matchEnd: MultiplayerMatchEnd?

    public init(
        protocolVersion: Int = MultiplayerProtocol.version,
        sequence: UInt32 = 0,
        hello: MultiplayerHello? = nil,
        welcome: MultiplayerWelcome? = nil,
        rejection: MultiplayerRejection? = nil,
        command: MultiplayerCommand? = nil,
        snapshot: MultiplayerSnapshot? = nil,
        matchEnd: MultiplayerMatchEnd? = nil
    ) {
        self.protocolVersion = protocolVersion
        self.sequence = sequence
        self.hello = hello
        self.welcome = welcome
        self.rejection = rejection
        self.command = command
        self.snapshot = snapshot
        self.matchEnd = matchEnd
    }

    public static func makeHello(_ hello: MultiplayerHello, sequence: UInt32 = 0) -> MultiplayerEnvelope {
        MultiplayerEnvelope(sequence: sequence, hello: hello)
    }

    public static func makeWelcome(_ welcome: MultiplayerWelcome, sequence: UInt32 = 0) -> MultiplayerEnvelope {
        MultiplayerEnvelope(sequence: sequence, welcome: welcome)
    }

    public static func makeRejection(_ rejection: MultiplayerRejection, sequence: UInt32 = 0) -> MultiplayerEnvelope {
        MultiplayerEnvelope(sequence: sequence, rejection: rejection)
    }

    public static func makeCommand(_ command: MultiplayerCommand, sequence: UInt32) -> MultiplayerEnvelope {
        MultiplayerEnvelope(sequence: sequence, command: command)
    }

    public static func makeSnapshot(_ snapshot: MultiplayerSnapshot, sequence: UInt32) -> MultiplayerEnvelope {
        MultiplayerEnvelope(sequence: sequence, snapshot: snapshot)
    }

    public static func makeMatchEnd(_ matchEnd: MultiplayerMatchEnd, sequence: UInt32) -> MultiplayerEnvelope {
        MultiplayerEnvelope(sequence: sequence, matchEnd: matchEnd)
    }

    public var validationError: MultiplayerProtocolError? {
        guard protocolVersion == MultiplayerProtocol.version else {
            return .unsupportedVersion(protocolVersion)
        }
        let payloadCount = [hello != nil, welcome != nil, rejection != nil, command != nil, snapshot != nil, matchEnd != nil]
            .filter { $0 }.count
        guard payloadCount == 1 else {
            return .invalidEnvelopePayloadCount(payloadCount)
        }
        if let error = hello?.validationError { return error }
        if let error = welcome?.validationError { return error }
        if let error = rejection?.validationError { return error }
        if let error = command?.validationError { return error }
        if let error = snapshot?.validationError { return error }
        return matchEnd?.validationError
    }

    public var isValid: Bool { validationError == nil }

    public func validate() throws {
        if let validationError {
            throw validationError
        }
    }
}
