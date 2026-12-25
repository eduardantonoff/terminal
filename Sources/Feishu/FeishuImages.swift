import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// One queue and a bounded in-memory cache per authorized account. The
// connector accepts only one attachment transfer at a time.
actor FeishuImages {
    enum Failure: Error { case tooLarge, unsupported }

    private let client: FeishuClient
    private let cache = NSCache<NSString, CGImage>()
    private var loading = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(client: FeishuClient) {
        self.client = client
        cache.totalCostLimit = 36 * 1024 * 1024
    }

    func load(message: String, key: String) async throws -> CGImage {
        let id = "\(message)/\(key)" as NSString
        if let image = cache.object(forKey: id) { return image }
        if loading {
            await withCheckedContinuation { waiters.append($0) }
        }
        loading = true
        defer {
            if waiters.isEmpty { loading = false } else { waiters.removeFirst().resume() }
        }
        try Task.checkCancellation()
        if let image = cache.object(forKey: id) { return image }
        let bytes = try await client.image(message: message, key: key)
        try Task.checkCancellation()
        let image = try Self.thumbnail(bytes)
        cache.setObject(image, forKey: id, cost: image.bytesPerRow * image.height)
        return image
    }

    static func thumbnail(_ data: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let identifier = CGImageSourceGetType(source) as String?,
            [UTType.jpeg, .png, .gif, .webP].contains(where: { $0.identifier == identifier }),
            let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = info[kCGImagePropertyPixelWidth] as? Int,
            let height = info[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0
        else { throw Failure.unsupported }
        guard width <= 40_000_000 / height else { throw Failure.tooLarge }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        // Convert once off the main thread. Inline and expanded views share
        // the same grayscale pixels and retain transparency.
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
            let gray = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2),
            let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: gray, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw Failure.unsupported }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let preview = context.makeImage() else { throw Failure.unsupported }
        return preview
    }
}

struct FeishuInlineImage: View {
    let images: FeishuImages
    let message: String
    let key: String
    let alignment: Alignment
    @State private var image: CGImage?
    @State private var error: String?
    @State private var retry = 0
    @State private var expanded = false
    @State private var requested = false

    var body: some View {
        if #available(macOS 15, *) {
            // Measure all rows, but queue attachments only as they come into view.
            attachment(load: requested)
                .onScrollVisibilityChange(threshold: 0.01) { visible in
                    if visible { requested = true }
                }
        } else {
            attachment(load: true)
        }
    }

    private func attachment(load: Bool) -> some View {
        Group {
            if let image {
                Button {
                    expanded.toggle()
                } label: {
                    let frame = RoundedRectangle(cornerRadius: 13.5, style: .continuous)
                    Image(decorative: image, scale: 1)
                        .resizable().scaledToFit()
                        .clipShape(frame)
                        .overlay(frame.strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
                        .contentShape(frame)
                        .frame(
                            maxWidth: expanded ? .infinity : 346, maxHeight: expanded ? nil : 250, alignment: alignment)
                }.buttonStyle(.plain).accessibilityLabel(expanded ? "Reduce image" : "Expand image")
            } else if let error {
                HStack {
                    Text(error).opacity(0.65)
                    Button("Retry") {
                        self.error = nil; retry += 1
                    }
                }
            } else {
                Text("Loading image…").opacity(0.6).frame(height: 64)
            }
        }
        .task(id: load ? retry : nil) {
            guard load, image == nil else { return }
            do {
                let result = try await images.load(message: message, key: key)
                try Task.checkCancellation()
                image = result
            } catch FeishuImages.Failure.tooLarge {
                self.error = "Image too large"
            } catch {
                if !Task.isCancelled { self.error = "Image unavailable" }
            }
        }
    }
}
