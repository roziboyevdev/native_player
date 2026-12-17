import AVFoundation
import Foundation

/// Reads how long a fragmented MP4 says it is.
///
/// AVFoundation adds the fragments of such a file on top of the duration its
/// `moov` box already states. A stream that carries both — the DASH streams
/// of the large video sites do — is therefore reported twice as long as it
/// is: it plays, and then stands still for its whole length again. The
/// header holds the real figure.
enum MovieHeader {
  /// The header of a streamable file sits at its start and is small.
  private static let probeLength = 64 * 1024

  /// The duration the fragmented MP4 at `url` declares, or nil when the file
  /// is not a fragmented MP4, declares nothing, or cannot be read.
  static func fragmentedDuration(of url: URL, headers: [String: String]) async -> CMTime? {
    guard let data = await start(of: url, headers: headers) else { return nil }
    return fragmentedDuration(in: data)
  }

  /// The same for the first bytes of a file.
  static func fragmentedDuration(in data: Data) -> CMTime? {
    let bytes = [UInt8](data)
    guard let moov = box("moov", in: bytes, within: 0..<bytes.count),
      let mvhd = box("mvhd", in: bytes, within: moov),
      // Only fragmented files have a `mvex` box.
      let mvex = box("mvex", in: bytes, within: moov),
      let version = bytes[safe: mvhd.lowerBound]
    else { return nil }

    let timescale: UInt32?
    let movie: UInt64?
    if version == 1 {
      timescale = u32(bytes, mvhd.lowerBound + 20, within: mvhd)
      movie = u64(bytes, mvhd.lowerBound + 24, within: mvhd)
    } else {
      timescale = u32(bytes, mvhd.lowerBound + 12, within: mvhd)
      // All ones means "unknown".
      movie = u32(bytes, mvhd.lowerBound + 16, within: mvhd)
        .flatMap { $0 == .max ? nil : UInt64($0) }
    }

    // `mehd` states the length of the whole movie, fragments included.
    var whole: UInt64?
    if let mehd = box("mehd", in: bytes, within: mvex) {
      whole =
        bytes[safe: mehd.lowerBound] == 1
        ? u64(bytes, mehd.lowerBound + 4, within: mehd)
        : u32(bytes, mehd.lowerBound + 4, within: mehd).map(UInt64.init)
    }

    guard let timescale, timescale > 0,
      let duration = [whole, movie].compactMap({ $0 }).first(where: { $0 > 0 }),
      duration <= UInt64(Int64.max)
    else { return nil }
    return CMTime(value: CMTimeValue(duration), timescale: CMTimeScale(clamping: timescale))
  }

  // MARK: - Boxes

  /// The payload of the first `type` box directly inside `range`, or nil
  /// when there is none or it is not completely inside the bytes at hand.
  private static func box(_ type: String, in bytes: [UInt8], within range: Range<Int>) -> Range<Int>? {
    let wanted = Array(type.utf8)
    var offset = range.lowerBound
    while offset + 8 <= range.upperBound {
      guard let short = u32(bytes, offset, within: range) else { return nil }
      var size = UInt64(short)
      var header = 8
      if short == 1 {
        guard let long = u64(bytes, offset + 8, within: range) else { return nil }
        size = long
        header = 16
      } else if short == 0 {
        // Reaches to the end of the file.
        size = UInt64(range.upperBound - offset)
      }
      guard size >= UInt64(header) else { return nil }
      let fits = size <= UInt64(range.upperBound - offset)
      if Array(bytes[(offset + 4)..<(offset + 8)]) == wanted {
        return fits ? (offset + header)..<(offset + Int(size)) : nil
      }
      guard fits else { return nil }
      offset += Int(size)
    }
    return nil
  }

  private static func u32(_ bytes: [UInt8], _ offset: Int, within range: Range<Int>) -> UInt32? {
    guard offset >= range.lowerBound, offset + 4 <= range.upperBound else { return nil }
    return bytes[offset..<(offset + 4)].reduce(0) { $0 << 8 | UInt32($1) }
  }

  private static func u64(_ bytes: [UInt8], _ offset: Int, within range: Range<Int>) -> UInt64? {
    guard offset >= range.lowerBound, offset + 8 <= range.upperBound else { return nil }
    return bytes[offset..<(offset + 8)].reduce(0) { $0 << 8 | UInt64($1) }
  }

  // MARK: - Loading

  private static func start(of url: URL, headers: [String: String]) async -> Data? {
    if url.isFileURL {
      guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
      defer { try? handle.close() }
      return try? handle.read(upToCount: probeLength)
    }
    guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
      return nil
    }
    var request = URLRequest(url: url, timeoutInterval: 8)
    headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
    request.setValue("bytes=0-\(probeLength - 1)", forHTTPHeaderField: "Range")
    guard let (data, response) = try? await URLSession.shared.data(for: request),
      let status = (response as? HTTPURLResponse)?.statusCode, status == 200 || status == 206
    else { return nil }
    // A server that ignores the range sends the whole file.
    return data.prefix(probeLength)
  }
}

extension Array {
  fileprivate subscript(safe index: Int) -> Element? {
    indices.contains(index) ? self[index] : nil
  }
}
