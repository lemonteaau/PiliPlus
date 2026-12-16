import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/skip_type.dart';

/// 各类别默认的跳过方式，照社区空降助手插件（BilibiliSponsorBlock/plugin，
/// `src/config.ts` 里的 `categorySelections`）设置：插件的“自动跳过”每次播到
/// 片段都会跳，对应总是跳过；“手动跳过”对应手动跳过；“只显示”对应仅显示；
/// “关闭”对应禁用。惊吓片段在插件里是自动静音，本 App 没有静音，一律按跳过处理。
/// 以后新增、这里没列的类别用上游原来的默认值跳过一次。
const Map<SegmentType, SkipType> _defaultSkipTypes = {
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

extension SegmentTypeDefaultSkip on SegmentType {
  SkipType get defaultSkipType => _defaultSkipTypes[this] ?? SkipType.skipOnce;
}
