import 'package:flutter_test/flutter_test.dart';
import 'package:ai_desktop_ide/workspace_edits.dart';

Map edit(int line, int start, int end, String text) => {
  'range': {
    'start': {'line': line, 'character': start},
    'end': {'line': line, 'character': end},
  },
  'newText': text,
};

void main() {
  test('applies edits from the end of a document', () {
    expect(
      WorkspaceEdits.apply('one\ntwo', [
        edit(0, 0, 3, 'first'),
        edit(1, 0, 3, 'second'),
      ]),
      'first\nsecond',
    );
  });
  test('handles UTF-16 offsets and CRLF', () {
    expect(
      WorkspaceEdits.apply('😀x\r\nend', [
        edit(0, 2, 3, 'y'),
        edit(1, 0, 3, 'done'),
      ]),
      '😀y\r\ndone',
    );
  });
  test('rejects overlapping edits', () {
    expect(
      () =>
          WorkspaceEdits.apply('abc', [edit(0, 0, 2, 'x'), edit(0, 1, 3, 'y')]),
      throwsFormatException,
    );
  });
  test('collects changes across documents', () {
    final changes = WorkspaceEdits.documents({
      'documentChanges': [
        {
          'textDocument': {'uri': 'file:///a.dart'},
          'edits': [edit(0, 0, 1, 'x')],
        },
        {
          'textDocument': {'uri': 'file:///b.dart'},
          'edits': [edit(0, 0, 1, 'y')],
        },
      ],
    });
    expect(changes.keys, containsAll(['file:///a.dart', 'file:///b.dart']));
  });
  test('separates text edits from resource operations', () {
    final workspaceEdit = {
      'documentChanges': [
        {
          'textDocument': {'uri': 'file:///a.dart'},
          'edits': [edit(0, 0, 0, 'import \'b.dart\';\n')],
        },
        {
          'kind': 'rename',
          'oldUri': 'file:///a.dart',
          'newUri': 'file:///renamed.dart',
          'options': {'overwrite': false},
        },
      ],
    };
    expect(WorkspaceEdits.documents(workspaceEdit).keys, ['file:///a.dart']);
    expect(WorkspaceEdits.resources(workspaceEdit).single['kind'], 'rename');
  });
}
