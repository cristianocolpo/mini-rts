import AppKit
import simd

extension Renderer {
    static func makePlane() -> [Vertex] {
        let h = terrainHalf
        let color = SIMD4<Float>(0.12, 0.18, 0.14, 1)
        return [
            Vertex(-h, 0, -h, color), Vertex(h, 0, -h, color), Vertex(-h, 0, h, color),
            Vertex(h, 0, -h, color), Vertex(h, 0, h, color), Vertex(-h, 0, h, color)
        ]
    }
    static func makeTerrainTileMesh() -> [TexturedVertex] {
        let h = cellSize * 0.50
        return [
            TexturedVertex(-h, 0, -h, 0, 0), TexturedVertex(h, 0, -h, 1, 0), TexturedVertex(-h, 0, h, 0, 1),
            TexturedVertex(h, 0, -h, 1, 0), TexturedVertex(h, 0, h, 1, 1), TexturedVertex(-h, 0, h, 0, 1)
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
    static func makeTerrainHeightMeshes() -> [[Vertex]] {
        (1...terrainMaxHeight).map { level in
            let height = Float(level) * terrainStep
            return makeBox(halfX: cellSize * 0.49, halfZ: cellSize * 0.49, height: height, top: SIMD4<Float>(1, 1, 1, 1), side: SIMD4<Float>(0.64, 0.64, 0.64, 1))
        }
    }
    static func makeTerrainLowMesh() -> [Vertex] {
        let h = cellSize * 0.48
        let color = SIMD4<Float>(0.42, 0.30, 0.18, 1)
        return [
            Vertex(-h, 0.035, -h, color), Vertex(h, 0.035, -h, color), Vertex(-h, 0.035, h, color),
            Vertex(h, 0.035, -h, color), Vertex(h, 0.035, h, color), Vertex(-h, 0.035, h, color)
        ]
    }
    static func makeWaterMesh() -> [Vertex] {
        let h = cellSize * 0.50
        let top = SIMD4<Float>(0.20, 0.58, 0.88, 0.86)
        let side = SIMD4<Float>(0.08, 0.26, 0.46, 0.90)
        return makeBox(halfX: h, halfZ: h, height: 0.08, top: top, side: side)
    }
    static func makeMapObstacleMesh() -> [Vertex] {
        var v: [Vertex] = []
        v += shiftedBox(halfX: 0.30, halfZ: 0.24, height: 0.42, y: 0, x: -0.18, z: -0.08, top: SIMD4<Float>(0.70, 0.72, 0.76, 1), side: SIMD4<Float>(0.38, 0.40, 0.44, 1))
        v += shiftedBox(halfX: 0.22, halfZ: 0.28, height: 0.34, y: 0, x: 0.20, z: 0.12, top: SIMD4<Float>(0.62, 0.64, 0.70, 1), side: SIMD4<Float>(0.32, 0.34, 0.40, 1))
        v += shiftedBox(halfX: 0.16, halfZ: 0.14, height: 0.22, y: 0, x: 0.02, z: -0.28, top: SIMD4<Float>(0.78, 0.78, 0.82, 1), side: SIMD4<Float>(0.44, 0.44, 0.48, 1))
        return v
    }
    static func makeUnitMeshes() -> [[Vertex]] {
        [makeWorkerMesh(), makeInfantryMesh(), makeSiegeMesh(), makeSupportMesh()]
    }
    static func makeWorkerMesh() -> [Vertex] {
        var v: [Vertex] = []
        v += unitBody()
        v += shiftedBox(halfX: 0.10, halfZ: 0.07, height: 0.16, y: 0.20, x: -0.20, z: 0, top: SIMD4<Float>(0.70, 0.76, 0.86, 1), side: SIMD4<Float>(0.44, 0.50, 0.62, 1))
        v += shiftedBox(halfX: 0.10, halfZ: 0.07, height: 0.16, y: 0.20, x: 0.20, z: 0, top: SIMD4<Float>(0.70, 0.76, 0.86, 1), side: SIMD4<Float>(0.44, 0.50, 0.62, 1))
        v += shiftedBox(halfX: 0.13, halfZ: 0.08, height: 0.05, y: 0.62, top: SIMD4<Float>(0.46, 0.28, 0.12, 1), side: SIMD4<Float>(0.28, 0.16, 0.08, 1))
        v += shiftedBox(halfX: 0.07, halfZ: 0.26, height: 0.06, y: 0.25, x: 0.32, z: 0.05, top: SIMD4<Float>(0.78, 0.52, 0.20, 1), side: SIMD4<Float>(0.42, 0.28, 0.12, 1))
        return v
    }
    static func makeInfantryMesh() -> [Vertex] {
        var v = unitBody()
        v += shiftedBox(halfX: 0.15, halfZ: 0.09, height: 0.09, y: 0.59, top: SIMD4<Float>(0.86, 0.88, 0.94, 1), side: SIMD4<Float>(0.42, 0.46, 0.54, 1))
        v += shiftedBox(halfX: 0.07, halfZ: 0.22, height: 0.32, y: 0.18, x: -0.28, top: SIMD4<Float>(0.95, 0.92, 0.72, 1), side: SIMD4<Float>(0.50, 0.56, 0.70, 1))
        v += shiftedBox(halfX: 0.035, halfZ: 0.035, height: 0.78, y: 0.08, x: 0.31, z: -0.05, top: SIMD4<Float>(0.92, 0.92, 0.96, 1), side: SIMD4<Float>(0.46, 0.48, 0.52, 1))
        v += shiftedBox(halfX: 0.12, halfZ: 0.035, height: 0.05, y: 0.82, x: 0.31, z: -0.05, top: SIMD4<Float>(0.96, 0.96, 1.0, 1), side: SIMD4<Float>(0.54, 0.56, 0.62, 1))
        return v
    }
    static func makeSiegeMesh() -> [Vertex] {
        var v: [Vertex] = []
        v += shiftedBox(halfX: 0.34, halfZ: 0.24, height: 0.24, y: 0.16, top: SIMD4<Float>(0.80, 0.62, 0.34, 1), side: SIMD4<Float>(0.42, 0.26, 0.12, 1))
        v += shiftedBox(halfX: 0.16, halfZ: 0.18, height: 0.18, y: 0.40, x: -0.06, top: SIMD4<Float>(0.70, 0.72, 0.78, 1), side: SIMD4<Float>(0.36, 0.38, 0.44, 1))
        v += shiftedBox(halfX: 0.08, halfZ: 0.06, height: 0.08, y: 0.12, x: -0.24, z: -0.26, top: SIMD4<Float>(0.16, 0.16, 0.18, 1), side: SIMD4<Float>(0.08, 0.08, 0.09, 1))
        v += shiftedBox(halfX: 0.08, halfZ: 0.06, height: 0.08, y: 0.12, x: 0.24, z: -0.26, top: SIMD4<Float>(0.16, 0.16, 0.18, 1), side: SIMD4<Float>(0.08, 0.08, 0.09, 1))
        v += shiftedBox(halfX: 0.08, halfZ: 0.06, height: 0.08, y: 0.12, x: -0.24, z: 0.26, top: SIMD4<Float>(0.16, 0.16, 0.18, 1), side: SIMD4<Float>(0.08, 0.08, 0.09, 1))
        v += shiftedBox(halfX: 0.08, halfZ: 0.06, height: 0.08, y: 0.12, x: 0.24, z: 0.26, top: SIMD4<Float>(0.16, 0.16, 0.18, 1), side: SIMD4<Float>(0.08, 0.08, 0.09, 1))
        v += shiftedBox(halfX: 0.42, halfZ: 0.05, height: 0.07, y: 0.44, x: 0.34, top: SIMD4<Float>(0.86, 0.66, 0.32, 1), side: SIMD4<Float>(0.48, 0.30, 0.12, 1))
        return v
    }
    static func makeSupportMesh() -> [Vertex] {
        var v: [Vertex] = []
        v += shiftedBox(halfX: 0.07, halfZ: 0.05, height: 0.14, y: 0.02, x: -0.07, top: SIMD4<Float>(0.30, 0.24, 0.34, 1), side: SIMD4<Float>(0.18, 0.14, 0.22, 1))
        v += shiftedBox(halfX: 0.07, halfZ: 0.05, height: 0.14, y: 0.02, x: 0.07, top: SIMD4<Float>(0.30, 0.24, 0.34, 1), side: SIMD4<Float>(0.18, 0.14, 0.22, 1))
        v += shiftedBox(halfX: 0.15, halfZ: 0.12, height: 0.28, y: 0.18, top: SIMD4<Float>(0.92, 0.86, 1.0, 1), side: SIMD4<Float>(0.48, 0.38, 0.74, 1))
        v += shiftedBox(halfX: 0.06, halfZ: 0.06, height: 0.82, y: 0.02, x: 0.30, z: 0.02, top: SIMD4<Float>(0.82, 0.64, 0.30, 1), side: SIMD4<Float>(0.44, 0.28, 0.12, 1))
        v += shiftedBox(halfX: 0.15, halfZ: 0.05, height: 0.18, y: 0.67, x: 0.30, z: 0.02, top: SIMD4<Float>(0.96, 0.92, 1.0, 1), side: SIMD4<Float>(0.62, 0.52, 0.82, 1))
        v += shiftedBox(halfX: 0.10, halfZ: 0.07, height: 0.12, y: 0.50, top: SIMD4<Float>(1.00, 0.82, 0.58, 1), side: SIMD4<Float>(0.72, 0.48, 0.30, 1))
        return v
    }
    static func unitBody() -> [Vertex] {
        var v: [Vertex] = []
        v += shiftedBox(halfX: 0.15, halfZ: 0.11, height: 0.30, y: 0.18, top: SIMD4<Float>(0.92, 0.96, 1.0, 1), side: SIMD4<Float>(0.52, 0.58, 0.68, 1))
        v += shiftedBox(halfX: 0.10, halfZ: 0.08, height: 0.12, y: 0.49, top: SIMD4<Float>(1.00, 0.82, 0.58, 1), side: SIMD4<Float>(0.72, 0.48, 0.30, 1))
        v += shiftedBox(halfX: 0.07, halfZ: 0.05, height: 0.16, y: 0.02, x: -0.08, top: SIMD4<Float>(0.30, 0.26, 0.22, 1), side: SIMD4<Float>(0.18, 0.16, 0.14, 1))
        v += shiftedBox(halfX: 0.07, halfZ: 0.05, height: 0.16, y: 0.02, x: 0.08, top: SIMD4<Float>(0.30, 0.26, 0.22, 1), side: SIMD4<Float>(0.18, 0.16, 0.14, 1))
        return v
    }
    static func makeBuildingMeshes() -> [[Vertex]] {
        [makeBaseMesh(), makeBarracksMesh(), makeTowerMesh()]
    }
    static func makeBaseMesh() -> [Vertex] {
        var v: [Vertex] = []
        v += shiftedBox(halfX: 2.15, halfZ: 1.95, height: 0.28, y: 0, top: SIMD4<Float>(0.86, 0.90, 0.98, 1), side: SIMD4<Float>(0.42, 0.48, 0.62, 1))
        v += shiftedBox(halfX: 1.62, halfZ: 1.36, height: 0.70, y: 0.28, top: SIMD4<Float>(0.94, 0.97, 1, 1), side: SIMD4<Float>(0.50, 0.58, 0.74, 1))
        v += shiftedBox(halfX: 1.16, halfZ: 0.94, height: 0.48, y: 0.98, top: SIMD4<Float>(0.82, 0.90, 1, 1), side: SIMD4<Float>(0.42, 0.50, 0.68, 1))
        v += shiftedBox(halfX: 0.62, halfZ: 0.56, height: 0.42, y: 1.46, top: SIMD4<Float>(0.96, 0.98, 1, 1), side: SIMD4<Float>(0.54, 0.64, 0.78, 1))
        for (x, z) in [(-1.62, -1.42), (1.62, -1.42), (-1.62, 1.42), (1.62, 1.42)] as [(Float, Float)] {
            v += shiftedBox(halfX: 0.26, halfZ: 0.26, height: 0.92, y: 0.28, x: x, z: z, top: SIMD4<Float>(0.92, 0.96, 1, 1), side: SIMD4<Float>(0.44, 0.52, 0.66, 1))
            v += shiftedBox(halfX: 0.34, halfZ: 0.34, height: 0.16, y: 1.20, x: x, z: z, top: SIMD4<Float>(1, 1, 1, 1), side: SIMD4<Float>(0.50, 0.58, 0.70, 1))
        }
        v += shiftedBox(halfX: 0.38, halfZ: 0.08, height: 0.44, y: 0.28, z: 1.37, top: SIMD4<Float>(0.72, 0.52, 0.28, 1), side: SIMD4<Float>(0.36, 0.22, 0.12, 1))
        v += shiftedBox(halfX: 0.18, halfZ: 0.12, height: 0.50, y: 1.88, top: SIMD4<Float>(1, 0.86, 0.30, 1), side: SIMD4<Float>(0.66, 0.42, 0.10, 1))
        v += shiftedBox(halfX: 0.42, halfZ: 0.04, height: 0.22, y: 2.22, x: 0.24, top: SIMD4<Float>(0.95, 0.25, 0.18, 1), side: SIMD4<Float>(0.54, 0.12, 0.10, 1))
        return v
    }
    static func makeBarracksMesh() -> [Vertex] {
        var v: [Vertex] = []
        v += shiftedBox(halfX: 2.12, halfZ: 1.38, height: 0.18, y: 0, top: SIMD4<Float>(0.70, 0.48, 0.34, 1), side: SIMD4<Float>(0.36, 0.22, 0.14, 1))
        v += shiftedBox(halfX: 1.90, halfZ: 1.18, height: 0.78, y: 0.18, top: SIMD4<Float>(0.92, 0.82, 0.68, 1), side: SIMD4<Float>(0.58, 0.38, 0.28, 1))
        v += shiftedBox(halfX: 2.08, halfZ: 1.36, height: 0.24, y: 0.96, top: SIMD4<Float>(0.58, 0.25, 0.18, 1), side: SIMD4<Float>(0.36, 0.12, 0.08, 1))
        v += shiftedBox(halfX: 1.72, halfZ: 1.08, height: 0.22, y: 1.20, top: SIMD4<Float>(0.62, 0.28, 0.20, 1), side: SIMD4<Float>(0.38, 0.14, 0.10, 1))
        v += shiftedBox(halfX: 1.24, halfZ: 0.76, height: 0.20, y: 1.42, top: SIMD4<Float>(0.70, 0.34, 0.22, 1), side: SIMD4<Float>(0.42, 0.18, 0.12, 1))
        v += shiftedBox(halfX: 0.46, halfZ: 0.16, height: 0.58, y: 0.18, z: 1.20, top: SIMD4<Float>(0.76, 0.54, 0.28, 1), side: SIMD4<Float>(0.34, 0.20, 0.10, 1))
        for x in [-1.32, -0.44, 0.44, 1.32] as [Float] {
            v += shiftedBox(halfX: 0.10, halfZ: 0.14, height: 0.28, y: 0.56, x: x, z: 1.21, top: SIMD4<Float>(1.0, 0.70, 0.26, 1), side: SIMD4<Float>(0.46, 0.24, 0.12, 1))
        }
        v += shiftedBox(halfX: 0.08, halfZ: 1.18, height: 0.48, y: 0.18, x: -2.02, top: SIMD4<Float>(0.72, 0.50, 0.30, 1), side: SIMD4<Float>(0.36, 0.22, 0.12, 1))
        v += shiftedBox(halfX: 0.08, halfZ: 1.18, height: 0.48, y: 0.18, x: 2.02, top: SIMD4<Float>(0.72, 0.50, 0.30, 1), side: SIMD4<Float>(0.36, 0.22, 0.12, 1))
        return v
    }
    static func makeTowerMesh() -> [Vertex] {
        var v: [Vertex] = []
        v += shiftedBox(halfX: 1.12, halfZ: 1.12, height: 0.24, y: 0, top: SIMD4<Float>(0.82, 0.84, 0.94, 1), side: SIMD4<Float>(0.40, 0.42, 0.56, 1))
        v += shiftedBox(halfX: 0.78, halfZ: 0.78, height: 0.44, y: 0.24, top: SIMD4<Float>(0.92, 0.92, 1, 1), side: SIMD4<Float>(0.50, 0.50, 0.66, 1))
        v += shiftedBox(halfX: 0.62, halfZ: 0.62, height: 1.52, y: 0.68, top: SIMD4<Float>(0.96, 0.96, 1, 1), side: SIMD4<Float>(0.58, 0.58, 0.74, 1))
        v += shiftedBox(halfX: 0.82, halfZ: 0.82, height: 0.28, y: 2.20, top: SIMD4<Float>(1, 1, 1, 1), side: SIMD4<Float>(0.50, 0.50, 0.68, 1))
        for (x, z) in [(-0.62, -0.62), (0, -0.62), (0.62, -0.62), (-0.62, 0.62), (0, 0.62), (0.62, 0.62), (-0.62, 0), (0.62, 0)] as [(Float, Float)] {
            v += shiftedBox(halfX: 0.14, halfZ: 0.14, height: 0.36, y: 2.48, x: x, z: z, top: SIMD4<Float>(1, 1, 1, 1), side: SIMD4<Float>(0.46, 0.46, 0.64, 1))
        }
        v += shiftedBox(halfX: 0.12, halfZ: 0.06, height: 0.32, y: 1.20, z: 0.63, top: SIMD4<Float>(0.18, 0.20, 0.32, 1), side: SIMD4<Float>(0.08, 0.10, 0.18, 1))
        v += shiftedBox(halfX: 0.12, halfZ: 0.06, height: 0.32, y: 1.20, z: -0.63, top: SIMD4<Float>(0.18, 0.20, 0.32, 1), side: SIMD4<Float>(0.08, 0.10, 0.18, 1))
        v += shiftedBox(halfX: 0.20, halfZ: 0.20, height: 0.18, y: 2.84, top: SIMD4<Float>(1.0, 0.78, 0.18, 1), side: SIMD4<Float>(0.70, 0.38, 0.08, 1))
        return v
    }
    static func shiftedBox(halfX: Float, halfZ: Float, height: Float, y: Float, x: Float = 0, z: Float = 0, top: SIMD4<Float>, side: SIMD4<Float>) -> [Vertex] {
        translate(makeBox(halfX: halfX, halfZ: halfZ, height: height, top: top, side: side), by: SIMD3<Float>(x, y, z))
    }
    static func makeResourceMeshes() -> [[Vertex]] {
        [
            makeFoodFieldMesh(),
            makeWoodForestMesh(),
            makeStonePileMesh(gold: false),
            makeStonePileMesh(gold: true),
            makeLivestockMesh(),
            makeOrchardMesh()
        ]
    }
    static func makeFoodFieldMesh() -> [Vertex] {
        var v: [Vertex] = []
        v += shiftedBox(halfX: 1.42, halfZ: 1.42, height: 0.08, y: 0, top: SIMD4<Float>(0.34, 0.22, 0.12, 1), side: SIMD4<Float>(0.20, 0.13, 0.08, 1))
        let rows: [Float] = [-1.02, -0.52, -0.02, 0.48, 0.98]
        for z in rows {
            v += shiftedBox(halfX: 1.18, halfZ: 0.08, height: 0.18, y: 0.08, z: z, top: SIMD4<Float>(0.42, 0.86, 0.28, 1), side: SIMD4<Float>(0.20, 0.50, 0.16, 1))
        }
        for x in [-0.74, 0.0, 0.74] as [Float] {
            v += shiftedBox(halfX: 0.16, halfZ: 0.16, height: 0.28, y: 0.10, x: x, z: 1.22, top: SIMD4<Float>(0.96, 0.78, 0.28, 1), side: SIMD4<Float>(0.70, 0.48, 0.16, 1))
        }
        return v
    }
    static func makeWoodForestMesh() -> [Vertex] {
        var v: [Vertex] = []
        v += shiftedBox(halfX: 1.48, halfZ: 1.48, height: 0.05, y: 0, top: SIMD4<Float>(0.12, 0.34, 0.16, 1), side: SIMD4<Float>(0.08, 0.20, 0.10, 1))
        let trees: [(Float, Float, Float, SIMD4<Float>)] = [
            (-0.88, -0.76, 0.72, SIMD4<Float>(0.08, 0.42, 0.18, 1)),
            (0.18, -0.94, 0.88, SIMD4<Float>(0.10, 0.50, 0.22, 1)),
            (0.94, -0.26, 0.66, SIMD4<Float>(0.06, 0.34, 0.16, 1)),
            (-0.42, 0.22, 0.96, SIMD4<Float>(0.12, 0.54, 0.24, 1)),
            (0.70, 0.78, 0.76, SIMD4<Float>(0.09, 0.44, 0.20, 1)),
            (-1.04, 0.86, 0.62, SIMD4<Float>(0.07, 0.36, 0.17, 1))
        ]
        for tree in trees {
            v += makeVoxelTree(x: tree.0, z: tree.1, trunkHeight: tree.2, crown: tree.3)
        }
        return v
    }
    static func makeLivestockMesh() -> [Vertex] {
        var v: [Vertex] = []
        v += shiftedBox(halfX: 1.42, halfZ: 1.42, height: 0.05, y: 0, top: SIMD4<Float>(0.36, 0.50, 0.20, 1), side: SIMD4<Float>(0.18, 0.28, 0.12, 1))
        let woodTop = SIMD4<Float>(0.66, 0.42, 0.18, 1)
        let woodSide = SIMD4<Float>(0.38, 0.22, 0.10, 1)
        for x in [-1.24, 1.24] as [Float] {
            for z in [-1.24, 1.24] as [Float] {
                v += shiftedBox(halfX: 0.07, halfZ: 0.07, height: 0.50, y: 0.05, x: x, z: z, top: woodTop, side: woodSide)
            }
        }
        v += shiftedBox(halfX: 1.24, halfZ: 0.04, height: 0.12, y: 0.30, z: -1.24, top: woodTop, side: woodSide)
        v += shiftedBox(halfX: 1.24, halfZ: 0.04, height: 0.12, y: 0.30, z: 1.24, top: woodTop, side: woodSide)
        v += shiftedBox(halfX: 0.04, halfZ: 1.24, height: 0.12, y: 0.30, x: -1.24, top: woodTop, side: woodSide)
        v += shiftedBox(halfX: 0.04, halfZ: 1.24, height: 0.12, y: 0.30, x: 1.24, top: woodTop, side: woodSide)
        v += makeVoxelAnimal(x: -0.38, z: -0.18, body: SIMD4<Float>(0.92, 0.88, 0.78, 1), head: SIMD4<Float>(0.42, 0.24, 0.12, 1))
        v += makeVoxelAnimal(x: 0.56, z: 0.42, body: SIMD4<Float>(0.96, 0.96, 0.92, 1), head: SIMD4<Float>(0.78, 0.68, 0.56, 1))
        return v
    }
    static func makeOrchardMesh() -> [Vertex] {
        var v: [Vertex] = []
        v += shiftedBox(halfX: 1.42, halfZ: 1.42, height: 0.05, y: 0, top: SIMD4<Float>(0.16, 0.38, 0.16, 1), side: SIMD4<Float>(0.08, 0.22, 0.10, 1))
        let fruits = SIMD4<Float>(0.95, 0.20, 0.12, 1)
        for (x, z) in [(-0.82, -0.72), (0.76, -0.68), (-0.72, 0.76), (0.82, 0.70)] as [(Float, Float)] {
            v += makeVoxelTree(x: x, z: z, trunkHeight: 0.48, crown: SIMD4<Float>(0.18, 0.58, 0.22, 1), fruit: fruits)
        }
        return v
    }
    static func makeStonePileMesh(gold: Bool) -> [Vertex] {
        var v: [Vertex] = []
        let top = gold ? SIMD4<Float>(1.00, 0.78, 0.18, 1) : SIMD4<Float>(0.72, 0.76, 0.82, 1)
        let side = gold ? SIMD4<Float>(0.68, 0.46, 0.08, 1) : SIMD4<Float>(0.42, 0.46, 0.52, 1)
        let base = gold ? SIMD4<Float>(0.30, 0.24, 0.12, 1) : SIMD4<Float>(0.22, 0.24, 0.28, 1)
        v += shiftedBox(halfX: 1.20, halfZ: 1.10, height: 0.08, y: 0, top: base, side: base)
        let rocks: [(Float, Float, Float, Float, Float)] = [
            (-0.54, -0.30, 0.44, 0.36, 0.30),
            (0.18, -0.44, 0.62, 0.42, 0.36),
            (0.66, 0.22, 0.38, 0.30, 0.30),
            (-0.12, 0.38, 0.50, 0.38, 0.28),
            (-0.74, 0.52, 0.30, 0.24, 0.22)
        ]
        for rock in rocks {
            v += shiftedBox(halfX: rock.3, halfZ: rock.4, height: rock.2, y: 0.08, x: rock.0, z: rock.1, top: top, side: side)
        }
        return v
    }
    static func makeVoxelTree(x: Float, z: Float, trunkHeight: Float, crown: SIMD4<Float>, fruit: SIMD4<Float>? = nil) -> [Vertex] {
        var v: [Vertex] = []
        v += shiftedBox(halfX: 0.13, halfZ: 0.13, height: trunkHeight, y: 0.05, x: x, z: z, top: SIMD4<Float>(0.56, 0.34, 0.14, 1), side: SIMD4<Float>(0.32, 0.18, 0.08, 1))
        v += shiftedBox(halfX: 0.42, halfZ: 0.42, height: 0.42, y: trunkHeight, x: x, z: z, top: mix(crown, SIMD4<Float>(0.82, 1.00, 0.70, 1), 0.18), side: crown)
        v += shiftedBox(halfX: 0.30, halfZ: 0.30, height: 0.32, y: trunkHeight + 0.34, x: x, z: z, top: mix(crown, SIMD4<Float>(0.82, 1.00, 0.70, 1), 0.25), side: crown)
        if let fruit {
            let fruitOffsets: [(Float, Float, Float)] = [(-0.24, -0.12, 0.28), (0.18, -0.22, 0.36), (0.26, 0.16, 0.22), (-0.10, 0.26, 0.44)]
            for fruitOffset in fruitOffsets {
                v += shiftedBox(halfX: 0.055, halfZ: 0.055, height: 0.08, y: trunkHeight + fruitOffset.2, x: x + fruitOffset.0, z: z + fruitOffset.1, top: fruit, side: fruit)
            }
        }
        return v
    }
    static func makeVoxelAnimal(x: Float, z: Float, body: SIMD4<Float>, head: SIMD4<Float>) -> [Vertex] {
        var v: [Vertex] = []
        v += shiftedBox(halfX: 0.34, halfZ: 0.18, height: 0.24, y: 0.20, x: x, z: z, top: mix(body, SIMD4<Float>(1, 1, 1, 1), 0.18), side: body)
        v += shiftedBox(halfX: 0.16, halfZ: 0.15, height: 0.20, y: 0.25, x: x + 0.42, z: z, top: mix(head, SIMD4<Float>(1, 1, 1, 1), 0.12), side: head)
        for (lx, lz) in [(-0.22, -0.12), (0.22, -0.12), (-0.22, 0.12), (0.22, 0.12)] as [(Float, Float)] {
            v += shiftedBox(halfX: 0.045, halfZ: 0.045, height: 0.20, y: 0.02, x: x + lx, z: z + lz, top: SIMD4<Float>(0.18, 0.12, 0.08, 1), side: SIMD4<Float>(0.12, 0.08, 0.05, 1))
        }
        v += shiftedBox(halfX: 0.10, halfZ: 0.035, height: 0.035, y: 0.46, x: x - 0.12, z: z - 0.18, top: head, side: head)
        return v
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
    static func buildingColor(_ kind: Int) -> SIMD4<Float> {
        [SIMD4<Float>(0.38, 0.58, 0.95, 1), SIMD4<Float>(0.85, 0.45, 0.25, 1), SIMD4<Float>(0.72, 0.70, 0.86, 1)][kind]
    }
    static func buildingNSColor(_ kind: Int) -> NSColor {
        let c = buildingColor(kind)
        return NSColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
    }
    static func terrainTint(_ level: Int) -> SIMD4<Float> {
        let t = Float(max(1, min(terrainMaxHeight, level)) - 1) / Float(max(1, terrainMaxHeight - 1))
        return mix(SIMD4<Float>(0.25, 0.50, 0.20, 1), SIMD4<Float>(0.60, 0.60, 0.64, 1), t)
    }
    static func lowTerrainTint() -> SIMD4<Float> {
        SIMD4<Float>(0.60, 0.44, 0.26, 1)
    }
    static func waterTint() -> SIMD4<Float> {
        SIMD4<Float>(0.55, 0.78, 1.0, 1)
    }
    static func mapObstacleTint() -> SIMD4<Float> {
        SIMD4<Float>(0.92, 0.92, 0.96, 1)
    }
    static func resourceColor(_ kind: Int) -> SIMD4<Float> {
        [
            SIMD4<Float>(0.46, 0.90, 0.32, 1),
            SIMD4<Float>(0.60, 0.38, 0.18, 1),
            SIMD4<Float>(0.62, 0.66, 0.72, 1),
            SIMD4<Float>(1.00, 0.78, 0.18, 1)
        ][kind]
    }
    static func resourceNSColor(_ kind: Int) -> NSColor {
        let c = resourceColor(kind)
        return NSColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
    }
    static func clampedUnitKind(_ kind: Int) -> Int {
        max(0, min(unitTypeCount - 1, kind))
    }
    static func clampedFactionChoice(_ choice: Int) -> Int {
        max(0, min(factionProfiles.count - 1, choice))
    }
    static func clampedResourceStyle(_ style: Int) -> Int {
        max(0, min(resourceStyleCount - 1, style))
    }
    static func resourceVisualHeight(_ style: Int) -> Float {
        [0.50, 2.35, 0.82, 0.88, 0.78, 1.55][clampedResourceStyle(style)]
    }
    static func unitTint(kind: Int, selected: Bool) -> SIMD4<Float> {
        selected ? mix(unitTopColor(kind), SIMD4<Float>(1.0, 0.86, 0.20, 1), 0.35) : unitTopColor(kind)
    }
    static func carryingTint(kind: Int, selected: Bool) -> SIMD4<Float> {
        mix(unitTint(kind: kind, selected: selected), SIMD4<Float>(1.0, 0.86, 0.20, 1), 0.45)
    }
    static func buildingTint(kind: Int, selected: Bool, enemy: Bool = false) -> SIMD4<Float> {
        let base = enemy ? SIMD4<Float>(0.88, 0.16, 0.14, 1) : buildingColor(kind)
        return selected ? mix(base, SIMD4<Float>(1.0, 0.86, 0.20, 1), 0.35) : base
    }
    static func resourceTint(kind _: Int, amount: Int) -> SIMD4<Float> {
        let fullness = max(0.25, Float(amount) / Float(resourceAmount))
        return SIMD4<Float>(fullness, fullness, fullness, 1)
    }
    static func enemyTint(health: Float) -> SIMD4<Float> {
        let h = max(0.25, health)
        return SIMD4<Float>(0.95 * h, 0.16 * h, 0.12 * h, 1)
    }
    static func nsColor(_ color: SIMD4<Float>) -> NSColor {
        NSColor(red: CGFloat(color.x), green: CGFloat(color.y), blue: CGFloat(color.z), alpha: CGFloat(color.w))
    }
    func factionProfile(for faction: Int) -> FactionProfile {
        isHostileToPlayer(faction) ? enemyFactionProfile : playerFactionProfile
    }
    func factionBannerColor(for faction: Int, health: Float = 1) -> SIMD4<Float> {
        let profile = factionProfile(for: faction)
        let h = isHostileToPlayer(faction) ? max(0.28, health) : 1
        return SIMD4<Float>(profile.banner.x * h, profile.banner.y * h, profile.banner.z * h, 1)
    }
    func unitName(_ kind: Int) -> String {
        let clamped = Renderer.clampedUnitKind(kind)
        return clamped < playerFactionProfile.unitNames.count ? playerFactionProfile.unitNames[clamped] : Renderer.unitNames[clamped]
    }
    func unitCardColor(_ kind: Int) -> NSColor {
        Renderer.nsColor(Renderer.mix(Renderer.unitTopColor(Renderer.clampedUnitKind(kind)), playerFactionProfile.banner, 0.68))
    }
    func buildingCardColor(_ kind: Int) -> NSColor {
        Renderer.nsColor(Renderer.mix(Renderer.buildingColor(kind), playerFactionProfile.banner, 0.45))
    }
    func unitTint(for unit: Unit, kind: Int) -> SIMD4<Float> {
        var color = Renderer.mix(Renderer.unitTopColor(kind), factionBannerColor(for: unit.faction, health: unit.health), 0.68)
        if unit.carrying > 0 {
            color = Renderer.mix(color, SIMD4<Float>(1.0, 0.82, 0.20, 1), 0.35)
        }
        if unit.selected && !isHostileToPlayer(unit.faction) {
            color = Renderer.mix(color, SIMD4<Float>(1.0, 0.86, 0.20, 1), 0.35)
        }
        return color
    }
    func buildingTint(for building: Building) -> SIMD4<Float> {
        var color = Renderer.mix(Renderer.buildingColor(building.kind), factionBannerColor(for: building.faction, health: building.health), 0.55)
        if building.selected {
            color = Renderer.mix(color, SIMD4<Float>(1.0, 0.86, 0.20, 1), 0.35)
        }
        return color
    }
    static func mix(_ a: SIMD4<Float>, _ b: SIMD4<Float>, _ t: Float) -> SIMD4<Float> {
        a * (1 - t) + b * t
    }
    static func healthBarColor(_ health: Float) -> SIMD4<Float> {
        let red = SIMD4<Float>(0.95, 0.12, 0.08, 1)
        let yellow = SIMD4<Float>(1.0, 0.80, 0.18, 1)
        let green = SIMD4<Float>(0.18, 0.90, 0.28, 1)
        return health > 0.5 ? mix(yellow, green, (health - 0.5) * 2) : mix(red, yellow, health * 2)
    }
    static func makeObstacleCube() -> [Vertex] {
        let top = SIMD4<Float>(0.38, 0.34, 0.30, 1)
        let side = SIMD4<Float>(0.20, 0.18, 0.17, 1)
        return makeBox(half: cellSize * 0.45, height: 0.65, top: top, side: side)
    }
    static func makeBox(half h: Float, height y: Float, top: SIMD4<Float>, side: SIMD4<Float>) -> [Vertex] {
        makeBox(halfX: h, halfZ: h, height: y, top: top, side: side)
    }
    static func makeBox(halfX hx: Float, halfZ hz: Float, height y: Float, top: SIMD4<Float>, side: SIMD4<Float>) -> [Vertex] {
        var v: [Vertex] = []
        func face(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>, _ color: SIMD4<Float>) {
            v += [
                Vertex(a.x, a.y, a.z, color), Vertex(b.x, b.y, b.z, color), Vertex(c.x, c.y, c.z, color),
                Vertex(b.x, b.y, b.z, color), Vertex(d.x, d.y, d.z, color), Vertex(c.x, c.y, c.z, color)
            ]
        }
        face(SIMD3(-hx, 0, hz), SIMD3(hx, 0, hz), SIMD3(-hx, y, hz), SIMD3(hx, y, hz), side)
        face(SIMD3(hx, 0, -hz), SIMD3(-hx, 0, -hz), SIMD3(hx, y, -hz), SIMD3(-hx, y, -hz), side)
        face(SIMD3(-hx, 0, -hz), SIMD3(-hx, 0, hz), SIMD3(-hx, y, -hz), SIMD3(-hx, y, hz), side)
        face(SIMD3(hx, 0, hz), SIMD3(hx, 0, -hz), SIMD3(hx, y, hz), SIMD3(hx, y, -hz), side)
        face(SIMD3(-hx, y, hz), SIMD3(hx, y, hz), SIMD3(-hx, y, -hz), SIMD3(hx, y, -hz), top)
        face(SIMD3(-hx, 0, -hz), SIMD3(hx, 0, -hz), SIMD3(-hx, 0, hz), SIMD3(hx, 0, hz), side)
        return v
    }
    static func translate(_ vertices: [Vertex], by offset: SIMD3<Float>) -> [Vertex] {
        vertices.map {
            Vertex($0.position.x + offset.x, $0.position.y + offset.y, $0.position.z + offset.z, $0.color)
        }
    }
    static func makeRoof(halfX: Float, halfZ: Float, baseY: Float, peakY: Float, color: SIMD4<Float>) -> [Vertex] {
        var v: [Vertex] = []
        func tri(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) {
            v += [Vertex(a.x, a.y, a.z, color), Vertex(b.x, b.y, b.z, color), Vertex(c.x, c.y, c.z, color)]
        }
        func face(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>) {
            v += [
                Vertex(a.x, a.y, a.z, color), Vertex(b.x, b.y, b.z, color), Vertex(c.x, c.y, c.z, color),
                Vertex(b.x, b.y, b.z, color), Vertex(d.x, d.y, d.z, color), Vertex(c.x, c.y, c.z, color)
            ]
        }
        let a = SIMD3<Float>(-halfX, baseY, -halfZ)
        let b = SIMD3<Float>(-halfX, baseY, halfZ)
        let c = SIMD3<Float>(-halfX, peakY, 0)
        let d = SIMD3<Float>(halfX, baseY, -halfZ)
        let e = SIMD3<Float>(halfX, baseY, halfZ)
        let f = SIMD3<Float>(halfX, peakY, 0)
        tri(a, b, c); tri(d, f, e)
        face(a, d, c, f)
        face(b, c, e, f)
        face(a, b, d, e)
        return v
    }
    static func makeObstacleCells() -> [Int] {
        []
    }
    static func makeTerrain() -> (heights: [Int], water: [Bool], obstacles: [Int]) {
        var heights = Array(repeating: 0, count: cellCount)
        var water = Array(repeating: false, count: cellCount)
        var obstacles = Array(repeating: 0, count: cellCount)
        func paintDisk(x centerX: Int, z centerZ: Int, radius: Int, _ apply: (Int, Int, Int) -> Void) {
            let minX = max(0, centerX - radius)
            let maxX = min(gridSize - 1, centerX + radius)
            let minZ = max(0, centerZ - radius)
            let maxZ = min(gridSize - 1, centerZ + radius)
            let r2 = radius * radius
            for z in minZ...maxZ {
                for x in minX...maxX {
                    let dx = x - centerX
                    let dz = z - centerZ
                    let d2 = dx * dx + dz * dz
                    if d2 <= r2 { apply(index(x: x, z: z), d2, r2) }
                }
            }
        }
        func addWater(x: Int, z: Int, radius: Int) {
            paintDisk(x: x, z: z, radius: radius) { cell, _, _ in
                water[cell] = true
                heights[cell] = terrainMinHeight
                obstacles[cell] = 0
            }
        }
        func addMountain(x: Int, z: Int, radius: Int, peak: Int) {
            paintDisk(x: x, z: z, radius: radius) { cell, d2, r2 in
                let t = 1 - Float(d2) / Float(max(1, r2))
                let level = max(1, min(terrainMaxHeight, Int(ceil(Float(peak) * t))))
                heights[cell] = max(heights[cell], level)
            }
        }
        for x in stride(from: 8, through: 144, by: 3) {
            let z = 38 + Int(sin(Float(x) * 0.13) * 7)
            addWater(x: x, z: z, radius: x % 12 == 0 ? 3 : 2)
        }
        addWater(x: 146, z: 40, radius: 13)
        addWater(x: 133, z: 36, radius: 7)
        for mountain in [(26, 158, 13, 4), (52, 166, 17, 5), (156, 160, 16, 5), (170, 132, 14, 4), (166, 108, 11, 3)] {
            addMountain(x: mountain.0, z: mountain.1, radius: mountain.2, peak: mountain.3)
        }
        for rock in [(34, 146), (45, 153), (63, 170), (150, 142), (174, 116), (164, 96), (22, 168)] {
            let cell = index(x: rock.0, z: rock.1)
            if !water[cell] { obstacles[cell] = 1 }
        }
        return (heights, water, obstacles)
    }
    static func makeTerrainBlockedCells(heights: [Int], water: [Bool], obstacles: [Int]) -> [Int] {
        var cells: [Int] = []
        for cell in 0..<cellCount where water[cell] || heights[cell] >= mountainBlockHeight || obstacles[cell] > 0 {
            cells.append(cell)
        }
        return cells
    }
    static func makeBuildings() -> [Building] {
        [
            Building(position: cellCenter(index(x: 78, z: 88)), kind: 0, selected: false),
            Building(position: cellCenter(index(x: 90, z: 88)), kind: 1, selected: false),
            Building(position: cellCenter(index(x: 102, z: 88)), kind: 2, selected: false)
        ]
    }
    static func makeBuildingCells(_ buildings: [Building]) -> [Int] {
        var cells: [Int] = []
        for building in buildings where building.health > 0 {
            cells += footprintCells(center: cellFor(building.position), footprint: buildingFootprint)
        }
        return cells
    }
    static func footprintCells(center: Int, footprint: Int) -> [Int] {
        var cells: [Int] = []
        let startX = cellX(center) - footprint / 2
        let startZ = cellZ(center) - footprint / 2
        for z in startZ..<(startZ + footprint) {
            for x in startX..<(startX + footprint) where x >= 0 && x < gridSize && z >= 0 && z < gridSize {
                cells.append(index(x: x, z: z))
            }
        }
        return cells
    }
    static func makeResourceNodes() -> [ResourceNode] {
        [
            ResourceNode(position: cellCenter(index(x: 58, z: 112)), amount: resourceAmount, kind: food, style: resourceField),
            ResourceNode(position: cellCenter(index(x: 66, z: 104)), amount: resourceAmount, kind: food, style: resourceLivestock),
            ResourceNode(position: cellCenter(index(x: 72, z: 130)), amount: resourceAmount, kind: food, style: resourceOrchard),
            ResourceNode(position: cellCenter(index(x: 118, z: 138)), amount: resourceAmount, kind: wood, style: resourceForest),
            ResourceNode(position: cellCenter(index(x: 152, z: 82)), amount: resourceAmount, kind: stone, style: resourceStonePile),
            ResourceNode(position: cellCenter(index(x: 42, z: 58)), amount: resourceAmount, kind: gold, style: resourceGoldPile)
        ]
    }
    static func makeResourceCells(_ resources: [ResourceNode]) -> [Int] {
        var cells: [Int] = []
        for resource in resources {
            let center = cellFor(resource.position)
            let startX = cellX(center) - resourceFootprint / 2
            let startZ = cellZ(center) - resourceFootprint / 2
            for z in startZ..<(startZ + resourceFootprint) {
                for x in startX..<(startX + resourceFootprint) where x >= 0 && x < gridSize && z >= 0 && z < gridSize {
                    cells.append(index(x: x, z: z))
                }
            }
        }
        return cells
    }
    static func makeUnits(blocked: Set<Int>) -> [Unit] {
        var units: [Unit] = []
        var occupied: Set<Int> = []
        let start = gridSize / 2 - 16
        for z in start..<(start + 32) {
            for x in start..<(start + 32) {
                let cell = index(x: x, z: z)
                if !blocked.contains(cell) {
                    units.append(Unit(position: cellCenter(cell), path: [], kind: units.count % unitTypeCount, selected: false))
                    occupied.insert(cell)
                    if units.count == unitCount { break }
                }
            }
            if units.count == unitCount { break }
        }
        var enemies = 0
        for camp in [(130, 130), (148, 112), (126, 58)] {
            for dz in -3...3 {
                for dx in -3...3 where abs(dx) + abs(dz) <= 4 {
                    let cell = index(x: camp.0 + dx, z: camp.1 + dz)
                    if blocked.contains(cell) || occupied.contains(cell) { continue }
                    var unit = Unit(position: cellCenter(cell), kind: 0, enemy: true)
                    unit.faction = Renderer.firstEnemyFaction
                    units.append(unit)
                    occupied.insert(cell)
                    enemies += 1
                    if enemies == enemyCount { return units }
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
        appendDiagonalNeighbors(x: x, z: z, blocked: [], to: &cells)
    }
    static func appendOpenNeighbors(of index: Int, blocked: Set<Int>, to cells: inout [Int]) {
        let x = cellX(index)
        let z = cellZ(index)
        if x > 0 && !blocked.contains(Renderer.index(x: x - 1, z: z)) { cells.append(Renderer.index(x: x - 1, z: z)) }
        if x < gridSize - 1 && !blocked.contains(Renderer.index(x: x + 1, z: z)) { cells.append(Renderer.index(x: x + 1, z: z)) }
        if z > 0 && !blocked.contains(Renderer.index(x: x, z: z - 1)) { cells.append(Renderer.index(x: x, z: z - 1)) }
        if z < gridSize - 1 && !blocked.contains(Renderer.index(x: x, z: z + 1)) { cells.append(Renderer.index(x: x, z: z + 1)) }
        appendDiagonalNeighbors(x: x, z: z, blocked: blocked, to: &cells)
    }
    static func appendDiagonalNeighbors(x: Int, z: Int, blocked: Set<Int>, to cells: inout [Int]) {
        for dz in [-1, 1] {
            for dx in [-1, 1] {
                let nx = x + dx
                let nz = z + dz
                guard nx >= 0 && nx < gridSize && nz >= 0 && nz < gridSize else { continue }
                let horizontal = Renderer.index(x: nx, z: z)
                let vertical = Renderer.index(x: x, z: nz)
                let diagonal = Renderer.index(x: nx, z: nz)
                if blocked.contains(horizontal) || blocked.contains(vertical) || blocked.contains(diagonal) { continue }
                cells.append(diagonal)
            }
        }
    }
}
