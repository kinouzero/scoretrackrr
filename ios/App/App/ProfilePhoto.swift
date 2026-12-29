import Combine
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ProfilePhoto {
  enum Failure: Error {
    case invalid, tooLarge, noGravatar, unavailable, denied
  }

  static let side = 320
  static let maximumFileBytes = 32 * 1024 * 1024
  static let maximumAvatarBytes = 128 * 1024

  static func address(_ raw: String) -> String? {
    let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard value.utf16.count <= 254,
      value.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil
    else { return nil }
    return value
  }

  private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
      _ session: URLSession, task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse,
      newRequest request: URLRequest
    ) async -> URLRequest? { nil }
  }

  static func gravatarURL(_ email: String) throws -> URL {
    guard let address = address(email),
      let url = URL(
        string: "https://www.gravatar.com/avatar/\(digest(Data(address.utf8)))?s=\(side)&d=404&r=g")
    else { throw Failure.unavailable }
    return url
  }

  static func gravatar(_ email: String) async throws -> String {
    let url = try gravatarURL(email)
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForResource = 15
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let (bytes, response) = try await session.bytes(from: url, delegate: NoRedirect())
    try validate(response)
    var data = Data()
    for try await byte in bytes {
      guard data.count < maximumAvatarBytes else { throw Failure.tooLarge }
      data.append(byte)
    }
    try Task.checkCancellation()
    return try encode(thumbnail(CGImageSourceCreateWithData(data as CFData, nil)))
  }

  static func validate(_ response: URLResponse) throws {
    let status = (response as? HTTPURLResponse)?.statusCode
    if status == 404 { throw Failure.noGravatar }
    guard status == 200, response.mimeType?.hasPrefix("image/") == true else {
      throw Failure.unavailable
    }
    guard response.expectedContentLength <= maximumAvatarBytes else { throw Failure.tooLarge }
  }

  static func imported(_ file: URL) throws -> String {
    guard file.isFileURL else { throw Failure.invalid }
    let info = try file.resourceValues(forKeys: [
      .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey,
    ])
    guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize,
      size > 0
    else {
      throw Failure.invalid
    }
    guard size <= maximumFileBytes else { throw Failure.tooLarge }
    let image = try thumbnail(CGImageSourceCreateWithURL(file as CFURL, nil), original: true)
    return try encode(image)
  }

  static func checkSize(_ width: Int, _ height: Int, original: Bool = false) throws {
    guard width > 0, height > 0 else { throw Failure.invalid }
    guard width <= 16_384, height <= 16_384,
      width * height <= (original ? 100_000_000 : 16_000_000)
    else { throw Failure.tooLarge }
  }

  private static func thumbnail(_ source: CGImageSource?, original: Bool = false) throws -> CGImage
  {
    guard let source,
      let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = info[kCGImagePropertyPixelWidth] as? Int,
      let height = info[kCGImagePropertyPixelHeight] as? Int
    else { throw Failure.invalid }
    try checkSize(width, height, original: original)
    guard
      let image = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceThumbnailMaxPixelSize: original ? 512 : side,
          kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
    else { throw Failure.invalid }
    return image
  }

  // Draw only the pixels. Saved avatars never inherit EXIF or location metadata.
  static func encode(_ image: CGImage) throws -> String {
    let edge = min(image.width, image.height)
    let crop = CGRect(
      x: (image.width - edge) / 2, y: (image.height - edge) / 2, width: edge, height: edge)
    guard let square = image.cropping(to: crop),
      let canvas = CGContext(
        data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw Failure.invalid }
    let bounds = CGRect(x: 0, y: 0, width: side, height: side)
    canvas.setFillColor(gray: 1, alpha: 1)
    canvas.fill(bounds)
    canvas.interpolationQuality = .high
    canvas.draw(square, in: bounds)
    let data = NSMutableData()
    guard let bitmap = canvas.makeImage(),
      let output = CGImageDestinationCreateWithData(
        data, UTType.jpeg.identifier as CFString, 1, nil)
    else { throw Failure.invalid }
    CGImageDestinationAddImage(
      output, bitmap, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
    guard CGImageDestinationFinalize(output) else { throw Failure.invalid }
    guard data.length <= maximumAvatarBytes else { throw Failure.tooLarge }
    return "data:image/jpeg;base64," + data.base64EncodedString()
  }

  @concurrent static func displayed(_ payload: String) async -> CGImage? {
    guard payload.utf8.count <= 180_000,
      let separator = payload.firstIndex(of: ","),
      ["data:image/jpeg;base64", "data:image/png;base64", "data:image/webp;base64"].contains(
        String(payload[..<separator])),
      let bytes = Data(base64Encoded: String(payload[payload.index(after: separator)...]))
    else { return nil }
    return try? thumbnail(CGImageSourceCreateWithData(bytes as CFData, nil))
  }
}

@MainActor
final class ProfilePicture: ObservableObject {
  @Published private(set) var avatar: String
  @Published private(set) var photo: String
  @Published private(set) var loading = false
  @Published var problem: ProfilePhoto.Failure?
  @Published private(set) var address: String?
  private var fetchingGravatar = false
  private var task: Task<Void, Never>?

  init(player: Player?) {
    avatar = player?.avatar ?? "initials"
    photo = player?.photo ?? ""
    address = player?.email.flatMap(ProfilePhoto.address)
  }

  func updateEmail(_ value: String) {
    let next = ProfilePhoto.address(value)
    guard address != next else { return }
    address = next
    if fetchingGravatar { cancel() }
    if avatar == "gravatar" {
      avatar = "initials"
      photo = ""
    }
    if problem == .noGravatar || problem == .unavailable { problem = nil }
  }

  func choose(_ symbol: String) {
    cancel()
    avatar = symbol
    photo = ""
    problem = nil
  }

  func cancel() {
    task?.cancel()
    task = nil
    fetchingGravatar = false
    loading = false
  }

  @discardableResult
  func load(
    gravatar address: String? = nil, operation: @escaping @Sendable () async throws -> String
  ) -> Task<Void, Never> {
    cancel()
    fetchingGravatar = address != nil
    loading = true
    problem = nil
    let work = Task { [weak self] in
      do {
        try Task.checkCancellation()
        let photo = try await operation()
        guard !Task.isCancelled, let self else { return }
        if address == nil || address == self.address {
          self.avatar = address == nil ? "photo" : "gravatar"
          self.photo = photo
        }
      } catch {
        guard !Task.isCancelled else { return }
        self?.problem = error as? ProfilePhoto.Failure ?? (address == nil ? .invalid : .unavailable)
      }
      self?.task = nil
      self?.fetchingGravatar = false
      self?.loading = false
    }
    task = work
    return work
  }
}
