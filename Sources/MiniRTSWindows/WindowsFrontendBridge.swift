import CWindowsFrontend
import MiniRTSCore

struct HUDActionDescriptor {
    let actionID: Int32
    let argument: Int32
    let enabled: Bool
    let label: String
}

func drainFrontendEvents(_ frontend: OpaquePointer) -> [MRTSFrontendEvent] {
    let capacity = 64
    var events: [MRTSFrontendEvent] = []
    var buffer = Array(repeating: MRTSFrontendEvent(), count: capacity)
    while true {
        let count = buffer.withUnsafeMutableBufferPointer {
            mrts_frontend_drain_events(frontend, $0.baseAddress, Int32($0.count))
        }
        guard count > 0 else { break }
        events.append(contentsOf: buffer.prefix(Int(count)))
        if count < Int32(capacity) { break }
    }
    return events
}

func withHUDStrings<Result>(
    status: String,
    network: String,
    selection: String,
    message: String,
    technology: String,
    actions: [HUDActionDescriptor],
    body: (
        UnsafePointer<CChar>,
        UnsafePointer<CChar>,
        UnsafePointer<CChar>,
        UnsafePointer<CChar>,
        UnsafePointer<CChar>,
        UnsafeBufferPointer<MRTSHUDAction>
    ) -> Result
) -> Result {
    status.withCString { statusPointer in
        network.withCString { networkPointer in
            selection.withCString { selectionPointer in
                message.withCString { messagePointer in
                    technology.withCString { technologyPointer in
                        withNativeHUDActions(actions) { actionBuffer in
                            body(
                                statusPointer,
                                networkPointer,
                                selectionPointer,
                                messagePointer,
                                technologyPointer,
                                actionBuffer
                            )
                        }
                    }
                }
            }
        }
    }
}

func withNativeHUDActions<Result>(
    _ descriptors: [HUDActionDescriptor],
    body: (UnsafeBufferPointer<MRTSHUDAction>) -> Result
) -> Result {
    var actions = Array(repeating: MRTSHUDAction(), count: descriptors.count)
    func bindLabel(at index: Int) -> Result {
        guard descriptors.indices.contains(index) else {
            return actions.withUnsafeBufferPointer(body)
        }
        return descriptors[index].label.withCString { labelPointer in
            actions[index].actionID = descriptors[index].actionID
            actions[index].argument = descriptors[index].argument
            actions[index].enabled = descriptors[index].enabled ? 1 : 0
            actions[index].labelUTF8 = labelPointer
            return bindLabel(at: index + 1)
        }
    }
    return bindLabel(at: 0)
}

func nearestIndex(
    _ values: [MultiplayerUnitState], atX x: Float, z: Float, radius: Float,
    matches: (MultiplayerUnitState) -> Bool
) -> Int? {
    var result: Int?
    var bestDistance = radius * radius
    for (index, value) in values.enumerated() where matches(value) {
        let distance = squaredDistance(x, z, value.x, value.z)
        if distance < bestDistance {
            bestDistance = distance
            result = index
        }
    }
    return result
}

func nearestIndex(
    _ values: [MultiplayerBuildingState], atX x: Float, z: Float, radius: Float,
    matches: (MultiplayerBuildingState) -> Bool
) -> Int? {
    var result: Int?
    var bestDistance = radius * radius
    for (index, value) in values.enumerated() where matches(value) {
        let distance = squaredDistance(x, z, value.x, value.z)
        if distance < bestDistance {
            bestDistance = distance
            result = index
        }
    }
    return result
}

func nearestIndex(
    _ values: [MultiplayerResourceState], atX x: Float, z: Float, radius: Float,
    matches: (MultiplayerResourceState) -> Bool
) -> Int? {
    var result: Int?
    var bestDistance = radius * radius
    for (index, value) in values.enumerated() where matches(value) {
        let distance = squaredDistance(x, z, value.x, value.z)
        if distance < bestDistance {
            bestDistance = distance
            result = index
        }
    }
    return result
}

func squaredDistance(_ x0: Float, _ z0: Float, _ x1: Float, _ z1: Float) -> Float {
    let dx = x1 - x0
    let dz = z1 - z0
    return dx * dx + dz * dz
}

func unitVisual(
    _ unit: MultiplayerUnitState,
    unitID: Int,
    selected: Bool,
    factionChoice: Int
) -> MRTSUnitVisual {
    var visual = MRTSUnitVisual()
    visual.x = unit.x
    visual.y = unit.y
    visual.z = unit.z
    visual.health = unit.health
    visual.facing = unit.facing ?? 0
    visual.kind = Int32(clamping: unit.kind)
    let visualFaction = !unit.enemy && unit.faction == GameRules.playerFaction
        ? factionChoice : unit.faction
    visual.faction = Int32(clamping: visualFaction)
    visual.selected = selected ? 1 : 0
    visual.enemy = unit.enemy ? 1 : 0
    visual.animation = Int32(clamping: unit.visualAnimation ?? fallbackVisualAnimation(unit))
    visual.unitID = Int32(clamping: unitID)
    return visual
}

func fallbackVisualAnimation(_ unit: MultiplayerUnitState) -> Int {
    if unit.kind == GameRules.workerKind,
       let work = unit.workAnimation,
       work > GameUnitWorkAnimation.none.rawValue {
        return work + 3
    }
    if unit.attackTarget >= 0 { return GameUnitVisualAnimation.attack.rawValue }
    if unit.goal >= 0 { return GameUnitVisualAnimation.move.rawValue }
    if unit.holdPosition { return GameUnitVisualAnimation.defend.rawValue }
    return GameUnitVisualAnimation.idle.rawValue
}

func buildingVisual(
    _ building: MultiplayerBuildingState,
    selected: Bool,
    factionChoice: Int
) -> MRTSBuildingVisual {
    var visual = MRTSBuildingVisual()
    visual.x = building.x
    visual.y = building.y
    visual.z = building.z
    visual.health = building.health
    visual.constructionProgress = building.constructionProgress
    visual.rotationY = building.rotationY
    visual.kind = Int32(clamping: building.kind)
    let visualFaction = !building.enemy && building.faction == GameRules.playerFaction
        ? factionChoice : building.faction
    visual.faction = Int32(clamping: visualFaction)
    visual.level = Int32(clamping: building.level)
    visual.selected = selected ? 1 : 0
    visual.enemy = building.enemy ? 1 : 0
    visual.constructionGroup = Int32(clamping: building.constructionGroup)
    return visual
}

func resourceVisual(_ resource: MultiplayerResourceState) -> MRTSResourceVisual {
    var visual = MRTSResourceVisual()
    visual.x = resource.x
    visual.y = resource.y
    visual.z = resource.z
    visual.amount = Int32(clamping: resource.amount)
    visual.kind = Int32(clamping: resource.kind)
    visual.style = Int32(clamping: resource.style)
    return visual
}
