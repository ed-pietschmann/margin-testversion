# Was Margin speichert und sendet

Stand: Version 1.0. Margin hat kein Konto, keine Analyse-Werkzeuge und keinen eigenen Server. An Pilcr werden keine Nutzerdaten gesendet.

## Nur auf deinem Mac

- die letzten 24 besuchten Seiten, Favoriten, Arbeitsbereiche und Einstellungen
- Cookies und Website-Daten normaler Tabs
- wie viel Margin blockiert hat, als Zahl und ohne die Seiten dazu
- pro Seite: gemerkter Zoom, ausgeblendete Elemente und „Cookies immer ablehnen“
- Filterlisten und der Zustand des Tor-Netzes

Inkognito- und Tor-Tabs kommen nicht in den Verlauf, ihre Cookies verschwinden mit dem Tab. Verlauf und Website-Daten löschst du unter Einstellungen → Datenschutz.

## Verbindungen zu anderen

| Wann | Wohin | Was |
|---|---|---|
| Du öffnest eine Seite | die Website und alles, was sie einbindet und Margin nicht blockiert | wie bei jedem Browser, auch deine IP-Adresse (in Tor-Tabs die des Tor-Ausgangs) |
| Du suchst | deine Suchmaschine, voreingestellt DuckDuckGo | die Suchbegriffe |
| Etwa alle zwei Tage | easylist.to | Abruf der Filterlisten |
| Du übersetzt online (abschaltbar, voreingestellt an) | translate.googleapis.com | der Text der Seite; nie aus Inkognito- oder Tor-Tabs |
| Du klickst auf „Domain-Alter prüfen“ | rdap.org und die zuständige Registrierungsstelle | der Domainname |
| Du öffnest einen Tor-Tab | das Tor-Netz | der Datenverkehr dieses Tabs |

WebKit, der Browser-Kern von macOS, prüft Seiten zusätzlich auf Betrugsversuche. Dafür gelten die Datenschutzhinweise von Apple.

Übersetzt du nicht auf Knopfdruck, sondern automatisch, geht bei eingeschalteter Online-Übersetzung der Text jeder fremdsprachigen Seite an Google.
