import CoreImage
import FlutterMacOS
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Il soggetto di un'immagine staccato dallo sfondo, per le copertine in
/// rilievo (vedi lib/services/subject_lift.dart): la persona di una foto
/// d'artista esce dalla macchia, lo sfondo resta dentro.
///
/// E' la stessa funzione di "solleva il soggetto" delle Foto, con Vision
/// (VNGenerateForegroundInstanceMaskRequest, da iOS 17 e macOS 14), sul
/// chip neurale. Torna un PNG grande quanto l'immagine, trasparente fuori
/// dal soggetto, o niente se un soggetto non c'e' o non serve: troppo
/// piccolo per vedersi, o grande quasi quanto tutta l'immagine (una
/// copertina grafica, una texture).
enum SubjectLifter {
  /// Il lato piu' lungo con cui si lavora: basta per una copertina grande
  /// sullo schermo, e tiene il calcolo e il file piccoli.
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
      // Meno di un ventesimo: non si vedrebbe. Piu' di quattro quinti:
      // non e' un soggetto, e' tutta l'immagine.
      guard coverage > 0.05, coverage < 0.8 else { return nil }
      let masked = try observation.generateMaskedImage(
        ofInstances: instances, from: handler, croppedToInstancesExtent: false)
      return png(CIImage(cvPixelBuffer: masked))
    } catch {
      return nil
    }
  }

  /// Quanta parte dell'immagine e' soggetto, 0-1, contando un pixel ogni
  /// quattro per lato.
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
