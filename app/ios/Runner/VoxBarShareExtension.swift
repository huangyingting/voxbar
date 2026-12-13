import Foundation
import UniformTypeIdentifiers

/**
 * iOS Share Extension bridge helper.
 *
 * Copies audio recordings (Voice Memos, WeChat, WhatsApp, DingTalk) and text/PDF
 * attachments into the App Group shared inbox (`group.com.voxbar.app/VoxBarInbox`)
 * so VoxBar can transcribe or index them offline on next launch.
 */
final class VoxBarShareInboxWriter {
    static let appGroupId = "group.com.voxbar.app"

    @discardableResult
    static func copySharedFileToInbox(_ sourceUrl: URL) -> URL? {
        guard let groupUrl = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupId
        ) else { return nil }

        let inboxDir = groupUrl.appendingPathComponent("VoxBarInbox", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: inboxDir,
            withIntermediateDirectories: true
        )

        let timestamp = Int(Date().timeIntervalSince1970)
        let safeName = sourceUrl.lastPathComponent.isEmpty
            ? "shared_\(timestamp).m4a"
            : "\(timestamp)_\(sourceUrl.lastPathComponent)"
        let destUrl = inboxDir.appendingPathComponent(safeName)

        let accessed = sourceUrl.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                sourceUrl.stopAccessingSecurityScopedResource()
            }
        }
        do {
            if FileManager.default.fileExists(atPath: destUrl.path) {
                try FileManager.default.removeItem(at: destUrl)
            }
            try FileManager.default.copyItem(at: sourceUrl, to: destUrl)
            return destUrl
        } catch {
            return nil
        }
    }
}
