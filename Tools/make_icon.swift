import AppKit
import CoreGraphics
import ImageIO

let size = 1024
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                    bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
ctx.translateBy(x: 0, y: CGFloat(size))
ctx.scaleBy(x: 1, y: -1)

func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
func path(_ points: [(CGFloat, CGFloat)], closed: Bool = false) -> CGPath {
    let result = CGMutablePath()
    result.move(to: CGPoint(x: points[0].0, y: points[0].1))
    for (x, y) in points.dropFirst() { result.addLine(to: CGPoint(x: x, y: y)) }
    if closed { result.closeSubpath() }
    return result
}
func fill(_ shape: CGPath, _ tint: CGColor) {
    ctx.addPath(shape)
    ctx.setFillColor(tint)
    ctx.fillPath()
}
func stroke(_ shape: CGPath, _ tint: CGColor, width: CGFloat) {
    ctx.addPath(shape)
    ctx.setStrokeColor(tint)
    ctx.setLineWidth(width)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()
}
let background = CGGradient(colorsSpace: colorSpace, colors: [color(0x195a7c), color(0x10293f)] as CFArray,
                            locations: [0, 1])!
ctx.drawLinearGradient(background, start: CGPoint(x: 96, y: 24), end: CGPoint(x: 925, y: 1024), options: [])

for offset in stride(from: -960, through: 1070, by: 88) {
    let x = CGFloat(offset)
    stroke(path([(x, 0), (x + 900, 1024)]), color(0x8ad8db, alpha: 0.07), width: 2)
}
for offset in stride(from: -50, through: 1550, by: 88) {
    let y = CGFloat(offset)
    stroke(path([(0, y), (1024, y - 320)]), color(0x8ad8db, alpha: 0.07), width: 2)
}

let outline = path([(195, 451), (256, 329), (399, 285), (490, 215), (635, 252),
                    (689, 360), (804, 424), (841, 582), (746, 697), (638, 703),
                    (535, 799), (404, 746), (288, 753), (238, 631), (161, 548)], closed: true)
fill(outline, color(0x254f67))
fill(path([(195, 451), (256, 329), (399, 285), (490, 215), (468, 415),
           (392, 480), (248, 507), (161, 548)], closed: true), color(0x387f8c))
fill(path([(490, 215), (635, 252), (689, 360), (804, 424), (675, 487),
           (557, 434), (468, 415)], closed: true), color(0x2d6a81))
fill(path([(392, 480), (468, 415), (557, 434), (675, 487), (629, 590),
           (514, 650), (429, 590)], closed: true), color(0x488f91))
fill(path([(288, 753), (404, 746), (535, 799), (514, 650), (429, 590),
           (324, 638), (238, 631)], closed: true), color(0x2c687d))

let border = color(0x9fe1dd, alpha: 0.92)
stroke(outline, border, width: 13)
stroke(path([(490, 215), (468, 415), (392, 480), (248, 507), (161, 548)]), border, width: 11)
stroke(path([(468, 415), (557, 434), (675, 487), (804, 424)]), border, width: 11)
stroke(path([(392, 480), (429, 590), (514, 650), (535, 799)]), border, width: 11)
stroke(path([(238, 631), (324, 638), (429, 590)]), border, width: 11)
stroke(path([(675, 487), (629, 590), (514, 650)]), border, width: 11)
stroke(path([(629, 590), (746, 697)]), border, width: 11)

let pin = CGMutablePath()
pin.move(to: CGPoint(x: 572, y: 573))
pin.addQuadCurve(to: CGPoint(x: 506, y: 471), control: CGPoint(x: 506, y: 504))
pin.addCurve(to: CGPoint(x: 638, y: 471), control1: CGPoint(x: 506, y: 385),
             control2: CGPoint(x: 638, y: 385))
pin.addQuadCurve(to: CGPoint(x: 572, y: 573), control: CGPoint(x: 638, y: 504))
pin.closeSubpath()
ctx.setShadow(offset: CGSize(width: 0, height: 8), blur: 20, color: color(0x101d28, alpha: 0.45))
fill(pin, color(0xf0fcfa))
ctx.setShadow(offset: .zero, blur: 0)
fill(CGPath(ellipseIn: CGRect(x: 549, y: 449, width: 46, height: 46), transform: nil), color(0x176c83))

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let destination = CGImageDestinationCreateWithURL(output as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(destination, ctx.makeImage()!, nil)
precondition(CGImageDestinationFinalize(destination))
