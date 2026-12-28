import 'package:PiliPlus/utils/release_notes_markdown.dart';
import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _notes = '''## 本版修改

本版没有自己的修改，只同步了上游代码。

## 上游 2.2.2-pre2 更新内容

修复 [#3796](https://github.com/bggRGjQaUbCoE/PiliPlus/issues/3796) [#3824](https://github.com/bggRGjQaUbCoE/PiliPlus/issues/3824)
直播支持长按点赞 **点亮灯牌**，见 `live` 页
- 列表一
  - 嵌套项 https://example.com/a.
1. 第一步

> 引用

<!-- 隐藏的注释 -->
---

本次构建：安卓 APK、macOS''';

Future<void> _pump(WidgetTester tester, String data) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(child: ReleaseNotesMarkdown(data)),
    ),
  ),
);

Iterable<TextSpan> _spans(WidgetTester tester) sync* {
  for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
    final List<TextSpan> spans = [];
    rich.text.visitChildren((span) {
      if (span is TextSpan) spans.add(span);
      return true;
    });
    yield* spans;
  }
}

void main() {
  testWidgets('renders headings, lists, rules and plain text', (tester) async {
    await _pump(tester, _notes);

    expect(find.text('本版修改', findRichText: true), findsOneWidget);
    expect(find.text('上游 2.2.2-pre2 更新内容', findRichText: true), findsOneWidget);
    expect(find.textContaining('##', findRichText: true), findsNothing);
    expect(find.textContaining('](', findRichText: true), findsNothing);
    expect(find.textContaining('**', findRichText: true), findsNothing);
    expect(find.textContaining('隐藏的注释', findRichText: true), findsNothing);
    expect(find.byType(Divider), findsOneWidget);
    expect(find.text('•'), findsNWidgets(2));
    expect(find.text('1.'), findsOneWidget);
    expect(find.text('本次构建：安卓 APK、macOS', findRichText: true), findsOneWidget);
  });

  testWidgets('links are tappable spans and bold is bold', (tester) async {
    await _pump(tester, _notes);
    final spans = _spans(tester).toList();

    final links = spans.where((s) => s.recognizer is TapGestureRecognizer);
    expect(links.map((s) => s.text), [
      '#3796',
      '#3824',
      'https://example.com/a',
    ]);
    final bold = spans.firstWhere((s) => s.text == '点亮灯牌');
    expect(bold.style?.fontWeight, FontWeight.bold);
    expect(spans.any((s) => s.text == 'live'), isTrue);
  });

  testWidgets('empty or plain bodies still render', (tester) async {
    await _pump(tester, '');
    expect(find.byType(ReleaseNotesMarkdown), findsOneWidget);
    await _pump(tester, '只有一行文字');
    expect(find.text('只有一行文字', findRichText: true), findsOneWidget);
  });
}
