import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A layered Photoshop document in the size of an App Store asset. Pixelmator,
/// Photoshop, Affinity and Procreate all open it with its layers and guides.
nonisolated public enum AssetTemplate {
    public static func fileName(for kind: StoreAssetKind, landscape: Bool = false) -> String {
        let size = size(for: kind, landscape: landscape)
        let title = kind.title.replacing("″", with: "")
        return "\(title) \(size.width)x\(size.height).psd"
    }

    public static func size(for kind: StoreAssetKind, landscape: Bool) -> PixelSize {
        landscape && kind.canRotate ? kind.templateSize.flipped : kind.templateSize
    }

    private struct Layer {
        let name: String
        let x, y: Int
        let size: PixelSize
        let color: (UInt8, UInt8, UInt8)
        let opacity: UInt8
    }

    public static func photoshopData(for kind: StoreAssetKind, landscape: Bool = false) -> Data {
        let canvas = size(for: kind, landscape: landscape)
        let background: (UInt8, UInt8, UInt8) = (236, 236, 240)
        var layers = [Layer(name: "Background", x: 0, y: 0, size: canvas, color: background, opacity: 255)]
        if let safe = kind.safeArea {
            layers.append(Layer(name: "Safe area - hide before export", x: safe.x, y: safe.y, size: safe.size, color: (10, 132, 255), opacity: 70))
        }

        var file = Data("8BPS".utf8)
        file.append16(1)
        file.append(Data(count: 6))
        file.append16(3)
        file.append32(canvas.height)
        file.append32(canvas.width)
        file.append16(8)
        file.append16(3) // RGB
        file.append32(0) // No color table.

        var resources = Data()
        if let safe = kind.safeArea {
            var guides = Data()
            guides.append32(1)
            guides.append32(576)
            guides.append32(576)
            guides.append32(4)
            let lines: [(Int, UInt8)] = [(safe.x, 0), (safe.x + safe.size.width, 0), (safe.y, 1), (safe.y + safe.size.height, 1)]
            for (position, direction) in lines {
                guides.append32(position * 32)
                guides.append(direction)
            }
            resources.append(Data("8BIM".utf8))
            resources.append16(1032)
            resources.append16(0)
            resources.append32(guides.count)
            resources.append(guides)
            if guides.count % 2 == 1 { resources.append(0) }
        }
        file.append32(resources.count)
        file.append(resources)

        var records = Data()
        var pixels = Data()
        for layer in layers {
            let channels: [(id: Int, value: UInt8)] = [(-1, 255), (0, layer.color.0), (1, layer.color.1), (2, layer.color.2)]
            records.append32(layer.y)
            records.append32(layer.x)
            records.append32(layer.y + layer.size.height)
            records.append32(layer.x + layer.size.width)
            records.append16(channels.count)
            for channel in channels {
                let row = packedRow(channel.value, width: layer.size.width)
                var data = Data()
                data.append16(1) // PackBits
                for _ in 0..<layer.size.height { data.append16(row.count) }
                for _ in 0..<layer.size.height { data.append(row) }
                records.append16(channel.id)
                records.append32(data.count)
                pixels.append(data)
            }
            records.append(Data("8BIMnorm".utf8))
            records.append(contentsOf: [layer.opacity, 0, 0, 0])
            var name = Data([UInt8(layer.name.utf8.count)]) + Data(layer.name.utf8)
            while name.count % 4 != 0 { name.append(0) }
            records.append32(8 + name.count)
            records.append32(0) // No mask.
            records.append32(0) // No blending ranges.
            records.append(name)
        }
        var info = Data()
        info.append16(layers.count)
        info.append(records)
        info.append(pixels)
        if info.count % 2 == 1 { info.append(0) }
        file.append32(info.count + 8)
        file.append32(info.count)
        file.append(info)
        file.append32(0) // No global mask.

        // The flattened picture, for apps that don't read layers.
        file.append16(1)
        var counts = Data()
        var rows = Data()
        let alpha = layers.count > 1 ? Double(layers[1].opacity) / 255 : 0
        for channel in 0..<3 {
            func value(_ color: (UInt8, UInt8, UInt8)) -> UInt8 { [color.0, color.1, color.2][channel] }
            let plain = packedRow(value(background), width: canvas.width)
            var marked = plain
            if let safe = kind.safeArea {
                let mixed = UInt8((Double(value(layers[1].color)) * alpha + Double(value(background)) * (1 - alpha)).rounded())
                marked = packedRow(value(background), width: safe.x)
                    + packedRow(mixed, width: safe.size.width)
                    + packedRow(value(background), width: canvas.width - safe.x - safe.size.width)
            }
            for y in 0..<canvas.height {
                let inside = kind.safeArea.map { y >= $0.y && y < $0.y + $0.size.height } ?? false
                let row = inside ? marked : plain
                counts.append16(row.count)
                rows.append(row)
            }
        }
        file.append(counts)
        file.append(rows)
        return file
    }

    private static func packedRow(_ value: UInt8, width: Int) -> Data {
        var row = Data()
        var remaining = width
        while remaining > 0 {
            let run = min(remaining, 128)
            row.append(contentsOf: run == 1 ? [0, value] : [UInt8(257 - run), value])
            remaining -= run
        }
        return row
    }
}

nonisolated private extension Data {
    mutating func append16(_ value: Int) {
        let bits = UInt16(truncatingIfNeeded: value)
        append(contentsOf: [UInt8(bits >> 8), UInt8(bits & 0xff)])
    }

    mutating func append32(_ value: Int) {
        append16(value >> 16)
        append16(value)
    }
}

/// An image the user picked, checked against what App Store Connect accepts.
nonisolated public struct AssetUploadFile: Sendable, Identifiable {
    public let id = UUID()
    public let fileName: String
    public let kind: StoreAssetKind?
    public let size: PixelSize
    public let contents: Data
    /// The file had see-through pixels, which are white in `contents`.
    public let filledTransparency: Bool

    public var title: String { kind?.title ?? "Screenshot for a smaller display" }
    public var isScreenshot: Bool { kind?.isScreenshot ?? true }

    public struct Rejection: LocalizedError, Sendable {
        public let errorDescription: String?
    }

    public init(fileName: String, contents: Data) throws {
        func reject(_ reason: String) -> Rejection { Rejection(errorDescription: "\(fileName): \(reason)") }
        guard let source = CGImageSourceCreateWithData(contents as CFData, nil),
              let identifier = CGImageSourceGetType(source) as String?,
              let type = UTType(identifier),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw reject("This file is not an image.")
        }
        let isPNG = type.conforms(to: .png)
        guard isPNG || type.conforms(to: .jpeg) else {
            throw reject("App Store Connect takes PNG or JPEG. Export the image from your editor first.")
        }
        let size = PixelSize(image.width, image.height)
        // Creative kinds first: none of their sizes is also a screenshot size.
        let kinds: [StoreAssetKind] = [.universal, .header, .search, .iPhone, .iPhoneDuoOuter, .iPhoneDuoInner, .iPad, .mac, .appleTV, .visionPro]
        let kind = kinds.first { $0.accepts(size) }
        guard kind != nil || StoreAssetKind.smallerScreenshotSizes.contains(size) else {
            throw reject("\(size.width) × \(size.height) pixels is not a size the App Store accepts.")
        }
        if let kind, !kind.allowsJPEG, !isPNG {
            throw reject("\(kind.title) must be a PNG.")
        }

        var data = contents
        var filledTransparency = false
        if ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) {
            guard let flattened = Self.withoutAlpha(image) else {
                throw reject("The transparency could not be removed. Export the image without an alpha channel.")
            }
            (data, filledTransparency) = flattened
        }
        self.filledTransparency = filledTransparency
        self.fileName = fileName
        self.kind = kind
        self.size = size
        self.contents = data
    }

    /// The App Store takes no alpha channel, so the image is saved again without one,
    /// on white wherever it was see-through.
    static func withoutAlpha(_ image: CGImage) -> (Data, hadTransparency: Bool)? {
        let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: bounds)
        guard let memory = context.data else { return nil }
        let bytes = memory.bindMemory(to: UInt8.self, capacity: context.bytesPerRow * image.height)
        var hadTransparency = false
        scan: for y in 0..<image.height {
            let row = y * context.bytesPerRow
            for x in 0..<image.width where bytes[row + x * 4 + 3] != 255 {
                hadTransparency = true
                break scan
            }
        }
        guard let flat = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        flat.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        flat.fill(bounds)
        flat.draw(image, in: bounds)
        let output = NSMutableData()
        guard let result = flat.makeImage(),
              let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, result, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return (output as Data, hadTransparency)
    }
}
