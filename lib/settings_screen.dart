import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

import 'reminders.dart';
import 'update_banner.dart';
import 'updater.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> with WidgetsBindingObserver {
  ReminderSettings? _s;
  bool _canManageMedia = false;

  static const _weekdays = ['Montag', 'Dienstag', 'Mittwoch', 'Donnerstag', 'Freitag', 'Samstag', 'Sonntag'];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ReminderSettings.load().then((s) => setState(() => _s = s));
    _checkManageMedia();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Nach Rückkehr aus den Android-Einstellungen neu prüfen.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkManageMedia();
  }

  Future<void> _checkManageMedia() async {
    final can = await PhotoManager.canManageMedia();
    if (mounted) setState(() => _canManageMedia = can);
  }

  Future<void> _update(void Function(ReminderSettings s) change) async {
    final s = _s!;
    setState(() => change(s));
    await s.save();
    final ok = await Reminders.schedule(s);
    if (!ok && mounted) {
      setState(() => s.frequency = Frequency.off);
      await s.save();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Benachrichtigungen sind nicht erlaubt. Bitte in den Android-Einstellungen aktivieren.'),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    return Scaffold(
      appBar: AppBar(title: const Text('Einstellungen')),
      body: s == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              children: [
                const ListTile(title: Text('Erinnerung'), subtitle: Text('Regelmäßig an neue Fotos erinnern')),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: SegmentedButton<Frequency>(
                    segments: const [
                      ButtonSegment(value: Frequency.off, label: Text('Aus')),
                      ButtonSegment(value: Frequency.weekly, label: Text('Wöchentlich')),
                      ButtonSegment(value: Frequency.monthly, label: Text('Monatlich')),
                    ],
                    selected: {s.frequency},
                    onSelectionChanged: (v) => _update((s) => s.frequency = v.first),
                  ),
                ),
                if (s.frequency == Frequency.weekly)
                  ListTile(
                    leading: const Icon(Icons.today_outlined),
                    title: const Text('Wochentag'),
                    trailing: DropdownButton<int>(
                      value: s.weekday,
                      items: [
                        for (var d = 1; d <= 7; d++) DropdownMenuItem(value: d, child: Text(_weekdays[d - 1])),
                      ],
                      onChanged: (v) => _update((s) => s.weekday = v!),
                    ),
                  ),
                if (s.frequency == Frequency.monthly)
                  ListTile(
                    leading: const Icon(Icons.today_outlined),
                    title: const Text('Tag im Monat'),
                    trailing: DropdownButton<int>(
                      value: s.dayOfMonth,
                      items: [for (var d = 1; d <= 28; d++) DropdownMenuItem(value: d, child: Text('$d.'))],
                      onChanged: (v) => _update((s) => s.dayOfMonth = v!),
                    ),
                  ),
                if (s.frequency != Frequency.off)
                  ListTile(
                    leading: const Icon(Icons.schedule),
                    title: const Text('Uhrzeit'),
                    trailing: Text(s.time.format(context)),
                    onTap: () async {
                      final t = await showTimePicker(context: context, initialTime: s.time);
                      if (t != null) _update((s) => s.time = t);
                    },
                  ),
                const Divider(height: 32),
                ListTile(
                  leading: Icon(_canManageMedia ? Icons.verified_outlined : Icons.speed),
                  title: const Text('Ohne Rückfrage speichern'),
                  subtitle: Text(_canManageMedia
                      ? 'Aktiv: Löschen und Verschieben laufen ohne System-Bestätigung.'
                      : 'Android fragt sonst bei jedem Speichern nach. Tippen, um „Medienverwaltung“ zu erlauben.'),
                  onTap: _canManageMedia ? null : PhotoManager.requestManageMedia,
                ),
                const Divider(height: 32),
                ListenableBuilder(
                  listenable: Updater.instance,
                  builder: (context, _) {
                    final u = Updater.instance;
                    return Column(
                      children: [
                        ListTile(
                          leading: const Icon(Icons.system_update_outlined),
                          title: const Text('App-Updates'),
                          subtitle: Text([
                            if (u.installed != null) 'Installiert: ${u.installed!.version}',
                            switch (u.state) {
                              UpdateState.checking => 'Suche …',
                              UpdateState.upToDate => 'Aktuell',
                              UpdateState.error => u.error ?? 'Fehler',
                              _ when u.updateAvailable => 'Version ${u.latest!.versionName} verfügbar',
                              _ => '',
                            },
                          ].where((t) => t.isNotEmpty).join(' · ')),
                          trailing: IconButton(
                            tooltip: 'Nach Updates suchen',
                            onPressed: u.state == UpdateState.checking ? null : u.check,
                            icon: const Icon(Icons.refresh),
                          ),
                        ),
                        const UpdateBanner(),
                        SwitchListTile(
                          secondary: const Icon(Icons.wifi),
                          title: const Text('Nur im WLAN automatisch laden'),
                          value: u.wifiOnly,
                          onChanged: u.setWifiOnly,
                        ),
                        const ChangelogList(),
                      ],
                    );
                  },
                ),
                const Divider(height: 32),
                const ListTile(
                  leading: Icon(Icons.info_outline),
                  title: Text('Gelöschte Fotos'),
                  subtitle: Text('Landen im Android-Papierkorb und können dort ca. 30 Tage lang '
                      'wiederhergestellt werden.'),
                ),
              ],
            ),
    );
  }
}
