import Foundation

/// Public checks never follow a feed-selected URL, authenticate or install an asset.
private final class PublicReleaseDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didReceive challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            return (.performDefaultHandling, nil)
        }
        return (.cancelAuthenticationChallenge, nil)
    }
}

extension BetaRelease {
    private struct PublicEntry: Decodable {
        struct Asset: Decodable {
            let name: String
            let state: String
            let size: Int
        }

        let tagName: String
        let draft: Bool
        let prerelease: Bool
        let body: String?
        let assets: [Asset]
    }

    // The full REST response includes metadata omitted by the private CLI projection.
    static let publicBodyLimit = 2 * 1024 * 1024
    static let publicFeedURL = URL(string: "https://api.github.com/repos/\(repository)/releases?per_page=100")!

    static func latestPublic(in data: Data, beta: Bool) throws -> BetaRelease? {
        guard data.count <= publicBodyLimit else { throw FeedError.invalid }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let entries = try? decoder.decode([PublicEntry].self, from: data),
              entries.count <= 100 else { throw FeedError.invalid }
        return entries.compactMap { entry -> BetaRelease? in
            guard !entry.draft, entry.prerelease == beta else { return nil }
            let names = entry.assets.filter { $0.state == "uploaded" && $0.size > 0 }.map(\.name)
            return candidate(tag: entry.tagName, files: names, notes: entry.body ?? "", beta: beta)
        }.max { $0.build < $1.build }
    }

    static func publicConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 20
        return config
    }

    static func validatePublicResponse(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse, http.url == publicFeedURL else { throw FeedError.invalid }
        if http.statusCode == 404 { throw FeedError.notPublic }
        guard http.statusCode == 200 else { throw FeedError.unavailable }
        guard http.mimeType == "application/json",
              http.expectedContentLength <= Int64(publicBodyLimit) else { throw FeedError.invalid }
    }

    public static func fetchPublic(beta: Bool) async throws -> BetaRelease? {
        let session = URLSession(configuration: publicConfiguration(),
                                 delegate: PublicReleaseDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: publicFeedURL, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 10)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Setka-macOS", forHTTPHeaderField: "User-Agent")
        do {
            let (bytes, response) = try await session.bytes(for: request)
            try validatePublicResponse(response)
            var data = Data()
            for try await byte in bytes {
                guard data.count < publicBodyLimit else { throw FeedError.invalid }
                data.append(byte)
            }
            try Task.checkCancellation()
            return try latestPublic(in: data, beta: beta)
        } catch let error as FeedError {
            throw error
        } catch {
            try Task.checkCancellation()
            throw FeedError.unavailable
        }
    }
}
