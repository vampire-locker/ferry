import CLibWebP
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Offline WebP encoder backed by statically linked `libwebp` + `libwebpmux` + `libsharpyuv`.
/// Preserves ICC color profiles and embeds optional filtered EXIF payloads cleanly into RIFF chunks.
enum WebPEncoder {
  static func encode(
    image: CGImage,
    quality: Float,
    exifProperties: [CFString: Any]?
  ) throws -> Data {
    let width = image.width
    let height = image.height
    guard width > 0, height > 0 else {
      throw EngineFailure(L10n.text("图片尺寸无效，无法编码为 WebP。"))
    }
    // WebP format maximum dimension is 16383 x 16383.
    guard width <= 16383, height <= 16383 else {
      throw EngineFailure(L10n.text("图片尺寸超出 WebP 格式上限（16383 px），请开启长边缩放或改用 JPG / AVIF。"))
    }

    let hasAlpha = Self.imageHasAlpha(image)
    let renderSpace = Self.rgbColorSpace(for: image)
    let iccData = renderSpace.copyICCData() as Data?

    let bytesPerRow = width * 4
    var rgba = [UInt8](repeating: 0, count: bytesPerRow * height)
    let bitmapInfo: UInt32 =
      hasAlpha
      ? (CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)
      : (CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue)

    let drawn: Bool = rgba.withUnsafeMutableBytes { buf in
      guard let base = buf.baseAddress,
        let context = CGContext(
          data: base,
          width: width,
          height: height,
          bitsPerComponent: 8,
          bytesPerRow: bytesPerRow,
          space: renderSpace,
          bitmapInfo: bitmapInfo)
      else { return false }
      context.interpolationQuality = .high
      context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    guard drawn else {
      throw EngineFailure(L10n.text("无法读取图片像素数据以编码为 WebP。"))
    }

    if hasAlpha {
      // CGContext produces premultiplied alpha; WebPPictureImportRGBA expects straight alpha.
      Self.unpremultiplyRGBA(&rgba)
    }

    var config = WebPConfig()
    let clampedQuality = min(max(quality, 1), 100)
    guard WebPConfigPreset(&config, WEBP_PRESET_PHOTO, clampedQuality) != 0 else {
      throw EngineFailure(L10n.text("初始化 WebP 编码器失败。"))
    }
    config.method = 4
    config.use_sharp_yuv = 1
    config.thread_level = 1
    guard WebPValidateConfig(&config) != 0 else {
      throw EngineFailure(L10n.text("WebP 编码参数无效。"))
    }

    var picture = WebPPicture()
    guard WebPPictureInit(&picture) != 0 else {
      throw EngineFailure(L10n.text("初始化 WebP 图像缓冲区失败。"))
    }
    defer { WebPPictureFree(&picture) }
    picture.use_argb = 1
    picture.width = Int32(width)
    picture.height = Int32(height)

    var writer = WebPMemoryWriter()
    WebPMemoryWriterInit(&writer)
    defer { WebPMemoryWriterClear(&writer) }

    let imported: Int32 = rgba.withUnsafeBufferPointer { buf in
      guard let base = buf.baseAddress else { return 0 }
      if hasAlpha {
        return WebPPictureImportRGBA(&picture, base, Int32(bytesPerRow))
      } else {
        return WebPPictureImportRGBX(&picture, base, Int32(bytesPerRow))
      }
    }
    guard imported != 0 else {
      throw EngineFailure(L10n.text("导入 WebP 像素缓冲区失败。"))
    }

    let encoded: Int32 = withUnsafeMutablePointer(to: &writer) { writerPtr in
      picture.writer = WebPMemoryWrite
      picture.custom_ptr = UnsafeMutableRawPointer(writerPtr)
      return WebPEncode(&config, &picture)
    }
    guard encoded != 0, let rawBytes = writer.mem, writer.size > 0 else {
      throw EngineFailure(L10n.text("WebP 编码失败（错误码 \(picture.error_code.rawValue)）。"))
    }

    let encodedData = Data(bytes: rawBytes, count: writer.size)
    let exifPayload = exifProperties.flatMap { Self.serializeExifTIFFPayload(from: $0) }
    let hasICC = (iccData?.isEmpty == false)
    let hasExif = (exifPayload?.isEmpty == false)
    guard hasICC || hasExif else {
      return encodedData
    }

    return try Self.muxMetadata(webpData: encodedData, iccData: iccData, exifData: exifPayload)
  }

  /// Uses ImageIO to serialize a sanitized metadata dictionary into a standard TIFF/EXIF blob
  /// via a 1x1 in-memory JPEG, then extracts the APP1 Exif TIFF payload for the WebP `EXIF` chunk.
  static func serializeExifTIFFPayload(from properties: [CFString: Any]) -> Data? {
    let hasExifLike =
      properties[kCGImagePropertyExifDictionary] != nil
      || properties[kCGImagePropertyTIFFDictionary] != nil
      || properties[kCGImagePropertyGPSDictionary] != nil
      || properties[kCGImagePropertyExifAuxDictionary] != nil
    guard hasExifLike else { return nil }

    let cs = CGColorSpaceCreateDeviceRGB()
    guard
      let ctx = CGContext(
        data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: cs,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
      let pixel = ctx.makeImage()
    else { return nil }

    let jpeg = NSMutableData()
    guard
      let dest = CGImageDestinationCreateWithData(jpeg, UTType.jpeg.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(dest, pixel, properties as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { return nil }

    let data = jpeg as Data
    return extractExifTIFFFromJPEG(data)
  }

  /// Parses JPEG APP1 (`0xFF 0xE1`) segments to find `"Exif\0\0"` and returns the raw TIFF payload
  /// starting at `"II*\0"` or `"MM\0*"` (the standard format expected by WebP RIFF `EXIF` chunks).
  static func extractExifTIFFFromJPEG(_ jpeg: Data) -> Data? {
    let bytes = [UInt8](jpeg)
    guard bytes.count >= 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else { return nil }
    var index = 2
    let header: [UInt8] = [0x45, 0x78, 0x69, 0x66, 0x00, 0x00]  // "Exif\0\0"
    while index + 4 <= bytes.count {
      guard bytes[index] == 0xFF else { break }
      while index < bytes.count && bytes[index] == 0xFF { index += 1 }
      guard index < bytes.count else { break }
      let marker = bytes[index]
      index += 1
      if marker == 0xD9 || marker == 0xDA { break }  // EOI or SOS
      if marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7) { continue }
      guard index + 2 <= bytes.count else { break }
      let segLen = (Int(bytes[index]) << 8) | Int(bytes[index + 1])
      guard segLen >= 2, index + segLen <= bytes.count else { break }
      let payloadStart = index + 2
      let payloadEnd = index + segLen
      if marker == 0xE1, payloadEnd - payloadStart > header.count {
        if Array(bytes[payloadStart..<(payloadStart + header.count)]) == header {
          let tiffStart = payloadStart + header.count
          if tiffStart < payloadEnd {
            return Data(bytes[tiffStart..<payloadEnd])
          }
        }
      }
      index = payloadEnd
    }
    return nil
  }

  private static func muxMetadata(webpData: Data, iccData: Data?, exifData: Data?) throws -> Data {
    return try webpData.withUnsafeBytes { webpBuf -> Data in
      guard let webpBase = webpBuf.bindMemory(to: UInt8.self).baseAddress else {
        throw EngineFailure(L10n.text("封装 WebP 元数据失败。"))
      }
      var input = WebPData(bytes: webpBase, size: webpData.count)
      guard let mux = WebPMuxCreate(&input, 1) else {
        throw EngineFailure(L10n.text("初始化 WebP 元数据封装器失败。"))
      }
      defer { WebPMuxDelete(mux) }

      if let iccData, !iccData.isEmpty {
        let err = iccData.withUnsafeBytes { buf -> WebPMuxError in
          guard let base = buf.bindMemory(to: UInt8.self).baseAddress else {
            return WEBP_MUX_BAD_DATA
          }
          var chunk = WebPData(bytes: base, size: iccData.count)
          return WebPMuxSetChunk(mux, "ICCP", &chunk, 1)
        }
        guard err == WEBP_MUX_OK else {
          throw EngineFailure(L10n.text("写入 WebP 色彩配置失败。"))
        }
      }

      if let exifData, !exifData.isEmpty {
        let err = exifData.withUnsafeBytes { buf -> WebPMuxError in
          guard let base = buf.bindMemory(to: UInt8.self).baseAddress else {
            return WEBP_MUX_BAD_DATA
          }
          var chunk = WebPData(bytes: base, size: exifData.count)
          return WebPMuxSetChunk(mux, "EXIF", &chunk, 1)
        }
        guard err == WEBP_MUX_OK else {
          throw EngineFailure(L10n.text("写入 WebP EXIF 元数据失败。"))
        }
      }

      var assembled = WebPData()
      WebPDataInit(&assembled)
      defer { WebPDataClear(&assembled) }
      guard WebPMuxAssemble(mux, &assembled) == WEBP_MUX_OK,
        let outPtr = assembled.bytes, assembled.size > 0
      else {
        throw EngineFailure(L10n.text("生成最终 WebP 文件失败。"))
      }
      return Data(bytes: outPtr, count: assembled.size)
    }
  }

  private static func imageHasAlpha(_ image: CGImage) -> Bool {
    switch image.alphaInfo {
    case .first, .last, .premultipliedFirst, .premultipliedLast, .alphaOnly:
      return true
    case .none, .noneSkipFirst, .noneSkipLast:
      return false
    @unknown default:
      return false
    }
  }

  private static func rgbColorSpace(for image: CGImage) -> CGColorSpace {
    if let space = image.colorSpace, space.model == .rgb {
      return space
    }
    return CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
  }

  private static func unpremultiplyRGBA(_ pixels: inout [UInt8]) {
    var i = 0
    while i + 3 < pixels.count {
      let a = Int(pixels[i + 3])
      if a > 0 && a < 255 {
        pixels[i] = UInt8(min(255, (Int(pixels[i]) * 255 + a / 2) / a))
        pixels[i + 1] = UInt8(min(255, (Int(pixels[i + 1]) * 255 + a / 2) / a))
        pixels[i + 2] = UInt8(min(255, (Int(pixels[i + 2]) * 255 + a / 2) / a))
      }
      i += 4
    }
  }
}
