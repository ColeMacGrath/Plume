import Metal
import MetalKit
import simd

/// Why the game can't be drawn.
enum FlockFailure: Error {
    /// The device has no graphics processor that Metal can use.
    case noDevice
    /// The shaders are missing or were refused.
    case noShaders
}

/// Draws the scene in two passes: the shadows from above, and then the picture.
///
/// There are no pictures or models. Solids and digits are worked out once when the game opens. Up to three frames are in
/// flight, each with its own small buffer. A shared event says when the GPU is done with one, so nothing here ever waits.
final class FlockRenderer: NSObject, MTKViewDelegate {
    /// What stays the same for a whole frame. `Flock.metal` reads the same rows.
    private struct Scene {
        var matrix: simd_float4x4
        var eye: SIMD4<Float>
        var sun: SIMD4<Float>
        var look: SIMD4<Float>
    }

    /// The triangles of one solid on the GPU.
    private struct Model {
        let corners: any MTLBuffer
        let indices: any MTLBuffer
        let count: Int
    }

    /// Several copies of one solid in one buffer.
    private struct Batch {
        let solid: FlockSolid
        let items: any MTLBuffer
        let offset: Int
        let count: Int
        var isSliding = false
    }

    /// The bytes for everything that moves in one frame, more than a full path needs.
    private static let room = 96 * 1_024

    /// The device that owns every resource of the game.
    let device: any MTLDevice
    /// The layout of the current window.
    var field = FlockField(size: .zero, safe: .zero)
    /// Whether to light the scene for a dark appearance.
    var isDark = false
    /// Whether edges are stronger and the ground is plainer, for Increase Contrast.
    var isContrasty = false
    /// Whether to leave out splashes, hopping and flashes, for Reduce Motion.
    var isCalm = false

    private let queue: any MTLCommandQueue
    private let shadowState: any MTLRenderPipelineState
    private let solidState: any MTLRenderPipelineState
    private let numberState: any MTLRenderPipelineState
    private let glowState: any MTLRenderPipelineState
    private let writesDepth: any MTLDepthStencilState
    private let readsDepth: any MTLDepthStencilState
    private let models: [Model]
    private let scenery: [Batch]
    private let digits: any MTLTexture
    private let shadow: any MTLTexture
    private let buffers: [any MTLBuffer]
    private let done: any MTLSharedEvent
    private let model: GameModel
    private var smooth: (any MTLTexture)?
    private var depth: (any MTLTexture)?
    private var count: UInt64 = 0
    private var frame = FlockFrame()

    /// Prepares the shaders, solids and digits.
    ///
    /// This takes a moment the first time.
    ///
    /// - Parameter model: The game to draw.
    /// - Throws: ``FlockFailure`` if Metal or the shaders aren't available.
    init(model: GameModel) async throws(FlockFailure) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
            let done = device.makeSharedEvent(), let digits = FlockDigits.texture(on: device),
            let shadow = Self.texture(
                .depth16Unorm, CGSize(width: 512, height: 1_536), on: device, usage: [.renderTarget, .shaderRead])
        else { throw .noDevice }
        buffers = (0..<3).compactMap { _ in device.makeBuffer(length: Self.room, options: .storageModeShared) }
        models = FlockSolid.allCases.compactMap { Self.upload($0.mesh, to: device) }
        scenery = [(FlockScenery.fixed, false), (FlockScenery.sliding, true)].flatMap { parts, isSliding in
            parts.compactMap { solid, items in
                Self.buffer(items, on: device).map {
                    Batch(solid: solid, items: $0, offset: 0, count: items.count, isSliding: isSliding)
                }
            }
        }
        let less = MTLDepthStencilDescriptor()
        less.depthCompareFunction = .less
        less.isDepthWriteEnabled = true
        let reading = MTLDepthStencilDescriptor()
        reading.depthCompareFunction = .lessEqual
        guard buffers.count == 3, models.count == FlockSolid.allCases.count, scenery.count == 5,
            let writesDepth = device.makeDepthStencilState(descriptor: less),
            let readsDepth = device.makeDepthStencilState(descriptor: reading)
        else { throw .noDevice }
        guard let library = device.makeDefaultLibrary() else { throw .noShaders }
        do {
            shadowState = try await device.makeRenderPipelineState(descriptor: Self.shadowPipeline(library))
            solidState = try await device.makeRenderPipelineState(descriptor: Self.pipeline("flockSolid", library))
            numberState = try await device.makeRenderPipelineState(
                descriptor: Self.pipeline("flockNumber", library, isBlended: true))
            glowState = try await device.makeRenderPipelineState(
                descriptor: Self.pipeline("flockGlow", library, isBlended: true))
        } catch {
            throw .noShaders
        }
        self.device = device
        self.queue = queue
        self.done = done
        self.digits = digits
        self.shadow = shadow
        self.writesDepth = writesDepth
        self.readsDepth = readsDepth
        self.model = model
        super.init()
    }

    // MARK: Preparing

    private nonisolated static func pipeline(
        _ name: String, _ library: any MTLLibrary, isBlended: Bool = false
    ) -> sending MTLRenderPipelineDescriptor {
        let result = MTLRenderPipelineDescriptor()
        result.label = name
        result.vertexFunction = library.makeFunction(name: name + "Vertex")
        result.fragmentFunction = library.makeFunction(name: name + "Fragment")
        result.rasterSampleCount = 4
        result.depthAttachmentPixelFormat = .depth16Unorm
        let color = result.colorAttachments[0]
        color?.pixelFormat = .bgra8Unorm
        // Colors are already multiplied by their opacity.
        color?.isBlendingEnabled = isBlended
        color?.sourceRGBBlendFactor = .one
        color?.sourceAlphaBlendFactor = .one
        color?.destinationRGBBlendFactor = .oneMinusSourceAlpha
        color?.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        return result
    }

    private nonisolated static func shadowPipeline(_ library: any MTLLibrary) -> sending MTLRenderPipelineDescriptor {
        let result = MTLRenderPipelineDescriptor()
        result.label = "flockShadow"
        result.vertexFunction = library.makeFunction(name: "flockShadowVertex")
        result.depthAttachmentPixelFormat = .depth16Unorm
        return result
    }

    private static func buffer<Row>(_ rows: [Row], on device: any MTLDevice) -> (any MTLBuffer)? {
        rows.withUnsafeBytes { bytes in
            guard let start = bytes.baseAddress else { return nil }
            return unsafe device.makeBuffer(bytes: start, length: bytes.count, options: .storageModeShared)
        }
    }

    private static func upload(_ mesh: FlockMesh, to device: any MTLDevice) -> Model? {
        guard let corners = buffer(mesh.corners, on: device), let indices = buffer(mesh.indices, on: device) else {
            return nil
        }
        return Model(corners: corners, indices: indices, count: mesh.indices.count)
    }

    private static func texture(
        _ format: MTLPixelFormat, _ size: CGSize, on device: any MTLDevice, samples: Int = 1, usage: MTLTextureUsage
    ) -> (any MTLTexture)? {
        let layout = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: Int(size.width), height: Int(size.height), mipmapped: false)
        layout.usage = usage
        layout.storageMode = .private
        if samples > 1 {
            layout.textureType = .type2DMultisample
            layout.sampleCount = samples
            // These exist only while a frame is drawn, inside the GPU. The simulator has no such memory.
            #if !targetEnvironment(simulator)
                layout.storageMode = .memoryless
            #endif
        }
        return device.makeTexture(descriptor: layout)
    }

    // MARK: Drawing

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        model.advance(to: CACurrentMediaTime())
        // The oldest of the three buffers is free once the GPU finished the frame that used it. If not, skip this one.
        guard done.signaledValue + UInt64(buffers.count) > count, prepareTargets(for: view.drawableSize),
            let commands = queue.makeCommandBuffer()
        else { return }
        frame.draw(model.game, isPlaying: model.isPlaying, isCalm: isCalm)
        let buffer = buffers[Int(count % UInt64(buffers.count))]
        var end = 0
        var batches = scenery
        for solid in FlockSolid.allCases {
            if let batch = write(frame.solids[solid.rawValue], of: solid, to: buffer, at: &end) {
                batches.append(batch)
            }
        }
        let numbers = write(frame.numbers, of: .drop, to: buffer, at: &end)
        let shots = write(frame.shots, of: .drop, to: buffer, at: &end)
        var scene = scene

        guard drawShadows(batches, &scene, with: commands), let picture = view.currentDrawable,
            drawPicture(batches, numbers: numbers, shots: shots, &scene, on: picture.texture, with: commands)
        else { return }
        count += 1
        commands.encodeSignalEvent(done, value: count)
        commands.present(picture)
        commands.commit()
    }

    private var scene: Scene {
        // Low enough for long shadows that fall away from the person, to the right.
        let sun = normalize(SIMD3<Float>(-0.52, 1, -0.42))
        return Scene(
            matrix: field.camera.matrix, eye: SIMD4(field.camera.eye, isCalm ? 0 : model.game.time),
            sun: SIMD4(sun, isDark ? 1 : 0), look: SIMD4(model.game.travel, isContrasty ? 1 : 0, 0, 0))
    }

    /// Makes the two temporary textures fit the picture.
    private func prepareTargets(for size: CGSize) -> Bool {
        guard size.width >= 1, size.height >= 1 else { return false }
        if let smooth, smooth.width == Int(size.width), smooth.height == Int(size.height) { return depth != nil }
        smooth = Self.texture(.bgra8Unorm, size, on: device, samples: 4, usage: .renderTarget)
        depth = Self.texture(.depth16Unorm, size, on: device, samples: 4, usage: .renderTarget)
        return smooth != nil && depth != nil
    }

    /// Copies one kind of instance behind the last one.
    ///
    /// Leaves it out if there is no space.
    private func write(
        _ items: [FlockInstance], of solid: FlockSolid, to buffer: any MTLBuffer, at end: inout Int
    ) -> Batch? {
        let length = items.count * MemoryLayout<FlockInstance>.stride
        guard length > 0, end + length <= buffer.length else { return nil }
        let offset = end
        items.withUnsafeBytes { bytes in
            guard let start = bytes.baseAddress else { return }
            unsafe buffer.contents().advanced(by: offset).copyMemory(from: start, byteCount: length)
        }
        // The simulator needs offsets in steps of 256 bytes.
        end = (offset + length + 255) & ~255
        return Batch(solid: solid, items: buffer, offset: offset, count: items.count)
    }

    private func drawShadows(_ batches: [Batch], _ scene: inout Scene, with commands: any MTLCommandBuffer) -> Bool {
        let pass = MTLRenderPassDescriptor()
        pass.depthAttachment.texture = shadow
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return false }
        encoder.setRenderPipelineState(shadowState)
        encoder.setDepthStencilState(writesDepth)
        unsafe encoder.setVertexBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0)
        for batch in batches where batch.solid.throwsShadow { draw(batch, with: encoder) }
        encoder.endEncoding()
        return true
    }

    private func drawPicture(
        _ batches: [Batch], numbers: Batch?, shots: Batch?, _ scene: inout Scene, on picture: any MTLTexture,
        with commands: any MTLCommandBuffer
    ) -> Bool {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = smooth
        pass.colorAttachments[0].resolveTexture = picture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return false }
        let length = MemoryLayout<Scene>.stride
        encoder.setRenderPipelineState(solidState)
        encoder.setDepthStencilState(writesDepth)
        unsafe encoder.setVertexBytes(&scene, length: length, index: 0)
        unsafe encoder.setFragmentBytes(&scene, length: length, index: 0)
        encoder.setFragmentTexture(shadow, index: 0)
        // The ground covers most of the picture, so it comes last and only fills what is left.
        for batch in batches.reversed() { draw(batch, with: encoder) }
        encoder.setDepthStencilState(readsDepth)
        for (batch, state) in [(shots, glowState), (numbers, numberState)] {
            guard let batch else { continue }
            encoder.setRenderPipelineState(state)
            encoder.setFragmentTexture(digits, index: 0)
            encoder.setVertexBuffer(batch.items, offset: batch.offset, index: 2)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: batch.count)
        }
        encoder.endEncoding()
        return true
    }

    private func draw(_ batch: Batch, with encoder: any MTLRenderCommandEncoder) {
        let model = models[batch.solid.rawValue]
        var shift = batch.isSliding ? -self.model.game.travel : 0
        encoder.setVertexBuffer(model.corners, offset: 0, index: 1)
        encoder.setVertexBuffer(batch.items, offset: batch.offset, index: 2)
        unsafe encoder.setVertexBytes(&shift, length: MemoryLayout<Float>.stride, index: 3)
        encoder.drawIndexedPrimitives(
            type: .triangle, indexCount: model.count, indexType: .uint16, indexBuffer: model.indices,
            indexBufferOffset: 0, instanceCount: batch.count)
    }
}
