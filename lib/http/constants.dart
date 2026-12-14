abstract final class HttpString {
  static const String baseUrl = 'https://www.bilibili.com';
  static const String apiBaseUrl = 'https://api.bilibili.com';
  static const String tUrl = 'https://api.vc.bilibili.com';
  static const String appBaseUrl = 'https://app.bilibili.com';
  static const String liveBaseUrl = 'https://api.live.bilibili.com';
  static const String liveTraceBaseUrl = 'https://live-trace.bilibili.com';
  static const String liveUrl = 'https://live.bilibili.com';
  static const String passBaseUrl = 'https://passport.bilibili.com';
  static const String messageBaseUrl = 'https://message.bilibili.com';
  static const String dynamicShareBaseUrl = 'https://t.bilibili.com';
  static const String opusBaseUrl = 'https://www.bilibili.com/opus';
  static const String spaceBaseUrl = 'https://space.bilibili.com';
  static const String accountBaseUrl = 'https://account.bilibili.com';
  static const String mallBaseUrl = 'https://mall.bilibili.com';

  static const String sponsorBlockBaseUrl = 'https://bsb.prts.cc';

  /// 社区服务器的备用域名，和 [sponsorBlockBaseUrl] 是同一台服务器
  static const String sponsorBlockBackupUrl = 'https://bsb.mugendaimewtype.com';

  /// 互为备用的官方地址：用的是其中一个时，连不上就自动换另一个
  static const List<String> sponsorBlockOfficialUrls = [
    sponsorBlockBaseUrl,
    sponsorBlockBackupUrl,
  ];

  /// 原空降助手服务器，已关停；存着这个地址的用户改用新的默认地址
  static const String deadSponsorBlockBaseUrl = 'https://www.bsbsb.top';

  /// 社区维护的服务器目录，官方地址都连不上时从里面挑镜像
  static const String sponsorBlockServerListUrl =
      'https://raw.githubusercontent.com/BilibiliSponsorBlock/server_list/main/data/servers.json';
}
