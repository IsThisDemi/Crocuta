import CoreImage
import FlutterMacOS
import ImageIO
import UniformTypeIdentifiers
import Vision

/// The subject of an image cut out from the background, for the raised
/// covers (see lib/services/subject_lift.dart): the person in an
/// artist photo comes out of the blot, the background stays inside.
///
/// It's the same function as Photos' "lift subject", with Vision
/// (VNGenerateForegroundInstanceMaskRequest, from iOS 17 and macOS 14), on the
/// neural engine. It returns a PNG as large as the image, transparent outside
/// the subject, or nothing if there's no subject or it isn't needed: too
/// small to be seen, or nearly as large as the whole image (a
/// graphic cover, a texture).
enum SubjectLifter {
  /// The longest side to work at: enough for a big cover
  /// on screen, and keeps the computation and the file small.
  static let maxSide = 1024

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "crocuta/subject",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "lift",
        let bytes = call.arguments as? FlutterStandardTypedData
      else {
        result(FlutterMethodNotImplemented)
        return
      }
      DispatchQueue.global(qos: .utility).async {
        let png = lift(bytes.data)
        DispatchQueue.main.async {
          result(png.map { FlutterStandardTypedData(bytes: $0) })
        }
      }
    }
  }

  static func lift(_ data: Data) -> Data? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
      let image = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceThumbnailMaxPixelSize: maxSide,
          kCGImageSourceCreateThumbnailWithTransform: true,
        ] as CFDictionary)
    else { return nil }

    let request = VNGenerateForegroundInstanceMaskRequest()
    let handler = VNImageRequestHandler(cgImage: image, options: [:])
    do {
      try handler.perform([request])
      guard let observation = request.results?.first,
        !observation.allInstances.isEmpty
      else { return nil }
      let instances = observation.allInstances
      let mask = try observation.generateScaledMaskForImage(
        forInstances: instances, from: handler)
      let coverage = Self.coverage(mask)
      // Less than a twentieth: it wouldn't be visible. More than four fifths:
      // it's not a subject, it's the whole image.
      guard coverage > 0.05, coverage < 0.8 else { return nil }
      let masked = try observation.generateMaskedImage(
        ofInstances: instances, from: handler, croppedToInstancesExtent: false)
      return png(CIImage(cvPixelBuffer: masked))
    } catch {
      return nil
    }
  }

  /// How much of the image is subject, 0-1, counting one pixel in
  /// four per side.
  static func coverage(_ mask: CVPixelBuffer) -> Double {
    CVPixelBufferLockBaseAddress(mask, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(mask) else { return 0 }
    let width = CVPixelBufferGetWidth(mask)
    let height = CVPixelBufferGetHeight(mask)
    let row = CVPixelBufferGetBytesPerRow(mask)
    var sum = 0.0
    var count = 0
    for y in stride(from: 0, to: height, by: 4) {
      let line = base.advanced(by: y * row).assumingMemoryBound(to: Float32.self)
      for x in stride(from: 0, to: width, by: 4) {
        sum += Double(line[x])
        count += 1
      }
    }
    return count == 0 ? 0 : sum / Double(count)
  }

  static func png(_ image: CIImage) -> Data? {
    let context = CIContext()
    guard let cg = context.createCGImage(image, from: image.extent) else {
      return nil
    }
    let out = NSMutableData()
    guard
      let dest = CGImageDestinationCreateWithData(
        out as CFMutableData, UTType.png.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(dest, cg, nil)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return out as Data
  }
}
