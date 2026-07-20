import AppKit
import simd

enum GameAssets {
    static let bundle: Bundle = {
        if let resources = Bundle.main.resourceURL,
           let bundled = Bundle(url: resources.appendingPathComponent("MiniRTS_MiniRTS.bundle")) {
            return bundled
        }
        return Bundle.module
    }()
}

extension Renderer {
    static func makePlane() -> [Vertex] {
        let h = terrainHalf
        let color = SIMD4<Float>(0.12, 0.18, 0.14, 1)
        return [
            Vertex(-h, 0, -h, color), Vertex(h, 0, -h, color), Vertex(-h, 0, h, color),
            Vertex(h, 0, -h, color), Vertex(h, 0, h, color), Vertex(-h, 0, h, color)
        ]
    }
    static func makeGUIQuad() -> [Vertex] {
        return [
            Vertex(0, 0, 0, SIMD4<Float>(0, 0, 0, 1)),
            Vertex(1, 0, 0, SIMD4<Float>(1, 0, 0, 1)),
            Vertex(0, 1, 0, SIMD4<Float>(0, 1, 0, 1)),
            Vertex(1, 0, 0, SIMD4<Float>(1, 0, 0, 1)),
            Vertex(1, 1, 0, SIMD4<Float>(1, 1, 0, 1)),
            Vertex(0, 1, 0, SIMD4<Float>(0, 1, 0, 1))
        ]
    }
    static func makeTerrainIndices() -> [UInt32] {
        var indices: [UInt32] = []
        indices.reserveCapacity(gridSize * gridSize * 6)
        let vertexGrid = UInt32(terrainVertexGridSize)
        for z in 0..<gridSize {
            for x in 0..<gridSize {
                let i0 = UInt32(z) * vertexGrid + UInt32(x)
                let i1 = i0 + 1
                let i2 = i0 + vertexGrid
                let i3 = i2 + 1
                if (x + z).isMultiple(of: 2) {
                    indices += [i0, i2, i1, i1, i2, i3]
                } else {
                    indices += [i0, i2, i3, i0, i3, i1]
                }
            }
        }
        return indices
    }
    static func terrainCellRenderHeight(_ cell: Int, heights: [Int], water: [Bool]) -> Float {
        if water[cell] { return -0.30 - terrainWaterDepthFactor(cell, water: water) * 0.55 }
        let height = heights[cell]
        if height > 0 { return Float(min(terrainMaxHeight, height)) * terrainHeightScale }
        if height < 0 { return -0.10 }
        return 0
    }
    static func terrainWaterDepthFactor(_ cell: Int, water: [Bool]) -> Float {
        let centerX = cellX(cell)
        let centerZ = cellZ(cell)
        for radius in 1...4 {
            for z in max(0, centerZ - radius)...min(gridSize - 1, centerZ + radius) {
                for x in max(0, centerX - radius)...min(gridSize - 1, centerX + radius) {
                    if !water[index(x: x, z: z)] { return Float(radius - 1) / 3 }
                }
            }
        }
        return 1
    }
    static func makeTerrainVertexHeights(heights: [Int], water: [Bool]) -> [Float] {
        let vertexGrid = terrainVertexGridSize
        var cellHeights = Array(repeating: Float(0), count: cellCount)
        for cell in 0..<cellCount {
            cellHeights[cell] = terrainCellRenderHeight(cell, heights: heights, water: water)
        }
        var vertexHeights = Array(repeating: Float(0), count: vertexGrid * vertexGrid)
        for vz in 0..<vertexGrid {
            for vx in 0..<vertexGrid {
                var total: Float = 0
                var samples: Float = 0
                for dz in -1...0 {
                    for dx in -1...0 {
                        let cx = vx + dx
                        let cz = vz + dz
                        guard cx >= 0, cx < gridSize, cz >= 0, cz < gridSize else { continue }
                        total += cellHeights[index(x: cx, z: cz)]
                        samples += 1
                    }
                }
                vertexHeights[vz * vertexGrid + vx] = samples > 0 ? total / samples : 0
            }
        }
        return vertexHeights
    }
    static func sampleVertexHeights(_ vertexHeights: [Float], x: Float, z: Float) -> Float {
        let vertexGrid = terrainVertexGridSize
        guard vertexHeights.count == vertexGrid * vertexGrid else { return 0 }
        let limit = Float(gridSize) - 0.001
        let gx = min(limit, max(0, (x + terrainHalf) / cellSize))
        let gz = min(limit, max(0, (z + terrainHalf) / cellSize))
        let ix = Int(gx)
        let iz = Int(gz)
        let fx = gx - Float(ix)
        let fz = gz - Float(iz)
        let h00 = vertexHeights[iz * vertexGrid + ix]
        let h10 = vertexHeights[iz * vertexGrid + ix + 1]
        let h01 = vertexHeights[(iz + 1) * vertexGrid + ix]
        let h11 = vertexHeights[(iz + 1) * vertexGrid + ix + 1]
        let bottom = h00 + (h10 - h00) * fx
        let top = h01 + (h11 - h01) * fx
        return bottom + (top - bottom) * fz
    }
    static func makeTerrainLayerTexture(device: MTLDevice, queue: MTLCommandQueue, atlas: MTLTexture) -> MTLTexture {
        let tileSize = atlas.width / 4
        let descriptor = MTLTextureDescriptor()
        descriptor.textureType = .type2DArray
        descriptor.pixelFormat = atlas.pixelFormat
        descriptor.width = tileSize
        descriptor.height = tileSize
        descriptor.arrayLength = 16
        descriptor.mipmapLevelCount = max(1, Int(log2(Float(tileSize))) + 1)
        descriptor.usage = [.shaderRead, .renderTarget]
        descriptor.storageMode = .private
        guard let layers = device.makeTexture(descriptor: descriptor),
              let commandBuffer = queue.makeCommandBuffer(),
              let blit = commandBuffer.makeBlitCommandEncoder() else {
            fatalError("Could not build the terrain layer texture")
        }
        layers.label = "Terrain layers"
        for row in 0..<4 {
            for col in 0..<4 {
                blit.copy(
                    from: atlas,
                    sourceSlice: 0,
                    sourceLevel: 0,
                    sourceOrigin: MTLOrigin(x: col * tileSize, y: row * tileSize, z: 0),
                    sourceSize: MTLSize(width: tileSize, height: tileSize, depth: 1),
                    to: layers,
                    destinationSlice: row * 4 + col,
                    destinationLevel: 0,
                    destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
                )
            }
        }
        blit.generateMipmaps(for: layers)
        blit.endEncoding()
        commandBuffer.commit()
        return layers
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
    static func makeWaterMesh() -> [Vertex] {
        let h = cellSize * 0.50
        let segments = 3
        var vertices: [Vertex] = []
        for z in 0..<segments {
            for x in 0..<segments {
                let x0 = -h + Float(x) / Float(segments) * h * 2
                let x1 = -h + Float(x + 1) / Float(segments) * h * 2
                let z0 = -h + Float(z) / Float(segments) * h * 2
                let z1 = -h + Float(z + 1) / Float(segments) * h * 2
                let color = SIMD4<Float>(1, 1, 1, 1)
                vertices += [
                    Vertex(x0, 0, z0, color), Vertex(x1, 0, z0, color), Vertex(x0, 0, z1, color),
                    Vertex(x1, 0, z0, color), Vertex(x1, 0, z1, color), Vertex(x0, 0, z1, color)
                ]
            }
        }
        return vertices
    }
    static func makeSkyDome() -> [Vertex] {
        let radius: Float = 145
        let segments = 32
        let rings = 8
        var v: [Vertex] = []
        let topColor = SIMD4<Float>(0.22, 0.42, 0.74, 1)
        let horizonColor = SIMD4<Float>(0.58, 0.72, 0.92, 1)
        for ring in 0..<rings {
            let t0 = Float(ring) / Float(rings)
            let t1 = Float(ring + 1) / Float(rings)
            let theta0 = t0 * Float.pi * 0.5
            let theta1 = t1 * Float.pi * 0.5
            let y0 = sin(theta0) * radius
            let y1 = sin(theta1) * radius
            let r0 = cos(theta0) * radius
            let r1 = cos(theta1) * radius
            let color = mix(horizonColor, topColor, t0)
            let nextColor = mix(horizonColor, topColor, t1)
            for seg in 0..<segments {
                let phi0 = Float(seg) / Float(segments) * Float.pi * 2
                let phi1 = Float(seg + 1) / Float(segments) * Float.pi * 2
                let x0 = cos(phi0)
                let z0 = sin(phi0)
                let x1 = cos(phi1)
                let z1 = sin(phi1)
                let a = SIMD3<Float>(x0 * r0, y0, z0 * r0)
                let b = SIMD3<Float>(x1 * r0, y0, z1 * r0)
                let c = SIMD3<Float>(x0 * r1, y1, z0 * r1)
                let d = SIMD3<Float>(x1 * r1, y1, z1 * r1)
                appendTriangle(&v, a, c, b, color)
                appendTriangle(&v, b, c, d, nextColor)
            }
        }
        return v
    }
    static func makeGrassMesh() -> [Vertex] {
        var v: [Vertex] = []
        let green = SIMD4<Float>(0.28, 0.54, 0.18, 1)
        func blade(x: Float, z: Float, half: Float, height: Float, leanX: Float, leanZ: Float) {
            let base = SIMD3<Float>(x * half, 0.02, z * half)
            let top = SIMD3<Float>(x * half + leanX, height, z * half + leanZ)
            appendTriangle(&v, base, top, SIMD3<Float>(x * half - 0.01, height * 0.5, z * half), green)
        }
        blade(x: -1, z: 0, half: 0.06, height: 0.38, leanX: 0.03, leanZ: 0.02)
        blade(x: 1, z: 0, half: 0.06, height: 0.42, leanX: -0.02, leanZ: -0.03)
        blade(x: 0, z: -1, half: 0.05, height: 0.34, leanX: 0.01, leanZ: 0.04)
        blade(x: 0, z: 1, half: 0.05, height: 0.36, leanX: -0.04, leanZ: -0.01)
        blade(x: 0, z: 0, half: 0.04, height: 0.44, leanX: 0.0, leanZ: 0.0)
        for i in v.indices {
            var vert = v[i]
            vert.normal = SIMD4<Float>(0, 1, 0, 1)
            v[i] = vert
        }
        return v
    }
    static func makeMapObstacleMesh() -> [Vertex] {
        var v: [Vertex] = []
        v += shiftedBox(halfX: 0.30, halfZ: 0.24, height: 0.42, y: 0, x: -0.18, z: -0.08, top: SIMD4<Float>(0.70, 0.72, 0.76, 1), side: SIMD4<Float>(0.38, 0.40, 0.44, 1))
        v += shiftedBox(halfX: 0.22, halfZ: 0.28, height: 0.34, y: 0, x: 0.20, z: 0.12, top: SIMD4<Float>(0.62, 0.64, 0.70, 1), side: SIMD4<Float>(0.32, 0.34, 0.40, 1))
        v += shiftedBox(halfX: 0.16, halfZ: 0.14, height: 0.22, y: 0, x: 0.02, z: -0.28, top: SIMD4<Float>(0.78, 0.78, 0.82, 1), side: SIMD4<Float>(0.44, 0.44, 0.48, 1))
        return v
    }
    static func makeBuildingMeshes() -> [[Vertex]] {
        [
            makeBaseMesh(), makeBarracksMesh(), makeTowerMesh(), makeFoodFieldMesh(), makeLivestockMesh(),
            makePalisadeMesh(stone: false), makePalisadeMesh(stone: true), makeMineMesh(),
            makeDepotMesh(), makePortMesh()
        ]
    }
    static func makePalisadeMesh(stone: Bool) -> [Vertex] {
        var v: [Vertex] = []
        let top = stone ? SIMD4<Float>(0.78, 0.76, 0.68, 1) : SIMD4<Float>(0.64, 0.40, 0.18, 1)
        let side = stone ? SIMD4<Float>(0.42, 0.40, 0.36, 1) : SIMD4<Float>(0.34, 0.20, 0.09, 1)
        let height: Float = stone ? 1.55 : 1.15
        let positions: [Float] = [-1.8, -1.2, -0.6, 0, 0.6, 1.2, 1.8]
        for p in positions {
            if stone || abs(p) > 0.35 {
                v += shiftedBox(halfX: stone ? 0.30 : 0.16, halfZ: 0.22, height: height, y: 0, x: p, z: -1.75, top: top, side: side)
            }
            v += shiftedBox(halfX: stone ? 0.30 : 0.16, halfZ: 0.22, height: height, y: 0, x: p, z: 1.75, top: top, side: side)
            v += shiftedBox(halfX: 0.22, halfZ: stone ? 0.30 : 0.16, height: height, y: 0, x: -1.75, z: p, top: top, side: side)
            v += shiftedBox(halfX: 0.22, halfZ: stone ? 0.30 : 0.16, height: height, y: 0, x: 1.75, z: p, top: top, side: side)
        }
        if !stone {
            v += shiftedBox(halfX: 0.72, halfZ: 0.12, height: 0.62, y: 0.12, z: -1.92, top: top, side: side)
        }
        return v
    }
    static func makeMineMesh() -> [Vertex] {
        var v = makeStonePileMesh(gold: true)
        let timberTop = SIMD4<Float>(0.48, 0.30, 0.14, 1)
        let timberSide = SIMD4<Float>(0.26, 0.16, 0.08, 1)
        v += shiftedBox(halfX: 0.18, halfZ: 0.18, height: 1.45, y: 0.12, x: -0.82, z: 1.12, top: timberTop, side: timberSide)
        v += shiftedBox(halfX: 0.18, halfZ: 0.18, height: 1.45, y: 0.12, x: 0.82, z: 1.12, top: timberTop, side: timberSide)
        v += shiftedBox(halfX: 1.02, halfZ: 0.20, height: 0.24, y: 1.48, z: 1.12, top: timberTop, side: timberSide)
        v += shiftedBox(halfX: 0.58, halfZ: 0.08, height: 0.72, y: 0.18, z: 1.28, top: SIMD4<Float>(0.08, 0.08, 0.09, 1), side: SIMD4<Float>(0.03, 0.03, 0.04, 1))
        for x in [-0.46, 0.46] as [Float] {
            v += shiftedBox(halfX: 0.04, halfZ: 1.45, height: 0.05, y: 0.08, x: x, z: 1.55, top: SIMD4<Float>(0.42, 0.34, 0.24, 1), side: timberSide)
        }
        return v
    }
    static func makeDepotMesh() -> [Vertex] {
        var v: [Vertex] = []
        v += shiftedBox(halfX: 1.9, halfZ: 1.45, height: 0.28, y: 0, top: SIMD4<Float>(0.62, 0.42, 0.22, 1), side: SIMD4<Float>(0.32, 0.20, 0.10, 1))
        v += shiftedBox(halfX: 1.55, halfZ: 1.15, height: 0.95, y: 0.28, top: SIMD4<Float>(0.88, 0.72, 0.48, 1), side: SIMD4<Float>(0.50, 0.32, 0.18, 1))
        v += shiftedBox(halfX: 1.82, halfZ: 1.38, height: 0.30, y: 1.23, top: SIMD4<Float>(0.58, 0.24, 0.14, 1), side: SIMD4<Float>(0.34, 0.12, 0.08, 1))
        for x in [-1.45, 1.45] as [Float] {
            v += shiftedBox(halfX: 0.34, halfZ: 0.34, height: 0.62, y: 0.16, x: x, z: 1.36, top: SIMD4<Float>(0.80, 0.62, 0.30, 1), side: SIMD4<Float>(0.42, 0.28, 0.12, 1))
        }
        return v
    }
    static func makePortMesh() -> [Vertex] {
        var v: [Vertex] = []
        let woodTop = SIMD4<Float>(0.64, 0.42, 0.20, 1)
        let woodSide = SIMD4<Float>(0.34, 0.20, 0.10, 1)
        v += shiftedBox(halfX: 2.1, halfZ: 1.35, height: 0.22, y: 0.12, top: woodTop, side: woodSide)
        for x in [-1.8, -0.6, 0.6, 1.8] as [Float] {
            for z in [-1.1, 1.1] as [Float] {
                v += shiftedBox(halfX: 0.12, halfZ: 0.12, height: 1.0, y: -0.30, x: x, z: z, top: woodTop, side: woodSide)
            }
        }
        v += shiftedBox(halfX: 0.72, halfZ: 0.72, height: 0.86, y: 0.34, x: -0.9, top: SIMD4<Float>(0.90, 0.82, 0.64, 1), side: SIMD4<Float>(0.54, 0.42, 0.28, 1))
        v += shiftedBox(halfX: 0.90, halfZ: 0.88, height: 0.24, y: 1.20, x: -0.9, top: SIMD4<Float>(0.58, 0.24, 0.14, 1), side: SIMD4<Float>(0.34, 0.12, 0.08, 1))
        return v
    }
    static func makeBaseMesh() -> [Vertex] {
        var v: [Vertex] = []
        let plaster = SIMD4<Float>(0.86, 0.82, 0.68, 1)
        let plasterSide = SIMD4<Float>(0.58, 0.52, 0.42, 1)
        let roof = SIMD4<Float>(0.66, 0.27, 0.14, 1)
        v += shiftedBox(halfX: 2.10, halfZ: 1.82, height: 0.20, y: 0, top: SIMD4<Float>(0.76, 0.72, 0.62, 1), side: plasterSide)
        v += shiftedBox(halfX: 1.18, halfZ: 1.28, height: 1.42, y: 0.20, top: plaster, side: plasterSide)
        v += shiftedBox(halfX: 0.72, halfZ: 0.92, height: 0.92, y: 0.20, x: -1.42, z: 0.16, top: plaster, side: plasterSide)
        v += shiftedBox(halfX: 0.64, halfZ: 0.82, height: 0.78, y: 0.20, x: 1.38, z: 0.34, top: plaster, side: plasterSide)
        v += shiftedBox(halfX: 1.36, halfZ: 1.46, height: 0.28, y: 1.62, top: roof, side: SIMD4<Float>(0.42, 0.14, 0.08, 1))
        v += shiftedBox(halfX: 0.88, halfZ: 1.06, height: 0.24, y: 1.12, x: -1.42, z: 0.16, top: roof, side: SIMD4<Float>(0.42, 0.14, 0.08, 1))
        v += shiftedBox(halfX: 0.80, halfZ: 0.96, height: 0.22, y: 0.98, x: 1.38, z: 0.34, top: roof, side: SIMD4<Float>(0.42, 0.14, 0.08, 1))
        v += shiftedBox(halfX: 0.34, halfZ: 0.08, height: 0.72, y: 0.20, z: 1.29, top: SIMD4<Float>(0.42, 0.24, 0.12, 1), side: SIMD4<Float>(0.24, 0.12, 0.06, 1))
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
            makeOrchardMesh(),
            makeFishShoalMesh()
        ]
    }
    static func makeFoodFieldMesh() -> [Vertex] {
        var v: [Vertex] = []
        v += makeGroundPatch(radius: 1.46, color: SIMD4<Float>(0.32, 0.20, 0.09, 1), seed: 2)
        let rows: [Float] = [-1.12, -0.84, -0.56, -0.28, 0, 0.28, 0.56, 0.84, 1.12]
        for (row, z) in rows.enumerated() {
            for column in 0..<9 {
                let x = -1.12 + Float(column) * 0.28 + (row.isMultiple(of: 2) ? 0.025 : -0.025)
                let variation = Float((row * 11 + column * 7) % 9) / 8
                v += makeWheatPlant(x: x, z: z, height: 0.64 + variation * 0.18, lean: (variation - 0.5) * 0.09)
            }
        }
        return v
    }
    static func makeWoodForestMesh() -> [Vertex] {
        var v: [Vertex] = []
        v += makeGroundPatch(radius: 1.48, color: SIMD4<Float>(0.16, 0.35, 0.13, 1), seed: 5)
        let trees: [(Float, Float, Float, SIMD4<Float>)] = [
            (-0.82, -0.72, 1.18, SIMD4<Float>(0.24, 0.53, 0.18, 1)),
            (0.22, -0.82, 1.34, SIMD4<Float>(0.30, 0.62, 0.21, 1)),
            (0.86, -0.18, 1.06, SIMD4<Float>(0.22, 0.48, 0.17, 1)),
            (-0.40, 0.24, 1.44, SIMD4<Float>(0.34, 0.68, 0.23, 1)),
            (0.64, 0.78, 1.20, SIMD4<Float>(0.27, 0.57, 0.19, 1)),
            (-0.94, 0.84, 0.98, SIMD4<Float>(0.23, 0.50, 0.18, 1))
        ]
        for (index, tree) in trees.enumerated() {
            v += makeResourceTree(x: tree.0, z: tree.1, trunkHeight: tree.2, crown: tree.3, seed: index + 10)
        }
        return v
    }
    static func makeLivestockMesh() -> [Vertex] {
        var v: [Vertex] = []
        v += makeGroundPatch(radius: 1.46, color: SIMD4<Float>(0.25, 0.39, 0.14, 1), seed: 8)
        let wood = SIMD4<Float>(0.43, 0.25, 0.10, 1)
        let corners = [SIMD3<Float>(-1.28, 0.04, -1.28), SIMD3<Float>(1.28, 0.04, -1.28), SIMD3<Float>(1.28, 0.04, 1.28), SIMD3<Float>(-1.28, 0.04, 1.28)]
        for corner in corners {
            v += makeBeam(from: corner, to: corner + SIMD3<Float>(0, 0.66, 0), radius: 0.065, endRadius: 0.045, color: wood, segments: 7)
        }
        for index in corners.indices {
            let next = corners[(index + 1) % corners.count]
            for height in [Float(0.28), Float(0.52)] {
                v += makeBeam(from: corners[index] + SIMD3<Float>(0, height, 0), to: next + SIMD3<Float>(0, height, 0), radius: 0.038, color: wood, segments: 6)
            }
        }
        v += rotateY(makeSheep(scale: 0.88, wool: SIMD4<Float>(0.88, 0.84, 0.73, 1)), angle: -0.30, offset: SIMD3<Float>(-0.42, 0.02, -0.24))
        v += rotateY(makeSheep(scale: 0.78, wool: SIMD4<Float>(0.96, 0.94, 0.86, 1)), angle: 2.55, offset: SIMD3<Float>(0.54, 0.02, 0.46))
        return v
    }
    static func makeOrchardMesh() -> [Vertex] {
        var v: [Vertex] = []
        v += makeGroundPatch(radius: 1.46, color: SIMD4<Float>(0.18, 0.37, 0.12, 1), seed: 13)
        let fruit = SIMD4<Float>(0.92, 0.12, 0.05, 1)
        let trees: [(Float, Float, Float)] = [(-0.78, -0.70, 0.88), (0.76, -0.64, 0.96), (-0.68, 0.74, 0.92), (0.80, 0.70, 0.84)]
        for (index, tree) in trees.enumerated() {
            v += makeResourceTree(
                x: tree.0,
                z: tree.1,
                trunkHeight: tree.2,
                crown: SIMD4<Float>(0.31, 0.56, 0.16, 1),
                seed: index + 30,
                fruit: fruit,
                crownScale: 0.78
            )
        }
        return v
    }
    static func makeFishShoalMesh() -> [Vertex] {
        let fish: [(Float, Float, Float, Float, Float)] = [
            (-0.92, -0.52, 0.04, 0.18, 0.82), (-0.28, -0.74, 0.07, -0.12, 0.72),
            (0.48, -0.58, 0.03, 0.26, 0.88), (0.92, -0.12, 0.08, -0.22, 0.68),
            (-0.64, 0.06, 0.06, 0.34, 0.76), (0.02, -0.02, 0.10, -0.08, 1.0),
            (0.58, 0.28, 0.05, 0.16, 0.78), (-0.82, 0.62, 0.09, -0.28, 0.70),
            (-0.12, 0.68, 0.04, 0.30, 0.86), (0.76, 0.74, 0.07, -0.14, 0.72)
        ]
        var vertices: [Vertex] = []
        for (index, item) in fish.enumerated() {
            let blue = SIMD4<Float>(0.18, 0.48 + Float(index % 3) * 0.07, 0.66, 0.94)
            let silver = SIMD4<Float>(0.58, 0.78, 0.82, 0.96)
            var mesh = makeFacetedEllipsoid(
                center: SIMD3<Float>(0, 0.055, 0),
                radii: SIMD3<Float>(0.27, 0.065, 0.10) * item.4,
                bottomColor: blue,
                topColor: silver,
                segments: 7,
                rings: 3,
                irregularity: 0.04,
                seed: 90 + index
            )
            let scale = item.4
            appendTriangle(&mesh,
                SIMD3<Float>(-0.22 * scale, 0.055, 0),
                SIMD3<Float>(-0.43 * scale, 0.16 * scale, 0),
                SIMD3<Float>(-0.43 * scale, -0.04 * scale, 0), blue)
            appendTriangle(&mesh,
                SIMD3<Float>(-0.02 * scale, 0.105 * scale, 0),
                SIMD3<Float>(0.08 * scale, 0.19 * scale, 0),
                SIMD3<Float>(0.16 * scale, 0.095 * scale, 0), blue)
            vertices += rotateY(mesh, angle: item.3, offset: SIMD3<Float>(item.0, item.2, item.1))
        }
        return vertices
    }
    static func makeStonePileMesh(gold: Bool) -> [Vertex] {
        var v: [Vertex] = []
        let light = gold ? SIMD4<Float>(0.74, 0.68, 0.56, 1) : SIMD4<Float>(0.82, 0.84, 0.85, 1)
        let dark = gold ? SIMD4<Float>(0.39, 0.36, 0.32, 1) : SIMD4<Float>(0.46, 0.49, 0.51, 1)
        v += makeGroundPatch(radius: 1.28, color: gold ? SIMD4<Float>(0.22, 0.18, 0.12, 1) : SIMD4<Float>(0.22, 0.23, 0.22, 1), seed: gold ? 21 : 18)
        let rocks: [(Float, Float, Float, Float, Float)] = [
            (-0.54, -0.34, 0.66, 0.48, 0.40),
            (0.12, -0.40, 0.82, 0.56, 0.46),
            (0.65, 0.18, 0.56, 0.42, 0.40),
            (-0.08, 0.40, 0.70, 0.50, 0.38),
            (-0.72, 0.50, 0.45, 0.34, 0.30),
            (0.46, 0.64, 0.38, 0.31, 0.28)
        ]
        for (index, rock) in rocks.enumerated() {
            v += makeFacetedEllipsoid(
                center: SIMD3<Float>(rock.0, 0.08 + rock.2 * 0.48, rock.1),
                radii: SIMD3<Float>(rock.3, rock.2 * 0.52, rock.4),
                bottomColor: dark,
                topColor: light,
                segments: 7,
                rings: 3,
                irregularity: 0.20,
                seed: index + (gold ? 50 : 40)
            )
            if gold && index < 4 {
                let seam = SIMD3<Float>(rock.0 - rock.3 * 0.12, 0.12 + rock.2 * 0.82, rock.1 + rock.4 * 0.25)
                v += makeFacetedEllipsoid(
                    center: seam,
                    radii: SIMD3<Float>(rock.3 * 0.22, rock.2 * 0.10, rock.4 * 0.18),
                    bottomColor: SIMD4<Float>(0.74, 0.53, 0.12, 1),
                    topColor: SIMD4<Float>(1.00, 0.84, 0.35, 1),
                    segments: 6,
                    rings: 3,
                    irregularity: 0.10,
                    seed: index + 70
                )
            }
        }
        return v
    }

    static func makeWheatPlant(x: Float, z: Float, height: Float, lean: Float) -> [Vertex] {
        var v: [Vertex] = []
        let straw = SIMD4<Float>(0.82, 0.57, 0.14, 1)
        let grain = SIMD4<Float>(1.00, 0.82, 0.24, 1)
        let base = SIMD3<Float>(x, 0.07, z)
        let top = SIMD3<Float>(x + lean, height, z + lean * 0.35)
        v += makeBeam(from: base, to: top, radius: 0.018, endRadius: 0.012, color: straw, segments: 5)
        v += makeFacetedEllipsoid(center: top + SIMD3<Float>(0, 0.080, 0), radii: SIMD3<Float>(0.050, 0.130, 0.050), bottomColor: straw, topColor: grain, segments: 6, rings: 3, irregularity: 0.06, seed: Int((x + z) * 100))
        let leafY = height * 0.48
        let leafColor = SIMD4<Float>(0.52, 0.61, 0.14, 1)
        appendTriangle(&v, SIMD3<Float>(x, leafY, z), SIMD3<Float>(x + 0.13, leafY + 0.16, z + 0.02), SIMD3<Float>(x + 0.015, leafY + 0.05, z), leafColor)
        appendTriangle(&v, SIMD3<Float>(x, leafY + 0.08, z), SIMD3<Float>(x - 0.11, leafY + 0.22, z - 0.03), SIMD3<Float>(x - 0.012, leafY + 0.13, z), leafColor)
        for offset in [-0.025, 0, 0.025] as [Float] {
            v += makeBeam(from: top + SIMD3<Float>(0, 0.12, 0), to: top + SIMD3<Float>(offset, 0.22, offset * 0.5), radius: 0.0035, color: grain, segments: 4)
        }
        return v.map { vertex in
            let normal = SIMD3<Float>(vertex.normal.x, vertex.normal.y, vertex.normal.z)
            return Vertex(vertex.position.x, vertex.position.y, vertex.position.z, vertex.color, normal: normal, lit: false)
        }
    }

    static func makeResourceTree(x: Float, z: Float, trunkHeight: Float, crown: SIMD4<Float>, seed: Int, fruit: SIMD4<Float>? = nil, crownScale: Float = 1) -> [Vertex] {
        var v: [Vertex] = []
        let bark = SIMD4<Float>(0.48, 0.28, 0.11, 1)
        let barkLight = SIMD4<Float>(0.68, 0.42, 0.16, 1)
        let base = SIMD3<Float>(x, 0.05, z)
        let trunkTop = SIMD3<Float>(x + 0.04, trunkHeight, z - 0.03)
        v += makeBeam(from: base, to: trunkTop, radius: 0.15 * crownScale, endRadius: 0.085 * crownScale, color: bark, endColor: barkLight, segments: 8)
        let branchTips = [
            SIMD3<Float>(x - 0.36, trunkHeight + 0.22, z + 0.10),
            SIMD3<Float>(x + 0.31, trunkHeight + 0.30, z + 0.22),
            SIMD3<Float>(x + 0.08, trunkHeight + 0.38, z - 0.35)
        ]
        for (index, tip) in branchTips.enumerated() {
            let start = SIMD3<Float>(x, trunkHeight * (0.70 + Float(index) * 0.07), z)
            v += makeBeam(from: start, to: tip, radius: 0.070 * crownScale, endRadius: 0.025 * crownScale, color: bark, endColor: barkLight, segments: 7)
        }
        let crownCenter = SIMD3<Float>(x, trunkHeight + 0.34 * crownScale, z)
        let clusters: [(SIMD3<Float>, SIMD3<Float>)] = [
            (SIMD3<Float>(-0.28, 0.02, 0.02), SIMD3<Float>(0.43, 0.36, 0.38)),
            (SIMD3<Float>(0.26, 0.08, 0.12), SIMD3<Float>(0.42, 0.40, 0.36)),
            (SIMD3<Float>(0.02, 0.23, -0.20), SIMD3<Float>(0.40, 0.38, 0.42)),
            (SIMD3<Float>(0.02, 0.34, 0.20), SIMD3<Float>(0.34, 0.32, 0.34))
        ]
        for (index, cluster) in clusters.enumerated() {
            let center = crownCenter + cluster.0 * crownScale
            let radii = cluster.1 * crownScale
            v += makeFacetedEllipsoid(center: center, radii: radii, bottomColor: crown, topColor: mix(crown, SIMD4<Float>(0.76, 0.84, 0.35, 1), 0.32), segments: 8, rings: 4, irregularity: 0.12, seed: seed * 7 + index)
        }
        if let fruit {
            let offsets: [SIMD3<Float>] = [
                SIMD3(-0.34, 0.20, 0.26), SIMD3(0.30, 0.26, 0.24), SIMD3(0.36, 0.42, -0.12),
                SIMD3(-0.22, 0.50, -0.28), SIMD3(0.06, 0.62, 0.24), SIMD3(-0.40, 0.34, -0.08)
            ]
            for (index, offset) in offsets.enumerated() {
                v += makeFacetedEllipsoid(center: SIMD3<Float>(x, trunkHeight, z) + offset * crownScale, radii: SIMD3<Float>(repeating: 0.055 * crownScale), bottomColor: mix(fruit, SIMD4<Float>(0.25, 0.02, 0.02, 1), 0.25), topColor: fruit, segments: 6, rings: 3, irregularity: 0.04, seed: seed + index)
            }
        }
        return v
    }

    static func makeSheep(scale: Float, wool: SIMD4<Float>) -> [Vertex] {
        var v: [Vertex] = []
        let dark = SIMD4<Float>(0.20, 0.13, 0.08, 1)
        let face = SIMD4<Float>(0.40, 0.27, 0.15, 1)
        v += makeFacetedEllipsoid(center: SIMD3<Float>(0, 0.50 * scale, 0), radii: SIMD3<Float>(0.48, 0.30, 0.27) * scale, bottomColor: mix(wool, dark, 0.22), topColor: mix(wool, SIMD4<Float>(1, 1, 1, 1), 0.18), segments: 10, rings: 5, irregularity: 0.10, seed: Int(scale * 100))
        v += makeBeam(from: SIMD3<Float>(0.35, 0.47, 0) * scale, to: SIMD3<Float>(0.54, 0.67, 0) * scale, radius: 0.12 * scale, endRadius: 0.10 * scale, color: wool, endColor: face, segments: 7)
        v += makeFacetedEllipsoid(center: SIMD3<Float>(0.62, 0.68, 0) * scale, radii: SIMD3<Float>(0.19, 0.16, 0.14) * scale, bottomColor: dark, topColor: face, segments: 8, rings: 4, irregularity: 0.05, seed: 91)
        for (x, z) in [(-0.28, -0.17), (0.25, -0.17), (-0.28, 0.17), (0.25, 0.17)] as [(Float, Float)] {
            v += makeBeam(from: SIMD3<Float>(x, 0.36, z) * scale, to: SIMD3<Float>(x + 0.015, 0.04, z) * scale, radius: 0.038 * scale, endRadius: 0.028 * scale, color: face, endColor: dark, segments: 6)
        }
        v += makeBeam(from: SIMD3<Float>(0.62, 0.74, -0.08) * scale, to: SIMD3<Float>(0.74, 0.78, -0.18) * scale, radius: 0.035 * scale, endRadius: 0.012 * scale, color: face, segments: 5)
        v += makeBeam(from: SIMD3<Float>(0.62, 0.74, 0.08) * scale, to: SIMD3<Float>(0.74, 0.78, 0.18) * scale, radius: 0.035 * scale, endRadius: 0.012 * scale, color: face, segments: 5)
        return v
    }

    static func makeGroundPatch(radius: Float, color: SIMD4<Float>, seed: Int) -> [Vertex] {
        var v: [Vertex] = []
        let center = SIMD3<Float>(0, 0.025, 0)
        let segments = 14
        for index in 0..<segments {
            let a = Float(index) / Float(segments) * Float.pi * 2
            let b = Float(index + 1) / Float(segments) * Float.pi * 2
            let radiusA = radius * (0.90 + 0.08 * sin(Float(seed * 13 + index * 17)))
            let radiusB = radius * (0.90 + 0.08 * sin(Float(seed * 13 + (index + 1) * 17)))
            let edgeA = SIMD3<Float>(cos(a) * radiusA, 0.026, sin(a) * radiusA)
            let edgeB = SIMD3<Float>(cos(b) * radiusB, 0.026, sin(b) * radiusB)
            appendTriangle(&v, center, edgeB, edgeA, mix(color, SIMD4<Float>(0.62, 0.54, 0.35, 1), Float(index % 3) * 0.035))
        }
        return v
    }

    static func makeBeam(from start: SIMD3<Float>, to end: SIMD3<Float>, radius: Float, endRadius: Float? = nil, color: SIMD4<Float>, endColor: SIMD4<Float>? = nil, segments: Int) -> [Vertex] {
        let axis = end - start
        let length = simd_length(axis)
        guard length > 0.0001 else { return [] }
        let direction = axis / length
        let helper = abs(direction.y) < 0.90 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
        let u = simd_normalize(simd_cross(direction, helper))
        let w = simd_normalize(simd_cross(direction, u))
        let tipRadius = endRadius ?? radius
        let tipColor = endColor ?? color
        var v: [Vertex] = []
        for index in 0..<segments {
            let a = Float(index) / Float(segments) * Float.pi * 2
            let b = Float(index + 1) / Float(segments) * Float.pi * 2
            let startA = start + (u * cos(a) + w * sin(a)) * radius
            let startB = start + (u * cos(b) + w * sin(b)) * radius
            let endA = end + (u * cos(a) + w * sin(a)) * tipRadius
            let endB = end + (u * cos(b) + w * sin(b)) * tipRadius
            appendTriangle(&v, startA, startB, endA, color)
            appendTriangle(&v, startB, endB, endA, mix(color, tipColor, 0.55))
            appendTriangle(&v, start, startB, startA, color)
            appendTriangle(&v, end, endA, endB, tipColor)
        }
        return v
    }

    static func makeFacetedEllipsoid(center: SIMD3<Float>, radii: SIMD3<Float>, bottomColor: SIMD4<Float>, topColor: SIMD4<Float>, segments: Int, rings: Int, irregularity: Float, seed: Int) -> [Vertex] {
        var ringPoints: [[SIMD3<Float>]] = []
        for ring in 1..<rings {
            let latitude = -Float.pi * 0.5 + Float.pi * Float(ring) / Float(rings)
            let radial = cos(latitude)
            let y = sin(latitude)
            var points: [SIMD3<Float>] = []
            for segment in 0..<segments {
                let angle = Float(segment) / Float(segments) * Float.pi * 2
                let noise = 1 + irregularity * sin(Float(seed * 29 + ring * 17 + segment * 11))
                points.append(center + SIMD3<Float>(cos(angle) * radii.x * radial * noise, radii.y * y * (1 + irregularity * 0.35 * cos(Float(seed + segment * 5))), sin(angle) * radii.z * radial * noise))
            }
            ringPoints.append(points)
        }
        guard let first = ringPoints.first, let last = ringPoints.last else { return [] }
        var v: [Vertex] = []
        let bottom = center - SIMD3<Float>(0, radii.y, 0)
        let top = center + SIMD3<Float>(0, radii.y, 0)
        for segment in 0..<segments {
            let next = (segment + 1) % segments
            appendTriangle(&v, bottom, first[segment], first[next], bottomColor)
            appendTriangle(&v, last[segment], top, last[next], topColor)
        }
        if ringPoints.count > 1 {
            for ring in 0..<(ringPoints.count - 1) {
                let t = Float(ring + 1) / Float(ringPoints.count)
                let color = mix(bottomColor, topColor, t)
                for segment in 0..<segments {
                    let next = (segment + 1) % segments
                    appendTriangle(&v, ringPoints[ring][segment], ringPoints[ring + 1][segment], ringPoints[ring][next], color)
                    appendTriangle(&v, ringPoints[ring][next], ringPoints[ring + 1][segment], ringPoints[ring + 1][next], mix(color, topColor, 0.12))
                }
            }
        }
        return v
    }

    static func rotateY(_ vertices: [Vertex], angle: Float, offset: SIMD3<Float>) -> [Vertex] {
        let cosine = cos(angle)
        let sine = sin(angle)
        return vertices.map { vertex in
            let position = SIMD3<Float>(vertex.position.x, vertex.position.y, vertex.position.z)
            let normal = SIMD3<Float>(vertex.normal.x, vertex.normal.y, vertex.normal.z)
            let rotatedPosition = SIMD3<Float>(cosine * position.x - sine * position.z, position.y, sine * position.x + cosine * position.z) + offset
            let rotatedNormal = SIMD3<Float>(cosine * normal.x - sine * normal.z, normal.y, sine * normal.x + cosine * normal.z)
            return Vertex(rotatedPosition.x, rotatedPosition.y, rotatedPosition.z, vertex.color, normal: rotatedNormal, lit: vertex.normal.w > 0.5)
        }
    }

    static func appendTriangle(_ vertices: inout [Vertex], _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ color: SIMD4<Float>) {
        let cross = simd_cross(b - a, c - a)
        let length = simd_length(cross)
        guard length > 0.000001 else { return }
        let normal = cross / length
        vertices += [
            Vertex(a.x, a.y, a.z, color, normal: normal, lit: true),
            Vertex(b.x, b.y, b.z, color, normal: normal, lit: true),
            Vertex(c.x, c.y, c.z, color, normal: normal, lit: true)
        ]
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
        let colors = [
            SIMD4<Float>(0.78, 0.68, 0.52, 1), SIMD4<Float>(0.85, 0.45, 0.25, 1), SIMD4<Float>(0.72, 0.70, 0.86, 1),
            SIMD4<Float>(0.76, 0.64, 0.25, 1), SIMD4<Float>(0.62, 0.48, 0.28, 1), SIMD4<Float>(0.58, 0.38, 0.18, 1),
            SIMD4<Float>(0.72, 0.70, 0.64, 1), SIMD4<Float>(0.42, 0.40, 0.38, 1), SIMD4<Float>(0.70, 0.52, 0.30, 1),
            SIMD4<Float>(0.48, 0.58, 0.62, 1), SIMD4<Float>(0.42, 0.56, 0.78, 1)
        ]
        return colors[max(0, min(colors.count - 1, kind))]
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
        [0.86, 2.30, 0.98, 1.04, 0.92, 1.78, 0.28][clampedResourceStyle(style)]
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
        let index = faction % Renderer.factionProfiles.count
        return Renderer.factionProfiles[max(0, index)]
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

    func pendingGarrisonTint(for building: Building) -> SIMD4<Float> {
        let pulse = sin(Float(frameIndex) * 0.12) * 0.5 + 0.5
        let glow = SIMD4<Float>(0.25 + pulse * 0.35, 0.55 + pulse * 0.30, 1.0, 1)
        return Renderer.mix(buildingTint(for: building), glow, 0.45)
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
        func face(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>, _ color: SIMD4<Float>, _ normal: SIMD3<Float>) {
            v += [
                Vertex(a.x, a.y, a.z, color, normal: normal, lit: true), Vertex(b.x, b.y, b.z, color, normal: normal, lit: true), Vertex(c.x, c.y, c.z, color, normal: normal, lit: true),
                Vertex(b.x, b.y, b.z, color, normal: normal, lit: true), Vertex(d.x, d.y, d.z, color, normal: normal, lit: true), Vertex(c.x, c.y, c.z, color, normal: normal, lit: true)
            ]
        }
        face(SIMD3(-hx, 0, hz), SIMD3(hx, 0, hz), SIMD3(-hx, y, hz), SIMD3(hx, y, hz), side, SIMD3(0, 0, 1))
        face(SIMD3(hx, 0, -hz), SIMD3(-hx, 0, -hz), SIMD3(hx, y, -hz), SIMD3(-hx, y, -hz), side, SIMD3(0, 0, -1))
        face(SIMD3(-hx, 0, -hz), SIMD3(-hx, 0, hz), SIMD3(-hx, y, -hz), SIMD3(-hx, y, hz), side, SIMD3(-1, 0, 0))
        face(SIMD3(hx, 0, hz), SIMD3(hx, 0, -hz), SIMD3(hx, y, hz), SIMD3(hx, y, -hz), side, SIMD3(1, 0, 0))
        face(SIMD3(-hx, y, hz), SIMD3(hx, y, hz), SIMD3(-hx, y, -hz), SIMD3(hx, y, -hz), top, SIMD3(0, 1, 0))
        face(SIMD3(-hx, 0, -hz), SIMD3(hx, 0, -hz), SIMD3(-hx, 0, hz), SIMD3(hx, 0, hz), side, SIMD3(0, -1, 0))
        return v
    }
    static func translate(_ vertices: [Vertex], by offset: SIMD3<Float>) -> [Vertex] {
        vertices.map {
            let normal = SIMD3<Float>($0.normal.x, $0.normal.y, $0.normal.z)
            return Vertex($0.position.x + offset.x, $0.position.y + offset.y, $0.position.z + offset.z, $0.color, normal: normal, lit: $0.normal.w > 0.5)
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
        paintNaturalRiver(heights: &heights, water: &water, obstacles: &obstacles)
        paintNaturalLake(x: 42, z: 130, radius: 14, seed: 31, heights: &heights, water: &water, obstacles: &obstacles)
        paintNaturalLake(x: 150, z: 60, radius: 13, seed: 47, heights: &heights, water: &water, obstacles: &obstacles)
        for mountain in [(30, 130, 13, 3), (50, 170, 15, 4), (160, 50, 15, 4), (140, 170, 13, 3), (100, 110, 15, 5)] {
            paintNaturalMountain(x: mountain.0, z: mountain.1, radius: mountain.2, peak: mountain.3,
                                 heights: &heights, water: water)
        }
        for rock in [(50, 90), (70, 50), (130, 140), (160, 120), (120, 70), (80, 160), (170, 80)] {
            let cell = index(x: rock.0, z: rock.1)
            if !water[cell] { obstacles[cell] = 1 }
        }
        carveRiverFord(x: 73, heights: &heights, water: &water, obstacles: &obstacles)
        carveRiverFord(x: 136, heights: &heights, water: &water, obstacles: &obstacles)
        for camp in [(10, 10, 9), (182, 182, 7), (10, 182, 7), (182, 10, 7)] {
            flattenTerrain(x: camp.0, z: camp.1, radius: camp.2,
                           heights: &heights, water: &water, obstacles: &obstacles)
        }
        return (heights, water, obstacles)
    }
    static func terrainNoise(x: Int, z: Int, seed: Int) -> Float {
        var value = UInt32(truncatingIfNeeded: x &* 73_856_093 ^ z &* 19_349_663 ^ seed &* 83_492_791)
        value ^= value >> 13
        value &*= 1_274_126_177
        value ^= value >> 16
        return Float(value & 65_535) / 65_535
    }
    static func smoothTerrainNoise(x: Int, z: Int, scale: Int, seed: Int) -> Float {
        let gridX = x / scale
        let gridZ = z / scale
        let fractionX = Float(x % scale) / Float(scale)
        let fractionZ = Float(z % scale) / Float(scale)
        let blendX = fractionX * fractionX * (3 - 2 * fractionX)
        let blendZ = fractionZ * fractionZ * (3 - 2 * fractionZ)
        let bottom = terrainNoise(x: gridX, z: gridZ, seed: seed) * (1 - blendX)
            + terrainNoise(x: gridX + 1, z: gridZ, seed: seed) * blendX
        let top = terrainNoise(x: gridX, z: gridZ + 1, seed: seed) * (1 - blendX)
            + terrainNoise(x: gridX + 1, z: gridZ + 1, seed: seed) * blendX
        return bottom * (1 - blendZ) + top * blendZ
    }
    static func riverCenterZ(_ x: Int) -> Int {
        96 + Int(sin(Float(x) * 0.055) * 12 + sin(Float(x) * 0.17) * 3)
    }
    static func paintNaturalRiver(heights: inout [Int], water: inout [Bool], obstacles: inout [Int]) {
        for x in 0..<gridSize {
            let center = riverCenterZ(x)
            let width = 2.7 + terrainNoise(x: x / 5, z: 3, seed: 11) * 2.4
            for z in max(0, center - 7)...min(gridSize - 1, center + 7) {
                let raggedEdge = (terrainNoise(x: x, z: z, seed: 17) - 0.5) * 1.8
                guard Float(abs(z - center)) <= width + raggedEdge else { continue }
                setWater(index(x: x, z: z), heights: &heights, water: &water, obstacles: &obstacles)
            }
        }
    }
    static func paintNaturalLake(x centerX: Int, z centerZ: Int, radius: Int, seed: Int,
                                 heights: inout [Int], water: inout [Bool], obstacles: inout [Int]) {
        for z in max(0, centerZ - radius - 2)...min(gridSize - 1, centerZ + radius + 2) {
            for x in max(0, centerX - radius - 2)...min(gridSize - 1, centerX + radius + 2) {
                let dx = Float(x - centerX)
                let dz = Float(z - centerZ)
                let stretch = 0.88 + terrainNoise(x: x / 3, z: z / 3, seed: seed) * 0.25
                let distance = sqrt(dx * dx * 0.82 + dz * dz * 1.12)
                guard distance <= Float(radius) * stretch else { continue }
                setWater(index(x: x, z: z), heights: &heights, water: &water, obstacles: &obstacles)
            }
        }
    }
    static func setWater(_ cell: Int, heights: inout [Int], water: inout [Bool], obstacles: inout [Int]) {
        water[cell] = true
        heights[cell] = terrainMinHeight
        obstacles[cell] = 0
    }
    static func paintNaturalMountain(x centerX: Int, z centerZ: Int, radius: Int, peak: Int,
                                     heights: inout [Int], water: [Bool]) {
        for z in max(0, centerZ - radius)...min(gridSize - 1, centerZ + radius) {
            for x in max(0, centerX - radius)...min(gridSize - 1, centerX + radius) {
                let cell = index(x: x, z: z)
                guard !water[cell] else { continue }
                let dx = Float(x - centerX)
                let dz = Float(z - centerZ)
                let distance = sqrt(dx * dx + dz * dz) / Float(radius)
                let roughness = (terrainNoise(x: x, z: z, seed: centerX + centerZ) - 0.5) * 0.32
                let strength = 1 - distance + roughness
                guard strength > 0.10 else { continue }
                let level = min(terrainMaxHeight, max(1, Int(ceil(Float(peak) * strength))))
                heights[cell] = max(heights[cell], level)
            }
        }
    }
    static func carveRiverFord(x centerX: Int, heights: inout [Int], water: inout [Bool], obstacles: inout [Int]) {
        for x in max(0, centerX - 3)...min(gridSize - 1, centerX + 3) {
            let centerZ = riverCenterZ(x)
            for z in max(0, centerZ - 7)...min(gridSize - 1, centerZ + 7) {
                let cell = index(x: x, z: z)
                water[cell] = false
                heights[cell] = 0
                obstacles[cell] = 0
            }
        }
    }
    static func flattenTerrain(x centerX: Int, z centerZ: Int, radius: Int,
                               heights: inout [Int], water: inout [Bool], obstacles: inout [Int]) {
        let radiusSquared = radius * radius
        for z in max(0, centerZ - radius)...min(gridSize - 1, centerZ + radius) {
            for x in max(0, centerX - radius)...min(gridSize - 1, centerX + radius) {
                let dx = x - centerX
                let dz = z - centerZ
                guard dx * dx + dz * dz <= radiusSquared else { continue }
                let cell = index(x: x, z: z)
                heights[cell] = 0
                water[cell] = false
                obstacles[cell] = 0
            }
        }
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
            Building(position: cellCenter(index(x: 10, z: 10)), kind: 0, selected: false),
            Building(position: cellCenter(index(x: 20, z: 12)), kind: 1, selected: false),
            Building(position: cellCenter(index(x: 12, z: 20)), kind: 2, selected: false)
        ]
    }
    static func makeBuildingCells(_ buildings: [Building]) -> [Int] {
        var cells: [Int] = []
        for building in buildings where building.health > 0 {
            cells += buildingFootprintCells(
                kind: building.kind,
                center: cellFor(building.position),
                yaw: building.rotationY
            )
        }
        return cells
    }
    static func buildingFootprintCells(kind: Int, center: Int, yaw: Float) -> [Int] {
        guard kind == palisadeKind || kind == wallKind else {
            let cells = footprintCells(center: center, footprint: buildingFootprint)
            return cells.count == buildingFootprint * buildingFootprint ? cells : []
        }
        let centerX = cellX(center)
        let centerZ = cellZ(center)
        let cosine = cos(yaw)
        let sine = sin(yaw)
        let offsetX = sine * 0.5
        let offsetZ = -cosine * 0.5
        var cells: [Int] = []
        for dz in -4...4 {
            for dx in -4...4 {
                let relativeX = Float(dx) - offsetX
                let relativeZ = Float(dz) - offsetZ
                let along = cosine * relativeX + sine * relativeZ
                let across = -sine * relativeX + cosine * relativeZ
                guard abs(along) <= 2.5, abs(across) < 1 else { continue }
                let x = centerX + dx
                let z = centerZ + dz
                guard x >= 0, x < gridSize, z >= 0, z < gridSize else { return [] }
                cells.append(index(x: x, z: z))
            }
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
            ResourceNode(position: cellCenter(index(x: 25, z: 20)), amount: resourceAmount, kind: food, style: resourceField),
            ResourceNode(position: cellCenter(index(x: 168, z: 172)), amount: resourceAmount, kind: food, style: resourceLivestock),
            ResourceNode(position: cellCenter(index(x: 96, z: 96)), amount: resourceAmount, kind: food, style: resourceOrchard),
            ResourceNode(position: cellCenter(index(x: 20, z: 40)), amount: resourceAmount, kind: wood, style: resourceForest),
            ResourceNode(position: cellCenter(index(x: 175, z: 160)), amount: resourceAmount, kind: stone, style: resourceStonePile),
            ResourceNode(position: cellCenter(index(x: 40, z: 20)), amount: resourceAmount, kind: gold, style: resourceGoldPile),
            ResourceNode(position: cellCenter(index(x: 42, z: 130)), amount: resourceAmount, kind: food, style: resourceFishShoal),
            ResourceNode(position: cellCenter(index(x: 150, z: 60)), amount: resourceAmount, kind: food, style: resourceFishShoal),
            ResourceNode(position: cellCenter(index(x: 52, z: riverCenterZ(52))), amount: resourceAmount, kind: food, style: resourceFishShoal),
            ResourceNode(position: cellCenter(index(x: 112, z: riverCenterZ(112))), amount: resourceAmount, kind: food, style: resourceFishShoal),
            ResourceNode(position: cellCenter(index(x: 164, z: riverCenterZ(164))), amount: resourceAmount, kind: food, style: resourceFishShoal)
        ]
    }
    static func makeResourceCells(_ resources: [ResourceNode]) -> [Int] {
        var cells: [Int] = []
        for resource in resources where resource.style != resourceFishShoal {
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
        let start = 2
        for z in start..<(start + 32) {
            for x in start..<(start + 32) {
                let cell = index(x: x, z: z)
                if !blocked.contains(cell) {
                    units.append(Unit(position: cellCenter(cell), path: [], kind: 0, selected: false))
                    occupied.insert(cell)
                    if units.count == unitCount { break }
                }
            }
            if units.count == unitCount { break }
        }
        var enemies = 0
        let enemyCamps: [(Int, Int)] = [(182, 182), (10, 182), (182, 10)]
        for (factionIndex, camp) in enemyCamps.enumerated() {
            let faction = Renderer.firstEnemyFaction + factionIndex
            for dz in -2...2 {
                for dx in -2...2 where abs(dx) + abs(dz) <= 3 {
                    let cell = index(x: camp.0 + dx, z: camp.1 + dz)
                    if blocked.contains(cell) || occupied.contains(cell) { continue }
                    var unit = Unit(position: cellCenter(cell), kind: 0, enemy: true)
                    unit.faction = faction
                    units.append(unit)
                    occupied.insert(cell)
                    enemies += 1
                    if enemies % 5 == 0 { break }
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
