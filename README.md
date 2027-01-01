# Margin

Ein ruhiger Browser für den Mac, von Pilcr. Margin blockiert Werbung und Tracker von selbst, öffnet auf Wunsch echte Tor-Tabs und braucht kein Konto.

**[Margin für Mac herunterladen](https://github.com/ed-pietschmann/margin-testversion/releases/latest/download/Margin.dmg)** · Apple Silicon (M1 oder neuer) · macOS 14 oder neuer

## Installieren

1. `Margin.dmg` öffnen und **Margin** in den Ordner **Programme** ziehen.
2. Margin aus „Programme“ starten und die Meldung mit „Fertig“ schließen.
3. **Systemeinstellungen → Datenschutz & Sicherheit** öffnen, nach unten scrollen und bei Margin auf **„Dennoch öffnen“** klicken.

Das ist nur einmal nötig.

## Was Margin kann

- **Werbung und Tracker blockieren**, mit EasyList und EasyPrivacy. Das Schild oben rechts zeigt, was blockiert wurde.
- **Tor-Tabs** mit eigener Verbindung pro Tab, wählbarem Ausgangsland und `.onion`-Seiten. Ohne Tor-Verbindung laden sie nichts.
- **Inkognito-Tabs**, die nach dem Schließen nichts behalten.
- **Cookie-Banner** ablehnen, auf Klick oder automatisch.
- **Warnung vor unverschlüsselten Seiten.** Öffnen kann man sie trotzdem.
- **Seiten übersetzen**, online oder nur auf dem Mac (ab macOS 15).
- **Videos schweben weiter**, wenn du den Tab wechselst.
- **Arbeitsbereiche, Ordner und geteilte Ansicht** für viele Tabs.
- **Bildschirmfotos, Aufnahmen und PDF-Bearbeitung** sind eingebaut.
- **Elemente ausblenden**, die auf einer Seite stören.

## Datenschutz

Margin sendet keine Nutzerdaten an Pilcr. Was auf dem Mac gespeichert wird und wann andere Dienste angefragt werden, steht in [DATENSCHUTZ.md](DATENSCHUTZ.md).

Margin 1.0 zeigt keine eigene Werbung. Im Quellcode gibt es eine abgeschaltete Anzeigenfläche mit erfundenen Beispielen (`MarginAds.isAvailable = false`).

## Quellcode ansehen

Der Quellcode ist öffentlich, damit jeder nachsehen kann, was Margin tut.

| Ordner | Inhalt |
|---|---|
| `Margin/Margin/Views` | Oberfläche (SwiftUI) |
| `Margin/Margin/Models` | Tabs, Fenster, Favoriten, Einstellungen |
| `Margin/Margin/Services` | Blocker, Tor, Übersetzung, Downloads |
| `Margin/Tools` | Release-Skript und Tor-Helfer |

## Fehler melden

Fehler und Ideen gern als [Issue](https://github.com/ed-pietschmann/margin-testversion/issues). Sicherheitslücken bitte [vertraulich melden](SECURITY.md).
