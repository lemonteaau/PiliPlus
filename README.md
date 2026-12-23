<div align="center">
    <img width="140" height="140" src="assets/images/logo/logo.png">
    <h1>PiliPlus 海外加速版</h1>
    <p>基于 <a href="https://github.com/bggRGjQaUbCoE/PiliPlus">PiliPlus</a>，自动跟进上游更新。</p>
    <p>
        <a href="https://github.com/lemonteaau/PiliPlus/stargazers"><img src="https://img.shields.io/github/stars/lemonteaau/PiliPlus" alt="GitHub Stars"></a>
        <a href="https://github.com/lemonteaau/PiliPlus/releases"><img src="https://img.shields.io/github/downloads/lemonteaau/PiliPlus/total" alt="Downloads"></a>
    </p>
</div>

## 和原版的区别

- **多线程加速**：视频拆成小块，从多个 CDN 节点同时下载。默认开启，番剧和电影也支持，直播不加速。移植自 [B站线程撕裂者](https://github.com/MrTangLuyao/Bilibili-thread-ripper)，选项在「设置 → 音视频设置」，实现细节见 [docs/thread-ripper.md](docs/thread-ripper.md)。
- **空降助手可用**：原来的服务器 bsbsb.top 已经关停，默认改用 [BilibiliSponsorBlock 社区](https://github.com/BilibiliSponsorBlock)维护的服务器，主域名连不上时自动换备用域名。它能跳过视频里的广告、片头片尾等片段，需要在「设置 → 其它设置」里打开。
- **打开就有推荐**：每次使用时在后台提前存好下一批首页推荐和封面，下次冷启动直接显示，不用等加载；没网时也能看到上次存下的内容。默认开启，可以在「设置 → 推荐流设置」里关掉。

其余功能与原版相同，见[原版介绍](https://github.com/bggRGjQaUbCoE/PiliPlus#readme)。

## 下载

到 [Releases](../../releases/latest) 下载：

| 设备 | 文件 |
| --- | --- |
| 安卓 | `app-arm64-v8a-release.apk`（老设备用 `armeabi-v7a`，模拟器用 `x86_64`） |
| iPhone、iPad | `PiliPlus-custom-ios-unsigned.ipa` |
| Windows | `…-windows-x64-setup.exe`（安装版）或 `…-portable.zip`（免安装） |
| macOS | `PiliPlus-custom-macos.dmg` |
| Linux | `.deb`、`.rpm`、`.AppImage` 或 `.tar.gz` |

- **安卓**：可以和原版同时安装，数据互不相通。
- **iPhone、iPad**：安装包未签名，需要用 [SideStore](https://sidestore.io) 或 [AltStore](https://altstore.io) 等工具自签安装。
- **macOS**：第一次打开会被系统拦下，到「系统设置 → 隐私与安全性」点「仍要打开」。

## 致谢

- [PiliPlus](https://github.com/bggRGjQaUbCoE/PiliPlus)：本项目的上游。它源自 [PiliPalaX](https://github.com/orz12/PiliPalaX) 和 [pilipala](https://github.com/guozhigq/pilipala)。
- [Bilibili-thread-ripper](https://github.com/MrTangLuyao/Bilibili-thread-ripper)：多线程下载的来源（[MIT 许可](docs/licenses/bilibili-thread-ripper.txt)）。
- [BilibiliSponsorBlock](https://github.com/BilibiliSponsorBlock)：空降助手的社区[服务器](https://github.com/BilibiliSponsorBlock/server)和[浏览器插件](https://github.com/BilibiliSponsorBlock/plugin)，片段由用户共同标注。
- [SponsorBlock](https://github.com/ajayyy/SponsorBlock)：空降助手的原型，YouTube 上的同类项目。

## 许可

[GPL-3.0](LICENSE)，与上游相同。仅供学习和测试，与哔哩哔哩官方无关。
