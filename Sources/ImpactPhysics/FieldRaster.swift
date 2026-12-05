import CoreGraphics
import Foundation
#if canImport(CoreGraphics)

/// Draws a recovered scalar field as a continuous image. The scalar is interpolated across each
/// triangle and colour-mapped per pixel, so no triangle edges show unless the mesh overlay is on.
/// Display only: the input is solver output after averaging, see SmoothField.swift.
public enum FieldRaster {
    public struct Output {
        public let image: CGImage
        /// Screen rectangle the image covers.
        public let rect: CGRect
    }

    /// `nodes` are screen/pixel-space points (y down); `scale` is pixels per unit.
    public static func render(screen nodes: [CGPoint], triangles: [SIMD3<Int>], corners: [SIMD3<Double>],
                       limit: Double, signed: Bool, scale: CGFloat, map override: FieldColormap? = nil) -> Output? {
        guard !triangles.isEmpty, scale > 0 else { return nil }
        var minX = CGFloat.infinity, minY = CGFloat.infinity, maxX = -CGFloat.infinity, maxY = -CGFloat.infinity
        for t in triangles {
            let a = nodes[t.x], b = nodes[t.y], c = nodes[t.z]
            minX = min(minX, a.x, b.x, c.x); maxX = max(maxX, a.x, b.x, c.x)
            minY = min(minY, a.y, b.y, c.y); maxY = max(maxY, a.y, b.y, c.y)
        }
        let rect = CGRect(x: floor(minX), y: floor(minY), width: ceil(maxX - floor(minX)) + 1, height: ceil(maxY - floor(minY)) + 1)
        let width = Int(rect.width * scale), height = Int(rect.height * scale)
        guard width > 0, height > 0, width * height < 36_000_000 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { raw in
        let out = raw.bindMemory(to: UInt8.self).baseAddress!
        let map: FieldColormap = override ?? (signed ? .diverging : .sequential)
        // 256-entry lookup keeps the pixel loop cheap.
        let lut: [(UInt8, UInt8, UInt8)] = (0..<256).map { i in
            let c = map.color(Double(i) / 255)
            return (UInt8(c.x * 255 + 0.5), UInt8(c.y * 255 + 0.5), UInt8(c.z * 255 + 0.5))
        }
        let table = lut.map { UInt32($0.0) | UInt32($0.1) << 8 | UInt32($0.2) << 16 | 0xff00_0000 }
        let eps = -0.002   // slight overdraw so neighbouring triangles leave no seams
        for (ti, t) in triangles.enumerated() {
            let p0 = nodes[t.x], p1 = nodes[t.y], p2 = nodes[t.z]
            let ax = Double((p0.x - rect.minX) * scale), ay = Double((p0.y - rect.minY) * scale)
            let bx = Double((p1.x - rect.minX) * scale), by = Double((p1.y - rect.minY) * scale)
            let cx = Double((p2.x - rect.minX) * scale), cy = Double((p2.y - rect.minY) * scale)
            let det = (by - cy) * (ax - cx) + (cx - bx) * (ay - cy)
            guard abs(det) > 1e-12 else { continue }
            let x0 = max(0, Int(floor(min(ax, bx, cx)))), x1 = min(width - 1, Int(ceil(max(ax, bx, cx))))
            let y0 = max(0, Int(floor(min(ay, by, cy)))), y1 = min(height - 1, Int(ceil(max(ay, by, cy))))
            guard x0 <= x1, y0 <= y1 else { continue }
            let v = corners[ti]
            let lo = signed ? -limit : 0
            let span = signed ? 2 * limit : limit
            // Barycentric coordinates are linear in the pixel centre, so step them instead of recomputing.
            let inv = 1 / det
            let d0x = (by - cy) * inv, d0y = (cx - bx) * inv
            let d1x = (cy - ay) * inv, d1y = (ax - cx) * inv
            let e0 = (-cx * d0x - cy * d0y), e1 = (-cx * d1x - cy * d1y)
            for y in y0...y1 {
                let py = Double(y) + 0.5
                var l0 = d0x * (Double(x0) + 0.5) + d0y * py + e0
                var l1 = d1x * (Double(x0) + 0.5) + d1y * py + e1
                var row = out + (y * width + x0) * 4
                for _ in x0...x1 {
                    let l2 = 1 - l0 - l1
                    if l0 >= eps, l1 >= eps, l2 >= eps {
                        let value = l0 * v.x + l1 * v.y + l2 * v.z
                        let u = limit > 0 ? (value - lo) / span : 0
                        let c = table[Int(min(1, max(0, u.isNaN ? 0 : u)) * 255 + 0.5)]
                        UnsafeMutableRawPointer(row).storeBytes(of: c, as: UInt32.self)
                    }
                    l0 += d0x; l1 += d1x
                    row += 4
                }
            }
        }
        }
        let data = Data(pixels) as CFData
        guard let provider = CGDataProvider(data: data),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true,
                                  intent: .defaultIntent) else { return nil }
        return Output(image: image, rect: rect)
    }
}
#endif
