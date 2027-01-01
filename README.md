# MyBookPlayer

An audiobook player that shows the words as you scrub, so you can find where you left off.

- `MacScript/` makes the captions on your Mac.
- `iPhoneApp/` is the iPhone app (iOS 18 or later).
- `WebTest/` is a small web app for testing lock-screen playback on an iPhone. Cloudflare Pages publishes this folder, and nothing else here, each time `main` is pushed.

## 1. Put the app on an iPhone

1. Open `iPhoneApp/MyBookPlayer.xcodeproj` in Xcode.
2. In Xcode > Settings > Accounts, add your Apple account if it isn't there.
3. Click the blue **MyBookPlayer** project, then the **MyBookPlayer** target, then **Signing & Capabilities**. Choose your name under **Team**.
   If Xcode says the bundle identifier is unavailable, change its last few letters.
4. Plug in the iPhone, unlock it and tap **Trust**. Choose it in the bar at the top of Xcode.
5. Press **Run** (Cmd-R). The first time, the iPhone may ask for two things:
   - Settings > Privacy & Security > **Developer Mode**: turn it on and restart.
   - Settings > General > **VPN & Device Management**: trust your Apple account.

Repeat steps 4 and 5 for a second iPhone. With a free Apple account, press Run again every 7 days on each phone. Don't delete the app first, because that deletes its books and history.

If Xcode says it doesn't support the phone's iOS version, update Xcode.

## 2. Make captions

Open Terminal. Type `bash` and a space, drag in `MacScript/make_captions.sh`, then drag in an audiobook, and press Return. It looks like this:

    bash ~/Documents/code/MyPlace/MacScript/make_captions.sh ~/Downloads/Dracula

- The audiobook can be one file, or a folder of tracks. A folder becomes one book with a chapter per track, in number order.
- You can drag in several books at once.
- The first run downloads the tools and a 1.6 GB speech model. After that it works offline.
- To stop, press Control-C. Run the same command again to carry on.
- Try a short book first to see how fast it goes on your Mac.

The results go in **My Place Books** in your home folder: an `.m4b` audio file and an `.srt` caption file with the same name. Keep the names matching.

Options, added at the end: `--fast` (quicker, less accurate, English only), `--language es` (other languages), `--redo` (start again).

## 3. Copy books to the iPhone

**By cable:** in Finder, click the iPhone in the sidebar, then **Files**. Drag both files onto **MyBookPlayer**.

**Without a cable:** put both files in iCloud Drive. In the app, tap **+** and choose both.

## Using it

- **Big bar:** moves through the whole book.
- **Ruler:** small moves, about a second for each point you drag.
- The captions follow your finger, and the audio only moves when you let go.
- **Back to...** undoes the last jump.
- **Text:** scroll it and tap any line to play from there. It follows along again once you tap a line or **Current line**.
- **Find:** search for a phrase, then tap a line to play from there.
- **History:** where you started and stopped each time you listened.
