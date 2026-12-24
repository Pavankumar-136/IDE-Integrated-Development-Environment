import 'package:flutter_test/flutter_test.dart';
import 'package:ai_desktop_ide/diff_view.dart';
import 'package:xterm/xterm.dart';

void main() {
  test('diff aligns inserted lines', () {
    final rows = lineDiff('one\ntwo', 'one\nnew\ntwo');
    expect(rows.length, 3);
    expect(rows[1].changed, true);
    expect(rows[1].newText, 'new');
    expect(rows[2].oldLine, 2);
  });
  test('git hunks retain patch headers', () {
    final parsed = GitHunks.parse(
      '--- a/a\n+++ b/a\n@@ -1 +1 @@\n-a\n+b\n@@ -5 +5 @@\n-c\n+d\n',
    );
    expect(parsed.hunks.length, 2);
    expect(parsed.header, contains('+++ b/a'));
  });
  test('terminal handles carriage return and erase', () {
    final terminal = Terminal();
    terminal.write('hello\rhi\x1b[K');
    expect(terminal.buffer.lines[0].getText(), startsWith('hi'));
    expect(terminal.buffer.lines[0].getText(), isNot(contains('hello')));
  });
  test('terminal restores alternate screen', () {
    final terminal = Terminal();
    terminal.write('main\x1b[?1049hother\x1b[?1049l');
    expect(terminal.buffer.lines[0].getText(), startsWith('main'));
    expect(terminal.buffer.lines[0].getText(), isNot(contains('other')));
  });
}
