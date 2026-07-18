import Foundation
import simd

private let buildingModelAssetNames = [
    "oikos", "stratopedon", "pyrgos", "campo", "allevamento",
    "palizzata", "mura", "miniera", "deposito", "porto", "scuola", "mercato",
    "palizzata-segment", "mura-segment"
]

struct BuildingMeshAsset {
    var vertices: [BuildingVertex]
    var indices: [UInt16]
}

private struct BuildingOBJReference {
    var position: Int
    var texture: Int
    var normal: Int?
}

private struct BuildingOBJError: Error {
    var message: String
}

extension Renderer {
    static func loadBuildingMeshes() -> [BuildingMeshAsset] {
        precondition(buildingModelAssetNames.count == buildingNames.count + 2, "Building assets need primary meshes plus two defensive segments")
        return buildingModelAssetNames.map { name in
            guard let url = assetURL(
                name: name,
                extension: "obj",
                subdirectory: "Assets/Generated/Models/Buildings"
            ) else {
                fatalError("Missing required building model: \(name).obj")
            }
            do {
                return try parseBuildingOBJ(at: url)
            } catch let error as BuildingOBJError {
                fatalError("Invalid building model \(name).obj: \(error.message)")
            } catch {
                fatalError("Could not load building model \(name).obj: \(error)")
            }
        }
    }

    private static func parseBuildingOBJ(at url: URL) throws -> BuildingMeshAsset {
        let source = try String(contentsOf: url, encoding: .utf8)
        var positions: [SIMD3<Float>] = []
        var textureCoordinates: [SIMD2<Float>] = []
        var normals: [SIMD3<Float>] = []
        var vertices: [BuildingVertex] = []

        for (lineOffset, rawLine) in source.components(separatedBy: .newlines).enumerated() {
            let lineNumber = lineOffset + 1
            let line = rawLine.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)[0]
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard let command = fields.first else { continue }

            switch command {
            case "v":
                guard fields.count >= 4 else { throw objError(lineNumber, "vertex needs three coordinates") }
                positions.append(SIMD3<Float>(
                    try objFloat(fields[1], line: lineNumber),
                    try objFloat(fields[2], line: lineNumber),
                    try objFloat(fields[3], line: lineNumber)
                ))
            case "vt":
                guard fields.count >= 3 else { throw objError(lineNumber, "texture coordinate needs two values") }
                textureCoordinates.append(SIMD2<Float>(
                    try objFloat(fields[1], line: lineNumber),
                    try objFloat(fields[2], line: lineNumber)
                ))
            case "vn":
                guard fields.count >= 4 else { throw objError(lineNumber, "normal needs three coordinates") }
                normals.append(SIMD3<Float>(
                    try objFloat(fields[1], line: lineNumber),
                    try objFloat(fields[2], line: lineNumber),
                    try objFloat(fields[3], line: lineNumber)
                ))
            case "f":
                let references = try fields.dropFirst().map {
                    try objReference(
                        $0,
                        positionCount: positions.count,
                        textureCount: textureCoordinates.count,
                        normalCount: normals.count,
                        line: lineNumber
                    )
                }
                guard references.count >= 3 else { throw objError(lineNumber, "face needs at least three vertices") }
                for corner in 1..<(references.count - 1) {
                    let triangle = [references[0], references[corner], references[corner + 1]]
                    let a = positions[triangle[0].position]
                    let b = positions[triangle[1].position]
                    let c = positions[triangle[2].position]
                    let cross = simd_cross(b - a, c - a)
                    let crossLength = simd_length(cross)
                    guard crossLength > 0.000001 else { throw objError(lineNumber, "face contains a degenerate triangle") }
                    let faceNormal = cross / crossLength
                    for reference in triangle {
                        let suppliedNormal = reference.normal.map { normals[$0] } ?? faceNormal
                        let suppliedLength = simd_length(suppliedNormal)
                        let normal = suppliedLength > 0.000001 ? suppliedNormal / suppliedLength : faceNormal
                        vertices.append(BuildingVertex(
                            position: positions[reference.position],
                            normal: normal,
                            uv: textureCoordinates[reference.texture]
                        ))
                    }
                }
            default:
                continue
            }
        }

        guard !vertices.isEmpty else { throw BuildingOBJError(message: "model contains no drawable faces") }
        return try makeIndexedBuildingMesh(vertices)
    }

    private static func makeIndexedBuildingMesh(_ source: [BuildingVertex]) throws -> BuildingMeshAsset {
        var vertices: [BuildingVertex] = []
        var indices: [UInt16] = []
        var indexByVertex: [BuildingVertex: UInt16] = [:]
        vertices.reserveCapacity(source.count / 2)
        indices.reserveCapacity(source.count)
        for vertex in source {
            if let index = indexByVertex[vertex] {
                indices.append(index)
                continue
            }
            guard vertices.count < Int(UInt16.max) else {
                throw BuildingOBJError(message: "indexed mesh exceeds UInt16 capacity")
            }
            let index = UInt16(vertices.count)
            vertices.append(vertex)
            indexByVertex[vertex] = index
            indices.append(index)
        }
        return BuildingMeshAsset(vertices: vertices, indices: indices)
    }

    private static func objReference(
        _ field: Substring,
        positionCount: Int,
        textureCount: Int,
        normalCount: Int,
        line: Int
    ) throws -> BuildingOBJReference {
        let components = field.split(separator: "/", omittingEmptySubsequences: false)
        guard let positionText = components.first, !positionText.isEmpty,
              components.count >= 2, !components[1].isEmpty else {
            throw objError(line, "every face vertex must include position and texture indices")
        }
        let position = try objIndex(positionText, count: positionCount, line: line)
        let texture = try objIndex(components[1], count: textureCount, line: line)
        let normal: Int?
        if components.count >= 3, !components[2].isEmpty {
            normal = try objIndex(components[2], count: normalCount, line: line)
        } else {
            normal = nil
        }
        return BuildingOBJReference(position: position, texture: texture, normal: normal)
    }

    private static func objIndex(_ text: Substring, count: Int, line: Int) throws -> Int {
        guard let raw = Int(text), raw != 0 else { throw objError(line, "invalid OBJ index \(text)") }
        let resolved = raw > 0 ? raw - 1 : count + raw
        guard resolved >= 0, resolved < count else { throw objError(line, "OBJ index \(raw) is out of range") }
        return resolved
    }

    private static func objFloat(_ text: Substring, line: Int) throws -> Float {
        guard let value = Float(text), value.isFinite else { throw objError(line, "invalid number \(text)") }
        return value
    }

    private static func objError(_ line: Int, _ message: String) -> BuildingOBJError {
        BuildingOBJError(message: "line \(line): \(message)")
    }
}
