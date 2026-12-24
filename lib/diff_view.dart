import 'dart:io';

import 'package:flutter/material.dart';

class DiffRow {
  final int? oldLine, newLine;
  final String oldText, newText;
  final bool changed;
  const DiffRow(
    this.oldLine,
    this.newLine,
    this.oldText,
    this.newText,
    this.changed,
  );
}

List<DiffRow> lineDiff(String before, String after) {
  final a = before.split('\n'), b = after.split('\n');
  if (a.length * b.length > 1000000) {
    return [
      for (var i = 0; i < (a.length > b.length ? a.length : b.length); i++)
        DiffRow(
          i < a.length ? i + 1 : null,
          i < b.length ? i + 1 : null,
          i < a.length ? a[i] : '',
          i < b.length ? b[i] : '',
          i >= a.length || i >= b.length || a[i] != b[i],
        ),
    ];
  }
  final lcs = List.generate(
    a.length + 1,
    (_) => List<int>.filled(b.length + 1, 0),
  );
  for (var i = a.length - 1; i >= 0; i--) {
    for (var j = b.length - 1; j >= 0; j--) {
      lcs[i][j] = a[i] == b[j]
          ? 1 + lcs[i + 1][j + 1]
          : (lcs[i + 1][j] > lcs[i][j + 1] ? lcs[i + 1][j] : lcs[i][j + 1]);
    }
  }
  final rows = <DiffRow>[];
  var i = 0, j = 0;
  while (i < a.length || j < b.length) {
    if (i < a.length && j < b.length && a[i] == b[j]) {
      rows.add(DiffRow(i + 1, j + 1, a[i], b[j], false));
      i++;
      j++;
    } else {
      final removed = <(int, String)>[], added = <(int, String)>[];
      while (i < a.length || j < b.length) {
        if (i < a.length && j < b.length && a[i] == b[j]) break;
        if (i < a.length && (j == b.length || lcs[i + 1][j] >= lcs[i][j + 1])) {
          removed.add((i + 1, a[i]));
          i++;
        } else {
          added.add((j + 1, b[j]));
          j++;
        }
      }
      for (
        var k = 0;
        k < (removed.length > added.length ? removed.length : added.length);
        k++
      ) {
        rows.add(
          DiffRow(
            k < removed.length ? removed[k].$1 : null,
            k < added.length ? added[k].$1 : null,
            k < removed.length ? removed[k].$2 : '',
            k < added.length ? added[k].$2 : '',
            true,
          ),
        );
      }
    }
  }
  return rows;
}

class SideBySideDiff extends StatelessWidget {
  final String before, after, leftTitle, rightTitle;
  const SideBySideDiff({
    super.key,
    required this.before,
    required this.after,
    this.leftTitle = 'Before',
    this.rightTitle = 'After',
  });
  @override
  Widget build(BuildContext context) {
    final rows = lineDiff(before, after);
    Widget cell(int? number, String text, bool changed, bool left) => Expanded(
      child: Container(
        color: changed
            ? (left
                  ? Colors.red.withValues(alpha: .17)
                  : Colors.green.withValues(alpha: .17))
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 38,
              child: Text(
                number?.toString() ?? '',
                style: const TextStyle(color: Colors.grey, fontSize: 11),
              ),
            ),
            Expanded(
              child: SelectableText(
                text.isEmpty ? ' ' : text,
                style: const TextStyle(fontFamily: 'Consolas', fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
    return Column(
      children: [
        Row(
          children: [
            Expanded(child: Text(leftTitle)),
            const VerticalDivider(),
            Expanded(child: Text(rightTitle)),
          ],
        ),
        const Divider(),
        Expanded(
          child: ListView.builder(
            itemCount: rows.length,
            itemBuilder: (_, i) {
              final r = rows[i];
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    cell(
                      r.oldLine,
                      r.oldText,
                      r.changed && r.oldLine != null,
                      true,
                    ),
                    const VerticalDivider(width: 1),
                    cell(
                      r.newLine,
                      r.newText,
                      r.changed && r.newLine != null,
                      false,
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

Future<void> showDiff(
  BuildContext context,
  String title,
  String before,
  String after, {
  String leftTitle = 'Before',
  String rightTitle = 'After',
}) => showDialog<void>(
  context: context,
  builder: (ctx) => AlertDialog(
    title: Text(title),
    content: SizedBox(
      width: 1000,
      height: 560,
      child: SideBySideDiff(
        before: before,
        after: after,
        leftTitle: leftTitle,
        rightTitle: rightTitle,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(ctx),
        child: const Text('Close'),
      ),
    ],
  ),
);

class GitHunks {
  final String header;
  final List<String> hunks;
  GitHunks(this.header, this.hunks);
  factory GitHunks.parse(String diff) {
    final parts = diff.split(RegExp(r'(?=^@@ )', multiLine: true));
    return GitHunks(parts.first, parts.skip(1).toList());
  }
}

class ConflictText {
  static final pattern = RegExp(
    r'^<<<<<<<[^\n]*\n([\s\S]*?)^=======\r?\n([\s\S]*?)^>>>>>>>[^\n]*(?:\n|$)',
    multiLine: true,
  );

  static String resolve(String content, String choice) {
    final match = pattern.firstMatch(content);
    if (match == null) throw const FormatException('No merge conflict found');
    final replacement = switch (choice) {
      'Current' => match.group(1)!,
      'Incoming' => match.group(2)!,
      'Both' => match.group(1)! + match.group(2)!,
      _ => throw ArgumentError.value(choice, 'choice'),
    };
    return content.replaceRange(match.start, match.end, replacement);
  }
}

class ConflictEditor extends StatefulWidget {
  final File file;
  const ConflictEditor({super.key, required this.file});
  @override
  State<ConflictEditor> createState() => _ConflictEditorState();
}

class _ConflictEditorState extends State<ConflictEditor> {
  late String content = widget.file.readAsStringSync();
  @override
  Widget build(BuildContext context) {
    final match = ConflictText.pattern.firstMatch(content);
    return AlertDialog(
      title: Text('Resolve conflict · ${widget.file.uri.pathSegments.last}'),
      content: SizedBox(
        width: 850,
        height: 430,
        child: match == null
            ? const Center(child: Text('No conflict markers remain.'))
            : SideBySideDiff(
                before: match.group(1)!,
                after: match.group(2)!,
                leftTitle: 'Current',
                rightTitle: 'Incoming',
              ),
      ),
      actions: [
        if (match != null)
          for (final choice in ['Current', 'Incoming', 'Both'])
            TextButton(
              onPressed: () => setState(() {
                content = ConflictText.resolve(content, choice);
              }),
              child: Text('Accept $choice'),
            ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: match != null
              ? null
              : () async {
                  await widget.file.writeAsString(content);
                  if (context.mounted) Navigator.pop(context);
                },
          child: const Text('Save resolution'),
        ),
      ],
    );
  }
}
