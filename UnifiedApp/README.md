# UnifiedApp

UnifiedApp connects the repository's NBA data, game-clock mapping, clip editing, thumbnail, and YouTube upload tools.

Launch options can select the game and video automatically:

```sh
UnifiedApp --home WAS --away NYK --year 2026 --month DEC --date 18 \
  --video '/path/to/game.mov'
```

Supply all five game options together to fetch attempts and box score data at launch. `--video` is optional; when supplied, UnifiedApp uses it after the fetch and launches TheMapper. `--video` can also be used by itself with manual game selection. Team and month codes are case insensitive.

1. Enter a positive page number and click **Query** to list games. The list includes each game's date and home and away team codes.
2. Select a game. UnifiedApp runs `data_fetcher/main.py attempts --boxscore` with the `data_fetcher/.venv` Python environment and stages both CSVs until a video is chosen. If the fetch fails, retry or return to the game list.
3. Choose the source video in UnifiedApp. It writes `<video name>-<game id>.csv` beside the video, then launches `TheMapper/build/TheMapper.app` with `--video` and `--output` and waits for `<video name>-map.json` in the same directory. `<video name>` excludes the video extension.
4. It launches `ClipCompiler/build/ClipCompiler.app` with `--video`, `--json`, `--csv`, `--boxscore`, `--output`, and `--date`. The compilation destination is `<home team name> VS <away team name> | Bricklights | <date>.mp4` beside the source video. ClipCompiler also saves a square `<player name> | every brick VS <opposing team long name> | <date>.mp4` for each player. The date is formatted like `Nov 8, 2026`. Team names are mapped from three-letter codes in `ContentView.swift`.
5. After ClipCompiler closes, UnifiedApp launches `ThumbnailGenerator/build/ThumbnailGenerator.app` with the video, team codes, date, output path, and completion marker path. If a sibling `<video stem>-thumbnail-candidates` directory exists, UnifiedApp passes it via `--thumbnail-candidates` for clickable frame previews. This launch skips ThumbnailGenerator's standalone setup page. In ThumbnailGenerator, play or scrub the video, draw a rectangle, and click **Generate Thumbnail**. It saves `<home team name> VS <away team name> | Bricklights | <date>.jpg` beside the video. UnifiedApp confirms the marker and JPEG when ThumbnailGenerator closes.
6. After confirming the JPEG, UnifiedApp opens `VidUploading/build/VidUploading.app` with `--home`, `--away`, and `--directory`. Review the selection and click **Submit** to upload privately. Closing the uploader ends the workflow even if you skip uploading. See [VidUploading](../VidUploading/README.md) for setup.

The workflow requires `data_fetcher/.venv/bin/activate` and `data_fetcher/main.py`; it launches them through interactive zsh before running Python. It also expects the four companion app executables at the paths above. Missing files or outputs appear as errors in the app. The initial attempts and box score fetches use a `unified-app-*` directory under the system temporary directory; the named CSVs and JSON remain beside the video. ThumbnailGenerator uses `thumbnail-web/dist`, Playwright, and Node loaded through interactive zsh (`~/.zshrc`), so build the web template with `cd thumbnail-web && npm run build` first.

UnifiedApp shows its bundle version in the top-right corner. TheMapper shows its version in the window title bar, and ClipCompiler shows its version in the top-right corner. ClipCompiler is built without App Sandbox so it can open the video, mapping, attempts, and output paths passed by UnifiedApp.

Build UnifiedApp from the repository root:

```sh
xcodebuild -project UnifiedApp/UnifiedApp.xcodeproj -scheme UnifiedApp \
  -configuration Release -destination 'platform=macOS' build
```

When archiving, rebuild and include the companion app bundles. UnifiedApp launches them directly from their `build/` paths rather than from its own bundle.
