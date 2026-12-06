// Makes the FinMusic website's icon files and its link-preview image from the approved 1024 px
// light app icon. Apple frameworks only (Core Graphics, ImageIO); nothing is installed.
// Run it through scripts/website/make-images.sh, which also packs favicon.ico and copies the files.
//
// Usage: swift scripts/website/make-images.swift <AppIcon.png, 1024 px> <output folder>
// Writes: favicon-16.png, favicon-32.png, favicon-48.png  (rounded corners, transparent outside)
//         icon-96.png, icon-336.jpg                        (square, opaque; the pages round them in CSS)
//         preview.jpg                                      (1200 x 630: the icon on its own gradient)
import AppKit
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count == 3 else {
    FileHandle.standardError.write(Data("usage: swift make-images.swift <AppIcon.png> <output folder>\n".utf8))
    exit(2)
}
let outDir = URL(fileURLWithPath: args[2], isDirectory: true)
guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil),
      let master = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
    FileHandle.standardError.write(Data("cannot read \(args[1])\n".utf8))
    exit(1)
}
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func makeContext(_ width: Int, _ height: Int, opaque: Bool) -> CGContext {
    let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: sRGB, bitmapInfo: alpha.rawValue)!
    context.interpolationQuality = .high
    return context
}

func write(_ image: CGImage, _ name: String, type: UTType, quality: Double? = nil) {
    let url = outDir.appendingPathComponent(name)
    let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
    var options: [CFString: Any] = [:]
    if let quality { options[kCGImageDestinationLossyCompressionQuality] = quality }
    CGImageDestinationAddImage(destination, image, options as CFDictionary)
    guard CGImageDestinationFinalize(destination) else {
        FileHandle.standardError.write(Data("cannot write \(name)\n".utf8))
        exit(1)
    }
    print("wrote \(name) (\(image.width) x \(image.height))")
}

// The same corner the pages use for the icon in CSS (22.37 % of the side).
func roundedIcon(_ size: Int) -> CGImage {
    let context = makeContext(size, size, opaque: false)
    let rect = CGRect(x: 0, y: 0, width: size, height: size)
    let radius = CGFloat(size) * 0.2237
    context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
    context.clip()
    context.draw(master, in: rect)
    return context.makeImage()!
}

func squareIcon(_ size: Int) -> CGImage {
    let context = makeContext(size, size, opaque: true)
    context.draw(master, in: CGRect(x: 0, y: 0, width: size, height: size))
    return context.makeImage()!
}

func color(_ hex: UInt32) -> CGColor {
    CGColor(colorSpace: sRGB, components: [CGFloat((hex >> 16) & 0xff) / 255, CGFloat((hex >> 8) & 0xff) / 255,
                                           CGFloat(hex & 0xff) / 255, 1])!
}

func preview() -> CGImage {
    let width = 1200, height = 630
    let context = makeContext(width, height, opaque: true)
    // The icon's own background gradient (Design/AppIcon/README.md, Palette), top left to bottom right.
    let gradient = CGGradient(colorsSpace: sRGB, colors: [color(0xB9A4F8), color(0x8FA9F6), color(0x66B8F4)] as CFArray,
                              locations: [0, 0.5, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: height), end: CGPoint(x: width, y: 0),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    let side: CGFloat = 320
    let rect = CGRect(x: (CGFloat(width) - side) / 2, y: (CGFloat(height) - side) / 2, width: side, height: side)
    let radius = side * 0.2237
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    // A soft shadow under the icon, in the icon's dark eye colour.
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -24), blur: 60,
                      color: CGColor(colorSpace: sRGB, components: [27.0 / 255, 22.0 / 255, 56.0 / 255, 0.35])!)
    context.addPath(path)
    context.setFillColor(color(0x8FA9F6))
    context.fillPath()
    context.restoreGState()
    context.saveGState()
    context.addPath(path)
    context.clip()
    context.draw(master, in: rect)
    context.restoreGState()
    return context.makeImage()!
}

for size in [16, 32, 48] { write(roundedIcon(size), "favicon-\(size).png", type: .png) }
write(squareIcon(96), "icon-96.png", type: .png)
write(squareIcon(336), "icon-336.jpg", type: .jpeg, quality: 0.92)
write(preview(), "preview.jpg", type: .jpeg, quality: 0.88)
