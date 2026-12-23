import 'dart:convert';

import 'package:PiliPlus/models/common/rcmd_source.dart';
import 'package:PiliPlus/services/rcmd_prefetch.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final savedAt = DateTime(2026, 12, 23, 12);
  final snapshot = RcmdSnapshot(
    source: RcmdSource.app,
    mid: 123,
    savedAt: savedAt,
    items: [
      {'param': '1', 'title': 'a'},
    ],
  );

  bool usable({
    RcmdSource source = RcmdSource.app,
    int mid = 123,
    Duration age = const Duration(hours: 1),
    Duration? maxAge = RcmdPrefetch.maxAge,
  }) => snapshot.isUsable(
    source: source,
    mid: mid,
    now: savedAt.add(age),
    maxAge: maxAge,
  );

  test('snapshot survives a JSON round trip', () {
    final restored = RcmdSnapshot.fromJson(
      jsonDecode(jsonEncode(snapshot.toJson())),
    );
    expect(restored.source, RcmdSource.app);
    expect(restored.mid, 123);
    expect(restored.savedAt, savedAt);
    expect(restored.items, snapshot.items);
  });

  test('only the same account and source may use a snapshot', () {
    expect(usable(), isTrue);
    expect(usable(mid: 0), isFalse);
    expect(usable(source: RcmdSource.web), isFalse);
  });

  test('expired snapshots are only used as an offline fallback', () {
    const old = Duration(days: 4);
    expect(usable(age: old), isFalse);
    expect(usable(age: old, maxAge: null), isTrue);
  });

  test('an empty snapshot is never used', () {
    final empty = RcmdSnapshot(
      source: RcmdSource.app,
      mid: 123,
      savedAt: savedAt,
      items: const [],
    );
    expect(
      empty.isUsable(
        source: RcmdSource.app,
        mid: 123,
        now: savedAt,
        maxAge: null,
      ),
      isFalse,
    );
  });
}
