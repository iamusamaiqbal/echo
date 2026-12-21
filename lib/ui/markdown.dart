// flutter_markdown_plus still reads package:flutter/material's Theme, which
// Flutter 3.50 deprecated in favor of package:material_ui. Without a
// flutter/material Theme above it, replies would render in the default light
// style (black text on our dark background), so this file provides one.
// ignore: deprecated_member_use
import 'package:flutter/material.dart' as legacy;
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

import '../services/agent.dart';
import 'theme.dart';

class AppMarkdown extends StatelessWidget {
  const AppMarkdown(this.data, {super.key});

  final String data;

  @override
  Widget build(BuildContext context) {
    final Palette p = context.palette;
    final TextTheme t = context.text;
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final TextStyle body = t.bodyLarge!.copyWith(color: p.text);
    final TextStyle code = TextStyle(
      fontFamily: 'monospace',
      fontSize: 13.5,
      height: 1.5,
      color: p.text,
      backgroundColor: p.raised,
    );

    final MarkdownStyleSheet sheet = MarkdownStyleSheet(
      p: body,
      a: body.copyWith(color: p.accent2, decoration: TextDecoration.underline),
      strong: body.copyWith(fontWeight: FontWeight.w600),
      em: body.copyWith(fontStyle: FontStyle.italic),
      del: body.copyWith(decoration: TextDecoration.lineThrough),
      h1: t.headlineSmall,
      h2: t.titleLarge,
      h3: t.titleMedium,
      h4: t.titleSmall,
      h5: t.titleSmall,
      h6: t.titleSmall,
      h1Padding: const EdgeInsets.only(top: 8),
      h2Padding: const EdgeInsets.only(top: 8),
      h3Padding: const EdgeInsets.only(top: 6),
      listBullet: body.copyWith(color: p.muted),
      listIndent: 22,
      blockSpacing: 8,
      code: code,
      codeblockPadding: const EdgeInsets.all(14),
      codeblockDecoration: BoxDecoration(
        color: p.raised,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.border),
      ),
      blockquote: body.copyWith(color: p.muted),
      blockquotePadding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
      blockquoteDecoration: BoxDecoration(
        border: Border(left: BorderSide(color: p.accent, width: 3)),
      ),
      tableHead: body.copyWith(fontWeight: FontWeight.w600),
      tableBody: body,
      tableBorder: TableBorder.all(color: p.border),
      tableCellsPadding: const EdgeInsets.symmetric(
        horizontal: 10,
        vertical: 6,
      ),
      horizontalRuleDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: p.border)),
      ),
      checkbox: body.copyWith(color: p.accent),
    );

    return legacy.Theme(
      data: legacy.ThemeData(
        brightness: dark ? Brightness.dark : Brightness.light,
        fontFamily: 'Inter',
        textSelectionTheme: legacy.TextSelectionThemeData(
          selectionColor: p.accent.withValues(alpha: 0.35),
          cursorColor: p.accent,
        ),
      ),
      child: MarkdownBody(
        data: plainMath(data),
        selectable: true,
        styleSheet: sheet,
        softLineBreak: true,
      ),
    );
  }
}

/// Where a reply that is still being written can be cut: the text before
/// it is whole Markdown blocks that later words can't change. 0 when there
/// is no such place yet.
///
/// A cut sits after a blank line, outside code blocks. A list item, table
/// row, quote or indented line can join the block above when that block is
/// one too, so it is only cut from a plain paragraph or heading.
int stableSplit(String text) {
  int best = 0;
  int fences = 0;
  int from = 0;
  while (true) {
    final int gap = text.indexOf('\n\n', from);
    if (gap < 0) break;
    fences += '```'.allMatches(text.substring(from, gap)).length;
    int next = gap + 2;
    while (next < text.length && text[next] == '\n') {
      next++;
    }
    if (next >= text.length) break;
    final String before = text.substring(
      text.lastIndexOf('\n', gap - 1) + 1,
      gap,
    );
    if (fences.isEven &&
        (!_joins(text[next]) || (before.isNotEmpty && !_joins(before[0])))) {
      best = next;
    }
    from = gap + 2;
  }
  return best;
}

/// Whether a line starting with [c] can belong to the block above it.
bool _joins(String c) =>
    ' \t-*+|>'.contains(c) || (c.codeUnitAt(0) >= 48 && c.codeUnitAt(0) <= 57);

/// Markdown for a reply being written. Finished paragraphs are built once
/// and kept; only the paragraph still being written is parsed again as
/// words arrive, so long replies don't get slower to draw as they grow.
class StreamingMarkdown extends StatefulWidget {
  const StreamingMarkdown(this.data, {super.key});

  final String data;

  @override
  State<StreamingMarkdown> createState() => _StreamingMarkdownState();
}

class _StreamingMarkdownState extends State<StreamingMarkdown> {
  String _head = '';
  Widget? _done;

  @override
  Widget build(BuildContext context) {
    final String data = widget.data;
    final int cut = stableSplit(data);
    final String head = data.substring(0, cut).trimRight();
    if (head != _head) {
      _head = head;
      _done = head.isEmpty ? null : RepaintBoundary(child: AppMarkdown(head));
    }
    final String tail = data.substring(cut);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        ?_done,
        if (_done != null && tail.trim().isNotEmpty) const SizedBox(height: 8),
        if (tail.trim().isNotEmpty) AppMarkdown(tail),
      ],
    );
  }
}
