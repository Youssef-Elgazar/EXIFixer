import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'library.dart';
import 'logic.dart';
import 'main.dart';

final _rank = <String, int>{}; // your drag order, kept while the app is open
final _thumbs = <String, Future<Uint8List?>>{};

class GroupScreen extends StatefulWidget {
  const GroupScreen(this.all, this.status, this.groupKey, {super.key});
  final List<Item> all;
  final Status status;
  final String groupKey;
  @override
  State<GroupScreen> createState() => _GroupScreenState();
}

class _GroupScreenState extends State<GroupScreen> {
  final selected = <String>{};
  final scroll = ScrollController();
  bool dragging = false;
  String? progress;

  bool get isFixed => widget.status == Status.done;

  List<Item> get items {
    final list = widget.all
        .where((i) => i.status == widget.status && keyOf(i) == widget.groupKey)
        .toList();
    list.sort((a, b) {
      if (isFixed) return a.when!.compareTo(b.when!);
      final r = (_rank[a.path] ?? 1 << 30).compareTo(_rank[b.path] ?? 1 << 30);
      if (r != 0) return r;
      return a.seq != b.seq ? a.seq - b.seq : a.name.compareTo(b.name);
    });
    return list;
  }

  List<Item>? order; // on-screen order

  @override
  void initState() {
    super.initState();
    order = items;
    if (!isFixed && widget.status != Status.hidden) selected.addAll(order!.map((i) => i.path));
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  // Dragging a selected photo drags the whole selection. When everything is
  // selected (the starting state) only the dragged photo moves.
  List<Item> dragGroup(Item from) {
    final list = order!;
    final partial = selected.contains(from.path) && selected.length < list.length;
    return partial ? list.where((i) => selected.contains(i.path)).toList() : [from];
  }

  void move(Item from, Item to) {
    final list = order!;
    final group = dragGroup(from);
    if (group.contains(to)) return;
    final times = [for (final i in list) i.when]; // in time order, for fixed groups
    final forward = list.indexOf(from) < list.indexOf(to);
    setState(() {
      list.removeWhere(group.contains);
      list.insertAll(list.indexOf(to) + (forward ? 1 : 0), group);
      for (var n = 0; n < list.length; n++) {
        _rank[list[n].path] = n;
      }
    });
    if (isFixed) reapply(list, times);
  }

  // Reordering a fixed group hands the same times out again in the new order,
  // rewriting only the photos whose time changed.
  Future<void> reapply(List<Item> list, List<DateTime?> times) async {
    final changed = <Item>[], newTimes = <DateTime>[];
    for (var n = 0; n < list.length; n++) {
      if (list[n].when != times[n]) {
        changed.add(list[n]);
        newTimes.add(times[n]!);
      }
    }
    if (changed.isNotEmpty) await apply(changed, newTimes);
  }

  Future<void> apply(List<Item> chosen, List<DateTime> times) async {
    final errors = <String>[], written = <String>[];
    for (var n = 0; n < chosen.length; n++) {
      setState(() => progress = 'Fixing ${n + 1} of ${chosen.length}…');
      try {
        await writeFixed(chosen[n], times[n]);
        written.add(chosen[n].outPath);
        selected.remove(chosen[n].path);
      } catch (e) {
        errors.add('${chosen[n].name}: $e');
      }
      if (!mounted) return;
    }
    var unindexed = <String>[];
    if (written.isNotEmpty) {
      setState(() => progress = 'Updating your gallery…');
      try {
        unindexed = await verifyIndexed(written);
      } catch (_) {}
      if (!mounted) return;
    }
    setState(() {
      progress = null;
      order = items;
    });
    if (unindexed.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('${unindexed.length} saved, but your gallery has not picked '
              'them up yet. Try Rescan, or restart the gallery app.')));
    }
    if (errors.isNotEmpty) {
      await showDialog<void>(
          context: context,
          builder: (_) => AlertDialog(
              title: const Text('Some files failed'),
              content: SingleChildScrollView(child: Text(errors.join('\n')))));
    }
    if (mounted && order!.isEmpty) Navigator.pop(context);
  }

  List<Item> get picked => order!.where((i) => selected.contains(i.path)).toList();

  void refresh() {
    order = items;
    if (order!.isEmpty && mounted) Navigator.pop(context);
  }

  Future<void> discard() async {
    final chosen = picked;
    hidden.addAll(chosen.map((i) => i.path));
    await saveHidden();
    for (final i in chosen) {
      i.status = Status.hidden;
      selected.remove(i.path);
    }
    if (!mounted) return;
    setState(refresh);
  }

  Future<void> restore() async {
    hidden.removeAll(picked.map((i) => i.path));
    await saveHidden();
    if (mounted) Navigator.pop(context, true);
  }

  Future<void> remove() async {
    final chosen = picked;
    final n = chosen.length;
    String? what; // 'original', 'copy' or 'both'
    if (isFixed) {
      what = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Delete $n fixed photo${n == 1 ? '' : 's'}?'),
          content: const Text('Originals are the files in your source folders. Fixed copies '
              'are the ones in DCIM/PhotoFix. Deleting cannot be undone.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.pop(context, 'copy'),
                child: const Text('Fixed copies')),
            TextButton(
                onPressed: () => Navigator.pop(context, 'original'),
                child: const Text('Originals')),
            TextButton(
                style: TextButton.styleFrom(foregroundColor: Colors.red),
                onPressed: () => Navigator.pop(context, 'both'),
                child: const Text('Both')),
          ],
        ),
      );
    } else {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Delete $n original${n == 1 ? '' : 's'}?'),
          content: const Text('These files are deleted from your phone and this cannot be '
              'undone. Any fixed copies already made stay.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.red),
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Delete')),
          ],
        ),
      );
      if (ok == true) what = 'original';
    }
    if (what == null || !mounted) return;

    final paths = [
      for (final i in chosen) ...[
        if (what != 'copy') i.path,
        if (what != 'original') i.outPath,
      ]
    ];
    setState(() => progress = 'Deleting…');
    var failed = <String>[];
    try {
      failed = await deleteFiles(paths);
    } catch (e) {
      failed = paths;
    }
    var rescan = false;
    final gone = <Item>{};
    for (final i in chosen) {
      final originalGone = what != 'copy' && !failed.contains(i.path);
      final copyGone = what != 'original' && !failed.contains(i.outPath);
      if (originalGone) {
        gone.add(i);
      } else if (copyGone) {
        rescan = true; // the original is still there and must be sorted again
      }
    }
    widget.all.removeWhere(gone.contains);
    selected.removeAll(gone.map((i) => i.path));
    final before = hidden.length;
    hidden.removeAll(gone.map((i) => i.path));
    if (hidden.length != before) await saveHidden();
    if (!mounted) return;
    setState(() {
      progress = null;
      order = items;
    });
    if (failed.isNotEmpty) {
      await showDialog<void>(
          context: context,
          builder: (_) => AlertDialog(
              title: const Text('Could not delete'),
              content: SingleChildScrollView(
                  child: Text(failed.map((p) => p.split('/').last).join('\n')))));
    }
    if (!mounted) return;
    if (rescan) {
      Navigator.pop(context, true); // home rescans
    } else if (order!.isEmpty) {
      Navigator.pop(context);
    }
  }

  Future<void> setDate() async {
    var day = DateTime.tryParse(widget.groupKey) ?? DateTime.now();
    TimeOfDay? from, to;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(builder: (context, redraw) {
        Widget timeTile(String label, TimeOfDay? value, void Function(TimeOfDay) set) => ListTile(
              title: Text(label),
              trailing: Text(value?.format(context) ?? 'Set'),
              onTap: () async {
                final t = await showTimePicker(
                    context: context, initialTime: value ?? from ?? TimeOfDay.now());
                if (t != null) redraw(() => set(t));
              },
            );
        return SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              title: const Text('Date taken'),
              subtitle: Text(dayKey(day)),
              trailing: TextButton(
                  onPressed: () => redraw(() => day = DateTime(day.year, day.month, day.day - 1)),
                  child: const Text('− 1 day')),
              onTap: () async {
                final d = await showDatePicker(
                    context: context,
                    initialDate: day,
                    firstDate: DateTime(2000),
                    lastDate: DateTime.now());
                if (d != null) redraw(() => day = d);
              },
            ),
            timeTile('From', from, (t) => from = t),
            timeTile('To (optional)', to, (t) => to = t),
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton(
                  onPressed: from == null ? null : () => Navigator.pop(context, true),
                  child: Text('Apply to ${selected.length}')),
            ),
          ]),
        );
      }),
    );
    if (ok != true || !mounted) return;
    DateTime at(TimeOfDay t) => DateTime(day.year, day.month, day.day, t.hour, t.minute);
    final chosen = picked;
    final times = spread(chosen.length, at(from!), at(to ?? from!));
    if (times.last.isAfter(DateTime.now().add(const Duration(days: 1)))) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('That date is in the future.')));
      return;
    }
    await apply(chosen, times);
  }

  Widget tile(Item item) {
    final on = selected.contains(item.path);
    final thumb = _thumbs.putIfAbsent(item.path,
        () => channel.invokeMethod<Uint8List>('thumb', {'path': item.path, 'video': item.isVideo}));
    final info = isFixed ? item.when : item.suggestion;
    return Column(children: [
      Expanded(
        child: Stack(fit: StackFit.expand, children: [
          Opacity(
            opacity: on ? 1 : 0.35,
            child: FutureBuilder<Uint8List?>(
              future: thumb,
              builder: (_, s) => s.data == null
                  ? const ColoredBox(color: Colors.black26, child: Icon(Icons.image))
                  : Image.memory(s.data!, fit: BoxFit.cover, gaplessPlayback: true),
            ),
          ),
          if (item.isVideo)
            const Center(child: Icon(Icons.play_circle, color: Colors.white, size: 36)),
          Positioned(
              right: 4,
              top: 4,
              child: Icon(on ? Icons.check_circle : Icons.circle_outlined, color: Colors.white)),
        ]),
      ),
      Text(
        info == null ? item.name : TimeOfDay.fromDateTime(info).format(context),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final list = order!;
    final all = selected.length == list.length;
    final named = picked.where((i) => !isFixed && i.suggestion != null).toList();
    return PopScope(
      canPop: progress == null, // don't leave while files are being written
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.groupKey.isEmpty
              ? (widget.status == Status.hidden ? 'Hidden items' : 'No date found')
              : widget.groupKey),
          actions: [
            TextButton(
              onPressed: () => setState(() =>
                  all ? selected.clear() : selected.addAll(list.map((i) => i.path))),
              child: Text(all ? 'Deselect all' : 'Select all'),
            )
          ],
        ),
        body: progress != null
            ? Center(child: Text(progress!))
            : Listener(
                // Scroll when a dragged photo nears the top or bottom.
                onPointerMove: (e) {
                  if (!dragging || !scroll.hasClients) return;
                  final h = MediaQuery.sizeOf(context).height;
                  final step = e.position.dy < 160 ? -12.0 : (e.position.dy > h - 160 ? 12.0 : 0.0);
                  if (step != 0) {
                    scroll.jumpTo(
                        (scroll.offset + step).clamp(0.0, scroll.position.maxScrollExtent));
                  }
                },
                onPointerUp: (_) => dragging = false,
                onPointerCancel: (_) => dragging = false,
                child: GridView.builder(
                  controller: scroll,
                  padding: const EdgeInsets.all(8),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3, mainAxisSpacing: 8, crossAxisSpacing: 8, childAspectRatio: 0.85),
                  itemCount: list.length,
                  itemBuilder: (context, n) {
                    final item = list[n];
                    return DragTarget<Item>(
                      key: ValueKey(item.path),
                      onWillAcceptWithDetails: (d) => !dragGroup(d.data).contains(item),
                      onAcceptWithDetails: (d) => move(d.data, item),
                      builder: (context, over, _) => LongPressDraggable<Item>(
                        data: item,
                        onDragStarted: () => dragging = true,
                        feedback: Material(
                            color: Colors.transparent,
                            child: Chip(
                                avatar: const Icon(Icons.photo),
                                label: Text('${dragGroup(item).length} selected'.replaceFirst(
                                    RegExp(r'^1 selected$'), '1 photo')))),
                        child: GestureDetector(
                          onTap: () => setState(() => selected.contains(item.path)
                              ? selected.remove(item.path)
                              : selected.add(item.path)),
                          child: Opacity(opacity: over.isEmpty ? 1 : 0.5, child: tile(item)),
                        ),
                      ),
                    );
                  },
                ),
              ),
        bottomNavigationBar: progress != null
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
                    if (widget.status != Status.hidden)
                      FilledButton(
                          onPressed: selected.isEmpty ? null : setDate,
                          child: Text('Set date & time (${selected.length})')),
                    if (widget.status == Status.hidden)
                      FilledButton(
                          onPressed: selected.isEmpty ? null : restore,
                          child: Text('Restore (${selected.length})'))
                    else
                      OutlinedButton(
                          onPressed: selected.isEmpty ? null : discard,
                          child: const Text('Discard')),
                    OutlinedButton(
                        style: OutlinedButton.styleFrom(foregroundColor: Colors.red),
                        onPressed: selected.isEmpty ? null : remove,
                        child: const Text('Delete')),
                    if (named.isNotEmpty)
                      OutlinedButton(
                          onPressed: () => apply(named, [for (final i in named) i.suggestion!]),
                          child: const Text('Name date is right')),
                  ]),
                ),
              ),
      ),
    );
  }
}
