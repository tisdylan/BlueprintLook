import Quartz

@objc(BlueprintLookPreviewController)
final class PreviewExtension: BlueprintViewController, QLPreviewingController {
    func preparePreviewOfFile(at url: URL) async throws {
        let blueprint = try await Task.detached(priority: .userInitiated) { try Blueprint.open(url) }.value
        try Task.checkCancellation()
        show(blueprint)
    }
}
