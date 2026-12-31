import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:retcat/gtfs.dart';
import 'package:retcat/realtime.dart';

/// The rules shared with tcat-api and ha-tcat. test/contract is a copy of
/// https://github.com/Eylexander/tcat-api/tree/main/contract; CI also runs the current one.
void main() {
  final cases = jsonDecode(File('test/contract/cases.json').readAsStringSync()) as Map<String, dynamic>;
  late final Directory dir;
  late final Gtfs gtfs;

  setUpAll(() {
    dir = Directory.systemTemp.createTempSync('retcat');
    importGtfs(File('test/contract/gtfs.zip').readAsBytesSync(), '${dir.path}/gtfs.db', 'contract');
    gtfs = Gtfs.open('${dir.path}/gtfs.db')!;
  });
  tearDownAll(() {
    gtfs.close();
    dir.deleteSync(recursive: true);
  });

  /// ISO 8601 with Troyes' offset, as the contract writes times.
  String iso(int epoch) {
    final local = paris(epoch);
    final hours = (local.millisecondsSinceEpoch ~/ 1000 - epoch) ~/ 3600;
    return '${local.toIso8601String().substring(0, 19)}+0$hours:00';
  }

  for (final c in (cases['departures'] as List).cast<Map<String, dynamic>>()) {
    test(c['name'], () {
      final live = c['tripUpdates'] == null
          ? <String, TripUpdate>{}
          : parseTripUpdates(File('test/contract/${c['tripUpdates']}').readAsBytesSync());
      final departures = gtfs.departures(
        c['stop'],
        DateTime.parse(c['now']),
        live,
        count: c['limit'] ?? 20,
        hours: c['hours'] ?? 4,
        onlyRoutes: c['line'] == null ? null : {c['line'] as String},
        direction: c['direction'],
      );
      expect([
        for (final d in departures)
          {
            'trip': d.trip,
            'line': d.route.id,
            'direction': gtfs
                .stationDirections(c['stop'])
                .firstWhere((x) => x.route == d.route.id && x.terminus == d.terminus)
                .dir,
            'terminus': d.terminus,
            'scheduled': iso(d.scheduled),
            'time': iso(d.time),
            'delay': d.delay,
          },
      ], c['expected']);
    });
  }
}
