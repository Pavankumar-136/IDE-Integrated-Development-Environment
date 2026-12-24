# IDE feature status

## Editor and workspace

- Lumen Studio uses a project command field, horizontal workspace navigation, and a copper and ink theme. The header collapses on narrower windows.
- Split side by side editors, pinned and reordered tabs, delayed auto save, restore open tabs and unsaved drafts, breadcrumbs, go to line, file search, command palette, editor find and replace, minimap and code folding.
- Workspace folder filtering, multi select, drag to move, copy, cut, paste, bookmarks, generated file nesting, and bulk rename.
- Compare open files with side by side diffs and view recent in memory editor snapshots. Choose themes, set font size, resize panels, search settings, and configure native keyboard shortcuts.
- Save named workspace profiles, create Windows Flutter projects, and keep project settings and AI conversations between runs.

## Flutter development

- Select from attached Flutter devices, launch an app with a selected entry point, stop it, hot reload or hot restart.
- Run a project test file or folder and view Flutter machine events and pass/fail results in the IDE.
- Dart language service plus bundled TypeScript, HTML, CSS, JSON, YAML, Markdown, and Python language servers. Completion, hover, diagnostics, definition, references, document formatting, rename, code actions, and supported workspace file edits are wired to LSP. Additional servers can be configured.
- Debug sessions use the Debug Adapter Protocol. The debugger shows call stacks, scopes and variables, and provides continue, pause, step, and expression evaluation.
- Git includes branch switching and creation, pull, push, commits, commit graph history, working and staged side by side diffs, individual change hunk selection, and a conflict marker resolver.
- Problems shows the latest diagnostics.

## Terminal and AI

- Multiple PowerShell and CMD sessions, split session display, command history, keyboard input, terminal resizing, scrollback, cursor and alternate screen handling, and an xterm terminal emulator backed by the Windows pseudoconsole.
- AI chat streams replies from configured providers, can collect relevant workspace files as context, and offers inline suggestions when enabled. Multi file proposals can be reviewed and selectively applied. Code explanation, test generation, and saved chat history are included.
- Settings include provider and model selection and a connection test. Cloud providers require their API key in the application process environment. Ollama must be running locally with the selected model installed.

## Packaging and verification

- Windows application icon, version resources, installer configuration, and terminal host packaging are included. The installer itself has not been compiled because Inno Setup is not installed.
- Windows debug build succeeds with the bundled language servers. `dart analyze lib test` reports no issues; all 16 Flutter tests and 14 Node tests pass.
- A live Windows Flutter app launch, hot reload, and hot restart were exercised. A real Dart debug session stopped at entry and a breakpoint, stepped, and inspected a local variable. Real TypeScript, JSON, YAML, and Python language-server requests were checked, including TypeScript rename and references.
- A Git integration test staged a selected hunk in a real repository and resolved a real merge conflict. A persistence test closed and reopened the on-disk workspace database and verified profiles, tabs, splits, pins, and unsaved drafts.

## Dependencies and limits

- Full language support depends on a matching language server. Bundled language servers are installed with the IDE; other languages can be configured separately. Dart debugging was tested with its real adapter; other debug types need their own compatible adapter and launch configuration.
- Ollama was unavailable on the checked machine and no cloud API keys were configured, so provider calls, inline completions, and AI proposals were not live tested. A running local model or cloud provider credentials are needed for that final live check.
- Installer compilation needs Inno Setup and a Node Windows distribution that includes its license file. Inno Setup is not installed, and the system Node installation has no root license file suitable for the current installer script.
- Workspace AI context is a best effort relevance search. Additional server-specific handling may be needed for uncommon LSP code actions.
- The application does not include the VS Code extension ecosystem.
- The Flutter run and test-result UI still need a check against a physical or emulated Flutter device. Windows desktop launch, reload, and restart were verified directly.

