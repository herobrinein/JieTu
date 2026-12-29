import CoreTransferable
import MapKit
import UniformTypeIdentifiers
import UIKit

struct MapBookmark: Codable, Identifiable {
    var id = UUID()
    var name: String
    let mode: LayerMode
    let automaticLevel: BoundaryLevel?
    private let rectWasAligned: Bool
    private let x: Double
    private let y: Double
    private let width: Double
    private let height: Double

    init(name: String, rect: MKMapRect, mode: LayerMode, automaticLevel: BoundaryLevel?, datum: BoundaryDatum) {
        self.name = name
        self.mode = mode
        self.automaticLevel = automaticLevel
        rectWasAligned = datum == .amap
        x = rect.minX
        y = rect.minY
        width = rect.width
        height = rect.height
    }

    func rect(in datum: BoundaryDatum) -> MKMapRect {
        let stored = MKMapRect(x: x, y: y, width: width, height: height)
        guard rectWasAligned != (datum == .amap) else { return stored }
        let center = MKMapPoint(x: stored.midX, y: stored.midY)
        let converted = rectWasAligned ? BoundaryDatum.amap.sourcePoint(for: center)
            : BoundaryDatum.amap.displayPoint(for: center)
        return MKMapRect(x: converted.x - width / 2, y: converted.y - height / 2, width: width, height: height)
    }
}

struct MapExport: Transferable, Identifiable {
    let id = UUID()
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { $0.data }
            .suggestedFileName("界图区划地图")
    }
}

@MainActor
enum MapImageExporter {
    static func image(rect: MKMapRect, configuration: MKMapConfiguration, traits: UITraitCollection,
                      rulerWidth: Double, size: CGSize, datum: BoundaryDatum, plan: BoundaryRenderPlan,
                      fills: [RegionFillShape], fillOpacity: Double, labels: [VisibleRegionName],
                      selection: IndexedBoundaryDrawing?, attribution: String, showContext: Bool, hainan: Bool) async throws -> MapExport {
        let options = MKMapSnapshotter.Options()
        options.mapRect = rect
        options.preferredConfiguration = configuration
        options.size = size
        options.traitCollection = traits.modifyingTraits { $0.displayScale = 2 }
        let snapshotter = MKMapSnapshotter(options: options)
        let snapshot = try await withTaskCancellationHandler {
            try await snapshotter.start()
        } onCancel: {
            snapshotter.cancel()
        }
        try Task.checkCancellation()

        var drawings: [IndexedBoundaryDrawing] = []
        for layer in plan.layers {
            drawings.append(try await BoundaryDatabase.exportSource.drawing(for: layer.key))
        }
        try Task.checkCancellation()

        let displayCenter = MKMapPoint(x: rect.midX, y: rect.midY)
        let snapshotCenter = snapshot.point(for: displayCenter.coordinate)
        let step = max(1, min(rect.width, rect.height) * 0.08)
        let east = snapshot.point(for: MKMapPoint(x: displayCenter.x + step, y: displayCenter.y).coordinate)
        let south = snapshot.point(for: MKMapPoint(x: displayCenter.x, y: displayCenter.y + step).coordinate)
        let displayTransform = transform(origin: displayCenter, center: snapshotCenter, east: east, south: south, step: step)
        let sourceCenter = datum.sourcePoint(for: displayCenter)
        let sourceEast = datum.displayPoint(for: MKMapPoint(x: sourceCenter.x + step, y: sourceCenter.y))
        let sourceSouth = datum.displayPoint(for: MKMapPoint(x: sourceCenter.x, y: sourceCenter.y + step))
        let sourceTransform = transform(origin: sourceCenter, center: snapshotCenter,
                                        east: snapshot.point(for: sourceEast.coordinate),
                                        south: snapshot.point(for: sourceSouth.coordinate), step: step)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        let mapBounds = CGRect(origin: .zero, size: size)
        let sourceBounds = mapBounds.applying(sourceTransform.inverted())
        let viewport = MKMapRect(x: sourceBounds.minX, y: sourceBounds.minY,
                                 width: sourceBounds.width, height: sourceBounds.height)
        let nearby = plan.visibleLineLevels(in: viewport) { key in
            plan.layers.firstIndex { $0.key == key }.map { drawings[$0].index }
        }
        let legendLayers = plan.legendLayers(visibleLineLevels: nearby)
        let legendColumns = size.width >= 380 ? 2 : 1
        let legendRows = (legendLayers.count + legendColumns - 1) / legendColumns
        let footerHeight = 55 + CGFloat(legendRows) * 21
        let style = BoundaryOverview(transform: sourceTransform, size: size, plan: plan)
        let metersPerPoint = MKMetersPerMapPointAtLatitude(sourceCenter.coordinate.latitude) /
            max(0.0000001, hypot(sourceTransform.a, sourceTransform.b))
        let contextLabels = showContext ? try await OffshoreLabels.preview(
            transform: sourceTransform, bounds: mapBounds, metersPerPoint: metersPerPoint,
            rulerWidth: rulerWidth, province: hainan
        ) : nil
        try Task.checkCancellation()
        let image = UIGraphicsImageRenderer(size: CGSize(width: size.width, height: size.height + footerHeight),
                                            format: format).image { renderer in
            let context = renderer.cgContext
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height + footerHeight))
            snapshot.image.draw(in: mapBounds)
            context.saveGState()
            context.clip(to: mapBounds)
            for shape in fills where shape.bounds.intersects(rect) {
                context.saveGState()
                context.concatenate(displayTransform.translatedBy(x: shape.origin.x, y: shape.origin.y))
                context.setAlpha(min(fillOpacity, style.fillLimit))
                context.setFillColor(shape.color)
                context.addPath(shape.path)
                context.fillPath(using: .evenOdd)
                context.restoreGState()
            }
            BoundaryFrameRenderer.drawExport(drawings, selection: selection, plan: plan, transform: sourceTransform,
                                             bounds: mapBounds, context: context)
            let centerRanks = contextLabels?.centerRanks ?? 0
            drawNames(labels, transform: sourceTransform, bounds: mapBounds, highContrast: plan.highContrast,
                      excluding: contextLabels?.occupied ?? [])
            contextLabels?.draw(context)
            context.restoreGState()
            drawLegend(legendLayers, plan: plan, columns: legendColumns, width: size.width, top: size.height, in: context)
            let notice = centerRanks == 0 ? "区划示意 · 仅供参考"
                : "区划示意  " + (centerRanks & 1 == 0 ? "" : "◎ 省级行政中心  ") + (centerRanks & 2 == 0 ? "" : "○ 地级行政中心")
            drawText(notice, in: CGRect(x: 12, y: size.height + footerHeight - 45,
                     width: size.width - 24, height: 18), font: .systemFont(ofSize: 11, weight: .semibold),
                     color: .darkGray)
            let credits = "界图 · Apple 地图 · " + attribution
            drawText(credits, in: CGRect(x: 12, y: size.height + footerHeight - 27, width: size.width - 24, height: 22),
                     font: .systemFont(ofSize: 10), color: .darkGray)
        }
        guard let data = image.pngData() else { throw BoundaryDataError.missing }
        return MapExport(data: data)
    }

    private static func transform(origin: MKMapPoint, center: CGPoint, east: CGPoint, south: CGPoint,
                                  step: Double) -> CGAffineTransform {
        let a = (east.x - center.x) / step, b = (east.y - center.y) / step
        let c = (south.x - center.x) / step, d = (south.y - center.y) / step
        return CGAffineTransform(a: a, b: b, c: c, d: d,
                                 tx: center.x - a * origin.x - c * origin.y,
                                 ty: center.y - b * origin.x - d * origin.y)
    }

    private static func drawLegend(_ layers: [BoundaryRenderPlan.Layer], plan: BoundaryRenderPlan,
                                   columns: Int, width: CGFloat, top: CGFloat, in context: CGContext) {
        let font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        let columnWidth = (width - 24) / CGFloat(columns)
        for (index, layer) in layers.enumerated() {
            let level = layer.key.level
            let x = 14 + CGFloat(index % columns) * columnWidth
            let y = top + 17 + CGFloat(index / columns) * 21
            let strokeWidth = level.strokeWidth(dotted: layer.omitsInheritedLines, bold: plan.bold || plan.highContrast)
            context.setStrokeColor(level.strokeColor(highContrast: plan.highContrast))
            context.setLineWidth(strokeWidth)
            context.setLineCap(.round)
            context.setLineDash(phase: 0, lengths: layer.omitsInheritedLines ? [plan.lowerStyle.dashLength, strokeWidth + 2] : [])
            context.move(to: CGPoint(x: x, y: y))
            context.addLine(to: CGPoint(x: x + 20, y: y))
            context.strokePath()
            drawText(level.legend, in: CGRect(x: x + 26, y: y - 9, width: max(0, columnWidth - 29), height: 18),
                     font: font, color: .black)
        }
    }

    private static func drawNames(_ labels: [VisibleRegionName], transform: CGAffineTransform,
                                  bounds: CGRect, highContrast: Bool, excluding: [CGRect]) {
        let font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        var occupied = excluding
        for label in labels.sorted(by: { $0.visibleArea > $1.visibleArea }) {
            let center = CGPoint(x: label.anchor.point.x, y: label.anchor.point.y).applying(transform)
            let text = label.region.name as NSString
            let width = ceil(text.size(withAttributes: [.font: font]).width) + 16
            let badge = CGRect(x: center.x - width / 2, y: center.y - 11, width: width, height: 22)
            let exclusion = badge.insetBy(dx: -3, dy: -2)
            guard bounds.contains(exclusion), !occupied.contains(where: { $0.intersects(exclusion) }) else { continue }
            occupied.append(exclusion)
            let capsule = UIBezierPath(roundedRect: badge, cornerRadius: 11)
            let color: UIColor = highContrast ? .black : UIColor(red: 0.06, green: 0.20, blue: 0.33, alpha: 1)
            color.setFill()
            capsule.fill()
            UIColor.white.setStroke()
            capsule.lineWidth = highContrast ? 2 : 1.25
            capsule.stroke()
            drawText(label.region.name, in: badge.insetBy(dx: 8, dy: 3), font: font, color: .white)
        }
    }

    private static func drawText(_ text: String, in rect: CGRect, font: UIFont, color: UIColor) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        (text as NSString).draw(in: rect, withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }
}
