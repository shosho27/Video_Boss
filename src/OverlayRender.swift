import AVFoundation
import CoreImage

/// Paints drawings and captions onto frames as they are rendered, holding only the pictures on screen at that moment.
/// Apple's own overlay tool loads every one before it starts, which took gigabytes for a game's worth of captions.
final class OverlayInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    struct Mark { let drawing: Drawing, picture: CGRect, begin: Double, end: Double, first: Double, length: Double }
    let timeRange: CMTimeRange, enablePostProcessing = false, containsTweening = true, passthroughTrackID = kCMPersistentTrackID_Invalid
    let requiredSourceTrackIDs: [NSValue]?
    let track: CMPersistentTrackID, transform: CGAffineTransform, natural: CGSize, marks: [Mark], dark: [ClosedRange<Double>]

    init(_ old: AVVideoCompositionInstructionProtocol, natural: CGSize, dark: [ClosedRange<Double>], marks: [Mark]) {
        let layer = (old as? AVVideoCompositionInstruction)?.layerInstructions.first
        var t = CGAffineTransform.identity; _ = layer?.getTransformRamp(for: old.timeRange.start, start: &t, end: nil, timeRange: nil)
        timeRange = old.timeRange; track = layer?.trackID ?? kCMPersistentTrackID_Invalid; transform = t; self.natural = natural; self.marks = marks; self.dark = dark
        requiredSourceTrackIDs = [NSNumber(value: track)]
    }
}

final class OverlayRender: NSObject, AVVideoCompositing {
    let sourcePixelBufferAttributes: [String: Any]? = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    let requiredPixelBufferAttributesForRenderContext: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    private let queue = DispatchQueue(label: "Video Boss drawings")
    private let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false])   // the video's colors stay as they are
    private var ready: [Int: CIImage?] = [:], readyFor: ObjectIdentifier?
    private let lock = NSLock(); private var stopped = 0

    func renderContextChanged(_ new: AVVideoCompositionRenderContext) {}
    func cancelAllPendingVideoCompositionRequests() {
        lock.lock(); stopped += 1; lock.unlock()
        queue.async { self.lock.lock(); self.stopped -= 1; self.lock.unlock() }
    }

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        queue.async { [self] in
            lock.lock(); let skip = stopped > 0; lock.unlock()
            if skip { request.finishCancelledRequest(); return }
            autoreleasepool {
                guard let plan = request.videoCompositionInstruction as? OverlayInstruction, let out = request.renderContext.newPixelBuffer() else {
                    request.finish(with: VBError(message: "Could not draw on the video.")); return
                }
                let size = request.renderContext.size, full = CGRect(origin: .zero, size: size)
                var picture = CIImage(color: .black).cropped(to: full)
                let now = request.compositionTime.seconds, gap = plan.dark.contains { now >= $0.lowerBound - 0.0005 && now < $0.upperBound - 0.0005 }
                if !gap, let source = request.sourceFrame(byTrackID: plan.track) {
                    CVBufferPropagateAttachments(source, out)
                    let image = CIImage(cvPixelBuffer: source, options: [.colorSpace: NSNull()]), w = image.extent.width, h = image.extent.height
                    // The transform counts down from the top; Core Image counts up from the bottom.
                    let fit = plan.natural.width > 0 && plan.natural.height > 0 ? CGAffineTransform(scaleX: plan.natural.width / w, y: plan.natural.height / h) : .identity
                    let t = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h).concatenating(fit).concatenating(plan.transform).concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height))
                    picture = (hypot(t.a, t.b) < 0.99 ? image.transformed(by: t, highQualityDownsample: true) : image.transformed(by: t)).composited(over: picture)
                }
                if readyFor != ObjectIdentifier(plan) { ready = [:]; readyFor = ObjectIdentifier(plan) }
                let showing = plan.marks.indices.filter { !gap && now >= plan.marks[$0].begin && now < plan.marks[$0].end }
                ready = ready.filter { showing.contains($0.key) }
                for i in showing {
                    let m = plan.marks[i], look = m.drawing.moves ? m.drawing.look(after: now - m.first, of: m.length) : .full
                    func made() throws -> CIImage? {
                        try DrawingPainter.image(m.drawing, look, size: m.picture.size).map { image, at in   // whole pixels stay sharp
                            CIImage(cgImage: image, options: [.colorSpace: NSNull()]).transformed(by: CGAffineTransform(translationX: m.picture.minX.rounded(.down) + at.minX, y: size.height - m.picture.minY.rounded(.down) - at.maxY))
                        }
                    }
                    do {
                        if look != .full { if let image = try made() { picture = image.composited(over: picture) }; continue }   // on its way in or out: new for every frame
                        if ready[i] == nil { ready[i] = .some(try made()) }
                    } catch { request.finish(with: error); return }
                    if let image = ready[i] ?? nil { picture = image.composited(over: picture) }
                }
                context.render(picture.cropped(to: full), to: out, bounds: full, colorSpace: nil)
                request.finish(withComposedVideoFrame: out)
            }
        }
    }
}
