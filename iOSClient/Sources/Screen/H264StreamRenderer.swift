import AVFoundation
import CoreMedia
import SharedKit
import SwiftUI
import UIKit

enum RemotePointerMode: String, CaseIterable, Identifiable {
    case trackpad = "Trackpad"
    case directTap = "Direct"
    var id: String { rawValue }
}

/// Hardware-accelerated H.264 video renderer (`AVSampleBufferDisplayLayer`) hosted inside
/// a native UIKit `UIScrollView` (`viewForZooming(in:)`) for Apple Photos-style focal-point
/// pinch-to-zoom (1x–5x) and clean Trackpad / Direct Tap gesture routing.
struct H264StreamRenderer: UIViewRepresentable {
    let connection: AkibaruConnection
    let videoWidth: Int
    let videoHeight: Int
    let pointerMode: RemotePointerMode
    let resetZoomTrigger: Int
    var onRemoteInput: (RemoteInputEvent) -> Void
    var onZoomScaleChanged: (CGFloat) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            connection: connection,
            pointerMode: pointerMode,
            onRemoteInput: onRemoteInput,
            onZoomScaleChanged: onZoomScaleChanged
        )
    }

    func makeUIView(context: Context) -> ZoomableH264StreamView {
        let view = ZoomableH264StreamView(coordinator: context.coordinator)
        view.updateVideoAspect(width: videoWidth, height: videoHeight)
        view.applyPointerMode(pointerMode)
        context.coordinator.attach(zoomView: view)
        return view
    }

    func updateUIView(_ uiView: ZoomableH264StreamView, context: Context) {
        context.coordinator.pointerMode = pointerMode
        context.coordinator.onRemoteInput = onRemoteInput
        context.coordinator.onZoomScaleChanged = onZoomScaleChanged
        uiView.updateVideoAspect(width: videoWidth, height: videoHeight)
        uiView.applyPointerMode(pointerMode)
        context.coordinator.handleResetZoomIfNeeded(trigger: resetZoomTrigger)
    }

    static func dismantleUIView(_ uiView: ZoomableH264StreamView, coordinator: Coordinator) {
        coordinator.detach()
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        private let connection: AkibaruConnection
        var pointerMode: RemotePointerMode
        var onRemoteInput: (RemoteInputEvent) -> Void
        var onZoomScaleChanged: (CGFloat) -> Void

        private weak var zoomView: ZoomableH264StreamView?
        private var formatDescription: CMVideoFormatDescription?
        private var lastSPS: Data?
        private var lastPPS: Data?
        private var lastKeyframeRequestAt: Date = .distantPast
        private var foregroundObserver: NSObjectProtocol?
        private var lastResetZoomTrigger: Int = 0

        // 60Hz throttled trackpad accumulators
        private var lastPanPoint: CGPoint = .zero
        private var pendingMoveDX: Double = 0
        private var pendingMoveDY: Double = 0
        private var lastMoveEmitTime: CFTimeInterval = 0

        private var lastScrollPoint: CGPoint = .zero
        private var pendingScrollDX: Double = 0
        private var pendingScrollDY: Double = 0
        private var lastScrollEmitTime: CFTimeInterval = 0

        private let throttleInterval: CFTimeInterval = 1.0 / 60.0

        init(
            connection: AkibaruConnection,
            pointerMode: RemotePointerMode,
            onRemoteInput: @escaping (RemoteInputEvent) -> Void,
            onZoomScaleChanged: @escaping (CGFloat) -> Void
        ) {
            self.connection = connection
            self.pointerMode = pointerMode
            self.onRemoteInput = onRemoteInput
            self.onZoomScaleChanged = onZoomScaleChanged
        }

        func attach(zoomView: ZoomableH264StreamView) {
            self.zoomView = zoomView

            foregroundObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.willEnterForegroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.resetDecoderAndRequestKeyframe(reason: "app foregrounded")
                }
            }

            connection.registerScreenFrameHandler { [weak self] packet in
                self?.enqueue(packet: packet)
            }
            connection.requestKeyframe()
        }

        func detach() {
            connection.unregisterScreenFrameHandler()
            if let foregroundObserver {
                NotificationCenter.default.removeObserver(foregroundObserver)
                self.foregroundObserver = nil
            }
            zoomView?.displayView.displayLayer.sampleBufferRenderer.flush(removingDisplayedImage: true)
            formatDescription = nil
            lastSPS = nil
            lastPPS = nil
        }

        func handleResetZoomIfNeeded(trigger: Int) {
            guard trigger != lastResetZoomTrigger else { return }
            lastResetZoomTrigger = trigger
            zoomView?.resetZoom(animated: true)
        }

        // MARK: - UIScrollViewDelegate (Apple Photos Focal-Point Zoom)

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            zoomView?.displayView
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            zoomView?.centerDisplayView()
            onZoomScaleChanged(scrollView.zoomScale)
        }

        // MARK: - UIGestureRecognizerDelegate

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // Allow our 2-finger scroll detector to coexist with UIScrollView's 2-finger pan/pinch
            if let scrollView = zoomView?.scrollView,
               (otherGestureRecognizer === scrollView.panGestureRecognizer ||
                otherGestureRecognizer === scrollView.pinchGestureRecognizer) {
                return true
            }
            return false
        }

        // MARK: - Pointer & Scroll Gestures

        @objc func handleSingleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, let displayView = zoomView?.displayView else { return }
            if pointerMode == .directTap {
                let point = gesture.location(in: displayView)
                sendAbsoluteMove(at: point, in: displayView.bounds.size)
            }
            Haptics.impact(.light)
            onRemoteInput(.mouseClick(button: .left, count: 1))
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, let displayView = zoomView?.displayView else { return }
            if pointerMode == .directTap {
                let point = gesture.location(in: displayView)
                sendAbsoluteMove(at: point, in: displayView.bounds.size)
            }
            Haptics.impact(.medium)
            onRemoteInput(.mouseClick(button: .left, count: 2))
        }

        @objc func handleTwoFingerTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended else { return }
            Haptics.impact(.rigid)
            onRemoteInput(.mouseClick(button: .right, count: 1))
        }

        @objc func handleOneFingerTrackpadPan(_ gesture: UIPanGestureRecognizer) {
            guard pointerMode == .trackpad, let view = gesture.view else { return }
            let location = gesture.location(in: view)

            switch gesture.state {
            case .began:
                lastPanPoint = location
                pendingMoveDX = 0
                pendingMoveDY = 0
                lastMoveEmitTime = CACurrentMediaTime()
            case .changed:
                let dx = Double(location.x - lastPanPoint.x) * 1.6
                let dy = Double(location.y - lastPanPoint.y) * 1.6
                lastPanPoint = location
                pendingMoveDX += dx
                pendingMoveDY += dy
                let now = CACurrentMediaTime()
                if now - lastMoveEmitTime >= throttleInterval {
                    flushPendingMove(now: now)
                }
            case .ended, .cancelled:
                flushPendingMove(now: CACurrentMediaTime())
            default:
                break
            }
        }

        @objc func handleTwoFingerScrollPan(_ gesture: UIPanGestureRecognizer) {
            guard pointerMode == .trackpad,
                  let scrollView = zoomView?.scrollView,
                  let view = gesture.view else { return }

            // When zoomed in (> 1.02x), 2-finger pan natively pans the zoomed UIScrollView viewport.
            // At 1.0x, 2-finger pan scrolls the Mac window smoothly.
            guard scrollView.zoomScale <= 1.02 else {
                pendingScrollDX = 0
                pendingScrollDY = 0
                return
            }

            let location = gesture.location(in: view)
            switch gesture.state {
            case .began:
                lastScrollPoint = location
                pendingScrollDX = 0
                pendingScrollDY = 0
                lastScrollEmitTime = CACurrentMediaTime()
            case .changed:
                let dx = Double(location.x - lastScrollPoint.x)
                let dy = Double(location.y - lastScrollPoint.y)
                lastScrollPoint = location
                pendingScrollDX += dx
                pendingScrollDY += dy
                let now = CACurrentMediaTime()
                if now - lastScrollEmitTime >= throttleInterval {
                    flushPendingScroll(now: now)
                }
            case .ended, .cancelled:
                flushPendingScroll(now: CACurrentMediaTime())
            default:
                break
            }
        }

        private func flushPendingMove(now: CFTimeInterval) {
            guard abs(pendingMoveDX) > 0.01 || abs(pendingMoveDY) > 0.01 else { return }
            let dx = pendingMoveDX
            let dy = pendingMoveDY
            pendingMoveDX = 0
            pendingMoveDY = 0
            lastMoveEmitTime = now
            onRemoteInput(.mouseMove(dx: dx, dy: dy))
        }

        private func flushPendingScroll(now: CFTimeInterval) {
            guard abs(pendingScrollDX) > 0.01 || abs(pendingScrollDY) > 0.01 else { return }
            let dx = pendingScrollDX
            let dy = pendingScrollDY
            pendingScrollDX = 0
            pendingScrollDY = 0
            lastScrollEmitTime = now
            onRemoteInput(.scroll(dx: dx, dy: dy))
        }

        private func sendAbsoluteMove(at point: CGPoint, in size: CGSize) {
            let width = max(size.width, 1)
            let height = max(size.height, 1)
            let nx = min(max(Double(point.x / width), 0.0), 1.0)
            let ny = min(max(Double(point.y / height), 0.0), 1.0)
            onRemoteInput(.mouseMoveAbsolute(nx: nx, ny: ny))
        }

        // MARK: - H.264 Decoding Pipeline

        private func enqueue(packet: ScreenFramePacket) {
            guard let displayLayer = zoomView?.displayView.displayLayer else { return }
            guard !packet.avccData.isEmpty else { return }

            let renderer = displayLayer.sampleBufferRenderer
            if renderer.status == .failed || renderer.requiresFlushToResumeDecoding {
                let errorDesc = renderer.error?.localizedDescription ?? "decoder reset required"
                resetDecoderAndRequestKeyframe(reason: errorDesc)
                if !packet.isKeyframe {
                    return
                }
            }

            if let sps = packet.sps, let pps = packet.pps, !sps.isEmpty, !pps.isEmpty {
                if formatDescription == nil || sps != lastSPS || pps != lastPPS {
                    if let newDesc = makeFormatDescription(sps: sps, pps: pps) {
                        formatDescription = newDesc
                        lastSPS = sps
                        lastPPS = pps
                        AkibaruLogger.shared.info(
                            .screen,
                            "Configured H.264 format description (\(packet.width)x\(packet.height))"
                        )
                    } else {
                        AkibaruLogger.shared.error(.screen, "Failed to create H.264 CMVideoFormatDescription")
                        requestKeyframeIfNeeded()
                        return
                    }
                }
            }

            guard let formatDescription else {
                requestKeyframeIfNeeded()
                return
            }

            guard let sampleBuffer = makeSampleBuffer(packet: packet, formatDescription: formatDescription) else {
                AkibaruLogger.shared.warning(.screen, "Failed to build CMSampleBuffer for frame")
                requestKeyframeIfNeeded()
                return
            }

            if renderer.isReadyForMoreMediaData {
                renderer.enqueue(sampleBuffer)
            } else if packet.isKeyframe {
                renderer.flush()
                renderer.enqueue(sampleBuffer)
            }
        }

        private func resetDecoderAndRequestKeyframe(reason: String) {
            AkibaruLogger.shared.warning(.screen, "Flushing H.264 display layer: \(reason)")
            zoomView?.displayView.displayLayer.sampleBufferRenderer.flush()
            requestKeyframeIfNeeded()
        }

        private func requestKeyframeIfNeeded() {
            let now = Date()
            guard now.timeIntervalSince(lastKeyframeRequestAt) >= 1.0 else { return }
            lastKeyframeRequestAt = now
            connection.requestKeyframe()
        }

        private func makeFormatDescription(sps: Data, pps: Data) -> CMVideoFormatDescription? {
            var formatDesc: CMVideoFormatDescription?
            let status: OSStatus = sps.withUnsafeBytes { spsRaw in
                pps.withUnsafeBytes { ppsRaw in
                    guard let spsPtr = spsRaw.bindMemory(to: UInt8.self).baseAddress,
                          let ppsPtr = ppsRaw.bindMemory(to: UInt8.self).baseAddress else {
                        return kCMFormatDescriptionError_InvalidParameter
                    }
                    let pointers: [UnsafePointer<UInt8>] = [spsPtr, ppsPtr]
                    let sizes: [Int] = [sps.count, pps.count]
                    return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                        allocator: kCFAllocatorDefault,
                        parameterSetCount: 2,
                        parameterSetPointers: pointers,
                        parameterSetSizes: sizes,
                        nalUnitHeaderLength: 4,
                        formatDescriptionOut: &formatDesc
                    )
                }
            }
            guard status == noErr else { return nil }
            return formatDesc
        }

        private func makeSampleBuffer(
            packet: ScreenFramePacket,
            formatDescription: CMVideoFormatDescription
        ) -> CMSampleBuffer? {
            let dataLength = packet.avccData.count
            var blockBuffer: CMBlockBuffer?
            let allocStatus = CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault,
                memoryBlock: nil,
                blockLength: dataLength,
                blockAllocator: kCFAllocatorDefault,
                customBlockSource: nil,
                offsetToData: 0,
                dataLength: dataLength,
                flags: 0,
                blockBufferOut: &blockBuffer
            )
            guard allocStatus == kCMBlockBufferNoErr, let blockBuffer else {
                return nil
            }

            let copyStatus = packet.avccData.withUnsafeBytes { rawBuffer -> OSStatus in
                guard let baseAddress = rawBuffer.baseAddress else {
                    return kCMBlockBufferBadLengthParameterErr
                }
                return CMBlockBufferReplaceDataBytes(
                    with: baseAddress,
                    blockBuffer: blockBuffer,
                    offsetIntoDestination: 0,
                    dataLength: dataLength
                )
            }
            guard copyStatus == kCMBlockBufferNoErr else {
                return nil
            }

            var timingInfo = CMSampleTimingInfo(
                duration: .invalid,
                presentationTimeStamp: CMTime(value: packet.timestampUs, timescale: 1_000_000),
                decodeTimeStamp: .invalid
            )
            var sampleSize = dataLength
            var sampleBuffer: CMSampleBuffer?

            let createStatus = CMSampleBufferCreateReady(
                allocator: kCFAllocatorDefault,
                dataBuffer: blockBuffer,
                formatDescription: formatDescription,
                sampleCount: 1,
                sampleTimingEntryCount: 1,
                sampleTimingArray: &timingInfo,
                sampleSizeEntryCount: 1,
                sampleSizeArray: &sampleSize,
                sampleBufferOut: &sampleBuffer
            )
            guard createStatus == noErr, let sampleBuffer else {
                return nil
            }

            if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true) {
                let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
                CFDictionarySetValue(
                    dict,
                    Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                    Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
                )
                if !packet.isKeyframe {
                    CFDictionarySetValue(
                        dict,
                        Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque(),
                        Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
                    )
                }
            }

            return sampleBuffer
        }
    }
}

// MARK: - Apple Photos-Style Zoomable UIScrollView Container

final class ZoomableH264StreamView: UIView {
    let scrollView = UIScrollView()
    let displayView = SampleBufferDisplayView()

    private let oneFingerTrackpadPan: UIPanGestureRecognizer
    private let twoFingerScrollPan: UIPanGestureRecognizer
    private var videoAspectRatio: CGFloat = 16.0 / 10.0
    private var lastLayoutBounds: CGSize = .zero

    init(coordinator: H264StreamRenderer.Coordinator) {
        self.oneFingerTrackpadPan = UIPanGestureRecognizer(
            target: coordinator,
            action: #selector(H264StreamRenderer.Coordinator.handleOneFingerTrackpadPan(_:))
        )
        self.twoFingerScrollPan = UIPanGestureRecognizer(
            target: coordinator,
            action: #selector(H264StreamRenderer.Coordinator.handleTwoFingerScrollPan(_:))
        )
        super.init(frame: .zero)
        backgroundColor = .black

        scrollView.delegate = coordinator
        scrollView.minimumZoomScale = 1.0
        scrollView.maximumZoomScale = 5.0
        scrollView.bouncesZoom = true
        scrollView.decelerationRate = .fast
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.backgroundColor = .black
        scrollView.frame = bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(scrollView)

        displayView.isUserInteractionEnabled = true
        scrollView.addSubview(displayView)

        let singleTap = UITapGestureRecognizer(
            target: coordinator,
            action: #selector(H264StreamRenderer.Coordinator.handleSingleTap(_:))
        )
        singleTap.numberOfTapsRequired = 1
        singleTap.numberOfTouchesRequired = 1

        let doubleTap = UITapGestureRecognizer(
            target: coordinator,
            action: #selector(H264StreamRenderer.Coordinator.handleDoubleTap(_:))
        )
        doubleTap.numberOfTapsRequired = 2
        doubleTap.numberOfTouchesRequired = 1
        singleTap.require(toFail: doubleTap)

        let twoFingerTap = UITapGestureRecognizer(
            target: coordinator,
            action: #selector(H264StreamRenderer.Coordinator.handleTwoFingerTap(_:))
        )
        twoFingerTap.numberOfTapsRequired = 1
        twoFingerTap.numberOfTouchesRequired = 2

        oneFingerTrackpadPan.minimumNumberOfTouches = 1
        oneFingerTrackpadPan.maximumNumberOfTouches = 1

        twoFingerScrollPan.minimumNumberOfTouches = 2
        twoFingerScrollPan.maximumNumberOfTouches = 2
        twoFingerScrollPan.delegate = coordinator

        scrollView.addGestureRecognizer(singleTap)
        scrollView.addGestureRecognizer(doubleTap)
        scrollView.addGestureRecognizer(twoFingerTap)
        scrollView.addGestureRecognizer(oneFingerTrackpadPan)
        scrollView.addGestureRecognizer(twoFingerScrollPan)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateVideoAspect(width: Int, height: Int) {
        guard width > 0, height > 0 else { return }
        let newAspect = CGFloat(width) / CGFloat(height)
        if abs(newAspect - videoAspectRatio) > 0.005 {
            videoAspectRatio = newAspect
            lastLayoutBounds = .zero
            setNeedsLayout()
        }
    }

    func applyPointerMode(_ mode: RemotePointerMode) {
        switch mode {
        case .trackpad:
            scrollView.panGestureRecognizer.minimumNumberOfTouches = 2
            oneFingerTrackpadPan.isEnabled = true
            twoFingerScrollPan.isEnabled = true
        case .directTap:
            scrollView.panGestureRecognizer.minimumNumberOfTouches = 1
            oneFingerTrackpadPan.isEnabled = false
            twoFingerScrollPan.isEnabled = false
        }
    }

    func resetZoom(animated: Bool) {
        scrollView.setZoomScale(1.0, animated: animated)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        scrollView.frame = bounds
        guard bounds.width > 0, bounds.height > 0 else { return }

        if bounds.size != lastLayoutBounds {
            lastLayoutBounds = bounds.size
            let wasZoomed = scrollView.zoomScale
            scrollView.zoomScale = 1.0

            let fitted = aspectFitSize(container: bounds.size, aspectRatio: videoAspectRatio)
            displayView.frame = CGRect(origin: .zero, size: fitted)
            scrollView.contentSize = fitted
            centerDisplayView()

            if wasZoomed > 1.01 {
                scrollView.zoomScale = min(wasZoomed, scrollView.maximumZoomScale)
                centerDisplayView()
            }
        }
    }

    func centerDisplayView() {
        let horizontalInset = max(0, (scrollView.bounds.width - displayView.frame.width) * 0.5)
        let verticalInset = max(0, (scrollView.bounds.height - displayView.frame.height) * 0.5)
        scrollView.contentInset = UIEdgeInsets(
            top: verticalInset,
            left: horizontalInset,
            bottom: verticalInset,
            right: horizontalInset
        )
    }

    private func aspectFitSize(container: CGSize, aspectRatio: CGFloat) -> CGSize {
        guard container.width > 0, container.height > 0 else { return .zero }
        let containerAspect = container.width / container.height
        if containerAspect > aspectRatio {
            let h = container.height
            return CGSize(width: h * aspectRatio, height: h)
        } else {
            let w = container.width
            return CGSize(width: w, height: w / aspectRatio)
        }
    }
}

final class SampleBufferDisplayView: UIView {
    override class var layerClass: AnyClass {
        AVSampleBufferDisplayLayer.self
    }

    var displayLayer: AVSampleBufferDisplayLayer {
        layer as! AVSampleBufferDisplayLayer
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
