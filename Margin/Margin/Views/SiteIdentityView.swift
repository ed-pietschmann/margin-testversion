import SwiftUI

/// "Seiten-Ausweis": who is behind the page, in plain words. Opens from the lock in the
/// address field. Everything comes from the certificate and the address itself; the domain
/// age is only looked up when the user asks for it.
struct SiteIdentityView: View {
    let tab: BrowserTab

    @State private var registration: RegistrationLookup.Result?
    @State private var isLookingUp = false

    var body: some View {
        if let identity = tab.siteIdentity {
            content(identity)
        } else {
            Text("Noch keine Seite geladen.")
                .font(Theme.font(13))
                .foregroundStyle(Theme.secondaryLabel)
                .padding(16)
        }
    }

    private func content(_ identity: SiteIdentity) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(statusColor(identity).opacity(0.14)).frame(width: 34, height: 34)
                    Image(systemName: statusSymbol(identity))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(statusColor(identity))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(identity.registrableDomain)
                        .font(Theme.font(15, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(statusText(identity))
                        .font(Theme.font(11))
                        .foregroundStyle(Theme.secondaryLabel)
                }
            }

            if !identity.warnings.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(identity.warnings, id: \.self) { warning in
                        Label {
                            Text(warning).fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
                        }
                        .font(Theme.font(12))
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: Theme.controlRadius).fill(Theme.warning.opacity(0.10)))
            }

            Divider()

            ZoomControl(tab: tab)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(String(localized: "Zertifikat"))
                row(String(localized: "Inhaber"), identity.organization
                    ?? String(localized: "nicht angegeben (bei den meisten Seiten normal)"))
                row(String(localized: "Ausgestellt von"), identity.issuer ?? "–")
                if let from = identity.validFrom, let until = identity.validUntil {
                    row(String(localized: "Gültig"), "\(from.formatted(date: .abbreviated, time: .omitted)) – \(until.formatted(date: .abbreviated, time: .omitted))")
                }
                if identity.host != identity.registrableDomain {
                    row(String(localized: "Volle Adresse"), identity.host)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(String(localized: "Alter der Domain"))
                registrationView(identity)
            }

            Text("Bekannte Betrugsseiten meldet Margin automatisch mit einer Warnung, bevor sie laden.")
                .font(Theme.font(11))
                .foregroundStyle(Theme.tertiaryLabel)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 320)
    }

    @ViewBuilder
    private func registrationView(_ identity: SiteIdentity) -> some View {
        if tab.kind.isTor {
            Text("In Tor-Tabs nicht verfügbar: die Abfrage würde an Tor vorbei gehen.")
                .font(Theme.font(12))
                .foregroundStyle(Theme.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
        } else if let registration {
            switch registration {
            case .registered(let date):
                let isNew = date > Calendar.current.date(byAdding: .day, value: -90, to: .now)!
                Label {
                    Text("Registriert am \(date.formatted(date: .long, time: .omitted)) (\(date.formatted(.relative(presentation: .named))))")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: isNew ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(isNew ? Theme.warning : Theme.success)
                }
                .font(Theme.font(12))
                if isNew {
                    Text("Sehr neue Domain. Betrugsseiten sind oft nur wenige Wochen alt.")
                        .font(Theme.font(11))
                        .foregroundStyle(Theme.warning)
                }
            case .unavailable:
                Text("Die Registrierungsstelle gibt dazu keine Auskunft (bei .de üblich).")
                    .font(Theme.font(12))
                    .foregroundStyle(Theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Button {
                isLookingUp = true
                Task {
                    registration = await RegistrationLookup.lookUp(identity.registrableDomain)
                    isLookingUp = false
                }
            } label: {
                if isLookingUp {
                    ProgressView().controlSize(.small)
                } else {
                    Text("Domain-Alter prüfen")
                }
            }
            .buttonStyle(.bordered)
            .disabled(isLookingUp)
            .help(String(localized: "Fragt den öffentlichen Registrierungsdienst rdap.org, wann \(identity.registrableDomain) angemeldet wurde."))
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(Theme.font(12))
                .foregroundStyle(Theme.secondaryLabel)
                .frame(width: 96, alignment: .leading)
            Text(value)
                .font(Theme.font(12))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    private func statusSymbol(_ identity: SiteIdentity) -> String {
        if !identity.isSecure { return "lock.open.fill" }
        return identity.warnings.isEmpty ? "lock.fill" : "exclamationmark.shield.fill"
    }

    private func statusColor(_ identity: SiteIdentity) -> Color {
        if !identity.isSecure || !identity.warnings.isEmpty { return Theme.warning }
        return Theme.success
    }

    private func statusText(_ identity: SiteIdentity) -> String {
        if !identity.isSecure { return String(localized: "Nicht verschlüsselt") }
        if !identity.warnings.isEmpty { return String(localized: "Verschlüsselt, aber mit Warnzeichen") }
        return String(localized: "Verschlüsselte Verbindung")
    }
}

/// Looks up when a domain was registered, via the public RDAP redirector. Only on request.
enum RegistrationLookup {
    enum Result {
        case registered(Date)
        case unavailable
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.httpCookieAcceptPolicy = .never
        return URLSession(configuration: configuration)
    }()

    static func lookUp(_ domain: String) async -> Result {
        guard let encoded = domain.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed),
              let url = URL(string: "https://rdap.org/domain/\(encoded)"),
              let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let events = json["events"] as? [[String: Any]],
              let registration = events.first(where: { ($0["eventAction"] as? String) == "registration" }),
              let dateString = registration["eventDate"] as? String else { return .unavailable }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: dateString) { return .registered(date) }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: dateString).map(Result.registered) ?? .unavailable
    }
}
