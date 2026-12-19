# ThumbnailGenerator

This macOS SwiftUI app owns thumbnail setup, frame selection, cropping, and rendering. Read `thumbnail-web/AGENTS.md` before changing the renderer integration.

When launched without arguments, show a setup page for source video, distinct home and away NBA teams, game date, and JPEG destination. Require the user to choose the destination through the Save As dialog before continuing to the frame selector. Complete CLI arguments (`--video`, `--home`, `--away`, `--date`, `--output`) bypass setup. Invalid or incomplete arguments show the setup page and a visible error.

UnifiedApp may also pass `--completion`. Write that marker only after the renderer succeeds and the JPEG exists, then close the app. Keep the video and output paths accessible by running without App Sandbox. Invoke `thumbnail-web/render-thumbnail.mjs` through interactive zsh so NVM-provided Node loads from `~/.zshrc`.

Build the Release archive with `./build-ThumbnailGenerator.sh` from the repository root. The app bundle belongs at `ThumbnailGenerator/build/ThumbnailGenerator.app`. Use DerivedData under `/private/tmp` for Xcode builds.
