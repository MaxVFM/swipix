import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:photo_manager/photo_manager.dart';

import 'album_screen.dart';
import 'gallery.dart';
import 'settings_screen.dart';
import 'swipe_screen.dart';
import 'update_banner.dart';
import 'updater.dart';

const brand = Color(0xFF6C4DF6);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('de');
  runApp(const SwipixApp());
}

class SwipixApp extends StatelessWidget {
  const SwipixApp({super.key});

  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness b) => ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: brand, brightness: b),
        );
    return MaterialApp(
      title: 'Swipix',
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      locale: const Locale('de'),
      supportedLocales: const [Locale('de')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final _gallery = Gallery();
  Grouping _grouping = Grouping.month;
  bool? _hasAccess;
  bool _limited = false;
  bool _loading = true;
  int _done = 0, _total = 0;

  Future<void>? _refreshing;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
    Updater.instance.checkInBackground();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) Updater.instance.checkInBackground();
  }

  /// Zeigt sofort die gespeicherte Liste und gleicht danach im Hintergrund ab.
  Future<void> _start() async {
    final state = await _gallery.requestAccess();
    final access = state.hasAccess;
    if (access) await _gallery.loadCache();
    if (!mounted) return;
    setState(() {
      _hasAccess = access;
      _limited = state == PermissionState.limited;
    });
    if (access) await _refresh();
  }

  Future<void> _refresh() => _refreshing ??= () async {
        setState(() => _loading = true);
        try {
          await _gallery.refresh(
            onProgress: (done, total) {
              if (mounted) {
                setState(() {
                  _done = done;
                  _total = total;
                });
              }
            },
          );
        } finally {
          _refreshing = null;
          if (mounted) setState(() => _loading = false);
        }
      }();

  Future<void> _open(PhotoGroup group) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => SwipeScreen(gallery: _gallery, group: group)),
    );
    // Die Galerie hat Löschen/Verschieben/Behalten schon übernommen.
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Swipix'),
        actions: [
          if (_hasAccess == true)
            IconButton(
              tooltip: 'Fotoalbum',
              icon: Badge.count(
                count: _gallery.album.length,
                isLabelVisible: _gallery.album.isNotEmpty,
                child: const Icon(Icons.photo_album_outlined),
              ),
              onPressed: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => AlbumScreen(gallery: _gallery)),
                );
                if (mounted) setState(() {});
              },
            ),
          IconButton(
            tooltip: 'Einstellungen',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SettingsScreen()),
            ),
          ),
        ],
      ),
      body: _body(),
    );
  }

  Widget _body() {
    if (_hasAccess == null || (_loading && _gallery.isEmpty)) return _loadingView();
    if (_hasAccess != true) {
      return _message(
        Icons.photo_library_outlined,
        'Swipix braucht Zugriff auf deine Fotos und Videos.',
        FilledButton(
          onPressed: () async {
            await PhotoManager.openSetting();
            _start();
          },
          child: const Text('Zugriff erlauben'),
        ),
      );
    }
    final groups = _gallery.groups(_grouping);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: SegmentedButton<Grouping>(
            segments: const [
              ButtonSegment(value: Grouping.month, label: Text('Monate'), icon: Icon(Icons.calendar_month)),
              ButtonSegment(value: Grouping.folder, label: Text('Ordner'), icon: Icon(Icons.folder_outlined)),
            ],
            selected: {_grouping},
            onSelectionChanged: (s) => setState(() => _grouping = s.first),
          ),
        ),
        const UpdateBanner(),
        if (_limited) _limitedBanner(),
        if (_loading) LinearProgressIndicator(value: _total == 0 ? null : _done / _total, minHeight: 2),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _refresh,
            child: groups.isEmpty
                ? ListView(children: [
                    _message(Icons.photo_library_outlined, 'Keine Fotos gefunden.', null),
                  ])
                : ListView.builder(
                    itemCount: groups.length,
                    itemBuilder: (_, i) => _GroupTile(
                      key: ValueKey('${_grouping.name}/${groups[i].title}/${groups[i].open.length}'),
                      group: groups[i],
                      onTap: () => _open(groups[i]),
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  /// Android 14+: Nur ausgewählte Fotos freigegeben, die übrigen sieht Swipix nicht.
  Widget _limitedBanner() => Card.filled(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        child: ListTile(
          leading: const Icon(Icons.lock_outline),
          title: const Text('Nur ausgewählte Fotos freigegeben'),
          subtitle: const Text('Swipix sieht deshalb nicht alle Fotos. Tippe, um „Alle zulassen“ zu wählen.'),
          onTap: () async {
            await PhotoManager.openSetting();
            _start();
          },
        ),
      );

  Widget _loadingView() {
    final t = Theme.of(context).textTheme;
    final fraction = _total == 0 ? null : _done / _total;
    final n = NumberFormat.decimalPattern('de');
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 48),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: Image.asset('assets/logo/swipix_logo.png', width: 96, height: 96),
            ),
            const SizedBox(height: 32),
            Text(_hasAccess == null ? 'Galerie wird geöffnet …' : 'Fotos werden geladen …', style: t.titleMedium),
            const SizedBox(height: 16),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(value: fraction, minHeight: 8),
            ),
            const SizedBox(height: 8),
            Text(
              _total == 0 ? '' : '${n.format(_done)} von ${n.format(_total)}',
              style: t.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _message(IconData icon, String text, Widget? action) => Padding(
        padding: const EdgeInsets.all(48),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 64, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 16),
            Text(text, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
            if (action != null) ...[const SizedBox(height: 24), action],
          ],
        ),
      );
}

class _GroupTile extends StatefulWidget {
  const _GroupTile({super.key, required this.group, required this.onTap});
  final PhotoGroup group;
  final VoidCallback onTap;

  @override
  State<_GroupTile> createState() => _GroupTileState();
}

class _GroupTileState extends State<_GroupTile> {
  late final _thumb = (widget.group.done ? widget.group.all : widget.group.open)
      .first
      .thumbnailDataWithSize(const ThumbnailSize.square(168));

  /// Erledigte Gruppen bleiben sichtbar, ausgegraut mit Haken; antippen sortiert sie erneut.
  @override
  Widget build(BuildContext context) {
    final group = widget.group;
    final total = group.all.length, open = group.open.length;
    final cs = Theme.of(context).colorScheme;
    return ListTile(
      onTap: widget.onTap,
      leading: Opacity(
        opacity: group.done ? 0.4 : 1,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox.square(
            dimension: 56,
            child: FutureBuilder(
              future: _thumb,
              builder: (_, s) => s.data == null
                  ? ColoredBox(color: cs.surfaceContainerHighest)
                  : Image.memory(s.data!, fit: BoxFit.cover),
            ),
          ),
        ),
      ),
      title: Text(group.title, style: group.done ? TextStyle(color: cs.onSurfaceVariant) : null),
      subtitle: Text(switch (open) {
        0 => total == 1 ? 'Erledigt · 1 Foto' : 'Erledigt · $total Fotos',
        _ when open == total => open == 1 ? '1 neues Foto' : '$open neue Fotos',
        _ => '$open neu von $total',
      }),
      trailing: group.done
          ? const Icon(Icons.check_circle_rounded, color: Color(0xFF22C55E))
          : const Icon(Icons.chevron_right),
    );
  }
}
