import AppKit
import IOKit.hidsystem
import OSLog

@main
struct MacMedia {
    private static let endpoint = URL(string: "https://homelab.tail8c014d.ts.net/api/v1/sound/mac-media")!
    private static let logger = Logger(subsystem: "co.worldwidewebb.control-center.mac-media", category: "helper")

    private struct Press: Decodable {
        let id: UUID
        let expiresAt: Int64
    }

    private struct Receipt: Encodable {
        let id: UUID
        let posted: Bool
    }

    private struct Poll: Encodable {
        let receipt: Receipt?
    }

    @MainActor
    static func main() async {
        if CommandLine.arguments.dropFirst().first == "--request-access" {
            if !CGPreflightPostEventAccess() { _ = CGRequestPostEventAccess() }
            return
        }

        logger.notice("Media key permission: \(CGPreflightPostEventAccess())")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        let session = URLSession(configuration: configuration)
        var receipt: Receipt?
        var connected = false
        while !Task.isCancelled {
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            do {
                request.httpBody = try JSONEncoder().encode(Poll(receipt: receipt))
                let (data, response) = try await session.data(for: request)
                switch (response as? HTTPURLResponse)?.statusCode {
                case 200:
                    let press = try JSONDecoder().decode(Press.self, from: data)
                    if receipt?.id != press.id {
                        let fresh = Date().timeIntervalSince1970 * 1_000 < Double(press.expiresAt)
                        receipt = Receipt(id: press.id, posted: fresh && postMediaKey())
                    }
                case 204:
                    receipt = nil
                default:
                    throw URLError(.badServerResponse)
                }
                if !connected {
                    logger.notice("Connected to Control Center")
                    connected = true
                }
            } catch {
                if connected {
                    logger.notice("Disconnected from Control Center")
                    connected = false
                }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    @MainActor
    private static func postMediaKey() -> Bool {
        guard CGPreflightPostEventAccess() else { return false }
        let events = [NX_KEYDOWN, NX_KEYUP].compactMap { direction in
            NSEvent.otherEvent(
                with: .systemDefined, location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(direction) << 8),
                timestamp: 0, windowNumber: 0, context: nil,
                subtype: Int16(NX_SUBTYPE_AUX_CONTROL_BUTTONS),
                data1: Int(NX_KEYTYPE_PLAY) << 16 | Int(direction) << 8,
                data2: -1
            )?.cgEvent
        }
        guard events.count == 2 else { return false }
        for event in events { event.post(tap: .cghidEventTap) }
        return true
    }
}
