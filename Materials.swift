import Foundation

struct BlockShape: Hashable {
    // Sixteenths of a block, in Minecraft model space.
    let minX, minY, minZ, maxX, maxY, maxZ: Int

    init(_ x: Int = 0, _ y: Int = 0, _ z: Int = 0, _ endX: Int = 16, _ endY: Int = 16, _ endZ: Int = 16) {
        minX = x; minY = y; minZ = z; maxX = endX; maxY = endY; maxZ = endZ
    }
    static let cube = BlockShape()
}

struct BlockMaterial: Hashable {
    let id: String
    let shape: BlockShape

    var isInvisible: Bool { ["minecraft:air", "minecraft:cave_air", "minecraft:void_air", "minecraft:structure_void"].contains(id) }

    init(id: String, properties: [String: Tag]) {
        self.id = id.contains(":") ? id : "minecraft:\(id)"
        let name = id.split(separator: ":").last.map(String.init) ?? id
        if name.hasSuffix("_slab"), properties["type"]?.string != "double" {
            let top = properties["type"]?.string == "top"
            shape = BlockShape(0, top ? 8 : 0, 0, 16, top ? 16 : 8, 16)
        } else if name == "snow" {
            let layers = Int(properties["layers"]?.string ?? "1") ?? 1
            shape = BlockShape(0, 0, 0, 16, max(1, min(8, layers)) * 2, 16)
        } else if name.hasSuffix("_carpet") || name.hasSuffix("_pressure_plate") {
            shape = BlockShape(0, 0, 0, 16, 1, 16)
        } else if name.hasSuffix("_fence") {
            shape = BlockShape(6, 0, 6, 10, 16, 10)
        } else if name == "dirt_path" || name == "farmland" {
            shape = BlockShape(0, 0, 0, 16, 15, 16)
        } else {
            shape = .cube
        }
    }

    var color: Int {
        let name = id.split(separator: ":").last.map(String.init) ?? id
        let exact: [String: Int] = [
            "snow_block": 0xe9f5ff, "powder_snow": 0xeaf5fa, "snow": 0xf5faff, "white_wool": 0xdcdad1,
            "grass_block": 0x70994e, "moss_block": 0x607b43, "dirt_path": 0xab8c54, "farmland": 0x715033,
            "podzol": 0x795237, "mycelium": 0x866e7d, "water": 0x427cba, "lava": 0xef7d25,
            "sand": 0xe1d4a4, "red_sand": 0xbf7045, "mud": 0x655750, "clay": 0xa5acbc,
            "bricks": 0xb36852, "tuff": 0x71796e, "gravel": 0x8a8482, "obsidian": 0x353044,
            "spruce_leaves": 0x48684d, "birch_leaves": 0x809453, "cherry_leaves": 0xdfa6ba,
            "glass": 0xb4d6d8, "gold_block": 0xe9c44f, "iron_block": 0xc9cacc, "diamond_block": 0x67d3c7,
            "emerald_block": 0x46b878, "lapis_block": 0x4264ae, "redstone_block": 0xb63830,
            "slime_block": 0x87c56b, "honey_block": 0xdca14a, "terracotta": 0xa46148,
            "glowstone": 0xca995e, "sea_lantern": 0xb5d8c9, "hay_block": 0xc5ac4c
        ]
        if let rgb = exact[name] { return rgb }
        let dyes: [(String, Int)] = [
            ("light_blue", 0x62b3d3), ("light_gray", 0xa5a7a2), ("white", 0xe3e2dc), ("orange", 0xd28443),
            ("magenta", 0xb45eaa), ("yellow", 0xe6c34c), ("lime", 0x86b643), ("pink", 0xe19fab),
            ("gray", 0x626568), ("cyan", 0x4c919b), ("purple", 0x8461a7), ("blue", 0x506aa9),
            ("brown", 0x856348), ("green", 0x677d3e), ("red", 0xb54e46), ("black", 0x37383b)
        ]
        for (prefix, rgb) in dyes where name.hasPrefix(prefix + "_") { return rgb }
        if name.contains("leaves") || name.contains("vine") || name.contains("grass") || name.contains("moss") { return 0x729153 }
        let families: [(String, Int)] = [
            ("dark_oak", 0x604832), ("pale_oak", 0xc7c2ac), ("spruce", 0x846646), ("birch", 0xd1bb88),
            ("jungle", 0xaa7956), ("acacia", 0xbd7954), ("mangrove", 0x91574d), ("cherry", 0xd5a6a3),
            ("oak", 0xb08c60), ("bamboo", 0xb9ae75), ("warped", 0x47847f), ("crimson", 0x815268),
            ("quartz", 0xe2ded5), ("sandstone", 0xdaca9d), ("end_stone", 0xd7d9a7), ("purpur", 0xb491b2),
            ("deepslate", 0x575961), ("blackstone", 0x49444e), ("andesite", 0x8d918d), ("granite", 0xa88272),
            ("diorite", 0xbfc1b9), ("stone", 0x929491), ("dirt", 0x947451), ("ice", 0x9ebfe6),
            ("oxidized_copper", 0x73a798), ("weathered_copper", 0x79a092), ("copper", 0xb97859),
            ("prismarine", 0x72a59c), ("nether", 0x83504d), ("basalt", 0x65636c), ("glass", 0xa7c9d2)
        ]
        return families.first(where: { name.contains($0.0) })?.1 ?? 0x98959e
    }
}

extension BlockMaterial {
    init(blockState state: String) throws {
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
