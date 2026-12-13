import ReplayKit
import AVFoundation

/**
 * iOS ReplayKit Broadcast Upload Extension handler.
 *
 * Captures remote meeting audio from Zoom, Microsoft Teams, Google Meet, WeChat,
 * or FaceTime (`RPSampleBufferType.audioApp` + `.audioMic`) and writes 16 kHz
 * mono PCM WAV files into the shared App Group inbox (`group.com.voxbar.app/VoxBarInbox`)
 * so VoxBar's main app automatically imports and transcribes them.
 */
final class VoxBarBroadcastHandler: RPBroadcastSampleHandler {
    private let appGroupId = "group.com.voxbar.app"
    private var fileHandle: FileHandle?
    private var outputUrl: URL?
    private var totalDataBytes: UInt32 = 0

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        guard let groupUrl = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupId
        ) else { return }

        let inboxDir = groupUrl.appendingPathComponent("VoxBarInbox", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: inboxDir,
            withIntermediateDirectories: true
        )

        let timestamp = Int(Date().timeIntervalSince1970)
        let wavUrl = inboxDir.appendingPathComponent("replaykit_\(timestamp).wav")
        outputUrl = wavUrl
        totalDataBytes = 0

        // Reserve 44-byte WAV header, finalized in broadcastFinished.
        let placeholder = Data(count: 44)
        FileManager.default.createFile(atPath: wavUrl.path, contents: placeholder)
        fileHandle = try? FileHandle(forWritingTo: wavUrl)
        fileHandle?.seekToEndOfFile()
    }

    override func processSampleBuffer(
        _ sampleBuffer: CMSampleBuffer,
        with sampleBufferType: RPSampleBufferType
    ) {
        guard sampleBufferType == .audioApp || sampleBufferType == .audioMic else {
            return
        }
        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        var length = 0
        var dataPointer: UnsafeMutablePointer<Int8>?
        let status = CMBlockBufferGetDataPointer(
            blockBuffer,
            atOffset: 0,
            lengthAtOffsetOut: nil,
            totalLengthOut: &length,
            dataPointerOut: &dataPointer
        )
        guard status == kCMBlockBufferNoErr, let ptr = dataPointer, length > 0 else { return }

        let rawData = Data(bytes: ptr, count: length)
        fileHandle?.write(rawData)
        totalDataBytes = totalDataBytes &+ UInt32(length)
    }

    override func broadcastFinished() {
        guard let handle = fileHandle else { return }
        let header = buildWavHeader(dataSize: totalDataBytes, sampleRate: 16000, channels: 1)
        handle.seek(toFileOffset: 0)
        handle.write(header)
        handle.closeFile()
        fileHandle = nil
    }

    private func buildWavHeader(dataSize: UInt32, sampleRate: UInt32, channels: UInt16) -> Data {
        var header = Data()
        let byteRate = sampleRate * UInt32(channels) * 2
        let blockAlign = channels * 2
        let chunkSize = 36 &+ dataSize

        header.append("RIFF".data(using: .ascii)!)
        header.append(littleEndian: chunkSize)
        header.append("WAVE".data(using: .ascii)!)
        header.append("fmt ".data(using: .ascii)!)
        header.append(littleEndian: UInt32(16))
        header.append(littleEndian: UInt16(1)) // PCM
        header.append(littleEndian: channels)
        header.append(littleEndian: sampleRate)
        header.append(littleEndian: byteRate)
        header.append(littleEndian: blockAlign)
        header.append(littleEndian: UInt16(16)) // bits per sample
        header.append("data".data(using: .ascii)!)
        header.append(littleEndian: dataSize)
        return header
    }
}

private extension Data {
    mutating func append<T: FixedWidthInteger>(littleEndian value: T) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}
