import 'package:flutter/material.dart';

import 'updater.dart';

/// „Neue Version“: Was ist neu, Download-Fortschritt und Installieren-Knopf.
/// Unsichtbar, wenn es nichts zu tun gibt.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Updater.instance,
        builder: (context, _) {
          final u = Updater.instance;
          if (!u.updateAvailable) return const SizedBox.shrink();
          final cs = Theme.of(context).colorScheme;
          final muted = TextStyle(color: cs.onSurfaceVariant);
          final r = u.latest!;
          final (String status, Widget? action) = switch (u.state) {
            UpdateState.downloading => ('Wird heruntergeladen … ${u.progress} %', null),
            UpdateState.ready || UpdateState.installing => (
                'Heruntergeladen und geprüft.',
                FilledButton.icon(
                  onPressed: u.state == UpdateState.installing ? null : u.install,
                  icon: const Icon(Icons.install_mobile),
                  label: const Text('Installieren'),
                ),
              ),
            UpdateState.error => (
                u.error ?? 'Fehler',
                OutlinedButton(onPressed: u.download, child: const Text('Erneut versuchen')),
              ),
            _ => (
                u.wifiOnly ? 'Wird im WLAN automatisch geladen.' : 'Bereit zum Herunterladen.',
                OutlinedButton.icon(
                  onPressed: u.download,
                  icon: const Icon(Icons.download),
                  label: const Text('Jetzt laden'),
                ),
              ),
          };
          return Card.filled(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.system_update, color: cs.primary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Neue Version ${r.versionName}',
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  for (final p in u.pending)
                    if (p.notes.isNotEmpty) ...[
                      if (u.pending.length > 1)
                        Text(p.versionName, style: const TextStyle(fontWeight: FontWeight.w600)),
                      ReleaseNotes(p.notes),
                      const SizedBox(height: 6),
                    ],
                  if (u.state == UpdateState.downloading) ...[
                    const SizedBox(height: 6),
                    LinearProgressIndicator(value: u.progress / 100),
                  ],
                  const SizedBox(height: 8),
                  Text(status, style: u.state == UpdateState.error ? TextStyle(color: cs.error) : muted),
                  if (action != null) ...[const SizedBox(height: 10), action],
                ],
              ),
            ),
          );
        },
      );
}

/// Versionshinweise als Liste: eine Zeile = ein Punkt.
class ReleaseNotes extends StatelessWidget {
  const ReleaseNotes(this.notes, {super.key});
  final String notes;

  @override
  Widget build(BuildContext context) {
    final lines = [
      for (final l in notes.split('\n'))
        if (l.trim().isNotEmpty) l.trim().replaceFirst(RegExp(r'^[-*•]\s*'), '').replaceAll('**', ''),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final l in lines)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [const Text('•  '), Expanded(child: Text(l))],
            ),
          ),
      ],
    );
  }
}

/// Alle veröffentlichten Versionen, neueste zuerst, jeweils aufklappbar.
class ChangelogList extends StatelessWidget {
  const ChangelogList({super.key});

  @override
  Widget build(BuildContext context) {
    final u = Updater.instance;
    final muted = TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant);
    if (u.history.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(72, 0, 16, 16),
        child: Text('Noch nicht geladen. Tippe oben auf ↻.', style: muted),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final r in u.history)
          ExpansionTile(
            shape: const Border(),
            collapsedShape: const Border(),
            leading: Icon(r.versionCode == u.installedCode ? Icons.check_circle_outline : Icons.circle_outlined),
            title: Text('Version ${r.versionName}'),
            subtitle: r.versionCode == u.installedCode ? const Text('installiert') : null,
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            childrenPadding: const EdgeInsets.fromLTRB(72, 0, 16, 12),
            children: [r.notes.isEmpty ? Text('Keine Beschreibung', style: muted) : ReleaseNotes(r.notes)],
          ),
      ],
    );
  }
}
