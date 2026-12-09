import Foundation

extension Blueprint {
    static func spongeSchematic(_ data: Data, filename: String) throws -> Blueprint {
        let raw = data.first == 10 ? data : try inflateNBT(data)
        var reader = NBTReader(raw, byteArrayKeys: ["BlockData", "Data"])
        let root = try reader.root()
        let schematic = root["Schematic"]?.fields ?? root
        guard let version = schematic["Version"]?.value, (1...3).contains(version) else {
            throw ReadError.invalid("This .schem file has an unrecognized Sponge schematic version.")
        }

        func dimension(_ key: String) throws -> Int {
            guard let value = schematic[key]?.value, let bits = Int16(exactly: value), bits != 0 else {
                throw ReadError.invalid("The schematic has an invalid \(key) dimension.")
            }
            return Int(UInt16(bitPattern: bits))
        }
        let width = try dimension("Width"), height = try dimension("Height"), depth = try dimension("Length")
        let volume = width * height * depth
        var world = World()
        try world.reserveCells(volume)

        // v3 nests its block palette and bytes together. Biomes have a separate palette.
        let container = version == 3 ? schematic["Blocks"]?.fields : schematic
        guard case .bytes(let data)? = container?[version == 3 ? "Data" : "BlockData"] else {
            throw ReadError.invalid("The schematic has no block data to preview.")
        }
        guard let entries = container?["Palette"]?.fields, !entries.isEmpty else {
            throw ReadError.invalid("Previewing a Sponge schematic requires a saved block palette.")
        }
        guard entries.count <= 65_536 else { throw ReadError.limit("The schematic block palette exceeds the preview limit.") }

        // IDs can be sparse. A present ID with a nil material denotes a known invisible block.
        var palette: [Int: Int?] = [:]
        for (state, tag) in entries {
            guard let id = tag.value, id >= 0, id <= Int32.max else {
                throw ReadError.invalid("The schematic contains an invalid palette index.")
            }
            let material = try BlockMaterial(spongeState: state)
            guard palette.updateValue(world.materialID(for: material), forKey: id) == nil else {
                throw ReadError.invalid("The schematic repeats a palette index.")
            }
        }
        var bytes = data.makeIterator()
        for i in 0..<volume {
            let id = try readPaletteIndex(&bytes)
            guard let material = palette[id] else { throw ReadError.invalid("A block refers to an unknown palette entry.") }
            if let material {
                // Offset is the paste anchor. The standalone model uses local block coordinates.
                try world.set(material, at: GridPoint(x: i % width, y: i / (width * depth), z: i / width % depth))
            }
        }
        guard bytes.next() == nil else { throw ReadError.invalid("The schematic has excess block data.") }
        return Blueprint(title: name(schematic["Metadata"]?.fields?["Name"], fallback: filename), format: "Sponge v\(version)",
                         dimensions: "\(width) × \(height) × \(depth)", count: world.blocks.count,
                         scene: VoxelScene(world), storedImage: nil, notice: nil)
    }
}

private func readPaletteIndex(_ bytes: inout Data.Iterator) throws -> Int {
    var value = 0
    for shift in stride(from: 0, through: 28, by: 7) {
        guard let byte = bytes.next() else { throw ReadError.invalid("The schematic block data is incomplete.") }
        guard shift != 28 || byte < 8 else { throw ReadError.invalid("A schematic palette index exceeds 32 signed bits.") }
        value |= Int(byte & 0x7f) << shift
        if byte < 0x80 { return value }
    }
    throw ReadError.invalid("Invalid schematic palette index.")
}

private extension BlockMaterial {
    init(spongeState state: String) throws {
        let invalid = ReadError.invalid("The schematic contains a malformed block state.")
        let parts = state.split(separator: "[", maxSplits: 1, omittingEmptySubsequences: false)
        guard let name = parts.first, !name.isEmpty, !name.contains("]") else { throw invalid }
        var properties: [String: Tag] = [:]
        if parts.count == 2 {
            guard parts[1].last == "]" else { throw invalid }
            let body = parts[1].dropLast()
            guard !body.contains("["), !body.contains("]") else { throw invalid }
            if !body.isEmpty {
                for pair in body.split(separator: ",", omittingEmptySubsequences: false) {
                    let fields = pair.split(separator: "=", omittingEmptySubsequences: false)
                    guard fields.count == 2, !fields[0].isEmpty, !fields[1].isEmpty,
                          properties.updateValue(.text(String(fields[1])), forKey: String(fields[0])) == nil else { throw invalid }
                }
            }
        }
        self.init(id: String(name), properties: properties)
    }
}
