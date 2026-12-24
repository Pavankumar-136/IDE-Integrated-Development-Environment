import 'dart:convert';

import 'package:flutter/material.dart';

Map<String, String> parseProposals(String response, Set<String> allowed) {
  final cleaned = response
      .trim()
      .replaceFirst(RegExp(r'^\x60\x60\x60(?:json)?\s*'), '')
      .replaceFirst(RegExp(r'\s*\x60\x60\x60$'), '');
  final data = jsonDecode(cleaned);
  if (data is! Map || data['files'] is! List) {
    throw const FormatException('Expected a files list');
  }
  final result = <String, String>{};
  for (final entry in data['files'] as List) {
    if (entry is! Map ||
        entry['path'] is! String ||
        entry['content'] is! String) {
      throw const FormatException('Invalid file proposal');
    }
    final path = entry['path'] as String;
    if (!allowed.contains(path) || result.containsKey(path)) {
      throw FormatException('Unexpected or repeated file: $path');
    }
    result[path] = entry['content'] as String;
  }
  return result;
}

class MultiFileProposal extends StatefulWidget {
  final Map<String, String> files;
  final String initial;
  final Future<String> Function(String) ask;
  const MultiFileProposal({
    super.key,
    required this.files,
    required this.initial,
    required this.ask,
  });
  @override
  State<MultiFileProposal> createState() => _MultiFileProposalState();
}

class _MultiFileProposalState extends State<MultiFileProposal> {
  late final selected = <String>{widget.initial};
  final task = TextEditingController();
  Map<String, String> proposed = {};
  final accepted = <String>{};
  String? preview, error;
  bool busy = false;
  @override
  void dispose() {
    task.dispose();
    super.dispose();
  }

  Future<void> generate() async {
    if (task.text.trim().isEmpty || selected.isEmpty) return;
    setState(() {
      busy = true;
      error = null;
      proposed = {};
      accepted.clear();
    });
    try {
      final result = await widget.ask(
        'Return JSON only with shape {"files":[{"path":"exact path","content":"complete updated file"}]}. '
        'Only change the supplied files. Task: ${task.text}\nFiles: '
        '${jsonEncode({for (final p in selected) p: widget.files[p]})}',
      );
      final parsed = parseProposals(result, selected);
      if (mounted) {
        setState(() {
          proposed = parsed;
          accepted.addAll(parsed.keys);
          preview = parsed.keys.firstOrNull;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Review AI changes'),
    content: SizedBox(
      width: 900,
      height: 520,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: task,
            decoration: const InputDecoration(labelText: 'Describe the change'),
          ),
          if (busy) const LinearProgressIndicator(),
          if (error != null)
            Text(error!, style: const TextStyle(color: Colors.red)),
          Expanded(
            child: Row(
              children: [
                SizedBox(
                  width: 230,
                  child: ListView(
                    children: [
                      for (final path in widget.files.keys)
                        ListTile(
                          dense: true,
                          selected: preview == path,
                          title: Text(
                            path.split(RegExp(r'[\\/]')).last,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            path,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () {
                            if (proposed.containsKey(path)) {
                              setState(() => preview = path);
                            }
                          },
                          trailing: Checkbox(
                            value: proposed.isEmpty
                                ? selected.contains(path)
                                : accepted.contains(path),
                            onChanged: (v) => setState(() {
                              final set = proposed.isEmpty
                                  ? selected
                                  : accepted;
                              if (v == true) {
                                set.add(path);
                              } else {
                                set.remove(path);
                              }
                              if (proposed.containsKey(path)) preview = path;
                            }),
                          ),
                        ),
                    ],
                  ),
                ),
                const VerticalDivider(),
                Expanded(
                  child: proposed.isEmpty || preview == null
                      ? const Center(
                          child: Text('Choose files and generate a proposal'),
                        )
                      : Row(
                          children: [
                            for (final pair in [
                              ('Current', widget.files[preview] ?? ''),
                              ('Proposed', proposed[preview] ?? ''),
                            ])
                              Expanded(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Text(
                                      pair.$1,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    Expanded(
                                      child: SingleChildScrollView(
                                        child: SelectableText(
                                          pair.$2,
                                          style: const TextStyle(
                                            fontFamily: 'Consolas',
                                            fontSize: 12,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      TextButton(
        onPressed: busy ? null : generate,
        child: const Text('Generate proposal'),
      ),
      FilledButton(
        onPressed: busy || accepted.isEmpty
            ? null
            : () => Navigator.pop(context, {
                for (final p in accepted) p: proposed[p]!,
              }),
        child: const Text('Apply selected'),
      ),
    ],
  );
}
