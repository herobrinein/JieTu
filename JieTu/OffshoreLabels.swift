import MapKit
import UIKit

/// The inset uses the bundled province rings, including the detached
/// components. It does not infer, join or trace any maritime boundary.
private struct SouthernIslands: @unchecked Sendable {
    let outline: CGPath
    let frame: CGRect

    // The extent of the largest Hainan component is rounded outwards.
    // These rectangles are used for framing only, never drawn as lines.
    static let island = GeographicBounds(west: 108.61457, east: 111.04220, south: 18.15938, north: 20.16147).mapRect
    static let full = BoundaryZoom.southernIslands

    static let cached = Task.detached(priority: .utility) {
        let source = BoundaryDatabase()
        let hainan = try await source.outline(for: "460000")
        let dongsha = try await source.outline(for: "440000").filter { ring in
            ring.contains { $0.latitude < 21 && $0.longitude > 114 }
        }
        guard !hainan.isEmpty, !dongsha.isEmpty else { throw BoundaryDataError.missing }
        let path = CGMutablePath()
        for ring in hainan + dongsha where ring.count > 2 {
            path.addLines(between: ring.map {
                let p = $0.mapPoint
                return CGPoint(x: p.x - full.minX, y: p.y - full.minY)
            })
            path.closeSubpath()
        }
        guard let outline = path.copy() else { throw BoundaryDataError.malformedGeometry }
        return Self(outline: outline, frame: CGRect(x: 0, y: 0, width: full.width, height: full.height))
    }
}

/// Shared layout for the live Apple map and the map image preview. Site
/// anchors always use source coordinates, independent of selected layers.
@MainActor
final class OffshoreLabels: UIView {
    private struct Site: Decodable {
        var name: String
        var lon, lat, minimum, maximum: Double
        var side: Int
        var rank: Int?
        var placement: String?
        var point: MKMapPoint { MKMapPoint(CLLocationCoordinate2D(latitude: lat, longitude: lon)) }
    }
    private static let sites: [Site] = {
        guard let url = Bundle.main.url(forResource: "PlaceLabels", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let records = try? JSONDecoder().decode([Site].self, from: data) else { return [] }
        return records
    }()
    private static let taiwan = GeographicBounds(west: 119.31444, east: 124.56116, south: 21.75614, north: 25.92914).mapRect
    private static let ink = UIColor(red: 0.09, green: 0.23, blue: 0.37, alpha: 1)
    private static var panelCache: (province: Bool, image: UIImage)?

    private struct Mark {
        let title: String
        let point: CGPoint
        let box: CGRect?
        let rank: Int?
        let leader: Bool
        let compact: Bool
    }
    private struct Layout {
        var marks: [Mark] = []
        var occupied: [CGRect] = []
        var centerRanks = 0
        var inset: CGRect?
        var province = false
        var fontSize: CGFloat = 10.5
    }

    private var layout = Layout()
    private var islands: SouthernIslands?
    private var loading = false
    var centerRanks: Int { layout.centerRanks }
    var occupied: [CGRect] { layout.occupied }
    var inset: CGRect? { layout.inset }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        isUserInteractionEnabled = false
        isHidden = true
        backgroundColor = .clear
        contentMode = .redraw
    }
    required init?(coder: NSCoder) { nil }

    func update(projection: BoundaryCameraProjection?, ruler: MapRulerModel,
                excluded: [CGRect], province: Bool) {
        guard let projection, let scale = ruler.metersPerPoint, !bounds.isEmpty else {
            isHidden = true
            layout = Layout()
            return
        }
        layout = Self.arrange(transform: projection.transform, bounds: bounds, metersPerPoint: scale,
                              rulerWidth: ruler.width, excluded: excluded, province: province)
        isHidden = layout.marks.isEmpty && layout.inset == nil
        guard !isHidden else { return }
        if layout.inset != nil, islands == nil, !loading {
            loading = true
            Task { [weak self] in
                let result = try? await SouthernIslands.cached.value
                self?.islands = result
                self?.setNeedsDisplay()
            }
        }
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        Self.paint(layout, islands: islands, in: context)
    }

    struct Preview {
        let centerRanks: Int
        let occupied: [CGRect]
        let draw: (CGContext) -> Void
    }

    static func preview(transform: CGAffineTransform, bounds: CGRect, metersPerPoint: Double,
                        rulerWidth: Double, province: Bool) async throws -> Preview {
        let layout = arrange(transform: transform, bounds: bounds, metersPerPoint: metersPerPoint,
                             rulerWidth: rulerWidth, excluded: [], province: province)
        let rings = layout.inset == nil ? nil : try await SouthernIslands.cached.value
        return Preview(centerRanks: layout.centerRanks, occupied: layout.occupied) { context in
            paint(layout, islands: rings, in: context)
        }
    }

    private static func arrange(transform: CGAffineTransform, bounds: CGRect, metersPerPoint: Double,
                                rulerWidth: Double, excluded: [CGRect], province: Bool) -> Layout {
        var result = Layout()
        guard metersPerPoint.isFinite, metersPerPoint > 0 else { return result }
        func project(_ r: MKMapRect) -> CGRect {
            CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height).applying(transform)
        }
        let provinceBox = project(taiwan)
        let fit = max(provinceBox.width / bounds.width, provinceBox.height / bounds.height)
        // A province fit can be coarser than 2,150 m/pt on a small or short
        // window. Do not bring six urban symbols back at national zoom.
        let wholeTaiwan = bounds.insetBy(dx: -1, dy: -1).contains(provinceBox) && fit >= 0.30
        let visible: [(Site, CGPoint)] = sites.compactMap { site in
            guard site.minimum <= metersPerPoint,
                  metersPerPoint <= site.maximum || (wholeTaiwan && site.rank != nil) else { return nil }
            let location = site.point
            let p = CGPoint(x: location.x, y: location.y).applying(transform)
            return bounds.contains(p) ? (site, p) : nil
        }
        let area = bounds.insetBy(dx: 4, dy: 5)
        var occupied = excluded + visible.map { CGRect(x: $0.1.x - 4, y: $0.1.y - 4, width: 8, height: 8) }
        let island = project(SouthernIslands.island)
        if bounds.contains(island), !bounds.contains(project(SouthernIslands.full)),
           let rect = insetFrame(in: area, avoiding: occupied, island: island) {
            result.inset = rect
            result.province = province
            occupied.append(rect.insetBy(dx: -3, dy: -3))
        }
        guard !visible.isEmpty || result.inset != nil else { return result }
        result.fontSize = bounds.width >= 640 && bounds.height >= 500 ? 12 : 10.5
        let font = UIFont.systemFont(ofSize: result.fontSize, weight: .semibold)
        let style: [NSAttributedString.Key: Any] = [.font: font]

        for (site, p) in visible {
            // Taipei and New Taipei can project less than a marker diameter
            // apart. Keep a small pin at each true point and label its rank
            // on the corresponding leader rather than moving the point.
            let compact = site.rank != nil && (metersPerPoint > 1_100 ||
                excluded.contains { $0.insetBy(dx: -5, dy: -5).contains(p) })
            let name = site.name == "黄岩岛" && metersPerPoint * rulerWidth < 40_000 ? "黄岩岛（民主礁）" : site.name
            let title = compact ? (site.rank == 1 ? "◎ " : "○ ") + name : name
            let size = (title as NSString).size(withAttributes: style)
            let step = ceil(size.height) + 4
            let broad = metersPerPoint > 2_300
            let indent: CGFloat = broad && site.name.hasSuffix("群岛") ? 18 : 10
            let preferred = broad && ["赤尾屿","中沙群岛"].contains(site.name) ? -step : CGFloat.zero
            // Keep the lake name strictly northwest, even if it has to be
            // left out at a clipped or obstructed edge.
            let locked = site.placement == "northwest"
            if locked && (size.width + indent + 3 > 180 || step + size.height / 2 + 2 > 44) { continue }
            let sides = locked ? [-1] : [site.side, -site.side]
            var offsets = locked ? [-step] : [preferred, 0, -step, step, -2*step, 2*step, -3*step, 3*step]
            if !locked {
                // A point below a toolbar can still be identified by a leader.
                // Try just beyond the actual card edges before moving sideways.
                let obstructions = excluded.filter { $0.insetBy(dx: -size.width, dy: -size.height).contains(p) }
                if !obstructions.isEmpty {
                    for n in 4...7 { offsets.append(contentsOf: [-CGFloat(n) * step, CGFloat(n) * step]) }
                    let gap = size.height / 2 + 3
                    for card in obstructions {
                        let edges = [card.minY - p.y - gap, card.maxY - p.y + gap]
                        offsets.append(contentsOf: edges.filter { abs($0) < min(250, bounds.height * 0.35) })
                    }
                }
            }
            var box: CGRect?
            var leader = false
            let shifts = locked ? [CGFloat.zero] : [0, step * 2, step * 4, step * 6]
            placement: for shift in shifts {
                for offset in offsets {
                    for side in sides {
                        let x = side > 0 ? p.x + indent + shift : p.x - indent - shift - size.width
                        let rect = CGRect(x: x, y: p.y + offset - size.height / 2, width: size.width, height: size.height)
                        let reserve = rect.insetBy(dx: -2, dy: -1)
                        if !area.contains(reserve) || occupied.contains(where: { $0.intersects(reserve) }) { continue }
                        box = rect
                        leader = compact || abs(offset) > 0 || indent + shift > 10
                        occupied.append(reserve)
                        break placement
                    }
                }
            }
            if let rank = site.rank { result.centerRanks |= rank }
            result.marks.append(Mark(title: title, point: p, box: box, rank: site.rank,
                                     leader: leader, compact: compact && box != nil))
        }
        result.occupied = occupied
        return result
    }

    private static func insetFrame(in area: CGRect, avoiding controls: [CGRect], island: CGRect) -> CGRect? {
        let width = min(172, max(120, min(area.width, area.height) * 0.31)).rounded()
        var best: (CGRect, CGFloat)?
        for w in [width, 110, 96] {
            let height = (w * 1.31).rounded()
            guard w + 10 <= area.width, height + 10 <= area.height else { continue }
            for x in [area.maxX - w - 5, area.minX + 5] {
                for y in stride(from: area.maxY - height - 5, through: area.minY + 4, by: -5) {
                    let candidate = CGRect(x: x, y: y, width: w, height: height)
                    let overlap = controls.reduce(CGFloat.zero) { amount, rect in
                        let r = candidate.intersection(rect)
                        return amount + (r.isNull ? 0 : r.width * r.height)
                    }
                    let r = candidate.intersection(island)
                    let cost = 4 * overlap + (r.isNull ? 0 : r.width * r.height)
                    if cost == 0 { return candidate }
                    if cost < (best?.1 ?? .infinity) { best = (candidate, cost) }
                }
            }
        }
        return best?.0
    }

    private static func paint(_ layout: Layout, islands: SouthernIslands?, in context: CGContext) {
        let font = UIFont.systemFont(ofSize: layout.fontSize, weight: .semibold)
        let halo: [NSAttributedString.Key: Any] = [
            .font: font, .strokeColor: UIColor.white.withAlphaComponent(0.96), .strokeWidth: 21
        ]
        let foreground: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink]
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineJoin(.round)
        context.setLineDash(phase: 0, lengths: [])
        for mark in layout.marks {
            let p = mark.point
            if let box = mark.box {
                if mark.leader {
                    let side: CGFloat = box.midX > p.x ? 1 : -1
                    context.setLineWidth(0.8)
                    context.setStrokeColor(ink.withAlphaComponent(0.62).cgColor)
                    context.move(to: CGPoint(x: p.x + side * (mark.compact ? 1 : 4), y: p.y))
                    context.addLine(to: CGPoint(x: side > 0 ? box.minX - 2 : box.maxX + 2, y: box.midY))
                    context.strokePath()
                }
                (mark.title as NSString).draw(at: box.origin, withAttributes: halo)
                (mark.title as NSString).draw(at: box.origin, withAttributes: foreground)
            }
            if mark.compact {
                let pin = CGRect(x: p.x - 1.3, y: p.y - 1.3, width: 2.6, height: 2.6)
                context.setFillColor(UIColor.white.cgColor)
                context.fillEllipse(in: pin.insetBy(dx: -0.6, dy: -0.6))
                context.setFillColor(ink.cgColor)
                context.fillEllipse(in: pin)
            } else if let rank = mark.rank {
                let radius: CGFloat = rank == 1 ? 4.1 : 2.8
                let dot = CGRect(x:p.x-radius, y:p.y-radius, width:radius*2, height:radius*2)
                context.setFillColor(UIColor.white.cgColor)
                context.fillEllipse(in: dot.insetBy(dx: -1, dy: -1))
                context.setStrokeColor(ink.cgColor)
                context.setLineWidth(1.3)
                context.strokeEllipse(in: dot)
                if rank == 1 {
                    context.setFillColor(ink.cgColor)
                    context.fillEllipse(in: dot.insetBy(dx: 2.3, dy: 2.3))
                }
            }
        }
        if let inset = layout.inset, let islands {
            // Only the main projection changes while panning. Rasterise the
            // fixed, detailed rings once at the destination's display scale.
            let scale = max(1, hypot(context.ctm.a, context.ctm.b))
            if panelCache?.image.size != inset.size || panelCache?.image.scale != scale ||
                panelCache?.province != layout.province {
                let format = UIGraphicsImageRendererFormat()
                format.scale = scale
                let panel = UIGraphicsImageRenderer(size: inset.size, format: format).image { renderer in
                    paintInset(CGRect(origin: .zero, size: inset.size), province: layout.province,
                               islands: islands, context: renderer.cgContext)
                }
                panelCache = (layout.province, panel)
            }
            panelCache?.image.draw(in: inset)
        }
    }

    private static func paintInset(_ rect: CGRect, province: Bool, islands: SouthernIslands, context: CGContext) {
        let panel = UIBezierPath(roundedRect: rect, cornerRadius: 9)
        UIColor(red: 0.89, green: 0.96, blue: 1, alpha: 1).setFill()
        panel.fill()
        ink.withAlphaComponent(0.6).setStroke()
        panel.stroke()
        let fontSize = min(11, max(8, rect.width / 12))
        let title = (province ? "海南省全图" : "南海诸岛") as NSString
        let titleStyle: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: fontSize + 1, weight: .bold), .foregroundColor: ink
        ]
        title.draw(at: CGPoint(x: rect.midX - title.size(withAttributes: titleStyle).width / 2, y: rect.minY + 3),
                   withAttributes: titleStyle)
        let map = rect.inset(by: UIEdgeInsets(top: fontSize * 2 + 13, left: 5, bottom: fontSize + 3, right: 5))
        let scale = min(map.width / islands.frame.width, map.height / islands.frame.height)
        var t = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                  tx: map.midX - islands.frame.midX * scale,
                                  ty: map.midY - islands.frame.midY * scale)
        if let path = islands.outline.copy(using: &t) {
            context.setLineWidth(0.8)
            context.setStrokeColor(ink.cgColor)
            context.setFillColor(UIColor(red: 0.72, green: 0.86, blue: 0.73, alpha: 1).cgColor)
            context.addPath(path)
            context.drawPath(using: .eoFillStroke)
        }

        // Small shifts are for text only. Every leader starts at the same
        // bundled geographic anchor as in the main map.
        let shifts: [String: CGFloat] = ["东沙群岛": -1.15, "西沙群岛": 0, "中沙群岛": -1.5,
                                          "黄岩岛": 1.6, "南沙群岛": 0, "曾母暗沙": 0]
        let style: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: fontSize, weight: .semibold), .foregroundColor: ink
        ]
        for site in sites {
            guard let shift = shifts[site.name] else { continue }
            let p = CGPoint(x: site.point.x - SouthernIslands.full.minX,
                            y: site.point.y - SouthernIslands.full.minY).applying(t)
            let name = site.name as NSString
            let size = name.size(withAttributes: style)
            let x = site.side < 0 ? rect.minX + 4 : rect.maxX - 4 - size.width
            let y = p.y + shift * fontSize
            context.setLineWidth(0.55)
            context.setStrokeColor(ink.withAlphaComponent(0.7).cgColor)
            context.move(to: p)
            context.addLine(to: CGPoint(x: site.side < 0 ? x + size.width + 1 : x - 1, y: y))
            context.strokePath()
            name.draw(at: CGPoint(x: x, y: y - size.height / 2), withAttributes: style)
        }
    }
}
