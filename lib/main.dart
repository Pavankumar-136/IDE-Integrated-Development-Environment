import 'language_session.dart';
import 'terminal_view.dart';
import 'workspace_tools.dart';
import 'diff_view.dart';
import 'debug_workspace.dart';
import 'flutter_workspace_tools.dart';
import 'ai_proposals.dart';
import 'workspace_palette.dart';
import 'node_runtime.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:xterm/xterm.dart' show Terminal, TerminalTargetPlatform;

import 'git_panel.dart';
import 'developer_tools.dart';
import 'monaco_editor.dart';
import 'workspace_edits.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() => runApp(const IdeApp());

class IdeApp extends StatefulWidget {
  const IdeApp({super.key});
  @override
  State<IdeApp> createState() => _IdeAppState();
}

class _IdeAppState extends State<IdeApp> {
  final navigator = GlobalKey<NavigatorState>();
  File get preferencesFile => File.fromUri(
    File(Platform.resolvedExecutable).parent.uri
        .resolve('ide-preferences.json'),
  );
  @override
  void initState() {
    super.initState();
    const MethodChannel('ide/shortcuts').setMethodCallHandler((call) async {
      if (!mounted || navigator.currentContext == null) return;
      if (call.method == 'editorKey' && call.arguments is Map) {
        final data = call.arguments as Map;
        MonacoEditor.forwardKey(
          data['action'] as String,
          data['text'] as String? ?? '',
        );
        return;
      }
      if (call.method != 'shortcut') return;
      switch (call.arguments) {
        case 'palette':
          commandPalette();
        case 'quickOpen':
          quickOpen();
        case 'line':
          goToLine();
        case 'save':
          save();
        case 'terminal':
          toggleTerminal();
        case 'split':
          toggleSplit();
        case 'definition':
          goToSymbol(false);
        case 'references':
          goToSymbol(true);
      }
    });
    loadPreferences();
  }

  File get databaseFile => File.fromUri(
    File(Platform.resolvedExecutable).parent.uri.resolve('ide-data.sqlite'),
  );
  Future<dynamic> databaseRequest(
    String operation, {
    String? path,
    dynamic state,
    String? destination,
  }) async {
    final engine = engineFile();
    if (engine == null) throw Exception('Node engine not found');
    final process = await Process.start(nodeExecutable(), [
      File.fromUri(engine.parent.uri.resolve('data.ts')).path,
    ]);
    final out = process.stdout.transform(utf8.decoder).join();
    final err = process.stderr.transform(utf8.decoder).join();
    process.stdin.write(
      jsonEncode({
        'operation': operation,
        'path': path ?? databaseFile.path,
        'state': ?state,
        'destination': ?destination,
      }),
    );
    await process.stdin.close();
    final code = await process.exitCode;
    final result = await out;
    final errors = await err;
    if (code != 0) throw Exception(errors);
    return jsonDecode(result);
  }

  void applyData(Map<String, dynamic> data) {
    setState(() {
      bookmarks
        ..clear()
        ..addAll(List<String>.from(data['bookmarks'] as List? ?? []));
      fileNesting = data['fileNesting'] as bool? ?? true;
      projectContext = data['projectContext'] as bool? ?? false;
      inlineAI = data['inlineAI'] as bool? ?? false;
      profiles.clear();
      final savedProfiles = data['profiles'] as Map? ?? {};
      for (final e in savedProfiles.entries) {
        profiles[e.key.toString()] = List<String>.from(e.value as List);
      }
      updateFeed = data['updateFeed'] as String? ?? '';
      shortcuts
        ..clear()
        ..addAll(Map<String, String>.from(data['shortcuts'] as Map? ?? {}));
      dark = data['dark'] as bool? ?? true;
      themePreset = data['themePreset'] as String? ?? 'Graphite';
      autoSave = data['autoSave'] as bool? ?? false;
      sidebarVisible = data['sidebarVisible'] as bool? ?? true;
      sidebarWidth = ((data['sidebarWidth'] as num?)?.toDouble() ?? 260).clamp(
        170,
        380,
      );
      panelHeight = ((data['panelHeight'] as num?)?.toDouble() ?? 210).clamp(
        120,
        500,
      );

      fontSize = (data['fontSize'] as num?)?.toDouble() ?? 14;
      model.text = data['model'] as String? ?? 'llama3.2';
      provider = data['provider'] as String? ?? 'ollama';
      temperature = (data['temperature'] as num?)?.toDouble() ?? 0.7;
      useTemperature = data['useTemperature'] as bool? ?? false;
      conversationHistory
        ..clear()
        ..addAll(
          (data['conversationHistory'] as List? ?? []).map(
            (c) => (c as List)
                .map((m) => Map<String, String>.from(m as Map))
                .toList(),
          ),
        );
      recent
        ..clear()
        ..addAll(List<String>.from(data['recent'] as List? ?? []));
      messages
        ..clear()
        ..addAll(
          (data['messages'] as List? ?? []).map(
            (m) => Map<String, String>.from(m as Map),
          ),
        );
      for (final t in tabs) {
        t.controller.dark = dark;
      }
    });
  }

  Future<void> loadPreferences() async {
    try {
      dynamic data;
      if (await databaseFile.exists()) {
        data = await databaseRequest('load');
      } else if (await preferencesFile.exists()) {
        data = jsonDecode(await preferencesFile.readAsString());
      }
      if (mounted && data is Map) {
        final state = Map<String, dynamic>.from(data);
        applyData(state);
        await syncShortcuts();
        await restoreEditors(state);
      }
    } catch (e) {
      log('Could not load preferences: $e');
    }
  }

  Map<String, dynamic> get currentData => {
    'dark': dark,
    'themePreset': themePreset,
    'fontSize': fontSize,
    'model': model.text,
    'provider': provider,
    'temperature': temperature,
    'useTemperature': useTemperature,
    'recent': recent.take(20).toList(),
    'messages': messages,
    'conversationHistory': conversationHistory,
    'autoSave': autoSave,
    'sidebarVisible': sidebarVisible,
    'sidebarWidth': sidebarWidth,
    'panelHeight': panelHeight,
    'workspaceRoots': workspaceRoots.map((d) => d.path).toList(),
    'editorGroups': groups
        .map((g) => g.map((t) => t.file.path).toList())
        .toList(),
    'activeGroups': groupActive.map((t) => t?.file.path).toList(),
    'focusedGroup': focusedGroup,
    'splitEditor': splitEditor,
    'pinned': pinned.toList(),
    'bookmarks': bookmarks.toList(),
    'fileNesting': fileNesting,
    'projectContext': projectContext,
    'inlineAI': inlineAI,
    'profiles': profiles,
    'updateFeed': updateFeed,
    'shortcuts': shortcuts,
    'drafts': {
      for (final t in tabs)
        if (t.dirty) t.file.uri.toString(): t.controller.text,
    },
  };
  Future<void> restoreEditors(Map<String, dynamic> state) async {
    final roots = List<String>.from(state['workspaceRoots'] as List? ?? []);
    final savedGroups = state['editorGroups'] as List?;
    if (roots.isEmpty && savedGroups == null) return;
    restoring = true;
    try {
      final existing = <Directory>[];
      for (final path in roots) {
        final d = Directory(path);
        if (await d.exists()) existing.add(d);
      }
      if (!mounted) return;
      setState(() {
        workspaceRoots
          ..clear()
          ..addAll(existing);
        root = existing.isEmpty ? null : existing.first;
        expanded.clear();
        expanded.addAll(existing.map((d) => d.path));
        splitEditor = state['splitEditor'] as bool? ?? false;
        pinned
          ..clear()
          ..addAll(List<String>.from(state['pinned'] as List? ?? []));
      });
      if (savedGroups != null) {
        final selected = state['activeGroups'] as List? ?? [];
        for (var g = 0; g < 2 && g < savedGroups.length; g++) {
          for (final path in List<String>.from(savedGroups[g] as List)) {
            final f = File(path);
            if (await f.exists()) await openFile(f, group: g);
          }
          final path = g < selected.length ? selected[g] : null;
          final match = groups[g].where((t) => t.file.path == path);
          if (match.isNotEmpty && mounted) {
            setState(() => selectTab(match.first, g));
          }
        }
      }
      final drafts = state['drafts'] as Map? ?? {};
      for (final t in tabs) {
        final draft = drafts[t.file.uri.toString()];
        if (draft is String && draft != t.controller.text) {
          t.controller.text = draft;
        }
      }
      final focus = state['focusedGroup'] as int? ?? 0;
      if (mounted && focus == 1 && splitEditor && groupActive[1] != null) {
        setState(() => selectTab(groupActive[1]!, 1));
      } else if (mounted && groupActive[0] != null) {
        setState(() => selectTab(groupActive[0]!, 0));
      }
    } finally {
      restoring = false;
      if (mounted &&
          active != null &&
          LanguageSession.languageFor(active!.file.path) == 'dart') {
        unawaited(startLanguageService());
      }
    }
  }

  Future<void> persist() async {
    try {
      await databaseRequest('save', state: currentData);
    } catch (e) {
      try {
        await preferencesFile.writeAsString(jsonEncode(currentData));
      } catch (_) {
        log('Could not save preferences: $e');
      }
    }
  }

  Future<void> backupData(bool restore) async {
    final path = await ask(
      restore ? 'Restore workspace data' : 'Back up workspace data',
      'SQLite file path',
    );
    if (path == null || path.isEmpty) return;
    try {
      if (restore) {
        final data = await databaseRequest('load', path: path);
        if (data is! Map) throw Exception('Backup has no workspace data');
        if (!mounted) return;
        applyData(Map<String, dynamic>.from(data));
        await persist();
      } else {
        await persist();
        await databaseRequest('backup', destination: path);
      }
      log(restore ? 'Workspace data restored' : 'Workspace data backed up');
    } catch (e) {
      log('Data operation failed: $e');
    }
  }

  bool dark = true;
  String themePreset = 'Graphite';
  double fontSize = 14;
  String provider = 'ollama';
  double temperature = 0.7;
  bool useTemperature = false;
  Directory? root;
  final tabs = <EditorTab>[];
  EditorTab? active;
  final groups = <List<EditorTab>>[[], []];
  final groupActive = <EditorTab?>[null, null];
  int focusedGroup = 0;
  bool splitEditor = false;
  bool autoSave = false;
  bool sidebarVisible = true;
  bool restoring = false;
  final workspaceRoots = <Directory>[];
  final pinned = <String>{};
  final bookmarks = <String>{};
  String explorerFilter = '';
  bool fileNesting = true;
  final profiles = <String, List<String>>{};
  String updateFeed = '';
  final shortcuts = <String, String>{};
  final saveTimers = <EditorTab, Timer>{};
  Timer? sessionTimer;
  final selectedEntries = <String>{};
  LanguageSession? languageSession;
  bool languageStarting = false;
  final problems = <String, List<dynamic>>{};
  bool showProblems = false;
  final languageTimers = <EditorTab, Timer>{};

  final copiedEntries = <String>[];
  final explorerFocus = FocusNode();
  final treeKeys = <String, GlobalKey>{};
  bool cutEntries = false;

  void selectTab(EditorTab tab, int group) {
    if (!groups[group].contains(tab)) groups[group].add(tab);
    groupActive[group] = tab;
    focusedGroup = group;
    active = tab;
  }

  void scheduleSession() {
    if (restoring) return;
    sessionTimer?.cancel();
    sessionTimer = Timer(const Duration(milliseconds: 700), () => persist());
  }

  void toggleSplit() {
    setState(() {
      splitEditor = !splitEditor;
      if (splitEditor) {
        if (active != null) selectTab(active!, 1);
      } else {
        for (final t in groups[1]) {
          if (!groups[0].contains(t)) groups[0].add(t);
        }
        final selected = active;
        groups[1].clear();
        groupActive[1] = null;
        focusedGroup = 0;
        if (selected != null) selectTab(selected, 0);
      }
    });
    scheduleSession();
  }

  final expanded = <String>{};
  String section = 'Explorer';
  bool showAssistant = false;
  bool showBottom = false;
  double sidebarWidth = 260;
  double panelHeight = 210;
  double assistantWidth = 240;
  String bottom = 'Output';
  String query = '';
  String searchMode = 'text';
  bool searchAll = false;
  final searchLines = <String, int>{};
  List<File> results = [];
  final contextFiles = <String>{};
  final breakpoints = <String, Set<int>>{};
  final output = <String>[];
  final messages = <Map<String, String>>[];
  final conversationHistory = <List<Map<String, String>>>[];
  final prompt = TextEditingController();
  final model = TextEditingController(text: 'llama3.2');
  bool shareFile = false;
  bool projectContext = false;
  bool inlineAI = false;
  bool busy = false;
  int revision = 0;
  Timer? watcher;
  final recent = <String>[];

  Color get bg => !dark
      ? const Color(0xfff4f6fa)
      : switch (themePreset) {
          'Midnight' => const Color(0xff17212e),
          'Warm' => const Color(0xff27211f),
          _ => const Color(0xff1e1e1e),
        };
  Color get panel => !dark
      ? Colors.white
      : switch (themePreset) {
          'Midnight' => const Color(0xff202d3d),
          'Warm' => const Color(0xff302925),
          _ => const Color(0xff252526),
        };
  Color get line => dark ? const Color(0xff343434) : const Color(0xffd9dfe9);
  Color get ink => dark ? const Color(0xffd4d4d4) : const Color(0xff202b3c);
  Color get muted => dark ? const Color(0xffa0a0a0) : const Color(0xff64748b);
  // Warm copper over ink gives the workspace a studio identity distinct from
  // the familiar blue, rail based editor layout.
  static const accent = Color(0xffe6a16a);

  @override
  void dispose() {
    const MethodChannel('ide/shortcuts').setMethodCallHandler(null);
    watcher?.cancel();
    explorerFocus.dispose();
    sessionTimer?.cancel();
    languageSession?.dispose();
    for (final timer in languageTimers.values) {
      timer.cancel();
    }
    for (final timer in saveTimers.values) {
      timer.cancel();
    }
    for (final t in tabs) {
      t.controller.dispose();
      t.scroll.dispose();
    }
    prompt.dispose();
    model.dispose();
    super.dispose();
  }

  void log(String text) {
    if (!mounted) return;
    setState(() {
      output.add('${DateTime.now().toString().substring(11, 19)}  $text');
    });
  }

  Future<String?> ask(String title, String label, {String initial = ''}) async {
    var input = initial;
    final value = await showDialog<String>(
      context: navigator.currentContext!,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextFormField(
          initialValue: initial,
          onChanged: (v) => input = v,
          autofocus: true,
          decoration: InputDecoration(labelText: label),
          onFieldSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, input.trim()),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    return value;
  }

  Future<void> startLanguageService({bool configure = false}) async {
    final folder = root;
    final tab = active;
    if (folder == null || tab == null || languageStarting) return;
    final language = LanguageSession.languageFor(tab.file.path);
    if (language == 'plaintext') return;
    final engine = engineFile();
    if (engine == null) {
      log('Node engine not found');
      return;
    }
    String command = 'dart';
    List<String> args = ['language-server', '--protocol=lsp'];
    File? selectedServer;
    if (!configure && language != 'dart') {
      selectedServer = bundledLanguageServer(language);
      if (selectedServer != null) {
        command = nodeExecutable();
        args = [selectedServer.path, '--stdio'];
      }
    }
    if (configure || (language != 'dart' && selectedServer == null)) {
      final c = await ask(
        'Language service',
        'Server executable',
        initial: language == 'dart' ? 'dart' : '',
      );
      if (c == null || c.isEmpty) return;
      final a = await ask(
        'Language service',
        'Arguments as JSON array',
        initial: jsonEncode(args),
      );
      if (a == null) return;
      try {
        args = List<String>.from(jsonDecode(a) as List);
      } catch (_) {
        log('Invalid arguments');
        return;
      }
      command = c;
    }
    languageStarting = true;
    try {
      languageSession?.dispose();
      languageSession = null;
      final session = await LanguageSession.start(
        host: File.fromUri(engine.parent.uri.resolve('tools.ts')).path,
        root: folder.path,
        language: language,
        command: command,
        args: args,
        onDiagnostics: (uri, items) {
          if (!mounted) return;
          setState(() {
            problems[uri] = items;
          });
        },
        onMessage: (message) {
          if (mounted) log(message);
        },
        onWorkspaceEdit: (edit) => applyLanguageWorkspaceEdit(edit),
      );
      if (!mounted || root != folder) {
        session.dispose();
        return;
      }
      languageSession = session;
      for (final t in tabs) {
        await session.update(t.file, t.controller.text);
      }
      if (mounted) setState(() {});
      log('Language service started for $language');
    } catch (e) {
      log('Language service could not start: $e');
    } finally {
      languageStarting = false;
    }
  }

  File? bundledLanguageServer(String language) {
    final packageEntry = switch (language) {
      'javascript' ||
      'typescript' => ('typescript-language-server', 'lib/cli.mjs'),
      'html' => (
        'vscode-langservers-extracted',
        'bin/vscode-html-language-server',
      ),
      'css' => (
        'vscode-langservers-extracted',
        'bin/vscode-css-language-server',
      ),
      'json' => (
        'vscode-langservers-extracted',
        'bin/vscode-json-language-server',
      ),
      'python' => ('pyright', 'langserver.index.js'),
      'yaml' => ('yaml-language-server', 'bin/yaml-language-server'),
      'markdown' => (
        'vscode-langservers-extracted',
        'bin/vscode-markdown-language-server',
      ),
      _ => null,
    };
    if (packageEntry == null) return null;
    final roots = [
      Directory.current.uri.resolve('tools/language-servers/node_modules/'),
      File(Platform.resolvedExecutable).parent.uri
          .resolve('language-servers/node_modules/'),
    ];
    for (final root in roots) {
      final file = File.fromUri(
        root.resolve('${packageEntry.$1}/${packageEntry.$2}'),
      );
      if (file.existsSync()) return file;
    }
    return null;
  }

  Future<dynamic> languageRequest(
    String method,
    Map position,
    EditorTab tab,
  ) async {
    if (method == 'ai/complete') {
      if (!inlineAI) return null;
      try {
        final lines = tab.controller.text.split('\n');
        final line = (position['line'] as int).clamp(0, lines.length - 1);
        final offset = (position['character'] as int).clamp(
          0,
          lines[line].length,
        );
        final prefix = [
          ...lines.take(line),
          lines[line].substring(0, offset),
        ].join('\n');
        final suffix = [
          lines[line].substring(offset),
          ...lines.skip(line + 1),
        ].join('\n');
        final result = await askModel(
          'Complete the code at the cursor. Return only the insertion, without markdown.\nFile: ${tab.name}\nBefore:\n${prefix.substring(prefix.length > 5000 ? prefix.length - 5000 : 0)}\nAfter:\n${suffix.substring(0, suffix.length > 1500 ? 1500 : suffix.length)}',
        );
        return result.trimRight();
      } catch (_) {
        return null;
      }
    }
    final session = languageSession;
    if (session == null ||
        session.language != LanguageSession.languageFor(tab.file.path)) {
      return null;
    }
    try {
      final lines = tab.controller.text.split('\n');
      final line = (position['line'] as int).clamp(0, lines.length - 1);
      var offset = (position['character'] as int).clamp(0, lines[line].length);
      for (var i = 0; i < line; i++) {
        offset += lines[i].length + 1;
      }
      return await session.request(
        method,
        tab.file,
        tab.controller.text,
        offset,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> goToSymbol(bool references) async {
    final tab = active;
    if (tab == null) return;
    if (languageSession == null) {
      log('Start a language service first');
      return;
    }
    final offset = tab.controller.selection.extentOffset.clamp(
      0,
      tab.controller.text.length,
    );
    final lines = tab.controller.text.substring(0, offset).split('\n');
    final result = await languageRequest(
      references ? 'textDocument/references' : 'textDocument/definition',
      {'line': lines.length - 1, 'character': lines.last.length},
      tab,
    );
    if (!mounted) return;
    final locations = result is List
        ? result
        : result is Map
        ? [result]
        : [];
    final choices = locations
        .where((e) => e is Map && (e['uri'] != null || e['targetUri'] != null))
        .toList();
    if (choices.isEmpty) {
      log('No locations found');
      return;
    }
    final choice = await showDialog<dynamic>(
      context: navigator.currentContext!,
      builder: (ctx) => SimpleDialog(
        title: Text(references ? 'References' : 'Definition'),
        children: [
          for (final item in choices.take(100))
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, item),
              child: Text((item['uri'] ?? item['targetUri']).toString()),
            ),
        ],
      ),
    );
    if (choice is Map) {
      final pos =
          (choice['range'] ??
          choice['targetSelectionRange'] ??
          choice['targetRange'])['start'];
      await navigateToLocation(
        (choice['uri'] ?? choice['targetUri']).toString(),
        pos['line'],
        pos['character'],
      );
    }
  }

  Widget problemsPanel() => Container(
    height: 210,
    color: panel,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Padding(padding: EdgeInsets.all(12), child: Text('PROBLEMS')),
            const Spacer(),
            IconButton(
              tooltip: 'Close problems',
              onPressed: () => setState(() => showProblems = false),
              icon: const Icon(Icons.close),
            ),
          ],
        ),
        Expanded(
          child: problems.values.every((items) => items.isEmpty)
              ? const Center(child: Text('No reported problems'))
              : ListView(
                  children: [
                    for (final entry in problems.entries)
                      for (final diagnostic in entry.value)
                        if (diagnostic is Map && diagnostic['range'] is Map)
                          ListTile(
                            dense: true,
                            leading: Icon(
                              Icons.error_outline,
                              color: diagnostic['severity'] == 1
                                  ? Colors.redAccent
                                  : Colors.amber,
                            ),
                            title: Text(diagnostic['message'].toString()),
                            subtitle: Text(entry.key),
                            onTap: () {
                              final p = diagnostic['range']['start'];
                              navigateToLocation(
                                entry.key,
                                p['line'],
                                p['character'],
                              );
                            },
                          ),
                  ],
                ),
        ),
      ],
    ),
  );

  int terminalRequest = 0;

  void toggleTerminal() {
    setState(() {
      showBottom = !showBottom;
      if (showBottom) terminalRequest++;
    });
  }

  Future<void> saveProfile() async {
    if (workspaceRoots.isEmpty) return;
    final name = await ask('Save workspace profile', 'Profile name');
    if (name == null || name.trim().isEmpty) return;
    setState(
      () => profiles[name.trim()] = workspaceRoots.map((d) => d.path).toList(),
    );
    await persist();
  }

  Future<void> loadProfile() async {
    final name = await showDialog<String>(
      context: navigator.currentContext!,
      builder: (ctx) => SimpleDialog(
        title: const Text('Workspace profiles'),
        children: [
          for (final n in profiles.keys)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, n),
              child: Text(n),
            ),
          if (profiles.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Save a profile first.'),
            ),
        ],
      ),
    );
    if (name == null) return;
    final dirs = <Directory>[];
    for (final path in profiles[name] ?? []) {
      final d = Directory(path);
      if (await d.exists()) dirs.add(d);
    }
    if (dirs.isEmpty || !mounted) return;
    await openProject(selectedPath: dirs.first.path);
    if (root?.path != dirs.first.absolute.path || !mounted) return;
    setState(() {
      for (final d in dirs.skip(1)) {
        if (!workspaceRoots.any((r) => r.path == d.path)) workspaceRoots.add(d);
      }
    });
    await persist();
  }

  Future<void> createFlutterProject() async {
    String? parent;
    try {
      parent = await const MethodChannel('ide/folders')
          .invokeMethod<String>('pick');
    } on MissingPluginException {
      parent = await ask('New Flutter project', 'Parent folder');
    }
    if (parent == null || !mounted) return;
    final name = await ask('New Flutter project', 'Package name');
    if (name == null || !RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(name)) {
      log('Use a lowercase Dart package name.');
      return;
    }
    final dest = Directory.fromUri(Directory(parent).uri.resolve(name));
    if (await dest.exists()) {
      log('Destination already exists');
      return;
    }
    try {
      final r = await Process.run(
        'flutter',
        ['create', '--platforms=windows', name],
        workingDirectory: parent,
        runInShell: Platform.isWindows,
      );
      log('${r.stdout} ${r.stderr}');
      if (r.exitCode == 0 && mounted) {
        await openProject(selectedPath: dest.path);
      }
    } catch (e) {
      log('Project creation failed: $e');
    }
  }

  Future<void> checkUpdates() async {
    if (updateFeed.isEmpty) {
      final value = await ask('Configure update feed', 'HTTPS JSON feed URL');
      if (value == null) return;
      final uri = Uri.tryParse(value);
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
        log('Enter an HTTPS URL');
        return;
      }
      updateFeed = value;
      await persist();
    }
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse(updateFeed));
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      if (response.statusCode != 200) {
        throw Exception('HTTP ${response.statusCode}');
      }
      final data =
          jsonDecode(await response.transform(utf8.decoder).join()) as Map;
      final version = data['version'].toString(),
          link = Uri.tryParse(data['url'].toString());
      if (version == '1.0.0') {
        log('Desktop IDE is up to date');
        return;
      }
      if (link == null || link.scheme != 'https') {
        throw Exception('Invalid update link');
      }
      if (!mounted) return;
      final open = await showDialog<bool>(
        context: navigator.currentContext!,
        builder: (ctx) => AlertDialog(
          title: Text('Available version: $version'),
          content: const Text('Open the release page?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Open page'),
            ),
          ],
        ),
      );
      if (open == true) await Process.start('explorer.exe', [link.toString()]);
    } catch (e) {
      log('Update check failed: $e');
    } finally {
      client.close(force: true);
    }
  }

  static const shortcutDefaults = <String, String>{
    'palette': 'Ctrl+Shift+P',
    'quickOpen': 'Ctrl+P',
    'line': 'Ctrl+G',
    'save': 'Ctrl+S',
    'terminal': 'Ctrl+Backquote',
    'split': 'Ctrl+Backslash',
    'definition': 'F12',
    'references': 'Shift+F12',
  };

  int? shortcutCode(String chord) {
    final parts = chord.toLowerCase().split('+').map((s) => s.trim()).toList();
    if (parts.isEmpty) return null;
    final key = parts.removeLast();
    if (parts.any((p) => !['ctrl', 'shift', 'alt'].contains(p))) return null;
    int? code;
    if (RegExp(r'^[a-z0-9]$').hasMatch(key)) {
      code = key.toUpperCase().codeUnitAt(0);
    } else if (RegExp(r'^f([1-9]|1[0-2])$').hasMatch(key)) {
      code = 0x70 + int.parse(key.substring(1)) - 1;
    } else {
      code = {'backquote': 0xc0, 'backslash': 0xdc}[key];
    }
    if (code == null || (parts.isEmpty && code < 0x70)) return null;
    return code |
        (parts.contains('ctrl') ? 0x100 : 0) |
        (parts.contains('shift') ? 0x200 : 0) |
        (parts.contains('alt') ? 0x400 : 0);
  }

  Future<void> syncShortcuts() async {
    try {
      await const MethodChannel('ide/shortcuts')
          .invokeMethod<void>('shortcuts', {
            for (final e in shortcuts.entries)
              if (shortcutCode(e.value) != null) e.key: shortcutCode(e.value)!,
          });
    } on MissingPluginException {
      /* Flutter tests have no native window. */
    }
  }

  Future<void> configureShortcuts() async {
    final action = await showDialog<String>(
      context: navigator.currentContext!,
      builder: (ctx) => SimpleDialog(
        title: const Text('Keyboard shortcuts'),
        children: [
          for (final e in shortcutDefaults.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, e.key),
              child: Text('${e.key}  ·  ${shortcuts[e.key] ?? e.value}'),
            ),
        ],
      ),
    );
    if (action == null || !mounted) return;
    final chord = await ask(
      'Set shortcut',
      'Example: Ctrl+Shift+L',
      initial: shortcuts[action] ?? shortcutDefaults[action]!,
    );
    if (chord == null) return;
    final code = shortcutCode(chord);
    if (code == null ||
        shortcuts.entries.any(
          (e) => e.key != action && shortcutCode(e.value) == code,
        ) ||
        shortcutDefaults.entries.any(
          (e) =>
              e.key != action &&
              !shortcuts.containsKey(e.key) &&
              shortcutCode(e.value) == code,
        )) {
      log('Invalid or already used shortcut');
      return;
    }
    setState(() {
      if (chord.toLowerCase() == shortcutDefaults[action]!.toLowerCase()) {
        shortcuts.remove(action);
      } else {
        shortcuts[action] = chord;
      }
    });
    await syncShortcuts();
    await persist();
  }

  Future<void> searchSettings() async {
    var filter = '';
    final options = <String, VoidCallback>{
      'Editor font size and themes': settings,
      'Auto save': settings,
      'AI provider and inline suggestions': settings,
      'Workspace backup': settings,
      'File nesting': () {
        setState(() => fileNesting = !fileNesting);
        scheduleSession();
      },
    };
    final selected = await showDialog<String>(
      context: navigator.currentContext!,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Text('Search settings'),
          content: SizedBox(
            width: 480,
            height: 320,
            child: Column(
              children: [
                TextField(
                  autofocus: true,
                  decoration: const InputDecoration(
                    hintText: 'Search settings',
                  ),
                  onChanged: (v) => update(() => filter = v.toLowerCase()),
                ),
                Expanded(
                  child: ListView(
                    children: [
                      for (final key in options.keys)
                        if (key.toLowerCase().contains(filter))
                          ListTile(
                            title: Text(key),
                            onTap: () => Navigator.pop(ctx, key),
                          ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (selected != null) options[selected]?.call();
  }

  Future<void> debugWorkspace() async {
    final engine = engineFile();
    if (root == null || engine == null) return;
    final host = File.fromUri(engine.parent.uri.resolve('tools.ts'));
    await showDialog<void>(
      context: navigator.currentContext!,
      builder: (_) => DebugWorkspace(
        host: host.path,
        root: root!.path,
        program: active?.file.path,
        breakpoints: {
          for (final e in breakpoints.entries) e.key: Set<int>.of(e.value),
        },
        navigate: navigateToLocation,
      ),
    );
  }

  Future<void> applyLanguageEdits(Map<String, List> edits) async {
    final changes = <String, String>{};
    for (final e in edits.entries) {
      final file = File.fromUri(Uri.parse(e.key));
      final matches = tabs.where((t) => t.file.uri == file.uri);
      final text = matches.isEmpty
          ? await file.readAsString()
          : matches.first.controller.text;
      changes[e.key] = WorkspaceEdits.apply(text, e.value);
    }
    await applyWorkspaceEdits(changes);
  }

  Future<bool> applyLanguageWorkspaceEdit(Map edit) async {
    final documents = WorkspaceEdits.documents(edit);
    final resources = WorkspaceEdits.resources(edit);
    final destructive = <Map>[];
    for (final operation in resources) {
      if (operation['kind'] == 'delete') {
        destructive.add(operation);
        continue;
      }
      if (operation['options'] is Map &&
          (operation['options'] as Map)['overwrite'] == true) {
        final uri = operation['kind'] == 'rename'
            ? operation['newUri']
            : operation['uri'];
        if (uri is String &&
            await FileSystemEntity.type(languageResourceFile(uri).path) !=
                FileSystemEntityType.notFound) {
          destructive.add(operation);
        }
      }
    }
    if (destructive.isNotEmpty) {
      final approved = await showDialog<bool>(
        context: navigator.currentContext!,
        builder: (ctx) => AlertDialog(
          title: const Text('Apply language server file changes?'),
          content: Text(
            '${destructive.length} change(s) may replace or delete existing files. Continue?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Apply changes'),
            ),
          ],
        ),
      );
      if (approved != true) return false;
    }
    for (final operation in resources.where((op) => op['kind'] == 'create')) {
      await applyLanguageResource(operation);
    }
    if (documents.isNotEmpty) await applyLanguageEdits(documents);
    for (final operation in resources.where((op) => op['kind'] != 'create')) {
      await applyLanguageResource(operation);
    }
    return true;
  }

  File languageResourceFile(String uri) {
    final value = Uri.parse(uri);
    if (value.scheme != 'file') {
      throw const FormatException(
        'Only local file resource edits are supported',
      );
    }
    final file = File.fromUri(value).absolute;
    final path = file.path.toLowerCase();
    final allowed = workspaceRoots.any((folder) {
      final base = folder.absolute.path.toLowerCase();
      return path == base || path.startsWith('$base\\');
    });
    if (!allowed) {
      throw const FormatException(
        'Language server edit is outside the workspace',
      );
    }
    return file;
  }

  Future<void> deleteLanguagePath(String path) async {
    switch (await FileSystemEntity.type(path)) {
      case FileSystemEntityType.directory:
        await Directory(path).delete(recursive: true);
      case FileSystemEntityType.link:
        await Link(path).delete();
      case FileSystemEntityType.file:
        await File(path).delete();
      case FileSystemEntityType.notFound:
        return;
      case FileSystemEntityType.pipe:
      case FileSystemEntityType.unixDomainSock:
        throw FileSystemException('Unsupported resource type', path);
    }
  }

  Future<void> applyLanguageResource(Map operation) async {
    final kind = operation['kind'];
    final options = operation['options'] as Map? ?? const {};
    if (kind == 'create') {
      final target = languageResourceFile(operation['uri'] as String);
      if (await FileSystemEntity.type(target.path) !=
          FileSystemEntityType.notFound) {
        if (options['ignoreIfExists'] == true) return;
        if (options['overwrite'] != true) {
          throw FileSystemException('File already exists', target.path);
        }
        await deleteLanguagePath(target.path);
      }
      await target.parent.create(recursive: true);
      await target.create();
      return;
    }
    if (kind == 'rename') {
      final source = languageResourceFile(operation['oldUri'] as String);
      final target = languageResourceFile(operation['newUri'] as String);
      final sourcePath = source.absolute.path;
      final sourceType = await FileSystemEntity.type(sourcePath);
      if (sourcePath.toLowerCase() == target.absolute.path.toLowerCase()) {
        return;
      }
      if (sourceType == FileSystemEntityType.notFound) {
        throw FileSystemException('Source path does not exist', sourcePath);
      }
      final targetType = await FileSystemEntity.type(target.path);
      if (targetType != FileSystemEntityType.notFound) {
        if (options['ignoreIfExists'] == true) return;
        if (options['overwrite'] != true) {
          throw FileSystemException('Target path already exists', target.path);
        }
        await deleteLanguagePath(target.path);
      }
      await target.parent.create(recursive: true);
      final isDirectory = sourceType == FileSystemEntityType.directory;
      for (final tab in tabs.where((t) {
        final path = t.file.absolute.path;
        return path == sourcePath ||
            (isDirectory && path.startsWith('$sourcePath\\'));
      })) {
        await saveTab(tab);
        final suffix = tab.file.absolute.path.substring(sourcePath.length);
        tab.file = File('${target.path}$suffix');
      }
      if (isDirectory) {
        await Directory(sourcePath).rename(target.path);
      } else {
        await source.rename(target.path);
      }
      final wasPinned = pinned.remove(sourcePath);
      if (wasPinned) pinned.add(target.path);
      final wasBookmarked = bookmarks.remove(sourcePath);
      if (wasBookmarked) bookmarks.add(target.path);
      if (root?.path == sourcePath) root = Directory(target.path);
      for (var i = 0; i < workspaceRoots.length; i++) {
        if (workspaceRoots[i].path == sourcePath) {
          workspaceRoots[i] = Directory(target.path);
        }
      }
      scheduleSession();
      return;
    }
    if (kind == 'delete') {
      final target = languageResourceFile(operation['uri'] as String);
      if (workspaceRoots.any((folder) => folder.path == target.path)) {
        throw const FormatException(
          'A language action cannot delete a workspace root',
        );
      }
      final type = await FileSystemEntity.type(target.path);
      if (type == FileSystemEntityType.notFound) {
        if (options['ignoreIfNotExists'] == true) return;
        throw FileSystemException('Path does not exist', target.path);
      }
      if (type == FileSystemEntityType.directory) {
        await Directory(target.path)
            .delete(recursive: options['recursive'] == true);
      } else {
        await target.delete();
      }
      final path = target.absolute.path.toLowerCase();
      final removed = tabs.where((t) {
        final tabPath = t.file.absolute.path.toLowerCase();
        return tabPath == path || tabPath.startsWith('$path\\');
      }).toList();
      if (removed.isNotEmpty) {
        setState(() {
          for (final tab in removed) {
            tabs.remove(tab);
            for (final group in groups) {
              group.remove(tab);
            }
            for (var i = 0; i < groupActive.length; i++) {
              if (groupActive[i] == tab) {
                groupActive[i] = groups[i].isEmpty ? null : groups[i].last;
              }
            }
            pinned.remove(tab.file.path);
            saveTimers.remove(tab)?.cancel();
            languageTimers.remove(tab)?.cancel();
            tab.controller.dispose();
            tab.scroll.dispose();
          }
          active = groupActive[focusedGroup];
        });
      }
      scheduleSession();
      return;
    }
    throw FormatException('Unsupported language resource operation: $kind');
  }

  Future<void> formatDocument() async {
    final tab = active, session = languageSession;
    if (tab == null || session == null) return;
    try {
      await session.update(tab.file, tab.controller.text);
      final edits = await session.client.call('textDocument/formatting', {
        'textDocument': {'uri': tab.file.uri.toString()},
        'options': {'tabSize': 2, 'insertSpaces': true},
      });
      if (edits is List) {
        await applyLanguageEdits({tab.file.uri.toString(): edits});
      }
    } catch (e) {
      log('Formatting failed: $e');
    }
  }

  Future<void> renameSymbol() async {
    final tab = active, session = languageSession;
    if (tab == null || session == null) return;
    final name = await ask('Rename symbol', 'New name');
    if (name == null || name.isEmpty) return;
    try {
      final offset = tab.controller.selection.extentOffset.clamp(
        0,
        tab.controller.text.length,
      );
      final lines = tab.controller.text.substring(0, offset).split('\n');
      await session.update(tab.file, tab.controller.text);
      final edit = await session.client.call('textDocument/rename', {
        'textDocument': {'uri': tab.file.uri.toString()},
        'position': {'line': lines.length - 1, 'character': lines.last.length},
        'newName': name,
      });
      if (edit is Map) await applyLanguageWorkspaceEdit(edit);
    } catch (e) {
      log('Rename failed: $e');
    }
  }

  Future<void> codeActions() async {
    final tab = active, session = languageSession;
    if (tab == null || session == null) return;
    try {
      final offset = tab.controller.selection.extentOffset.clamp(
        0,
        tab.controller.text.length,
      );
      final lines = tab.controller.text.substring(0, offset).split('\n');
      final pos = {'line': lines.length - 1, 'character': lines.last.length};
      await session.update(tab.file, tab.controller.text);
      final result = await session.client.call('textDocument/codeAction', {
        'textDocument': {'uri': tab.file.uri.toString()},
        'range': {'start': pos, 'end': pos},
        'context': {'diagnostics': problems[tab.file.uri.toString()] ?? []},
      });
      if (result is! List || !mounted) return;
      final choice = await showDialog<Map>(
        context: navigator.currentContext!,
        builder: (ctx) => SimpleDialog(
          title: const Text('Code actions'),
          children: [
            for (final action in result)
              if (action is Map && action['disabled'] == null)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(ctx, action),
                  child: Text('${action['title']}'),
                ),
            if (result.isEmpty) const Text('No actions available'),
          ],
        ),
      );
      if (choice == null) return;
      if (choice['edit'] is Map) {
        await applyLanguageWorkspaceEdit(choice['edit'] as Map);
      }
      final command = choice['command'];
      if (command is Map) {
        await session.client.call('workspace/executeCommand', command);
      } else if (command is String) {
        await session.client.call('workspace/executeCommand', {
          'command': command,
          'arguments': choice['arguments'] ?? [],
        });
      }
    } catch (e) {
      log('Code action failed: $e');
    }
  }

  Future<void> replaceWorkspace() async {
    if (workspaceRoots.isEmpty) return;
    final changes = await showDialog<Map<String, String>>(
      context: navigator.currentContext!,
      builder: (_) => WorkspaceReplace(
        roots: workspaceRoots,
        open: {for (final t in tabs) t.file.uri.toString(): t.controller.text},
      ),
    );
    if (changes != null) await applyWorkspaceEdits(changes);
  }

  Future<void> compareEditors() async {
    final tab = active;
    if (tab == null || tabs.length < 2) return;
    final other = await showDialog<EditorTab>(
      context: navigator.currentContext!,
      builder: (ctx) => SimpleDialog(
        title: const Text('Compare with open file'),
        children: [
          for (final t in tabs)
            if (t != tab)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, t),
                child: Text(t.file.path),
              ),
        ],
      ),
    );
    if (other != null && mounted) {
      await showDiff(
        navigator.currentContext!,
        'Compare files',
        tab.controller.text,
        other.controller.text,
        leftTitle: tab.name,
        rightTitle: other.name,
      );
    }
  }

  Future<void> undoHistory() async {
    final tab = active;
    if (tab == null) return;
    final choice = await showDialog<int>(
      context: navigator.currentContext!,
      builder: (ctx) => SimpleDialog(
        title: const Text('Editor snapshots'),
        children: [
          for (var i = tab.snapshots.length - 1; i >= 0; i--)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, i),
              child: Text('Snapshot ${i + 1}'),
            ),
        ],
      ),
    );
    if (choice != null && mounted) {
      await showDiff(
        navigator.currentContext!,
        'Selected snapshot',
        tab.controller.text,
        tab.snapshots[choice],
      );
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: navigator.currentContext!,
        builder: (ctx) => AlertDialog(
          title: const Text('Restore snapshot?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Restore'),
            ),
          ],
        ),
      );
      if (ok == true) tab.controller.text = tab.snapshots[choice];
    }
  }

  Future<void> bulkRename(List<String> paths) async {
    final changes = await showDialog<Map<String, String>>(
      context: navigator.currentContext!,
      builder: (_) => BulkRename(paths: paths),
    );
    if (changes == null || !mounted) return;
    if (tabs.any(
      (t) => changes.keys.any(
        (p) => t.file.path == p || t.file.path.startsWith('$p\\'),
      ),
    )) {
      log('Close affected editor tabs before renaming');
      return;
    }
    try {
      if (changes.values.toSet().length != changes.length) {
        throw Exception('Duplicate destination');
      }
      for (final dest in changes.values) {
        if (await FileSystemEntity.type(dest) !=
            FileSystemEntityType.notFound) {
          throw Exception('Destination exists: $dest');
        }
      }
      for (final e in changes.entries) {
        final type = await FileSystemEntity.type(e.key, followLinks: false);
        if (type == FileSystemEntityType.directory) {
          await Directory(e.key).rename(e.value);
        } else if (type == FileSystemEntityType.file) {
          await File(e.key).rename(e.value);
        }
      }
      if (mounted) setState(() => revision++);
    } catch (e) {
      log('Rename failed: $e');
    }
  }

  Future<void> showBookmarks() async {
    final path = await showDialog<String>(
      context: navigator.currentContext!,
      builder: (ctx) => SimpleDialog(
        title: const Text('Bookmarks'),
        children: [
          for (final p in bookmarks)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, p),
              child: Text(p),
            ),
          if (bookmarks.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Bookmark a folder or file from its context menu.'),
            ),
        ],
      ),
    );
    if (path == null || !mounted) return;
    if (await Directory(path).exists()) {
      revealDirectory(Directory(path));
    } else if (await File(path).exists()) {
      await openFile(File(path));
    }
  }

  List<File> nestedFiles(FileSystemEntity parent) {
    if (!fileNesting || parent is! File) return [];
    final name = base(parent.path);
    final stem = name.contains('.')
        ? name.substring(0, name.lastIndexOf('.'))
        : name;
    try {
      return parent.parent.listSync(followLinks: false).whereType<File>().where(
        (f) {
          final n = base(f.path);
          return n == '$stem.g.dart' ||
              n == '$stem.freezed.dart' ||
              n == '$stem.g.cs';
        },
      ).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> flutterTools() async {
    if (root == null) return;
    await showDialog<void>(
      context: navigator.currentContext!,
      builder: (_) => FlutterWorkspaceTools(root: root!.path),
    );
  }

  Future<void> commandPalette() async {
    final commands = [
      WorkspaceCommand('File: Open Folder', () => openProject(), 'Ctrl+O'),
      WorkspaceCommand('File: Add Workspace Folder', addWorkspaceFolder),
      WorkspaceCommand('File: Save', save, 'Ctrl+S'),
      WorkspaceCommand('File: Quick Open', quickOpen, 'Ctrl+P'),
      WorkspaceCommand(
        'View: Toggle Sidebar',
        () => setState(() => sidebarVisible = !sidebarVisible),
      ),
      WorkspaceCommand(
        'View: Toggle Assistant',
        () => setState(() => showAssistant = !showAssistant),
      ),
      WorkspaceCommand('View: Reveal Active File', () {
        if (active != null) revealFile(active!.file);
      }),
      WorkspaceCommand('View: Split Editor', toggleSplit),
      WorkspaceCommand('View: Toggle Auto Save', () {
        setState(() => autoSave = !autoSave);
        scheduleSession();
      }),
      WorkspaceCommand('Go: Go to Line', goToLine, 'Ctrl+G'),
      WorkspaceCommand(
        'Terminal: Toggle Terminal',
        toggleTerminal,
        'Ctrl+backtick',
      ),
      WorkspaceCommand('Flutter: Run and Test', flutterTools),
      WorkspaceCommand('Flutter: Create Windows project', createFlutterProject),
      WorkspaceCommand('Workspace: Save profile', saveProfile),
      WorkspaceCommand('Workspace: Open profile', loadProfile),
      WorkspaceCommand('Preferences: Search settings', searchSettings),
      WorkspaceCommand('Preferences: Keyboard shortcuts', configureShortcuts),
      WorkspaceCommand('Help: Check for updates', checkUpdates),
      WorkspaceCommand('Search: Replace across workspace', replaceWorkspace),
      WorkspaceCommand('Editor: Compare open files', compareEditors),
      WorkspaceCommand('Editor: Snapshot history', undoHistory),
      WorkspaceCommand('Explorer: Bookmarks', showBookmarks),
      WorkspaceCommand('Explorer: Toggle file nesting', () {
        setState(() => fileNesting = !fileNesting);
        scheduleSession();
      }),
      WorkspaceCommand('AI: Propose Changes', proposeEdit),
      WorkspaceCommand('AI: Explain Selection', explainSelection),
      WorkspaceCommand('AI: Generate Tests', generateTests),
      WorkspaceCommand('Language: Start Service', startLanguageService),
      WorkspaceCommand(
        'Language: Configure Server',
        () => startLanguageService(configure: true),
      ),
      WorkspaceCommand('Editor: Format document', formatDocument),
      WorkspaceCommand('Language: Rename symbol', renameSymbol),
      WorkspaceCommand('Language: Code actions', codeActions),
      WorkspaceCommand('Go: Definition', () => goToSymbol(false), 'F12'),
      WorkspaceCommand('Go: References', () => goToSymbol(true), 'Shift+F12'),
      WorkspaceCommand(
        'View: Problems',
        () => setState(() => showProblems = !showProblems),
      ),
      WorkspaceCommand('Tools: Language Services', () => developerTools(false)),
      WorkspaceCommand('Tools: Debug Session', debugWorkspace),
      WorkspaceCommand('Preferences: Settings', settings),
    ];
    final command = await showDialog<WorkspaceCommand>(
      context: navigator.currentContext!,
      builder: (_) => WorkspacePalette(commands: commands),
    );
    command?.run();
  }

  Future<void> goToLine() async {
    final tab = active;
    if (tab == null) return;
    final line = await ask('Go to line', 'Line number');
    final n = int.tryParse(line ?? '');
    if (n == null || n < 1) return;
    try {
      final offset = WorkspaceEdits.offset(tab.controller.text, {
        'line': n - 1,
        'character': 0,
      });
      tab.controller.selection = TextSelection.collapsed(offset: offset);
    } catch (_) {
      log('Line number is outside the document');
    }
  }

  Future<void> quickOpen() async {
    final folder = root;
    if (folder == null) {
      await openProject();
      return;
    }
    final files = <File>[];
    try {
      final pending = <Directory>[...workspaceRoots];
      while (pending.isNotEmpty && files.length < 5000) {
        final dir = pending.removeLast();
        try {
          await for (final entry in dir.list(followLinks: false)) {
            if (entry is File) files.add(entry);
            if (entry is Directory &&
                ![
                  '.git',
                  'build',
                  'node_modules',
                  '.dart_tool',
                ].contains(base(entry.path))) {
              pending.add(entry);
            }
            if (files.length >= 5000) break;
          }
        } on FileSystemException {
          continue;
        }
      }
    } on FileSystemException catch (e) {
      log('Could not list files: $e');
    }
    if (!mounted) return;
    var filter = '';
    final selected = await showDialog<File>(
      context: navigator.currentContext!,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          final matches = files
              .where((f) => f.path.toLowerCase().contains(filter.toLowerCase()))
              .take(100)
              .toList();
          return Dialog(
            alignment: Alignment.topCenter,
            insetPadding: const EdgeInsets.only(
              top: 55,
              left: 24,
              right: 24,
              bottom: 24,
            ),
            child: SizedBox(
              width: 580,
              height: 360,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: TextField(
                      autofocus: true,
                      decoration: const InputDecoration(
                        hintText: 'Search files by name or path',
                        prefixIcon: Icon(Icons.search),
                      ),
                      onChanged: (v) => update(() => filter = v),
                      onSubmitted: (_) {
                        if (matches.isNotEmpty) {
                          Navigator.pop(ctx, matches.first);
                        }
                      },
                    ),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: matches.length,
                      itemBuilder: (_, i) {
                        final f = matches[i];
                        return ListTile(
                          dense: true,
                          leading: const Icon(
                            Icons.description_outlined,
                            size: 18,
                          ),
                          title: Text(base(f.path)),
                          subtitle: Text(
                            f.path,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () => Navigator.pop(ctx, f),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (selected != null && mounted) await openFile(selected);
  }

  Color fileColor(String path) {
    final ext = path.split('.').last.toLowerCase();
    return switch (ext) {
      'dart' => const Color(0xff54b6ec),
      'js' || 'jsx' => const Color(0xffe6c84f),
      'ts' || 'tsx' => const Color(0xff519aba),
      'py' => const Color(0xffe3bd57),
      'json' || 'yaml' || 'yml' => const Color(0xffcb9bdf),
      'html' || 'css' => const Color(0xffe59166),
      'md' => const Color(0xff80b1da),
      _ => muted,
    };
  }

  Future<void> openProject({bool create = false, String? selectedPath}) async {
    String? path = selectedPath;
    if (path == null && !create && Platform.isWindows) {
      try {
        path = await const MethodChannel('ide/folders')
            .invokeMethod<String>('pick');
        if (path == null) return;
      } on MissingPluginException {
        // The native picker is unavailable in tests and non-Windows runners.
      } on PlatformException catch (e) {
        log('Folder browser unavailable: ${e.message}');
      }
    }
    path ??= await ask(
      create ? 'Create project' : 'Open folder',
      'Folder path',
    );
    if (path == null || path.isEmpty) return;
    try {
      final dir = Directory(path);
      if (create) await dir.create(recursive: true);
      if (!await dir.exists()) {
        log('Folder does not exist: $path');
        return;
      }
      if (!await closeAll()) return;
      if (!mounted) return;
      setState(() {
        languageSession?.dispose();
        languageSession = null;
        problems.clear();
        root = dir.absolute;
        workspaceRoots
          ..clear()
          ..add(dir.absolute);
        contextFiles.clear();
        breakpoints.clear();
        expanded
          ..clear()
          ..add(dir.absolute.path);
        recent.remove(dir.absolute.path);
        recent.insert(0, dir.absolute.path);
        section = 'Explorer';
        revision++;
      });
      watcher?.cancel();
      watcher = Timer.periodic(const Duration(seconds: 3), (_) {
        if (mounted && root != null) setState(() => revision++);
      });
      await persist();
      unawaited(engineSearch(dir.absolute.path, '', indexOnly: true));
      log('Opened ${dir.absolute.path}');
    } catch (e) {
      log('Could not open project: $e');
    }
  }

  Future<bool> discardAllowed(EditorTab t) async {
    if (!t.dirty) return true;
    return await showDialog<bool>(
          context: navigator.currentContext!,
          builder: (ctx) => AlertDialog(
            title: Text('Close ${t.name}?'),
            content: const Text('This file has unsaved changes.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Discard'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<bool> closeAll() async {
    for (final t in tabs) {
      if (!await discardAllowed(t)) return false;
    }
    if (!mounted) return false;
    setState(() {
      for (final t in tabs) {
        saveTimers.remove(t)?.cancel();
        languageTimers.remove(t)?.cancel();
        t.controller.dispose();
        t.scroll.dispose();
      }
      tabs.clear();
      groups[0].clear();
      groups[1].clear();
      groupActive[0] = groupActive[1] = null;
      active = null;
      focusedGroup = 0;
      splitEditor = false;
    });
    return true;
  }

  Future<void> openFile(File f, {int? group}) async {
    final targetGroup = group ?? (splitEditor ? focusedGroup : 0);
    final path = f.absolute.path;
    final existing = tabs.where((t) => t.file.absolute.path == path);
    if (existing.isNotEmpty) {
      setState(() => selectTab(existing.first, targetGroup));
      scheduleSession();
      return;
    }
    try {
      if (await f.length() > 3000000) {
        log('File is too large for the editor');
        return;
      }
      final content = await f.readAsString();
      if (!mounted) return;
      final t = EditorTab(f, content, dark);
      t.controller.addListener(() {
        if (!mounted) return;
        t.record();
        if (t.dirty) scheduleSession();
        setState(() {});
        if (languageSession != null) {
          languageTimers[t]?.cancel();
          languageTimers[t] = Timer(const Duration(milliseconds: 300), () {
            languageSession
                ?.update(t.file, t.controller.text)
                .catchError((_) {});
          });
        }
        if (autoSave && t.dirty && !restoring) {
          saveTimers[t]?.cancel();
          saveTimers[t] = Timer(
            const Duration(milliseconds: 900),
            () => saveTab(t),
          );
        }
      });
      setState(() {
        tabs.add(t);
        selectTab(t, targetGroup);
      });
      scheduleSession();
      if (languageSession == null &&
          !languageStarting &&
          LanguageSession.languageFor(f.path) == 'dart' &&
          !restoring) {
        unawaited(startLanguageService());
      } else {
        languageSession?.update(t.file, t.controller.text).catchError((_) {});
      }
    } catch (e) {
      log('Could not open file: $e');
    }
  }

  Future<void> save() async {
    final t = active;
    if (t != null) await saveTab(t);
  }

  Future<void> saveTab(EditorTab t) async {
    if (!tabs.contains(t)) return;
    saveTimers.remove(t)?.cancel();
    try {
      final value = t.controller.text;
      await t.file.writeAsString(value);
      if (mounted) {
        setState(() => t.saved = value);
        scheduleSession();
      }
      log('Saved ${t.name}');
    } catch (e) {
      log('Could not save: $e');
    }
  }

  Future<void> closeTab(EditorTab t, {int? group}) async {
    final g = group ?? focusedGroup;
    final last = !groups[1 - g].contains(t);
    if (last && pinned.contains(t.file.path)) return;
    if (last && !await discardAllowed(t)) return;
    if (!mounted) return;
    setState(() {
      groups[g].remove(t);
      if (groupActive[g] == t) {
        groupActive[g] = groups[g].isEmpty ? null : groups[g].last;
      }
      if (last) {
        tabs.remove(t);
        saveTimers.remove(t)?.cancel();
        languageTimers.remove(t)?.cancel();
        t.controller.dispose();
        t.scroll.dispose();
      }
      focusedGroup = groupActive[g] != null ? g : 1 - g;
      active = groupActive[focusedGroup];
    });
    scheduleSession();
  }

  Future<void> createEntry(bool folder, {Directory? parent}) async {
    if (root == null) return;
    final name = await ask(folder ? 'New folder' : 'New file', 'Name');
    if (name == null ||
        name.isEmpty ||
        name.contains('/') ||
        name.contains(r'\')) {
      return;
    }
    final path = '${(parent ?? root!).path}\\$name';
    try {
      if (await FileSystemEntity.type(path) != FileSystemEntityType.notFound) {
        log('An entry with that name already exists');
        return;
      }
      if (folder) {
        await Directory(path).create();
      } else {
        final f = await File(path).create();
        await openFile(f);
      }
      if (mounted) setState(() => revision++);
    } catch (e) {
      log('Could not create entry: $e');
    }
  }

  Future<void> addWorkspaceFolder() async {
    if (root == null) {
      await openProject();
      return;
    }
    String? path;
    try {
      path = await const MethodChannel('ide/folders')
          .invokeMethod<String>('pick');
    } on MissingPluginException {
      path = await ask('Add folder', 'Folder path');
    } on PlatformException catch (e) {
      log('Could not open folder browser: ${e.message}');
    }
    if (path == null || !await Directory(path).exists() || !mounted) return;
    final d = Directory(path).absolute;
    setState(() {
      if (!workspaceRoots.any(
        (r) => r.path.toLowerCase() == d.path.toLowerCase(),
      )) {
        workspaceRoots.add(d);
      }
      expanded.add(d.path);
      section = 'Explorer';
      sidebarVisible = true;
    });
    scheduleSession();
    unawaited(engineSearch(d.path, '', indexOnly: true));
  }

  void copyEntries(Iterable<String> paths, {bool cut = false}) {
    cutEntries = cut;
    copiedEntries
      ..clear()
      ..addAll(paths);
    Clipboard.setData(ClipboardData(text: copiedEntries.join('\n')));
    log('Copied ${copiedEntries.length} item paths');
  }

  Future<void> copyTree(String from, String to) async {
    final type = await FileSystemEntity.type(from, followLinks: false);
    if (type == FileSystemEntityType.file) {
      await File(from).copy(to);
    } else if (type == FileSystemEntityType.directory) {
      await Directory(to).create();
      await for (final child in Directory(from).list(followLinks: false)) {
        if (child is File || child is Directory) {
          await copyTree(child.path, '$to\\${base(child.path)}');
        }
      }
    }
  }

  Future<void> transferEntries(
    Iterable<String> paths,
    Directory destination, {
    bool move = false,
  }) async {
    for (final from in paths.toList()) {
      final to = '${destination.path}\\${base(from)}';
      if (from.toLowerCase() == to.toLowerCase() ||
          destination.path.toLowerCase().startsWith(
            '${from.toLowerCase()}\\',
          )) {
        continue;
      }
      try {
        if (await FileSystemEntity.type(to) != FileSystemEntityType.notFound) {
          log('Destination already exists: $to');
          continue;
        }
        if (move) {
          final type = await FileSystemEntity.type(from, followLinks: false);
          if (type == FileSystemEntityType.directory) {
            await Directory(from).rename(to);
          } else if (type == FileSystemEntityType.file) {
            await File(from).rename(to);
          }
        } else {
          await copyTree(from, to);
        }
      } catch (e) {
        log('Could not transfer $from: $e');
      }
    }
    if (mounted) {
      setState(() {
        selectedEntries.clear();
        revision++;
      });
    }
  }

  Future<void> entryMenu(FileSystemEntity item, Offset position) async {
    final selected = selectedEntries.contains(item.path)
        ? selectedEntries.toList()
        : [item.path];
    final action = await showMenu<String>(
      context: navigator.currentContext!,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        position.dx,
        position.dy,
      ),
      items: [
        if (item is Directory) ...const [
          PopupMenuItem(value: 'newFile', child: Text('New file here')),
          PopupMenuItem(value: 'newFolder', child: Text('New folder here')),
          PopupMenuItem(value: 'paste', child: Text('Paste into folder')),
        ],
        const PopupMenuItem(value: 'copy', child: Text('Copy')),
        const PopupMenuItem(value: 'cut', child: Text('Cut')),
        const PopupMenuItem(value: 'move', child: Text('Move to folder…')),
        const PopupMenuItem(value: 'rename', child: Text('Rename')),
        if (selected.length > 1)
          const PopupMenuItem(value: 'bulkRename', child: Text('Bulk rename')),
        PopupMenuItem(
          value: 'bookmark',
          child: Text(
            bookmarks.contains(item.path) ? 'Remove bookmark' : 'Bookmark',
          ),
        ),
        const PopupMenuItem(value: 'delete', child: Text('Delete')),
      ],
    );
    if (action == null) return;
    if (action == 'bulkRename') {
      await bulkRename(selected);
      return;
    }
    if (action == 'bookmark') {
      setState(() {
        if (!bookmarks.remove(item.path)) bookmarks.add(item.path);
      });
      scheduleSession();
      return;
    }
    if (action == 'cut') {
      copyEntries(selected, cut: true);
      return;
    }
    if (action == 'copy') {
      copyEntries(selected);
      return;
    }
    if (action == 'paste' && item is Directory) {
      await transferEntries(copiedEntries, item, move: cutEntries);
      if (cutEntries) {
        copiedEntries.clear();
        cutEntries = false;
      }
      return;
    }
    if (action == 'newFile' && item is Directory) {
      await createEntry(false, parent: item);
      return;
    }
    if (action == 'newFolder' && item is Directory) {
      await createEntry(true, parent: item);
      return;
    }
    if (action == 'move') {
      String? path;
      try {
        path = await const MethodChannel('ide/folders')
            .invokeMethod<String>('pick');
      } on MissingPluginException {
        path = await ask('Move to folder', 'Folder path');
      }
      if (path != null && await Directory(path).exists()) {
        await transferEntries(selected, Directory(path), move: true);
      }
      return;
    }
    if (tabs.any(
      (t) => selected.any(
        (p) => t.file.path == p || t.file.path.startsWith('$p\\'),
      ),
    )) {
      log('Close affected editor tabs first');
      return;
    }
    try {
      if (action == 'rename') {
        final name = await ask('Rename', 'New name', initial: base(item.path));
        if (name == null ||
            name.isEmpty ||
            name.contains('/') ||
            name.contains(r'\')) {
          return;
        }
        final dest = '${File(item.path).parent.path}\\$name';
        if (item is Directory) {
          await item.rename(dest);
        } else {
          await File(item.path).rename(dest);
        }
      } else if (action == 'delete') {
        final ok = await showDialog<bool>(
          context: navigator.currentContext!,
          builder: (ctx) => AlertDialog(
            title: const Text('Delete entries?'),
            content: Text(
              'Permanently delete ${selected.length} selected item(s)?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Delete'),
              ),
            ],
          ),
        );
        if (ok != true) return;
        for (final path in selected) {
          final type = await FileSystemEntity.type(path, followLinks: false);
          if (type == FileSystemEntityType.directory) {
            await Directory(path).delete(recursive: true);
          } else if (type == FileSystemEntityType.file) {
            await File(path).delete();
          }
        }
      }
      if (mounted) {
        setState(() {
          selectedEntries.clear();
          revision++;
        });
      }
    } catch (e) {
      log('Operation failed: $e');
    }
  }

  void pasteEntries() {
    if (root == null || copiedEntries.isEmpty) return;
    Directory destination = root!;
    if (selectedEntries.length == 1) {
      final path = selectedEntries.first;
      if (Directory(path).existsSync()) destination = Directory(path);
    }
    transferEntries(copiedEntries, destination, move: cutEntries).then((_) {
      if (cutEntries) {
        copiedEntries.clear();
        cutEntries = false;
      }
    });
  }

  void selectEntry(FileSystemEntity e) {
    explorerFocus.requestFocus();
    final control = HardwareKeyboard.instance.isControlPressed;
    setState(() {
      if (control) {
        if (!selectedEntries.remove(e.path)) selectedEntries.add(e.path);
      } else {
        selectedEntries
          ..clear()
          ..add(e.path);
        if (e is Directory) {
          if (!expanded.remove(e.path)) expanded.add(e.path);
        }
      }
    });
    if (!control && e is File) openFile(e);
  }

  String base(String path) =>
      path.split(RegExp(r'[\\/]')).where((s) => s.isNotEmpty).last;

  List<FileSystemEntity> children(Directory dir) {
    try {
      final entries = dir
          .listSync(followLinks: false)
          .where((e) => e is File || e is Directory)
          .toList();
      entries.sort((a, b) {
        if (a is Directory && b is! Directory) return -1;
        if (b is Directory && a is! Directory) return 1;
        return base(a.path).toLowerCase().compareTo(base(b.path).toLowerCase());
      });
      return entries.where((e) {
        if (e is Directory) return true;
        final n = base(e.path);
        if (explorerFilter.isNotEmpty &&
            !n.toLowerCase().contains(explorerFilter.toLowerCase())) {
          return false;
        }
        if (!fileNesting) return true;
        for (final suffix in ['.g.dart', '.freezed.dart', '.g.cs']) {
          if (n.endsWith(suffix)) {
            final stem = n.substring(0, n.length - suffix.length);
            final ext = suffix.endsWith('.cs') ? '.cs' : '.dart';
            return !File('${dir.path}\\$stem$ext').existsSync();
          }
        }
        return true;
      }).toList();
    } catch (_) {
      return [];
    }
  }

  File? engineFile() {
    final starts = [
      Directory.current,
      File(Platform.resolvedExecutable).parent,
    ];
    for (var dir in starts) {
      for (var i = 0; i < 9; i++) {
        final candidate = File.fromUri(dir.uri.resolve('engine/src/cli.ts'));
        if (candidate.existsSync()) return candidate;
        final parent = dir.parent;
        if (parent.path == dir.path) break;
        dir = parent;
      }
    }
    return null;
  }

  Future<List<File>?> engineSearch(
    String folder,
    String value, {
    String mode = 'text',
    bool indexOnly = false,
  }) async {
    final engine = engineFile();
    if (engine == null) return null;
    try {
      final process = await Process.start(nodeExecutable(), [engine.path]);
      final stdout = process.stdout.transform(utf8.decoder).join();
      final stderr = process.stderr.transform(utf8.decoder).join();
      process.stdin.write(
        jsonEncode({
          'operation': indexOnly ? 'index' : 'search',
          'root': folder,
          'query': value,
          'mode': mode,
          'database': databaseFile.path,
        }),
      );
      await process.stdin.close();
      final code = await process.exitCode.timeout(
        const Duration(minutes: 5),
        onTimeout: () {
          process.kill();
          return -1;
        },
      );
      final output = await stdout;
      final errors = await stderr;
      if (code != 0) throw Exception(errors);
      final data = jsonDecode(output) as Map<String, dynamic>;
      final hits = data['hits'] as List;
      for (final hit in hits) {
        searchLines[hit['path'] as String] = hit['line'] as int;
      }
      return hits.map((hit) => File(hit['path'] as String)).toList();
    } catch (e) {
      log('Node search unavailable: $e');
      return null;
    }
  }

  Future<void> search(String value) async {
    setState(() {
      query = value;
      results = [];
    });
    if (value.trim().isEmpty) return;
    final folders = <String>{
      ...workspaceRoots.map((d) => d.path),
      if (searchAll) ...recent,
    };
    final found = <File>[];
    for (final folder in folders) {
      final hits = await engineSearch(folder, value, mode: searchMode);
      if (hits != null) found.addAll(hits);
      if (found.length >= 150) break;
    }
    if (mounted && query == value) {
      setState(
        () =>
            results = {for (final f in found) f.path: f}.values
                .take(150)
                .toList(),
      );
    }
  }

  Future<void> cloudChat(List<Map<String, String>> conversation) async {
    final engine = engineFile();
    if (engine == null) throw Exception('Node engine not found');
    final script = File.fromUri(engine.parent.uri.resolve('chat.ts'));
    final process = await Process.start(nodeExecutable(), [script.path]);
    final errors = process.stderr.transform(utf8.decoder).join();
    process.stdin.write(
      jsonEncode({
        'provider': provider,
        'model': model.text.trim(),
        'messages': conversation,
        if (useTemperature) 'temperature': temperature,
      }),
    );
    await process.stdin.close();
    Map<String, String>? answer;
    await for (final line
        in process.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())) {
      final data = jsonDecode(line) as Map<String, dynamic>;
      if (data['error'] != null) throw Exception(data['error']);
      final part = data['text'] as String? ?? '';
      if (part.isNotEmpty && mounted) {
        setState(() {
          if (answer == null) {
            answer = {'role': 'assistant', 'content': ''};
            messages.add(answer!);
          }
          answer!['content'] = answer!['content']! + part;
        });
      }
    }
    final code = await process.exitCode;
    if (code != 0) throw Exception('Provider process failed: ${await errors}');
  }

  Future<void> send() async {
    final text = prompt.text.trim();
    if (text.isEmpty || busy) return;
    var contextText = shareFile && active != null
        ? '\n\nActive file ${active!.name}:\n${active!.controller.text}'
        : '';
    for (final path in contextFiles.take(8)) {
      try {
        final file = File(path);
        if (await file.length() <= 16000) {
          contextText +=
              '\n\nSelected file $path:\n${await file.readAsString()}';
        }
      } catch (e) {
        log('Could not read selected context: $e');
      }
    }
    if (projectContext) {
      final words = text
          .toLowerCase()
          .split(RegExp(r'\W+'))
          .where((w) => w.length > 3)
          .toSet();
      final candidates = <(int, String, String)>[];
      await for (final file in workspaceFiles(workspaceRoots)) {
        try {
          if (await file.length() > 12000) continue;
          final content = await file.readAsString();
          if (content.contains('\x00')) continue;
          final lower = '${file.path}\n$content'.toLowerCase();
          final score = words.where(lower.contains).length;
          if (score > 0) candidates.add((score, file.path, content));
        } catch (_) {}
        if (candidates.length >= 300) break;
      }
      candidates.sort((a, b) => b.$1.compareTo(a.$1));
      for (final c in candidates.take(6)) {
        contextText += '\n\nProject file ${c.$2}:\n${c.$3}';
      }
    }
    if (!mounted) return;
    setState(() {
      messages.add({'role': 'user', 'content': text});
      prompt.clear();
      busy = true;
    });
    try {
      if (provider != 'ollama') {
        await cloudChat([
          ...messages.take(messages.length - 1),
          {'role': 'user', 'content': text + contextText},
        ]);
      } else {
        final client = HttpClient();
        try {
          final req = await client.postUrl(
            Uri.parse('http://localhost:11434/api/chat'),
          );
          req.headers.contentType = ContentType.json;
          req.write(
            jsonEncode({
              'model': model.text.trim(),
              'stream': true,
              if (useTemperature) 'options': {'temperature': temperature},
              'messages': [
                ...messages.take(messages.length - 1),
                {'role': 'user', 'content': text + contextText},
              ],
            }),
          );
          final response = await req.close().timeout(
            const Duration(seconds: 60),
          );
          if (response.statusCode != 200) {
            throw Exception('Provider returned ${response.statusCode}');
          }
          final answer = {'role': 'assistant', 'content': ''};
          if (mounted) setState(() => messages.add(answer));
          await for (final line
              in response
                  .transform(utf8.decoder)
                  .transform(const LineSplitter())) {
            final data = jsonDecode(line) as Map<String, dynamic>;
            if (data['error'] != null) throw Exception(data['error']);
            final part = data['message']?['content'] as String? ?? '';
            if (mounted) {
              setState(() => answer['content'] = answer['content']! + part);
            }
          }
        } finally {
          client.close(force: true);
        }
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => messages.add({
            'role': 'assistant',
            'content': 'Provider request failed: $e',
          }),
        );
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
        persist();
      }
    }
  }

  Future<String> askModel(String question) async {
    final conversation = [
      {'role': 'user', 'content': question},
    ];
    if (provider == 'ollama') {
      final client = HttpClient();
      try {
        final req = await client.postUrl(
          Uri.parse('http://localhost:11434/api/chat'),
        );
        req.headers.contentType = ContentType.json;
        req.write(
          jsonEncode({
            'model': model.text.trim(),
            'messages': conversation,
            'stream': false,
            if (useTemperature) 'options': {'temperature': temperature},
          }),
        );
        final response = await req.close().timeout(const Duration(minutes: 3));
        final body = await response.transform(utf8.decoder).join();
        if (response.statusCode != 200) {
          throw Exception('Ollama returned ${response.statusCode}');
        }
        return (jsonDecode(body) as Map<String, dynamic>)['message']['content']
            as String;
      } finally {
        client.close(force: true);
      }
    }
    final engine = engineFile();
    if (engine == null) throw Exception('Node engine not found');
    final process = await Process.start(nodeExecutable(), [
      File.fromUri(engine.parent.uri.resolve('chat.ts')).path,
    ]);
    final errors = process.stderr.transform(utf8.decoder).join();
    process.stdin.write(
      jsonEncode({
        'provider': provider,
        'model': model.text.trim(),
        'messages': conversation,
        if (useTemperature) 'temperature': temperature,
      }),
    );
    await process.stdin.close();
    final result = StringBuffer();
    await for (final line
        in process.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())) {
      final data = jsonDecode(line) as Map<String, dynamic>;
      if (data['error'] != null) throw Exception(data['error']);
      result.write(data['text'] ?? '');
    }
    if (await process.exitCode != 0) throw Exception(await errors);
    return result.toString();
  }

  Future<void> proposeEdit() async {
    final tab = active;
    if (tab == null) {
      log('Open a file before proposing an edit');
      return;
    }
    final files = <String, String>{
      for (final t in tabs) t.file.path: t.controller.text,
    };
    for (final path in contextFiles) {
      if (!files.containsKey(path)) {
        try {
          files[path] = await File(path).readAsString();
        } catch (_) {}
      }
    }
    if (!mounted) return;
    final result = await showDialog<Map<String, String>>(
      context: navigator.currentContext!,
      builder: (_) => MultiFileProposal(
        files: files,
        initial: tab.file.path,
        ask: askModel,
      ),
    );
    if (result == null || !mounted) return;
    for (final entry in result.entries) {
      await openFile(File(entry.key));
      final match = tabs.where((t) => t.file.path == entry.key);
      if (match.isNotEmpty) match.first.controller.text = entry.value;
    }
    log('Applied ${result.length} proposed file changes to editors');
  }

  Future<void> explainSelection() async {
    final tab = active;
    if (tab == null) return;
    final selection = tab.controller.selection;
    final text = selection.isValid && !selection.isCollapsed
        ? selection.textInside(tab.controller.text)
        : tab.controller.text;
    await aiResult('Explain code', 'Explain this code clearly:\n$text');
  }

  Future<void> generateTests() async {
    final tab = active;
    if (tab == null) return;
    await aiResult(
      'Generate tests',
      'Generate a complete test file for ${tab.name}. Return source code only without fences.\n${tab.controller.text}',
      saveAsFile: true,
    );
  }

  Future<void> aiResult(
    String title,
    String promptText, {
    bool saveAsFile = false,
  }) async {
    String result;
    try {
      result = await askModel(promptText);
    } catch (e) {
      log('AI request failed: $e');
      return;
    }
    if (!mounted) return;
    final save = await showDialog<bool>(
      context: navigator.currentContext!,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 700,
          height: 420,
          child: SingleChildScrollView(child: SelectableText(result)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Close'),
          ),
          if (saveAsFile)
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save as file'),
            ),
        ],
      ),
    );
    if (save == true && mounted) {
      final path = await ask(
        'Save generated tests',
        'New file path',
        initial:
            '${active!.file.parent.path}\\${active!.name.split('.').first}_test.dart',
      );
      if (path == null || path.isEmpty) return;
      final file = File(path);
      if (await file.exists()) {
        log('File already exists: $path');
        return;
      }
      try {
        await file.writeAsString(
          result
              .replaceFirst(RegExp(r'^\x60\x60\x60[^\n]*\n'), '')
              .replaceFirst(RegExp(r'\n\x60\x60\x60\s*$'), ''),
        );
        await openFile(file);
      } catch (e) {
        log('Could not save tests: $e');
      }
    }
  }

  Future<void> applyWorkspaceEdits(Map<String, String> changes) async {
    for (final entry in changes.entries) {
      final file = File.fromUri(Uri.parse(entry.key));
      await openFile(file);
      final matches = tabs.where(
        (t) => t.file.absolute.path == file.absolute.path,
      );
      if (matches.isNotEmpty) matches.first.controller.text = entry.value;
    }
    log('Workspace changes applied to editors; save each modified file');
  }

  Future<void> navigateToLocation(String uri, int line, int character) async {
    final file = File.fromUri(Uri.parse(uri));
    await openFile(file);
    final matches = tabs.where(
      (t) => t.file.absolute.path == file.absolute.path,
    );
    if (matches.isEmpty) return;
    final controller = matches.first.controller;
    try {
      final offset = WorkspaceEdits.offset(controller.text, {
        'line': line,
        'character': character,
      });
      controller.selection = TextSelection.collapsed(offset: offset);
    } catch (e) {
      log('Could not navigate to location: $e');
    }
  }

  Future<void> developerTools(bool debug) async {
    if (root == null) {
      log('Open a project first');
      return;
    }
    final engine = engineFile();
    if (engine == null) {
      log('Node engine not found');
      return;
    }
    final tab = active;
    await showDialog<void>(
      context: navigator.currentContext!,
      builder: (ctx) => DeveloperTools(
        host: File.fromUri(engine.parent.uri.resolve('tools.ts')).path,
        root: root!.path,
        file: tab?.file,
        content: tab?.controller.text ?? '',
        offset: tab?.controller.selection.extentOffset ?? 0,
        debug: debug,
        breakpoints: breakpoints.map((k, v) => MapEntry(k, Set<int>.from(v))),
        documents: {
          for (final t in tabs) t.file.uri.toString(): t.controller.text,
        },
        onWorkspaceEdit: applyWorkspaceEdits,
        onNavigate: navigateToLocation,
        onEdit: (value) {
          if (mounted && tab != null && tabs.contains(tab)) {
            tab.controller.text = value;
          }
        },
      ),
    );
  }

  Future<void> findReplace(bool replace) async {
    final t = active;
    if (t == null) return;
    var needle = '';
    var value = '';
    final result = await showDialog<bool>(
      context: navigator.currentContext!,
      builder: (ctx) => AlertDialog(
        title: Text(replace ? 'Find and replace' : 'Find in file'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              onChanged: (v) => needle = v,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Find'),
            ),
            if (replace)
              TextField(
                onChanged: (v) => value = v,
                decoration: const InputDecoration(labelText: 'Replace with'),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(replace ? 'Replace all' : 'Find'),
          ),
        ],
      ),
    );
    if (result != true || needle.isEmpty) return;
    if (replace) {
      t.controller.text = t.controller.text.replaceAll(needle, value);
    } else {
      final index = t.controller.text.indexOf(
        needle,
        t.controller.selection.end < 0 ? 0 : t.controller.selection.end,
      );
      final found = index < 0 ? t.controller.text.indexOf(needle) : index;
      if (found >= 0) {
        t.controller.selection = TextSelection(
          baseOffset: found,
          extentOffset: found + needle.length,
        );
      } else {
        log('Text not found');
      }
    }
  }

  Future<void> settings() async {
    await showDialog<void>(
      context: navigator.currentContext!,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Text('Workspace settings'),
          scrollable: true,
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SwitchListTile(
                  title: const Text('Auto save'),
                  value: autoSave,
                  onChanged: (v) {
                    setState(() => autoSave = v);
                    update(() {});
                  },
                ),
                SwitchListTile(
                  title: const Text('Dark theme'),
                  value: dark,
                  onChanged: (v) {
                    setState(() {
                      dark = v;
                      for (final t in tabs) {
                        t.controller.dark = v;
                      }
                    });
                    update(() {});
                  },
                ),
                DropdownButtonFormField<String>(
                  initialValue: themePreset,
                  decoration: const InputDecoration(
                    labelText: 'Dark color theme',
                  ),
                  items: [
                    for (final name in ['Graphite', 'Midnight', 'Warm'])
                      DropdownMenuItem(value: name, child: Text(name)),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setState(() {
                        themePreset = value;
                        dark = true;
                      });
                      update(() {});
                    }
                  },
                ),
                ListTile(title: Text('Editor font size ${fontSize.round()}')),
                Slider(
                  value: fontSize,
                  min: 11,
                  max: 24,
                  divisions: 13,
                  onChanged: (v) {
                    setState(() => fontSize = v);
                    update(() {});
                  },
                ),
                Wrap(
                  children: [
                    TextButton(
                      onPressed: () {
                        Navigator.pop(ctx);
                        backupData(false);
                      },
                      child: const Text('Backup data'),
                    ),
                    TextButton(
                      onPressed: () {
                        Navigator.pop(ctx);
                        backupData(true);
                      },
                      child: const Text('Restore data'),
                    ),
                  ],
                ),
                SwitchListTile(
                  title: const Text('Inline AI suggestions'),
                  value: inlineAI,
                  onChanged: (v) {
                    setState(() => inlineAI = v);
                    update(() {});
                  },
                ),
                TextButton(
                  onPressed: () async {
                    try {
                      final reply = await askModel('Reply with OK.');
                      if (ctx.mounted) {
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          SnackBar(content: Text('AI responded: $reply')),
                        );
                      }
                    } catch (e) {
                      if (ctx.mounted) {
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          SnackBar(content: Text('AI connection failed: $e')),
                        );
                      }
                    }
                  },
                  child: const Text('Test AI connection'),
                ),
                DropdownButtonFormField<String>(
                  initialValue: provider,
                  decoration: const InputDecoration(labelText: 'AI provider'),
                  items: const [
                    DropdownMenuItem(value: 'ollama', child: Text('Ollama')),
                    DropdownMenuItem(value: 'openai', child: Text('OpenAI')),
                    DropdownMenuItem(value: 'gemini', child: Text('Gemini')),
                    DropdownMenuItem(value: 'claude', child: Text('Claude')),
                  ],
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() {
                      provider = v;
                      model.text = {
                        'ollama': 'llama3.2',
                        'openai': 'gpt-4o-mini',
                        'gemini': 'gemini-2.5-flash',
                        'claude': 'claude-sonnet-4-5',
                      }[v]!;
                    });
                    update(() {});
                  },
                ),
                TextField(
                  controller: model,
                  decoration: const InputDecoration(labelText: 'Model name'),
                ),
                SwitchListTile(
                  title: const Text('Set temperature'),
                  value: useTemperature,
                  onChanged: (v) {
                    setState(() => useTemperature = v);
                    update(() {});
                  },
                ),
                if (useTemperature)
                  Slider(
                    value: temperature,
                    min: 0,
                    max: 1,
                    divisions: 10,
                    onChanged: (v) {
                      setState(() => temperature = v);
                      update(() {});
                    },
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Done'),
            ),
          ],
        ),
      ),
    );
    await persist();
  }

  Widget icon(IconData data, String tooltip, VoidCallback action) => IconButton(
    tooltip: tooltip,
    onPressed: action,
    icon: Icon(data, size: 19),
    color: muted,
    visualDensity: VisualDensity.compact,
  );

  Widget tree(Directory dir, int depth, [String? workspace]) {
    final workspacePath = workspace ?? dir.path;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final e in children(dir)) ...[
          Builder(
            key: treeKeys.putIfAbsent(
              '$workspacePath|${e.path}',
              () => GlobalKey(),
            ),
            builder: (context) {
              Widget row = GestureDetector(
                onSecondaryTapDown: (d) => entryMenu(e, d.globalPosition),
                child: InkWell(
                  onTap: () => selectEntry(e),
                  child: Container(
                    color:
                        selectedEntries.contains(e.path) ||
                            (e is File && active?.file.path == e.path)
                        ? (dark
                              ? const Color(0xff37373d)
                              : const Color(0xffdce9fa))
                        : null,
                    padding: EdgeInsets.only(
                      left: 8.0 + depth * 15,
                      right: 8,
                      top: 5,
                      bottom: 5,
                    ),
                    child: Row(
                      children: [
                        if (e is Directory)
                          Icon(
                            expanded.contains(e.path)
                                ? Icons.expand_more
                                : Icons.chevron_right,
                            size: 16,
                            color: muted,
                          )
                        else if (nestedFiles(e).isNotEmpty)
                          InkWell(
                            onTap: () => setState(() {
                              final k = 'nest:${e.path}';
                              if (!expanded.remove(k)) expanded.add(k);
                            }),
                            child: Icon(
                              expanded.contains('nest:${e.path}')
                                  ? Icons.expand_more
                                  : Icons.chevron_right,
                              size: 16,
                            ),
                          )
                        else
                          const SizedBox(width: 16),
                        Icon(
                          e is Directory
                              ? Icons.folder
                              : Icons.description_outlined,
                          size: 17,
                          color: e is Directory
                              ? const Color(0xffdcb67a)
                              : fileColor(e.path),
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            base(e.path),
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, color: ink),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
              if (e is Directory) {
                final content = row;
                row = DragTarget<String>(
                  onWillAcceptWithDetails: (d) => d.data != e.path,
                  onAcceptWithDetails: (d) =>
                      transferEntries([d.data], e, move: true),
                  builder: (_, incoming, _) => incoming.isEmpty
                      ? content
                      : DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border.all(color: accent),
                          ),
                          child: content,
                        ),
                );
              }
              return Draggable<String>(
                data: e.path,
                feedback: Material(
                  color: panel,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(base(e.path)),
                  ),
                ),
                child: row,
              );
            },
          ),
          if (e is Directory && expanded.contains(e.path))
            tree(e, depth + 1, workspacePath),
          if (expanded.contains('nest:${e.path}'))
            for (final child in nestedFiles(e))
              InkWell(
                onTap: () => openFile(child),
                child: Padding(
                  padding: EdgeInsets.only(
                    left: 35.0 + depth * 15,
                    top: 5,
                    bottom: 5,
                  ),
                  child: Text(
                    base(child.path),
                    style: TextStyle(color: muted, fontSize: 12),
                  ),
                ),
              ),
        ],
      ],
    );
  }

  Widget sidebar() => section == 'Source Control'
      ? SizedBox(
          width: sidebarWidth,
          child: GitPanel(
            directory: root?.path,
            panel: panel,
            ink: ink,
            muted: muted,
            onChanged: () {
              if (mounted) setState(() => revision++);
            },
          ),
        )
      : Container(
          width: sidebarWidth,
          color: panel,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        section.toUpperCase(),
                        style: TextStyle(
                          color: muted,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.4,
                          fontSize: 11,
                        ),
                      ),
                    ),
                    if (section == 'Explorer') ...[
                      icon(
                        Icons.folder_open_outlined,
                        'Open folder',
                        () => openProject(),
                      ),
                      icon(
                        Icons.create_new_folder_outlined,
                        'New folder at project root',
                        () => createEntry(true),
                      ),
                      icon(
                        Icons.note_add_outlined,
                        'New file at project root',
                        () => createEntry(false),
                      ),
                    ],
                  ],
                ),
              ),
              if (section == 'Search') ...[
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: TextField(
                    decoration: const InputDecoration(
                      hintText: 'Search project',
                      prefixIcon: Icon(Icons.search),
                    ),
                    onSubmitted: search,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: DropdownButton<String>(
                    isExpanded: true,
                    value: searchMode,
                    items: const [
                      DropdownMenuItem(
                        value: 'text',
                        child: Text('Files and text'),
                      ),
                      DropdownMenuItem(
                        value: 'symbols',
                        child: Text('Symbols'),
                      ),
                      DropdownMenuItem(
                        value: 'fulltext',
                        child: Text('Full-text phrase'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => searchMode = v);
                    },
                  ),
                ),
                Material(
                  color: panel,
                  child: CheckboxListTile(
                    value: searchAll,
                    dense: true,
                    title: const Text('All recent projects'),
                    onChanged: (v) => setState(() => searchAll = v ?? false),
                  ),
                ),
                Expanded(
                  child: ListView(
                    children: [
                      for (final f in results)
                        Material(
                          color: panel,
                          child: ListTile(
                            title: Text(base(f.path)),
                            subtitle: Text(
                              f.path,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => navigateToLocation(
                              f.uri.toString(),
                              (searchLines[f.path] ?? 1) - 1,
                              0,
                            ),
                            trailing: IconButton(
                              tooltip: 'Include in AI context',
                              icon: Icon(
                                contextFiles.contains(f.path)
                                    ? Icons.check_box
                                    : Icons.check_box_outline_blank,
                              ),
                              onPressed: () => setState(() {
                                if (!contextFiles.remove(f.path)) {
                                  contextFiles.add(f.path);
                                }
                              }),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ] else if (root == null)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Open a local workspace to get started.',
                        style: TextStyle(color: muted),
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: () => openProject(),
                        child: const Text('Open folder'),
                      ),
                      TextButton(
                        onPressed: () => openProject(create: true),
                        child: const Text('Create project'),
                      ),
                      for (final p in recent)
                        TextButton(
                          onPressed: () => openProject(selectedPath: p),
                          child: Text(p, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                  ),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 8, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'WORKSPACE',
                          style: TextStyle(
                            color: muted,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      icon(
                        Icons.add,
                        'Add folder to workspace',
                        addWorkspaceFolder,
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: TextField(
                    decoration: const InputDecoration(
                      hintText: 'Filter files',
                      isDense: true,
                    ),
                    onChanged: (v) => setState(() => explorerFilter = v),
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final folder in workspaceRoots) ...[
                          InkWell(
                            onTap: () => setState(() {
                              if (!expanded.remove(folder.path)) {
                                expanded.add(folder.path);
                              }
                            }),
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Text(
                                base(folder.path).toUpperCase(),
                                style: TextStyle(
                                  color: ink,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ),
                          if (expanded.contains(folder.path)) tree(folder, 0),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        );

  Widget dividerDrag(bool left) => MouseRegion(
    cursor: SystemMouseCursors.resizeColumn,
    child: GestureDetector(
      onHorizontalDragUpdate: (d) => setState(() {
        if (left) {
          sidebarWidth = (sidebarWidth + d.delta.dx).clamp(170, 380);
        } else {
          assistantWidth = (assistantWidth - d.delta.dx).clamp(220, 480);
        }
      }),
      child: Container(width: 5, color: line),
    ),
  );

  Widget editor() => Expanded(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: editorGroup(0)),
        if (splitEditor) ...[
          Container(width: 2, color: line),
          Expanded(child: editorGroup(1)),
        ],
      ],
    ),
  );

  List<FileSystemEntity> breadcrumbItems(File file) {
    final items = <FileSystemEntity>[file];
    var parent = file.parent;
    while (true) {
      items.insert(0, parent);
      if (parent.path == parent.parent.path ||
          workspaceRoots.any((d) => d.path == parent.path)) {
        break;
      }
      parent = parent.parent;
    }
    return items;
  }

  void revealDirectory(Directory directory) {
    setState(() {
      section = 'Explorer';
      sidebarVisible = true;
      var parent = directory;
      while (true) {
        expanded.add(parent.path);
        if (parent.path == parent.parent.path ||
            workspaceRoots.any((d) => d.path == parent.path)) {
          break;
        }
        parent = parent.parent;
      }
    });
  }

  Widget editorGroup(int group) {
    final tab = groupActive[group];
    return GestureDetector(
      onTap: () {
        if (focusedGroup != group && tab != null) {
          setState(() => selectTab(tab, group));
          scheduleSession();
        }
      },
      child: Container(
        color: bg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 40,
              color: panel,
              child: Row(
                children: [
                  Expanded(
                    child: ReorderableListView(
                      scrollDirection: Axis.horizontal,
                      buildDefaultDragHandles: false,
                      onReorderItem: (oldIndex, newIndex) {
                        setState(() {
                          final item = groups[group].removeAt(oldIndex);
                          groups[group].insert(newIndex, item);
                        });
                        scheduleSession();
                      },
                      children: [
                        for (var i = 0; i < groups[group].length; i++)
                          ReorderableDragStartListener(
                            key: ValueKey(
                              'group-$group-${groups[group][i].file.path}',
                            ),
                            index: i,
                            child: Container(
                              decoration: BoxDecoration(
                                color: groups[group][i] == tab ? bg : panel,
                                border: Border(
                                  top: BorderSide(
                                    color: groups[group][i] == tab
                                        ? accent
                                        : line,
                                    width: 2,
                                  ),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  TextButton(
                                    onPressed: () {
                                      setState(
                                        () =>
                                            selectTab(groups[group][i], group),
                                      );
                                      scheduleSession();
                                    },
                                    child: Text(
                                      '${pinned.contains(groups[group][i].file.path) ? '◆ ' : ''}${groups[group][i].name}${groups[group][i].dirty ? ' •' : ''}',
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Pin or unpin tab',
                                    iconSize: 15,
                                    icon: Icon(
                                      pinned.contains(
                                            groups[group][i].file.path,
                                          )
                                          ? Icons.push_pin
                                          : Icons.push_pin_outlined,
                                    ),
                                    onPressed: () {
                                      final path = groups[group][i].file.path;
                                      setState(() {
                                        if (!pinned.remove(path)) {
                                          pinned.add(path);
                                        }
                                      });
                                      scheduleSession();
                                    },
                                  ),
                                  IconButton(
                                    tooltip: 'Close tab',
                                    iconSize: 15,
                                    icon: const Icon(Icons.close),
                                    onPressed: () => closeTab(
                                      groups[group][i],
                                      group: group,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: splitEditor
                        ? 'Close split editor'
                        : 'Split editor right',
                    onPressed: toggleSplit,
                    icon: const Icon(Icons.vertical_split_outlined, size: 18),
                  ),
                ],
              ),
            ),
            if (tab != null)
              Container(
                height: 29,
                color: bg,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final part in breadcrumbItems(tab.file)) ...[
                        TextButton(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            minimumSize: Size.zero,
                          ),
                          onPressed: () => part is Directory
                              ? revealDirectory(part)
                              : revealFile(tab.file),
                          child: Text(
                            base(part.path),
                            style: TextStyle(fontSize: 11, color: muted),
                          ),
                        ),
                        if (part is Directory)
                          Text('›', style: TextStyle(color: muted)),
                      ],
                    ],
                  ),
                ),
              ),
            Expanded(
              child: tab == null
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.code_rounded, size: 46, color: accent),
                          const SizedBox(height: 12),
                          Text(
                            root == null ? 'Desktop IDE' : 'Editor',
                            style: TextStyle(fontSize: 24, color: ink),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            root == null
                                ? 'Open a folder to start editing'
                                : 'Select a file in Explorer',
                            style: TextStyle(color: muted),
                          ),
                          const SizedBox(height: 14),
                          FilledButton(
                            onPressed: root == null
                                ? () => openProject()
                                : quickOpen,
                            child: Text(
                              root == null
                                  ? 'Open folder'
                                  : 'Open file  ·  Ctrl+P',
                            ),
                          ),
                        ],
                      ),
                    )
                  : MonacoEditor(
                      key: ValueKey('group-$group-${tab.file.path}'),
                      controller: tab.controller,
                      path: tab.file.path,
                      dark: dark,
                      themePreset: themePreset,
                      fontSize: fontSize,
                      breakpoints: Set<int>.of(
                        breakpoints[tab.file.path] ?? const {},
                      ),
                      aiEnabled: inlineAI,
                      languageEnabled:
                          languageSession?.language ==
                          LanguageSession.languageFor(tab.file.path),
                      diagnostics:
                          problems[tab.file.uri.toString()] ?? const [],
                      onLanguageRequest: (method, position) =>
                          languageRequest(method, position, tab),
                      onSave: () => saveTab(tab),
                      onQuickOpen: quickOpen,
                      onCommand: (command) {
                        if (command == 'palette') commandPalette();
                        if (command == 'line') goToLine();
                        if (command == 'split') toggleSplit();
                        if (command == 'terminal') toggleTerminal();
                        if (command == 'definition') goToSymbol(false);
                        if (command == 'references') goToSymbol(true);
                      },
                      onFocus: () {
                        if (focusedGroup != group) {
                          setState(() => selectTab(tab, group));
                        }
                      },
                      onBreakpoint: (n) => setState(() {
                        final points = breakpoints.putIfAbsent(
                          tab.file.path,
                          () => <int>{},
                        );
                        if (!points.remove(n)) points.add(n);
                      }),
                      fallback: TextField(
                        controller: tab.controller,
                        scrollController: tab.scroll,
                        expands: true,
                        maxLines: null,
                        minLines: null,
                        style: TextStyle(
                          fontFamily: 'Consolas',
                          fontSize: fontSize,
                          color: ink,
                        ),
                        decoration: const InputDecoration(
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.all(12),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  void revealFile(File file) {
    setState(() {
      section = 'Explorer';
      sidebarVisible = true;
      selectedEntries
        ..clear()
        ..add(file.path);
      var parent = file.parent;
      while (parent.path != parent.parent.path) {
        expanded.add(parent.path);
        if (workspaceRoots.any((d) => d.path == parent.path)) break;
        parent = parent.parent;
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = treeKeys.entries
          .where(
            (e) =>
                e.key.endsWith('|${file.path}') &&
                e.value.currentContext != null,
          )
          .firstOrNull
          ?.value
          .currentContext;
      if (context != null) Scrollable.ensureVisible(context, alignment: 0.5);
    });
  }

  void newConversation() {
    if (messages.isEmpty || busy) return;
    setState(() {
      conversationHistory.insert(
        0,
        messages.map((m) => Map<String, String>.from(m)).toList(),
      );
      if (conversationHistory.length > 30) conversationHistory.removeLast();
      messages.clear();
    });
    persist();
  }

  Future<void> showConversations() async {
    final index = await showDialog<int>(
      context: navigator.currentContext!,
      builder: (ctx) => SimpleDialog(
        title: const Text('Conversation history'),
        children: [
          if (conversationHistory.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('No saved conversations'),
            ),
          for (var i = 0; i < conversationHistory.length; i++)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, i),
              child: Text(
                conversationHistory[i].firstWhere(
                      (m) => m['role'] == 'user',
                      orElse: () => {'content': 'Conversation'},
                    )['content'] ??
                    'Conversation',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
      ),
    );
    if (index == null || !mounted || busy) return;
    setState(() {
      final selected = conversationHistory.removeAt(index);
      if (messages.isNotEmpty) {
        conversationHistory.insert(
          0,
          messages.map((m) => Map<String, String>.from(m)).toList(),
        );
      }
      messages
        ..clear()
        ..addAll(selected);
    });
    persist();
  }

  Widget assistant() => Container(
    width: assistantWidth,
    color: panel,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
          child: Row(
            children: [
              Icon(Icons.auto_awesome, size: 18, color: accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'AI Assistant',
                  style: TextStyle(color: ink, fontWeight: FontWeight.w600),
                ),
              ),
              icon(Icons.edit_note, 'Propose AI edit', proposeEdit),
              icon(Icons.history, 'Conversation history', showConversations),
              icon(
                Icons.add_comment_outlined,
                'New conversation',
                newConversation,
              ),
              icon(
                Icons.close,
                'Hide assistant',
                () => setState(() => showAssistant = false),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: line),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            '$provider · ${model.text}',
            style: TextStyle(color: muted, fontSize: 12),
          ),
        ),
        Expanded(
          child: ListView(
            children: [
              if (messages.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'Ask a programming question. Include the active file when you want project context shared with your local model.',
                    style: TextStyle(color: muted, height: 1.5),
                  ),
                ),
              for (final m in messages)
                Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        m['role'] == 'user' ? 'You' : 'Assistant',
                        style: TextStyle(
                          color: accent,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 5),
                      SelectableText(
                        m['content']!,
                        style: TextStyle(color: ink, height: 1.4),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (contextFiles.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              '${contextFiles.length} selected files (up to 8 shared)',
              style: TextStyle(color: muted, fontSize: 12),
            ),
          ),
        Material(
          color: panel,
          child: CheckboxListTile(
            title: const Text(
              'Include relevant project files',
              style: TextStyle(fontSize: 12),
            ),
            value: projectContext,
            dense: true,
            onChanged: (v) {
              setState(() => projectContext = v ?? false);
              scheduleSession();
            },
          ),
        ),
        Material(
          color: panel,
          child: CheckboxListTile(
            title: const Text(
              'Include active file',
              style: TextStyle(fontSize: 12),
            ),
            value: shareFile,
            onChanged: (v) => setState(() => shareFile = v ?? false),
            dense: true,
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            controller: prompt,
            minLines: 2,
            maxLines: 5,
            decoration: InputDecoration(
              hintText: 'Ask a question…',
              suffixIcon: IconButton(
                onPressed: busy ? null : send,
                icon: const Icon(Icons.send_rounded),
              ),
            ),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final compactHeader = MediaQuery.sizeOf(context).width < 1180;
    final theme = ThemeData(
      brightness: dark ? Brightness.dark : Brightness.light,
      colorScheme: ColorScheme.fromSeed(
        seedColor: accent,
        brightness: dark ? Brightness.dark : Brightness.light,
      ),
      scaffoldBackgroundColor: bg,
      useMaterial3: true,
    );
    return MaterialApp(
      navigatorKey: navigator,
      debugShowCheckedModeBanner: false,
      theme: theme,
      home: Builder(
        builder: (context) => CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.keyS, control: true): save,
            const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
                findReplace(false),
            const SingleActivator(LogicalKeyboardKey.keyH, control: true): () =>
                findReplace(true),
            const SingleActivator(LogicalKeyboardKey.keyO, control: true): () =>
                openProject(),
            const SingleActivator(LogicalKeyboardKey.keyP, control: true):
                quickOpen,
            const SingleActivator(
              LogicalKeyboardKey.keyP,
              control: true,
              shift: true,
            ): commandPalette,
            const SingleActivator(LogicalKeyboardKey.keyG, control: true):
                goToLine,
            const SingleActivator(LogicalKeyboardKey.f12): () =>
                goToSymbol(false),
            const SingleActivator(LogicalKeyboardKey.f12, shift: true): () =>
                goToSymbol(true),
            const SingleActivator(LogicalKeyboardKey.backquote, control: true):
                toggleTerminal,
          },
          child: Focus(
            autofocus: true,
            child: Scaffold(
              body: Column(
                children: [
                  Container(
                    height: 66,
                    decoration: BoxDecoration(
                      color: panel,
                      border: Border(bottom: BorderSide(color: line)),
                    ),
                    child: Row(
                      children: [
                        const SizedBox(width: 18),
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: .14),
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: const Icon(
                            Icons.flare_rounded,
                            color: accent,
                            size: 21,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'LUMEN',
                              style: TextStyle(
                                color: ink,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.4,
                                fontSize: 12,
                              ),
                            ),
                            Text(
                              'STUDIO',
                              style: TextStyle(
                                color: muted,
                                letterSpacing: 1.1,
                                fontSize: 9,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(width: 18),
                        PopupMenuButton<String>(
                          tooltip: 'Folder menu',
                          onSelected: (v) {
                            if (v == 'open') openProject();
                            if (v == 'create') openProject(create: true);
                            if (v == 'add') addWorkspaceFolder();
                            if (v == 'close') {
                              closeAll().then((ok) {
                                if (ok && mounted) {
                                  setState(() {
                                    root = null;
                                    workspaceRoots.clear();
                                    selectedEntries.clear();
                                  });
                                  scheduleSession();
                                }
                              });
                            }
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                              value: 'open',
                              child: Text('Open folder'),
                            ),
                            PopupMenuItem(
                              value: 'add',
                              child: Text('Add folder to workspace'),
                            ),
                            PopupMenuItem(
                              value: 'create',
                              child: Text('Create project'),
                            ),
                            PopupMenuItem(
                              value: 'close',
                              child: Text('Close project'),
                            ),
                          ],
                          child: Text(
                            ' Project ▾ ',
                            style: TextStyle(color: muted),
                          ),
                        ),
                        if (!compactHeader)
                          PopupMenuButton<String>(
                            tooltip: 'Edit menu',
                            onSelected: (v) {
                              if (v == 'find') findReplace(false);
                              if (v == 'replace') findReplace(true);
                              if (v == 'copy') copyEntries(selectedEntries);
                              if (v == 'cut') {
                                copyEntries(selectedEntries, cut: true);
                              }
                              if (v == 'paste') pasteEntries();
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(value: 'find', child: Text('Find')),
                              PopupMenuItem(
                                value: 'replace',
                                child: Text('Replace'),
                              ),
                              PopupMenuDivider(),
                              PopupMenuItem(
                                value: 'copy',
                                child: Text('Copy selected Explorer items'),
                              ),
                              PopupMenuItem(
                                value: 'cut',
                                child: Text('Cut selected Explorer items'),
                              ),
                              PopupMenuItem(
                                value: 'paste',
                                child: Text('Paste into folder'),
                              ),
                            ],
                            child: Text(
                              ' Edit ',
                              style: TextStyle(color: muted),
                            ),
                          ),
                        if (!compactHeader)
                          PopupMenuButton<String>(
                            tooltip: 'View menu',
                            onSelected: (v) {
                              if (v == 'palette') commandPalette();
                              if (v == 'sidebar') {
                                setState(
                                  () => sidebarVisible = !sidebarVisible,
                                );
                              }
                              if (v == 'split') toggleSplit();
                              if (v == 'terminal') toggleTerminal();
                              if (v == 'line') goToLine();
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(
                                value: 'palette',
                                child: Text('Command palette'),
                              ),
                              PopupMenuItem(
                                value: 'sidebar',
                                child: Text('Toggle sidebar'),
                              ),
                              PopupMenuItem(
                                value: 'split',
                                child: Text('Split editor'),
                              ),
                              PopupMenuItem(
                                value: 'terminal',
                                child: Text('Toggle terminal'),
                              ),
                              PopupMenuItem(
                                value: 'line',
                                child: Text('Go to line'),
                              ),
                            ],
                            child: Text(
                              ' View ',
                              style: TextStyle(color: muted),
                            ),
                          ),
                        if (!compactHeader)
                          PopupMenuButton<bool>(
                            tooltip: 'Developer tools',
                            onSelected: developerTools,
                            itemBuilder: (_) => const [
                              PopupMenuItem(
                                value: false,
                                child: Text('Language services'),
                              ),
                              PopupMenuItem(
                                value: true,
                                child: Text('Debug session'),
                              ),
                            ],
                            child: Text(
                              ' Tools ',
                              style: TextStyle(color: muted),
                            ),
                          ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 2,
                          child: Tooltip(
                            message: 'Open command palette (Ctrl+Shift+P)',
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: commandPalette,
                              child: Container(
                                height: 38,
                                padding: EdgeInsets.symmetric(
                                  horizontal: compactHeader ? 6 : 13,
                                ),
                                decoration: BoxDecoration(
                                  color: bg,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: line),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.search_rounded,
                                      size: 17,
                                      color: muted,
                                    ),
                                    SizedBox(width: compactHeader ? 5 : 9),
                                    Expanded(
                                      child: Text(
                                        root?.uri.pathSegments
                                                .where((s) => s.isNotEmpty)
                                                .lastOrNull ??
                                            'Find a command or file',
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: root == null ? muted : ink,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                    if (!compactHeader)
                                      Text(
                                        'Ctrl ⇧ P',
                                        style: TextStyle(
                                          color: muted,
                                          fontSize: 10,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        if (!compactHeader)
                          for (final item in [
                            ('Explorer', Icons.folder_open_outlined),
                            ('Search', Icons.search_rounded),
                            ('Source Control', Icons.account_tree_outlined),
                          ])
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 2,
                              ),
                              child: TextButton.icon(
                                onPressed: () =>
                                    setState(() => section = item.$1),
                                icon: Icon(
                                  item.$2,
                                  size: 16,
                                  color: section == item.$1 ? accent : muted,
                                ),
                                label: Text(
                                  item.$1 == 'Source Control' ? 'Git' : item.$1,
                                  style: TextStyle(
                                    color: section == item.$1 ? ink : muted,
                                    fontSize: 12,
                                  ),
                                ),
                                style: TextButton.styleFrom(
                                  backgroundColor: section == item.$1
                                      ? accent.withValues(alpha: .10)
                                      : Colors.transparent,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 9,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                              ),
                            ),
                        if (compactHeader)
                          PopupMenuButton<String>(
                            tooltip: 'Workspace views',
                            initialValue: section,
                            onSelected: (value) =>
                                setState(() => section = value),
                            itemBuilder: (_) => const [
                              PopupMenuItem(
                                value: 'Explorer',
                                child: Text('Explorer'),
                              ),
                              PopupMenuItem(
                                value: 'Search',
                                child: Text('Search'),
                              ),
                              PopupMenuItem(
                                value: 'Source Control',
                                child: Text('Git'),
                              ),
                            ],
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 10,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    section == 'Explorer'
                                        ? Icons.folder_open_outlined
                                        : section == 'Search'
                                        ? Icons.search_rounded
                                        : Icons.account_tree_outlined,
                                    size: 17,
                                    color: accent,
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    section == 'Source Control'
                                        ? 'Git'
                                        : section,
                                    style: TextStyle(color: ink, fontSize: 11),
                                  ),
                                  Icon(
                                    Icons.arrow_drop_down,
                                    size: 17,
                                    color: muted,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        const Spacer(),
                        FilledButton.icon(
                          onPressed: flutterTools,
                          icon: const Icon(Icons.play_arrow_rounded, size: 17),
                          label: const Text('Run'),
                          style: FilledButton.styleFrom(
                            backgroundColor: accent,
                            foregroundColor: const Color(0xff21170f),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 13,
                              vertical: 10,
                            ),
                          ),
                        ),
                        const SizedBox(width: 9),
                        if (!compactHeader)
                          icon(Icons.save_outlined, 'Save (Ctrl+S)', save),
                        if (!compactHeader)
                          icon(
                            Icons.view_sidebar_outlined,
                            'Toggle output',
                            () => setState(() => showBottom = !showBottom),
                          ),
                        icon(
                          Icons.auto_awesome,
                          'Toggle assistant',
                          () => setState(() => showAssistant = !showAssistant),
                        ),
                        icon(Icons.settings_outlined, 'Settings', settings),
                        const SizedBox(width: 8),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (sidebarVisible) ...[
                          Focus(
                            focusNode: explorerFocus,
                            onKeyEvent: (_, event) {
                              if (event is! KeyDownEvent ||
                                  !HardwareKeyboard.instance.isControlPressed ||
                                  section != 'Explorer') {
                                return KeyEventResult.ignored;
                              }
                              if (event.logicalKey == LogicalKeyboardKey.keyC &&
                                  selectedEntries.isNotEmpty) {
                                copyEntries(selectedEntries);
                                return KeyEventResult.handled;
                              }
                              if (event.logicalKey == LogicalKeyboardKey.keyX &&
                                  selectedEntries.isNotEmpty) {
                                copyEntries(selectedEntries, cut: true);
                                return KeyEventResult.handled;
                              }
                              if (event.logicalKey == LogicalKeyboardKey.keyV) {
                                pasteEntries();
                                return KeyEventResult.handled;
                              }
                              return KeyEventResult.ignored;
                            },
                            child: sidebar(),
                          ),
                          dividerDrag(true),
                        ],
                        editor(),
                        if (showAssistant) ...[dividerDrag(false), assistant()],
                      ],
                    ),
                  ),
                  if (showProblems) problemsPanel(),
                  if (showBottom)
                    MouseRegion(
                      cursor: SystemMouseCursors.resizeRow,
                      child: GestureDetector(
                        onVerticalDragUpdate: (d) => setState(() {
                          panelHeight = (panelHeight - d.delta.dy).clamp(
                            120,
                            500,
                          );
                        }),
                        onVerticalDragEnd: (_) => scheduleSession(),
                        child: Container(height: 5, color: line),
                      ),
                    ),
                  Offstage(
                    offstage: !showBottom,
                    child: TerminalPanel(
                      directory: root?.path,
                      panel: panel,
                      ink: ink,
                      muted: muted,
                      output: output,
                      request: terminalRequest,
                      height: panelHeight,
                      onHide: () => setState(() => showBottom = false),
                    ),
                  ),
                  Container(
                    height: 26,
                    color: const Color(0xff284a80),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.circle,
                          size: 8,
                          color: Color(0xff8de2a6),
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            root?.path ?? 'No project open',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                            ),
                          ),
                        ),
                        Text(
                          active?.name ?? 'Ready',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class EditorTab {
  File file;
  final CodeController controller;
  final ScrollController scroll = ScrollController();
  String saved;
  final snapshots = <String>[];
  void record() {
    if (snapshots.isEmpty || snapshots.last != controller.text) {
      snapshots.add(controller.text);
      if (snapshots.length > 50) snapshots.removeAt(0);
    }
  }

  EditorTab(this.file, String text, bool dark)
    : saved = text,
      controller = CodeController(text: text, dark: dark) {
    snapshots.add(text);
  }
  String get name => file.uri.pathSegments.last;
  bool get dirty => saved != controller.text;
}

class CodeController extends TextEditingController {
  bool dark;
  CodeController({required super.text, required this.dark});
  static final tokens = RegExp(
    r'''(//[^\n]*|#[^\n]*|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|\b(?:class|import|from|return|if|else|for|while|const|final|var|let|function|async|await|def|public|private|void|int|String|new|true|false|null|export|try|catch)\b|\b\d+(?:\.\d+)?\b)''',
  );
  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final spans = <TextSpan>[];
    var pos = 0;
    for (final m in tokens.allMatches(text)) {
      if (m.start > pos) {
        spans.add(TextSpan(text: text.substring(pos, m.start)));
      }
      final token = m[0]!;
      final color = token.startsWith('//') || token.startsWith('#')
          ? const Color(0xff82958a)
          : token.startsWith('"') || token.startsWith("'")
          ? (dark ? const Color(0xffa9d99a) : const Color(0xff28713b))
          : (dark ? const Color(0xffc6a4ff) : const Color(0xff6942a3));
      spans.add(
        TextSpan(
          text: token,
          style: TextStyle(color: color),
        ),
      );
      pos = m.end;
    }
    if (pos < text.length) spans.add(TextSpan(text: text.substring(pos)));
    return TextSpan(style: style, children: spans);
  }
}

class LineNumbers extends CustomPainter {
  final int count;
  final double size;
  final Color color;
  final ScrollController scroll;
  final Set<int> breakpoints;
  LineNumbers(this.count, this.size, this.color, this.scroll, this.breakpoints)
    : super(repaint: scroll);
  @override
  void paint(Canvas canvas, Size dimensions) {
    final offset = scroll.hasClients ? scroll.offset : 0.0;
    final height = size * 1.5;
    final first = (offset / height).floor().clamp(0, count);
    for (var i = first; i < count; i++) {
      final y = 8 + i * height - offset;
      if (breakpoints.contains(i + 1)) {
        canvas.drawCircle(
          Offset(5, y + height / 2),
          4,
          Paint()..color = Colors.redAccent,
        );
      }
      if (y > dimensions.height) break;
      final text = TextPainter(
        text: TextSpan(
          text: '${i + 1}',
          style: TextStyle(
            fontFamily: 'Consolas',
            fontSize: size,
            color: color,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(
        canvas,
        Offset(
          dimensions.width - text.width - 7,
          y + (height - text.height) / 2,
        ),
      );
      text.dispose();
    }
  }

  @override
  bool shouldRepaint(covariant LineNumbers oldDelegate) =>
      count != oldDelegate.count ||
      breakpoints != oldDelegate.breakpoints ||
      size != oldDelegate.size ||
      color != oldDelegate.color ||
      scroll != oldDelegate.scroll;
}

class TerminalSession {
  final Process process;
  final String directory;
  final lines = <String>[];
  final bool raw;
  final emulator = Terminal(
    maxLines: 5000,
    platform: TerminalTargetPlatform.windows,
  );
  int? exitCode;
  TerminalSession(this.process, this.directory, {this.raw = false}) {
    emulator.onOutput = (text) => packet(0, text);
    emulator.onResize = (width, height, _, _) => packet(1, '$width;$height');
  }
  void packet(int type, String text) {
    if (exitCode != null) return;
    final bytes = utf8.encode(text);
    final header = ByteData(5)
      ..setUint8(0, type)
      ..setUint32(1, bytes.length, Endian.little);
    process.stdin.add(header.buffer.asUint8List());
    process.stdin.add(bytes);
  }
}

class TerminalPanel extends StatefulWidget {
  final String? directory;
  final Color panel, ink, muted;
  final List<String> output;
  final VoidCallback onHide;
  final int request;
  final double height;
  const TerminalPanel({
    super.key,
    required this.directory,
    required this.panel,
    required this.ink,
    required this.muted,
    required this.output,
    required this.onHide,
    this.request = 0,
    this.height = 210,
  });
  @override
  State<TerminalPanel> createState() => _TerminalPanelState();
}

class _TerminalPanelState extends State<TerminalPanel> {
  final sessions = <TerminalSession>[];
  final command = TextEditingController();
  int selected = -1;
  bool terminal = false;
  bool split = false;
  final history = <String>[];
  int historyIndex = 0;

  @override
  void didUpdateWidget(covariant TerminalPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.request != oldWidget.request) terminal = true;
  }

  Future<void> start() async {
    if (widget.directory == null) return;
    var folder = widget.directory!;
    var shell = Platform.isWindows ? 'PowerShell' : 'Shell';
    final path = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Text('New terminal session'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: folder,
                onChanged: (v) => folder = v,
                decoration: const InputDecoration(
                  labelText: 'Working directory',
                ),
              ),
              if (Platform.isWindows)
                DropdownButton<String>(
                  value: shell,
                  items: const [
                    DropdownMenuItem(
                      value: 'PowerShell',
                      child: Text('PowerShell'),
                    ),
                    DropdownMenuItem(
                      value: 'CMD',
                      child: Text('Command Prompt'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) update(() => shell = v);
                  },
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, folder),
              child: const Text('Start'),
            ),
          ],
        ),
      ),
    );
    if (path == null || !mounted) return;
    try {
      final host = File.fromUri(
        File(Platform.resolvedExecutable).parent.uri
            .resolve('ide_terminal_host.exe'),
      );
      final raw = Platform.isWindows && await host.exists();
      final process = raw
          ? await Process.start(host.path, [
              shell == 'PowerShell' ? 'powershell.exe -NoLogo' : 'cmd.exe',
            ], workingDirectory: path)
          : await Process.start(
              Platform.isWindows
                  ? (shell == 'PowerShell' ? 'powershell.exe' : 'cmd.exe')
                  : '/bin/sh',
              Platform.isWindows
                  ? (shell == 'PowerShell'
                        ? ['-NoLogo', '-NoExit', '-Command', '-']
                        : ['/Q'])
                  : [],
              workingDirectory: path,
            );
      if (!mounted) {
        process.kill();
        return;
      }
      final session = TerminalSession(process, path, raw: raw);
      setState(() {
        sessions.add(session);
        selected = sessions.length - 1;
        terminal = true;
      });
      void add(String text) {
        if (mounted) {
          setState(() {
            session.lines.add(text);
            if (session.lines.length > 2000) session.lines.removeAt(0);
            if (raw) {
              session.emulator.write(text);
            }
          });
        }
      }

      process.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .listen(add);
      process.stderr.transform(systemEncoding.decoder).listen(add);
      final code = await process.exitCode;
      if (mounted) setState(() => session.exitCode = code);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Could not start terminal: $e')));
      }
    }
  }

  void submit() {
    if (selected < 0 || command.text.trim().isEmpty) return;
    final session = sessions[selected];
    if (session.exitCode != null) return;
    final text = command.text;
    try {
      session.process.stdin.writeln(text);
      history.add(text);
      historyIndex = history.length;
      setState(() {
        session.lines.add('\n> $text\n');
        command.clear();
      });
    } catch (e) {
      setState(() => session.lines.add('\n$e\n'));
    }
  }

  Widget sessionView(TerminalSession s) {
    if (s.raw) {
      return InteractiveTerminalView(key: ObjectKey(s), terminal: s.emulator);
    }
    return SingleChildScrollView(
      reverse: true,
      padding: const EdgeInsets.all(8),
      child: SelectableText(
        s.lines.join(),
        style: TextStyle(
          fontFamily: 'Consolas',
          fontSize: 12,
          color: widget.ink,
        ),
      ),
    );
  }

  void close() {
    if (selected < 0) return;
    sessions[selected].process.kill();
    setState(() {
      sessions.removeAt(selected);
      selected = sessions.isEmpty ? -1 : 0;
    });
  }

  @override
  void dispose() {
    for (final session in sessions) {
      session.process.kill();
    }
    command.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = selected >= 0 ? sessions[selected] : null;
    return Container(
      height: widget.height,
      color: widget.panel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: () => setState(() => terminal = false),
                  child: Text(
                    'Output',
                    style: TextStyle(
                      color: terminal ? widget.muted : widget.ink,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() => terminal = true),
                  child: Text(
                    'Terminal',
                    style: TextStyle(
                      color: terminal ? widget.ink : widget.muted,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (terminal && sessions.isNotEmpty)
                  DropdownButton<int>(
                    value: selected,
                    items: [
                      for (var i = 0; i < sessions.length; i++)
                        DropdownMenuItem(
                          value: i,
                          child: Text('Session ${i + 1}'),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => selected = v);
                    },
                  ),
                IconButton(
                  tooltip: 'New terminal',
                  onPressed: widget.directory == null ? null : start,
                  icon: const Icon(Icons.add, size: 18),
                ),
                if (terminal && sessions.length > 1)
                  IconButton(
                    tooltip: 'Split terminal view',
                    onPressed: () => setState(() => split = !split),
                    icon: const Icon(Icons.vertical_split_outlined, size: 18),
                  ),
                if (terminal && session != null)
                  IconButton(
                    tooltip: 'Close session',
                    onPressed: close,
                    icon: const Icon(Icons.delete_outline, size: 18),
                  ),
                IconButton(
                  tooltip: 'Hide panel',
                  onPressed: widget.onHide,
                  icon: const Icon(Icons.close, size: 18),
                ),
              ],
            ),
          ),
          Expanded(
            child: split && terminal && sessions.length > 1
                ? Row(
                    children: [
                      for (final s in [
                        sessions[(selected + sessions.length - 1) %
                            sessions.length],
                        session!,
                      ])
                        Expanded(child: sessionView(s)),
                    ],
                  )
                : terminal && session != null && session.raw
                ? sessionView(session)
                : SingleChildScrollView(
                    reverse: true,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: SelectableText(
                      terminal
                          ? (session == null
                                ? 'Start a terminal session using +.'
                                : '${session.lines.join()}${session.exitCode == null ? '' : '\nExited: ${session.exitCode}'}')
                          : widget.output.join('\n'),
                      style: TextStyle(
                        fontFamily: 'Consolas',
                        fontSize: 12,
                        color: widget.muted,
                      ),
                    ),
                  ),
          ),
          if (terminal &&
              session != null &&
              !session.raw &&
              session.exitCode == null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Focus(
                onKeyEvent: (_, event) {
                  if (event is KeyDownEvent &&
                      (event.logicalKey == LogicalKeyboardKey.arrowUp ||
                          event.logicalKey == LogicalKeyboardKey.arrowDown) &&
                      history.isNotEmpty) {
                    historyIndex =
                        (historyIndex +
                                (event.logicalKey == LogicalKeyboardKey.arrowUp
                                    ? -1
                                    : 1))
                            .clamp(0, history.length);
                    command.text = historyIndex == history.length
                        ? ''
                        : history[historyIndex];
                    command.selection = TextSelection.collapsed(
                      offset: command.text.length,
                    );
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: TextField(
                  controller: command,
                  onSubmitted: (_) => submit(),
                  decoration: InputDecoration(
                    hintText: 'Enter command',
                    isDense: true,
                    suffixIcon: IconButton(
                      onPressed: submit,
                      icon: const Icon(Icons.send, size: 17),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
