import 'dart:convert';

import 'package:PiliPlus/build_config.dart';
import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/sponsor_block_api.dart';
import 'package:PiliPlus/http/sponsor_block_mirror.dart';
import 'package:PiliPlus/models/common/sponsor_block/post_segment_model.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';
import 'package:PiliPlus/models_new/sponsor_block/segment_item.dart';
import 'package:PiliPlus/models_new/sponsor_block/user_info.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;

/// https://github.com/hanydd/BilibiliSponsorBlock/wiki/API
abstract final class SponsorBlock {
  static String get blockServer => Pref.blockServer;
  static final options = Options(
    followRedirects: true,
    // https://github.com/hanydd/BilibiliSponsorBlock/wiki/API#1-%E5%85%AC%E7%94%A8%E5%8F%82%E6%95%B0
    headers: kDebugMode
        ? null
        : {
            'origin': Constants.appName,
            'x-ext-version': BuildConfig.versionName,
          },
    validateStatus: (status) => true,
  );

  static Error getErrMsg(Response res) {
    String statusMessage = switch (res.statusCode) {
      200 => '意料之外的响应',
      400 => '参数错误',
      403 => '被自动审核机制拒绝',
      404 => '未找到数据',
      409 => '重复提交',
      429 => '提交太快（触发速率控制）',
      500 => '服务器无法获取信息',
      -1 => res.data['message'].toString(), // DioException
      _ => res.statusMessage ?? res.statusCode.toString(),
    };
    if (res.statusCode != null && res.statusCode != -1) {
      final data = res.data;
      if (res.statusCode == 200 ||
          (data is String && data.isNotEmpty && data.length < 200)) {
        statusMessage = '$statusMessage：$data';
      }
    }
    return Error(statusMessage, code: res.statusCode);
  }

  static String _api(String server, String url) => '$server/api/$url';

  /// 上一次连通的官方地址，只存在内存里，下次启动从用户设置的地址开始
  static String? _workingServer;

  /// 本次请求依次尝试的地址。自定义服务器只试它自己；官方地址先试上一次连通的，
  /// 再试另一个。
  static List<String> get _servers {
    final server = blockServer;
    if (!HttpString.sponsorBlockOfficialUrls.contains(server)) {
      return [server];
    }
    final first = _workingServer ?? server;
    return [
      first,
      ...HttpString.sponsorBlockOfficialUrls.where((e) => e != first),
    ];
  }

  /// 连接失败（statusCode -1）或者网关、Cloudflare 报的 5xx，说明这个地址
  /// 暂时连不上，换备用地址再试；其他状态码是服务器自己的回答，直接返回。
  static bool _unreachable(Response res) => switch (res.statusCode) {
    -1 || 502 || 503 || 504 => true,
    final int code => code >= 520 && code <= 530,
    null => true,
  };

  /// 只发给用户设置的服务器（官方地址时含另一个官方域名），从不发给镜像。
  /// 提交、投票、跳过统计、用户信息都带着私有用户 ID，只走这里。
  static Future<Response> _request(
    Future<Response> Function(String server) send,
  ) async {
    final servers = _servers;
    late Response res;
    for (final server in servers) {
      res = await send(server);
      if (!_unreachable(res)) {
        if (servers.length > 1) _workingServer = server;
        break;
      }
    }
    return res;
  }

  /// 官方地址都连不上之后，这段时间里查片段先问镜像，
  /// 免得每个视频都要先等官方地址超时
  static const _officialDownCooldown = Duration(minutes: 5);
  static DateTime? _officialDownAt;

  @visibleForTesting
  static void resetState() {
    _workingServer = null;
    _officialDownAt = null;
    SponsorBlockMirrors.reset();
  }

  /// 只有用的是官方服务器时才会退到社区镜像；自定义服务器连不上就是连不上
  static bool get _mirrorFallback =>
      Pref.blockMirrorFallback &&
      HttpString.sponsorBlockOfficialUrls.contains(blockServer);

  /// 镜像的回答：有片段（200 + 列表）或者明确没有（404）才算数
  static bool _isSegmentsAnswer(Response res) =>
      (res.statusCode == 200 && res.data is List) || res.statusCode == 404;

  /// 用哈希前缀接口查片段：只发视频号 SHA-256 的前 4 位，服务器返回这个前缀下
  /// 所有视频的片段，再在本地挑出这个视频、这个分 P 的，服务器（和镜像）因此
  /// 不知道具体在看哪个视频。官方地址都连不上时，改从社区镜像读
  /// （见 [SponsorBlockMirrors]）。
  static Future<LoadingState<List<SegmentItemModel>>> getSkipSegments({
    required String bvid,
    required int cid,
  }) async {
    final prefix = sha256.convert(utf8.encode(bvid)).toString().substring(0, 4);
    final path = '${SponsorBlockApi.skipSegments}/$prefix';
    final mirrorFallback = _mirrorFallback;

    final officialDown =
        mirrorFallback &&
        _officialDownAt != null &&
        DateTime.now().difference(_officialDownAt!) < _officialDownCooldown;
    if (officialDown) {
      if (await SponsorBlockMirrors.get(path, _isSegmentsAnswer)
          case final res?) {
        return _segments(res, bvid: bvid, cid: cid);
      }
    }

    final res = await _request(
      (server) => Request().get(_api(server, path), options: options),
    );
    if (!_unreachable(res)) {
      _officialDownAt = null;
      return _segments(res, bvid: bvid, cid: cid);
    }
    if (mirrorFallback && !officialDown) {
      _officialDownAt = DateTime.now();
      if (await SponsorBlockMirrors.get(path, _isSegmentsAnswer)
          case final mirrorRes?) {
        return _segments(mirrorRes, bvid: bvid, cid: cid);
      }
    }
    return getErrMsg(res);
  }

  /// 从哈希前缀接口的回答里挑出 [bvid] 的、分 P 是 [cid] 的片段
  static LoadingState<List<SegmentItemModel>> _segments(
    Response res, {
    required String bvid,
    required int cid,
  }) {
    if (res.statusCode == 200) {
      if (res.data case final List videos) {
        final cidStr = cid.toString();
        final list = [
          for (final video in videos)
            if (video
                case {
                  'videoID': final String videoID,
                  'segments': final List segments,
                }
                when videoID == bvid)
              for (final segment in segments)
                if (segment case final Map<String, dynamic> s
                    when s['cid'] == cidStr)
                  SegmentItemModel.fromJson(s),
        ];
        // 和按视频号查一样：这个分 P 没有片段就是 404
        return list.isEmpty ? const Error('未找到数据', code: 404) : Success(list);
      }
    }
    return getErrMsg(res);
  }

  static Future<LoadingState<void>> voteOnSponsorTime({
    required String uuid,
    int? type,
    SegmentType? category,
  }) async {
    assert((type == null) != (category == null));
    final res = await _request(
      (server) => Request().post(
        _api(server, SponsorBlockApi.voteOnSponsorTime),
        queryParameters: {
          'UUID': uuid,
          'type': ?type,
          'category': ?category?.name,
          'userID': Pref.blockUserID,
        },
        options: options,
      ),
    );
    return res.statusCode == 200 ? const Success(null) : getErrMsg(res);
  }

  static Future<LoadingState<void>> viewedVideoSponsorTime(String uuid) async {
    final res = await _request(
      (server) => Request().post(
        _api(server, SponsorBlockApi.viewedVideoSponsorTime),
        data: {'UUID': uuid},
        options: options,
      ),
    );
    return res.statusCode == 200 ? const Success(null) : getErrMsg(res);
  }

  static Future<LoadingState<void>> uptimeStatus() async {
    final res = await _request(
      (server) => Request().get(
        _api(server, SponsorBlockApi.uptimeStatus),
        options: options,
      ),
    );
    if (res.statusCode == 200 &&
        res.data is String &&
        Utils.isStringNumeric(res.data)) {
      return const Success(null);
    }
    return getErrMsg(res);
  }

  static Future<LoadingState<UserInfo>> userInfo(
    List<String> query, {
    String? userId,
  }) async {
    final res = await _request(
      (server) => Request().get(
        _api(server, SponsorBlockApi.userInfo),
        queryParameters: {
          'userID': userId ?? Pref.blockUserID,
          'values': jsonEncode(query),
        },
        options: options,
      ),
    );
    if (res.statusCode == 200) {
      return Success(UserInfo.fromJson(res.data));
    }
    return getErrMsg(res);
  }

  static Future<LoadingState<List<SegmentItemModel>>> postSkipSegments({
    required String bvid,
    required int cid,
    required double videoDuration,
    required List<PostSegmentModel> segments,
  }) async {
    final res = await _request(
      (server) => Request().post(
        _api(server, SponsorBlockApi.skipSegments),
        data: {
          'videoID': bvid,
          'cid': cid.toString(),
          'userID': Pref.blockUserID,
          'userAgent': kDebugMode
              ? Constants.userAgent
              : '${Constants.appName}/${BuildConfig.versionName}',
          'videoDuration': videoDuration,
          'segments': segments
              .map(
                (item) => {
                  'segment': [item.segment.first, item.segment.second],
                  'category': item.category.name,
                  'actionType': item.actionType.name,
                },
              )
              .toList(),
        },
        options: options,
      ),
    );

    if (res.statusCode == 200) {
      if (res.data case final List list) {
        return Success(list.map((i) => SegmentItemModel.fromJson(i)).toList());
      }
    }
    return getErrMsg(res);
  }

  /// {
  ///   "bvID": string,     // B站视频BVID
  ///   "cid": string,      // 视频CID
  ///   "ytbID": string,    // YouTube视频ID
  ///   "UUID": string,     // 绑定记录的UUID（不是视频中片段的UUID，是绑定记录本身的UUID）
  ///   "votes": int,       // 绑定记录的投票数
  ///   "locked": int,      // 绑定记录是否锁定
  /// }
  /// TODO: show port video info dialog
  static Future<LoadingState<String>> getPortVideo({
    required String bvid,
    required int cid,
  }) async {
    final res = await _request(
      (server) => Request().get(
        _api(server, SponsorBlockApi.portVideo),
        queryParameters: {
          'videoID': bvid,
          'cid': cid.toString(),
        },
        options: options,
      ),
    );

    if (res.statusCode == 200) {
      if (res.data case final Map<String, dynamic> data) {
        if (data['ytbID'] case String ytbId) {
          return Success(ytbId);
        }
      }
    }
    return getErrMsg(res);
  }

  static Future<LoadingState<String>> postPortVideo({
    required String bvid,
    required int cid,
    required String ytbId,
    required int videoDuration,
  }) async {
    final res = await _request(
      (server) => Request().post(
        _api(server, SponsorBlockApi.portVideo),
        data: {
          'bvID': bvid,
          'cid': cid.toString(),
          'ytbID': ytbId,
          'userID': Pref.blockUserID,
          'biliDuration': videoDuration,
        },
        options: options,
      ),
    );

    if (res.statusCode == 200) {
      if (res.data case final Map<String, dynamic> data) {
        if (data['UUID'] case String uuid) {
          return Success(uuid);
        }
      }
    }
    return getErrMsg(res);
  }
}
