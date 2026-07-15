import Foundation
import QuartzCore
import SQLite3
import simd

struct Vertex {
    var position: SIMD4<Float>
    var color: SIMD4<Float>
    var normal: SIMD4<Float>
    init(_ x: Float, _ y: Float, _ z: Float, _ color: SIMD4<Float>, normal: SIMD3<Float> = SIMD3<Float>(0, 1, 0), lit: Bool = false) {
        self.position = SIMD4<Float>(x, y, z, 1)
        self.color = color
        self.normal = SIMD4<Float>(normal.x, normal.y, normal.z, lit ? 1 : 0)
    }
}
struct TexturedVertex {
    var position: SIMD4<Float>
    var uv: SIMD4<Float>
    init(_ x: Float, _ y: Float, _ z: Float, _ u: Float, _ v: Float) {
        self.position = SIMD4<Float>(x, y, z, 1)
        self.uv = SIMD4<Float>(u, v, 0, 0)
    }
}
struct BuildingVertex: Hashable {
    var position: SIMD4<Float>
    var normal: SIMD4<Float>
    var uv: SIMD4<Float>
    init(position: SIMD3<Float>, normal: SIMD3<Float>, uv: SIMD2<Float>) {
        self.position = SIMD4<Float>(position.x, position.y, position.z, 1)
        self.normal = SIMD4<Float>(normal.x, normal.y, normal.z, 0)
        self.uv = SIMD4<Float>(uv.x, uv.y, 0, 0)
    }
}
struct PackedBuildingVertex {
    var px: Float
    var py: Float
    var pz: Float
    var nx: Float
    var ny: Float
    var nz: Float
    var u: Float
    var v: Float
    init(_ vertex: BuildingVertex) {
        px = vertex.position.x
        py = vertex.position.y
        pz = vertex.position.z
        nx = vertex.normal.x
        ny = vertex.normal.y
        nz = vertex.normal.z
        u = vertex.uv.x
        v = vertex.uv.y
    }
}
struct BuildingInstance {
    var offset: SIMD4<Float>
    var tint: SIMD4<Float>
    var construction: SIMD4<Float>
}
struct Uniforms {
    var viewProjection: simd_float4x4
    var offset: SIMD4<Float>
    var lightDirection: SIMD4<Float>
    var cameraPosition: SIMD4<Float>
    var lighting: SIMD4<Float>
}
struct TexturedUniforms {
    var viewProjection: simd_float4x4
    var offset: SIMD4<Float>
    var atlasRect: SIMD4<Float>
    var tint: SIMD4<Float>
}
struct WaterUniforms {
    var viewProjection: simd_float4x4
    var cameraPosition: SIMD4<Float>
    var lightDirection: SIMD4<Float>
    var parameters: SIMD4<Float>
}
struct UnitUniforms {
    var viewProjection: simd_float4x4
    var lightDirection: SIMD4<Float>
    var cameraPosition: SIMD4<Float>
    var parameters: SIMD4<Float>
}
struct TexturedInstance {
    var offset: SIMD4<Float>
    var atlasRect: SIMD4<Float>
}
struct Instance {
    var offset: SIMD4<Float>
    var tint: SIMD4<Float>
}
struct Unit {
    var position = SIMD3<Float>(0, 0, 0)
    var path: [SIMD3<Float>] = []
    var kind = 0
    var selected = false
    var health: Float = 1
    var enemy = false
    var faction = Renderer.playerFaction
    var goal = -1
    var order = 0
    var lastCell = -1
    var waitFrames = 0
    var cooldown: Float = 0
    var attackMove = false
    var attackTarget = -1
    var holdPosition = false
    var patrolStart = -1
    var patrolEnd = -1
    var resourceTarget = -1
    var carrying = 0
    var carryingKind = -1
    var harvestTimer: Float = 0
    var returningResource = false
    var garrisonedIn = -1
    var garrisonTarget = -1
    var constructionTarget = -1
    var workBuilding = -1
    var facing: Float = 0
    var workAnimation: Int = UnitWorkAnimation.none.rawValue
}
struct Building {
    var position = SIMD3<Float>(0, 0, 0)
    var kind = 0
    var level = 1
    var selected = false
    var health: Float = 1
    var enemy = false
    var faction = Renderer.playerFaction
    var cooldown: Float = 0
    var garrison: [Int] = []
    var productionQueue: [Int] = []
    var productionTimer: Float = 0
    var constructionProgress: Float = 1
    var rotationY: Float = 0
    var constructionGroup = -1
}
struct ResourceNode {
    var position = SIMD3<Float>(0, 0, 0)
    var amount = 0
    var kind = 0
    var style = 0
}
struct FactionProfile {
    var name: String
    var subtitle: String
    var summary: String
    var unitNames: [String]
    var banner: SIMD4<Float>
    var darkBanner: SIMD4<Float>
}

enum DiplomaticStatus: Int, CaseIterable {
    case allied = 0
    case neutral = 1
    case hostile = 2

    var label: String {
        switch self {
        case .allied: return "Alleato"
        case .neutral: return "Neutrale"
        case .hostile: return "Ostile"
        }
    }
    var canAttack: Bool { self == .hostile }
    var canTrade: Bool { self == .allied }
}

enum AIDifficulty: Int, CaseIterable {
    case facile = 0
    case medio = 1
    case difficile = 2
    case moltoDifficile = 3

    var label: String {
        switch self {
        case .facile: return "Facile"
        case .medio: return "Medio"
        case .difficile: return "Difficile"
        case .moltoDifficile: return "Molto difficile"
        }
    }

    var thinkInterval: Float {
        [3.0, 2.0, 1.35, 0.9][rawValue]
    }
    var startingResourcesMultiplier: Float {
        [0.7, 1.0, 1.3, 1.8][rawValue]
    }
    var buildTimerMultiplier: Float {
        [1.5, 1.0, 0.7, 0.5][rawValue]
    }
    var attackDistanceThreshold: Float {
        [30, 50, 80, 120][rawValue]
    }
    var minMilitaryForAttack: Int {
        [10, 6, 3, 1][rawValue]
    }
    var incomeMultiplier: Float {
        [0.8, 1.0, 1.2, 1.5][rawValue]
    }
    var attackDelay: Float {
        [60, 30, 15, 5][rawValue]
    }
    var learningRate: Float {
        [0.015, 0.025, 0.035, 0.05][rawValue]
    }
    var startingPopulationCap: Int {
        [50, 80, 110, 150][rawValue]
    }
}

struct FlowSignature: Equatable {
    var goalCount: Int
    var goalHash: Int
    var blockedCount: Int
    var blockedHash: Int
}

final class FPSStats {
    var lastTime = CACurrentMediaTime()
    var globalMin = Float.greatestFiniteMagnitude
    var globalMax: Float = 0
    var globalTotal: Float = 0
    var globalCount: Float = 0
    var recentMin: Float = 0
    var recentMax: Float = 0
    var recentAvg: Float = 0
    var samples: [(time: Double, fps: Float)] = []
    var globalAvg: Float {
        globalCount > 0 ? globalTotal / globalCount : 0
    }
    func tick() -> Float {
        let now = CACurrentMediaTime()
        let dt = max(0.0001, Float(now - lastTime))
        lastTime = now
        let fps = 1 / dt
        globalMin = min(globalMin, fps)
        globalMax = max(globalMax, fps)
        globalTotal += fps
        globalCount += 1
        samples.append((now, fps))
        samples.removeAll { now - $0.time > 10 }
        var recentTotal: Float = 0
        recentMin = Float.greatestFiniteMagnitude
        recentMax = 0
        for sample in samples {
            recentMin = min(recentMin, sample.fps)
            recentMax = max(recentMax, sample.fps)
            recentTotal += sample.fps
        }
        recentAvg = recentTotal / Float(samples.count)
        return dt
    }
}

struct FrameProfilerRow {
    var name: String
    var lastMs: Double
    var avgMs: Double
    var maxMs: Double
}

final class FrameProfiler {
    let order = ["frame", "game", "grid", "workers", "production", "enemyAI", "combat", "flow", "pathPlan", "move", "pathPreview", "terrain", "units", "bars", "fog", "minimap", "encode", "gpu"]
    var frameStart: Double = 0
    var current: [String: Double] = [:]
    var samples: [String: [Double]] = [:]
    let sampleLimit = 120

    func beginFrame() {
        frameStart = CACurrentMediaTime()
        current.removeAll(keepingCapacity: true)
    }

    func start() -> Double {
        CACurrentMediaTime()
    }

    func stop(_ name: String, _ start: Double) {
        current[name, default: 0] += CACurrentMediaTime() - start
    }

    func endFrame() {
        guard frameStart > 0 else { return }
        current["frame", default: 0] += CACurrentMediaTime() - frameStart
        for (name, value) in current {
            recordSample(name, value: value)
        }
        frameStart = 0
    }

    func recordSample(_ name: String, value: Double) {
        var values = samples[name] ?? []
        values.append(value)
        if values.count > sampleLimit {
            values.removeFirst(values.count - sampleLimit)
        }
        samples[name] = values
    }

    func rows() -> [FrameProfilerRow] {
        order.compactMap { name in
            guard let values = samples[name], let last = values.last else { return nil }
            let total = values.reduce(0, +)
            let avg = total / Double(values.count)
            let maxValue = values.max() ?? last
            return FrameProfilerRow(name: name, lastMs: last * 1000, avgMs: avg * 1000, maxMs: maxValue * 1000)
        }
    }
}

struct MatchSample {
    var time: Double
    var faction: String
    var unitsAlive: Int
    var resources: Int
    var unitsKilled: Int
    var exploredPercent: Double
}

struct MatchSummary {
    var dbPath: String
    var reason: String
    var samples: [MatchSample]
}

final class MatchLogger {
    let dbPath: String
    private var db: OpaquePointer?
    private let startedAt = CACurrentMediaTime()
    private var sampleAccumulator: Float = 0
    private var initialPlayerUnits = 0
    private var initialEnemyUnits = 0

    init() {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MiniRTS/Matches", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stamp = MatchLogger.timestamp()
        dbPath = directory.appendingPathComponent("match-\(stamp).sqlite").path
        if sqlite3_open(dbPath, &db) != SQLITE_OK {
            print("SQLite open failed: \(dbPath)")
        }
        createSchema()
    }

    deinit {
        sqlite3_close(db)
    }

    func start(playerUnits: Int, enemyUnits: Int, resources: Int, exploredPercent: Double) {
        initialPlayerUnits = playerUnits
        initialEnemyUnits = enemyUnits
        logEvent(kind: "match_start", faction: "player", subject: "match", detail: dbPath)
        logSample(faction: "player", unitsAlive: playerUnits, resources: resources, unitsKilled: 0, exploredPercent: exploredPercent)
        logSample(faction: "enemy", unitsAlive: enemyUnits, resources: 0, unitsKilled: 0, exploredPercent: 0)
    }

    func tick(dt: Float, playerUnits: Int, enemyUnits: Int, resources: Int, exploredPercent: Double) {
        sampleAccumulator += dt
        guard sampleAccumulator >= 1 else { return }
        sampleAccumulator = 0
        logSnapshot(playerUnits: playerUnits, enemyUnits: enemyUnits, resources: resources, exploredPercent: exploredPercent)
    }

    func finish(reason: String, playerUnits: Int, enemyUnits: Int, resources: Int, exploredPercent: Double) -> MatchSummary {
        logSnapshot(playerUnits: playerUnits, enemyUnits: enemyUnits, resources: resources, exploredPercent: exploredPercent)
        logEvent(kind: "match_end", faction: "player", subject: "match", detail: reason)
        return MatchSummary(dbPath: dbPath, reason: reason, samples: loadSamples())
    }

    func logRecruit(kind: Int, faction: String) {
        logEvent(kind: "recruit", faction: faction, subject: Renderer.unitNames[kind], detail: "unit kind \(kind)")
    }

    func logConstruction(kind: Int) {
        logEvent(kind: "construction", faction: "player", subject: Renderer.buildingNames[kind], detail: "building kind \(kind)")
    }

    func logResourceChange(kind: Int, delta: Int, value: Int) {
        guard delta != 0 else { return }
        let name = Renderer.resourceNames[kind]
        logEvent(kind: "resource_change", faction: "player", subject: name, resource: name, amount: delta, value: value)
    }

    func logResourceNodeChange(kind: Int, delta: Int, value: Int) {
        guard delta != 0 else { return }
        let name = Renderer.resourceNames[kind]
        logEvent(kind: "resource_node_change", faction: "neutral", subject: name, resource: name, amount: delta, value: value)
    }

    func logExplored(percent: Int) {
        logEvent(kind: "map_explored", faction: "player", subject: "map", value: percent, detail: "\(percent)%")
    }

    func logUnitKilled(faction: String, kind: Int, by killerFaction: String) {
        let name = Renderer.unitNames[Renderer.clampedUnitKind(kind)]
        logEvent(kind: "unit_killed", faction: faction, subject: name, detail: "killed_by=\(killerFaction)")
    }

    private func logSnapshot(playerUnits: Int, enemyUnits: Int, resources: Int, exploredPercent: Double) {
        let playerKills = max(0, initialEnemyUnits - enemyUnits)
        let enemyKills = max(0, initialPlayerUnits - playerUnits)
        logSample(faction: "player", unitsAlive: playerUnits, resources: resources, unitsKilled: playerKills, exploredPercent: exploredPercent)
        logSample(faction: "enemy", unitsAlive: enemyUnits, resources: 0, unitsKilled: enemyKills, exploredPercent: 0)
    }

    private func createSchema() {
        execute("""
        CREATE TABLE IF NOT EXISTS events (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            time REAL NOT NULL,
            kind TEXT NOT NULL,
            faction TEXT NOT NULL,
            subject TEXT NOT NULL,
            resource TEXT,
            amount INTEGER,
            value INTEGER,
            detail TEXT
        );
        CREATE TABLE IF NOT EXISTS samples (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            time REAL NOT NULL,
            faction TEXT NOT NULL,
            units_alive INTEGER NOT NULL,
            resources INTEGER NOT NULL,
            units_killed INTEGER NOT NULL,
            explored_percent REAL NOT NULL
        );
        """)
    }

    private func logEvent(kind: String, faction: String, subject: String, resource: String? = nil, amount: Int? = nil, value: Int? = nil, detail: String? = nil) {
        let sql = "INSERT INTO events (time, kind, faction, subject, resource, amount, value, detail) VALUES (?, ?, ?, ?, ?, ?, ?, ?)"
        guard let statement = prepare(sql) else { return }
        sqlite3_bind_double(statement, 1, elapsed())
        bind(kind, to: statement, at: 2)
        bind(faction, to: statement, at: 3)
        bind(subject, to: statement, at: 4)
        bind(resource, to: statement, at: 5)
        bind(amount, to: statement, at: 6)
        bind(value, to: statement, at: 7)
        bind(detail, to: statement, at: 8)
        step(statement)
    }

    private func logSample(faction: String, unitsAlive: Int, resources: Int, unitsKilled: Int, exploredPercent: Double) {
        let sql = "INSERT INTO samples (time, faction, units_alive, resources, units_killed, explored_percent) VALUES (?, ?, ?, ?, ?, ?)"
        guard let statement = prepare(sql) else { return }
        sqlite3_bind_double(statement, 1, elapsed())
        bind(faction, to: statement, at: 2)
        sqlite3_bind_int(statement, 3, Int32(unitsAlive))
        sqlite3_bind_int(statement, 4, Int32(resources))
        sqlite3_bind_int(statement, 5, Int32(unitsKilled))
        sqlite3_bind_double(statement, 6, exploredPercent)
        step(statement)
    }

    private func loadSamples() -> [MatchSample] {
        let sql = "SELECT time, faction, units_alive, resources, units_killed, explored_percent FROM samples ORDER BY id"
        guard let statement = prepare(sql) else { return [] }
        defer { sqlite3_finalize(statement) }
        var samples: [MatchSample] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let faction = String(cString: sqlite3_column_text(statement, 1))
            samples.append(MatchSample(
                time: sqlite3_column_double(statement, 0),
                faction: faction,
                unitsAlive: Int(sqlite3_column_int(statement, 2)),
                resources: Int(sqlite3_column_int(statement, 3)),
                unitsKilled: Int(sqlite3_column_int(statement, 4)),
                exploredPercent: sqlite3_column_double(statement, 5)
            ))
        }
        return samples
    }

    private func prepare(_ sql: String) -> OpaquePointer? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            print("SQLite prepare failed: \(String(cString: sqlite3_errmsg(db)))")
            return nil
        }
        return statement
    }

    private func step(_ statement: OpaquePointer?) {
        if sqlite3_step(statement) != SQLITE_DONE {
            print("SQLite step failed: \(String(cString: sqlite3_errmsg(db)))")
        }
        sqlite3_finalize(statement)
    }

    private func execute(_ sql: String) {
        if sqlite3_exec(db, sql, nil, nil, nil) != SQLITE_OK {
            print("SQLite exec failed: \(String(cString: sqlite3_errmsg(db)))")
        }
    }

    private func bind(_ value: String?, to statement: OpaquePointer?, at index: Int32) {
        guard let value else {
            sqlite3_bind_null(statement, index)
            return
        }
        _ = value.withCString {
            sqlite3_bind_text(statement, index, $0, -1, MatchLogger.sqliteTransient)
        }
    }

    private func bind(_ value: Int?, to statement: OpaquePointer?, at index: Int32) {
        guard let value else {
            sqlite3_bind_null(statement, index)
            return
        }
        sqlite3_bind_int(statement, index, Int32(value))
    }

    private func elapsed() -> Double {
        CACurrentMediaTime() - startedAt
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }

    private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
}
