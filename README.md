# Lumen Studio

Lumen Studio is a Windows desktop development environment built with Flutter. It brings a code editor, project explorer, terminal, Git tools, language services, debugging tools, and an AI assistant into one application.

## Features

- Open and manage project folders and files.
- Edit code in Monaco, with a Flutter editor available if the embedded editor cannot start.
- Use search, tabs, split editors, file comparisons, and workspace settings.
- Work with Git branches, commits, staging, diffs, push, and pull.
- Open PowerShell or Command Prompt terminal sessions.
- Connect language servers for diagnostics, completion, navigation, rename, and code actions.
- Start debug adapter sessions and inspect variables and call stacks.
- Chat with Ollama, OpenAI, Gemini, or Claude. Review AI suggestions before applying them.
- Save workspace preferences and chat history locally.

See [docs/FEATURE_STATUS.md](docs/FEATURE_STATUS.md) for details on available features and their verification status.

## Requirements

For development on Windows, install:

- Flutter SDK with Windows desktop support
- Visual Studio with the **Desktop development with C++** workload
- Microsoft Edge WebView2 Runtime
- Node.js 24 or newer for the bundled JavaScript engine and language servers

The installer build also needs Inno Setup and a Node.js Windows distribution containing both `node.exe` and its `LICENSE` file.

## Get started

Open a terminal in the project folder. Install the Flutter and language server dependencies:

```powershell
flutter pub get
npm ci --prefix tools/language-servers --ignore-scripts --no-audit --no-fund
```

Run the desktop application:

```powershell
flutter run -d windows
```

If Windows is not listed as a Flutter device, enable Windows desktop support in your Flutter installation and confirm the Visual Studio C++ workload is installed.

## AI providers

Choose a provider and model in the application settings. Ollama needs to be running locally at `http://localhost:11434` with the selected model available.

Cloud providers read their API keys from the environment of the process that starts Lumen Studio:

| Provider | Environment variable |
| --- | --- |
| OpenAI | `OPENAI_API_KEY` |
| Gemini | `GEMINI_API_KEY` |
| Claude | `ANTHROPIC_API_KEY` |

Set the chosen key in your local environment before launching the app. Do not add API keys to source files, settings committed to Git, or this README.

## Checks

Run the Flutter analyzer and test suite:

```powershell
flutter analyze
flutter test
```

Run the Node engine tests:

```powershell
node --test engine/test/*.test.ts
```

## Build a Windows installer

The release script builds the Windows app, stages a Node runtime, and compiles the Inno Setup installer. Pass a Node distribution directory that contains `node.exe` and `LICENSE`:

```powershell
.\installer\build_windows.ps1 -NodeDistribution "C:\path\to\node-distribution"
```

The Inno Setup compiler must be installed and available as `ISCC.exe`. An alternate compiler path can be supplied with `-InnoCompiler`.

## Project layout

```text
assets/                 App and editor assets
docs/                   Feature status and project notes
engine/                 Local Node.js engine and tests
installer/              Windows installer definition and build script
lib/                    Flutter application source
test/                   Flutter tests
tools/language-servers/ Language server dependencies
windows/                Windows runner and native plugin configuration
```

## Local data

Workspace preferences and chat history are stored locally by the Node engine. Use the app's backup and restore controls to manage this data. Local database files and personal settings are excluded by `.gitignore`.

## Current limitations

- Lumen Studio does not support the VS Code extension ecosystem.
- Language features depend on an installed or configured language server.
- Debugging other languages needs a compatible debug adapter and launch configuration.
- AI requests need a running Ollama model or valid provider credentials.
