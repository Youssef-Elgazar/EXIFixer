import 'package:flutter_test/flutter_test.dart';
import 'package:photofix_app/logic.dart';

void main() {
  test('file names', () {
    expect(parseName('IMG_20261219_183045.jpg')!.date, DateTime(2026, 12, 19, 18, 30, 45));
    expect(parseName('IMG-20261220-WA0003.jpg')!.kind, Kind.received);
    expect(parseName('WhatsApp Image 2026-12-20 at 2.05.11 PM.jpeg')!.date.hour, 14);
    expect(parseName('IMG_20261399_183045.jpg'), isNull);
    expect(parseName('holiday.jpg'), isNull);
  });

  test('classification', () {
    expect(classify('holiday.jpg', null, isVideo: false).status, Status.manual);
    expect(classify('VID-20261220-WA0001.mp4', DateTime(2026, 12, 19), isVideo: true).status,
        Status.group);
    expect(classify('IMG_20261220_101010.jpg', DateTime(2026, 12, 19), isVideo: false).status,
        Status.ok);
  });

  test('spreading past midnight', () {
    final times = spread(3, DateTime(2026, 12, 19, 23), DateTime(2026, 12, 19, 1));
    expect(times, [DateTime(2026, 12, 19, 23), DateTime(2026, 12, 20), DateTime(2026, 12, 20, 1)]);
  });
}
