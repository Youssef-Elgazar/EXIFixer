// Pure date logic (no Flutter), ported from photofix.py.
enum Status { ok, group, manual, done, hidden }

enum Kind { taken, utc, received }

class NameInfo {
  NameInfo(this.kind, this.date, this.seq);
  final Kind kind;
  final DateTime date;
  final int seq;
}

const _d = r'(20\d\d)[-_]?(\d\d)[-_]?(\d\d)';
const _t = r'(\d\d)[-_.]?(\d\d)[-_.]?(\d\d)';

// Add your own formats here. First match wins.
final _patterns = <(String, String, Kind)>[
  ('wa', '^(?:IMG|VID)-$_d-WA(\\d+)', Kind.received),
  ('waDesktop', r'^WhatsApp (?:Image|Video) (20\d\d)-(\d\d)-(\d\d) at (\d{1,2})\.(\d\d)\.(\d\d)(?: ([AP]M))?', Kind.received),
  ('telegram', r'^photo_(?:\d+@)?(\d\d)-(\d\d)-(20\d\d)_(\d\d)-(\d\d)-(\d\d)', Kind.received),
  ('pixel', '^PXL_${_d}_$_t', Kind.utc),
  ('camera', '^(?:IMG_|VID_|MVIMG_)?${_d}_$_t', Kind.taken),
  ('screenshot', '^Screenshot[_ -]$_d[-_ ]$_t', Kind.taken),
  ('signal', r'^signal-(20\d\d)-(\d\d)-(\d\d)-(\d\d)-?(\d\d)-?(\d\d)', Kind.received),
];

NameInfo? parseName(String name) {
  for (final (label, pattern, kind) in _patterns) {
    final m = RegExp(pattern, caseSensitive: false).firstMatch(name);
    if (m == null) continue;
    final g = [for (var i = 1; i <= m.groupCount; i++) m.group(i)];
    int n(int i) => int.parse(g[i]!);
    var y = n(0), mo = n(1), d = n(2), h = 12, mi = 0, s = 0, seq = 0;
    if (label == 'wa') {
      seq = n(3);
    } else {
      if (label == 'telegram') {
        y = n(2);
        d = n(0);
      }
      h = n(3);
      mi = n(4);
      s = n(5);
      if (g.length > 6 && g[6] != null) {
        h = h % 12 + (g[6]!.toUpperCase() == 'PM' ? 12 : 0);
      }
    }
    // DateTime silently rolls over bad values, so check them.
    final check = DateTime.utc(y, mo, d, h, mi, s);
    if (check.month != mo || check.day != d || h > 23 || mi > 59 || s > 59) continue;
    final date = kind == Kind.utc ? check.toLocal() : DateTime(y, mo, d, h, mi, s);
    if (date.isAfter(DateTime.now().add(const Duration(days: 1)))) continue;
    return NameInfo(kind, date, seq);
  }
  return null;
}

class Verdict {
  Verdict(this.status, {this.day, this.suggestion, this.seq = 0});
  final Status status;
  final String? day;
  final DateTime? suggestion;
  final int seq;
}

String dayKey(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

Verdict classify(String name, DateTime? inner, {required bool isVideo}) {
  final info = parseName(name);
  if (info == null) return Verdict(inner == null ? Status.manual : Status.ok);
  final received = info.kind == Kind.received;
  // A received video's inner date is often when it was sent, so always ask.
  if (inner != null &&
      dayKey(inner).compareTo(dayKey(info.date)) <= 0 &&
      !(isVideo && received)) {
    return Verdict(Status.ok);
  }
  return Verdict(Status.group,
      day: dayKey(info.date), suggestion: received ? null : info.date, seq: info.seq);
}

/// Evenly spaced times from start to end. An earlier end means past midnight.
List<DateTime> spread(int count, DateTime start, DateTime end) {
  if (end.isBefore(start)) end = DateTime(end.year, end.month, end.day + 1, end.hour, end.minute);
  final span = end.difference(start).inSeconds;
  return [
    for (var i = 0; i < count; i++)
      start.add(Duration(seconds: count < 2 ? 0 : span * i ~/ (count - 1)))
  ];
}
