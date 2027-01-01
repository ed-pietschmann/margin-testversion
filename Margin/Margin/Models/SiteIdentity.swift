import Foundation
import Security

/// What Margin can tell about a site without asking anyone: the certificate (who issued it,
/// whether it names an organization, how long it is valid) and warning signs in the address.
struct SiteIdentity {
    let host: String
    let isSecure: Bool
    /// Organization named in the certificate (OV/EV certificates only).
    let organization: String?
    let issuer: String?
    let validFrom: Date?
    let validUntil: Date?
    /// Warning signs in the address itself, in plain words.
    let warnings: [String]

    init(host: String, isSecure: Bool, trust: SecTrust?) {
        self.host = host
        self.isSecure = isSecure
        var organization: String?
        var issuer: String?
        var validFrom: Date?
        var validUntil: Date?
        if let trust, let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first {
            let keys = [kSecOIDX509V1SubjectName, kSecOIDX509V1IssuerName,
                        kSecOIDX509V1ValidityNotBefore, kSecOIDX509V1ValidityNotAfter] as CFArray
            if let values = SecCertificateCopyValues(leaf, keys, nil) as? [CFString: [CFString: Any]] {
                organization = Self.field(kSecOIDOrganizationName, in: values[kSecOIDX509V1SubjectName])
                issuer = Self.field(kSecOIDOrganizationName, in: values[kSecOIDX509V1IssuerName])
                    ?? Self.field(kSecOIDCommonName, in: values[kSecOIDX509V1IssuerName])
                validFrom = Self.date(values[kSecOIDX509V1ValidityNotBefore])
                validUntil = Self.date(values[kSecOIDX509V1ValidityNotAfter])
            }
        }
        self.organization = organization
        self.issuer = issuer
        self.validFrom = validFrom
        self.validUntil = validUntil
        self.warnings = Self.warnings(for: host, isSecure: isSecure)
    }

    /// The part of the host people should read: "login.example.co.uk" → "example.co.uk".
    var registrableDomain: String {
        let labels = host.lowercased().split(separator: ".")
        guard labels.count > 2 else { return host.lowercased() }
        let secondLevel: Set<String> = ["co", "com", "org", "net", "gov", "ac", "edu", "or", "ne", "gv"]
        let take = secondLevel.contains(String(labels[labels.count - 2])) ? 3 : 2
        return labels.suffix(take).joined(separator: ".")
    }

    private static func warnings(for host: String, isSecure: Bool) -> [String] {
        var result: [String] = []
        let lower = host.lowercased()
        if !isSecure {
            result.append(String(localized: "Die Verbindung ist nicht verschlüsselt."))
        }
        if lower.split(separator: ".").contains(where: { $0.hasPrefix("xn--") }) {
            result.append(String(localized: "Die Adresse enthält Sonderzeichen, die echten Namen ähneln können. Typisch für Betrugsseiten."))
        }
        if lower.allSatisfy({ $0.isNumber || $0 == "." || $0 == ":" }) {
            result.append(String(localized: "Statt eines Namens steht hier eine nackte IP-Adresse."))
        }
        let brands = ["paypal", "amazon", "apple", "google", "microsoft", "sparkasse", "volksbank",
                      "postbank", "deutsche-bank", "commerzbank", "dhl", "netflix", "ebay", "facebook", "instagram"]
        let domain = lower.split(separator: ".").suffix(2).joined(separator: ".")
        for brand in brands where lower.contains(brand) && !domain.hasPrefix(brand + ".") {
            result.append(String(localized: "Der Name „\(brand)“ steht in der Adresse, die Seite gehört aber zu \(domain). Vorsicht bei Logins."))
            break
        }
        if lower.split(separator: ".").count > 4 {
            result.append(String(localized: "Ungewöhnlich lange Adresse mit vielen Teilen."))
        }
        return result
    }

    private static func field(_ oid: CFString, in property: [CFString: Any]?) -> String? {
        guard let entries = property?[kSecPropertyKeyValue] as? [[CFString: Any]] else { return nil }
        return entries.first { ($0[kSecPropertyKeyLabel] as? String) == (oid as String) }?[kSecPropertyKeyValue] as? String
    }

    private static func date(_ property: [CFString: Any]?) -> Date? {
        guard let value = property?[kSecPropertyKeyValue] else { return nil }
        if let number = value as? NSNumber {
            return Date(timeIntervalSinceReferenceDate: number.doubleValue)
        }
        return value as? Date
    }
}
