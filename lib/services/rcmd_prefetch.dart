import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/models/common/rcmd_source.dart';
import 'package:PiliPlus/models/model_rec_video_item.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/cache_manager.dart';
import 'package:PiliPlus/utils/image_utils.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;

/// 为下一次冷启动提前准备首页推荐
///
/// 本次启动后在后台多取一批推荐，连同前几张封面存到磁盘；下次冷启动时首帧
/// 直接显示这一批，不必等待网络。
///
/// 磁盘上保存接口的原始数据，读取时重新解析并过滤，因此之后新增的屏蔽词、
/// 拉黑用户同样生效。
abstract final class RcmdPrefetch {
  /// 超过这个时间的内容不再直接显示，只在联网失败时使用
  static const maxAge = Duration(days: 3);

  /// 运行期间回到前台时，存下的内容超过这个时间就换一批
  static const refreshAge = Duration(hours: 1);

  static const _coverCount = 10;
  static const _coverConcurrency = 3;

  static bool enabled = Pref.enableRcmdPrefetch;

  static RcmdSnapshot? _loaded;
  static bool _preparing = false;
  static DateTime? _preparedAt;

  static File get _file =>
      File(path.join(appSupportDirPath, 'rcmd_prefetch.json'));

  static int get _mid => Accounts.get(AccountType.recommend).mid;

  /// 启动时读入，与其它初始化并行
  static Future<void> load() async {
    if (!enabled) return;
    try {
      final file = _file;
      if (file.existsSync()) {
        _loaded = RcmdSnapshot.fromJson(jsonDecode(await file.readAsString()));
      }
    } catch (e) {
      if (kDebugMode) debugPrint('rcmd prefetch load error: $e');
    }
  }

  /// 取出启动时读入的推荐，账号或推荐来源不一致时返回 null
  static List<BaseRcmdVideoItemModel>? take(
    RcmdSource source, {
    bool allowExpired = false,
  }) {
    final snapshot = _loaded;
    if (!enabled ||
        snapshot == null ||
        !snapshot.isUsable(
          source: source,
          mid: _mid,
          now: DateTime.now(),
          maxAge: allowExpired ? null : maxAge,
        )) {
      return null;
    }
    _loaded = null;
    try {
      final list = VideoHttp.parseRcmd(source, snapshot.items);
      return list.isEmpty ? null : list;
    } catch (e) {
      if (kDebugMode) debugPrint('rcmd prefetch parse error: $e');
      return null;
    }
  }

  /// 取一批新的推荐存盘，并下载首屏封面
  static Future<void> prepare(RcmdSource source) async {
    if (!enabled || _preparing) return;
    _preparing = true;
    try {
      final mid = _mid;
      List? raw;
      final res = await VideoHttp.rcmdList(
        source,
        freshIdx: 0,
        onRaw: (items) => raw = items,
        silent: true,
      );
      if (res case Success(:final response)
          when enabled && response.isNotEmpty && raw != null && mid == _mid) {
        final snapshot = RcmdSnapshot(
          source: source,
          mid: mid,
          savedAt: DateTime.now(),
          items: raw!,
        );
        final file = _file;
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsString(jsonEncode(snapshot.toJson()), flush: true);
        await tmp.rename(file.path);
        _preparedAt = snapshot.savedAt;
        await _cacheCovers(response);
      }
    } catch (e) {
      if (kDebugMode) debugPrint('rcmd prefetch prepare error: $e');
    } finally {
      _preparing = false;
    }
  }

  /// 本次运行已经准备过、但内容已经放久了，就换一批
  static void refreshIfStale(RcmdSource source) {
    final preparedAt = _preparedAt;
    if (preparedAt != null &&
        DateTime.now().difference(preparedAt).abs() > refreshAge) {
      prepare(source);
    }
  }

  static Future<void> clear() async {
    _loaded = null;
    _preparedAt = null;
    try {
      final file = _file;
      if (file.existsSync()) await file.delete();
    } catch (_) {}
  }

  static Future<void> _cacheCovers(List<BaseRcmdVideoItemModel> list) async {
    // 地址要和 NetworkImgLayer 的默认参数一致，否则命中不了缓存
    final urls = list
        .map((e) => e.cover)
        .nonNulls
        .where((e) => e.isNotEmpty)
        .take(_coverCount)
        .map((e) => ImageUtils.thumbnailUrl(e, quality: 10))
        .iterator;
    Future<void> worker() async {
      while (urls.moveNext()) {
        try {
          await CacheManager.manager.getSingleFile(urls.current);
        } catch (_) {}
      }
    }

    await Future.wait([for (var i = 0; i < _coverConcurrency; i++) worker()]);
  }
}

@visibleForTesting
class RcmdSnapshot {
  const RcmdSnapshot({
    required this.source,
    required this.mid,
    required this.savedAt,
    required this.items,
  });

  final RcmdSource source;
  final int mid;
  final DateTime savedAt;
  final List items;

  RcmdSnapshot.fromJson(Map<String, dynamic> json)
    : source = RcmdSource.values.byName(json['source']),
      mid = json['mid'],
      savedAt = DateTime.fromMillisecondsSinceEpoch(json['savedAt']),
      items = json['items'];

  Map<String, dynamic> toJson() => {
    'source': source.name,
    'mid': mid,
    'savedAt': savedAt.millisecondsSinceEpoch,
    'items': items,
  };

  /// [maxAge] 为 null 时不检查时间
  bool isUsable({
    required RcmdSource source,
    required int mid,
    required DateTime now,
    required Duration? maxAge,
  }) =>
      source == this.source &&
      mid == this.mid &&
      items.isNotEmpty &&
      (maxAge == null || now.difference(savedAt).abs() <= maxAge);
}
