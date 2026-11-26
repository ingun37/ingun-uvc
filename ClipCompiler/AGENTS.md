# ClipCompiler macOS app

ClipCompiler is the active successor to ClipEditor. It accepts the same `--video/-v`, `--json/-j`, `--csv/-c`, `--boxscore`, `--output/-o`, and `--date` arguments. UnifiedApp launches `ClipCompiler/build/ClipCompiler.app` and waits for it to close. Keep App Sandbox disabled so command-line paths work.

The source video, mapping JSON, attempts CSV, optional box score CSV, and output behavior follow `ClipEditor/AGENTS.md`. ClipCompiler keeps its own copies of the renderer and shot-effect implementation. Preserve the compilation, per-player square videos, and player thumbnails when changing export.

The first page accepts a merge duration in seconds. Consecutive mapped missed attempts merge only when their source timestamps are at most that many seconds apart and their team codes match. Mapped attempts beyond a shortened source video's duration are skipped and reported; never clamp them together at its final frame. In the editor, player tabs use descending total field goal attempts (makes plus misses) and each sidebar lists that player's mapped misses in chronological order. One shared `Clip` value is edited wherever a merged clip appears across player tabs.

Build and check from the repository root:

```sh
swiftc -module-cache-path /private/tmp/clip-compiler-module-cache \
  ClipCompiler/ClipCompiler/ClipPlanning.swift ClipCompiler/Tests/ClipPlanningChecks.swift \
  -o /private/tmp/clip-planning-checks
/private/tmp/clip-planning-checks
ClipCompiler/Tests/run-short4-checks.sh
xcodebuild -project ClipCompiler/ClipCompiler.xcodeproj -scheme ClipCompiler \
  -configuration Release -destination 'platform=macOS' \
  -derivedDataPath /private/tmp/clip-compiler-xcode CODE_SIGNING_ALLOWED=NO build
mkdir -p ClipCompiler/build
ditto /private/tmp/clip-compiler-xcode/Build/Products/Release/ClipCompiler.app \
  ClipCompiler/build/ClipCompiler.app
```

Use escalated execution for Xcode builds if Swift macro helpers fail inside the workspace sandbox. Capture-card behavior and source-video content require manual validation.
