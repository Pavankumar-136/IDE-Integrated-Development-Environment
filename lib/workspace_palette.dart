import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class WorkspaceCommand {
  final String title;
  final String shortcut;
  final VoidCallback run;
  const WorkspaceCommand(this.title, this.run, [this.shortcut = '']);
}

class WorkspacePalette extends StatefulWidget {
  final List<WorkspaceCommand> commands;
  const WorkspacePalette({super.key, required this.commands});
  @override
  State<WorkspacePalette> createState() => _WorkspacePaletteState();
}

class _WorkspacePaletteState extends State<WorkspacePalette> {
  String query = '';
  int selected = 0;
  List<WorkspaceCommand> get matches => widget.commands
      .where(
        (c) => query
            .toLowerCase()
            .split(' ')
            .every((word) => c.title.toLowerCase().contains(word)),
      )
      .toList();

  void choose(int index) {
    if (index < 0 || index >= matches.length) return;
    Navigator.pop(context, matches[index]);
  }

  @override
  Widget build(BuildContext context) => Focus(
    onKeyEvent: (_, event) {
      if (event is KeyDownEvent && matches.isNotEmpty) {
        if (event.logicalKey == LogicalKeyboardKey.arrowDown ||
            event.logicalKey == LogicalKeyboardKey.arrowUp) {
          setState(
            () => selected =
                (selected +
                        (event.logicalKey == LogicalKeyboardKey.arrowDown
                            ? 1
                            : -1))
                    .clamp(0, matches.length - 1),
          );
          return KeyEventResult.handled;
        }
      }
      return KeyEventResult.ignored;
    },
    child: Dialog(
      alignment: Alignment.topCenter,
      insetPadding: const EdgeInsets.only(
        top: 55,
        left: 24,
        right: 24,
        bottom: 24,
      ),
      child: SizedBox(
        width: 600,
        height: 380,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Type a command',
                  prefixIcon: Icon(Icons.terminal),
                ),
                onChanged: (v) => setState(() {
                  query = v;
                  selected = 0;
                }),
                onSubmitted: (_) => choose(selected),
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: matches.length,
                itemBuilder: (_, i) {
                  final command = matches[i];
                  return ListTile(
                    dense: true,
                    selected: i == selected,
                    title: Text(command.title),
                    trailing: Text(command.shortcut),
                    onTap: () => choose(i),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
