class WorkspaceEdits {
  static int offset(String text, Map position) {
    final line = position['line'] as int;
    final character = position['character'] as int;
    if (line < 0 || character < 0) {
      throw const FormatException('Negative position');
    }
    final lines = text.split('\n');
    if (line >= lines.length) {
      throw const FormatException('Line outside document');
    }
    final length = lines[line].endsWith('\r')
        ? lines[line].length - 1
        : lines[line].length;
    if (character > length) {
      throw const FormatException('Character outside line');
    }
    var result = character;
    for (var i = 0; i < line; i++) {
      result += lines[i].length + 1;
    }
    return result;
  }

  static String apply(String text, List edits) {
    final ranges = <(int, int, String)>[];
    for (final edit in edits) {
      final range = edit['range'] as Map;
      ranges.add((
        offset(text, range['start'] as Map),
        offset(text, range['end'] as Map),
        edit['newText'] as String,
      ));
    }
    ranges.sort((a, b) {
      final start = b.$1.compareTo(a.$1);
      return start == 0 ? b.$2.compareTo(a.$2) : start;
    });
    var end = text.length;
    var result = text;
    for (final edit in ranges) {
      if (edit.$1 > edit.$2 || edit.$2 > end) {
        throw const FormatException('Overlapping edits');
      }
      result = result.replaceRange(edit.$1, edit.$2, edit.$3);
      end = edit.$1;
    }
    return result;
  }

  static Map<String, List> documents(Map edit) {
    final result = <String, List>{};
    final changes = edit['changes'];
    if (changes is Map) {
      for (final entry in changes.entries) {
        result[entry.key as String] = entry.value as List;
      }
    }
    final documentChanges = edit['documentChanges'];
    if (documentChanges is List) {
      for (final change in documentChanges) {
        if (change is! Map || change['textDocument'] is! Map) continue;
        if (change['edits'] is! List) {
          throw const FormatException('Document change has no edit list');
        }
        final uri = change['textDocument']['uri'] as String;
        if (result.containsKey(uri)) {
          throw const FormatException('Repeated document edits');
        }
        result[uri] = change['edits'] as List;
      }
    }
    return result;
  }

  static List<Map> resources(Map edit) {
    final result = <Map>[];
    final documentChanges = edit['documentChanges'];
    if (documentChanges is List) {
      for (final change in documentChanges) {
        if (change is! Map || change['textDocument'] is Map) continue;
        if (!const {'create', 'rename', 'delete'}.contains(change['kind'])) {
          throw const FormatException('Unsupported LSP resource operation');
        }
        result.add(Map.from(change));
      }
    }
    return result;
  }
}
