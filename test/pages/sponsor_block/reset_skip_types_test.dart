import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/models/common/sponsor_block/default_skip_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/skip_type.dart';
import 'package:PiliPlus/pages/sponsor_block/view.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart' show Size;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';

/// The page checks the server and loads user info on open; answer both.
class _OkAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => options.uri.path.endsWith('/ready')
      ? ResponseBody.fromString('OK', 200)
      : ResponseBody.fromString(
          '{"viewCount":0,"minutesSaved":0,"segmentCount":0}',
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );

  @override
  void close({bool force = false}) {}
}

/// Each row shows its skip type inside a Text.rich next to an icon.
Finder _label(String label) => find.textContaining(label, findRichText: true);

void main() {
  late Directory tempDir;
  final saved = List.filled(SegmentType.values.length, SkipType.skipOnce.index);

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-sb-reset-');
    Hive.init(tempDir.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
    await GStorage.setting.put(SettingBoxKey.retryCount, 0);
    Request();
    Request.dio.httpClientAdapter = _OkAdapter();
    await GStorage.setting.put(SettingBoxKey.blockSettings, saved);
    await GStorage.setting.put(
      SettingBoxKey.blockServer,
      'https://sb.example.com',
    );
  });

  // No Hive.close(): the page's write started inside the widget test's fake
  // async zone never reports back, so closing would wait for it forever.
  tearDownAll(() => tempDir.delete(recursive: true));

  testWidgets('恢复默认 asks first, then restores the plugin defaults', (
    tester,
  ) async {
    // Tall enough that every category row is built.
    tester.view.physicalSize = const Size(800, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      GetMaterialApp(
        home: const SponsorBlockPage(),
        navigatorObservers: [FlutterSmartDialog.observer],
        builder: FlutterSmartDialog.init(),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(_label(SkipType.skipOnce.label), findsNWidgets(saved.length));

    final reset = find.text('恢复默认');
    await tester.scrollUntilVisible(reset, 200);

    // Cancelling changes nothing.
    await tester.tap(reset);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('恢复默认跳过方式'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pump(const Duration(seconds: 1));
    expect(GStorage.setting.get(SettingBoxKey.blockSettings), saved);

    await tester.tap(reset);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('确认'));
    await tester.pump(const Duration(seconds: 1));

    expect(GStorage.setting.get(SettingBoxKey.blockSettings), isNull);
    expect(
      {
        for (final e in Pref.blockSettings) e.first: e.second,
      },
      {for (final t in SegmentType.values) t: t.defaultSkipType},
    );
    // The list on screen follows without reopening the page.
    expect(_label(SkipType.skipOnce.label), findsNothing);
    expect(_label(SkipType.alwaysSkip.label), findsWidgets);
    // Other settings are left alone.
    expect(Pref.blockServer, 'https://sb.example.com');

    // Let the toast time out.
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
  });
}
