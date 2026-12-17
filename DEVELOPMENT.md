# Development Guide

This document covers how to set up the development environment, understand the codebase, and contribute to Projector Control.

## Prerequisites

- [Flutter SDK](https://docs.flutter.dev/get-started/install) - stable channel (requires Dart SDK `^3.13.0`, bundled with Flutter)
- A desktop target: Windows or macOS

Verify your setup:

```bash
flutter doctor
```

## Getting Started

```bash
# Clone the repository
git clone https://github.com/staspopov/projector-grid.git
cd projector-grid

# Install dependencies
flutter pub get --enforce-lockfile

# Run code generation (required on first clone)
dart run build_runner build

# Run the app in debug mode
flutter run -d windows   # or macos
```

## Project Structure

```
lib/
├── main.dart                        # Window setup + ProviderScope
├── app/app.dart                     # MyApp widget (theme + root screen)
├── core/
│   ├── docs/
│   │   └── osc_reference_html.dart  # Embedded OSC reference HTML
│   ├── services/
│   │   ├── panasonic_protocol_service.dart   # NTCONTROL TCP protocol
│   │   ├── osc_service.dart                  # OSC command mapping
│   │   └── docs_service.dart                 # Writes OSC reference to config dir
│   └── theme/app_theme.dart                  # Material 3 light/dark themes
└── features/workspace/
    ├── domain/
    │   ├── projector_node.dart      # Freezed - 21-field model (telemetry, position, status)
    │   ├── projector_group.dart     # Freezed - group name, color + OSC address
    │   ├── scheduled_task.dart      # Freezed - a timed/recurring action
    │   ├── log_event.dart           # Plain Dart class - event log entry
    │   └── custom_command.dart      # Plain Dart class - user-defined commands
    └── presentation/
        ├── providers/               # Riverpod state (Notifier-based, codegen)
        ├── screens/                 # main_workspace_screen.dart
        └── widgets/                 # widget files
```

## Architecture Overview

### State Management

All state uses Riverpod (`flutter_riverpod` + `riverpod_annotation`). Providers use the `@riverpod` codegen annotation - each provider class extends a generated `_$ClassName` base and has a corresponding `.g.dart` file. **Never edit `.g.dart` files directly.**

Key providers:

| Provider | Responsibility |
|---|---|
| `workspaceProvider` | Projector node list, group assignments, undo/redo stack, polling timers |
| `projectStateProvider` | Current file path, dirty flag, recent projects list |
| `appSettingsProvider` | Theme mode, polling interval, OSC port/enabled |
| `oscProvider` | OSC UDP server/client lifecycle (`keepAlive`) |
| `customCommandsProvider` | User-defined commands with auto-generated OSC slugs |
| `eventLogProvider` | Rolling log of app events, capped at 500 entries (`keepAlive`) |
| `scheduledTasksProvider` | Timed/recurring task list and its internal scheduler `Timer` (`keepAlive`) |

### Data Models

`ProjectorNode`, `ProjectorGroup`, and `ScheduledTask` are Freezed immutable classes. When adding fields to any of them:

1. Edit the `.dart` source file.
2. Regenerate with `dart run build_runner build`.
3. Never touch the generated `.freezed.dart` files.

`CustomCommand` and `LogEvent` are plain Dart classes (no Freezed, no codegen). `CustomCommand` has manual `toJson`/`fromJson`. Extend either directly without running code generation.

### Network Protocols

**NTCONTROL** (`panasonic_protocol_service.dart`): TCP socket per projector. Authentication uses an MD5 hash of a challenge token. Commands are plain-text strings (`PON` = power on, `OSH:1` = shutter close).

**OSC** (`osc_service.dart`): UDP-based. Receives commands on a configurable port and maps OSC addresses to projector actions. Custom commands produce slugs like `/pgrid/custom/dynamic-contrast`. The service also broadcasts projector status outbound (`/pgrid/status/online`, `/pgrid/status/offline`, `/pgrid/status/warning`) to a configurable send IP and port whenever status changes.

### Persistence

Project state is saved as JSON in the platform config directory:

- Windows: `%APPDATA%\ProjectorControl\`
- macOS: `~/Library/Application Support/ProjectorControl/`

## Development Workflow

### Windows x64 validation

CI runs on pull requests targeting `main` and pushes to `main`. Use Flutter 3.47.9 stable
(Dart 3.13.7) and a fresh checkout as shown above. The repository enforces LF for
Dart files because Riverpod hashes can depend on multiline string contents.
Existing checkouts may still use CRLF. Check with `git ls-files --eol '*.dart'`
and use a fresh clone if you see `w/crlf`. Run these steps in PowerShell,
stopping at the first failure:

```powershell
flutter --version
flutter pub get --enforce-lockfile
dart run build_runner build
git diff --exit-code HEAD -- pubspec.lock '*.g.dart' '*.freezed.dart'
git ls-files --others --exclude-standard -- '*.g.dart' '*.freezed.dart' # must print nothing
flutter analyze --no-pub --no-fatal-warnings --no-fatal-infos
flutter test --no-pub
flutter build windows --release --no-pub
(Get-Item build/windows/x64/runner/Release/projector_control.exe).Length # must be positive
git diff --exit-code HEAD -- pubspec.lock
```

### macOS Apple Silicon validation

Pull requests to main (including drafts) build an internal ARM64 disk image.
The job summary identifies both the PR head and the tested merge commit.
Use the Windows validation SDK and dependency, generation, analysis and test
commands above, with `flutter config --enable-macos-arm64-only` before resolving
dependencies and `flutter build macos --release --no-pub` for the build.
The OSC smoke test opts into one ephemeral IPv4 loopback listener. Other
tests keep the offline UDP default.

Download the seven-day test artifact, extract it and run
`shasum -a 256 -c SHA256SUMS.txt` in the extracted folder. Match the DMG hash
to the job summary. The build checks local signing and sandbox entitlements.
Developer ID signing and notarization are outside this workflow.

In a clean test account, use synthetic projects outside the app container,
with no devices or enabled schedules. Check Open, cancellation, Save twice,
Save As and Recent after a full quit. Pin a different file in Preferences
and confirm that startup opens only that path, without a new prompt. Move
the pinned file while the app is closed and verify manual recovery.
Confirm a denied replacement preserves the previous bytes and pending edits.
The channel tests simulate file grants. Only the sandboxed app can validate
the system panels, replacement directory and persistent bookmark access.

### Code Generation

Riverpod and Freezed both require code generation. Run this after any change to files that contain `@riverpod` or `@freezed` annotations:

```bash
dart run build_runner build
```

During active development, use watch mode to regenerate automatically:

```bash
dart run build_runner watch
```

### Linting and Analysis

The project uses `flutter_lints`. After resolving dependencies, run the same analysis as CI:

```bash
flutter analyze --no-pub --no-fatal-warnings --no-fatal-infos
```

Analyzer errors and tool failures block CI. All warnings and infos, including new ones,
remain visible and non-blocking until a separate cleanup enables stricter checks.

### Formatting

Format all Dart files with:

```bash
dart format .
```

### Running Tests

```bash
flutter test
```

Use in-memory drivers or loopback servers on ephemeral ports for network tests.
Keep real project files and projector addresses out of fixtures that initiate
connections. Mock follow-up probes when a test changes a device address.

`test/flutter_test_config.dart` restricts Dart TCP and HTTP to numeric loopback
addresses. A denied attempt fails teardown even if a driver catches the exception.
Use `bindDatagram` from `lib/core/services/datagram_socket.dart` for all application
UDP sockets, including OSC and multicast discovery. Tests simulate unavailable UDP
before binding. Dart IOOverrides cannot intercept direct `RawDatagramSocket.bind`
calls. This protection is local to the test isolate. Review raw sockets, native
code, other isolates and subprocesses separately.

## Desktop build identity

After dependency resolution and code generation, run these commands from the
repository root on the respective host. Use the same checkout for both channels.
The regular build reads its version from pubspec.yaml.

Windows x64 (PowerShell):

~~~powershell
flutter build windows --release --no-pub
flutter build windows --release --no-pub --build-name=1.4.5 --build-number=2 --dart-define=PROJECTOR_GRID_BETA=1.4.5-beta.2
~~~

Each Windows build replaces the previous output. Package or inspect it before
switching channels. CMake reads Flutter's encoded Dart defines to select the
EXE resources. Use the matching Beta number for packaging. Keep these
Windows installer IDs stable across future versions of each channel:

- Projector Control — 83AB4A62-E126-49B8-818A-C9F5FFD4B7E5
- Projector Control Beta — 38D306AB-FCD6-4548-8B4B-85FCF1F2CF78

Start with a separate build directory. Packaging rejects a legacy EXE.
Confirm the macOS bundle identifiers below before distribution. Before
publishing, verify access to corresponding source for the exact build SHA,
including build scripts and license notices.

macOS ARM64 (Bash, with ARM64-only builds enabled as above):

~~~bash
flutter build macos --release --no-pub
PROJECTOR_GRID_BETA=1.4.5-beta.2 bash tool/build_macos_beta.sh
~~~

The wrapper derives both version fields and the Dart define from one label.
It passes the Beta selection only to this Xcode invocation. The embed phase
rejects mismatched names, identifiers, icon sets or Beta versions before signing.
PR validation builds both apps and packages only Projector Control Beta.app for
internal testing.

| Channel | App | macOS bundle ID | Profile directory |
|---|---|---|---|
| Regular | Projector Control | io.github.staspopov.projectorcontrol | ProjectorControl |
| Beta | Projector Control Beta | io.github.staspopov.projectorcontrol.beta | ProjectorControlBeta |

Profiles live under APPDATA on Windows and Library/Application Support in the
sandbox home on macOS. The bundle ID also separates standard UserDefaults and
security-scoped bookmarks. There is no profile migration. Use separate copies
of external project files, since opening the same path shares the same file.

## Publish Beta for Windows x64 and macOS arm64

1. Set `RELEASE_REPOSITORY` to `staspopov/projector-grid-releases` (primary)
   or `bvs0tkin/dl-grid-releases` (testing). Review Unreleased. Dispatch
   **Publish Beta** on **main** with version `1.4.5`, an optional public
   comment and dry run enabled. Leave both confirmation fields blank.
2. Anonymous planning reads the public destination. The highest matching
   tag plus one gives N (1–65535) for both builds. A Stable tag for the
   base version blocks the run. Dry runs reserve nothing.
3. Download the seven-day ProjectorControl bundle linked in the summary.
   Ignore the one-day intermediate artifacts. Verify the EXE and DMG with
   `shasum -a 256 -c SHA256SUMS.txt`, compare both hashes with the summary
   and check beta-notes.md against the source SHA. Re-run all jobs together
   if an attempt is incomplete.
4. Before distribution verify recipient access to the exact source, build
   instructions and license notices. Review Mac signing and Gatekeeper
   restrictions. Obtain explicit owner approval for the SHA and tag.
   Use an initialized destination and a scoped `RELEASE_TOKEN` with Contents
   read/write on that repository only. Switching targets does not grant access.
5. For a separately authorized release set dry run to false and enter
   `expected_source_sha` (full main SHA) and `expected_tag` (including v).
   This builds both packages again. Hashes may differ from the dry run.
   Only the final publish step receives the token. The tag points to the
   destination default branch commit. The notes identify the source commit.
6. Verify one prerelease with the EXE, DMG and SHA256SUMS.txt, correct notes
   and unchanged Latest. On failure check the tag, draft, asset IDs, sizes
   and digests before taking action. If publication status is uncertain,
   inspect the release by ID before retrying. Never overwrite or remove a
   reservation automatically. A reserved tag advances the next plan.

For local checks run `python -B -m unittest discover -s tool -p test_publish_beta.py`
and the Windows validation steps above. For example, after resolving dependencies:

```powershell
flutter build windows --release --no-pub --build-name=1.4.5 --build-number=2 --dart-define=PROJECTOR_GRID_BETA=1.4.5-beta.2
./tool/package_windows.ps1 -Version 1.4.5 -BetaNumber 2 -Compiler $compiler
```

Set `$compiler` to Inno Setup 6 ISCC.exe. Before packaging, the EXE reports
its compiled channel and exact Beta label via a temporary file within 30 seconds.
The probe exits before loading preferences or showing the workspace.
Beta updates are manual. In an isolated Windows VM with legacy installations,
install Projector Control and its Beta as two new products. Check separate
uninstall entries, shortcuts, window geometry and recent project lists.
Ensure both start with empty profiles and leave legacy profiles untouched.
Open copies of projects only. Remove Beta and confirm all other installations
are intact. Never rename a Beta installer to ship Stable.

## Building for Release

```bash
flutter build windows --release
flutter build macos --release
```

Windows CI verifies compilation. macOS CI packages a test DMG. Neither publishes releases. The old tag
workflow is archived at `docs/legacy/release.yml.disabled`. Older commits can still
contain the active publishing workflow. Avoid tagging those commits.

## Contributing

All contributions are welcome - bug reports, feature requests, and code changes.

Before opening a pull request, please open an issue first to discuss the change. This avoids duplicate effort and keeps the scope of PRs focused.

### PR Checklist

For new PRs, please go through the following checklist:

- [ ] Run Windows validation and review analyzer warnings and infos.
- [ ] `dart format .` has been run and all changed files are formatted.
- [ ] The branch is clean: commits are logically separated and have descriptive messages.
- [ ] The PR body describes what changed and why.

Once the checklist is complete, request a review from one of the maintainers. We will review as soon as possible.

### Commit Style

Use short, imperative subject lines that describe the change:

```
feat: add lens-shift preset saving
fix: reconnect after TCP timeout
refactor: extract polling logic into separate class
```

Common prefixes: `feat`, `fix`, `refactor`, `test`, `docs`, `chore`.

### Code Conventions

- Follow Dart/Flutter idioms and the rules enforced by `flutter_lints`.
- Keep providers and widgets focused - one responsibility per file.
- Use Freezed for `ProjectorNode` and `ProjectorGroup`; other state classes (`AppSettings`, `ProjectState`, `CustomCommand`) are plain Dart. Do not mutate state directly in either case.
- Do not add fallback handling or validation for cases that cannot occur at runtime.
- Comments should explain *why*, not *what* - well-named identifiers already do that.
