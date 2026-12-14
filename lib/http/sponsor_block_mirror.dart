import 'dart:async';
import 'dart:convert';

import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/sponsor_block.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

/// 社区镜像：官方地址（[HttpString.sponsorBlockOfficialUrls]）都连不上时，
/// 只拿来读片段。
///
/// - 镜像名单来自 GitHub 上社区维护的服务器目录，最多一天拉一次，而且只在
///   要用镜像时才拉，官方地址正常时不会产生任何额外请求。
/// - 只收上游是官方服务器的 https 镜像；用之前先问它的 `/api/capabilities`，
///   连不上的、没有这个接口的、自称不是镜像的（独立数据库，数据和官方对不上）
///   都不用。剩下的按响应速度排序。
/// - 发给镜像的只有视频号哈希的前 4 位，不带用户 ID，也不带 B 站 cookie。
///   提交、投票、跳过统计、用户信息都不会发给镜像：私有用户 ID 不能交给第三方，
///   而且有的镜像在上游挂掉时会把写入存在自己那里。
abstract final class SponsorBlockMirrors {
  /// 目录多久重新拉一次
  static const catalogMaxAge = Duration(days: 1);

  /// 验证过的镜像在内存里保留多久
  static const verifiedMaxAge = Duration(minutes: 10);

  /// 一个镜像都没验证通过时，多久以后再试
  static const emptyMaxAge = Duration(minutes: 1);

  /// 验证一个镜像最多等多久
  static const probeTimeout = Duration(seconds: 4);

  /// 拉目录、从镜像读一次片段最多等多久
  static const readTimeout = Duration(seconds: 8);

  /// 最多轮流问几个镜像
  static const maxMirrors = 3;

  /// 不带 B 站账号的 cookie，也不保存对方返回的 cookie
  static Map<String, dynamic> get _noAccount => {'account': const NoAccount()};

  static final _mirrorOptions = SponsorBlock.options.copyWith(
    extra: _noAccount,
  );

  static final _catalogOptions = Options(
    extra: _noAccount,
    validateStatus: (_) => true,
  );

  static List<String>? _verified;
  static DateTime? _verifiedUntil;
  static Future<List<String>>? _verifying;

  /// 清掉验证结果，下次用镜像时重新验证
  static void reset() {
    _verified = null;
    _verifiedUntil = null;
    _verifying = null;
  }

  /// 依次向镜像要 `api/[path]`，返回第一个 [accept] 认可的回答；
  /// 没认可的镜像在这一轮验证结果里先拿掉。一个都没有就返回 null。
  static Future<Response?> get(
    String path,
    bool Function(Response res) accept,
  ) async {
    for (final mirror in await _available()) {
      final res = await _get('$mirror/api/$path', readTimeout, _mirrorOptions);
      if (accept(res)) return res;
      _verified?.remove(mirror);
    }
    return null;
  }

  static Future<List<String>> _available() async {
    if (_verified case final verified?
        when DateTime.now().isBefore(_verifiedUntil!)) {
      return [...verified];
    }
    final verified = await (_verifying ??= _verify().whenComplete(
      () => _verifying = null,
    ));
    return [...verified];
  }

  /// 同时验证目录里的镜像，按通过的先后（也就是响应快慢）排序；
  /// 凑够 [maxMirrors] 个就不再等剩下的
  static Future<List<String>> _verify() async {
    final candidates = await _catalog();
    final verified = <String>[];
    final done = Completer<void>();
    var pending = candidates.length;
    if (pending == 0) done.complete();
    for (final mirror in candidates) {
      _probe(mirror).then((ok) {
        pending--;
        if (ok && verified.length < maxMirrors && !done.isCompleted) {
          verified.add(mirror);
        }
        if ((pending == 0 || verified.length == maxMirrors) &&
            !done.isCompleted) {
          done.complete();
        }
      });
    }
    await done.future;
    _verified = verified;
    _verifiedUntil = DateTime.now().add(
      verified.isEmpty ? emptyMaxAge : verifiedMaxAge,
    );
    return [...verified];
  }

  /// 确认是官方服务器的镜像：能连上、有 capabilities 接口、自称镜像、
  /// 数据不是自己的
  static Future<bool> _probe(String mirror) async {
    final res = await _get(
      '$mirror/api/capabilities',
      probeTimeout,
      _mirrorOptions,
    );
    if (res.statusCode != 200) return false;
    final data = _json(res.data);
    return data is Map &&
        data['role'] == 'mirror' &&
        data['dataSource'] != 'authoritative';
  }

  static Future<List<String>> _catalog() async {
    final box = GStorage.localCache;
    final cached = (box.get(LocalCacheKey.blockMirrors) as List?)
        ?.cast<String>();
    final time = box.get(LocalCacheKey.blockMirrorsTime) as int?;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (cached != null &&
        time != null &&
        now - time < catalogMaxAge.inMilliseconds) {
      return cached;
    }
    final res = await _get(
      HttpString.sponsorBlockServerListUrl,
      readTimeout,
      _catalogOptions,
    );
    if (res.statusCode == 200) {
      final data = _json(res.data);
      if (data is Map) {
        final mirrors = parseCatalog(data);
        await box.put(LocalCacheKey.blockMirrors, mirrors);
        await box.put(LocalCacheKey.blockMirrorsTime, now);
        return mirrors;
      }
    }
    // 拉不到就先用旧的
    return cached ?? const [];
  }

  /// 目录里上游是官方服务器的 https 镜像，去掉官方地址本身和重复的
  @visibleForTesting
  static List<String> parseCatalog(Object? catalog) {
    const official = HttpString.sponsorBlockOfficialUrls;
    final mirrors = <String>[];
    if (catalog case {'servers': final List servers}) {
      for (final server in servers) {
        if (server case {
          'role': 'mirror',
          'url': final String url,
          'upstreamUrl': final String upstreamUrl,
        }) {
          final origin = _origin(url);
          if (origin == null ||
              official.contains(origin) ||
              mirrors.contains(origin) ||
              !official.contains(_origin(upstreamUrl))) {
            continue;
          }
          mirrors.add(origin);
        }
      }
    }
    return mirrors;
  }

  /// `https://host[:port]`，去掉末尾的 /；不是 https 或者带路径的不要
  static String? _origin(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      return null;
    }
    return uri.hasPort
        ? 'https://${uri.host}:${uri.port}'
        : 'https://${uri.host}';
  }

  static Object? _json(Object? data) {
    if (data is String) {
      try {
        return jsonDecode(data);
      } catch (_) {
        return null;
      }
    }
    return data;
  }

  /// 镜像不一定靠谱，整个请求（含重试）超过 [timeout] 就放弃
  static Future<Response> _get(
    String url,
    Duration timeout,
    Options options,
  ) async {
    final cancelToken = CancelToken();
    final timer = Timer(timeout, cancelToken.cancel);
    try {
      return await Request().get(
        url,
        options: options,
        cancelToken: cancelToken,
      );
    } finally {
      timer.cancel();
    }
  }
}
