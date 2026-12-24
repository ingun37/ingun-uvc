# VidUploading

Build from the repository root with `./build-VidUploading.sh`. UnifiedApp runs the resulting bundle after ThumbnailGenerator finishes. For standalone use, open the app to choose two teams and a game folder, or run it with all three arguments.

```sh
open -n VidUploading/build/VidUploading.app --args --home NYK --away UTA \
  --directory "$HOME/Movies/NYK-UTA-Dec 23, 2026"
```

Use one game per folder. Keep the original ClipCompiler filenames, the compilation JPEG, and the player `.mp4.jpg` files together. Shooting counts come from the box score CSV or, in its absence, the attempts CSV. A dash indicates unavailable stats. The app skips the original recording and unrelated exports.

## Google setup

Enable YouTube Data API v3 and place one desktop OAuth client file named `client_secret_*.json` in the repository's ignored `cred/` folder. The app reads it at runtime from the source checkout. Rebuild after moving the checkout. Google sign-in uses the system browser and a temporary loopback callback. Credentials and tokens are not bundled. Authorization lasts for the app session.

**Connect YouTube** checks the destination without uploading. Select the account and channel for @ingunsbricklights. Allow both `youtube.readonly` for channel verification and `youtube.upload` for videos and thumbnails. The app blocks submission unless Google returns exactly the channel `UCIu1CEazn5kwl6gF4cRIy8g`.

## Review and submit

The compilation and two largest player clips start selected. Edit titles, descriptions, tags, and thumbnails before submitting. Confirm that the audience, synthetic media, and paid promotion declarations shown in the app apply to all selected videos. Submit signs in if needed and uploads sequentially. The YouTube API supports private visibility, with no separate Studio draft state. Review and publish in Studio.

Keep the window open until uploads finish. If a thumbnail fails, Submit retries it using the existing video ID. Successful rows stay disabled. This tracking lasts only for the current review screen. Check Studio before resubmitting after a restart, a change of game, or an interrupted upload.

## Repair existing thumbnails

Player uploads wait for YouTube processing to succeed before sending the image, as required by [thumbnails.set](https://developers.google.com/youtube/v3/docs/thumbnails/set). If processing takes more than 15 minutes, retry the thumbnail later. YouTube may take additional time to display the change.

To apply local images to existing videos, add `--thumbnails-only VIDEO_ID_1,VIDEO_ID_2` to the launch command above. Click **Connect YouTube** to match the IDs to local titles on the verified channel. Review the matched rows and click **Set thumbnails only**. This mode cannot upload a video or change its visibility.
