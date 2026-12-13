import AppKit

// Builds FastGrab.ico from a large PNG. Small sizes are stored as classic 32-bit bitmaps (the most
// compatible form for the tray and Explorer); 256 px is stored as PNG. Usage: swift make-ico.swift <in.png> <out.ico>
let args = CommandLine.arguments
guard args.count == 3, let source = NSImage(contentsOfFile: args[1]),
      let cg = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    // Says what it needs and exits 2. It used to stop with fatalError, and macOS writes a crash report for that.
    FileHandle.standardError.write(Data("usage: swift make-ico.swift <in.png> <out.ico>   (the PNG must open as a picture)\n".utf8))
    exit(2)
}

func rgba(_ size: Int) -> [UInt8] {
    var pixels = [UInt8](repeating: 0, count: size * size * 4)
    let ctx = CGContext(data: &pixels, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: size, height: size))
    return pixels
}

func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)] }
func le32(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)] }

func bitmapEntry(_ size: Int) -> [UInt8] {
    let px = rgba(size)
    var out: [UInt8] = le32(40) + le32(size) + le32(size * 2) + le16(1) + le16(32) + le32(0) + le32(size * size * 4)
        + le32(0) + le32(0) + le32(0) + le32(0)
    for row in stride(from: size - 1, through: 0, by: -1) {       // bottom-up, BGRA, straight alpha
        for col in 0..<size {
            let i = (row * size + col) * 4
            let a = Double(px[i + 3])
            func straight(_ c: UInt8) -> UInt8 { a == 0 ? 0 : UInt8(min(255, (Double(c) * 255 / a).rounded())) }
            out += [straight(px[i + 2]), straight(px[i + 1]), straight(px[i]), px[i + 3]]
        }
    }
    out += [UInt8](repeating: 0, count: ((size + 31) / 32) * 4 * size)  // AND mask (alpha does the work)
    return out
}

func pngEntry(_ size: Int) -> [UInt8] {
    var px = rgba(size)
    let ctx = CGContext(data: &px, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return [UInt8](rep.representation(using: .png, properties: [:])!)
}

let sizes = [16, 20, 24, 32, 48, 256]
let blobs = sizes.map { $0 == 256 ? pngEntry($0) : bitmapEntry($0) }
var file: [UInt8] = le16(0) + le16(1) + le16(sizes.count)
var offset = 6 + 16 * sizes.count
for (size, blob) in zip(sizes, blobs) {
    file += [UInt8(size % 256), UInt8(size % 256), 0, 0] + le16(1) + le16(32) + le32(blob.count) + le32(offset)
    offset += blob.count
}
for blob in blobs { file += blob }
try Data(file).write(to: URL(fileURLWithPath: args[2]))
