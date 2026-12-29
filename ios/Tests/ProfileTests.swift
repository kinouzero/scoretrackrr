import Foundation
import ImageIO
import UniformTypeIdentifiers

extension EngineTests {
    @MainActor static func verifyProfile(root: URL) async throws {
        func rejects(_ expected: ProfilePhoto.Failure, _ body: () throws -> Void) throws {
            do {
                try body()
                throw Check("Expected a profile photo error: \(expected)")
            } catch let error as ProfilePhoto.Failure {
                try require(error == expected, "Unexpected profile photo error: \(error)")
            }
        }

        // Exercise the file representation with a synthetic image and no user's photo library.
        let file = root.appendingPathComponent("source.jpg")
        guard
            let context = CGContext(
                data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
            let pixels = context.makeImage(),
            let source = CGImageDestinationCreateWithURL(
                file as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw Check("Could not create photo fixture") }
        CGImageDestinationAddImage(
            source, pixels,
            [
                kCGImagePropertyOrientation: 6,
                kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: "Private"],
            ] as CFDictionary)
        try require(CGImageDestinationFinalize(source), "Failed to write photo fixture")
        let photo = try ProfilePhoto.imported(file)
        guard let preview = await ProfilePhoto.displayed(photo),
            let data = Data(base64Encoded: String(photo.dropFirst("data:image/jpeg;base64,".count))),
            let image = CGImageSourceCreateWithData(data as CFData, nil),
            let info = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any]
        else { throw Check("A local photo could not be displayed") }
        try require(preview.width == 320 && preview.height == 320, "Avatar not cropped and downsampled")
        try require(data.count <= 131_072 && photo.count <= 180_000, "Avatar exceeds storage bounds")
        let tiff = info[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        try require(tiff?[kCGImagePropertyTIFFArtist] == nil, "Source metadata copied to avatar")
        try require(
            await ProfilePhoto.displayed("data:image/png;base64,QQ==") == nil, "Invalid restored avatar")
        try require(
            await ProfilePhoto.displayed("data:text/html;base64," + data.base64EncodedString()) == nil,
            "Invalid type")
        try ProfilePhoto.checkSize(10_000, 10_000, original: true)
        try rejects(.tooLarge) { try ProfilePhoto.checkSize(10_001, 10_000, original: true) }
        try rejects(.tooLarge) { try ProfilePhoto.checkSize(16_385, 1, original: true) }
        try rejects(.tooLarge) { try ProfilePhoto.checkSize(Int.max, Int.max) }
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(ProfilePhoto.maximumFileBytes) + 1)
        try handle.close()
        try rejects(.tooLarge) { _ = try ProfilePhoto.imported(file) }

        let address = "test@example.org"
        try require(
            ProfilePhoto.address(" TeSt@example.ORG \n") == address, "Gravatar email was not normalized")
        for value in [
            "test@@example.org", "test@", "a b@example.org", String(repeating: "a", count: 255) + "@x.y",
        ] {
            try require(ProfilePhoto.address(value) == nil, "Invalid Gravatar email")
        }
        let url = try ProfilePhoto.gravatarURL(" TEST@EXAMPLE.ORG ")
        try require(
            url.scheme == "https" && url.host == "www.gravatar.com"
                && url.lastPathComponent == digest(Data(address.utf8)) && !url.absoluteString.contains("@"),
            "Gravatar must receive only the normalized email digest")
        func response(_ code: Int, _ type: String, _ size: Int) throws -> HTTPURLResponse {
            guard
                let response = HTTPURLResponse(
                    url: url, statusCode: code, httpVersion: nil,
                    headerFields: ["Content-Type": type, "Content-Length": String(size)])
            else { throw Check("Invalid response fixture") }
            return response
        }
        try ProfilePhoto.validate(response(200, "image/jpeg", 131_072))
        try rejects(.tooLarge) { try ProfilePhoto.validate(response(200, "image/jpeg", 131_073)) }
        try rejects(.unavailable) { try ProfilePhoto.validate(response(200, "text/html", 12)) }
        try rejects(.noGravatar) { try ProfilePhoto.validate(response(404, "text/plain", 10)) }

        let player = Player(
            id: "1", name: "Player", avatar: "gravatar", color: "#4477ff",
            email: address, photo: photo)
        let picture = ProfilePicture(player: player)
        picture.updateEmail(" TEST@EXAMPLE.ORG ")
        try require(picture.photo == photo, "Changing capitalization removed the avatar")
        // Simulate a request that finishes even after cancellation, without timers or the network.
        let gate = AsyncStream<CheckedContinuation<String, Never>>.makeStream()
        var pending = gate.stream.makeAsyncIterator()
        let old = picture.load(gravatar: address) {
            await withCheckedContinuation { gate.continuation.yield($0) }
        }
        guard let request = await pending.next() else { throw Check("Missing profile request") }
        try require(picture.loading, "Save was not blocked while fetching an avatar")
        picture.updateEmail("new@example.org")
        request.resume(returning: "wrong avatar")
        await old.value
        try require(
            !picture.loading && picture.avatar == "initials" && picture.photo.isEmpty,
            "Old Gravatar survived an email change")
        await picture.load { photo }.value
        picture.updateEmail(address)
        try require(picture.avatar == "photo" && picture.photo == photo, "Changing email removed a local photo")
        let staleError = picture.load(gravatar: address) { throw ProfilePhoto.Failure.noGravatar }
        picture.choose("sun")
        await staleError.value
        try require(
            picture.avatar == "sun" && picture.photo.isEmpty && picture.problem == nil,
            "A canceled lookup affected the next avatar")
        await picture.load(gravatar: address) { throw ProfilePhoto.Failure.noGravatar }.value
        try require(picture.avatar == "sun" && picture.problem == .noGravatar, "Missing Gravatar feedback")
        await picture.load(gravatar: address) { photo }.value
        try require(picture.avatar == "gravatar" && picture.problem == nil, "Gravatar retry failed")
        picture.updateEmail("")
        try require(picture.photo.isEmpty && picture.avatar == "initials", "Clearing the email did not remove the Gravatar image")
        let abandoned = picture.load { photo }
        picture.cancel()
        await abandoned.value
        try require(!picture.loading && picture.photo.isEmpty, "A dismissed editor applied a late photo")
    }
}
