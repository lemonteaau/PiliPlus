import 'dart:async';

import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/rcmd_source.dart';
import 'package:PiliPlus/pages/common/common_controller.dart'
    show RefreshImplMixin;
import 'package:PiliPlus/pages/common/common_list_controller.dart';
import 'package:PiliPlus/services/rcmd_prefetch.dart';
import 'package:PiliPlus/utils/extension/scroll_controller_ext.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter/widgets.dart'
    show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;

class RcmdController extends CommonListController
    with RefreshImplMixin, WidgetsBindingObserver {
  late bool enableSaveLastData = Pref.enableSaveLastData;

  /// 可在设置页切换后立即生效，无需重启
  RcmdSource rcmdSource = Pref.rcmdSource;

  int? lastRefreshAt;
  late bool savedRcmdTip = Pref.savedRcmdTip;

  @override
  bool get isEnd => false;

  @override
  void onInit() {
    super.onInit();
    page = 0;
    if (RcmdPrefetch.take(rcmdSource) case final prefetched?) {
      // 上次运行时已经备好这一批，直接显示，之后从下一页继续加载
      loadingState.value = Success(prefetched);
      page = 1;
    } else {
      queryData();
    }
    // 错开启动阶段，再为下次启动准备
    _prefetchTimer = Timer(
      const Duration(seconds: 3),
      () => RcmdPrefetch.prepare(rcmdSource),
    );
    WidgetsBinding.instance.addObserver(this);
  }

  Timer? _prefetchTimer;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      RcmdPrefetch.refreshIfStale(rcmdSource);
    }
  }

  @override
  void onClose() {
    _prefetchTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.onClose();
  }

  @override
  Future<LoadingState> customGetData() {
    return VideoHttp.rcmdList(rcmdSource, freshIdx: page);
  }

  @override
  bool handleError(String? errMsg) {
    if (loadingState.value is Loading) {
      // 首屏还没有内容：用存下的推荐兜底，没有就显示错误，而不是一直停在骨架屏
      final fallback = RcmdPrefetch.take(rcmdSource, allowExpired: true);
      if (fallback == null) return false;
      loadingState.value = Success(fallback);
      return true;
    }
    return enableSaveLastData &&
        loadingState.value.dataOrNull?.isNotEmpty == true;
  }

  @override
  void handleListResponse(List dataList) {
    if (enableSaveLastData && page == 0) {
      if (loadingState.value case Success(:final response)) {
        if (response != null && response.isNotEmpty) {
          if (savedRcmdTip) {
            lastRefreshAt = dataList.length;
          }
          if (response.length > 200) {
            dataList.addAll(response.take(50));
          } else {
            dataList.addAll(response);
          }
        }
      }
    }
  }

  @override
  Future<void> onRefresh() {
    page = 0;
    isEnd = false;
    return queryData();
  }

  void toTopAndRefresh() {
    scrollController.jumpToTop();
    showRefresh();
  }
}
