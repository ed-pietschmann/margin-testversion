import Foundation
import Observation

/// Lifecycle of the embedded Tor client.
enum TorStatus: Equatable {
    /// No Tor implementation is linked into this build.
    case unavailable
    case stopped
    /// Bootstrapping; `progress` in 0...1.
    case starting(progress: Double)
    /// SOCKS5 proxy is listening on 127.0.0.1:`socksPort`.
    case ready(socksPort: UInt16)
    case failed(String)

    var socksPort: UInt16? {
        if case .ready(let port) = self { return port }
        return nil
    }
}

enum TorServiceError: LocalizedError {
    case notIntegrated
    case launchFailed(String)
    case exited(String)
    case timedOut
    case stopped

    var errorDescription: String? {
        switch self {
        case .notIntegrated: String(localized: "Tor ist in diesem Build nicht enthalten.")
        case .launchFailed(let reason): String(localized: "Tor ließ sich nicht starten: \(reason)")
        case .exited(let reason): String(localized: "Tor wurde beendet: \(reason)")
        case .timedOut: String(localized: "Tor hat keine Verbindung zum Tor-Netz aufgebaut.")
        case .stopped: String(localized: "Tor wurde angehalten.")
        }
    }
}

/// Where a Tor tab sends its traffic. `isolationKey` goes out as SOCKS5 username, the exit
/// country as password; the helper keeps streams with different credentials on different
/// circuits and picks exits in that country.
struct TorProxyEndpoint: Equatable {
    let port: UInt16
    let isolationKey: String
    /// Lower-case ISO 3166 code, `nil` for automatic.
    let exitCountry: String?

    var socksPassword: String { exitCountry ?? "auto" }
}

/// The relays a tab's circuit runs through, entry first. `nil` entries are hops without a
/// country, e.g. the rendezvous point of an onion service.
struct TorRoute: Equatable {
    let countries: [String?]
    let reachesOnionService: Bool
}

/// Runs a local Tor client and exposes it as a SOCKS5 proxy for Tor tabs.
///
/// Implementation: `ArtiTorService` runs the bundled `margin-tor` helper (Arti's client library
/// behind a small SOCKS5 front end, see `Tools/margin-tor`) with a listener on a localhost port. Tor tabs use `WKWebsiteDataStore.nonPersistent()` with
/// `proxyConfigurations = [ProxyConfiguration(socksv5Proxy:)]`, see `WebViewFactory`.
/// Each tab gets its own SOCKS credentials, so its traffic runs on its own circuits.
///
/// Contract: tabs must fail closed. If `status` is not `.ready`, no Tor tab may load anything.
@MainActor
protocol TorService: AnyObject {
    var status: TorStatus { get }
    /// Starts Tor if needed and returns once the proxy is usable.
    func start() async throws
    func stop() async
    /// Drops existing circuits so new connections use a fresh path.
    func requestNewIdentity() async throws
    /// Exit relays that allow HTTPS, per lower-case country code. Follows the current
    /// Tor consensus, so it changes while Tor runs.
    var exitCountries: [String: Int] { get }
    /// Proxy settings for a new Tor tab, `nil` unless `status` is `.ready`.
    func endpointForNewTab(exitCountry: String?) -> TorProxyEndpoint?
    /// The circuit last used by the tab with this isolation key.
    func route(for isolationKey: String) -> TorRoute?
    /// Why the last connection of that tab failed, e.g. no exit in the chosen country.
    func connectionError(for isolationKey: String) -> String?
}

/// Stand-in until Arti is integrated. Never ready, so Tor tabs cannot be opened.
@Observable
final class UnavailableTorService: TorService {
    private(set) var status: TorStatus = .unavailable

    func start() async throws { throw TorServiceError.notIntegrated }
    func stop() async {}
    func requestNewIdentity() async throws { throw TorServiceError.notIntegrated }
    var exitCountries: [String: Int] { [:] }
    func endpointForNewTab(exitCountry: String?) -> TorProxyEndpoint? { nil }
    func route(for isolationKey: String) -> TorRoute? { nil }
    func connectionError(for isolationKey: String) -> String? { nil }
}
