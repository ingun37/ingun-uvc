# UnifiedApp

This macOS SwiftUI app orchestrates `data_fetcher/main.py` through interactive zsh with `data_fetcher/.venv` activated, `TheMapper/build/TheMapper.app`, `ClipCompiler/build/ClipCompiler.app`, and `ThumbnailGenerator/build/ThumbnailGenerator.app`. Read the affected projects' AGENTS.md files before changing an integration.

Keep the game ID as a 10-digit string. Parse `games` output as game ID, date, home team, and away team. Fetch attempts to a staging CSV before the video is chosen, preserving retry behavior. After the user chooses the video, write `<video name>-<game id>.csv` beside it. Pass the same video path to both child apps. Pass `<video name>-map.json`, also beside the video, as the output path to TheMapper and wait for it to exit and produce the file. Pass the video, JSON, CSV, compilation output paths, and formatted game date (`--date`) to ClipCompiler and wait for it to exit. ClipCompiler also saves square player videos beside the compilation.

Show the running UnifiedApp bundle version in the top-right corner. ClipCompiler
runs without App Sandbox so the paths passed on the command line remain
accessible; do not use the old `video-path.txt` handoff.

After ClipCompiler closes, launch ThumbnailGenerator with `--video`, `--home`, `--away`, `--date`, `--output`, and a unique `--completion` marker path. Wait for it to exit and verify both the marker and JPEG; report failure visibly. Complete CLI input skips ThumbnailGenerator's standalone setup page. ThumbnailGenerator owns frame selection and rendering.

The app runs companion executables from repository-relative paths. Handle absent executables and missing output files with visible errors. Preserve retry behavior for failed fetches. Build the Release scheme after changes. For Xcode builds, request escalated execution on the first attempt: Swift's macro helper fails under the workspace sandbox with `sandbox-exec: sandbox_apply: Operation not permitted`. Use a DerivedData path under `/private/tmp` so the build does not write to the default location in `~/Library`.
