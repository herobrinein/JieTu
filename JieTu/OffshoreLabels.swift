import MapKit
import UIKit

/// Context labels follow the same projection as the boundary canvas. These
/// are neither selectable territories nor survey markers.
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

    private(set) var centerRanks = 0
    private var current: CGAffineTransform?
    private var metersPerPoint: Double = 0
    private var rulerWidth: Double = 0
    private var excluded: CGRect?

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
                excluded: CGRect?, enabled: Bool) {
        guard enabled, let projection, let scale = ruler.metersPerPoint, !bounds.isEmpty else {
            isHidden = true
            centerRanks = 0
            return
        }
        let region = projection.sourceRect(for: bounds)
        let visible = Self.sites.filter { $0.minimum <= scale && scale <= $0.maximum && region.contains($0.point) }
        centerRanks = visible.reduce(0) { $0 | ($1.rank ?? 0) }
        isHidden = visible.isEmpty
        guard !isHidden else { return }
        if current == projection.transform && metersPerPoint == scale &&
            self.excluded == excluded && self.rulerWidth == ruler.width { return }
        current = projection.transform
        metersPerPoint = scale
        rulerWidth = ruler.width
        self.excluded = excluded
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let current, let context = UIGraphicsGetCurrentContext() else { return }
        Self.paint(context: context, transform: current, bounds: bounds,
                   metersPerPoint: metersPerPoint, rulerWidth: rulerWidth, excluded: excluded)
    }

    @discardableResult
    static func paint(context: CGContext, transform: CGAffineTransform, bounds: CGRect,
                      metersPerPoint: Double, rulerWidth: Double, excluded: CGRect? = nil) -> Int {
        guard metersPerPoint.isFinite, metersPerPoint > 0 else { return 0 }
        let visible: [(Site, CGPoint)] = sites.compactMap { site in
            guard site.minimum <= metersPerPoint, metersPerPoint <= site.maximum else { return nil }
            let location = site.point
            let p = CGPoint(x: location.x, y: location.y).applying(transform)
            return bounds.contains(p) ? (site, p) : nil
        }
        guard !visible.isEmpty else { return 0 }
        let font = UIFont.systemFont(ofSize: bounds.width >= 640 && bounds.height >= 500 ? 12 : 10.5, weight: .semibold)
        let ink = UIColor(red: 0.09, green: 0.23, blue: 0.37, alpha: 1)
        let inset = bounds.insetBy(dx: 4, dy: 5)
        var occupied = visible.map { CGRect(x: $0.1.x-4, y: $0.1.y-4, width: 8, height: 8) }
        if let excluded { occupied.append(excluded) }
        let halo: [NSAttributedString.Key: Any] = [
            .font: font, .strokeColor: UIColor.white.withAlphaComponent(0.96), .strokeWidth: 21
        ]
        let foreground: [NSAttributedString.Key: Any] = [.font:font, .foregroundColor:ink]
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineJoin(.round)
        var ranks = 0
        for (site, p) in visible {
            if let rank = site.rank {
                ranks |= rank
                let radius: CGFloat = rank == 1 ? 4.1 : 2.8
                let dot = CGRect(x:p.x-radius,y:p.y-radius,width:radius*2,height:radius*2)
                context.setFillColor(UIColor.white.cgColor)
                context.fillEllipse(in: dot.insetBy(dx:-1,dy:-1))
                context.setStrokeColor(ink.cgColor)
                context.setLineWidth(1.3)
                context.strokeEllipse(in: dot)
                if rank == 1 {
                    context.setFillColor(ink.cgColor)
                    context.fillEllipse(in: dot.insetBy(dx:2.3,dy:2.3))
                }
            }
            let title = (site.name == "黄岩岛" && metersPerPoint * rulerWidth < 40_000
                ? "黄岩岛（民主礁）" : site.name) as NSString
            let size = title.size(withAttributes: foreground)
            let step = ceil(size.height) + 4
            let broad = metersPerPoint > 2_300
            let indent: CGFloat = broad && site.name.hasSuffix("群岛") ? 18 : 10
            let preferred = broad && ["赤尾屿","中沙群岛"].contains(site.name) ? -step : CGFloat.zero
            // The lake label has a single permitted direction. If it cannot
            // fit in the reserved envelope, omit it instead of crossing the border.
            let locked = site.placement == "northwest"
            if locked && (size.width + indent + 3 > 180 || step + size.height / 2 + 2 > 44) { continue }
            let sides = locked ? [-1] : [site.side, -site.side]
            let offsets = locked ? [-step] : [preferred, 0, -step, step, -2*step, 2*step]
            placement: for side in sides {
                for offset in offsets {
                    let x = side > 0 ? p.x+indent : p.x-indent-size.width
                    let box = CGRect(origin: CGPoint(x:x, y:p.y+offset-size.height/2), size:size)
                    let reserve = box.insetBy(dx:-2, dy:-1)
                    if !inset.contains(reserve) || occupied.contains(where: { $0.intersects(reserve) }) { continue }
                    if abs(offset) > 0 || indent > 10 {
                        context.setLineWidth(0.8)
                        context.setStrokeColor(ink.withAlphaComponent(0.62).cgColor)
                        context.move(to: CGPoint(x:p.x + CGFloat(side) * 4, y:p.y))
                        context.addLine(to: CGPoint(x:side > 0 ? box.minX-2 : box.maxX+2, y:box.midY))
                        context.strokePath()
                    }
                    title.draw(at: box.origin, withAttributes: halo)
                    title.draw(at: box.origin, withAttributes: foreground)
                    occupied.append(reserve)
                    break placement
                }
            }
        }
        return ranks
    }
}
