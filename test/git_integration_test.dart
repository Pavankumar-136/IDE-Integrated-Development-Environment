import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ai_desktop_ide/diff_view.dart';

Future<ProcessResult> git(Directory repository, List<String> args) =>
    Process.run('git', args, workingDirectory: repository.path);

void main() {
  test('real Git repo stages one hunk and resolves a merge conflict', () async {
    final repo = Directory(
      '${Directory.current.path}\\.worktemp\\git-integration-${DateTime.now().microsecondsSinceEpoch}',
    );
    await repo.create(recursive: true);
    Future<String> run(List<String> args) async {
      final result = await git(repo, args);
      if (result.exitCode != 0) {
        throw ProcessException(
          'git',
          args,
          '${result.stderr}',
          result.exitCode,
        );
      }
      return result.stdout as String;
    }

    try {
      await run(['init', '-b', 'main']);
      await run(['config', 'user.name', 'Lumen Test']);
      await run(['config', 'user.email', 'lumen-test@example.invalid']);
      final file = File('${repo.path}\\sample.txt');
      await file.writeAsString(
        List.generate(12, (i) => 'line ${i + 1}').join('\n'),
      );
      await run(['add', '.']);
      await run(['commit', '-m', 'base']);

      final lines = (await file.readAsString()).split('\n');
      lines[1] = 'first selected change';
      lines[10] = 'second remaining change';
      await file.writeAsString(lines.join('\n'));
      final diff = await run(['diff']);
      final hunks = GitHunks.parse(diff);
      expect(hunks.hunks, hasLength(2));
      final patch = await Process.start('git', [
        'apply',
        '--cached',
        '-',
      ], workingDirectory: repo.path);
      final errors = patch.stderr.transform(utf8.decoder).join();
      patch.stdin.write(hunks.header + hunks.hunks.first);
      await patch.stdin.close();
      expect(await patch.exitCode, 0, reason: await errors);
      expect(
        (await run(['diff', '--cached', '--numstat'])).trim(),
        '1\t1\tsample.txt',
      );
      expect((await run(['diff', '--numstat'])).trim(), '1\t1\tsample.txt');

      await run(['add', '.']);
      await run(['commit', '-m', 'selective work']);
      await run(['switch', '-c', 'feature']);
      var content = (await file.readAsString()).replaceFirst(
        'first selected change',
        'incoming value',
      );
      await file.writeAsString(content);
      await run(['commit', '-am', 'incoming']);
      await run(['switch', 'main']);
      content = (await file.readAsString()).replaceFirst(
        'first selected change',
        'current value',
      );
      await file.writeAsString(content);
      await run(['commit', '-am', 'current']);
      final merge = await git(repo, ['merge', '--no-edit', 'feature']);
      expect(merge.exitCode, isNot(0));
      content = await file.readAsString();
      expect(ConflictText.pattern.hasMatch(content), isTrue);
      content = ConflictText.resolve(content, 'Incoming');
      await file.writeAsString(content);
      expect(ConflictText.pattern.hasMatch(content), isFalse);
      expect(content, contains('incoming value'));
      await run(['add', 'sample.txt']);
      await run(['commit', '-m', 'resolve conflict']);
      expect((await run(['status', '--porcelain'])).trim(), isEmpty);
    } finally {
      await repo.delete(recursive: true);
    }
  });
}
