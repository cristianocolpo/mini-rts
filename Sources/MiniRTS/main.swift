import AppKit
import MetalKit
import QuartzCore
import simd
struct Vertex {
    var position: SIMD4<Float>
    var color: SIMD4<Float>
    init(_ x: Float, _ y: Float, _ z: Float, _ color: SIMD4<Float>) {
        self.position = SIMD4<Float>(x, y, z, 1)
        self.color = color
    }
}
struct Uniforms {
    var viewProjection: simd_float4x4
    var offset: SIMD4<Float>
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
    var goal = -1
    var order = 0
    var lastCell = -1
    var waitFrames = 0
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
final class FPSGraphView: NSView {
    weak var stats: FPSStats?
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        guard let stats else { return }
        NSColor.black.withAlphaComponent(0.62).setFill()
        bounds.fill()
        drawChart(rect: NSRect(x: 12, y: 20, width: bounds.width - 24, height: 82), title: String(format: "Global   min %.0f   max %.0f   avg %.0f", stats.globalMin, stats.globalMax, stats.globalAvg), min: stats.globalMin, max: stats.globalMax, avg: stats.globalAvg, samples: [])
        drawChart(rect: NSRect(x: 12, y: 122, width: bounds.width - 24, height: 82), title: String(format: "Last 10s  min %.0f   max %.0f   avg %.0f", stats.recentMin, stats.recentMax, stats.recentAvg), min: stats.recentMin, max: stats.recentMax, avg: stats.recentAvg, samples: stats.samples.map { $0.fps })
    }
    func drawChart(rect: NSRect, title: String, min: Float, max: Float, avg: Float, samples: [Float]) {
        NSColor.white.setStroke()
        NSBezierPath(rect: rect).stroke()
        title.draw(at: NSPoint(x: rect.minX, y: rect.minY - 16), withAttributes: textStyle(.white))
        let top = Swift.max(max, 90)
        drawLevel(rect: rect, value: max, top: top, color: .systemRed)
        drawLevel(rect: rect, value: avg, top: top, color: .systemYellow)
        drawLevel(rect: rect, value: min, top: top, color: .systemGreen)
        guard samples.count > 1 else { return }
        let path = NSBezierPath()
        for i in samples.indices {
            let x = rect.minX + CGFloat(i) / CGFloat(samples.count - 1) * rect.width
            let y = rect.maxY - CGFloat(Swift.min(samples[i], top) / top) * rect.height
            if i == 0 {
                path.move(to: NSPoint(x: x, y: y))
            } else {
                path.line(to: NSPoint(x: x, y: y))
            }
        }
        NSColor.systemCyan.setStroke()
        path.lineWidth = 2
        path.stroke()
    }
    func drawLevel(rect: NSRect, value: Float, top: Float, color: NSColor) {
        let y = rect.maxY - CGFloat(Swift.min(value, top) / top) * rect.height
        let path = NSBezierPath()
        path.move(to: NSPoint(x: rect.minX, y: y))
        path.line(to: NSPoint(x: rect.maxX, y: y))
        color.withAlphaComponent(0.7).setStroke(); path.stroke()
    }
    func textStyle(_ color: NSColor) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular), .foregroundColor: color]
    }
}
final class UnitSummaryView: NSView {
    weak var renderer: Renderer?
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        guard renderer != nil else { return }
        NSColor.black.withAlphaComponent(0.58).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        for kind in 0..<Renderer.unitTypeCount {
            drawCard(kind: kind, rect: cardRect(kind))
        }
    }
    func cardRect(_ kind: Int) -> NSRect {
        let gap: CGFloat = 10
        let inner = bounds.insetBy(dx: 12, dy: 12)
        let w = (inner.width - gap * CGFloat(Renderer.unitTypeCount - 1)) / CGFloat(Renderer.unitTypeCount)
        return NSRect(x: inner.minX + CGFloat(kind) * (w + gap), y: inner.minY, width: w, height: inner.height)
    }
    func drawCard(kind: Int, rect: NSRect) {
        guard let renderer else { return }
        let selected = renderer.selectedCount(kind: kind) > 0
        let path = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
        NSColor(white: selected ? 0.20 : 0.12, alpha: 0.92).setFill(); path.fill()
        (selected ? NSColor.systemYellow : NSColor(white: 0.38, alpha: 1)).setStroke()
        path.lineWidth = selected ? 2 : 1; path.stroke()
        Renderer.cardColor(kind).setFill()
        NSBezierPath(roundedRect: NSRect(x: rect.minX + 12, y: rect.minY + 16, width: 26, height: 26), xRadius: 5, yRadius: 5).fill()
        Renderer.unitNames[kind].draw(at: NSPoint(x: rect.minX + 48, y: rect.minY + 14), withAttributes: textStyle(.white, 13, .semibold))
        "\(renderer.unitCount(kind: kind))".draw(at: NSPoint(x: rect.maxX - 40, y: rect.minY + 10), withAttributes: textStyle(.white, 14, .bold))
        "sel \(renderer.selectedCount(kind: kind))".draw(at: NSPoint(x: rect.minX + 48, y: rect.minY + 38), withAttributes: textStyle(NSColor(white: 0.75, alpha: 1), 11, .regular))
    }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        for kind in 0..<Renderer.unitTypeCount where cardRect(kind).contains(point) {
            renderer?.selectUnitType(kind)
            needsDisplay = true
            break
        }
    }
    func textStyle(_ color: NSColor, _ size: CGFloat, _ weight: NSFont.Weight) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]
    }
}
final class GameView: MTKView {
    weak var renderer: Renderer?
    var dragStart: NSPoint?
    var dragToggle = false
    var selectionBox: NSView?
    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with event: NSEvent) {
        dragStart = convert(event.locationInWindow, from: nil)
        dragToggle = event.modifierFlags.contains(.shift)
        selectionBox?.removeFromSuperview(); selectionBox = nil
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let rect = dragRect(start, convert(event.locationInWindow, from: nil))
        guard max(rect.width, rect.height) > 6 else { return }
        if selectionBox == nil {
            let box = NSView(frame: rect)
            box.wantsLayer = true
            box.layer?.borderWidth = 1
            box.layer?.borderColor = NSColor.systemYellow.cgColor
            box.layer?.backgroundColor = NSColor.systemYellow.withAlphaComponent(0.16).cgColor
            addSubview(box)
            selectionBox = box
        }
        selectionBox?.frame = rect
    }
    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let start = dragStart else { return }
        let rect = dragRect(start, point)
        selectionBox?.removeFromSuperview(); selectionBox = nil; dragStart = nil
        max(rect.width, rect.height) > 6 ? renderer?.selectUnits(in: rect, size: bounds.size, additive: dragToggle) : renderer?.click(at: point, in: bounds.size, toggle: dragToggle)
    }
    func dragRect(_ a: NSPoint, _ b: NSPoint) -> NSRect {
        NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
    override func keyDown(with event: NSEvent) { renderer?.setKey(event.charactersIgnoringModifiers, down: true) }
    override func keyUp(with event: NSEvent) { renderer?.setKey(event.charactersIgnoringModifiers, down: false) }
}
final class Renderer: NSObject, MTKViewDelegate {
    static let terrainHalf: Float = 96
    static let gridSize = 192
    static let cellCount = gridSize * gridSize
    static let cellSize = terrainHalf * 2 / Float(gridSize)
    static let unitCount = 480
    static let unitTypeCount = 4
    static let unitNames = ["Scout", "Fanteria", "Assedio", "Supporto"]
    static let planHorizon = 9
    static let maxPlansPerFrame = 240
    static let pathRefreshFrames = 12
    static let inFlightBuffers = 3
    let device: MTLDevice
    let commandQueue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    let depthState: MTLDepthStencilState
    let planeBuffer: MTLBuffer
    let gridBuffer: MTLBuffer
    let gridVertexCount: Int
    let unitCubeBuffer: MTLBuffer
    let obstacleCubeBuffer: MTLBuffer
    let zeroInstanceBuffer: MTLBuffer
    let obstacleInstanceBuffer: MTLBuffer
    let unitInstanceBuffers: [MTLBuffer]
    let obstacleCells: [Int]
    var pathBuffer: MTLBuffer?
    var pathVertexCount = 0
    var unitInstanceCount = 0
    var unitInstances: [Instance] = []
    var units: [Unit]
    var flows: [Int: [Int]] = [:]
    var nextOrder = 1
    var frameIndex = 0
    var cameraCenter = SIMD3<Float>(0, 0, 0)
    var cameraYaw: Float = 0
    var keys = Set<String>()
    var fpsStats = FPSStats()
    weak var fpsGraph: FPSGraphView?
    weak var unitSummary: UnitSummaryView?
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
        pipelineDescriptor.depthAttachmentPixelFormat = view.depthStencilPixelFormat
        self.pipeline = try! device.makeRenderPipelineState(descriptor: pipelineDescriptor)
        let depthDescriptor = MTLDepthStencilDescriptor()
        depthDescriptor.depthCompareFunction = .lessEqual
        depthDescriptor.isDepthWriteEnabled = true
        self.depthState = device.makeDepthStencilState(descriptor: depthDescriptor)!
        let plane = Renderer.makePlane()
        let grid = Renderer.makeGrid()
        let unitCube = Renderer.makeUnitCube()
        let obstacleCube = Renderer.makeObstacleCube()
        let obstacles = Renderer.makeObstacleCells()
        let units = Renderer.makeUnits(blocked: Set(obstacles))
        let zeroOffset = [Instance(offset: SIMD4<Float>(0, 0, 0, 0), tint: SIMD4<Float>(1, 1, 1, 1))]
        let obstacleOffsets = obstacles.map { cell -> Instance in
            let center = Renderer.cellCenter(cell)
            return Instance(offset: SIMD4<Float>(center.x, center.y, center.z, 0), tint: SIMD4<Float>(1, 1, 1, 1))
        }
        self.planeBuffer = device.makeBuffer(bytes: plane, length: MemoryLayout<Vertex>.stride * plane.count)!
        self.gridVertexCount = grid.count
        self.gridBuffer = device.makeBuffer(bytes: grid, length: MemoryLayout<Vertex>.stride * grid.count)!
        self.unitCubeBuffer = device.makeBuffer(bytes: unitCube, length: MemoryLayout<Vertex>.stride * unitCube.count)!
        self.obstacleCubeBuffer = device.makeBuffer(bytes: obstacleCube, length: MemoryLayout<Vertex>.stride * obstacleCube.count)!
        self.zeroInstanceBuffer = device.makeBuffer(bytes: zeroOffset, length: MemoryLayout<Instance>.stride)!
        self.obstacleInstanceBuffer = device.makeBuffer(bytes: obstacleOffsets, length: MemoryLayout<Instance>.stride * obstacleOffsets.count)!
        self.unitInstanceBuffers = (0..<Renderer.inFlightBuffers).map { _ in device.makeBuffer(length: MemoryLayout<Instance>.stride * units.count)! }
        self.obstacleCells = obstacles
        self.units = units
        super.init()
        unitInstances.reserveCapacity(units.count)
    }
    static func makePlane() -> [Vertex] {
        let h = terrainHalf
        let color = SIMD4<Float>(0.12, 0.18, 0.14, 1)
        return [
            Vertex(-h, 0, -h, color), Vertex(h, 0, -h, color), Vertex(-h, 0, h, color),
            Vertex(h, 0, -h, color), Vertex(h, 0, h, color), Vertex(-h, 0, h, color)
        ]
    }
    static func makeGrid() -> [Vertex] {
        let color = SIMD4<Float>(0.22, 0.32, 0.26, 1)
        var vertices: [Vertex] = []
        for i in 0...gridSize {
            let p = -terrainHalf + Float(i) * cellSize
            vertices.append(Vertex(p, 0.02, -terrainHalf, color))
            vertices.append(Vertex(p, 0.02, terrainHalf, color))
            vertices.append(Vertex(-terrainHalf, 0.02, p, color))
            vertices.append(Vertex(terrainHalf, 0.02, p, color))
        }
        return vertices
    }
    static func makeUnitCube() -> [Vertex] {
        makeBox(half: 0.22, height: 0.45, top: SIMD4<Float>(1, 1, 1, 1), side: SIMD4<Float>(0.58, 0.66, 0.74, 1))
    }
    static func unitTopColor(_ kind: Int) -> SIMD4<Float> {
        [SIMD4<Float>(0.42, 0.72, 0.95, 1), SIMD4<Float>(0.50, 0.84, 0.48, 1), SIMD4<Float>(0.95, 0.48, 0.32, 1), SIMD4<Float>(0.76, 0.56, 0.96, 1)][kind]
    }
    static func unitSideColor(_ kind: Int) -> SIMD4<Float> {
        [SIMD4<Float>(0.24, 0.48, 0.72, 1), SIMD4<Float>(0.24, 0.56, 0.28, 1), SIMD4<Float>(0.62, 0.25, 0.18, 1), SIMD4<Float>(0.42, 0.30, 0.68, 1)][kind]
    }
    static func cardColor(_ kind: Int) -> NSColor {
        let c = unitTopColor(kind)
        return NSColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
    }
    static func unitTint(kind: Int, selected: Bool) -> SIMD4<Float> {
        selected ? mix(unitTopColor(kind), SIMD4<Float>(1.0, 0.86, 0.20, 1), 0.35) : unitTopColor(kind)
    }
    static func mix(_ a: SIMD4<Float>, _ b: SIMD4<Float>, _ t: Float) -> SIMD4<Float> {
        a * (1 - t) + b * t
    }
    static func makeObstacleCube() -> [Vertex] {
        let top = SIMD4<Float>(0.38, 0.34, 0.30, 1)
        let side = SIMD4<Float>(0.20, 0.18, 0.17, 1)
        return makeBox(half: cellSize * 0.45, height: 0.65, top: top, side: side)
    }
    static func makeBox(half h: Float, height y: Float, top: SIMD4<Float>, side: SIMD4<Float>) -> [Vertex] {
        var v: [Vertex] = []
        func face(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>, _ color: SIMD4<Float>) {
            v += [
                Vertex(a.x, a.y, a.z, color), Vertex(b.x, b.y, b.z, color), Vertex(c.x, c.y, c.z, color),
                Vertex(b.x, b.y, b.z, color), Vertex(d.x, d.y, d.z, color), Vertex(c.x, c.y, c.z, color)
            ]
        }
        face(SIMD3(-h, 0, h), SIMD3(h, 0, h), SIMD3(-h, y, h), SIMD3(h, y, h), side)
        face(SIMD3(h, 0, -h), SIMD3(-h, 0, -h), SIMD3(h, y, -h), SIMD3(-h, y, -h), side)
        face(SIMD3(-h, 0, -h), SIMD3(-h, 0, h), SIMD3(-h, y, -h), SIMD3(-h, y, h), side)
        face(SIMD3(h, 0, h), SIMD3(h, 0, -h), SIMD3(h, y, h), SIMD3(h, y, -h), side)
        face(SIMD3(-h, y, h), SIMD3(h, y, h), SIMD3(-h, y, -h), SIMD3(h, y, -h), top)
        face(SIMD3(-h, 0, -h), SIMD3(h, 0, -h), SIMD3(-h, 0, h), SIMD3(h, 0, h), side)
        return v
    }
    static func makeObstacleCells() -> [Int] {
        var cells: [Int] = []
        for r in [(90, 78, 3, 34), (104, 92, 34, 3), (60, 116, 28, 3), (138, 60, 3, 26), (44, 72, 32, 3), (128, 124, 32, 3)] {
            for z in r.1..<(r.1 + r.3) { for x in r.0..<(r.0 + r.2) { cells.append(index(x: x, z: z)) } }
        }
        return cells
    }
    static func makeUnits(blocked: Set<Int>) -> [Unit] {
        var units: [Unit] = []
        let start = gridSize / 2 - 16
        for z in start..<(start + 32) {
            for x in start..<(start + 32) {
                let cell = index(x: x, z: z)
                if !blocked.contains(cell) {
                    units.append(Unit(position: cellCenter(cell), path: [], kind: units.count % unitTypeCount, selected: false))
                    if units.count == unitCount { return units }
                }
            }
        }
        return units
    }
    static func index(x: Int, z: Int) -> Int {
        z * gridSize + x
    }
    static func cellX(_ index: Int) -> Int {
        index % gridSize
    }
    static func cellZ(_ index: Int) -> Int {
        index / gridSize
    }
    static func cellCenter(_ index: Int) -> SIMD3<Float> {
        let x = -terrainHalf + (Float(cellX(index)) + 0.5) * cellSize
        let z = -terrainHalf + (Float(cellZ(index)) + 0.5) * cellSize
        return SIMD3<Float>(x, 0, z)
    }
    static func cellFor(_ point: SIMD3<Float>) -> Int {
        let x = min(gridSize - 1, max(0, Int((point.x + terrainHalf) / cellSize)))
        let z = min(gridSize - 1, max(0, Int((point.z + terrainHalf) / cellSize)))
        return index(x: x, z: z)
    }
    static func neighbors(of index: Int) -> [Int] {
        var cells: [Int] = []
        appendNeighbors(of: index, to: &cells)
        return cells
    }
    static func appendNeighbors(of index: Int, to cells: inout [Int]) {
        let x = cellX(index)
        let z = cellZ(index)
        if x > 0 { cells.append(Renderer.index(x: x - 1, z: z)) }
        if x < gridSize - 1 { cells.append(Renderer.index(x: x + 1, z: z)) }
        if z > 0 { cells.append(Renderer.index(x: x, z: z - 1)) }
        if z < gridSize - 1 { cells.append(Renderer.index(x: x, z: z + 1)) }
    }
    func setKey(_ text: String?, down: Bool) {
        guard let key = text?.lowercased(), ["w", "a", "s", "d", "q", "e"].contains(key) else {
            return
        }
        if down {
            keys.insert(key)
        } else {
            keys.remove(key)
        }
    }
    func click(at point: NSPoint, in size: CGSize, toggle: Bool) {
        guard size.width > 0, size.height > 0 else {
            return
        }
        let ray = makeRay(from: point, in: size)
        if let index = hitUnit(origin: ray.origin, direction: ray.direction) {
            if toggle {
                units[index].selected.toggle()
            } else {
                for i in units.indices { units[i].selected = i == index }
            }
            updatePathBuffer()
            unitSummary?.needsDisplay = true
            return
        }
        if units.contains(where: { $0.selected }),
           let target = rayHitsPlane(origin: ray.origin, direction: ray.direction) {
            setGroupPath(to: target)
        }
    }
    func selectUnits(in rect: NSRect, size: CGSize, additive: Bool) {
        let vp = viewProjection(aspect: Float(size.width / size.height))
        if !additive { for i in units.indices { units[i].selected = false } }
        for i in units.indices {
            if rect.contains(project(units[i].position, size: size, viewProjection: vp)) {
                units[i].selected = true
            }
        }
        updatePathBuffer()
        unitSummary?.needsDisplay = true
    }
    func selectUnitType(_ kind: Int) {
        for i in units.indices { units[i].selected = units[i].kind == kind }
        updatePathBuffer()
        unitSummary?.needsDisplay = true
    }
    func unitCount(kind: Int) -> Int {
        units.reduce(0) { $0 + ($1.kind == kind ? 1 : 0) }
    }
    func selectedCount(kind: Int) -> Int {
        units.reduce(0) { $0 + ($1.kind == kind && $1.selected ? 1 : 0) }
    }
    func project(_ p: SIMD3<Float>, size: CGSize, viewProjection: simd_float4x4) -> NSPoint {
        let clip = viewProjection * SIMD4<Float>(p.x, 0.25, p.z, 1)
        return NSPoint(
            x: CGFloat((clip.x / clip.w + 1) * 0.5) * size.width,
            y: CGFloat((clip.y / clip.w + 1) * 0.5) * size.height
        )
    }
    func makeRay(from point: NSPoint, in size: CGSize) -> (origin: SIMD3<Float>, direction: SIMD3<Float>) {
        let aspect = Float(size.width / size.height)
        let viewHeight: Float = 44
        let viewWidth = viewHeight * aspect
        let ndcX = Float(point.x / size.width) * 2 - 1
        let ndcY = Float(point.y / size.height) * 2 - 1
        let basis = cameraBasis()
        let origin = basis.eye + basis.right * ndcX * viewWidth * 0.5 + basis.up * ndcY * viewHeight * 0.5
        return (origin, basis.forward)
    }
    func hitUnit(origin: SIMD3<Float>, direction: SIMD3<Float>) -> Int? {
        var bestIndex: Int?
        var bestDistance = Float.greatestFiniteMagnitude
        for i in units.indices {
            if let distance = rayHitsBox(origin: origin, direction: direction, center: units[i].position),
               distance < bestDistance {
                bestIndex = i
                bestDistance = distance
            }
        }
        return bestIndex
    }
    func rayHitsBox(origin: SIMD3<Float>, direction: SIMD3<Float>, center: SIMD3<Float>) -> Float? {
        let h: Float = 0.25
        let minBox = center + SIMD3<Float>(-h, 0, -h)
        let maxBox = center + SIMD3<Float>(h, 0.5, h)
        var tMin = -Float.greatestFiniteMagnitude
        var tMax = Float.greatestFiniteMagnitude
        for i in 0..<3 {
            if abs(direction[i]) < 0.0001 {
                if origin[i] < minBox[i] || origin[i] > maxBox[i] { return nil }
            } else {
                var near = (minBox[i] - origin[i]) / direction[i]
                var far = (maxBox[i] - origin[i]) / direction[i]
                if near > far { swap(&near, &far) }
                tMin = max(tMin, near)
                tMax = min(tMax, far)
                if tMin > tMax { return nil }
            }
        }
        return tMax >= 0 ? max(0, tMin) : nil
    }
    func rayHitsPlane(origin: SIMD3<Float>, direction: SIMD3<Float>) -> SIMD3<Float>? {
        guard abs(direction.y) > 0.0001 else {
            return nil
        }
        let t = -origin.y / direction.y
        guard t >= 0 else {
            return nil
        }
        var hit = origin + direction * t
        hit.x = min(Renderer.terrainHalf - 0.5, max(-Renderer.terrainHalf + 0.5, hit.x))
        hit.y = 0
        hit.z = min(Renderer.terrainHalf - 0.5, max(-Renderer.terrainHalf + 0.5, hit.z))
        return hit
    }
    func setGroupPath(to target: SIMD3<Float>) {
        let selected = units.indices.filter { units[$0].selected }.sorted {
            simd_distance(units[$0].position, target) < simd_distance(units[$1].position, target)
        }
        let selectedSet = Set(selected)
        let order = nextOrder
        nextOrder += 1
        var reserved = Set(obstacleCells)
        for i in units.indices {
            reserved.insert(Renderer.cellFor(units[i].position))
            if let next = units[i].path.first, !selectedSet.contains(i) { reserved.insert(Renderer.cellFor(next)) }
            if units[i].goal >= 0 && !selectedSet.contains(i) { reserved.insert(units[i].goal) }
        }
        for i in selected {
            guard let goal = nearestFreeCell(to: Renderer.cellFor(target), reserved: reserved) else { continue }
            units[i].goal = goal
            units[i].order = order
            units[i].lastCell = -1
            units[i].waitFrames = 0
            units[i].path = []
            reserved.insert(goal)
        }
        rebuildFlows()
        updatePathBuffer()
    }
    func rebuildFlows() {
        var goalsByOrder: [Int: [Int]] = [:]
        for unit in units where unit.goal >= 0 { goalsByOrder[unit.order, default: []].append(unit.goal) }
        flows.removeAll(keepingCapacity: true)
        for (order, goals) in goalsByOrder {
            var blocked = Set(obstacleCells)
            for unit in units where unit.goal < 0 {
                blocked.insert(Renderer.cellFor(unit.position))
                if let next = unit.path.first { blocked.insert(Renderer.cellFor(next)) }
            }
            flows[order] = makeFlow(goals: goals, blocked: blocked)
        }
    }
    func makeFlow(goals: [Int], blocked: Set<Int>) -> [Int] {
        var flow = Array(repeating: Int.max, count: Renderer.cellCount)
        var queue: [Int] = []
        var nexts: [Int] = []
        nexts.reserveCapacity(4)
        var head = 0
        for goal in goals where !blocked.contains(goal) { flow[goal] = 0; queue.append(goal) }
        while head < queue.count {
            let current = queue[head]
            head += 1
            nexts.removeAll(keepingCapacity: true)
            Renderer.appendNeighbors(of: current, to: &nexts)
            for next in nexts where flow[next] == Int.max && !blocked.contains(next) {
                flow[next] = flow[current] + 1
                queue.append(next)
            }
        }
        return flow
    }
    func nearestFreeCell(to goal: Int, reserved: Set<Int>) -> Int? {
        var queue = [goal]
        var seen: Set<Int> = [goal]
        var head = 0
        while head < queue.count {
            let cell = queue[head]
            head += 1
            if !reserved.contains(cell) { return cell }
            for next in Renderer.neighbors(of: cell) where !seen.contains(next) {
                seen.insert(next)
                queue.append(next)
            }
        }
        return nil
    }
    func nextFlowCell(from cell: Int, reserved: [Int: Int], flow: [Int], goal: Int, avoid: Int) -> Int? {
        var best = cell
        var bestCost = flow[cell]
        var bestGoalDistance = Int.max
        var nexts: [Int] = []
        Renderer.appendNeighbors(of: cell, to: &nexts)
        for next in nexts where next != avoid && flow[next] < flow[cell] && reserved[next] == nil {
            let distance = abs(Renderer.cellX(next) - Renderer.cellX(goal)) + abs(Renderer.cellZ(next) - Renderer.cellZ(goal))
            guard flow[next] < bestCost || (flow[next] == bestCost && distance < bestGoalDistance) else { continue }
            best = next
            bestCost = flow[next]
            bestGoalDistance = distance
        }
        return best == cell ? nil : best
    }
    func approachCost(_ i: Int) -> Int {
        guard let flow = flows[units[i].order] else { return Int.max }
        let cell = Renderer.cellFor(units[i].position)
        var best = flow[cell]
        var nexts: [Int] = []
        Renderer.appendNeighbors(of: cell, to: &nexts)
        for next in nexts { best = min(best, flow[next]) }
        return best
    }
    func stateKey(_ cell: Int, _ time: Int) -> Int { time * Renderer.cellCount + cell }
    func edgeKey(_ from: Int, _ to: Int, _ time: Int) -> Int {
        (time * Renderer.cellCount + from) * Renderer.cellCount + to
    }
    func reserve(_ key: Int, in table: inout [Int: Int], delta: Int) {
        let count = (table[key] ?? 0) + delta
        table[key] = count > 0 ? count : nil
    }
    func reservePath(unit: Unit, cells: [Int], holdFinal: Bool, states: inout [Int: Int], edges: inout [Int: Int], delta: Int) {
        var previous = Renderer.cellFor(unit.position)
        reserve(stateKey(previous, 0), in: &states, delta: delta)
        for t in 1...Renderer.planHorizon {
            if t > cells.count && !holdFinal { break }
            let cell = t <= cells.count ? cells[t - 1] : previous
            reserve(stateKey(cell, t), in: &states, delta: delta)
            reserve(edgeKey(previous, cell, t - 1), in: &edges, delta: delta)
            previous = cell
        }
    }
    func planWaitingUnits() {
        for i in units.indices {
            units[i].waitFrames = units[i].goal >= 0 && units[i].path.isEmpty ? units[i].waitFrames + 1 : 0
        }
        let waiting = units.indices.filter { units[$0].goal >= 0 && units[$0].path.isEmpty }.sorted {
            if units[$0].waitFrames != units[$1].waitFrames { return units[$0].waitFrames > units[$1].waitFrames }
            return approachCost($0) < approachCost($1)
        }
        guard !waiting.isEmpty else { return }
        var states: [Int: Int] = [:]
        var edges: [Int: Int] = [:]
        var reservedCells: [Int: Int] = [:]
        for i in units.indices {
            let cells = units[i].path.prefix(Renderer.planHorizon).map { Renderer.cellFor($0) }
            reservePath(unit: units[i], cells: Array(cells), holdFinal: true, states: &states, edges: &edges, delta: 1)
            reserve(Renderer.cellFor(units[i].position), in: &reservedCells, delta: 1)
            if let next = units[i].path.first { reserve(Renderer.cellFor(next), in: &reservedCells, delta: 1) }
        }
        var fullPlans = 0
        for i in waiting {
            let current = Renderer.cellFor(units[i].position)
            reserve(current, in: &reservedCells, delta: -1)
            reservePath(unit: units[i], cells: [], holdFinal: true, states: &states, edges: &edges, delta: -1)
            var path: [Int] = []
            if fullPlans < Renderer.maxPlansPerFrame {
                path = cooperativePath(for: i, states: states, edges: edges, avoidBacktrack: true)
                    ?? cooperativePath(for: i, states: states, edges: edges, avoidBacktrack: false)
                    ?? []
                fullPlans += 1
            }
            if path.isEmpty, let flow = flows[units[i].order],
               let next = nextFlowCell(from: current, reserved: reservedCells, flow: flow, goal: units[i].goal, avoid: units[i].lastCell) {
                path = [next]
            }
            if !path.isEmpty {
                units[i].waitFrames = 0
                units[i].path = path.map { Renderer.cellCenter($0) }
                reserve(path[0], in: &reservedCells, delta: 1)
            } else {
                reserve(current, in: &reservedCells, delta: 1)
            }
            reservePath(unit: units[i], cells: path, holdFinal: true, states: &states, edges: &edges, delta: 1)
        }
    }
    func cooperativePath(for i: Int, states: [Int: Int], edges: [Int: Int], avoidBacktrack: Bool) -> [Int]? {
        guard let flow = flows[units[i].order] else { return nil }
        let start = Renderer.cellFor(units[i].position)
        let goal = units[i].goal
        var queue = [(cell: start, time: 0)]
        var seen: Set<Int> = [stateKey(start, 0)]
        var parent: [Int: Int] = [:]
        var bestKey = stateKey(start, 0)
        var bestCost = flow[start]
        var bestTime = 0
        var head = 0
        var moves: [Int] = []
        moves.reserveCapacity(5)
        while head < queue.count {
            let node = queue[head]
            head += 1
            let key = stateKey(node.cell, node.time)
            if flow[node.cell] < bestCost || (flow[node.cell] == bestCost && node.time < bestTime) {
                bestKey = key; bestCost = flow[node.cell]; bestTime = node.time
            }
            if node.cell == goal { bestKey = key; break }
            guard node.time < Renderer.planHorizon else { continue }
            func moveScore(_ cell: Int) -> Int {
                let cost = flow[cell]
                return cell == node.cell && cost < Int.max - 3 ? cost + 3 : cost
            }
            moves.removeAll(keepingCapacity: true)
            moves.append(node.cell)
            Renderer.appendNeighbors(of: node.cell, to: &moves)
            moves.sort {
                let fa = moveScore($0)
                let fb = moveScore($1)
                if fa != fb { return fa < fb }
                let da = abs(Renderer.cellX($0) - Renderer.cellX(goal)) + abs(Renderer.cellZ($0) - Renderer.cellZ(goal))
                let db = abs(Renderer.cellX($1) - Renderer.cellX(goal)) + abs(Renderer.cellZ($1) - Renderer.cellZ(goal))
                return da < db
            }
            for next in moves {
                if next == units[i].lastCell && avoidBacktrack && node.time == 0 { continue }
                if next != node.cell && flow[next] == Int.max { continue }
                let nextKey = stateKey(next, node.time + 1)
                if states[nextKey] != nil || edges[edgeKey(next, node.cell, node.time)] != nil { continue }
                if seen.insert(nextKey).inserted {
                    parent[nextKey] = key
                    queue.append((next, node.time + 1))
                }
            }
        }
        guard bestKey != stateKey(start, 0) else { return nil }
        var cells: [Int] = []
        var key = bestKey
        while let previous = parent[key] {
            cells.append(key % Renderer.cellCount)
            key = previous
        }
        return cells.reversed()
    }
    func finishUnit(_ i: Int, at cell: Int) {
        let oldGoal = units[i].goal
        let order = units[i].order
        if cell != oldGoal {
            for j in units.indices where j != i && units[j].order == order && units[j].goal == cell {
                units[j].goal = oldGoal
                break
            }
        }
        units[i].goal = -1
        units[i].order = 0
        units[i].lastCell = -1
        units[i].waitFrames = 0
        units[i].path = []
    }
    func updatePathBuffer() {
        let color = SIMD4<Float>(1.0, 0.9, 0.25, 1)
        var vertices: [Vertex] = []
        for unit in units where unit.selected && unit.goal >= 0 {
            guard let flow = flows[unit.order] else { continue }
            var points = [unit.position] + unit.path
            var cell = Renderer.cellFor(points.last ?? unit.position)
            var limit = 0
            while flow[cell] > 0 && limit < 260 {
                guard let next = nextFlowCell(from: cell, reserved: [:], flow: flow, goal: unit.goal, avoid: -1) else { break }
                points.append(Renderer.cellCenter(next))
                cell = next
                limit += 1
            }
            for i in 0..<(points.count - 1) {
                vertices.append(Vertex(points[i].x, 0.06, points[i].z, color))
                vertices.append(Vertex(points[i + 1].x, 0.06, points[i + 1].z, color))
            }
        }
        pathVertexCount = vertices.count
        pathBuffer = vertices.isEmpty ? nil : device.makeBuffer(bytes: vertices, length: MemoryLayout<Vertex>.stride * vertices.count)
    }
    func updateUnitBuffers() {
        unitInstances.removeAll(keepingCapacity: true)
        for unit in units {
            unitInstances.append(Instance(
                offset: SIMD4<Float>(unit.position.x, unit.position.y, unit.position.z, 0),
                tint: Renderer.unitTint(kind: unit.kind, selected: unit.selected)
            ))
        }
        unitInstanceCount = unitInstances.count
        writeInstances(unitInstances, to: unitInstanceBuffers[frameIndex % Renderer.inFlightBuffers])
    }
    func writeInstances(_ instances: [Instance], to buffer: MTLBuffer) {
        guard !instances.isEmpty else { return }
        instances.withUnsafeBytes {
            buffer.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count)
        }
    }
    func updateGame(dt: Float) {
        frameIndex += 1
        let cameraSpeed: Float = 22.0 * dt
        let turnSpeed: Float = 1.7 * dt
        if keys.contains("q") { cameraYaw -= turnSpeed }
        if keys.contains("e") { cameraYaw += turnSpeed }
        let basis = cameraBasis()
        let forward = simd_normalize(SIMD3<Float>(basis.forward.x, 0, basis.forward.z))
        let right = simd_normalize(SIMD3<Float>(basis.right.x, 0, basis.right.z))
        if keys.contains("w") { cameraCenter += forward * cameraSpeed }
        if keys.contains("s") { cameraCenter -= forward * cameraSpeed }
        if keys.contains("a") { cameraCenter -= right * cameraSpeed }
        if keys.contains("d") { cameraCenter += right * cameraSpeed }
        planWaitingUnits()
        var needsFlowRebuild = false
        for i in units.indices {
            let current = Renderer.cellFor(units[i].position)
            if units[i].path.isEmpty && units[i].goal >= 0 && current == units[i].goal {
                finishUnit(i, at: current)
                needsFlowRebuild = true
            }
            guard let next = units[i].path.first else { continue }
            let fromCell = Renderer.cellFor(units[i].position)
            let delta = next - units[i].position
            let flatDelta = SIMD3<Float>(delta.x, 0, delta.z)
            let distance = simd_length(flatDelta)
            if distance < 0.03 {
                units[i].position = next
                units[i].path.removeFirst()
                units[i].lastCell = fromCell
                let arrivedCell = Renderer.cellFor(units[i].position)
                if units[i].path.isEmpty && (arrivedCell == units[i].goal || flows[units[i].order]?[arrivedCell] == 0) {
                    finishUnit(i, at: arrivedCell)
                    needsFlowRebuild = true
                }
            } else {
                units[i].position += simd_normalize(flatDelta) * min(5.0 * dt, distance)
            }
        }
        if needsFlowRebuild { rebuildFlows() }
        if frameIndex.isMultiple(of: Renderer.pathRefreshFrames) { updatePathBuffer() }
    }
    func cameraBasis() -> (eye: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>, forward: SIMD3<Float>) {
        let base = SIMD3<Float>(28, 26, 36)
        let rotated = SIMD3<Float>(
            base.x * cos(cameraYaw) - base.z * sin(cameraYaw),
            base.y,
            base.x * sin(cameraYaw) + base.z * cos(cameraYaw)
        )
        let eye = cameraCenter + rotated
        let forward = simd_normalize(cameraCenter - eye)
        let right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
        let up = simd_cross(right, forward)
        return (eye, right, up, forward)
    }
    func viewProjection(aspect: Float) -> simd_float4x4 {
        let basis = cameraBasis()
        let view = Renderer.lookAt(eye: basis.eye, target: cameraCenter)
        let projection = Renderer.orthographic(width: 44 * aspect, height: 44, near: 0.1, far: 260)
        return projection * view
    }
    static func lookAt(eye: SIMD3<Float>, target: SIMD3<Float>) -> simd_float4x4 {
        let z = simd_normalize(eye - target)
        let x = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), z))
        let y = simd_cross(z, x)
        return simd_float4x4(columns: (
            SIMD4<Float>(x.x, y.x, z.x, 0),
            SIMD4<Float>(x.y, y.y, z.y, 0),
            SIMD4<Float>(x.z, y.z, z.z, 0),
            SIMD4<Float>(-simd_dot(x, eye), -simd_dot(y, eye), -simd_dot(z, eye), 1)
        ))
    }
    static func orthographic(width: Float, height: Float, near: Float, far: Float) -> simd_float4x4 {
        let z = 1 / (near - far)
        return simd_float4x4(columns: (
            SIMD4<Float>(2 / width, 0, 0, 0),
            SIMD4<Float>(0, 2 / height, 0, 0),
            SIMD4<Float>(0, 0, z, 0),
            SIMD4<Float>(0, 0, near * z, 1)
        ))
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable,
              let pass = view.currentRenderPassDescriptor,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            return
        }
        let dt = fpsStats.tick()
        if Int(fpsStats.globalCount).isMultiple(of: 6) { fpsGraph?.needsDisplay = true }
        updateGame(dt: dt)
        updateUnitBuffers()
        var uniforms = Uniforms(
            viewProjection: viewProjection(aspect: Float(view.bounds.width / view.bounds.height)),
            offset: SIMD4<Float>(0, 0, 0, 0)
        )
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depthState)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setVertexBuffer(zeroInstanceBuffer, offset: 0, index: 2)
        encoder.setVertexBuffer(planeBuffer, offset: 0, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        encoder.setVertexBuffer(gridBuffer, offset: 0, index: 0)
        encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: gridVertexCount)
        if let pathBuffer {
            encoder.setVertexBuffer(pathBuffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: pathVertexCount)
        }
        encoder.setVertexBuffer(obstacleCubeBuffer, offset: 0, index: 0)
        encoder.setVertexBuffer(obstacleInstanceBuffer, offset: 0, index: 2)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 36, instanceCount: obstacleCells.count)
        if unitInstanceCount > 0 {
            encoder.setVertexBuffer(unitCubeBuffer, offset: 0, index: 0)
            encoder.setVertexBuffer(unitInstanceBuffers[frameIndex % Renderer.inFlightBuffers], offset: 0, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 36, instanceCount: unitInstanceCount)
        }
        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}
final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var renderer: Renderer!
    var fpsGraph: FPSGraphView!
    var unitSummary: UnitSummaryView!
    var fpsMenuItem: NSMenuItem!
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let device = MTLCreateSystemDefaultDevice() else {
            fatalError("Metal is not supported on this Mac")
        }
        let view = GameView(frame: NSRect(x: 0, y: 0, width: 900, height: 900), device: device)
        view.clearColor = MTLClearColor(red: 0.025, green: 0.028, blue: 0.035, alpha: 1)
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float
        view.preferredFramesPerSecond = 60
        renderer = Renderer(view: view)
        view.renderer = renderer
        view.delegate = renderer
        fpsGraph = FPSGraphView(frame: .zero)
        fpsGraph.stats = renderer.fpsStats
        fpsGraph.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(fpsGraph)
        renderer.fpsGraph = fpsGraph
        NSLayoutConstraint.activate([fpsGraph.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12), fpsGraph.topAnchor.constraint(equalTo: view.topAnchor, constant: 12), fpsGraph.widthAnchor.constraint(equalToConstant: 360), fpsGraph.heightAnchor.constraint(equalToConstant: 220)])
        unitSummary = UnitSummaryView(frame: .zero)
        unitSummary.renderer = renderer
        unitSummary.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(unitSummary)
        renderer.unitSummary = unitSummary
        NSLayoutConstraint.activate([unitSummary.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14), unitSummary.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14), unitSummary.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -14), unitSummary.heightAnchor.constraint(equalToConstant: 86)])
        makeMenu()
        window = NSWindow(contentRect: view.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "MiniRTS"
        window.contentView = view
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func makeMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        let viewItem = NSMenuItem()
        mainMenu.addItem(appItem); mainMenu.addItem(viewItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit MiniRTS", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        let viewMenu = NSMenu(title: "View")
        fpsMenuItem = NSMenuItem(title: "FPS Graphs", action: #selector(toggleFPSGraphs(_:)), keyEquivalent: "f")
        fpsMenuItem.target = self; fpsMenuItem.state = .on
        viewMenu.addItem(fpsMenuItem); viewItem.title = "View"; viewItem.submenu = viewMenu
        NSApp.mainMenu = mainMenu
    }
    @objc func toggleFPSGraphs(_ sender: NSMenuItem) {
        fpsGraph.isHidden.toggle()
        sender.state = fpsGraph.isHidden ? .off : .on
    }
}
func makeStressRenderer() -> Renderer {
    guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal is not available") }
    let view = GameView(frame: NSRect(x: 0, y: 0, width: 900, height: 900), device: device)
    view.colorPixelFormat = .bgra8Unorm
    view.depthStencilPixelFormat = .depth32Float
    return Renderer(view: view)
}
func issueStressOrder(_ renderer: Renderer, indices: Range<Int>, target: Int) {
    for i in renderer.units.indices { renderer.units[i].selected = indices.contains(i) }
    renderer.setGroupPath(to: Renderer.cellCenter(target))
}
func issueKindStressOrder(_ renderer: Renderer, kind: Int, target: Int) {
    for i in renderer.units.indices { renderer.units[i].selected = renderer.units[i].kind == kind }
    renderer.setGroupPath(to: Renderer.cellCenter(target))
}
struct StressResult {
    var minFPS: Float
    var waiting: Int
}
func runStressScenario(_ name: String, setup: (Renderer) -> Void) -> StressResult {
    let renderer = makeStressRenderer()
    setup(renderer)
    var minFPS = Float.greatestFiniteMagnitude
    var totalFPS: Float = 0
    var worstMS: Double = 0
    var maxWait = 0
    let frames = 600
    for _ in 0..<frames {
        let start = CACurrentMediaTime()
        renderer.updateGame(dt: 1 / 60)
        renderer.updateUnitBuffers()
        maxWait = max(maxWait, renderer.units.map(\.waitFrames).max() ?? 0)
        let elapsed = CACurrentMediaTime() - start
        worstMS = max(worstMS, elapsed * 1000)
        let fps = Float(1 / max(elapsed, 0.000001))
        minFPS = min(minFPS, fps)
        totalFPS += fps
    }
    let active = renderer.units.filter { $0.goal >= 0 }.count
    let waiting = renderer.units.filter { $0.goal >= 0 && $0.path.isEmpty }.count
    print(String(format: "%@  min %.1f fps  avg %.1f fps  worst %.2f ms  active %d  waiting %d  maxWait %d", name, minFPS, totalFPS / Float(frames), worstMS, active, waiting, maxWait))
    return StressResult(minFPS: minFPS, waiting: waiting)
}
func runStressTests() {
    let targetA = Renderer.index(x: 150, z: 150)
    let targetB = Renderer.index(x: 34, z: 150)
    let targetC = Renderer.index(x: 152, z: 38)
    let west = Renderer.index(x: 18, z: 96)
    let east = Renderer.index(x: 174, z: 96)
    let north = Renderer.index(x: 96, z: 174)
    let south = Renderer.index(x: 96, z: 18)
    let results = [
        runStressScenario("dense-240") { issueStressOrder($0, indices: 0..<240, target: targetA) },
        runStressScenario("split-orders") {
            issueStressOrder($0, indices: 0..<120, target: targetB)
            issueStressOrder($0, indices: 120..<240, target: targetC)
        },
        runStressScenario("four-groups-sides") {
            issueKindStressOrder($0, kind: 0, target: west)
            issueKindStressOrder($0, kind: 1, target: east)
            issueKindStressOrder($0, kind: 2, target: north)
            issueKindStressOrder($0, kind: 3, target: south)
        },
        runStressScenario("all-480-info") { issueStressOrder($0, indices: 0..<480, target: targetA) }
    ]
    let requiredFPS = results.map(\.minFPS).min() ?? 0
    guard requiredFPS >= 30 else { fatalError("FAIL min target < 30 fps") }
    guard results[2].waiting <= 40 else { fatalError("FAIL four-groups-sides leaves too many units waiting") }
    print("PASS min target >= 30 fps and four-groups waiting <= 40")
}
if CommandLine.arguments.contains("--stress-test") {
    runStressTests()
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
