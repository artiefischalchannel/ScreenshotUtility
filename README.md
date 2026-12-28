# Screenshot Utility

A macOS menu bar utility for full-screen screenshots, rectangular selections and scrolling captures.

## What It Does

- Runs in the menu bar.
- Starts a selection when you click the camera in the menu bar.
- Opens options when you right-click or Control-click the menu bar icon.
- Captures the entire display under the pointer with `Ctrl+Option+3`.
- Lets you click two corners or drag to capture an area with `Ctrl+Option+4`.
- Captures the full scrolling content of a window as one tall image (`Ctrl+Option+5`, Option-click the icon, or **Scrolling Capture…** in the menu).
- Saves PNG screenshots directly into a folder and copies them to the clipboard.
- Opens the screenshot folder from the menu; Settings lets you choose its location.

New installations save captures to the folder below. The app keeps your chosen folder and recognizes existing libraries in `Pictures/SnipGoat` and `Pictures/ScreenshotUtility`. It leaves your screenshots in place.

Default for new installations:

```text
~/Pictures/Screenshot Utility
```

## Free Mac download

The website release is a signed, notarized app; users do not need Xcode or command line tools. Download availability is announced on the [Screenshot Utility project page](https://www.artiefischal.com/projects/screenshot-utility/). This source checkout is not itself proof that a release has been published.

Finder and macOS dialogs show a white camera with green selection corners around its lens. The menu bar uses a small solid camera. Settings appears on first launch with a short usage guide. It also contains the save-folder preference, update controls and About Screenshot Utility.

## App updates

Release builds quietly check `https://www.artiefischal.com/updates/snipgoat/latest.json` once a day, enabled by default. **Settings…** contains **Check for Updates…** (or the available version), plus **Check for updates automatically** to turn background checks off. The menu marks Settings when an update is available. Installation always asks first and restarts the app after any active capture finishes.

The updater checks the ZIP size and SHA-256, the bundle ID and version, and a valid Developer ID Application signature from team `YSDHLRM8J9`. It stages the replacement beside the installed app, swaps atomically, rechecks the signature, and rolls back if validation or relaunch-helper setup fails. It never changes screenshot files or preferences. Install in a writable Applications folder; macOS translocated copies cannot update in place.

Update checks request release metadata from Cloudflare. Downloads happen only after confirmation. Screenshots, filenames, clipboard content and usage events are not sent. There is no account or analytics. Cloudflare receives normal web request information such as an IP address. Disabling automatic checks leaves manual checks available.

Version 1.0.0 predates the updater and must be replaced manually once with 1.0.1 or later. A local build does not establish that its update feed has been published.

## Build

```sh
make app
```

The app bundle is created at:

```text
dist/Screenshot Utility.app
```

The app in Finder is **Screenshot Utility**. The bundle identifier, internal executable and update feed retain their original names for compatibility with existing installations.

For the existing update feed, package the signed app as `SnipGoat.app` inside the ZIP. Older updaters require that name. For new installations, package it as `Screenshot Utility.app`. This version accepts either name and rejects archives containing both.

## Distribution build

`RELEASE_BUILD=1 make app` builds both Apple silicon and Intel, signs with an installed Developer ID Application certificate, and enables Hardened Runtime with a secure timestamp. It does not publish or notarize the app. Normal developer builds still use an Apple Development certificate or ad-hoc signing.

## Run While Developing

```sh
make run
```

## Install For Daily Use

Build the app, then move `dist/Screenshot Utility.app` to `/Applications` or `~/Applications` and open it. It is a menu bar app, so it does not show a Dock icon.

To start it automatically when you sign in:

1. Open System Settings.
2. Go to General > Login Items & Extensions.
3. Add `Screenshot Utility.app` to Open at Login.

## First Run Permission

macOS may ask for Screen Recording permission the first time a screenshot is captured. If capture does not start, open:

```text
System Settings > Privacy & Security > Screen & System Audio Recording
```

Then allow `Screenshot Utility` and reopen the app.

Scrolling capture also needs Accessibility permission, because it scrolls the other app's window for you. The first time you choose it, macOS shows its standard prompt; turn on `Screenshot Utility` under:

```text
System Settings > Privacy & Security > Accessibility
```

Then choose Scrolling Capture again. Normal captures work without Accessibility. Granting it also lets you scroll the page while lining up a selection.

macOS ties both permissions to the app's code signature. `make app` signs with an installed Apple Development certificate when there is one, so the permissions survive rebuilds. Without one it signs ad-hoc, and macOS asks again after every build. Set `CODESIGN_IDENTITY` to choose a certificate, or to `-` to force ad-hoc.

## Usage

**Full screen** — Press `Ctrl+Option+3` or right-click the camera and choose **Capture Full Screen**. With multiple displays, Screenshot Utility captures just the display under the pointer, including its menu bar and Dock when visible.

**Selection** — Click the camera or press `Ctrl+Option+4`. Once the screen dims, you can move the pointer over a page and scroll with two fingers or a mouse wheel before setting the first corner. This uses the same Accessibility access as scrolling capture. Once you press down, the picker stops passing scroll gestures through.

A two-finger **click** uses the Mac’s secondary click, just like the right button on a mouse.

- **Full screen** — Two-finger click before setting a corner to capture the display you clicked.
- **Normal capture** — Click once to set a corner, let go, move the pointer to preview the box and click the opposite corner. You can also drag and release.
- **Scrolling capture** — Set the first corner with a normal click, then two-finger click the opposite corner. Screenshot Utility starts scrolling that region immediately. The box is trimmed to one window. If it misses a window or covers too little of it, the first corner stays put so you can adjust the box.

Press Escape to cancel. Right-clicking the camera itself still opens the menu.

**Scrolling** — Option-click the camera or press `Ctrl+Option+5` to select scrolling content.

Each completed capture saves a PNG, copies it to the clipboard and adds it to the gallery. Click the temporary preview to mark it up.

Right-click or Control-click the menu bar icon to:

- Capture the full screen or select an area.
- Start a scrolling capture.
- Browse the full screenshot history and click a thumbnail to copy it.
- Click the pencil to annotate a screenshot or the X to move it to the Trash.
- Open the screenshots folder.
- Open Settings to choose a folder, clean up older screenshots or check for updates.
- Quit the app.

## Scrolling Capture

Press `Ctrl+Option+5`, Option-click the camera icon, or choose **Scrolling Capture…** from the menu. The screen dims and the area under the pointer is highlighted:

- **Click** to capture the highlighted area. Where the app describes its layout to macOS, that is the scrolling area under the pointer (a web page without the browser's toolbar, a note without the sidebar). Otherwise it is the whole window.
- **Drag** a box around exactly what you want. The drag can start anywhere, including outside the window; the box is trimmed to the window it covers.
- A click on the menu bar or the desktop, where there is no window, backs out.
- **Escape** cancels, here and at any point during the capture.

The app brings the window forward and captures from what is on screen now down to the bottom, waiting for each scroll to settle before taking the next section. It never scrolls up first: to capture a whole page, scroll to its top before starting. A thin green outline marks the exact area being captured as the page moves. A compact status display shows the image height in pixels, progress when available and a reminder that Escape cancels. It sits outside the outline when there is room. Neither the outline nor the status display appears in the PNG. When it finishes it scrolls back to where you were, puts the pointer back, saves the PNG in the screenshot folder, copies the image, and adds it to the gallery exactly like a normal capture.

How the image is put together:

- Sections are captured at the display's native resolution and joined on exact pixel matches, never blended or scaled, so text stays as sharp as on screen. The PNG carries the display's resolution (144 dpi on Retina) and opens at its on-screen size.
- Consecutive sections overlap by about half. The distance moved is measured from the picture itself rather than assumed, so apps that scroll by lines or at a different rate still join correctly.
- Toolbars and sticky headers appear once at the top, a sticky footer once at the bottom, and a fixed sidebar once beside the first screenful, with its background continued below.
- Overlay scroll bars are waited out, so no scroll thumb is left in the image.

It stops when two scrolls in a row move nothing, or when the image reaches 30,000 pixels tall (about 15,000 points on a Retina display), whichever comes first. Past that an image is slow to open and many apps and upload forms refuse or shrink it. At the limit the image is saved and the readout says it stopped there. The limit is `maxHeight` in `ScrollCaptureEngine.swift`.

When a capture cannot be trusted, nothing is saved silently. An alert says what happened and, where there is something worth keeping, offers to save it:

- **The area didn't scroll.** Either it is already at the bottom or the app ignores scrolling at that spot.
- **Sections could not be lined up.** The content changed between sections: it loaded, animated or re-flowed, or the window was resized.
- **Another app came in front.** Scrolling only reaches the frontmost window under the pointer, so switching apps or clicking elsewhere mid-capture stops it.
- **The content repeats too regularly.** With identical rows or an empty grid, sections cannot be told apart from the picture, so their placement rests on the distance requested.

Every attempt is recorded as a few lines of text (no pictures) in `~/Library/Logs/Screenshot Utility/scrolling-capture.log`, which is the place to look when a capture fails.

### Limitations

- Vertical scrolling only, one window at a time. The window has to be on screen, and macOS 14 or later is required.
- The pointer is moved over the window while capturing, and moving the mouse or typing during a capture can disturb it.
- Pages that keep loading as you scroll (endless feeds) run until the 30,000-pixel height limit. Content that loads after a section has been captured and changes the layout makes the sections impossible to line up, which is reported.
- Elements that float over the content and move independently (a chat bubble, a video that keeps playing) can appear more than once or be cut where two sections meet. Drag to outline an area that avoids them.
- A sticky header that only appears part-way down the page is treated as a header from then on; one that slides away when scrolling down is drawn only where it was showing.
- A sidebar inside the captured area is recognised only at the left or right edge of the area.
- A blank stretch taller than the window is crossed using the distance requested, so its height in the image can be a few pixels off. Blank space after the last content, beyond one window-height, is dropped.
- While an app's overlay scroll bars are flashing in the part of each section that is kept, every step waits about a second for them to fade, so the first half of a long capture is slower than the second.
- The scroll position is put back by scrolling to the same picture. If the content changed during the capture this cannot be confirmed and the view may be left slightly off.
- Apps that draw their own content without scrolling in whole pixels, or that ignore synthetic scroll events, cannot be captured; they produce one of the alerts above.
- A very tall image keeps its PNG on the clipboard; its TIFF copy is produced only if the receiving app asks for one. In the gallery it is shown as its top portion with a ↕ badge.

## Screenshot Gallery

Right-click or Control-click the camera icon to see the total number of screenshots in the selected save folder. Scroll down through the two-column gallery from newest to oldest. There is no age or count limit. Screenshot Utility loads thumbnails for the visible rows and one extra row on each side. The capture and folder controls stay visible as you scroll.

Click a thumbnail to copy the full-resolution image with its annotations and close the menu. Option-click to copy the original. The gallery refreshes when you open it and every second while open. Its outer height stays fixed while the menu is open and is recalculated the next time it opens.

Click the **X** in a thumbnail’s upper-right corner to send that screenshot to the Trash immediately, regardless of age. The gallery stays open and updates its count so you can remove several captures in a row.

Screenshot Utility records capture time in an extended file attribute. Older app-named PNGs without that attribute use their filesystem creation time when available. Copying one onto a filesystem that resets its creation time can make it appear newer. The gallery ignores unrelated PNGs, hidden files, symbolic links and subfolders.

The gallery supports mouse/trackpad scrolling and exposes thumbnails as accessibility buttons. AppKit custom menu views do not support normal arrow-key navigation between thumbnails; the standard menu actions retain their native keyboard behavior.

## Mark Up a Screenshot

Click the preview that appears in the bottom-right corner after a capture. It stays for five seconds and pauses while you hover over it. Right-click to dismiss it. You can also open any screenshot from the gallery using the **pencil** in its upper-left corner. Screenshot Utility saves edits automatically.

- Right-click the canvas to cycle through **Pin → Freehand → Dots → Pin**. On a trackpad, use your Mac's two-finger secondary click.
- **Pin** places a numbered dot and label. Type a comment and press Return, or leave the label as P1, P2 and so on. Shift-Return starts a new line. Click a label to edit it again.
- **Dictate a comment** by clicking the microphone inside the open bubble. Allow microphone access the first time. Click the red stop button to review and edit the text, or press Return to finish the comment. Escape cancels the recording. Dictation inserts at the caret or replaces selected text. It works with pins and comments on drawings.
- Drag a dot to change what it points at. Drag the label into the margin, drag its right edge to change how the text wraps, or drag the leader line to move the dot and label together.
- Hover over **Freehand** to show its settings below the toolbar. The six stops on the shape correction slider range from **Off** to **Max**. Strong is the default. Higher settings smooth wobbles, straighten nearly straight lines and round out loops when you release the mouse.
- Turn on **Join** next to the Freehand slider to continue an open line. Start or end the next stroke within 18 screen points of an endpoint. The lines join when you lift your finger. Undo removes just the new part. Join starts off and remembers your choice. To move a line by an endpoint with Join enabled, click to select it first.
- **Dots** makes straight edges. Click corners in order and drag any dot to adjust it. Right-click, press Return or double-click the last dot to connect two points or close a shape with three or more points. Right-clicking with only one point cancels it. Right-click again after finishing to cycle tools. Delete removes the last point. Escape cancels the dashed preview. Switching tools, copying with markup or closing the editor also finishes a draft with at least two points.
- Hover over a connected shape or select it to reveal its dots. Drag a dot to reshape the outline, or drag an edge to move the entire shape. Attached comments follow the edited edges. You can still move the dots after reopening the screenshot.
- With any tool, hover over a mark to highlight it. Click to select it or drag to move it. Click blank space or press Escape to deselect and resume the same tool. A stroke started on blank space can cross other marks freely.
- Double-click a finished Freehand line or Dots outline where you want the leader to start, type a note and press Return. You can also click once and click the **Add Comment** bubble. Drag its dot along the outline to change the anchor. The dot follows the drawing when it moves or changes shape. Drag the note or its leader to reposition the text. Deleting the comment keeps the drawing. Deleting a drawing removes its attached comments as part of the same undoable edit.
- Adjusting the slider immediately after a freehand stroke changes that stroke and sets the strength for the next one. Clicking a freehand stroke first lets you change just that stroke, even after reopening the screenshot.
- Delete removes the selected annotation. **Clear** removes all annotations. Both actions support Undo.
- **Copy** puts a flattened image on the clipboard at the original resolution, adding white space only on edges where annotations extend beyond the image. **Copy Original** gives you the original PNG without any markup or margins.

The editable annotations live in a macOS extended attribute on the screenshot. Renaming or trashing the file carries its edits with it. Opening the PNG outside Screenshot Utility shows the original pixels. Some file systems and transfer tools discard extended attributes. To share the marked-up result, use **Copy** in Screenshot Utility.

The mic uses Apple’s on-device SpeechTranscriber on supported Macs running macOS 26 or later. On first use, macOS may need to download speech files for your language. The app shows live text and finalizes the last words when recording stops. It stops if you switch windows or reach two minutes. Audio stays on your Mac. You can type comments on every supported version of macOS.

## Clean Up Screenshots

Choose **Settings… → Clean Up Screenshots…** to review the number and combined size of screenshots older than 30 days in the selected save folder. Choose **Move to Trash** to confirm, or **Cancel** to keep them. You can restore moved screenshots from the macOS Trash.

Cleanup runs only when you confirm it. It uses the same files and dates as the gallery. Captures exactly 30 days old or newer stay in place, as do files added or changed after the review.

If macOS refuses to move older screenshots to the Trash individually, Screenshot Utility tries to move them together in a **Screenshot Utility Cleanup** folder. To restore them, open that folder in the Trash and drag the images back to your save folder. If moving the folder fails, Screenshot Utility tries to put each image back without overwriting newer files. It reports any remaining folder and offers to show it in Finder. Cleanup never permanently deletes screenshots.

## Tests

Run `swift test` for two-click and drag selection, display choice, full-history scrolling and counts, cleanup boundaries and file changes, persisted timestamps, legacy discovery, folder isolation, original-image clipboard data and corrupt-image rejection. The clipboard tests use private macOS pasteboards. Cleanup tests use temporary folders.

The scrolling-capture tests drive the real capture engine against a simulated scrolling window and compare the stitched result with the source pixel for pixel: plain documents, sticky header and footer with a fixed sidebar, an overlay scroll thumb, apps that scroll by lines or at another rate, lists of near-identical rows, a blank stretch taller than the window, the height limit, an area that does not scroll, content too repetitive to verify, cancelling, and restoring the scroll position.

A debug build also has a self-test that needs Screen Recording but not Accessibility. It opens a window of its own, scrolls it programmatically, and runs a real capture through the normal save, clipboard and gallery steps, then reports the result next to the height the content says it should have:

```sh
swift build
.build/debug/SnipGoat --scroll-selftest https://en.wikipedia.org/wiki/MacOS \
  --scroll-selftest-report /tmp/report.json -saveDirectoryPath /tmp/scroll-test
```

Give it a URL or an HTML file, or `native:text` / `native:table` for AppKit scroll views. `--scroll-selftest-start <offset>` starts part-way down to exercise scroll restoring. For a run against another app's window, `--scroll-capture-window <window id> --scroll-capture-report <file>` captures it without the picker (this does need Accessibility), and `--scroll-capture-pick` opens the picker. All of these are excluded from release builds.

For native UI validation, a debug build accepts `--gallery-validation` and displays a test window that opens the same menu. It skips registering the global capture hotkeys so it can run alongside the installed app. Pass `-saveDirectoryPath /absolute/test/folder` to isolate its files. `python3 Scripts/make-gallery-fixtures.py` generates twelve synthetic screenshots under `.build/gallery-validation/captures`. The validation window is excluded from release builds.
