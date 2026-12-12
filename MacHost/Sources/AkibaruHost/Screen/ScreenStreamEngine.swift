import Foundation
import CoreGraphics
import CoreMedia
import CoreVideo
import ScreenCaptureKit
import VideoToolbox
import SharedKit

/// Captures a macOS display or window via `ScreenCaptureKit` (`SCStream`) and encodes
/// low-latency AVCC H.264 frames via `VideoToolbox` (`VTCompressionSession`).
public final class ScreenStreamEngine: NSObject, @unchecked Sendable {
    private let targetProvider: ScreenTargetProvider
    private let logger: AkibaruLogger
    private let captureQueue = DispatchQueue(label: "com.akibaru.host.screen.capture", qos: .userInteractive)
    private let lock = NSLock()

    private var stream: SCStream?
    private var compressionSession: VTCompressionSession?
    private var activeTargetId: UInt32 = 0
    private var activeTargetBounds: CGRect = CGDisplayBounds(CGMainDisplayID())
    private var encodedWidth: Int = 0
    private var encodedHeight: Int = 0
    private var targetBitrateKbps: Int = ScreenStreamConfig.defaultBitrateKbps
    private var forceNextKeyframe: Bool = true
    private var isStreamingFlag: Bool = false

    // Live metrics
    private var framesSentCount: Int = 0
    private var droppedFramesCount: Int = 0
    private var recentFrameTimestamps: [CFTimeInterval] = []
    private var recentByteSamples: [(time: CFTimeInterval, bytes: Int)] = []

    public var onFrame: (@Sendable (ScreenFramePacket) -> Void)?
    public var onStopped: (@Sendable (String?) -> Void)?

    public init(targetProvider: ScreenTargetProvider = ScreenTargetProvider(), logger: AkibaruLogger = .shared) {
        self.targetProvider = targetProvider
        self.logger = logger
        super.init()
    }

    deinit {
        stopSync(reason: nil, notify: false)
    }

    public var isStreaming: Bool {
        lock.withLock { isStreamingFlag }
    }

    public var currentTargetBounds: CGRect {
        lock.withLock { activeTargetBounds }
    }

    public func currentStats() -> ScreenStreamStats {
        lock.lock()
        defer { lock.unlock() }
        let now = CFAbsoluteTimeGetCurrent()
        let cutoff = now - 2.0
        recentFrameTimestamps.removeAll { $0 < cutoff }
        recentByteSamples.removeAll { $0.time < cutoff }

        let fps = Double(recentFrameTimestamps.count) / 2.0
        let totalBytes = recentByteSamples.reduce(0) { $0 + $1.bytes }
        let measuredKbps = isStreamingFlag ? Int((Double(totalBytes) * 8.0 / 2.0) / 1000.0) : 0

        return ScreenStreamStats(
            isStreaming: isStreamingFlag,
            fps: (fps * 10).rounded() / 10,
            framesSent: framesSentCount,
            droppedFrames: droppedFramesCount,
            bitrateKbps: measuredKbps > 0 ? measuredKbps : (isStreamingFlag ? targetBitrateKbps : 0)
        )
    }

    /// Computes even H.264 output dimensions capped to `maxWidth` while preserving aspect ratio.
    public static func scaledDimensions(sourceWidth: Int, sourceHeight: Int, maxWidth: Int) -> (width: Int, height: Int) {
        let clampedMaxWidth = max(320, maxWidth)
        let srcW = max(2, sourceWidth)
        let srcH = max(2, sourceHeight)

        let scale = srcW > clampedMaxWidth ? Double(clampedMaxWidth) / Double(srcW) : 1.0
        var outW = Int((Double(srcW) * scale).rounded())
        var outH = Int((Double(srcH) * scale).rounded())
        // H.264 requires even dimensions
        outW = max(2, outW - (outW % 2))
        outH = max(2, outH - (outH % 2))
        return (outW, outH)
    }

    /// Starts capturing and H.264 encoding for the requested target.
    /// Returns the actual encoded `(width, height)` and target bounds.
    public func start(config: ScreenStreamConfig) async throws -> (width: Int, height: Int, bounds: CGRect) {
        stopSync(reason: nil, notify: false)

        let resolved = try await targetProvider.resolveTarget(for: config)
        let dims = Self.scaledDimensions(
            sourceWidth: resolved.sourceWidth,
            sourceHeight: resolved.sourceHeight,
            maxWidth: config.maxWidth
        )
        let fps = max(1, min(config.fps, 60))
        let bitrateKbps = max(250, min(config.bitrateKbps, 20_000))

        let vtSession = try createCompressionSession(
            width: dims.width,
            height: dims.height,
            fps: fps,
            bitrateKbps: bitrateKbps
        )

        let streamConfig = SCStreamConfiguration()
        streamConfig.width = dims.width
        streamConfig.height = dims.height
        streamConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        streamConfig.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        streamConfig.showsCursor = true
        streamConfig.queueDepth = 3

        let scStream = SCStream(filter: resolved.filter, configuration: streamConfig, delegate: self)
        try scStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: captureQueue)

        lock.withLock {
            self.compressionSession = vtSession
            self.stream = scStream
            self.activeTargetId = config.targetId
            self.activeTargetBounds = resolved.bounds
            self.encodedWidth = dims.width
            self.encodedHeight = dims.height
            self.targetBitrateKbps = bitrateKbps
            self.forceNextKeyframe = true
            self.framesSentCount = 0
            self.droppedFramesCount = 0
            self.recentFrameTimestamps.removeAll()
            self.recentByteSamples.removeAll()
            self.isStreamingFlag = true
        }

        do {
            try await scStream.startCapture()
        } catch {
            stopSync(reason: error.localizedDescription, notify: false)
            logger.error(.screen, "Failed to start SCStream capture", metadata: [
                "targetId": String(config.targetId),
                "error": error.localizedDescription
            ])
            throw ScreenCaptureError.streamFailed(error.localizedDescription)
        }

        logger.info(.screen, "Screen stream started", metadata: [
            "targetId": String(config.targetId),
            "kind": config.targetKind.rawValue,
            "resolution": "\(dims.width)x\(dims.height)",
            "fps": String(fps),
            "bitrateKbps": String(bitrateKbps)
        ])

        return (dims.width, dims.height, resolved.bounds)
    }

    public func stop(reason: String? = nil) {
        stopSync(reason: reason, notify: true)
    }

    public func requestKeyframe() {
        lock.lock()
        forceNextKeyframe = true
        lock.unlock()
        logger.debug(.screen, "Keyframe requested")
    }

    private func stopSync(reason: String?, notify: Bool) {
        lock.lock()
        let wasStreaming = isStreamingFlag
        isStreamingFlag = false
        let oldStream = stream
        stream = nil
        let oldSession = compressionSession
        compressionSession = nil
        let callback = onStopped
        lock.unlock()

        if let oldStream {
            Task {
                try? await oldStream.stopCapture()
            }
        }
        if let oldSession {
            VTCompressionSessionInvalidate(oldSession)
        }

        if wasStreaming {
            logger.info(.screen, "Screen stream stopped", metadata: [
                "reason": reason ?? "client_request"
            ])
            if notify {
                callback?(reason)
            }
        }
    }

    // MARK: - VideoToolbox H.264 Encoder

    private func createCompressionSession(
        width: Int,
        height: Int,
        fps: Int,
        bitrateKbps: Int
    ) throws -> VTCompressionSession {
        var sessionOut: VTCompressionSession?
        let refcon = Unmanaged.passUnretained(self).toOpaque()

        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: Int32(width),
            height: Int32(height),
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: Self.compressionOutputCallback,
            refcon: refcon,
            compressionSessionOut: &sessionOut
        )

        guard status == noErr, let session = sessionOut else {
            throw ScreenCaptureError.encoderCreationFailed(status)
        }

        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_Baseline_AutoLevel)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: bitrateKbps * 1000))
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: NSNumber(value: fps))
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: NSNumber(value: fps * 2))
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, value: NSNumber(value: 2.0))

        VTCompressionSessionPrepareToEncodeFrames(session)
        return session
    }

    private static let compressionOutputCallback: VTCompressionOutputCallback = {
        outputCallbackRefCon, _, status, infoFlags, sampleBuffer in
        guard let outputCallbackRefCon else { return }
        let engine = Unmanaged<ScreenStreamEngine>.fromOpaque(outputCallbackRefCon).takeUnretainedValue()
        engine.handleEncodedSample(status: status, infoFlags: infoFlags, sampleBuffer: sampleBuffer)
    }

    private func handleEncodedSample(
        status: OSStatus,
        infoFlags: VTEncodeInfoFlags,
        sampleBuffer: CMSampleBuffer?
    ) {
        guard status == noErr, let sampleBuffer, !infoFlags.contains(.frameDropped) else {
            lock.lock()
            droppedFramesCount += 1
            lock.unlock()
            return
        }

        guard let dataBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else {
            return
        }

        // Determine whether this is an IDR keyframe
        var isKeyframe = true
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[CFString: Any]],
           let first = attachments.first,
           let notSync = first[kCMSampleAttachmentKey_NotSync] as? Bool {
            isKeyframe = !notSync
        }

        // Extract raw SPS and PPS parameter sets on keyframes
        var spsData: Data?
        var ppsData: Data?
        if isKeyframe, let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer) {
            spsData = Self.extractParameterSet(from: formatDesc, index: 0)
            ppsData = Self.extractParameterSet(from: formatDesc, index: 1)
        }

        // Extract 4-byte length-prefixed AVCC NAL units directly from CMBlockBuffer
        var totalLength = 0
        var dataPointer: UnsafeMutablePointer<Int8>?
        let blockStatus = CMBlockBufferGetDataPointer(
            dataBuffer,
            atOffset: 0,
            lengthAtOffsetOut: nil,
            totalLengthOut: &totalLength,
            dataPointerOut: &dataPointer
        )
        guard blockStatus == kCMBlockBufferNoErr, let dataPointer, totalLength > 0 else {
            return
        }
        let avccData = Data(bytes: dataPointer, count: totalLength)

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let timestampUs: Int64
        if pts.isValid && pts.timescale > 0 {
            timestampUs = Int64((Double(pts.value) / Double(pts.timescale)) * 1_000_000.0)
        } else {
            timestampUs = Int64(CFAbsoluteTimeGetCurrent() * 1_000_000.0)
        }

        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        guard isStreamingFlag else {
            lock.unlock()
            return
        }
        let targetId = activeTargetId
        let width = encodedWidth
        let height = encodedHeight
        framesSentCount += 1
        recentFrameTimestamps.append(now)
        recentByteSamples.append((time: now, bytes: totalLength))
        let callback = onFrame
        lock.unlock()

        let packet = ScreenFramePacket(
            targetId: targetId,
            timestampUs: timestampUs,
            isKeyframe: isKeyframe,
            width: width,
            height: height,
            sps: spsData,
            pps: ppsData,
            avccData: avccData
        )
        callback?(packet)
    }

    private static func extractParameterSet(from formatDesc: CMFormatDescription, index: Int) -> Data? {
        var pointer: UnsafePointer<UInt8>?
        var size: Int = 0
        let status = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
            formatDesc,
            parameterSetIndex: index,
            parameterSetPointerOut: &pointer,
            parameterSetSizeOut: &size,
            parameterSetCountOut: nil,
            nalUnitHeaderLengthOut: nil
        )
        guard status == noErr, let pointer, size > 0 else {
            return nil
        }
        return Data(bytes: pointer, count: size)
    }
}

extension ScreenStreamEngine: SCStreamOutput, SCStreamDelegate {
    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }
        guard CMSampleBufferIsValid(sampleBuffer),
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }

        lock.lock()
        guard isStreamingFlag, let vtSession = compressionSession else {
            lock.unlock()
            return
        }
        let shouldForceKeyframe = forceNextKeyframe
        forceNextKeyframe = false
        lock.unlock()

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let duration = CMSampleBufferGetDuration(sampleBuffer)
        var frameProperties: CFDictionary?
        if shouldForceKeyframe {
            frameProperties = [kVTEncodeFrameOptionKey_ForceKeyFrame: kCFBooleanTrue] as CFDictionary
        }

        let encodeStatus = VTCompressionSessionEncodeFrame(
            vtSession,
            imageBuffer: pixelBuffer,
            presentationTimeStamp: pts,
            duration: duration,
            frameProperties: frameProperties,
            sourceFrameRefcon: nil,
            infoFlagsOut: nil
        )

        if encodeStatus != noErr {
            lock.lock()
            droppedFramesCount += 1
            lock.unlock()
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        logger.error(.screen, "SCStream stopped with error", metadata: ["error": error.localizedDescription])
        stopSync(reason: error.localizedDescription, notify: true)
    }
}
