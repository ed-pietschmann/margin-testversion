# Sicherheitslücken melden

Bitte melde Sicherheitslücken nicht als öffentliches Issue, sondern vertraulich über GitHub: [Lücke melden](https://github.com/ed-pietschmann/margin-testversion/security/advisories/new).

Hilfreich sind die Margin-Version, die macOS-Version und die Schritte, mit denen sich das Problem zeigt.

Besonders wichtig sind uns Fehler, durch die

- ein Tor-Tab an Tor vorbei Verbindungen aufbaut oder die echte IP-Adresse verrät,
- Inkognito- oder Tor-Tabs etwas dauerhaft speichern,
- eine Website aus der Seite heraus auf Margin oder den Mac zugreifen kann.

Sicherheitsupdates gibt es nur für die neueste Version.

## Stand der Prüfung

Margin wurde bisher nicht von unabhängiger Seite geprüft und hat keine automatischen Tests. Die App läuft in der App-Sandbox von macOS, ist aber noch nicht mit einer Apple-Entwickler-ID signiert oder notarisiert.

Margin aktualisiert sich nicht selbst. Neue Versionen erscheinen unter [Releases](https://github.com/ed-pietschmann/margin-testversion/releases).
