import CoreGraphics
import Foundation
import MapKit
import Metal
import QuartzCore
import os

struct BoundaryProjection: Sendable {
    let gridOrigin: SIMD2<Int32>
    let screenOrigin: SIMD2<Float>
    let xDirection: SIMD2<Float>
    let yDirection: SIMD2<Float>
    let viewSize: SIMD2<Float>
    let pointsPerMapPoint: Float
    let antialias: Float
}

struct BoundaryFrame: Sendable {
    let plan: BoundaryRenderPlan
    let viewport: MKMapRect
    let size: CGSize
    let displayScale: CGFloat
    let transform: CGAffineTransform
    let projection: BoundaryProjection
    let masks: [CGRect]

    func isNear(_ other: Self, tolerance: Double, scaleTolerance: Double) -> Bool {
        guard plan == other.plan, size == other.size else { return false }
        let scale = Double(projection.pointsPerMapPoint)
        let zoom = Double(other.projection.pointsPerMapPoint) / scale
        return abs(zoom - 1) <= scaleTolerance
            && hypot(other.viewport.midX - viewport.midX, other.viewport.midY - viewport.midY) * scale <= tolerance
    }
}

enum BoundaryPresentation: Sendable {
    case empty
    case metal
    case bitmap(CGImage)
}

/// Keeps only the latest pending camera. Both drawable acquisition and raster work run off the main thread.
final class BoundaryFrameRenderer: @unchecked Sendable {
    private struct Requests {
        var current: BoundaryFrame?
        var pending: BoundaryFrame?
        var rendering = false
    }

    private struct Batch {
        let geometry: Geometry
        let ranges: [Range<Int>]
        let color: CGColor
        let width: CGFloat
        let lineStyle: LowerBoundaryStyle?
        let haloWidth: CGFloat
        let haloColor: CGColor

        func scaled(by factor: CGFloat) -> Self {
            guard factor < 1 else { return self }
            return Self(geometry: geometry, ranges: ranges, color: color, width: width * factor,
                        lineStyle: lineStyle, haloWidth: haloWidth * factor, haloColor: haloColor)
        }
    }

    private struct DrawList {
        let plan: BoundaryRenderPlan
        let coverage: MKMapRect
        let batches: [Batch]
    }

    private final class Geometry {
        let index: BoundarySegmentIndex
        private var segments: [BoundarySegment]
        private var buffer: (any MTLBuffer)?

        init(_ drawing: IndexedBoundaryDrawing) {
            index = drawing.index
            segments = drawing.segments
        }

        func metalBuffer(device: any MTLDevice) -> (any MTLBuffer)? {
            if let buffer { return buffer }
            guard !segments.isEmpty else { return nil }
            let made = segments.withUnsafeBytes { storage -> (any MTLBuffer)? in
                guard let bytes = storage.baseAddress else { return nil }
                return device.makeBuffer(bytes: bytes, length: storage.count, options: .storageModeShared)
            }
            if let made {
                buffer = made
                segments.removeAll(keepingCapacity: false)
            }
            return made
        }

        func screenPaths(in ranges: [Range<Int>], transform: CGAffineTransform, bounds: CGRect) -> [CGPath] {
            var paths: [CGPath] = []
            var path = CGMutablePath()
            var segmentCount = 0
            func append(_ storage: UnsafeBufferPointer<BoundarySegment>) {
                for range in ranges {
                    var previous: SIMD2<Int32>?
                    for index in range {
                        let segment = storage[index]
                        let start = BoundarySegment.mapPoint(segment.start).applying(transform)
                        let end = BoundarySegment.mapPoint(segment.end).applying(transform)
                        guard max(start.x, end.x) >= bounds.minX, min(start.x, end.x) <= bounds.maxX,
                              max(start.y, end.y) >= bounds.minY, min(start.y, end.y) <= bounds.maxY else {
                            previous = nil
                            continue
                        }
                        if segmentCount >= 384, segment.distanceAlongLine == 0 {
                            paths.append(path)
                            path = CGMutablePath()
                            segmentCount = 0
                        }
                        if segment.distanceAlongLine == 0 || segment.start != previous {
                            path.move(to: start)
                        }
                        path.addLine(to: end)
                        segmentCount += 1
                        previous = segment.end
                    }
                }
            }
            if let buffer {
                let count = buffer.length / MemoryLayout<BoundarySegment>.stride
                append(UnsafeBufferPointer(start: buffer.contents().assumingMemoryBound(to: BoundarySegment.self), count: count))
            } else {
                segments.withUnsafeBufferPointer(append)
            }
            if !path.isEmpty { paths.append(path) }
            return paths
        }
    }

    private let lock = NSLock()
    private var requests = Requests()
    private let worker = DispatchQueue(label: "org.jietu.boundary-renderer", qos: .userInitiated)
    private let metalLayer: CAMetalLayer
    private let device: (any MTLDevice)?
    private let present: @Sendable (BoundaryFrame, BoundaryPresentation, Set<BoundaryLevel>) -> Void

    // These resources only change on the render queue.
    private var drawings: [BoundaryDrawingKey: Geometry] = [:]
    private var selection: Geometry?
    private var drawList: DrawList?
    private var metal: MetalPass?

    init(layer: CAMetalLayer, device: (any MTLDevice)?,
         present: @escaping @Sendable (BoundaryFrame, BoundaryPresentation, Set<BoundaryLevel>) -> Void) {
        metalLayer = layer
        self.device = device
        self.present = present
        worker.async { [weak self] in self?.prepareMetal() }
    }

    func submit(_ frame: BoundaryFrame) {
        let start = lock.withLock {
            requests.current = frame
            requests.pending = frame
            return beginIfIdle()
        }
        if start { scheduleNext() }
    }

    func suspend() {
        lock.withLock {
            requests.current = nil
            requests.pending = nil
        }
    }

    func store(_ drawing: IndexedBoundaryDrawing, for key: BoundaryDrawingKey) {
        worker.async { [self] in
            drawings[key] = Geometry(drawing)
            refreshIfNeeded { frame in
                frame.plan.layers.contains {
                    $0.key.level == key.level && $0.key.localParentOf == key.localParentOf
                        && $0.key.townshipTile == key.townshipTile
                        && $0.key.coast == key.coast
                        && $0.key.centerScope == key.centerScope
                        && $0.key.detail.rawValue >= key.detail.rawValue
                }
            }
        }
    }

    func discard(_ key: BoundaryDrawingKey) {
        worker.async { [self] in
            drawings.removeValue(forKey: key)
        }
    }

    func setSelection(_ drawing: IndexedBoundaryDrawing?) {
        worker.async { [self] in
            guard drawing != nil || selection != nil else { return }
            selection = drawing.map(Geometry.init)
            drawList = nil
            refreshIfNeeded { _ in true }
        }
    }

    private func refreshIfNeeded(_ matches: (BoundaryFrame) -> Bool) {
        let start = lock.withLock {
            guard let current = requests.current, matches(current) else { return false }
            drawList = nil
            requests.pending = current
            return beginIfIdle()
        }
        if start { scheduleNext() }
    }

    // Call under the request lock.
    private func beginIfIdle() -> Bool {
        guard !requests.rendering else { return false }
        requests.rendering = true
        return true
    }

    private func scheduleNext() {
        worker.async { [weak self] in self?.renderNext() }
    }

    private func renderNext() {
        let frame = lock.withLock { () -> BoundaryFrame? in
            guard let pending = requests.pending else {
                requests.rendering = false
                return nil
            }
            requests.pending = nil
            return pending
        }
        guard let frame else { return }
        autoreleasepool {
            // Keep the spatial cache independent of the live zoom-dependent stroke width.
            let style = BoundaryOverview(transform: frame.transform, size: frame.size, plan: frame.plan)
            let batches = batches(for: frame).map { $0.scaled(by: style.widthFactor) }
            let stillUseful = lock.withLock {
                requests.current.map { frame.isNear($0, tolerance: 88, scaleTolerance: 0.35) } ?? false
            }
            if !stillUseful {
                scheduleNext()
                return
            }
            let nearby = frame.plan.visibleLineLevels(in: frame.viewport) { drawing(for: $0)?.index }
            if batches.isEmpty {
                present(frame, .empty, nearby)
                scheduleNext()
                return
            }
            if let metal, let drawable = metalLayer.nextDrawable(),
               let command = metal.commandQueue.makeCommandBuffer(),
               metal.encode(batches, frame: frame, texture: drawable.texture, command: command) {
                command.present(drawable)
                command.addCompletedHandler { [weak self] completed in
                    guard let self else { return }
                    if completed.status == .completed {
                        self.present(frame, .metal, nearby)
                        self.scheduleNext()
                    } else {
                        self.worker.async {
                            self.metal = nil
                            self.refreshIfNeeded { _ in true }
                            self.scheduleNext()
                        }
                    }
                }
                command.commit()
                return
            }

            // The software path is also off the main thread. It covers simulators without Metal.
            if let image = softwareImage(batches, frame: frame) {
                present(frame, .bitmap(image), nearby)
            }
            scheduleNext()
        }
    }

    private func prepareMetal() {
        guard let device else { return }
        do {
            metal = try MetalPass(device: device)
        } catch {
            Logger(subsystem: "org.jietu.boundarymap", category: "boundaries")
                .error("Metal initialization failed. Background renderer remains active: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func batches(for frame: BoundaryFrame) -> [Batch] {
        let viewport = frame.viewport
        if let drawList, drawList.plan == frame.plan, drawList.coverage.contains(viewport),
           drawList.coverage.width <= viewport.width * 1.8, drawList.coverage.height <= viewport.height * 1.8 {
            return drawList.batches
        }

        let margin = 14 / Double(frame.projection.pointsPerMapPoint)
        let coverage = viewport.insetBy(dx: -viewport.width * 0.11 - margin, dy: -viewport.height * 0.11 - margin)
        let sources = frame.plan.layers.map { drawing(for: $0.key) }
        var batches: [Batch] = []
        for (index, layer) in frame.plan.layers.enumerated() {
            guard let source = sources[index] else { continue }
            let dotted = layer.parentKey.flatMap { drawing(for: $0) } != nil
            let ranges = source.index.ranges(in: coverage, omitsInheritedLines: dotted)
            if !ranges.isEmpty {
                let level = layer.key.level
                let contrast = frame.plan.highContrast
                let width = level.strokeWidth(dotted: dotted, bold: frame.plan.bold || contrast)
                let halo = level.halo(for: width, dotted: dotted, highContrast: contrast)
                batches.append(Batch(geometry: source, ranges: ranges, color: level.strokeColor(highContrast: contrast),
                                     width: width, lineStyle: dotted ? frame.plan.lowerStyle : nil,
                                     haloWidth: halo.width, haloColor: halo.color))
            }
        }
        if frame.plan.showsSelection, let selection {
            let ranges = selection.index.ranges(in: coverage, omitsInheritedLines: false)
            if !ranges.isEmpty {
                batches.append(Batch(geometry: selection, ranges: ranges,
                                     color: CGColor(red: 1, green: 0.58, blue: 0, alpha: 1),
                                     width: 3.2, lineStyle: nil, haloWidth: 4.65, haloColor: CGColor(gray: 1, alpha: 0.88)))
            }
        }
        drawList = DrawList(plan: frame.plan, coverage: coverage, batches: batches)
        return batches
    }

    private func drawing(for key: BoundaryDrawingKey) -> Geometry? {
        if key.centerScope != nil { return drawings[key] }
        for value in stride(from: key.detail.rawValue, through: 0, by: -1) {
            guard let detail = BoundaryDetail(rawValue: value) else { continue }
            let candidate = BoundaryDrawingKey(level: key.level, detail: detail, localParentOf: key.localParentOf,
                                               townshipTile: key.townshipTile, coast: key.coast)
            if let geometry = drawings[candidate] { return geometry }
        }
        if key.coast != .none && key.coast != .taiwan {
            return drawing(for: BoundaryDrawingKey(level: key.level, detail: key.detail))
        }
        return nil
    }

    private func softwareImage(_ batches: [Batch], frame: BoundaryFrame) -> CGImage? {
        let width = Int((frame.size.width * frame.displayScale).rounded(.up))
        let height = Int((frame.size.height * frame.displayScale).rounded(.up))
        guard width > 0, height > 0, let color = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: color,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let bounds = CGRect(origin: .zero, size: frame.size)
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: CGFloat(width) / frame.size.width, y: -CGFloat(height) / frame.size.height)
        for mask in frame.masks where mask.intersects(bounds) {
            context.addRect(bounds)
            context.addRect(mask.intersection(bounds))
            context.clip(using: .evenOdd)
        }
        Self.stroke(batches, transform: frame.transform, bounds: bounds.insetBy(dx: -10, dy: -10), in: context)
        return context.makeImage()
    }

    private static func stroke(_ batches: [Batch], transform: CGAffineTransform, bounds: CGRect, in context: CGContext) {
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for batch in batches {
            let paths = batch.geometry.screenPaths(in: batch.ranges, transform: transform, bounds: bounds)
            context.setLineDash(phase: 0, lengths: batch.lineStyle.map { [$0.dashLength, batch.width + 2] } ?? [])
            for (width, color) in [(batch.haloWidth, batch.haloColor), (batch.width, batch.color)] {
                context.setLineWidth(width)
                context.setStrokeColor(color)
                for path in paths {
                    context.addPath(path)
                    context.strokePath()
                }
            }
        }
    }

    static func drawExport(_ drawings: [IndexedBoundaryDrawing], selection: IndexedBoundaryDrawing?,
                           plan: BoundaryRenderPlan, transform: CGAffineTransform,
                           bounds: CGRect, context: CGContext) {
        let inset = bounds.insetBy(dx: -12, dy: -12)
        let source = inset.applying(transform.inverted())
        guard source.minX.isFinite, source.minY.isFinite, source.width.isFinite, source.height.isFinite,
              !source.isEmpty else { return }
        let viewport = MKMapRect(x: source.minX, y: source.minY, width: source.width, height: source.height)
        var batches: [Batch] = zip(drawings, plan.layers).map { drawing, layer in
            let level = layer.key.level
            let dotted = layer.omitsInheritedLines
            let width = level.strokeWidth(dotted: dotted, bold: plan.bold || plan.highContrast)
            let halo = level.halo(for: width, dotted: dotted, highContrast: plan.highContrast)
            return Batch(geometry: Geometry(drawing), ranges: drawing.index.ranges(in: viewport, omitsInheritedLines: dotted),
                         color: level.strokeColor(highContrast: plan.highContrast), width: width,
                         lineStyle: dotted ? plan.lowerStyle : nil, haloWidth: halo.width, haloColor: halo.color)
        }
        if let selection {
            batches.append(Batch(geometry: Geometry(selection), ranges: selection.index.ranges(in: viewport, omitsInheritedLines: false),
                                 color: CGColor(red: 1, green: 0.58, blue: 0, alpha: 1), width: 3.2, lineStyle: nil,
                                 haloWidth: 4.65, haloColor: CGColor(gray: 1, alpha: 0.88)))
        }
        let style = BoundaryOverview(transform: transform, size: bounds.size, plan: plan)
        context.saveGState()
        context.setAlpha(style.opacity)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        stroke(batches.map { $0.scaled(by: style.widthFactor) }, transform: transform, bounds: inset, in: context)
        context.endTransparencyLayer()
        context.restoreGState()
    }

    private struct MetalPass {
        struct Paint {
            let color: SIMD4<Float>
            let radius: Float
            let dotLength: Float
            let period: Float
            let maskCount: UInt32
        }

        enum InitializationError: Error { case missingShader, missingFunction, missingQueue }

        let device: any MTLDevice
        let commandQueue: any MTLCommandQueue
        let pipeline: any MTLRenderPipelineState

        init(device: any MTLDevice) throws {
            self.device = device
            guard let url = Bundle.main.url(forResource: "BoundaryStrokes", withExtension: "metal") else {
                throw InitializationError.missingShader
            }
            let source = try String(contentsOf: url, encoding: .utf8)
            let library = try device.makeLibrary(source: source, options: nil)
            guard let vertex = library.makeFunction(name: "boundaryVertex"),
                  let fragment = library.makeFunction(name: "boundaryFragment") else { throw InitializationError.missingFunction }
            guard let queue = device.makeCommandQueue() else { throw InitializationError.missingQueue }
            commandQueue = queue

            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = vertex
            descriptor.fragmentFunction = fragment
            let attachment = descriptor.colorAttachments[0]!
            attachment.pixelFormat = .bgra8Unorm
            attachment.isBlendingEnabled = true
            attachment.sourceRGBBlendFactor = .one
            attachment.sourceAlphaBlendFactor = .one
            attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
            attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        }

        func encode(_ batches: [Batch], frame: BoundaryFrame, texture: any MTLTexture,
                    command: any MTLCommandBuffer) -> Bool {
            let buffers = batches.compactMap { $0.geometry.metalBuffer(device: device) }
            guard buffers.count == batches.count else { return false }
            let descriptor = MTLRenderPassDescriptor()
            let attachment = descriptor.colorAttachments[0]!
            attachment.texture = texture
            attachment.loadAction = .clear
            attachment.storeAction = .store
            attachment.clearColor = MTLClearColorMake(0, 0, 0, 0)
            guard let encoder = command.makeRenderCommandEncoder(descriptor: descriptor) else { return false }

            encoder.setRenderPipelineState(pipeline)
            var projection = frame.projection
            encoder.setVertexBytes(&projection, length: MemoryLayout<BoundaryProjection>.stride, index: 1)
            encoder.setFragmentBytes(&projection, length: MemoryLayout<BoundaryProjection>.stride, index: 1)
            let masks = frame.masks.map { SIMD4(Float($0.minX), Float($0.minY), Float($0.maxX), Float($0.maxY)) }
            let maskData = masks.isEmpty ? [SIMD4<Float>(repeating: 0)] : masks
            maskData.withUnsafeBytes { bytes in
                if let base = bytes.baseAddress { encoder.setFragmentBytes(base, length: bytes.count, index: 3) }
            }

            for (batch, buffer) in zip(batches, buffers) {
                let dotLength: Float = Float(batch.lineStyle?.dashLength ?? 0)
                let period = batch.lineStyle != nil ? Float(batch.width) + 2 + dotLength : 0
                for (width, color) in [(batch.haloWidth, batch.haloColor), (batch.width, batch.color)] {
                    var paint = Paint(color: Self.components(color), radius: Float(width / 2), dotLength: dotLength,
                                      period: period, maskCount: UInt32(masks.count))
                    encoder.setVertexBytes(&paint, length: MemoryLayout<Paint>.stride, index: 2)
                    encoder.setFragmentBytes(&paint, length: MemoryLayout<Paint>.stride, index: 2)
                    for range in batch.ranges {
                        encoder.setVertexBuffer(buffer, offset: range.lowerBound * MemoryLayout<BoundarySegment>.stride, index: 0)
                        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: range.count)
                    }
                }
            }
            encoder.endEncoding()
            return true
        }

        private static func components(_ color: CGColor) -> SIMD4<Float> {
            guard let components = color.components else { return SIMD4(0, 0, 0, 1) }
            if components.count == 4 {
                return SIMD4(Float(components[0]), Float(components[1]), Float(components[2]), Float(components[3]))
            }
            let white = Float(components[0])
            return SIMD4(white, white, white, Float(color.alpha))
        }
    }
}
