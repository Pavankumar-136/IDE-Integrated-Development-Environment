import 'package:flutter_test/flutter_test.dart';
import 'package:ai_desktop_ide/ai_proposals.dart';

void main() {
  test('parses selected file proposals and fenced JSON', () {
    final result = parseProposals(
      '```json\n{"files":[{"path":"a.dart","content":"new"}]}\n```',
      {'a.dart'},
    );
    expect(result, {'a.dart': 'new'});
  });

  test('rejects unexpected or repeated files', () {
    expect(
      () => parseProposals('{"files":[{"path":"b","content":"x"}]}', {'a'}),
      throwsFormatException,
    );
    expect(
      () => parseProposals(
        '{"files":[{"path":"a","content":"x"},{"path":"a","content":"y"}]}',
        {'a'},
      ),
      throwsFormatException,
    );
  });
}
