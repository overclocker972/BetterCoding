// Dessine l'icône de BetterCoding (PNG 1024 × 1024) avec CoreGraphics.
//   swift scripts/make-icon.swift Support/AppIcon-1024.png
// Ensuite ./scripts/make-icon.sh fabrique Support/AppIcon.icns.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let output = CommandLine.arguments.dropFirst().first ?? "AppIcon-1024.png"

let space = CGColorSpace(name: CGColorSpace.displayP3)!
guard let ctx = CGContext(
    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else { fatalError("Contexte impossible") }

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [r, g, b, a])!
}

// Grille des icônes macOS : la forme occupe 824 px centrés, coins de 185 px.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let shape = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

// Ombre portée sous la forme.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0, 0, 0, 0.35))
ctx.addPath(shape)
ctx.setFillColor(color(0.2, 0.2, 0.4))
ctx.fillPath()
ctx.restoreGState()

// Fond : dégradé diagonal indigo → sarcelle.
ctx.saveGState()
ctx.addPath(shape)
ctx.clip()
let background = CGGradient(
    colorsSpace: space,
    colors: [color(0.33, 0.24, 0.88), color(0.20, 0.40, 0.92), color(0.05, 0.70, 0.72)] as CFArray,
    locations: [0, 0.5, 1]
)!
ctx.drawLinearGradient(background, start: CGPoint(x: 150, y: 920), end: CGPoint(x: 880, y: 110), options: [])

// Lueur douce en bas à droite.
let glow = CGGradient(
    colorsSpace: space,
    colors: [color(0.35, 0.95, 0.80, 0.45), color(0.35, 0.95, 0.80, 0)] as CFArray,
    locations: [0, 1]
)!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 820, y: 180), startRadius: 0,
                       endCenter: CGPoint(x: 820, y: 180), endRadius: 520, options: [])

// Reflet de verre sur la moitié haute.
let sheen = CGGradient(
    colorsSpace: space,
    colors: [color(1, 1, 1, 0.28), color(1, 1, 1, 0)] as CFArray,
    locations: [0, 1]
)!
ctx.saveGState()
ctx.addEllipse(in: CGRect(x: -80, y: 520, width: 1184, height: 720))
ctx.clip()
ctx.drawLinearGradient(sheen, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 520), options: [])
ctx.restoreGState()
ctx.restoreGState()

// Liseré clair sur le bord.
ctx.saveGState()
ctx.addPath(shape)
ctx.clip()
ctx.addPath(shape)
ctx.setStrokeColor(color(1, 1, 1, 0.28))
ctx.setLineWidth(6)
ctx.strokePath()
ctx.restoreGState()

// Symbole ‹ ▶ › avec une petite ombre pour le relief.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 22, color: color(0.05, 0.05, 0.25, 0.40))
ctx.beginTransparencyLayer(auxiliaryInfo: nil)

ctx.setLineCap(.round)
ctx.setLineJoin(.round)
ctx.setLineWidth(64)
ctx.setStrokeColor(color(1, 1, 1))
ctx.move(to: CGPoint(x: 372, y: 676))
ctx.addLine(to: CGPoint(x: 252, y: 512))
ctx.addLine(to: CGPoint(x: 372, y: 348))
ctx.move(to: CGPoint(x: 652, y: 676))
ctx.addLine(to: CGPoint(x: 772, y: 512))
ctx.addLine(to: CGPoint(x: 652, y: 348))
ctx.strokePath()

let play = CGMutablePath()
play.move(to: CGPoint(x: 462, y: 606))
play.addLine(to: CGPoint(x: 462, y: 418))
play.addLine(to: CGPoint(x: 586, y: 512))
play.closeSubpath()
ctx.addPath(play)
ctx.setFillColor(color(0.20, 0.84, 0.48))
ctx.setStrokeColor(color(0.20, 0.84, 0.48))
ctx.setLineWidth(36)
ctx.drawPath(using: .fillStroke)

ctx.endTransparencyLayer()
ctx.restoreGState()

guard let image = ctx.makeImage(),
      let dest = CGImageDestinationCreateWithURL(
          URL(fileURLWithPath: output) as CFURL, UTType.png.identifier as CFString, 1, nil)
else { fatalError("Écriture impossible") }
CGImageDestinationAddImage(dest, image, nil)
guard CGImageDestinationFinalize(dest) else { fatalError("Écriture impossible") }
print("✅ \(output)")
