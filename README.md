# MyBookPlayer

An audiobook player that shows the words as you scrub, so you can find where you left off.

- `MacApp/` is the Mac app that makes the captions. Drop in an audiobook, then share the result.
- `MacScript/` is the script it runs, which also works in Terminal.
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

### With the Mac app

1. Open `MacApp/CaptionMaker.xcodeproj` in Xcode and press **Run** (Cmd-R). It doesn't need an Apple account.
2. To keep it, right-click **MyBookPlayer Captions** in the Dock, choose Options > **Show in Finder**, and copy it to Applications. Unlike the iPhone app, it doesn't expire.

Drop in an audio file, or a folder of tracks. A folder becomes one book with a chapter per track, in number order. If you drop several loose files, it asks whether they're one book.

- The first book downloads the tools and a 1.6 GB speech model. After that it works offline.
- Try a short book first to see how fast it goes on your Mac.
- **Stop** keeps what's done, and **Resume** carries on from there. If you quit, drop the same book in again.
- **Share** sends a finished book's audio and captions by AirDrop, Mail, Messages and so on. To send only the captions, right-click the book and choose **Copy Caption File**.

The results go in **My Place Books** in your home folder: an `.m4b` audio file and an `.srt` caption file with the same name. Keep the names matching.

### Check it before sending

**Preview** opens a finished book with its index beside its captions. Click any line to hear the book from there, which is a quick way to check that the captions line up. You can also search for a phrase, or switch between indexes if you've made more than one.

### Chapters and scenes

Next to a finished book, open the **Index** menu and pick a model. It reads the captions and finds the chapters and scenes, which show up in the iPhone app under **Contents**.

- Make indexes with two or more models, then choose **Compare Indexes** to see them side by side and pick the one to use.
- The **(plan)** models use Claude Code and count toward your Claude plan's limits. Install Claude Code, then run `claude auth login` in Terminal once. The app won't start if Claude Code is set to bill an API key.
- The **(API)** models need a key from the Claude Console and are billed there. Add the key in the app's Settings.
- In Settings you can also add any other command, or any OpenAI-style server such as LM Studio or Ollama.
- If you stop, or reach a usage limit, start the same model again later and it carries on.

The book's text is sent to whichever model you pick. Models running on your Mac keep it on your Mac.

### In Terminal

The app runs this script for you, and you can also use it directly:

    bash ~/Documents/code/MyPlace/MacScript/make_captions.sh ~/Downloads/Dracula

To stop, press Control-C. Run the same command again to carry on.

Options, added at the end: `--fast` (quicker, less accurate, English only), `--language es` (other languages), `--redo` (start again), `--join "Book name"` (treat several files as one book).

## 3. Copy books to the iPhone

**By AirDrop:** press **Share** in the Mac app and choose AirDrop. If the iPhone offers a choice of apps, choose **MyBookPlayer**. If it saves to Files instead, tap **+** in the app and choose all of the book's files.

**By cable:** in Finder, click the iPhone in the sidebar, then **Files**. Drag the book's files onto **MyBookPlayer**.

**Without a cable:** put the book's files in iCloud Drive. In the app, tap **+** and choose them all.

### Books in several files

- **A folder of files** becomes one book, with a chapter per file. Add it with **+**, or drag it over in Finder.
- **Several loose files** added together: the app asks whether they're one book.
- **Files already in the app:** tap **+** and choose **Group Files into a Book**, or swipe left on one and tap **Group**.
- To rename a book, reorder its files or take some out, swipe left on it and tap **Edit**. To undo the grouping, press and hold it and choose **Split into Separate Files**.

Each file keeps its own captions, and they're lined up into one continuous text.

## Using it

- **Big bar:** moves through the whole book.
- **Ruler:** small moves, about a second for each point you drag.
- The captions follow your finger, and the audio only moves when you let go.
- **Back to...** undoes the last jump.
- **Text:** reads as paragraphs, with the words being spoken highlighted and a rule between chapters and scenes. Scroll it and tap any words to play from there. It follows along again once you tap some words or **Current line**.
- **Bookmarks** (the bookmark button at the top): keep a spot, and add a note to it if you like. They show as orange dots above the big bar. Swipe left on one in the list to add a note or delete it.
- **Find:** search for a phrase, then tap a line to play from there.
- **Contents** (the list button at the top): chapters and scenes. Scenes you haven't reached are hidden until you tap **Show All**.
- **Sleep:** stops the book after 15 to 60 minutes of listening, or at the end of the chapter. It fades out over the last 20 seconds and then goes back over them. If you pause for more than 10 minutes, the timer is cancelled.
- **History:** where you started and stopped each time you listened, and where you set a sleep timer.

## Renewing the iPhone app automatically

`RenewScript/renew.py` rebuilds the app and reinstalls it over Wi-Fi, so you don't have to press Run every week. In Terminal:

    python3 ~/Documents/code/MyPlace/RenewScript/renew.py
    python3 ~/Documents/code/MyPlace/RenewScript/renew.py --schedule

The first command renews now and asks which iPhones to look after. Each one must have been set up from Xcode once. The second checks twice a day, and opens a Terminal window to renew when 3 days or fewer are left. Use `--status` to see when each copy expires and `--unschedule` to stop.

It builds whatever is in this folder at the time. If the build fails, the app on the phone isn't changed.
