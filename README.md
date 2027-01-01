# Margin

Der ruhige Browser für den Mac, von **[Pilcr](https://pilcr.com)**. Margin blockiert Werbung und Tracker von selbst, öffnet auf Wunsch Tor-Tabs und braucht kein Konto.

**[Margin für Mac herunterladen](https://github.com/ed-pietschmann/margin/releases/latest/download/Margin.dmg)** · Mac mit Apple Silicon (M1 oder neuer) · macOS 14 oder neuer

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Bilder/margin-amber-dunkel.webp">
  <img src="Bilder/margin-amber-hell.webp" alt="Die Startseite von Margin mit Suchfeld, Favoriten und zuletzt besuchten Seiten">
</picture>

## Von Pilcr

Margin ist neben dem SDK Imprint eines der ersten beiden Produkte von [Pilcr](https://pilcr.com). Pilcr entwickelt Software, die Menschen an den Werbeeinnahmen beteiligt, die ihre Aufmerksamkeit erzeugt: Die Hälfte soll an die Person gehen, die eine Anzeige sieht. Entwickelt wird in Deutschland, Anbieter ist die Pilcr LLC in den USA.

In Margin 1.0 ist diese Beteiligung noch nicht enthalten. Die erste Version zeigt keine eigene Werbung und ist einfach ein Browser. Wie es weitergeht, steht auf [pilcr.com](https://pilcr.com).

## Installieren

1. `Margin.dmg` öffnen und **Margin** in den Ordner **Programme** ziehen.
2. Margin aus „Programme“ starten und die Meldung mit „Fertig“ schließen.
3. **Systemeinstellungen → Datenschutz & Sicherheit** öffnen, nach unten scrollen und bei Margin auf **„Dennoch öffnen“** klicken.

Das ist nur einmal nötig.

## Was Margin kann

### Schutz

- **Werbung und Tracker blockieren**, mit EasyList und EasyPrivacy. Das Schild oben rechts zeigt, was blockiert wurde.
- **Tor-Tabs** mit eigener Verbindung pro Tab, wählbarem Ausgangsland und `.onion`-Seiten. Ohne Tor-Verbindung laden sie nichts.
- **Inkognito-Tabs**, die nach dem Schließen nichts behalten.
- **Cookie-Banner ablehnen**, auf Klick oder automatisch.
- **Warnung vor unverschlüsselten Seiten.** Öffnen kann man sie trotzdem.

![Ein Tor-Tab in Margin, der Fensterrahmen ist violett](Bilder/margin-tor.webp)

### Ordnung

- **Zwei Seiten nebeneinander:** über einen anderen Tab fahren und auf das geteilte Rechteck klicken.
- **Arbeitsbereiche und Ordner** für viele Tabs, dazu Favoriten in der Seitenleiste.
- **Tabs schlafen legen**, um Speicher zu sparen.

![Zwei Seiten nebeneinander in Margin](Bilder/margin-geteilt.webp)

<sub>Foto im Bild: Leuchtturm Roter Sand, [Walter Rademacher, bearbeitet von Lämpel](https://commons.wikimedia.org/wiki/File:Aerial_photograph_60D_2012_05_13_8760_DxO_retusche.jpg), [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0)</sub>

### Werkzeuge

- **Seiten übersetzen**, online oder nur auf dem Mac (ab macOS 15).
- **Videos schweben weiter**, wenn du den Tab wechselst.
- **Bildschirmfotos, Aufnahmen und PDF-Bearbeitung** sind eingebaut.
- **Elemente ausblenden**, die auf einer Seite stören.

### Neun Farben, hell und dunkel

Jeder Arbeitsbereich bekommt seine eigene Farbe: Pilcr-Amber, Blau, Türkis, Grün, Gelb, Orange, Rot, Pink oder Grau.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Bilder/margin-alle-farben-dunkel.webp">
  <img src="Bilder/margin-alle-farben-hell.webp" alt="Margin in allen neun Farben">
</picture>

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

Fehler und Ideen gern als [Issue](https://github.com/ed-pietschmann/margin/issues). Sicherheitslücken bitte [vertraulich melden](SECURITY.md).

Alles andere: [Kontakt zu Pilcr](https://pilcr.com/kontakt/index.html) · [Impressum](https://pilcr.com/impressum/index.html)
