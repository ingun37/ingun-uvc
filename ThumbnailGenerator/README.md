# ThumbnailGenerator

Open `ThumbnailGenerator/build/ThumbnailGenerator.app` directly to use the setup page. Choose a source video, home and away teams, game date, and JPEG destination. Continue to the video preview, scrub to a frame, drag one crop rectangle, and click **Generate Thumbnail**. The app renders through `thumbnail-web/render-thumbnail.mjs` and closes after a successful render.

UnifiedApp launches the app executable after ClipCompiler exits. It passes `--video`, `--home`, `--away`, `--date`, and `--output`; complete CLI input skips the setup page. The optional `--completion` path receives a marker only after a successful render. Launches with invalid or incomplete arguments show the setup page and an error.

Build from the repository root with `./build-ThumbnailGenerator.sh`. Build the web template with `cd thumbnail-web && npm run build` before rendering.
