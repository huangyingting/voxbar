import AVFoundation
import Foundation

/// Reference bridge for an iOS ReplayKit Broadcast Upload Extension (`RPBroadcastSampleHandler`)
/// or Share Extension that writes captured meeting audio chunks into a shared App Group container
/// (`group.com.voxbar.app`) so the main VoxBar Flutter app can ingest and transcribe them locally.
final class VoxBarReplayKitBridge {
  static let defaultAppGroupId = "group.com.voxbar.app"

  static func sharedInboxDirectory(appGroupId: String = defaultAppGroupId) -> URL {
    if let container = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: appGroupId
    ) {
      let inbox = container.appendingPathComponent("VoxBarInbox", isDirectory: true)
      try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
      return inbox
    }
    let fallback = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
      .appendingPathComponent("VoxBarInbox", isDirectory: true)
    try? FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true)
    return fallback
  }
}
