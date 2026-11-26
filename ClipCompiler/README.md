# ClipCompiler

ClipCompiler replaces ClipEditor in UnifiedApp. It accepts the same command-line inputs: `--video/-v`, `--json/-j`, `--csv/-c`, optional `--boxscore`, `--output/-o`, and `--date`. Passed paths prefill the input page; `--output` exports directly from the editor. Without `--output`, choose the compilation destination in the export page.

Set **Merge duration** on the input page. Consecutive missed attempts merge when they are within that many source-video seconds and belong to the same team. Players appear by total field goal attempts, including makes and misses. Select a player in the top bar and an attempt in the side bar. Merged clips share edits and inclusion across all involved players.

Shortcuts: Control-Tab and Control-Shift-Tab change player, Command-Up and Command-Down change attempt, Space toggles playback, Left and Right shift the selected clip by half a second when Move All is checked, and 1 and 2 show shot effects for the corresponding attempt. Shot effects are edited in the same window. Control-Up/Down also works when macOS does not reserve it for window controls.

Export creates the all-player compilation, square per-player videos, and per-player JPEG thumbnails beside those videos. Build instructions and checks are in [AGENTS.md](AGENTS.md).

Run `ClipCompiler/Tests/run-short4-checks.sh` from the repository root to check the four files in `test-data/short-4/`. It verifies planning, player order, box score matching, and real exports. The fixture stays in the repository's ignored `test-data/` directory; test outputs use a temporary directory and are removed when the check finishes.
