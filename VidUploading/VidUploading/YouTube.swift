import AppKit
import AppAuth
import GTMAppAuth
import GoogleAPIClientForREST_YouTube
import Observation

@Observable final class YouTube {
    static let channelID = "UCIu1CEazn5kwl6gF4cRIy8g"
    private let service = GTLRYouTubeService()
    private let redirect = OIDRedirectHTTPHandler(successURL: nil)
    private(set) var signingIn = false
    private(set) var channel: String?
    private(set) var progress: Double = 0

    private struct Credentials: Decodable {
        struct Client: Decodable {
            let client_id: String
            let client_secret: String
        }
        let installed: Client

        static func read() throws -> Client {
            let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent().appending(path: "cred")
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("client_secret_") && $0.pathExtension == "json" }
            guard files.count == 1, let file = files.first else {
                throw UploadError("Expected one Google desktop client_secret_*.json in \(folder.path).")
            }
            return try JSONDecoder().decode(Self.self, from: Data(contentsOf: file)).installed
        }
    }

    func cancelSignIn() { redirect.cancelHTTPListener() }

    func connect() async throws {
        channel = nil
        service.authorizer = nil
        let client = try Credentials.read()
        let config = OIDServiceConfiguration(
            authorizationEndpoint: URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!,
            tokenEndpoint: URL(string: "https://oauth2.googleapis.com/token")!
        )
        let scopes = ["https://www.googleapis.com/auth/youtube.upload",
                      "https://www.googleapis.com/auth/youtube.readonly"]
        var listenerError: NSError?
        let callback = redirect.startHTTPListener(&listenerError)
        if let listenerError { throw listenerError }
        let request = OIDAuthorizationRequest(
            configuration: config, clientId: client.client_id, clientSecret: client.client_secret,
            scopes: scopes, redirectURL: callback, responseType: OIDResponseTypeCode,
            additionalParameters: ["prompt": "select_account", "access_type": "offline"]
        )
        signingIn = true
        defer { signingIn = false }
        let state: OIDAuthState = try await withCheckedThrowingContinuation { continuation in
            // A desktop OAuth client redirects to the loopback listener in the default browser.
            redirect.currentAuthorizationFlow = OIDAuthState.authState(byPresenting: request) { state, error in
                if let state { continuation.resume(returning: state) }
                else { continuation.resume(throwing: error ?? UploadError("Sign-in cancelled.")) }
            }
        }
        signingIn = false
        NSApp.activate()
        if let granted = state.lastTokenResponse?.scope,
           !Set(scopes).isSubset(of: granted.components(separatedBy: " ")) {
            throw UploadError("Grant both YouTube upload and read-only access to verify the destination.")
        }
        service.authorizer = AuthSession(authState: state)
        let query = GTLRYouTubeQuery_ChannelsList.query(withPart: ["id", "snippet"])
        query.mine = true
        let result: GTLRYouTube_ChannelListResponse = try await execute(query)
        let channels = result.items ?? []
        guard channels.count == 1, channels.first?.identifier == Self.channelID else {
            let found = channels.compactMap { $0.identifier }.joined(separator: ", ")
            throw UploadError("Expected @ingunsbricklights (\(Self.channelID)). Google returned \(found.isEmpty ? "no channel" : found). Sign in again and choose the correct channel.")
        }
        channel = channels.first?.snippet?.title ?? "@ingunsbricklights"
    }

    static func metadata(_ item: Export) -> GTLRYouTube_Video {
        let video = GTLRYouTube_Video()
        let snippet = GTLRYouTube_VideoSnippet()
        snippet.title = item.title
        snippet.descriptionProperty = item.caption
        snippet.tags = item.hashtags.map { String($0.dropFirst()) }
        video.snippet = snippet
        let status = GTLRYouTube_VideoStatus()
        status.privacyStatus = "private"
        status.selfDeclaredMadeForKids = false
        status.containsSyntheticMedia = false
        video.status = status
        let placement = GTLRYouTube_VideoPaidProductPlacementDetails()
        placement.hasPaidProductPlacement = false
        video.paidProductPlacementDetails = placement
        return video
    }

    func upload(_ item: Export) async throws -> String {
        guard channel != nil else { throw UploadError("Verify the channel first.") }
        progress = 0
        let params = GTLRUploadParameters(fileURL: item.id, mimeType: "video/mp4")
        let query = GTLRYouTubeQuery_VideosInsert.query(
            withObject: Self.metadata(item), part: ["snippet", "status", "paidProductPlacementDetails"],
            uploadParameters: params
        )
        query.notifySubscribers = false
        service.uploadProgressBlock = { [weak self] _, sent, total in
            if total > 0 { self?.progress = Double(sent) / Double(total) }
        }
        defer { service.uploadProgressBlock = nil }
        let video: GTLRYouTube_Video = try await execute(query)
        guard let id = video.identifier else { throw UploadError("Missing video ID. Check Studio before retrying.") }
        return id
    }

    func videoDetails(_ id: String) async throws -> GTLRYouTube_Video {
        guard channel != nil else { throw UploadError("Verify the channel first.") }
        let query = GTLRYouTubeQuery_VideosList.query(withPart: ["snippet", "processingDetails", "status"])
        query.identifier = [id]
        let result: GTLRYouTube_VideoListResponse = try await execute(query)
        guard let video = result.items?.first, video.identifier == id,
              video.snippet?.channelId == Self.channelID else {
            throw UploadError("Could not verify video \(id) on @ingunsbricklights.")
        }
        return video
    }

    static func readyForThumbnail(_ video: GTLRYouTube_Video) throws -> Bool {
        let status = video.processingDetails?.processingStatus
        if let upload = video.status?.uploadStatus, ["failed", "rejected", "deleted"].contains(upload) {
            throw UploadError("YouTube reported video status \(upload). Check Studio.")
        }
        switch status {
        case "succeeded": return true
        case "processing", nil: return false
        default: throw UploadError("YouTube processing ended with status \(status ?? "unknown"). Check Studio.")
        }
    }

    // Shorts can silently lose a successful thumbnails.set made before processing finishes.
    func waitForProcessing(_ id: String) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(900))
        var delay = 5
        while ContinuousClock.now < deadline {
            if try await Self.readyForThumbnail(videoDetails(id)) { return }
            try await Task.sleep(for: .seconds(delay))
            delay = min(30, delay * 2)
        }
        throw UploadError("Processing is still pending. Retry the thumbnail later.")
    }

    func setThumbnail(_ url: URL, videoID: String) async throws {
        guard channel != nil else { throw UploadError("Verify the channel first.") }
        let params = GTLRUploadParameters(fileURL: url, mimeType: url.pathExtension.lowercased() == "png" ? "image/png" : "image/jpeg")
        let query = GTLRYouTubeQuery_ThumbnailsSet.query(withVideoId: videoID, uploadParameters: params)
        let result: GTLRYouTube_ThumbnailSetResponse = try await execute(query)
        guard result.items?.isEmpty == false else {
            throw UploadError("YouTube returned no thumbnail details.")
        }
    }

    private func execute<T>(_ query: GTLRYouTubeQuery) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            service.executeQuery(query) { _, object, error in
                if let error {
                    let code = (error as NSError).code
                    continuation.resume(throwing: UploadError("YouTube (\(code)): \(error.localizedDescription)"))
                } else if let result = object as? T {
                    continuation.resume(returning: result)
                } else {
                    continuation.resume(throwing: UploadError("Unexpected YouTube response."))
                }
            }
        }
    }
}
