import Foundation

private struct LegacyBlockRegistry {
    struct Entry: Decodable {
        let id: Int
        let name: String
        let defaultState: String
        let variants: [Int: String]?
    }

    let byID: [Int: Entry]
    let byName: [String: Entry]

    static let bundled = Result {
        guard let url = Bundle.main.url(forResource: "LegacyBlockStates", withExtension: "json") else {
            throw ReadError.invalid("The legacy block registry is missing from Blueprint Look.")
        }
        let entries = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: url))
        return LegacyBlockRegistry(byID: Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) }),
                                   byName: Dictionary(uniqueKeysWithValues: entries.map { ("minecraft:" + $0.name, $0) }))
    }

    func material(id: Int, metadata: Int, savedName: String?) throws -> BlockMaterial {
        let entry: Entry?
        if let savedName { entry = byName[savedName] } else { entry = byID[id] }
        guard let entry else { return BlockMaterial(id: savedName ?? "legacy:block_\(id)", properties: [:]) }
        return try BlockMaterial(blockState: entry.variants?[metadata] ?? entry.defaultState)
    }
}

private enum LegacyHighBits {
    case none, packed(Data, evenInHighNibble: Bool), unpacked(Data)

    init(root: [String: Tag], volume: Int) throws {
        if let tag = root["AddBlocks"] {
            guard case .bytes(let bytes) = tag, bytes.count <= (volume + 1) / 2 else {
                throw ReadError.invalid("The schematic has invalid extended block IDs.")
            }
            // MCEdit and Schematica write the even block first in the high nibble.
            // WorldEdit's writer adds paste coordinates and puts the even block in the low nibble.
            let fromWorldEdit = root["WEOriginX"] != nil && root["SchematicaMapping"] == nil
            self = .packed(bytes, evenInHighNibble: !fromWorldEdit)
        } else if let tag = root["Add"] {
            guard case .bytes(let bytes) = tag, bytes.count == volume else {
                throw ReadError.invalid("The schematic has invalid unpacked block IDs.")
            }
            self = .unpacked(bytes)
        } else { self = .none }
    }

    func value(at index: Int) -> Int {
        switch self {
        case .none: return 0
        case .unpacked(let bytes): return Int(bytes[bytes.startIndex + index]) << 8
        case let .packed(bytes, evenInHighNibble):
            guard index / 2 < bytes.count else { return 0 }
            let pair = bytes[bytes.startIndex + index / 2]
            let highNibble = index.isMultiple(of: 2) == evenInHighNibble
            return Int(highNibble ? pair >> 4 : pair & 15) << 8
        }
    }
}

extension Blueprint {
    static func legacySchematic(_ data: Data, filename: String) throws -> Blueprint {
        let raw = data.first == 10 ? data : try inflateNBT(data)
        var reader = NBTReader(raw, byteArrayKeys: ["Blocks", "Data", "AddBlocks", "Add"])
        let root = try reader.root()
        guard root["Materials"]?.string == "Alpha" else {
            throw ReadError.invalid("Previewing a .schematic file requires the MCEdit Alpha material format.")
        }
        func dimension(_ key: String) throws -> Int {
            guard let value = root[key]?.value, (1...Int(Int16.max)).contains(value) else {
                throw ReadError.invalid("The schematic has an invalid \(key) dimension.")
            }
            return value
        }
        let width = try dimension("Width"), height = try dimension("Height"), depth = try dimension("Length")
        let layer = width * depth, volume = layer * height
        var world = World()
        try world.reserveCells(volume)
        guard case .bytes(let blocks)? = root["Blocks"], blocks.count == volume,
              case .bytes(let metadata)? = root["Data"], metadata.count == volume else {
            throw ReadError.invalid("The schematic's block arrays do not match its dimensions.")
        }
        let highBits = try LegacyHighBits(root: root, volume: volume)
        let registry = try LegacyBlockRegistry.bundled.get()
        var savedNames: [Int: String] = [:]
        for (name, tag) in root["SchematicaMapping"]?.fields ?? [:] {
            guard !name.isEmpty, let id = tag.value, (0...65535).contains(id),
                  savedNames.updateValue(name.contains(":") ? name : "minecraft:\(name)", forKey: id) == nil else {
                throw ReadError.invalid("The schematic has an invalid saved block mapping.")
            }
        }
        var palette: [Int: Int?] = [:]
        let zeroIsAir = savedNames[0] == nil || savedNames[0] == "minecraft:air"
        for (i, low) in blocks.enumerated() {
            let id = Int(low) | highBits.value(at: i)
            if id == 0 && zeroIsAir { continue }
            let variant = Int(metadata[metadata.startIndex + i] & 15)
            let key = (id << 4) | variant
            let material: Int?
            if let cached = palette[key] {
                material = cached
            } else {
                material = try world.materialID(for: registry.material(id: id, metadata: variant, savedName: savedNames[id]))
                palette.updateValue(material, forKey: key)
            }
            if let material {
                try world.set(material, at: GridPoint(x: i % width, y: i / layer, z: i / width % depth))
            }
        }
        return Blueprint(title: filename, format: "MCEdit", dimensions: "\(width) × \(height) × \(depth)",
                         count: world.blocks.count, scene: VoxelScene(world), storedImage: nil, notice: nil)
    }
}
