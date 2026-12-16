import 'dart:io';

import 'package:PiliPlus/http/sponsor_block_api.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/skip_type.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-sb-settings-');
    Hive.init(tempDir.path);
    GStorage.setting = await Hive.openBox('setting');
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  Map<SegmentType, SkipType> settings() => {
    for (final e in Pref.blockSettings) e.first: e.second,
  };

  group('default skip types follow the community plugin', () {
    const expected = {
      SegmentType.sponsor: SkipType.alwaysSkip,
      SegmentType.selfpromo: SkipType.skipManually,
      SegmentType.exclusive_access: SkipType.showOnly,
      SegmentType.interaction: SkipType.skipManually,
      SegmentType.poi_highlight: SkipType.skipManually,
      SegmentType.intro: SkipType.skipManually,
      SegmentType.outro: SkipType.skipManually,
      SegmentType.preview: SkipType.showOnly,
      SegmentType.padding: SkipType.alwaysSkip,
      SegmentType.filler: SkipType.disable,
      SegmentType.music_offtopic: SkipType.alwaysSkip,
      SegmentType.jumpscare: SkipType.alwaysSkip,
    };

    tearDown(() => GStorage.setting.delete(SettingBoxKey.blockSettings));

    test('with nothing saved', () {
      expect(settings(), expected);
      expect(expected.keys, containsAll(SegmentType.values));
    });

    test('saved choices are kept', () async {
      await GStorage.setting.put(
        SettingBoxKey.blockSettings,
        List.filled(SegmentType.values.length, SkipType.skipOnce.index),
      );
      expect(settings().values, everyElement(SkipType.skipOnce));
    });

    test(
      'a category added after the choices were saved gets its default',
      () async {
        await GStorage.setting.put(
          SettingBoxKey.blockSettings,
          List.filled(SegmentType.values.length - 1, SkipType.skipOnce.index),
        );
        expect(settings()[SegmentType.values.last], SkipType.alwaysSkip);
        expect(settings()[SegmentType.sponsor], SkipType.skipOnce);
      },
    );

    test('a list longer than the categories falls back to defaults', () async {
      await GStorage.setting.put(
        SettingBoxKey.blockSettings,
        List.filled(SegmentType.values.length + 1, SkipType.skipOnce.index),
      );
      expect(settings(), expected);
    });
  });

  group('server address', () {
    tearDown(() => GStorage.setting.delete(SettingBoxKey.blockServer));

    test('normalizeBlockServer', () {
      expect(Pref.normalizeBlockServer('bsb.prts.cc'), 'https://bsb.prts.cc');
      expect(
        Pref.normalizeBlockServer('  sb.example.com:8080/ '),
        'https://sb.example.com:8080',
      );
      expect(
        Pref.normalizeBlockServer('http://192.168.1.2:3000//'),
        'http://192.168.1.2:3000',
      );
      expect(
        Pref.normalizeBlockServer('https://sb.example.com'),
        'https://sb.example.com',
      );
      expect(Pref.normalizeBlockServer(' / '), '');
    });

    test('a saved address without a scheme is read with https://', () async {
      await GStorage.setting.put(SettingBoxKey.blockServer, 'bsb.prts.cc');
      expect(Pref.blockServer, SponsorBlockApi.server);
      await GStorage.setting.put(SettingBoxKey.blockServer, 'sb.example.com/');
      expect(Pref.blockServer, 'https://sb.example.com');
    });

    test('an empty address means the default server', () async {
      await GStorage.setting.put(SettingBoxKey.blockServer, '   ');
      expect(Pref.blockServer, SponsorBlockApi.server);
    });
  });
}
