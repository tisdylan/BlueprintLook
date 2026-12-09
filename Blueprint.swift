import Foundation
import ImageIO

struct GridPoint: Hashable {
    var x: Int
    var y: Int
    var z: Int

    static let zero = GridPoint(x: 0, y: 0, z: 0)
    static func + (a: Self, b: Self) -> Self { .init(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z) }

    init(x: Int, y: Int, z: Int) { self.x = x; self.y = y; self.z = z }

    init(tag: Tag?) throws {
        guard let fields = tag?.fields, let x = fields["x"]?.value,
              let y = fields["y"]?.value, let z = fields["z"]?.value,
              [x, y, z].allSatisfy({ Int32(exactly: $0) != nil }) else {
            throw ReadError.invalid("A blueprint region is missing valid coordinates.")
        }
        self.init(x: x, y: y, z: z)
    }
}

struct GridBounds {
    var low: GridPoint
    var high: GridPoint

    init(_ point: GridPoint) { low = point; high = point }

    mutating func include(_ point: GridPoint) {
        low = .init(x: min(low.x, point.x), y: min(low.y, point.y), z: min(low.z, point.z))
        high = .init(x: max(high.x, point.x), y: max(high.y, point.y), z: max(high.z, point.z))
    }

    var dimensions: String { "\(high.x - low.x + 1) × \(high.y - low.y + 1) × \(high.z - low.z + 1)" }
}

struct World {
    var blocks: [GridPoint: Int] = [:]
    var materials: [BlockMaterial] = []
    private var ids: [BlockMaterial: Int] = [:]
    private var remainingCells = 32_000_000

    mutating func reserveCells(_ count: Int) throws {
        guard count <= remainingCells else { throw ReadError.limit("The blueprint exceeds the 32 million cell preview limit.") }
        remainingCells -= count
    }

    mutating func palette(_ tag: Tag?) throws -> [Int?] {
        guard let entries = tag?.items, !entries.isEmpty, entries.count <= 65_536 else {
            throw ReadError.invalid("The blueprint contains an empty or unsupported block palette.")
        }
        return try entries.map { entry in
            guard let id = entry.fields?["Name"]?.string, !id.isEmpty else {
                throw ReadError.invalid("A palette entry is missing its Minecraft block name.")
            }
            return materialID(for: BlockMaterial(id: id, properties: entry.fields?["Properties"]?.fields ?? [:]))
        }
    }

    mutating func materialID(for material: BlockMaterial) -> Int? {
        if material.isInvisible { return nil }
        if let index = ids[material] { return index }
        let index = materials.count
        ids[material] = index
        materials.append(material)
        return index
    }

    mutating func set(_ material: Int, at point: GridPoint) throws {
        blocks[point] = material
        guard blocks.count <= 750_000 else { throw ReadError.limit("The blueprint exceeds the 750,000 visible block preview limit.") }
    }
}

struct Blueprint {
    let title: String
    let format: String
    let dimensions: String?
    let count: Int
    let scene: VoxelScene?
    let storedImage: CGImage?
    let notice: String?

    static func readFile(_ url: URL) throws -> Data {
        guard let length = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, length <= 64 * 1024 * 1024 else {
            throw ReadError.limit("The blueprint exceeds the 64 MiB file preview limit.")
        }
        return try Data(contentsOf: url, options: .mappedIfSafe)
    }

    static func open(_ url: URL) throws -> Blueprint {
        let data = try readFile(url)
        let filename = url.deletingPathExtension().lastPathComponent
        switch url.pathExtension.lowercased() {
        case "bp": return try AxiomFile(data).preview(filename: filename)
        case "litematic": return try litematica(data, filename: filename)
        case "schem": return try spongeSchematic(data, filename: filename)
        case "schematic": return try legacySchematic(data, filename: filename)
        default: throw ReadError.invalid("Choose a .litematic, .bp, .schem, or .schematic blueprint.")
        }
    }

    static func name(_ tag: Tag?, fallback: String) -> String {
        guard let value = tag?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return fallback }
        return value
    }

    private static func litematica(_ data: Data, filename: String) throws -> Blueprint {
        let raw = data.first == 10 ? data : try inflateNBT(data)
        var reader = NBTReader(raw)
        let root = try reader.root()
        guard let regions = root["Regions"]?.fields, !regions.isEmpty else {
            throw ReadError.invalid("This file has no Litematica regions.")
        }
        var world = World()
        var bounds: GridBounds?
        for name in regions.keys.sorted() {
            guard let region = regions[name]?.fields else { throw ReadError.invalid("A Litematica region is incomplete.") }
            let position = try GridPoint(tag: region["Position"])
            let signed = try GridPoint(tag: region["Size"])
            let width = abs(signed.x), height = abs(signed.y), depth = abs(signed.z)
            guard width > 0, height > 0, depth > 0, width <= 32_000_000 / depth,
                  width * depth <= 32_000_000 / height else {
                throw ReadError.limit("A region has zero size or exceeds the 32 million cell preview limit.")
            }
            let volume = width * height * depth
            try world.reserveCells(volume)
            let low = position + GridPoint(x: min(0, signed.x + 1), y: min(0, signed.y + 1), z: min(0, signed.z + 1))
            if bounds == nil { bounds = GridBounds(low) }
            bounds?.include(low)
            bounds?.include(low + GridPoint(x: width - 1, y: height - 1, z: depth - 1))
            let palette = try world.palette(region["BlockStatePalette"])
            let bits = max(2, Int.bitWidth - (palette.count - 1).leadingZeroBitCount)
            guard let words = region["BlockStates"]?.packed, words.count >= (volume * bits + 63) / 64 else {
                throw ReadError.invalid("A Litematica region is missing packed block states.")
            }
            let mask = UInt64((1 << bits) - 1)
            for index in 0..<volume {
                let bit = index * bits
                let word = bit / 64, shift = bit % 64
                var value = words[word] >> shift
                if shift + bits > 64 { value |= words[word + 1] << (64 - shift) }
                let id = Int(value & mask)
                guard id < palette.count else { throw ReadError.invalid("A block refers to an unknown palette entry.") }
                if let material = palette[id] {
                    let point = GridPoint(x: index % width, y: index / (width * depth), z: index / width % depth)
                    try world.set(material, at: low + point)
                }
            }
        }
        let title = Self.name(root["Metadata"]?.fields?["Name"], fallback: filename)
        return Blueprint(title: title, format: "Litematica", dimensions: bounds?.dimensions, count: world.blocks.count,
                         scene: VoxelScene(world), storedImage: nil, notice: nil)
    }
}

struct AxiomFile {
    let header: [String: Tag]
    let thumbnail: Data
    let compressedBlocks: Data

    init(_ data: Data) throws {
        var input = BinaryReader(data: data)
        guard try input.number(UInt32.self) == 0x0ae5bb36 else {
            throw ReadError.invalid("This .bp file has no Axiom blueprint signature.")
        }
        var metadata = NBTReader(try input.section())
        header = try metadata.root()
        thumbnail = try input.section()
        compressedBlocks = try input.section()
    }

    func image(maxPixels: Int = 1200) -> CGImage? {
        guard !thumbnail.isEmpty, let source = CGImageSourceCreateWithData(thumbnail as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxPixels]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    func preview(filename: String) throws -> Blueprint {
        let title = Blueprint.name(header["Name"], fallback: filename)
        do {
            let world = try decodeBlocks()
            let scene = VoxelScene(world)
            return Blueprint(title: title, format: "Axiom", dimensions: scene.bounds?.dimensions, count: world.blocks.count,
                             scene: scene, storedImage: nil, notice: nil)
        } catch {
            guard let stored = image() else { throw error }
            return Blueprint(title: title, format: "Axiom", dimensions: nil, count: header["BlockCount"]?.value ?? 0,
                             scene: nil, storedImage: stored, notice: error.localizedDescription)
        }
    }

    private func decodeBlocks() throws -> World {
        var reader = try NBTReader(inflateNBT(compressedBlocks))
        let root = try reader.root()
        guard let sections = root["BlockRegion"]?.items else { throw ReadError.invalid("Unrecognized Axiom block layout.") }
        var world = World()
        for section in sections {
            guard let fields = section.fields, let states = fields["BlockStates"]?.fields else {
                throw ReadError.invalid("An Axiom section is missing block states.")
            }
            let coords = ["X", "Y", "Z"].map { fields[$0]?.value ?? 0 }
            guard coords.allSatisfy({ Int32(exactly: $0) != nil }) else { throw ReadError.invalid("An Axiom section has invalid coordinates.") }
            let origin = GridPoint(x: coords[0] * 16, y: coords[1] * 16, z: coords[2] * 16)
            try world.reserveCells(4096)
            let palette = try world.palette(states["palette"])
            if palette.count == 1, palette[0] == nil { continue }
            let bits = max(4, Int.bitWidth - (palette.count - 1).leadingZeroBitCount)
            let perWord = 64 / bits
            let words = states["data"]?.packed ?? []
            guard palette.count == 1 || words.count >= (4096 + perWord - 1) / perWord else {
                throw ReadError.invalid("An Axiom section has incomplete block data.")
            }
            let mask = UInt64((1 << bits) - 1)
            for index in 0..<4096 {
                // Minecraft sections pad each 64-bit word. Litematica spans word boundaries.
                let id = palette.count == 1 ? 0 : Int((words[index / perWord] >> ((index % perWord) * bits)) & mask)
                guard id < palette.count else { throw ReadError.invalid("An Axiom block refers to an unknown palette entry.") }
                if let material = palette[id] {
                    let point = GridPoint(x: index & 15, y: index >> 8, z: (index >> 4) & 15)
                    try world.set(material, at: origin + point)
                }
            }
        }
        return world
    }
}
