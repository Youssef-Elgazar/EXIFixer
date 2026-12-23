// Scanning folders and writing fixed copies.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'logic.dart';

const channel = MethodChannel('datefixer');
const storage = '/storage/emulated/0';
const outRoot = '$storage/DCIM/PhotoFix';
const photoExts = ['.jpg', '.jpeg', '.png', '.webp'];
const videoExts = ['.mp4', '.mov', '.m4v', '.3gp'];

/// Paths you discarded: kept out of the app's lists (files are untouched).
final hidden = <String>{};

Future<void> loadHidden() async {
  hidden
    ..clear()
    ..addAll(await channel.invokeListMethod<String>('getHidden') ?? []);
}

Future<void> saveHidden() => channel.invokeMethod('setHidden', {'paths': hidden.toList()});

/// Waits for the gallery to index the written files and re-scans any it lost
/// or holds with an old date. Returns the paths that are still not up to date.
Future<List<String>> verifyIndexed(List<String> paths) async =>
    await channel.invokeListMethod<String>('scanAll', {'paths': paths}) ?? [];

/// Deletes the files from the phone. Returns the paths that could not be deleted.
Future<List<String>> deleteFiles(List<String> paths) async =>
    await channel.invokeListMethod<String>('delete', {'paths': paths}) ?? paths;

class Item {
  Item(this.path, this.root, this.isVideo);
  final String path, root;
  final bool isVideo;
  late String outPath; // set once all names are known
  Status status = Status.ok;
  String? day;
  DateTime? suggestion, when;
  int seq = 0;
  String get name => path.split('/').last;
}

String _ext(String path) {
  final dot = path.lastIndexOf('.');
  return dot < 0 ? '' : path.substring(dot).toLowerCase();
}

Future<List<Item>> _find(List<String> roots) async {
  final items = <Item>[];
  final seen = <String>{};
  Future<void> walk(Directory dir, String root) async {
    try {
      await for (final e in dir.list(followLinks: false)) {
        final name = e.path.split('/').last;
        if (name.startsWith('.')) continue;
        if (e is Directory) {
          // Sent = your own outgoing WhatsApp media.
          if (e.path != outRoot && name != 'Sent' && name != 'Private') await walk(e, root);
        } else if (e is File) {
          final video = videoExts.contains(_ext(name));
          if ((video || photoExts.contains(_ext(name))) && seen.add(e.path)) {
            items.add(Item(e.path, root, video));
          }
        }
      }
    } on FileSystemException {
      // unreadable folder: skip it
    }
  }

  for (final root in roots) {
    if (await Directory(root).exists()) await walk(Directory(root), root);
  }
  // All fixed copies share one folder (a subfolder would show up as an album).
  // Two files with the same name get their source folder's name in front.
  final counts = <String, int>{};
  for (final i in items) {
    counts[i.name] = (counts[i.name] ?? 0) + 1;
  }
  for (final i in items) {
    final clash = counts[i.name]! > 1;
    i.outPath = '$outRoot/${clash ? '${i.root.split('/').last}_' : ''}${i.name}';
  }
  return items;
}

/// The date stored inside each file, or null.
Future<List<DateTime?>> _innerDates(List<(String, bool)> files) async {
  final photos = [for (final f in files) if (!f.$2) f.$1];
  final raw = photos.isEmpty
      ? <Object?>[]
      : (await channel.invokeListMethod<Object?>('readDates', {'paths': photos}))!;
  var next = 0;
  final dates = <DateTime?>[];
  for (final (path, isVideo) in files) {
    if (isVideo) {
      dates.add(await readVideoDate(File(path)));
    } else {
      dates.add(_parseExif(raw[next++] as String?));
    }
  }
  return dates;
}

DateTime? _parseExif(String? s) {
  if (s == null) return null;
  final m = RegExp(r'^(\d{4}):(\d\d):(\d\d) (\d\d):(\d\d):(\d\d)').firstMatch(s);
  if (m == null) return null;
  final v = [for (var i = 1; i <= 6; i++) int.parse(m.group(i)!)];
  return v[0] < 1971 ? null : DateTime(v[0], v[1], v[2], v[3], v[4], v[5]);
}

Future<List<Item>> scan(List<String> roots, void Function(int, int) progress) async {
  final items = await _find(roots);
  final todo = <Item>[];
  for (final i in items) {
    if (hidden.contains(i.path)) {
      i.status = Status.hidden;
    } else {
      todo.add(i);
    }
  }
  for (var start = 0; start < todo.length; start += 100) {
    progress(start, todo.length);
    final chunk = todo.skip(start).take(100).toList();
    final fixed = [for (final i in chunk) await File(i.outPath).exists()];
    final dates = await _innerDates(
        [for (var k = 0; k < chunk.length; k++) (fixed[k] ? chunk[k].outPath : chunk[k].path, chunk[k].isVideo)]);
    final originals = await _innerDates([
      for (var k = 0; k < chunk.length; k++)
        if (fixed[k]) (chunk[k].path, chunk[k].isVideo)
    ]);
    var o = 0;
    for (var k = 0; k < chunk.length; k++) {
      final item = chunk[k];
      final inner = fixed[k] ? originals[o++] : dates[k];
      final v = classify(item.name, inner, isVideo: item.isVideo);
      item
        ..status = v.status
        ..day = v.day
        ..suggestion = v.suggestion
        ..seq = v.seq;
      if (fixed[k] && dates[k] != null) {
        item
          ..status = Status.done
          ..when = dates[k];
      }
    }
  }
  return items;
}

/// Writes (or replaces) the fixed copy. The original is never touched.
Future<void> writeFixed(Item item, DateTime when) async {
  final target = File(item.outPath);
  await target.parent.create(recursive: true);
  final tmp = File('${target.parent.path}/.tmp_${item.name}');
  try {
    await File(item.path).copy(tmp.path);
    if (item.isVideo) {
      await writeVideoDate(tmp, when);
    } else {
      String two(int n) => n.toString().padLeft(2, '0');
      final stamp = '${when.year}:${two(when.month)}:${two(when.day)} '
          '${two(when.hour)}:${two(when.minute)}:${two(when.second)}';
      await channel.invokeMethod('setExif', {'path': tmp.path, 'stamp': stamp});
    }
    await tmp.setLastModified(when);
    if (await target.exists()) {
      // Overwrite in place. Replacing the file (delete + rename) makes the
      // gallery drop its entry, which then sometimes never comes back.
      await tmp.openRead().pipe(target.openWrite());
      await target.setLastModified(when);
    } else {
      await tmp.rename(target.path);
    }
  } finally {
    if (await tmp.exists()) await tmp.delete();
  }
  await channel.invokeMethod('scan', {'path': target.path});
  item
    ..status = Status.done
    ..when = when;
}

/// Calls [visit] with the position of every mvhd/tkhd/mdhd body in the video.
Future<void> _dateBoxes(RandomAccessFile f, Future<void> Function(String, int) visit) async {
  Future<ByteData> read(int pos, int n) async {
    await f.setPosition(pos);
    return ByteData.sublistView(await f.read(n));
  }

  Future<void> walk(int pos, int end) async {
    while (pos + 8 <= end) {
      final header = await read(pos, 8);
      var size = header.getUint32(0);
      final kind = String.fromCharCodes(Uint8List.sublistView(header, 4, 8));
      var head = 8;
      if (size == 1) {
        size = (await read(pos + 8, 8)).getUint64(0);
        head = 16;
      } else if (size == 0) {
        size = end - pos;
      }
      if (size < head || pos + size > end) return; // damaged file
      if (const ['moov', 'trak', 'mdia'].contains(kind)) {
        await walk(pos + head, pos + size);
      } else if (const ['mvhd', 'tkhd', 'mdhd'].contains(kind)) {
        await visit(kind, pos + head);
      }
      pos += size;
    }
  }

  await walk(0, await f.length());
}

final _epoch = DateTime.utc(1904);

Future<DateTime?> readVideoDate(File file) async {
  RandomAccessFile? f;
  try {
    f = await file.open();
    final video = f;
    DateTime? result;
    await _dateBoxes(video, (kind, pos) async {
      if (kind != 'mvhd' || result != null) return;
      await video.setPosition(pos);
      final wide = (await video.read(4))[0] == 1;
      final data = ByteData.sublistView(await video.read(wide ? 8 : 4));
      final secs = wide ? data.getUint64(0) : data.getUint32(0);
      final date = _epoch.add(Duration(seconds: secs)).toLocal();
      if (secs > 0 && date.year >= 1971) result = date;
    });
    return result;
  } catch (_) {
    return null;
  } finally {
    await f?.close();
  }
}

Future<void> writeVideoDate(File file, DateTime when) async {
  final secs = when.toUtc().difference(_epoch).inSeconds;
  final f = await file.open(mode: FileMode.append); // read/write, keeps content
  var found = false;
  try {
    await _dateBoxes(f, (kind, pos) async {
      await f.setPosition(pos);
      final wide = (await f.read(4))[0] == 1;
      final dates = ByteData(wide ? 16 : 8);
      if (wide) {
        dates.setUint64(0, secs);
        dates.setUint64(8, secs);
      } else {
        dates.setUint32(0, secs);
        dates.setUint32(4, secs);
      }
      await f.setPosition(pos + 4);
      await f.writeFrom(dates.buffer.asUint8List());
      if (kind == 'mvhd') found = true;
    });
  } finally {
    await f.close();
  }
  if (!found) throw Exception('no date field found in this video');
}
