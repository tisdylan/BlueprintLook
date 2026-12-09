# Blueprint Look - Minecraft Blueprint Previewer

Blueprint Look lets you preview Litematica, Axiom, Sponge, and MCEdit Minecraft blueprints in 3D directly in Finder with macOS Quick Look.

Select a `.litematic`, `.bp`, `.schem`, or `.schematic` file and press **Space**. Drag to inspect the build from any angle, or switch to the top view to check its footprint. Finder also shows thumbnails as you browse a folder. Blueprint Look reads the files locally and works with Minecraft closed.

![A red-and-white lighthouse with a copper roof, a keeper's cottage, and a wooden dock, rendered by Blueprint Look](examples/harbor-light.png)

Try the build shown above. [Harbor Light example blueprint](examples/harbor-light.litematic)

## Install

Blueprint Look targets macOS 13 or later and includes both Apple silicon and Intel binaries.

1. Download and extract the app, then move `Blueprint Look.app` into `/Applications` or `~/Applications`. [Download Blueprint Look.zip](packages/Blueprint%20Look.zip)
2. Open the app once, then select a blueprint in Finder and press **Space**.

You can also open a file from the app with **File → Open Blueprint…**. The packaged app uses an ad hoc signature for local use. If macOS blocks a downloaded copy, follow the source build instructions below.

## Controls

| Action | Control |
| --- | --- |
| Rotate around the model at the current zoom | Drag |
| Zoom in or out | Scroll, pinch, or press `+` / `-` with the model focused |
| Restore the initial angle and zoom | Double-click the model, or press `0` with the model focused |
| Fit the model to a particular view | Click **3D**, **Front**, or **Top** |

## Supported formats

| Format | Finder preview | Finder thumbnail |
| --- | --- | --- |
| Litematica (`.litematic`) | Combines saved regions at their original positions into a rotatable model. | Renders the 3D view. |
| Axiom (`.bp`) | Rebuilds the model from its block sections. If decoding fails and an embedded thumbnail is readable, displays that image. | Uses the embedded thumbnail when available, otherwise renders the model. |
| Sponge / WorldEdit (`.schem`) | Reads v1, v2, and v3 block schematics with an embedded block palette. | Renders the 3D view. |
| MCEdit / legacy WorldEdit (`.schematic`) | Reads Alpha schematics using numeric block IDs and metadata. Recognizes saved Schematica block names. | Renders the 3D view. |

The footer shows dimensions in **X × Y × Z** order and counts each occupied position once in the decoded model. Litematica, Sponge, and MCEdit dimensions include the saved empty space. Axiom dimensions span the occupied blocks.

## Rendering and file limits

Blocks use approximate material colors. Slabs, carpets, and snow layers retain their thickness. Stairs, fences, and custom block models use simplified shapes. Open the build in Minecraft to see resource-pack textures, entities, and block-entity details.

A file can be up to 64 MiB on disk, with up to 96 MiB of decompressed data. The decoder checks up to 32 million block positions and stores up to 750,000 occupied positions. Above 18,000 surface blocks, the renderer groups neighboring blocks. The footer shows the simplification factor alongside the original dimensions and count.

## Build from source

Install Xcode with its macOS SDK and Swift compiler. Run these commands from the directory containing `build.sh`.

```sh
mkdir -p "$HOME/Applications"
./build.sh "$HOME/Applications/Blueprint Look.app"
open "$HOME/Applications/Blueprint Look.app"
```

The script builds the app and both Quick Look extensions, combines the two CPU architectures, and verifies the bundle signature.

## License

Blueprint Look is available under the [MIT License](LICENSE).

The bundled legacy block registry uses the Minecraft 1.12 block names and legacy state mappings from [PrismarineJS minecraft-data](https://github.com/PrismarineJS/minecraft-data), distributed under the MIT license.
