// Renders an SVG master to a 1024 x 1024 sRGB PNG with Apple's own SVG support (AppKit / CoreSVG).
// Usage: swift render-png.swift <input.svg> <output.png> [--opaque]
//   --opaque  writes no alpha channel (the light icon); otherwise transparency is kept (dark, tinted).
import AppKit
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count >= 3 else {
    FileHandle.standardError.write(Data("usage: swift render-png.swift <input.svg> <output.png> [--opaque]\n".utf8))
    exit(2)
}
let input = URL(fileURLWithPath: args[1])
let output = URL(fileURLWithPath: args[2])
let opaque = args.dropFirst(3).contains("--opaque")
let size = 1024

guard let image = NSImage(contentsOf: input) else {
    FileHandle.standardError.write(Data("cannot read \(input.path)\n".utf8))
    exit(1)
}
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                              space: space, bitmapInfo: alpha.rawValue) else {
    FileHandle.standardError.write(Data("cannot create a bitmap context\n".utf8))
    exit(1)
}
if opaque {
    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: size, height: size))
}
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
image.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
NSGraphicsContext.restoreGraphicsState()

guard let cgImage = context.makeImage(),
      let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    FileHandle.standardError.write(Data("cannot write \(output.path)\n".utf8))
    exit(1)
}
CGImageDestinationAddImage(destination, cgImage, nil)
guard CGImageDestinationFinalize(destination) else {
    FileHandle.standardError.write(Data("cannot finalize \(output.path)\n".utf8))
    exit(1)
}
print("wrote \(output.lastPathComponent) (\(size) x \(size), \(opaque ? "no alpha" : "alpha"))")
