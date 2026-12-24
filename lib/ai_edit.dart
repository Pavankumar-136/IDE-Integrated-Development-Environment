import 'package:flutter/material.dart';

class AiEditDialog extends StatefulWidget {
  final String filename, original;
  final Future<String> Function(String) ask;
  const AiEditDialog({
    super.key,
    required this.filename,
    required this.original,
    required this.ask,
  });
  @override
  State<AiEditDialog> createState() => _AiEditDialogState();
}

class _AiEditDialogState extends State<AiEditDialog> {
  final task = TextEditingController();
  String plan = '';
  String proposal = '';
  String? error;
  bool busy = false;
  @override
  void dispose() {
    task.dispose();
    super.dispose();
  }

  Future<void> generate(bool edit) async {
    if (task.text.trim().isEmpty || busy) return;
    setState(() {
      busy = true;
      error = null;
      if (edit) {
        proposal = '';
      } else {
        plan = '';
        proposal = '';
      }
    });
    try {
      final instruction = edit
          ? 'Return the complete updated file as plain source code only, without Markdown fences. Task: ${task.text}\nPlan: $plan'
          : 'Write a concise implementation plan for this task. Do not write the complete file. Task: ${task.text}';
      var result = await widget.ask(
        '$instruction\nFile: ${widget.filename}\n--- FILE START ---\n${widget.original}\n--- FILE END ---',
      );
      if (edit) {
        final match = RegExp(r'^```[^\n]*\n([\s\S]*?)\n```\s*$')
            .firstMatch(result.trim());
        if (match != null) result = match.group(1)!;
      }
      if (mounted) {
        setState(() {
          if (edit) {
            proposal = result;
          } else {
            plan = result;
          }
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
    title: Text('AI edit · ${widget.filename}'),
    content: SizedBox(
      width: 820,
      height: 480,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: task,
            minLines: 1,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Describe the change'),
          ),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: busy ? null : () => generate(false),
                child: const Text('Generate plan'),
              ),
              FilledButton(
                onPressed: busy || plan.isEmpty ? null : () => generate(true),
                child: const Text('Propose edit'),
              ),
            ],
          ),
          if (busy) const LinearProgressIndicator(),
          if (error != null)
            Text(error!, style: const TextStyle(color: Colors.red)),
          if (plan.isNotEmpty && proposal.isEmpty)
            Expanded(child: SingleChildScrollView(child: SelectableText(plan))),
          if (proposal.isNotEmpty)
            Expanded(
              child: Row(
                children: [
                  for (final pair in [
                    ('Current', widget.original),
                    ('Proposed', proposal),
                  ])
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            pair.$1,
                            style: const TextStyle(fontWeight: FontWeight.bold),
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
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: proposal.isEmpty || busy
            ? null
            : () => Navigator.pop(context, proposal),
        child: const Text('Apply to editor'),
      ),
    ],
  );
}
