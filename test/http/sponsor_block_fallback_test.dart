import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/sponsor_block.dart';
import 'package:PiliPlus/http/sponsor_block_api.dart';
import 'package:PiliPlus/http/sponsor_block_mirror.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';
import 'package:PiliPlus/models_new/sponsor_block/segment_item.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

const _bvid = 'BV1xx411c7mD';
final _prefix = sha256.convert(utf8.encode(_bvid)).toString().substring(0, 4);
const _catalogHost = 'raw.githubusercontent.com';

Map<String, dynamic> _segment(String uuid, String cid) => {
  'UUID': uuid,
  'cid': cid,
  'category': 'sponsor',
  'actionType': 'skip',
  'segment': [1, 2],
  'videoDuration': 100,
  'votes': 0,
};

/// What the hash-prefix endpoint answers: the video asked for with segments
/// in two parts, plus another video that shares the prefix.
final _segmentsBody = jsonEncode([
  {
    'videoID': _bvid,
    'segments': [_segment('part1-a', '1'), _segment('part2-a', '2')],
  },
  {
    'videoID': 'BV1other',
    'segments': [_segment('other-a', '1')],
  },
]);

Map<String, dynamic> _server(String url, String upstreamUrl, String role) => {
  'owner': 'test',
  'url': url,
  'upstreamUrl': upstreamUrl,
  'role': role,
  'region': '',
  'mode': '',
  'ipStack': 'All',
  'provider': {'name': 'test', 'url': ''},
};

final _catalogBody = jsonEncode({
  'schemaVersion': 4,
  'servers': [
    _server(SponsorBlockApi.server, '', 'primary'),
    _server(HttpString.sponsorBlockBackupUrl, '', 'primary'),
    _server('https://slow.example', SponsorBlockApi.server, 'mirror'),
    _server('https://fast.example/', SponsorBlockApi.server, 'mirror'),
    _server('https://indie.example', SponsorBlockApi.server, 'mirror'),
    _server(
      'https://nocaps.example',
      HttpString.sponsorBlockBackupUrl,
      'mirror',
    ),
    _server('https://other.example', 'https://elsewhere.example', 'mirror'),
    _server('http://plain.example', SponsorBlockApi.server, 'mirror'),
    _server(
      SponsorBlockApi.server,
      SponsorBlockApi.server,
      'mirror',
    ),
  ],
});

const _mirrorCaps = {
  'apiVersion': 1,
  'role': 'mirror',
  'writePolicy': 'upstream-proxy',
  'dataSource': 'mirror',
};

/// Answers each request by host; records what it was asked.
class _FakeAdapter implements HttpClientAdapter {
  /// An int status, or 'down' to fail the connection.
  final Map<String, Object> byHost = {};

  /// What `/api/capabilities` answers: a map (sent with 200) or an int status.
  final Map<String, Object> caps = {};
  final Map<String, int> delayMs = {};
  final List<String> hosts = [];
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    final host = uri.host;
    hosts.add(host);
    requests.add(options);
    if (delayMs[host] case final delay?) {
      await Future<void>.delayed(Duration(milliseconds: delay));
    }

    if (uri.path == '/api/capabilities') {
      final answer = caps[host] ?? 404;
      return answer is Map
          ? _json(jsonEncode(answer))
          : _text('status $answer', answer as int);
    }

    final answer = byHost[host] ?? (host == _catalogHost ? 200 : 404);
    if (answer == 'down') {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'down',
        error: const SocketException('down'),
      );
    }
    if (answer != 200) return _text('status $answer', answer as int);
    if (host == _catalogHost) return _text(_catalogBody, 200);
    if (uri.path.startsWith('/api/skipSegments/')) {
      return _json(_segmentsBody);
    }
    return _json('[]');
  }

  static ResponseBody _json(String body) => ResponseBody.fromString(
    body,
    200,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );

  static ResponseBody _text(String body, int status) => ResponseBody.fromString(
    body,
    status,
    headers: {
      Headers.contentTypeHeader: ['text/plain; charset=utf-8'],
    },
  );

  @override
  void close({bool force = false}) {}
}

void main() {
  late Directory tempDir;
  late _FakeAdapter adapter;
  final primary = Uri.parse(SponsorBlockApi.server).host;
  final backup = Uri.parse(HttpString.sponsorBlockBackupUrl).host;

  Future<LoadingState<List<SegmentItemModel>>> query({int cid = 1}) =>
      SponsorBlock.getSkipSegments(bvid: _bvid, cid: cid);

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-sb-test-');
    Hive.init(tempDir.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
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

  group('official servers', () {
    setUpAll(() async {
      SponsorBlock.resetState();
      await GStorage.setting.put(SettingBoxKey.blockMirrorFallback, false);
    });

    tearDownAll(
      () => GStorage.setting.delete(SettingBoxKey.blockMirrorFallback),
    );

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
      expect(Pref.blockServer, SponsorBlockApi.server);
      await GStorage.setting.delete(SettingBoxKey.blockServer);
    });

    test('posts are retried on the other domain too', () async {
      adapter.byHost[primary] = 502;
      adapter.byHost[backup] = 200;
      final res = await SponsorBlock.viewedVideoSponsorTime('uuid');
      expect(res, isA<Success>());
      expect(adapter.hosts, [primary, backup]);
    });
  });

  group('hash-prefix lookup', () {
    setUp(() {
      SponsorBlock.resetState();
      adapter.byHost[primary] = 200;
    });

    test('only the first 4 hex chars of the video hash are sent', () async {
      await query();
      final request = adapter.requests.single;
      expect(request.uri.path, '/api/skipSegments/$_prefix');
      expect(request.uri.query, isEmpty);
    });

    test('segments of other videos and other parts are left out', () async {
      final res = await query();
      expect(
        (res as Success<List<SegmentItemModel>>).response.map((e) => e.uuid),
        ['part1-a'],
      );
    });

    test('a part without segments reads as not found', () async {
      final res = await query(cid: 3);
      expect(res, isA<Error>());
      expect((res as Error).code, 404);
    });

    test('nothing under the prefix reads as not found', () async {
      adapter.byHost[primary] = 404;
      final res = await query();
      expect((res as Error).code, 404);
    });
  });

  group('community mirrors', () {
    const mirrors = {
      'slow.example',
      'fast.example',
      'indie.example',
      'nocaps.example',
    };

    setUp(() async {
      SponsorBlock.resetState();
      await GStorage.localCache.clear();
      adapter
        ..byHost[primary] = 'down'
        ..byHost[backup] = 'down'
        ..byHost['slow.example'] = 200
        ..byHost['fast.example'] = 200
        ..byHost['indie.example'] = 200
        ..caps['slow.example'] = _mirrorCaps
        ..caps['fast.example'] = _mirrorCaps
        // an independent server listed as a mirror: its data is its own
        ..caps['indie.example'] = const {
          'apiVersion': 1,
          'role': 'primary',
          'writePolicy': 'local',
          'dataSource': 'authoritative',
        }
        ..delayMs['slow.example'] = 80;
    });

    test('the catalog keeps https mirrors of the official server', () {
      expect(SponsorBlockMirrors.parseCatalog(jsonDecode(_catalogBody)), [
        'https://slow.example',
        'https://fast.example',
        'https://indie.example',
        'https://nocaps.example',
      ]);
    });

    test(
      'with both official domains down, segments come from the fastest '
      'verified mirror',
      () async {
        final res = await query();
        expect(
          (res as Success<List<SegmentItemModel>>).response.map((e) => e.uuid),
          ['part1-a'],
        );
        expect(adapter.hosts.take(3), [primary, backup, _catalogHost]);
        expect(adapter.hosts.skip(3).take(4).toSet(), mirrors);
        expect(adapter.hosts.skip(7), ['fast.example']);
        expect(adapter.requests.last.uri.path, '/api/skipSegments/$_prefix');
        expect(
          adapter.requests.where(
            (e) =>
                e.uri.host != _catalogHost &&
                !e.uri.path.endsWith('/capabilities') &&
                mirrors.contains(e.uri.host),
          ),
          hasLength(1),
        );
      },
    );

    test(
      'nothing sent outside the official servers carries the account',
      () async {
        await query();
        final outside = adapter.requests.where(
          (e) => e.uri.host != primary && e.uri.host != backup,
        );
        expect(outside, isNotEmpty);
        for (final request in outside) {
          expect(request.extra['account'], isA<NoAccount>());
          expect(request.headers[HttpHeaders.cookieHeader], isNull);
          expect(request.uri.query, isEmpty);
        }
      },
    );

    test(
      'right after the official servers failed, mirrors are asked first',
      () async {
        await query();
        adapter.hosts.clear();
        expect(await query(), isA<Success>());
        expect(adapter.hosts, ['fast.example']);
      },
    );

    test('a mirror that does not answer properly is skipped', () async {
      adapter.byHost['fast.example'] = 500;
      expect(await query(), isA<Success>());
      expect(adapter.hosts.skip(7), ['fast.example', 'slow.example']);
    });

    test('the catalog is cached', () async {
      await query();
      SponsorBlock.resetState();
      adapter.hosts.clear();
      await query();
      expect(adapter.hosts, isNot(contains(_catalogHost)));
    });

    test('no verified mirror returns the official failure', () async {
      adapter.caps.clear();
      final res = await query();
      expect(res, isA<Error>());
      expect((res as Error).code, -1);
    });

    test('submissions, votes and user info never go to mirrors', () async {
      // gateway errors rather than refused connections: a failed post would
      // show a toast, which needs a running app
      adapter
        ..byHost[primary] = 503
        ..byHost[backup] = 502;
      expect(await query(), isA<Success>());
      adapter.hosts.clear();
      await SponsorBlock.viewedVideoSponsorTime('uuid');
      await SponsorBlock.voteOnSponsorTime(uuid: 'uuid', type: 1);
      await SponsorBlock.voteOnSponsorTime(
        uuid: 'uuid',
        category: SegmentType.sponsor,
      );
      await SponsorBlock.userInfo(const ['userID']);
      await SponsorBlock.ready();
      await SponsorBlock.postSkipSegments(
        bvid: _bvid,
        cid: 1,
        videoDuration: 100,
        segments: const [],
      );
      expect(adapter.hosts, isNotEmpty);
      expect(adapter.hosts.toSet(), {primary, backup});
    });

    test('mirrors are not used when the switch is off', () async {
      await GStorage.setting.put(SettingBoxKey.blockMirrorFallback, false);
      expect(await query(), isA<Error>());
      expect(adapter.hosts, [primary, backup]);
      await GStorage.setting.delete(SettingBoxKey.blockMirrorFallback);
    });

    test('mirrors are not used with a custom server', () async {
      await GStorage.setting.put(
        SettingBoxKey.blockServer,
        'https://sb.example.com',
      );
      adapter.byHost['sb.example.com'] = 'down';
      expect(await query(), isA<Error>());
      expect(adapter.hosts, ['sb.example.com']);
      await GStorage.setting.delete(SettingBoxKey.blockServer);
    });
  });
}
