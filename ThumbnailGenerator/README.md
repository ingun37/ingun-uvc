# ThumbnailGenerator

Open `ThumbnailGenerator/build/ThumbnailGenerator.app` directly to use the setup page. Choose a source video, home and away teams, game date, and JPEG destination. Continue to the video preview, scrub to a frame, drag one crop rectangle, and click **Generate Thumbnail**. The app renders through `thumbnail-web/render-thumbnail.mjs` and closes after a successful render.

UnifiedApp launches the app executable after ClipCompiler exits. It passes `--video`, `--home`, `--away`, `--date`, and `--output`; complete CLI input skips the setup page. The optional `--completion` path receives a marker only after a successful render. Launches with invalid or incomplete arguments show the setup page and an error.

## Optional candidate previews

Choose **Choose Candidates…** during setup or in the frame selector, or pass `--thumbnail-candidates "/path/to/game-thumbnail-candidates"`. Leave it unset to work without previews. Click a preview to pause and jump to its timestamp, including when the timeline is zoomed. The crop and final JPEG use the source video.

UnifiedApp looks beside the video for `<video stem>-thumbnail-candidates/`. GuraStreaming writes timestamped JPEGs and `log.csv` there. Timestamps are seconds from the start of the video.

Build from the repository root with `./build-ThumbnailGenerator.sh`. Build the web template with `cd thumbnail-web && npm run build` before rendering.
