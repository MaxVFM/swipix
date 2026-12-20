import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:photo_manager/photo_manager.dart';

import 'gallery.dart';
import 'settings_screen.dart';
import 'swipe_screen.dart';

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

class _HomeScreenState extends State<HomeScreen> {
  final _gallery = Gallery();
  Grouping _grouping = Grouping.month;
  bool? _hasAccess;
  bool _loading = true;
  int _done = 0, _total = 0;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    final access = await _gallery.requestAccess();
    if (access) {
      await _gallery.load(
        onProgress: (done, total) {
          if (mounted) {
            setState(() {
              _done = done;
              _total = total;
            });
          }
        },
      );
    }
    if (mounted) {
      setState(() {
        _hasAccess = access;
        _loading = false;
      });
    }
  }

  Future<void> _open(PhotoGroup group) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => SwipeScreen(gallery: _gallery, group: group)),
    );
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Swipix'),
        actions: [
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
    if (_loading && (_hasAccess == null || _gallery.isEmpty)) return _loadingView();
    if (_hasAccess != true) {
      return _message(
        Icons.photo_library_outlined,
        'Swipix braucht Zugriff auf deine Fotos und Videos.',
        FilledButton(
          onPressed: () async {
            await PhotoManager.openSetting();
            _reload();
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
        if (_loading) const LinearProgressIndicator(),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _reload,
            child: groups.isEmpty
                ? ListView(children: [
                    _message(Icons.celebration_outlined, 'Alles sortiert! Keine neuen Fotos.', null),
                  ])
                : ListView.builder(
                    itemCount: groups.length,
                    itemBuilder: (_, i) => _GroupTile(
                      key: ValueKey(groups[i].assets.first.id),
                      group: groups[i],
                      onTap: () => _open(groups[i]),
                    ),
                  ),
          ),
        ),
      ],
    );
  }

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
  late final _thumb = widget.group.assets.first.thumbnailDataWithSize(const ThumbnailSize.square(168));

  @override
  Widget build(BuildContext context) {
    final group = widget.group;
    final n = group.assets.length;
    return ListTile(
      onTap: widget.onTap,
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox.square(
          dimension: 56,
          child: FutureBuilder(
            future: _thumb,
            builder: (_, s) => s.data == null
                ? ColoredBox(color: Theme.of(context).colorScheme.surfaceContainerHighest)
                : Image.memory(s.data!, fit: BoxFit.cover),
          ),
        ),
      ),
      title: Text(group.title),
      subtitle: Text(n == 1 ? '1 neues Foto' : '$n neue Fotos'),
      trailing: const Icon(Icons.chevron_right),
    );
  }
}
