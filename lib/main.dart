import 'package:flutter/material.dart';

import 'group_screen.dart';
import 'library.dart';
import 'logic.dart';

void main() => runApp(const MyApp());

class MyApp extends StatelessWidget {
  const MyApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'EXIFixer',
        theme: ThemeData(colorSchemeSeed: Colors.teal),
        darkTheme: ThemeData(colorSchemeSeed: Colors.teal, brightness: Brightness.dark),
        home: const HomeScreen(),
      );
}

enum SortMode { oldest, newest, most, fewest }

const sortLabels = {
  SortMode.oldest: 'Date: oldest first',
  SortMode.newest: 'Date: newest first',
  SortMode.most: 'Size: most items first',
  SortMode.fewest: 'Size: fewest items first',
};

const presets = {
  'Camera': '$storage/DCIM/Camera',
  'WhatsApp Images': '$storage/Android/media/com.whatsapp/WhatsApp/Media/WhatsApp Images',
  'WhatsApp Video': '$storage/Android/media/com.whatsapp/WhatsApp/Media/WhatsApp Video',
  'Test folder': '$storage/DCIM/DateTest',
};

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  SortMode sort = SortMode.oldest;
  bool access = false;
  String? busy;
  List<String> folders = [];
  List<Item> items = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Re-check after returning from the Android permission screen.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !access) start();
  }

  Future<void> start() async {
    access = await channel.invokeMethod<bool>('hasAccess') ?? false;
    folders = (await channel.invokeListMethod<String>('getFolders')) ?? [];
    await loadHidden();
    if (!mounted) return;
    setState(() {});
    if (access && folders.isNotEmpty) await rescan();
  }

  Future<void> rescan() async {
    if (busy != null) return;
    setState(() => busy = 'Looking for photos…');
    try {
      final found = await scan(folders, (done, total) {
        if (mounted) setState(() => busy = 'Reading $done of $total…');
      });
      if (mounted) setState(() => items = found);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
    if (mounted) setState(() => busy = null);
  }

  Future<void> chooseFolders() async {
    final chosen = {...folders};
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, redraw) => AlertDialog(
          title: const Text('Folders to fix'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final path in {...presets.values, ...chosen})
                CheckboxListTile(
                  title: Text(path.split('/').last),
                  subtitle: Text(path.replaceFirst('$storage/', '')),
                  value: chosen.contains(path),
                  onChanged: (v) => redraw(() => v! ? chosen.add(path) : chosen.remove(path)),
                ),
              OutlinedButton.icon(
                icon: const Icon(Icons.create_new_folder),
                label: const Text('Add another folder…'),
                onPressed: () async {
                  final path = await channel.invokeMethod<String>('pickFolder');
                  if (path != null) redraw(() => chosen.add(path));
                },
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Scan')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    folders = chosen.toList();
    await channel.invokeMethod('setFolders', {'folders': folders});
    await rescan();
  }

  List<Widget> groupTiles(Status status, Map<String, int> counts) {
    final keys = counts.keys.toList()
      ..sort((a, b) => switch (sort) {
            SortMode.oldest => a.compareTo(b),
            SortMode.newest => b.compareTo(a),
            SortMode.most => counts[b]! != counts[a]! ? counts[b]! - counts[a]! : a.compareTo(b),
            SortMode.fewest => counts[a]! != counts[b]! ? counts[a]! - counts[b]! : a.compareTo(b),
          });
    return [
      for (final key in keys)
        ListTile(
          title: Text(key.isEmpty ? (status == Status.hidden ? 'Hidden items' : 'No date found') : key),
          subtitle: Text('${counts[key]} items'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            final restored = await Navigator.push<bool>(context,
                MaterialPageRoute(builder: (_) => GroupScreen(items, status, key)));
            if (restored == true) {
              await rescan(); // restored items need sorting into groups again
            } else if (mounted) {
              setState(() {});
            }
          },
        )
    ];
  }

  Widget section(String title, Status status, {bool open = false}) {
    final counts = <String, int>{};
    for (final i in items.where((i) => i.status == status)) {
      final key = keyOf(i);
      counts[key] = (counts[key] ?? 0) + 1;
    }
    final total = counts.values.fold(0, (a, b) => a + b);
    return ExpansionTile(
      key: PageStorageKey(title),
      title: Text('$title ($total)'),
      initiallyExpanded: open,
      children: groupTiles(status, counts),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Widget body;
    if (!access) {
      body = Center(
        child: FilledButton(
          onPressed: () => channel.invokeMethod('askAccess'),
          child: const Text('Allow file access'),
        ),
      );
    } else if (busy != null) {
      body = Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(busy!),
        ]),
      );
    } else if (folders.isEmpty) {
      body = Center(
          child: FilledButton(onPressed: chooseFolders, child: const Text('Choose folders')));
    } else {
      body = ListView(children: [
        section('To fix', Status.group, open: true),
        section('No date', Status.manual),
        section('Fixed', Status.done),
        section('Hidden', Status.hidden),
        ListTile(title: Text('${items.where((i) => i.status == Status.ok).length} already fine')),
      ]);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('EXIFixer'), actions: [
        if (access && busy == null) ...[
          PopupMenuButton<SortMode>(
            icon: const Icon(Icons.sort),
            tooltip: 'Sort groups',
            initialValue: sort,
            onSelected: (m) => setState(() => sort = m),
            itemBuilder: (_) => [
              for (final m in SortMode.values)
                PopupMenuItem(value: m, child: Text(sortLabels[m]!)),
            ],
          ),
          IconButton(onPressed: chooseFolders, icon: const Icon(Icons.folder), tooltip: 'Folders'),
          IconButton(onPressed: rescan, icon: const Icon(Icons.refresh), tooltip: 'Rescan'),
        ]
      ]),
      body: body,
    );
  }
}

/// Which group an item belongs to.
String keyOf(Item i) => switch (i.status) {
      Status.group => i.day!,
      Status.done => dayKey(i.when!),
      _ => '',
    };
