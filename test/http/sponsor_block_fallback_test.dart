import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/sponsor_block.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// Answers each request by host; records the hosts it was asked for.
class _FakeAdapter implements HttpClientAdapter {
  final Map<String, Object> byHost = {};
  final List<String> hosts = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final host = options.uri.host;
    hosts.add(host);
    final answer = byHost[host] ?? 404;
    if (answer == 'down') {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'down',
        error: const SocketException('down'),
      );
    }
    return ResponseBody.fromString(
      answer == 200 ? '[]' : 'status $answer',
      answer as int,
      headers: {
        Headers.contentTypeHeader: [
          answer == 200 ? Headers.jsonContentType : 'text/plain',
        ],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late Directory tempDir;
  late _FakeAdapter adapter;
  final primary = Uri.parse(HttpString.sponsorBlockBaseUrl).host;
  final backup = Uri.parse(HttpString.sponsorBlockBackupUrl).host;

  Future<LoadingState> query() =>
      SponsorBlock.getSkipSegments(bvid: 'BV1xx411c7mD', cid: 1);

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-sb-test-');
    Hive.init(tempDir.path);
    GStorage.setting = await Hive.openBox('setting');
    // The app's own retry interceptor would ask each host several times;
    // these tests are about which hosts are asked, so leave it out.
    await GStorage.setting.put(SettingBoxKey.retryCount, 0);
    Request();
  });

  setUp(() {
    adapter = _FakeAdapter();
    Request.dio.httpClientAdapter = adapter;
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  // The order matters: the client remembers the last official server that
  // answered, so each test starts from the state the previous one left.

  test('a working primary is the only server asked', () async {
    adapter.byHost[primary] = 200;
    expect(await query(), isA<Success>());
    expect(adapter.hosts, [primary]);
  });

  test('a primary that cannot be reached falls back to the backup', () async {
    adapter.byHost[primary] = 'down';
    adapter.byHost[backup] = 200;
    expect(await query(), isA<Success>());
    expect(adapter.hosts, [primary, backup]);
  });

  test('the backup that answered is asked first next time', () async {
    adapter.byHost[primary] = 200;
    adapter.byHost[backup] = 200;
    expect(await query(), isA<Success>());
    expect(adapter.hosts, [backup]);
  });

  test(
    'a gateway error on the backup sends the request back to the primary',
    () async {
      adapter.byHost[primary] = 200;
      adapter.byHost[backup] = 502;
      expect(await query(), isA<Success>());
      expect(adapter.hosts, [backup, primary]);
    },
  );

  test('an answer from the server itself is not retried elsewhere', () async {
    adapter.byHost[primary] = 400;
    adapter.byHost[backup] = 200;
    final res = await query();
    expect(res, isA<Error>());
    expect((res as Error).code, 400);
    expect(adapter.hosts, [primary]);
  });

  test('both down returns the last failure', () async {
    adapter.byHost[primary] = 'down';
    adapter.byHost[backup] = 503;
    final res = await query();
    expect(res, isA<Error>());
    expect(adapter.hosts, [primary, backup]);
  });

  test('a custom server never falls back to the official ones', () async {
    await GStorage.setting.put(
      SettingBoxKey.blockServer,
      'https://sb.example.com',
    );
    adapter.byHost['sb.example.com'] = 'down';
    adapter.byHost[primary] = 200;
    adapter.byHost[backup] = 200;
    expect(await query(), isA<Error>());
    expect(adapter.hosts, ['sb.example.com']);
    await GStorage.setting.delete(SettingBoxKey.blockServer);
  });

  test(
    'users set to the backup domain also fall back to the primary',
    () async {
      await GStorage.setting.put(
        SettingBoxKey.blockServer,
        HttpString.sponsorBlockBackupUrl,
      );
      adapter.byHost[backup] = 'down';
      adapter.byHost[primary] = 200;
      expect(await query(), isA<Success>());
      expect(adapter.hosts.last, primary);
      await GStorage.setting.delete(SettingBoxKey.blockServer);
    },
  );

  test('the old dead default is read as the new default', () async {
    await GStorage.setting.put(
      SettingBoxKey.blockServer,
      'https://www.bsbsb.top/',
    );
    expect(SponsorBlock.blockServer, HttpString.sponsorBlockBaseUrl);
    await GStorage.setting.delete(SettingBoxKey.blockServer);
  });

  test('posts are retried on the other domain too', () async {
    adapter.byHost[primary] = 502;
    adapter.byHost[backup] = 200;
    final res = await SponsorBlock.viewedVideoSponsorTime('uuid');
    expect(res, isA<Success>());
    expect(adapter.hosts, [primary, backup]);
  });
}
