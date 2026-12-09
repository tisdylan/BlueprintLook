import QuickLookThumbnailing

private extension CGContext {
    var thumbnailBounds: CGRect {
        convertToUserSpace(CGRect(x: 0, y: 0, width: width, height: height))
    }
}

@objc(BlueprintLookThumbnailProvider)
final class ThumbnailExtension: QLThumbnailProvider {
    override func provideThumbnail(for request: QLFileThumbnailRequest,
                                   _ handler: @escaping (QLThumbnailReply?, Error?) -> Void) {
        do {
            let url = request.fileURL
            let size = request.maximumSize
            if url.pathExtension.lowercased() == "bp" {
                let file = try AxiomFile(Blueprint.readFile(url))
                if let image = file.image(maxPixels: max(32, Int(max(size.width, size.height) * request.scale))) {
                    handler(QLThumbnailReply(contextSize: size, drawing: { ctx in
                        let rect = ctx.thumbnailBounds
                        let scale = min(rect.width / Double(image.width), rect.height / Double(image.height))
                        let w = Double(image.width) * scale, h = Double(image.height) * scale
                        ctx.draw(image, in: CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h))
                        return true
                    }), nil)
                    return
                }
            }
            let item = try Blueprint.open(url)
            guard let scene = item.scene else { throw ReadError.invalid("No block geometry is available.") }
            let painter = VoxelPainter(scene)
            handler(QLThumbnailReply(contextSize: size, drawing: { ctx in
                painter.draw(in: ctx, rect: ctx.thumbnailBounds)
                return true
            }), nil)
        } catch { handler(nil, error) }
    }
}
