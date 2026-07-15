import Foundation
import simd

struct UnitVertex: Hashable {
    var position: SIMD4<Float>
    var normal: SIMD4<Float>
    var uv: SIMD4<Float>
}

struct PackedUnitVertex {
    var px: Float
    var py: Float
    var pz: Float
    var nx: Float
    var ny: Float
    var nz: Float
    var teamMask: Float
    var u: Float
    var v: Float
    init(_ vertex: UnitVertex) {
        px = vertex.position.x
        py = vertex.position.y
        pz = vertex.position.z
        nx = vertex.normal.x
        ny = vertex.normal.y
        nz = vertex.normal.z
        teamMask = vertex.normal.w
        u = vertex.uv.x
        v = vertex.uv.y
    }
}

struct UnitAnimationClip {
    var name: String
    var firstFrame: Int
    var frameCount: Int
    var fps: Float
}

struct UnitMeshAsset {
    var vertices: [UnitVertex]
    var indices: [UInt16]
    var vertexCount: Int
    var frameCount: Int
    var clips: [UnitAnimationClip]
}

struct UnitInstance {
    var offset: SIMD4<Float>
    var tint: SIMD4<Float>
    var animation: SIMD4<Float>
}

enum UnitWorkAnimation: Int {
    case none = 0
    case construction
    case berries
    case mine
    case farm
    case livestock
    case woodcut
}

private let unitModelAssetNames = [
    "worker", "falangita", "ossibeles", "hipparchos"
]

private struct UnitMeshError: Error {
    var message: String
}

private struct UnitMeshReader {
    let bytes: UnsafeRawBufferPointer
    var offset = 0

    var remaining: Int { bytes.count - offset }

    mutating func readUInt32() throws -> UInt32 {
        guard remaining >= MemoryLayout<UInt32>.size else {
            throw UnitMeshError(message: "unexpected end of file")
        }
        let raw = bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
        offset += MemoryLayout<UInt32>.size
        return UInt32(littleEndian: raw)
    }

    mutating func readFloat() throws -> Float {
        Float(bitPattern: try readUInt32())
    }

    mutating func readBytes(count: Int) throws -> UnsafeRawBufferPointer {
        guard count >= 0, remaining >= count else {
            throw UnitMeshError(message: "unexpected end of file")
        }
        let result = UnsafeRawBufferPointer(rebasing: bytes[offset..<(offset + count)])
        offset += count
        return result
    }
}

extension Renderer {
    static func loadUnitMeshAssets(lod: Int = 0) -> [UnitMeshAsset] {
        precondition(unitModelAssetNames.count == 4, "Exactly four unit assets are required")
        precondition(unitModelAssetNames.count == unitNames.count, "Unit asset order must match unit kinds")
        precondition((0...2).contains(lod), "Unit LOD must be in 0...2")

        let suffix = lod == 0 ? "" : "-lod\(lod)"
        let assets = unitModelAssetNames.map { loadUnitMesh(named: $0 + suffix) }
        precondition(assets.count == 4, "Exactly four unit assets are required")
        return assets
    }

    private static func loadUnitMesh(named name: String) -> UnitMeshAsset {
        guard let url = assetURL(
            name: name,
            extension: "unitmesh",
            subdirectory: "Assets/Generated/Models/Units"
        ) else {
            fatalError("Missing required unit model: \(name).unitmesh")
        }
        do {
            return try parseUnitMesh(at: url)
        } catch let error as UnitMeshError {
            fatalError("Invalid unit model \(name).unitmesh: \(error.message)")
        } catch {
            fatalError("Could not load unit model \(name).unitmesh: \(error)")
        }
    }

    private static func parseUnitMesh(at url: URL) throws -> UnitMeshAsset {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        return try data.withUnsafeBytes { bytes in
            var reader = UnitMeshReader(bytes: bytes)
            try validateUnitMeshHeader(reader: &reader)

            let vertexCount = Int(try reader.readUInt32())
            let frameCount = Int(try reader.readUInt32())
            let clipCount = Int(try reader.readUInt32())
            try validateUnitMeshSize(
                dataSize: bytes.count,
                vertexCount: vertexCount,
                frameCount: frameCount,
                clipCount: clipCount
            )

            var clips: [UnitAnimationClip] = []
            clips.reserveCapacity(clipCount)
            for _ in 0..<clipCount {
                clips.append(try readUnitClip(reader: &reader, totalFrameCount: frameCount))
            }
            guard Set(clips.map(\.name)).count == clips.count else {
                throw UnitMeshError(message: "animation clip names must be unique")
            }

            let storedVertexCount = vertexCount * frameCount
            var vertices: [UnitVertex] = []
            vertices.reserveCapacity(storedVertexCount)
            for _ in 0..<storedVertexCount {
                vertices.append(try readUnitVertex(reader: &reader))
            }
            guard reader.remaining == 0 else {
                throw UnitMeshError(message: "file contains trailing data")
            }
            return try makeIndexedUnitMesh(
                vertices: vertices,
                sourceVertexCount: vertexCount,
                frameCount: frameCount,
                clips: clips
            )
        }
    }

    private static func makeIndexedUnitMesh(
        vertices: [UnitVertex],
        sourceVertexCount: Int,
        frameCount: Int,
        clips: [UnitAnimationClip]
    ) throws -> UnitMeshAsset {
        var compactSources: [Int] = []
        var compactCandidates: [UnitVertex: [Int]] = [:]
        var indices: [UInt16] = []
        compactSources.reserveCapacity(sourceVertexCount / 2)
        indices.reserveCapacity(sourceVertexCount)

        for sourceIndex in 0..<sourceVertexCount {
            let firstFrameVertex = vertices[sourceIndex]
            let candidates = compactCandidates[firstFrameVertex] ?? []
            let match = candidates.first { compactIndex in
                animationTracksMatch(
                    sourceIndex,
                    compactSources[compactIndex],
                    vertices: vertices,
                    sourceVertexCount: sourceVertexCount,
                    frameCount: frameCount
                )
            }
            if let match {
                indices.append(UInt16(match))
                continue
            }
            guard compactSources.count < Int(UInt16.max) else {
                throw UnitMeshError(message: "indexed mesh exceeds UInt16 capacity")
            }
            let compactIndex = compactSources.count
            compactSources.append(sourceIndex)
            compactCandidates[firstFrameVertex, default: []].append(compactIndex)
            indices.append(UInt16(compactIndex))
        }

        var compactVertices: [UnitVertex] = []
        compactVertices.reserveCapacity(compactSources.count * frameCount)
        for frame in 0..<frameCount {
            let frameStart = frame * sourceVertexCount
            for sourceIndex in compactSources {
                compactVertices.append(vertices[frameStart + sourceIndex])
            }
        }
        return UnitMeshAsset(
            vertices: compactVertices,
            indices: indices,
            vertexCount: compactSources.count,
            frameCount: frameCount,
            clips: clips
        )
    }

    private static func animationTracksMatch(
        _ lhs: Int,
        _ rhs: Int,
        vertices: [UnitVertex],
        sourceVertexCount: Int,
        frameCount: Int
    ) -> Bool {
        for frame in 1..<frameCount {
            let frameStart = frame * sourceVertexCount
            if vertices[frameStart + lhs] != vertices[frameStart + rhs] {
                return false
            }
        }
        return true
    }

    private static func validateUnitMeshHeader(reader: inout UnitMeshReader) throws {
        let magic = try reader.readBytes(count: 8)
        guard magic.elementsEqual(Array("MRTSUNT1".utf8)) else {
            throw UnitMeshError(message: "incorrect magic value")
        }
        let version = try reader.readUInt32()
        guard version == 1 else {
            throw UnitMeshError(message: "unsupported version \(version)")
        }
    }

    private static func validateUnitMeshSize(
        dataSize: Int,
        vertexCount: Int,
        frameCount: Int,
        clipCount: Int
    ) throws {
        guard vertexCount > 0 else { throw UnitMeshError(message: "vertex count must be positive") }
        guard frameCount > 0 else { throw UnitMeshError(message: "frame count must be positive") }
        guard clipCount > 0 else { throw UnitMeshError(message: "clip count must be positive") }

        let clipBytes = try checkedProduct(clipCount, 44, label: "clip table")
        let storedVertices = try checkedProduct(vertexCount, frameCount, label: "vertex frames")
        let vertexBytes = try checkedProduct(storedVertices, 48, label: "vertex data")
        let contentBytes = try checkedSum(clipBytes, vertexBytes, label: "file data")
        let expectedSize = try checkedSum(24, contentBytes, label: "file size")
        guard expectedSize == dataSize else {
            throw UnitMeshError(message: "expected \(expectedSize) bytes, found \(dataSize)")
        }
    }

    private static func readUnitClip(
        reader: inout UnitMeshReader,
        totalFrameCount: Int
    ) throws -> UnitAnimationClip {
        let name = try readUnitClipName(reader: &reader)
        let firstFrame = Int(try reader.readUInt32())
        let frameCount = Int(try reader.readUInt32())
        let fps = try reader.readFloat()

        guard frameCount > 0 else {
            throw UnitMeshError(message: "clip \(name) has no frames")
        }
        let endFrame = try checkedSum(firstFrame, frameCount, label: "clip \(name) frame range")
        guard firstFrame < totalFrameCount, endFrame <= totalFrameCount else {
            throw UnitMeshError(message: "clip \(name) frame range is out of bounds")
        }
        guard fps.isFinite, fps > 0 else {
            throw UnitMeshError(message: "clip \(name) has an invalid frame rate")
        }
        return UnitAnimationClip(name: name, firstFrame: firstFrame, frameCount: frameCount, fps: fps)
    }

    private static func readUnitClipName(reader: inout UnitMeshReader) throws -> String {
        let bytes = try reader.readBytes(count: 32)
        guard let terminator = bytes.firstIndex(of: 0) else {
            throw UnitMeshError(message: "animation clip name is not null-terminated")
        }
        guard terminator > bytes.startIndex else {
            throw UnitMeshError(message: "animation clip has an empty name")
        }
        guard bytes[terminator..<bytes.endIndex].allSatisfy({ $0 == 0 }) else {
            throw UnitMeshError(message: "animation clip name is not null-padded")
        }
        guard let name = String(bytes: bytes[..<terminator], encoding: .utf8) else {
            throw UnitMeshError(message: "animation clip name is not valid UTF-8")
        }
        return name
    }

    private static func readUnitVertex(reader: inout UnitMeshReader) throws -> UnitVertex {
        let values = try (0..<12).map { _ in try reader.readFloat() }
        guard values.allSatisfy(\.isFinite) else {
            throw UnitMeshError(message: "vertex data contains a non-finite number")
        }
        return UnitVertex(
            position: SIMD4<Float>(values[0], values[1], values[2], values[3]),
            normal: SIMD4<Float>(values[4], values[5], values[6], values[7]),
            uv: SIMD4<Float>(values[8], values[9], values[10], values[11])
        )
    }

    private static func checkedProduct(_ lhs: Int, _ rhs: Int, label: String) throws -> Int {
        let (value, overflow) = lhs.multipliedReportingOverflow(by: rhs)
        guard !overflow else { throw UnitMeshError(message: "\(label) is too large") }
        return value
    }

    private static func checkedSum(_ lhs: Int, _ rhs: Int, label: String) throws -> Int {
        let (value, overflow) = lhs.addingReportingOverflow(rhs)
        guard !overflow else { throw UnitMeshError(message: "\(label) is too large") }
        return value
    }
}
