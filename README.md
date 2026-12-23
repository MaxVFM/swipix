# Swipix – Galerie aufräumen per Wischgeste

Android-App (Flutter), um die Fotos der Galerie monats- oder ordnerweise durchzugehen:

- **← links**: in den Papierkorb (Android-Papierkorb, ca. 30 Tage wiederherstellbar)
- **→ rechts**: behalten (taucht danach nicht mehr als „neu“ auf)
- **↑ oben**: in einen Ordner verschieben (Ordner als Schnellauswahl-Buttons, auch neuer Ordner)
- Oben links **Abbrechen**, oben rechts **Rückgängig** und **Speichern**; am Ende einer Gruppe **Bestätigen**
- **Album**: Fotos beim Sortieren fürs Fotoalbum sammeln, später auswählen und als Originale nach `Pictures/Swipix Fotoalbum` kopieren (keine Neukomprimierung, Dateinamen nach Aufnahmezeit)
- Wöchentliche oder monatliche Erinnerung (Einstellungen)

Ohne Rückfrage bei jedem Speichern: in den Einstellungen „Medienverwaltung“ erlauben.

Voraussetzung: Android 11+. Alles läuft lokal auf dem Gerät, es werden keine Fotos hochgeladen.

## Bauen

```powershell
flutter run            # auf angeschlossenem Handy
flutter build apk      # build/app/outputs/flutter-apk/app-release.apk
```

Logo: `assets/logo/` – Icons neu erzeugen mit `dart run flutter_launcher_icons`.
