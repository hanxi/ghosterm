import CryptoKit
import Foundation
import XCTest
@testable import GhostermAppModel

final class PluginCatalogTests: XCTestCase {
    func testFeaturedEntriesUseOfficialRepositoryAndPluginNames() throws {
        XCTAssertEqual(PluginCatalog.builtIn.map(\.source.repositoryPath), ["hanxi/ghosterm", "hanxi/ghosterm"])
        XCTAssertEqual(PluginCatalog.builtIn.map(\.source.plugin), ["preview", "table"])
    }

    func testConnectionFailureReportsHostAndCode() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let client = PluginGitHubClient(session: session)
        let source = try PluginGitHubSource("hanxi/offline")

        do {
            _ = try await client.fetchIndex(for: source)
            XCTFail("Connection failure should stop the index read")
        } catch {
            XCTAssertEqual(error as? PluginGitHubClient.Failure,
                           .network(host: "github.com", code: .cannotConnectToHost))
            XCTAssertTrue(error.localizedDescription.contains("github.com"))
            XCTAssertTrue(error.localizedDescription.contains("-1004"))
            XCTAssertFalse(error.localizedDescription.contains("UserInfo"))
        }
    }

    func testIndexNotFoundDescribesTheRequestedRelease() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let client = PluginGitHubClient(session: session)

        for source in [PluginCatalog.builtIn[0].source, try PluginGitHubSource("hanxi/ghosterm@v1")] {
            do {
                _ = try await client.fetchIndex(for: source)
                XCTFail("HTTP 404 should stop the index read")
            } catch {
                XCTAssertEqual(error as? PluginGitHubClient.Failure,
                               .indexNotFound(repository: "hanxi/ghosterm", tag: source.tag))
                XCTAssertTrue(error.localizedDescription.contains("plugin-index.json"))
                XCTAssertTrue(error.localizedDescription.contains(source.tag ?? "最新正式 Release"))
            }
        }
    }

    func testOfficialIndexVerifiesCanonicalSignatureAndRejectsChangedAssets() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let client = PluginGitHubClient(session: session)
        let source = try PluginGitHubSource("hanxi/ghosterm:preview@v2.0.0")
        let index = try await client.fetchIndex(for: source)
        XCTAssertEqual(index.plugins.map(\.id), ["org.ghosterm.preview"])

        let changed = try PluginGitHubSource("hanxi/ghosterm:preview@v2.0.1")
        do {
            _ = try await client.fetchIndex(for: changed)
            XCTFail("An archive name changed after signing must be rejected")
        } catch {
            XCTAssertEqual(error as? PluginGitHubSource.Failure, .invalidAddress)
        }
    }

    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PluginCatalogURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

private final class PluginCatalogURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, url.host == "github.com" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        switch url.path {
        case "/hanxi/offline/releases/latest/download/plugin-index.json":
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
        case "/hanxi/ghosterm/releases/latest/download/plugin-index.json",
             "/hanxi/ghosterm/releases/download/v1/plugin-index.json":
            let response = HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        case "/hanxi/ghosterm/releases/download/v2.0.0/plugin-index.json",
             "/hanxi/ghosterm/releases/download/v2.0.1/plugin-index.json":
            do {
                let body = try Self.indexFixture(tag: url.deletingLastPathComponent().lastPathComponent)
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: body)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
        }
    }

    override func stopLoading() {}

    private static func indexFixture(tag: String) throws -> Data {
        let key = Curve25519.Signing.PrivateKey()
        let publicKey = key.publicKey.rawRepresentation
        let fingerprint = SHA256.hash(data: publicKey).map { String(format: "%02x", $0) }.joined()
        var entry: [String: Any] = [
            "id": "org.ghosterm.preview", "name": "preview", "version": "0.1.0", "role": "both",
            "archive": "preview-plugin.zip", "releaseJSON": "preview-release.json",
            "releaseSignature": "preview-release.sig", "archiveBytes": 500,
            "archiveSHA256": String(repeating: "a", count: 64), "permissions": [], "capabilities": ["session.rpc"]
        ]
        var index: [String: Any] = [
            "repository": "hanxi/ghosterm", "releaseTag": tag, "schemaVersion": 1, "publisher": "Ghosterm",
            "publisherPublicKey": publicKey.base64EncodedString(), "publisherFingerprint": fingerprint,
            "plugins": [entry], "signatureDomain": "ghosterm.plugin-index.v1", "signature": ""
        ]
        var message = Data("GHOSTERM-PLUGIN-RELEASE-V1\0".utf8)
        message.append(try JSONSerialization.data(withJSONObject: index, options: [.sortedKeys, .withoutEscapingSlashes]))
        index["signature"] = try key.signature(for: message).base64EncodedString()
        if tag == "v2.0.1" {
            entry["archive"] = "changed.zip"
            index["plugins"] = [entry]
        }
        return try JSONSerialization.data(withJSONObject: index)
    }
}
