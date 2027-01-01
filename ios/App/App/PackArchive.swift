import Foundation
import zlib

// Read only small, single-disk ZIPs. Names are lookup keys, never output paths.
struct PackArchive {
  enum Failure: Error { case invalid }
  private let data: Data
  private struct Entry {
    let offset, size, compressed, method: Int
    let crc: UInt32
  }
  private var entries = [String: Entry]()
  static let limit = 24 * 1024 * 1024
  static let clipLimit = 3 * 1024 * 1024

  init(_ data: Data) throws {
    self.data = data
    let end = data.count - 22
    guard data.count <= Self.limit, end >= 0, try data.zip32(end) == 0x0605_4b50,
      try data.zip32(end + 4) == 0, try data.zip16(end + 20) == 0
    else { throw Failure.invalid }
    let count = try data.zip16(end + 10)
    var pos = try data.zip32(end + 16)
    guard (2...100).contains(count), try data.zip16(end + 8) == count,
      try data.zip32(end + 12) + pos == end
    else { throw Failure.invalid }
    var total = 0
    var names = Set<String>()
    for _ in 0..<count {
      guard try data.zip32(pos) == 0x0201_4b50, try data.zip16(pos + 8) & 1 == 0,
        try data.zip16(pos + 34) == 0
      else { throw Failure.invalid }
      let method = try data.zip16(pos + 10)
      let compressed = try data.zip32(pos + 20)
      let size = try data.zip32(pos + 24)
      let length = try data.zip16(pos + 28)
      let local = try data.zip32(pos + 42)
      let start = pos + 46
      total += size
      guard (1...240).contains(length), start + length <= end,
        let name = String(data: data[start..<(start + length)], encoding: .utf8),
        names.insert(name).inserted, !name.contains("\\"), !name.hasPrefix("/"),
        !name.split(separator: "/").contains(".."), !name.contains(":"),
        !name.contains("\0"), size <= Self.clipLimit, total <= Self.limit,
        method == 0 || method == 8, try data.zip32(local) == 0x0403_4b50,
        try data.zip16(local + 8) == method, try data.zip16(local + 26) == length
      else { throw Failure.invalid }
      let offset = try local + 30 + length + data.zip16(local + 28)
      guard offset + compressed <= end,
        data[(local + 30)..<(local + 30 + length)] == data[start..<(start + length)]
      else { throw Failure.invalid }
      entries[name] = Entry(
        offset: offset, size: size, compressed: compressed, method: method,
        crc: UInt32(try data.zip32(pos + 16)))
      pos = try start + length + data.zip16(pos + 30) + data.zip16(pos + 32)
    }
    guard pos == end else { throw Failure.invalid }
  }

  func read(_ name: String, limit: Int = clipLimit) throws -> Data {
    guard let entry = entries[name], (1...limit).contains(entry.size), entry.compressed > 0 else {
      throw Failure.invalid
    }
    let source = data.subdata(in: entry.offset..<(entry.offset + entry.compressed))
    let bytes: Data
    if entry.method == 0 {
      guard entry.size == source.count else { throw Failure.invalid }
      bytes = source
    } else {
      var stream = z_stream()
      guard
        inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
      else { throw Failure.invalid }
      defer { inflateEnd(&stream) }
      var output = Data(count: entry.size)
      let result = output.withUnsafeMutableBytes { destination in
        source.withUnsafeBytes { input in
          stream.next_in = UnsafeMutablePointer(
            mutating: input.bindMemory(to: Bytef.self).baseAddress)
          stream.avail_in = uInt(entry.compressed)
          stream.next_out = destination.bindMemory(to: Bytef.self).baseAddress
          stream.avail_out = uInt(entry.size)
          return inflate(&stream, Z_FINISH)
        }
      }
      guard result == Z_STREAM_END, stream.avail_in == 0, stream.avail_out == 0 else {
        throw Failure.invalid
      }
      bytes = output
    }
    let crc = bytes.withUnsafeBytes {
      crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt(bytes.count))
    }
    guard crc == entry.crc else { throw Failure.invalid }
    return bytes
  }
}

extension Data {
  fileprivate func zip16(_ pos: Int) throws -> Int {
    guard pos >= 0, pos + 2 <= count else { throw PackArchive.Failure.invalid }
    return Int(self[pos]) | Int(self[pos + 1]) << 8
  }

  fileprivate func zip32(_ pos: Int) throws -> Int {
    try zip16(pos) | zip16(pos + 2) << 16
  }
}
