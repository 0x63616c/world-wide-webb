import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Credentials are memory-only. This type deliberately has no Encodable conformance.
public struct GuestWifiQR: Decodable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let qr: String
    public var description: String { "GuestWifiQR(<redacted>)" }
    public var debugDescription: String { description }
}

public struct WifiAPI: Sendable {
    private let client: PanelAPIClient

    /// Injected clients must use a memory-only transport (for example an ephemeral URLSession).
    public init(client: PanelAPIClient) { self.client = client }

    /// Runtime entry point: reuse the shared memory-only transport so sessions and delegates never leak.
    public init(configuration: PanelConfiguration?) {
        self.client = PanelAPIClient(configuration: configuration, transport: PanelAPIClient.defaultTransport)
    }

    public func guestQr() async throws -> GuestWifiQR {
        try await client.get("wifi/guest", as: GuestWifiQR.self)
    }
}
