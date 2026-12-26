import CoreImage
import MetalKit
import SwiftUI

/// Holds the latest preview frame and draws it into an MTKView (aspect-fit).
final class PreviewRenderer: NSObject, MTKViewDelegate {
    let device: MTLDevice
    private let context: CIContext
    private let queue: MTLCommandQueue
    private let lock = NSLock()
    private var latest: CIImage?

    init(device: MTLDevice, context: CIContext) {
        self.device = device
        self.context = context
        queue = device.makeCommandQueue()!
    }

    func show(_ image: CIImage) {
        lock.lock(); latest = image; lock.unlock()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        lock.lock(); let image = latest; lock.unlock()
        guard let image, let drawable = view.currentDrawable, let buffer = queue.makeCommandBuffer() else { return }
        let size = view.drawableSize
        let scale = min(size.width / image.extent.width, size.height / image.extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let placed = scaled.transformed(by: CGAffineTransform(translationX: (size.width - scaled.extent.width) / 2 - scaled.extent.minX,
                                                              y: (size.height - scaled.extent.height) / 2 - scaled.extent.minY))
        let dest = CIRenderDestination(width: Int(size.width), height: Int(size.height),
                                       pixelFormat: view.colorPixelFormat, commandBuffer: buffer,
                                       mtlTextureProvider: { drawable.texture })
        dest.colorSpace = nil // raw values, same as the recording
        _ = try? context.startTask(toClear: dest)
        _ = try? context.startTask(toRender: placed, to: dest)
        buffer.present(drawable)
        buffer.commit()
    }
}

struct CameraPreview: UIViewRepresentable {
    let renderer: PreviewRenderer

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: renderer.device)
        view.framebufferOnly = false
        view.colorPixelFormat = .bgra8Unorm
        view.preferredFramesPerSecond = 30
        view.backgroundColor = .black
        view.delegate = renderer
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {}
}
