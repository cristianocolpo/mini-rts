import Foundation

var failures = 0
func check(_ label: String, _ condition: Bool) {
    if condition { return }
    failures += 1
    print("FAIL: \(label)")
}
func eq<T: Equatable>(_ got: T, _ expected: T, _ label: String) {
    if got == expected { return }
    failures += 1
    print("FAIL \(label): got \(got), expected \(expected)")
}

// Simulate unit-like data
struct TestUnit {
    var kind: Int
    var faction: Int
    var health: Float
    var garrisonedIn: Int
    var goal: Int
    var pathCount: Int
    var constructionTarget: Int
    var selected: Bool
}

// Replicate the idle worker detection logic
func isIdleWorker(_ u: TestUnit, playerFaction: Int) -> Bool {
    u.faction == playerFaction && u.health > 0 && u.garrisonedIn < 0 &&
    u.kind == 0 && u.constructionTarget < 0 && u.goal < 0 && u.pathCount == 0
}

func testIdleDetection() {
    let player = 0
    let worker = 0

    let idle = TestUnit(kind: worker, faction: player, health: 1, garrisonedIn: -1, goal: -1, pathCount: 0, constructionTarget: -1, selected: false)
    let busyMoving = TestUnit(kind: worker, faction: player, health: 1, garrisonedIn: -1, goal: 5, pathCount: 1, constructionTarget: -1, selected: false)
    let busyGoal = TestUnit(kind: worker, faction: player, health: 1, garrisonedIn: -1, goal: 5, pathCount: 0, constructionTarget: -1, selected: false)
    let busyPath = TestUnit(kind: worker, faction: player, health: 1, garrisonedIn: -1, goal: -1, pathCount: 1, constructionTarget: -1, selected: false)
    let building = TestUnit(kind: worker, faction: player, health: 1, garrisonedIn: -1, goal: -1, pathCount: 0, constructionTarget: 3, selected: false)
    let enemy = TestUnit(kind: worker, faction: 1, health: 1, garrisonedIn: -1, goal: -1, pathCount: 0, constructionTarget: -1, selected: false)
    let dead = TestUnit(kind: worker, faction: player, health: 0, garrisonedIn: -1, goal: -1, pathCount: 0, constructionTarget: -1, selected: false)
    let garrisoned = TestUnit(kind: worker, faction: player, health: 1, garrisonedIn: 1, goal: -1, pathCount: 0, constructionTarget: -1, selected: false)
    let infantry = TestUnit(kind: 1, faction: player, health: 1, garrisonedIn: -1, goal: -1, pathCount: 0, constructionTarget: -1, selected: false)

    check("idle worker detected", isIdleWorker(idle, playerFaction: player))
    check("moving worker NOT idle", !isIdleWorker(busyMoving, playerFaction: player))
    check("worker with goal NOT idle", !isIdleWorker(busyGoal, playerFaction: player))
    check("worker with path NOT idle", !isIdleWorker(busyPath, playerFaction: player))
    check("building worker NOT idle", !isIdleWorker(building, playerFaction: player))
    check("enemy worker NOT idle (for player)", !isIdleWorker(enemy, playerFaction: player))
    check("dead worker NOT idle", !isIdleWorker(dead, playerFaction: player))
    check("garrisoned worker NOT idle", !isIdleWorker(garrisoned, playerFaction: player))
    check("infantry NOT idle", !isIdleWorker(infantry, playerFaction: player))
}

// Verify ResourceBarView button coordinate math
func testButtonCoords() {
    let barWidth: CGFloat = 674
    var x: CGFloat = 14
    let spacing: CGFloat = 108
    for _ in 0..<4 { x += spacing }
    x += 6

    let buttonStart: CGFloat = 452 // matches 14 + 4*108 + 6
    eq(Int(x), Int(buttonStart), "button start X matches expected")

    let buttonWidth: CGFloat = 108
    let buttonEnd = buttonStart + buttonWidth // 560
    let popStart = buttonStart + 118 // 570

    check("button ends before bar edge", buttonEnd <= barWidth)
    check("pop starts after button", popStart >= buttonEnd)
    check("pop fits in bar", popStart + 100 <= barWidth)
}

print("Running worker selection tests...")
testIdleDetection()
print("Running button layout tests...")
testButtonCoords()

if failures == 0 {
    print("ALL OK")
} else {
    print("\(failures) FAILURE(S)")
    exit(1)
}
