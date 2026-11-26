# Repository guidance

This repository contains multiple projects:

- `GuraStreaming/`: active native macOS SwiftUI capture-card inspector and
  recorder with frame-rate selection, a Metal preview, audio levels, and MOV
  recording. Adjustable frozen-video and no-sound timeouts can stop recording
  automatically. Capture-card behavior requires hardware validation. Before
  working on it, read and follow [GuraStreaming/AGENTS.md](GuraStreaming/AGENTS.md).
- `streamer/`: legacy capture app, retained for reference after GuraStreaming
  replaced it. Before changing it, read [streamer/AGENTS.md](streamer/AGENTS.md).
- `TheMapper/`: native macOS SwiftUI app that maps video time to the basketball
  game clock with divide-and-conquer OCR and refines continuous-interval ends
  after merging. Its mapping tests use MockGameClock video fixtures. Before
  working on this project, read and follow
  [TheMapper/AGENTS.md](TheMapper/AGENTS.md).
- `MockGameClock/`: macOS app and CLI that generate scripted game-clock videos.
  Source scripts and rendered fixtures used by TheMapper live in
  `TheMapper/TheMapperTests/scoreboard-videos/`. See
  [MockGameClock/README.md](MockGameClock/README.md) for the script format and CLI.
- `GametimeMapper/`: legacy mapper app and CLI, retained for reference. Before
  working on it, read [GametimeMapper/AGENTS.md](GametimeMapper/AGENTS.md).
- `data_fetcher/`: Python CLI program that fetches field goal attempts of a NBA game.
  Before working on this project, read and follow [data_fetcher/AGENTS.md](data_fetcher/AGENTS.md).
- `ClipCompiler/`: active successor to ClipEditor with player-grouped editing and configurable same-team merging. Before working on it, read and follow [ClipCompiler/AGENTS.md](ClipCompiler/AGENTS.md).
- `ClipEditor/`: native macOS SwiftUI app for missed-shot compilations and
  per-player videos with animated FGM/FGA counts, basket-side detection
  for all-player captions, shared preview speed, keyboard navigation between
  clip previews, and player-mask shot effects in compilation and square player
  videos. Its Xcode project also contains `ShotEffectPlayground`, which uses
  the same editor and renderer to test an effect from manual inputs.
  Before working on this project, read and follow [ClipEditor/AGENTS.md](ClipEditor/AGENTS.md).
- `TestDataGenerator/`: native macOS Swift CLI for per-attempt clips and metadata.
  Before working on this project, read and follow
  [TestDataGenerator/AGENTS.md](TestDataGenerator/AGENTS.md).
- `thumbnail-web/`: HTML template and renderer for creating video thumbnails.
  Before working on this project, read and follow
  [thumbnail-web/AGENTS.md](thumbnail-web/AGENTS.md).
- `UnifiedApp/`: macOS SwiftUI orchestrator for the full workflow; it saves
  the attempts CSV and game time map beside the source video. Before working
  on this project, read and follow [UnifiedApp/AGENTS.md](UnifiedApp/AGENTS.md).
Project-specific instructions apply only to their respective project directories.
For changes that cross project boundaries, follow each affected project's guide.
