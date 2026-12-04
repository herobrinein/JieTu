import CoreLocation
import MapKit
import SwiftUI

enum MapDistance {
    static func meters(from start: CLLocationCoordinate2D, to end: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: start.latitude, longitude: start.longitude)
            .distance(from: CLLocation(latitude: end.latitude, longitude: end.longitude))
    }

    static func text(_ meters: Double, unitSymbol: Bool = false) -> String {
        let kilometers = meters >= 1_000
        let value = kilometers ? meters / 1_000 : meters
        let decimals = value < 10 ? 2 : value < 100 ? 1 : 0
        let number = value.formatted(.number.precision(.fractionLength(0...decimals)))
        let unit = unitSymbol ? (kilometers ? "km" : "m") : (kilometers ? "公里" : "米")
        return number + " " + unit
    }
}

struct MapMeasurement {
    var points: [CLLocationCoordinate2D] = []

    var distance: Double? {
        guard points.count == 2 else { return nil }
        return MapDistance.meters(from: points[0], to: points[1])
    }
}

@MainActor
final class MapRulerModel: ObservableObject {
    private struct Display: Equatable {
        let key: String
        let estimatedWidth: Double
    }

    private var display: Display?
    @Published private(set) var width: Double = 50
    @Published private(set) var metersPerPoint: Double?

    func refresh(in map: MKMapView, datum: BoundaryDatum) {
        if let screen = map.window?.windowScene?.screen { updateDisplay(screen, idiom: map.traitCollection.userInterfaceIdiom) }
        let bounds = map.bounds
        guard bounds.width >= 32, bounds.height > 0 else { return }
        let span = min(bounds.width * 0.25, 32.0)
        let left = map.convert(CGPoint(x: bounds.midX - span / 2, y: bounds.midY), toCoordinateFrom: map)
        let right = map.convert(CGPoint(x: bounds.midX + span / 2, y: bounds.midY), toCoordinateFrom: map)
        guard CLLocationCoordinate2DIsValid(left), CLLocationCoordinate2DIsValid(right) else { return }
        let west = datum.sourcePoint(for: MKMapPoint(left)).coordinate
        let east = datum.sourcePoint(for: MKMapPoint(right)).coordinate
        let next = MapDistance.meters(from: west, to: east) / span
        guard next.isFinite, next > 0 else { return }
        if let current = metersPerPoint, abs(current - next) / next < 0.004 { return }
        metersPerPoint = next
    }

    var defaultWidth: Double { display?.estimatedWidth ?? 50 }

    func calibrate(width: Double?) {
        guard let display else { return }
        UserDefaults.standard.set(width, forKey: display.key)
        self.width = width ?? display.estimatedWidth
    }

    private func updateDisplay(_ screen: UIScreen, idiom: UIUserInterfaceIdiom) {
        let pixels = min(screen.nativeBounds.width, screen.nativeBounds.height)
        let points = min(screen.bounds.width, screen.bounds.height)
        guard points > 0, pixels > 0 else { return }
        let nativeScale = pixels / points
        let density: Double
#if targetEnvironment(macCatalyst)
        density = 96 * nativeScale
#else
        if idiom == .phone, screen.scale >= 3 {
            let height = max(screen.nativeBounds.width, screen.nativeBounds.height)
            density = pixels == 1080 && height == 2340 ? 476 : 460
        } else if idiom == .phone || (idiom == .pad && (1_488...1_536).contains(pixels)) {
            density = 326
        } else {
            density = 264
        }
#endif
        let nativeHeight = max(screen.nativeBounds.width, screen.nativeBounds.height)
        let key = "ruler-calibration-\(idiom.rawValue)-\(Int(pixels))-\(Int(nativeHeight))-\(Int(points.rounded()))"
        let next = Display(key: key, estimatedWidth: density / nativeScale / 2.54)
        guard display != next else { return }
        display = next
        let saved = UserDefaults.standard.double(forKey: key)
        width = (12...110).contains(saved) ? saved : next.estimatedWidth
    }
}

private struct RulerMark: View {
    let width: Double

    var body: some View {
        Path { path in
            path.move(to: CGPoint(x: 0, y: 1))
            path.addLine(to: CGPoint(x: 0, y: 8))
            path.addLine(to: CGPoint(x: width, y: 8))
            path.addLine(to: CGPoint(x: width, y: 1))
        }
        .stroke(lineWidth: 1.5)
        .frame(width: width, height: 9)
        .accessibilityHidden(true)
    }
}

struct MapRulerRow: View {
    @ObservedObject var ruler: MapRulerModel
    let calibrate: () -> Void

    var body: some View {
        if let metersPerPoint = ruler.metersPerPoint {
            let label = MapDistance.text(metersPerPoint * ruler.width, unitSymbol: true)
            Button(action: calibrate) {
                VStack(spacing: 2) {
                    Text(label).monospacedDigit().fixedSize()
                    RulerMark(width: ruler.width)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("比例尺")
            .accessibilityValue(label)
            .accessibilityHint("打开比例尺校准")
            .accessibilityIdentifier("map-centimeter-scale")
        }
    }
}

struct MapRulerCalibration: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var ruler: MapRulerModel
    @State private var width: Double

    init(ruler: MapRulerModel) {
        self.ruler = ruler
        _width = State(initialValue: ruler.width)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    RulerMark(width: width)
                        .frame(maxWidth: .infinity, minHeight: 52)
                    Slider(value: $width, in: 12...110) { Text("标线长度") }
                        .accessibilityIdentifier("map-scale-calibration-width")
                } footer: {
                    Text("用实体尺量两端刻线，拖动滑块，让它们相距 1 厘米。")
                }
                Button("恢复估算值") { width = ruler.defaultWidth }
            }
            .navigationTitle("比例尺校准")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        ruler.calibrate(width: width == ruler.defaultWidth ? nil : width)
                        dismiss()
                    }
                }
            }
        }
    }
}
