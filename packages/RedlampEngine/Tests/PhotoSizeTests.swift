import Foundation
import Metal
import RedlampEngineAPI
import RedlampKernels
import RedlampServices
import simd
import Testing
@testable import RedlampEngine

/// Photos larger than the GPU's textures (#573), for which Metal ends the process rather than fail.
@Suite(.enabled(if: MTLCreateSystemDefaultDevice() != nil))
struct PhotoSizeTests {
    private func photo(width: Int, height: Int) -> DecodedImage {
        DecodedImage(
            width: width, height: height, layout: .linearRGB, samples: [UInt16](
                repeating: 0,
                count: width * height * 3,
            ),
            blackLevels: [0, 0, 0], whiteLevel: 1, asShotMultipliers: SIMD3(1, 1, 1),
            cameraToSRGB: [1, 0, 0, 0, 1, 0, 0, 0, 1], xyzToCamera: nil, orientation: 0, baselineExposure: 0,
            info: ImageInfo(
                url: URL(fileURLWithPath: "/panorama.dng"), pixelSize: PixelSize(width: width, height: height),
                isRaw: true, sensorDescription: "synthetic",
            ),
        )
    }

    @Test func `a photo wider or taller than a texture can be is refused, saying so`() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let builder = try SessionBuilder(
            device: device, queue: #require(device.makeCommandQueue()), kernels: KernelLibrary(device: device),
        )
        let side = SessionBuilder.longestSide(on: device) + 1
        for (width, height) in [(side, 16), (16, side)] {
            let photo = photo(width: width, height: height)
            let error = #expect(throws: EngineError.self) { try builder.build(photo) }
            #expect(error?.localizedDescription.contains("\(width) × \(height)") == true)
            #expect(throws: EngineError.self) { try builder.demosaic(photo) }
        }
    }
}
