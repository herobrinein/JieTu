import MapKit
import Metal
import UIKit

@MainActor
final class BoundaryCanvas: UIView {
    private let metalLayer = CAMetalLayer()
    private let bitmapLayer = CALayer()
    private var renderer: BoundaryFrameRenderer?
    private var currentFrame: BoundaryFrame?
    private var presentedFrame: BoundaryFrame?
    private var presentedBitmap = false
    var onVisibleLineLevelsChange: ((Set<BoundaryLevel>) -> Void)?
    private var visibleLineLevels: Set<BoundaryLevel> = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        isHidden = true

        let device = MTLCreateSystemDefaultDevice()
        metalLayer.device = device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metalLayer.isOpaque = false
        metalLayer.framebufferOnly = true
        metalLayer.allowsNextDrawableTimeout = true
        bitmapLayer.isOpaque = false
        bitmapLayer.contentsGravity = .resize
        layer.addSublayer(metalLayer)
        layer.addSublayer(bitmapLayer)

        renderer = BoundaryFrameRenderer(layer: metalLayer, device: device) { [weak self] frame, presentation, nearby in
            DispatchQueue.main.async { self?.display(frame, presentation: presentation, nearby: nearby) }
        }
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateDrawableSize()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateDrawableSize()
        if window == nil {
            renderer?.suspend()
        } else if let currentFrame, !isHidden {
            renderer?.submit(currentFrame)
        }
    }

    func store(_ drawing: IndexedBoundaryDrawing, for key: BoundaryDrawingKey) {
        renderer?.store(drawing, for: key)
    }

    func discard(_ key: BoundaryDrawingKey) {
        renderer?.discard(key)
    }

    func setSelection(_ drawing: IndexedBoundaryDrawing?) {
        renderer?.setSelection(drawing)
    }

    func update(map: MKMapView, viewport: MKMapRect, camera: BoundaryCameraProjection?, plan: BoundaryRenderPlan,
                annotationFrames: [CGRect]) {
        guard !plan.layers.isEmpty, bounds.width > 0, bounds.height > 0 else {
            if !isHidden {
                isHidden = true
                currentFrame = nil
                presentedFrame = nil
                setLayerVisibility(metal: false, bitmap: false)
                bitmapLayer.contents = nil
                presentedBitmap = false
                renderer?.suspend()
            }
            return
        }
        guard let camera else { return }

        // Snap the reference point to the segment grid and retain its subpixel screen offset.
        let center = camera.origin
        let transform = camera.transform
        let screen = camera.screenOrigin
        let (a, b, c, d) = (transform.a, transform.b, transform.c, transform.d)
        let grid = BoundarySegment.gridPoint(center)
        let snapped = BoundarySegment.mapPoint(grid)
        let dx = snapped.x - center.x, dy = snapped.y - center.y
        let displayScale = traitCollection.displayScale
        guard displayScale > 0 else { return }
        let projection = BoundaryProjection(gridOrigin: grid,
                                            screenOrigin: SIMD2(Float(screen.x + a * dx + c * dy),
                                                                Float(screen.y + b * dx + d * dy)),
                                            xDirection: SIMD2(Float(a), Float(b)),
                                            yDirection: SIMD2(Float(c), Float(d)),
                                            viewSize: SIMD2(Float(bounds.width), Float(bounds.height)),
                                            pointsPerMapPoint: Float(camera.pointsPerMapPoint),
                                            antialias: Float(0.82 / displayScale))

        // Keep the MapKit attribution and current-location pin legible.
        let attributionY = max(0, bounds.height - map.safeAreaInsets.bottom - 28)
        let attributionHeight = bounds.height - attributionY
        let masks = annotationFrames + [
            CGRect(x: 0, y: attributionY, width: map.safeAreaInsets.left + 90, height: attributionHeight),
            CGRect(x: bounds.width - map.safeAreaInsets.right - 90, y: attributionY,
                   width: map.safeAreaInsets.right + 90, height: attributionHeight)
        ]
        let frame = BoundaryFrame(plan: plan, viewport: viewport, size: bounds.size, displayScale: displayScale,
                                  transform: transform, projection: projection, masks: masks)
        if let previous = currentFrame, previous.isNear(frame, tolerance: 0.12, scaleTolerance: 0.00035),
           previous.masks == masks, previous.displayScale == displayScale { return }

        currentFrame = frame
        isHidden = false
        if let presentedFrame, !frame.isNear(presentedFrame, tolerance: 80, scaleTolerance: 0.33) {
            // Keep an old frame from flashing at a distant camera, without resizing its pixels.
            setLayerVisibility(metal: false, bitmap: false)
        }
        if window != nil { renderer?.submit(frame) }
    }

    private func updateDrawableSize() {
        let scale = traitCollection.displayScale
        guard bounds.width > 0, bounds.height > 0, scale > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.frame = bounds
        metalLayer.contentsScale = scale
        let size = CGSize(width: (bounds.width * scale).rounded(.up), height: (bounds.height * scale).rounded(.up))
        if metalLayer.drawableSize != size { metalLayer.drawableSize = size }
        bitmapLayer.frame = bounds
        bitmapLayer.contentsScale = scale
        CATransaction.commit()
    }

    private func display(_ frame: BoundaryFrame, presentation: BoundaryPresentation, nearby: Set<BoundaryLevel>) {
        guard let currentFrame, !isHidden,
              frame.isNear(currentFrame, tolerance: 88, scaleTolerance: 0.35) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch presentation {
        case .empty:
            if presentedBitmap { bitmapLayer.contents = nil }
            presentedBitmap = false
            metalLayer.opacity = 0
            bitmapLayer.opacity = 0
        case .metal:
            if presentedBitmap { bitmapLayer.contents = nil }
            presentedBitmap = false
            metalLayer.opacity = 1
            bitmapLayer.opacity = 0
        case .bitmap(let image):
            presentedBitmap = true
            bitmapLayer.contents = image
            bitmapLayer.opacity = 1
            metalLayer.opacity = 0
        }
        CATransaction.commit()
        alpha = BoundaryOverview(transform: frame.transform, size: frame.size, plan: frame.plan).opacity
        presentedFrame = frame
        if visibleLineLevels != nearby {
            visibleLineLevels = nearby
            onVisibleLineLevelsChange?(nearby)
        }
    }

    private func setLayerVisibility(metal: Bool, bitmap: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.opacity = metal ? 1 : 0
        bitmapLayer.opacity = bitmap ? 1 : 0
        CATransaction.commit()
    }
}
