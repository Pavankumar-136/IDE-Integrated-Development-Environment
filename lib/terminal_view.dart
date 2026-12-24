import 'package:flutter/material.dart';
import 'package:xterm/xterm.dart';

class InteractiveTerminalView extends StatelessWidget {
  final Terminal terminal;
  const InteractiveTerminalView({super.key, required this.terminal});
  @override
  Widget build(BuildContext context) => TerminalView(
    terminal,
    padding: const EdgeInsets.all(8),
    hardwareKeyboardOnly: true,
  );
}
