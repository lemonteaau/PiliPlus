import 'package:PiliPlus/utils/page_utils.dart';
import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:material_ui/material_ui.dart';

/// Renders the Markdown of a GitHub release body in the update dialog.
///
/// Release notes only use a small part of Markdown, so this covers that part
/// rather than adding a package (a new dependency would conflict with every
/// upstream dependency upgrade): `#` headings, `-`/`*`/`1.` lists, `>` quotes,
/// ``` code blocks, `---` rules, and inline links, images (as links), `**bold**`,
/// `` `code` `` and bare URLs. As on GitHub, a single line break is kept.
class ReleaseNotesMarkdown extends StatefulWidget {
  const ReleaseNotesMarkdown(this.data, {super.key});

  final String data;

  @override
  State<ReleaseNotesMarkdown> createState() => _ReleaseNotesMarkdownState();
}

enum _BlockType { paragraph, heading, bullet, ordered, quote, code, rule }

class _Block {
  _Block(this.type, this.text, {this.level = 0, this.marker = ''});

  final _BlockType type;
  final String text;
  final int level;
  final String marker;
}

class _ReleaseNotesMarkdownState extends State<ReleaseNotesMarkdown> {
  final List<TapGestureRecognizer> _recognizers = [];

  static final _heading = RegExp(r'^(#{1,6})\s+(.*?)\s*#*\s*$');
  static final _rule = RegExp(r'^ {0,3}([-*_])(?:\s*\1){2,}\s*$');
  static final _bullet = RegExp(r'^(\s*)[-*+]\s+(.*)$');
  static final _ordered = RegExp(r'^(\s*)(\d+)[.)]\s+(.*)$');
  static final _quote = RegExp(r'^\s*>\s?(.*)$');
  static final _fence = RegExp(r'^\s*(```|~~~)');
  static final _comment = RegExp(r'<!--[\s\S]*?-->');
  static final _inline = RegExp(
    r'!?\[([^\]]*)\]\(<?([^)\s>]+)>?(?:\s+"[^"]*")?\)' // link or image
    r'|\*\*(.+?)\*\*|__(.+?)__' // bold
    r'|`([^`]+)`' // code
    r'|(https?://[^\s<>()（）]+[^\s<>()（）.,;:!?。，；：！？])', // bare URL
  );

  List<_Block> _parse(String source) {
    final lines = source
        .replaceAll('\r\n', '\n')
        .replaceAll(_comment, '')
        .split('\n');
    final blocks = <_Block>[];
    final paragraph = <String>[];
    void flush() {
      if (paragraph.isNotEmpty) {
        blocks.add(_Block(_BlockType.paragraph, paragraph.join('\n')));
        paragraph.clear();
      }
    }

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.trim().isEmpty) {
        flush();
        continue;
      }
      if (_fence.hasMatch(line)) {
        flush();
        final code = <String>[];
        for (i++; i < lines.length && !_fence.hasMatch(lines[i]); i++) {
          code.add(lines[i]);
        }
        blocks.add(_Block(_BlockType.code, code.join('\n')));
        continue;
      }
      RegExpMatch? m;
      if ((m = _heading.firstMatch(line)) != null) {
        flush();
        blocks.add(
          _Block(_BlockType.heading, m!.group(2)!, level: m.group(1)!.length),
        );
      } else if (_rule.hasMatch(line)) {
        flush();
        blocks.add(_Block(_BlockType.rule, ''));
      } else if ((m = _bullet.firstMatch(line)) != null) {
        flush();
        blocks.add(
          _Block(
            _BlockType.bullet,
            m!.group(2)!,
            level: m.group(1)!.length ~/ 2,
            marker: '•',
          ),
        );
      } else if ((m = _ordered.firstMatch(line)) != null) {
        flush();
        blocks.add(
          _Block(
            _BlockType.ordered,
            m!.group(3)!,
            level: m.group(1)!.length ~/ 2,
            marker: '${m.group(2)}.',
          ),
        );
      } else if ((m = _quote.firstMatch(line)) != null) {
        final previous = blocks.isNotEmpty && paragraph.isEmpty
            ? blocks.last
            : null;
        flush();
        if (previous?.type == _BlockType.quote) {
          blocks[blocks.length - 1] = _Block(
            _BlockType.quote,
            '${previous!.text}\n${m!.group(1)}',
          );
        } else {
          blocks.add(_Block(_BlockType.quote, m!.group(1)!));
        }
      } else {
        paragraph.add(line.trimRight());
      }
    }
    flush();
    return blocks;
  }

  TextSpan _spans(String text, TextStyle? style, ColorScheme colorScheme) {
    final children = <InlineSpan>[];
    var start = 0;
    for (final m in _inline.allMatches(text)) {
      if (m.start > start) {
        children.add(TextSpan(text: text.substring(start, m.start)));
      }
      start = m.end;
      final String? url = m.group(2) ?? m.group(6);
      if (url != null) {
        final label = m.group(1) ?? url;
        final recognizer = TapGestureRecognizer()
          ..onTap = () => PageUtils.launchURL(url);
        _recognizers.add(recognizer);
        children.add(
          TextSpan(
            text: label.isEmpty ? url : label,
            style: TextStyle(color: colorScheme.primary),
            recognizer: recognizer,
          ),
        );
      } else if (m.group(3) != null || m.group(4) != null) {
        children.add(
          TextSpan(
            text: m.group(3) ?? m.group(4),
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        );
      } else {
        children.add(
          TextSpan(
            text: m.group(5),
            style: TextStyle(
              fontFamily: 'monospace',
              backgroundColor: colorScheme.surfaceContainerHighest,
            ),
          ),
        );
      }
    }
    if (start < text.length) {
      children.add(TextSpan(text: text.substring(start)));
    }
    return TextSpan(style: style, children: children);
  }

  void _disposeRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final body = textTheme.bodyMedium;
    final children = <Widget>[];
    for (final block in _parse(widget.data)) {
      switch (block.type) {
        case _BlockType.heading:
          final style = switch (block.level) {
            1 => textTheme.titleLarge,
            2 => textTheme.titleMedium,
            _ => textTheme.titleSmall,
          }?.copyWith(fontWeight: FontWeight.bold);
          children.add(
            Padding(
              padding: EdgeInsets.only(
                top: children.isEmpty ? 0 : 12,
                bottom: 4,
              ),
              child: Text.rich(_spans(block.text, style, colorScheme)),
            ),
          );
        case _BlockType.paragraph:
          children.add(
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text.rich(_spans(block.text, body, colorScheme)),
            ),
          );
        case _BlockType.bullet || _BlockType.ordered:
          children.add(
            Padding(
              padding: EdgeInsets.only(left: 4 + 16.0 * block.level, top: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: block.type == _BlockType.bullet ? 14 : 22,
                    child: Text(block.marker, style: body),
                  ),
                  Expanded(
                    child: Text.rich(_spans(block.text, body, colorScheme)),
                  ),
                ],
              ),
            ),
          );
        case _BlockType.quote:
          children.add(
            Container(
              margin: const EdgeInsets.symmetric(vertical: 4),
              padding: const EdgeInsets.only(left: 10),
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(color: colorScheme.outlineVariant, width: 3),
                ),
              ),
              child: Text.rich(
                _spans(
                  block.text,
                  body?.copyWith(color: colorScheme.onSurfaceVariant),
                  colorScheme,
                ),
              ),
            ),
          );
        case _BlockType.code:
          children.add(
            Container(
              width: double.infinity,
              margin: const EdgeInsets.symmetric(vertical: 4),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                block.text,
                style: body?.copyWith(fontFamily: 'monospace'),
              ),
            ),
          );
        case _BlockType.rule:
          children.add(const Divider(height: 16));
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }
}
