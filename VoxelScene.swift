import CoreGraphics
import Foundation
import simd

private let neighbors = [
    GridPoint(x: -1, y: 0, z: 0), GridPoint(x: 1, y: 0, z: 0),
    GridPoint(x: 0, y: -1, z: 0), GridPoint(x: 0, y: 1, z: 0),
    GridPoint(x: 0, y: 0, z: -1), GridPoint(x: 0, y: 0, z: 1)
]

struct SurfaceBlock {
    let position: SIMD3<Double>
    let material: Int
    let faces: UInt8
    let tint: Int
}

struct VoxelScene {
    let blocks: [SurfaceBlock]
    let materials: [BlockMaterial]
    let bounds: GridBounds?
    let stride: Int

    init(_ world: World) {
        materials = world.materials
        var extent: GridBounds?
        for point in world.blocks.keys {
            if extent == nil { extent = GridBounds(point) } else { extent?.include(point) }
        }
        bounds = extent
        var cells = world.blocks
        var step = 1
        let maxSurfaceBlocks = 18_000
        while true {
            var visible: [SurfaceBlock] = []
            for (point, material) in cells {
                let shape = step == 1 ? materials[material].shape : .cube
                let touches = [shape.minX == 0, shape.maxX == 16, shape.minY == 0, shape.maxY == 16,
                               shape.minZ == 0, shape.maxZ == 16]
                var faces: UInt8 = 0
                for (i, delta) in neighbors.enumerated() {
                    if touches[i], let neighbor = cells[point + delta], step > 1 || materials[neighbor].shape == .cube {
                        continue
                    }
                    faces |= 1 << i
                }
                if faces != 0 {
                    let tint = ((point.x &* 19) ^ (point.y &* 7) ^ (point.z &* 13)) & 3
                    visible.append(SurfaceBlock(position: .init(Double(point.x), Double(point.y), Double(point.z)),
                                                material: material, faces: faces, tint: tint))
                    if visible.count > maxSurfaceBlocks { break }
                }
            }
            if visible.count <= maxSurfaceBlocks {
                blocks = visible
                stride = step
                return
            }
            // Choose a deterministic upper cell for each 2³ tile so roofs and foliage keep their color.
            var tiles: [GridPoint: (rank: Int, material: Int)] = [:]
            for (p, material) in cells {
                let tile = GridPoint(x: p.x >> 1, y: p.y >> 1, z: p.z >> 1)
                let rank = (p.y & 1) * 4 + (p.z & 1) * 2 + (p.x & 1)
                if rank > (tiles[tile]?.rank ?? -1) { tiles[tile] = (rank, material) }
            }
            cells = tiles.mapValues(\.material)
            step *= 2
        }
    }
}

struct Camera {
    var yaw: Double
    var pitch: Double
    var zoom = 1.0

    static let perspective = Camera(yaw: 0.66, pitch: 0.55)
    static let front = Camera(yaw: .pi, pitch: 0)
    static let top = Camera(yaw: 0, pitch: .pi / 2)
}

private struct Basis {
    let right, up, eye: SIMD3<Double>

    init(_ camera: Camera) {
        let x = sin(camera.yaw), z = cos(camera.yaw), y = sin(camera.pitch), flat = cos(camera.pitch)
        right = .init(z, 0, -x)
        up = .init(-x * y, flat, -z * y)
        eye = .init(x * flat, y, z * flat)
    }
    func project(_ p: SIMD3<Double>) -> SIMD3<Double> {
        .init(simd_dot(p, right), simd_dot(p, up), simd_dot(p, eye))
    }
}

private extension BlockShape {
    func corners(in basis: Basis) -> [SIMD3<Double>] {
        (0..<8).map { i in
            let x = (i & 1 == 0) ? minX : maxX
            let y = (i & 2 == 0) ? minY : maxY
            let z = (i & 4 == 0) ? minZ : maxZ
            return basis.project(SIMD3(Double(x), Double(y), Double(z)) / 16)
        }
    }
}

private struct ProjectedBlock {
    let origin: SIMD3<Double>
    let block: SurfaceBlock
}

struct ModelFraming {
    let pivot: SIMD3<Double>
    let fittedSize: CGSize

    func scale(in rect: CGRect, zoom: Double) -> CGFloat {
        min(rect.width / fittedSize.width, rect.height / fittedSize.height) * 0.86 * zoom
    }
}

struct VoxelPainter {
    private static let loops = [[0, 2, 6, 4], [1, 5, 7, 3], [0, 4, 5, 1],
                                [2, 3, 7, 6], [0, 1, 3, 2], [4, 6, 7, 5]]
    private static let lights = [0.85, 0.72, 0.57, 1.0, 0.88, 0.76]
    let scene: VoxelScene
    private let colors: [[CGColor]]
    private let outlines: [[CGColor]]

    init(_ scene: VoxelScene) {
        self.scene = scene
        func shades(_ material: BlockMaterial, contrast: Double) -> [CGColor] {
            let rgb = material.color
            return (0..<24).map { index in
                let shade = Self.lights[index / 4] * (0.978 + Double(index % 4) * 0.007) * contrast
                return CGColor(srgbRed: Double(rgb >> 16) / 255 * shade,
                               green: Double((rgb >> 8) & 255) / 255 * shade,
                               blue: Double(rgb & 255) / 255 * shade, alpha: 1)
            }
        }
        colors = scene.materials.map { shades($0, contrast: 1) }
        outlines = scene.materials.map { shades($0, contrast: 0.91) }
    }

    private func projectedShapes(in basis: Basis) -> [[SIMD3<Double>]] {
        scene.materials.map { (scene.stride == 1 ? $0.shape : .cube).corners(in: basis) }
    }

    func framing(for camera: Camera) -> ModelFraming? {
        guard !scene.blocks.isEmpty else { return nil }
        let basis = Basis(camera)
        let shapeBounds = projectedShapes(in: basis).map { corners in
            (low: corners.reduce(corners[0], simd_min), high: corners.reduce(corners[0], simd_max))
        }
        var low = SIMD3<Double>(repeating: .infinity), high = -low
        for block in scene.blocks {
            let origin = basis.project(block.position)
            let shape = shapeBounds[block.material]
            low = simd_min(low, origin + shape.low)
            high = simd_max(high, origin + shape.high)
        }
        let center = (low + high) / 2
        // Keep the fitted center in model space so orbiting cannot move the pivot or refit the silhouette.
        let pivot = basis.right * center.x + basis.up * center.y + basis.eye * center.z
        return ModelFraming(pivot: pivot, fittedSize: CGSize(width: high.x - low.x, height: high.y - low.y))
    }

    static func background(in ctx: CGContext, rect: CGRect, dark: Bool) {
        let top = dark ? CGColor(srgbRed: 0.22, green: 0.30, blue: 0.35, alpha: 1)
                       : CGColor(srgbRed: 0.78, green: 0.83, blue: 0.85, alpha: 1)
        let bottom = dark ? CGColor(srgbRed: 0.12, green: 0.17, blue: 0.21, alpha: 1)
                          : CGColor(srgbRed: 0.65, green: 0.73, blue: 0.78, alpha: 1)
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [bottom, top] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: .init(x: rect.midX, y: rect.minY), end: .init(x: rect.midX, y: rect.maxY), options: [])
    }

    func draw(in ctx: CGContext, rect: CGRect, camera: Camera = .perspective,
              framing: ModelFraming? = nil, dark: Bool = true) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: rect)
        Self.background(in: ctx, rect: rect, dark: dark)
        guard rect.width > 0, rect.height > 0, let framing = framing ?? self.framing(for: .perspective) else { return }

        let basis = Basis(camera)
        let projected = projectedShapes(in: basis)
        let faceDots = [-basis.eye.x, basis.eye.x, -basis.eye.y, basis.eye.y, -basis.eye.z, basis.eye.z]
        let frontFaces = (0..<6).filter { faceDots[$0] > 1e-8 }
        let drawing = scene.blocks.map { ProjectedBlock(origin: basis.project($0.position), block: $0) }
            .sorted { $0.origin.z < $1.origin.z }
        let scale = framing.scale(in: rect, zoom: camera.zoom)
        let pivot = basis.project(framing.pivot)
        ctx.translateBy(x: rect.midX, y: rect.midY)
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -pivot.x, y: -pivot.y)
        ctx.setLineJoin(.round)
        ctx.setLineWidth(min(0.025, 0.55 / scale))
        for item in drawing {
            let b = item.block
            let corners = projected[b.material]
            for face in frontFaces where b.faces & (1 << face) != 0 {
                let shade = face * 4 + b.tint
                ctx.setFillColor(colors[b.material][shade])
                ctx.setStrokeColor((scale > 5 ? outlines : colors)[b.material][shade])
                for (i, index) in Self.loops[face].enumerated() {
                    let point = CGPoint(x: item.origin.x + corners[index].x, y: item.origin.y + corners[index].y)
                    if i == 0 { ctx.move(to: point) } else { ctx.addLine(to: point) }
                }
                ctx.closePath()
                ctx.drawPath(using: .fillStroke)
            }
        }
    }
}
