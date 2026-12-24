import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show setEquals;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:webview_windows/webview_windows.dart';

class MonacoEditor extends StatefulWidget {
  static _MonacoEditorState? _focused;
  static void forwardKey(String action, String text) {
    _focused?.forwardKey(action, text);
  }

  final TextEditingController controller;
  final String path;
  final bool dark;
  final String themePreset;
  final double fontSize;
  final Set<int> breakpoints;
  final ValueChanged<int> onBreakpoint;
  final VoidCallback onSave;
  final VoidCallback onQuickOpen;
  final ValueChanged<String> onCommand;
  final VoidCallback onFocus;
  final bool languageEnabled;
  final bool aiEnabled;
  final List<dynamic> diagnostics;
  final Future<dynamic> Function(String, Map) onLanguageRequest;
  final Widget fallback;
  const MonacoEditor({
    super.key,
    required this.controller,
    required this.path,
    required this.dark,
    required this.themePreset,
    required this.fontSize,
    required this.breakpoints,
    required this.onBreakpoint,
    required this.onSave,
    required this.onQuickOpen,
    required this.onCommand,
    required this.onFocus,
    required this.languageEnabled,
    this.aiEnabled = false,
    required this.diagnostics,
    required this.onLanguageRequest,
    required this.fallback,
  });
  @override
  State<MonacoEditor> createState() => _MonacoEditorState();
}

class _MonacoEditorState extends State<MonacoEditor> {
  final web = WebviewController();
  final editorFocus = FocusNode();
  StreamSubscription<dynamic>? subscription;
  Timer? timeout;
  bool initialized = false;
  bool ready = false;
  bool failed = false;
  String lastText = '';
  int lastOffset = -1;
  @override
  void initState() {
    super.initState();
    initialize();
  }

  Future<void> initialize() async {
    try {
      if (!Platform.isWindows ||
          await WebviewController.getWebViewVersion() == null) {
        throw Exception('WebView2 is unavailable');
      }
      await web.initialize();
      initialized = true;
      if (!mounted) {
        await web.dispose();
        return;
      }
      subscription = web.webMessage.listen(message, onError: (_) => fail());
      final relative = 'assets/monaco/index.html';
      final dev = File.fromUri(Directory.current.uri.resolve(relative));
      final packaged = File.fromUri(
        File(Platform.resolvedExecutable).parent.uri
            .resolve('data/flutter_assets/$relative'),
      );
      final page = await dev.exists() ? dev : packaged;
      if (!await page.exists()) throw Exception('Monaco assets not found');
      timeout = Timer(const Duration(seconds: 15), fail);
      await web.loadUrl(page.uri.toString());
    } catch (_) {
      fail();
    }
  }

  void fail() {
    timeout?.cancel();
    if (mounted) setState(() => failed = true);
  }

  void message(dynamic data) async {
    if (!mounted || data is! Map) return;
    switch (data['kind']) {
      case 'ready':
        timeout?.cancel();
        setState(() => ready = true);
        sync();
      case 'error':
        fail();
      case 'save':
        widget.onSave();
      case 'quickOpen':
        widget.onQuickOpen();
      case 'command':
        widget.onCommand(data['command'] as String);
      case 'focus':
        widget.onFocus();
      case 'languageRequest':
        final id = data['id'] as int;
        final result = await widget.onLanguageRequest(
          data['method'] as String,
          data['position'] as Map,
        );
        if (mounted && ready) {
          await web
              .executeScript(
                'window.ide.languageResult($id, ${jsonEncode(result)})',
              )
              .catchError((_) => null);
        }
      case 'breakpoint':
        widget.onBreakpoint(data['line'] as int);
      case 'change':
        final text = data['text'] as String;
        final offset = (data['offset'] as int? ?? 0).clamp(0, text.length);
        lastText = text;
        lastOffset = offset;
        widget.controller.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: offset),
        );
      case 'selection':
        final base = (data['base'] as int? ?? 0).clamp(
          0,
          widget.controller.text.length,
        );
        final extent = (data['extent'] as int? ?? 0).clamp(
          0,
          widget.controller.text.length,
        );
        lastOffset = extent;
        widget.controller.selection = TextSelection(
          baseOffset: base,
          extentOffset: extent,
        );
      case 'cursor':
        final offset = (data['offset'] as int? ?? 0).clamp(
          0,
          widget.controller.text.length,
        );
        lastOffset = offset;
        if (widget.controller.selection.extentOffset != offset) {
          widget.controller.selection = TextSelection.collapsed(offset: offset);
        }
    }
  }

  String language() {
    final ext = widget.path.split('.').last.toLowerCase();
    return {
          'dart': 'dart',
          'js': 'javascript',
          'jsx': 'javascript',
          'ts': 'typescript',
          'tsx': 'typescript',
          'py': 'python',
          'java': 'java',
          'html': 'html',
          'css': 'css',
          'json': 'json',
          'sql': 'sql',
          'md': 'markdown',
          'yaml': 'yaml',
          'yml': 'yaml',
          'c': 'c',
          'cpp': 'cpp',
          'cs': 'csharp',
        }[ext] ??
        'plaintext';
  }

  void sync() {
    if (!ready || failed) return;
    lastText = widget.controller.text;
    lastOffset = widget.controller.selection.extentOffset;
    final data = {
      'offset': lastOffset,
      'languageEnabled': widget.languageEnabled,
      'aiEnabled': widget.aiEnabled,
      'diagnostics': widget.diagnostics,
      'text': lastText,
      'language': language(),
      'dark': widget.dark,
      'themePreset': widget.themePreset,
      'fontSize': widget.fontSize,
      'breakpoints': widget.breakpoints.toList(),
    };
    web
        .executeScript('window.ide.update(${jsonEncode(data)})')
        .catchError((_) => null);
  }

  @override
  void didUpdateWidget(covariant MonacoEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller.text != lastText ||
        widget.controller.selection.extentOffset != lastOffset ||
        widget.languageEnabled != oldWidget.languageEnabled ||
        widget.aiEnabled != oldWidget.aiEnabled ||
        widget.diagnostics != oldWidget.diagnostics ||
        widget.themePreset != oldWidget.themePreset ||
        widget.dark != oldWidget.dark ||
        widget.fontSize != oldWidget.fontSize ||
        !setEquals(widget.breakpoints, oldWidget.breakpoints)) {
      sync();
    }
  }

  void forwardKey(String action, String text) {
    if (action == 'copy' || action == 'cut') {
      final selection = widget.controller.selection;
      if (selection.isValid && !selection.isCollapsed) {
        Clipboard.setData(
          ClipboardData(text: selection.textInside(widget.controller.text)),
        );
        if (action == 'cut') editorAction('type', '');
      }
    } else if (action == 'paste') {
      Clipboard.getData(Clipboard.kTextPlain).then((data) {
        if (data?.text != null) editorAction('type', data!.text);
      });
    } else {
      editorAction(action, text);
    }
  }

  Future<void> editorAction(String action, [String? text]) async {
    if (!ready || failed) return;
    try {
      await web.executeScript(
        'window.ide.action(${jsonEncode(action)}, ${jsonEncode(text)})',
      );
    } catch (_) {}
  }

  KeyEventResult handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance;
    final key = event.logicalKey;
    final ctrl = keys.isControlPressed;
    final shift = keys.isShiftPressed;
    final alt = keys.isAltPressed;
    if (ctrl && !alt) {
      if (key == LogicalKeyboardKey.keyS) {
        widget.onSave();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyP) {
        if (shift) {
          widget.onCommand('palette');
        } else {
          widget.onQuickOpen();
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyG) {
        widget.onCommand('line');
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.backslash) {
        widget.onCommand('split');
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.backquote) {
        widget.onCommand('terminal');
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyC || key == LogicalKeyboardKey.keyX) {
        final selection = widget.controller.selection;
        if (selection.isValid && !selection.isCollapsed) {
          Clipboard.setData(
            ClipboardData(text: selection.textInside(widget.controller.text)),
          );
          if (key == LogicalKeyboardKey.keyX) editorAction('type', '');
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyV) {
        Clipboard.getData(Clipboard.kTextPlain).then((data) {
          if (data?.text != null) editorAction('type', data!.text);
        });
        return KeyEventResult.handled;
      }
      final action = {
        LogicalKeyboardKey.keyA: 'selectAll',
        LogicalKeyboardKey.keyZ: shift ? 'redo' : 'undo',
        LogicalKeyboardKey.keyY: 'redo',
        LogicalKeyboardKey.keyF: 'find',
        LogicalKeyboardKey.keyH: 'replace',
        LogicalKeyboardKey.arrowLeft: 'wordLeft',
        LogicalKeyboardKey.arrowRight: 'wordRight',
      }[key];
      if (action != null) {
        editorAction(action);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.f12) {
      widget.onCommand(shift ? 'references' : 'definition');
      return KeyEventResult.handled;
    }
    if (alt) return KeyEventResult.ignored;
    final action = {
      LogicalKeyboardKey.arrowLeft: 'cursorLeft',
      LogicalKeyboardKey.arrowRight: 'cursorRight',
      LogicalKeyboardKey.arrowUp: 'cursorUp',
      LogicalKeyboardKey.arrowDown: 'cursorDown',
      LogicalKeyboardKey.home: 'cursorHome',
      LogicalKeyboardKey.end: 'cursorEnd',
      LogicalKeyboardKey.pageUp: 'cursorPageUp',
      LogicalKeyboardKey.pageDown: 'cursorPageDown',
      LogicalKeyboardKey.backspace: 'deleteLeft',
      LogicalKeyboardKey.delete: 'deleteRight',
      LogicalKeyboardKey.enter: 'enter',
      LogicalKeyboardKey.tab: 'tab',
    }[key];
    if (action != null) {
      editorAction(
        shift && action.startsWith('cursor') ? '${action}Select' : action,
      );
      return KeyEventResult.handled;
    }
    final character = event.character;
    if (character != null &&
        character.isNotEmpty &&
        character.codeUnitAt(0) >= 32) {
      editorAction('type', character);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    timeout?.cancel();
    if (MonacoEditor._focused == this) {
      MonacoEditor._focused = null;
      const MethodChannel('ide/shortcuts').invokeMethod('editorFocus', false);
    }
    editorFocus.dispose();
    subscription?.cancel();
    if (initialized) {
      web.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (failed) return widget.fallback;
    if (!ready) return const Center(child: CircularProgressIndicator());
    return Focus(
      focusNode: editorFocus,
      onKeyEvent: handleKey,
      child: Listener(
        onPointerDown: (_) {
          MonacoEditor._focused = this;
          const MethodChannel('ide/shortcuts')
              .invokeMethod('editorFocus', true);
          editorFocus.requestFocus();
          widget.onFocus();
        },
        child: Webview(web),
      ),
    );
  }
}
