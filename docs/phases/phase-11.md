# Phase 11: A new welcome screen

**Goal:** the first thing people see looks like Photopus, and recent photos are right there to go back to.

Built. What is left needs your eyes: see Step 4.

## What is wrong now

The screen is Apple's stock "nothing here" view: a grey photo symbol, a title, a line of text and a button. It does not say which app this is, and it looks the same on the hundredth launch as on the first. Recent photos exist, but only under File > Open Recent.

## What others do

| App | What it does | Take | Leave |
|---|---|---|---|
| Screendrop (source read, CC0) | First launch: a title page with a large logo drawn in code that moves, the name, one line and one button. Then permissions, shortcuts and defaults. After that the app opens on the Library, and empty lists get a symbol, a sentence and an action. | The logo as the hero, one line and one button. The mark shrinks into the corner once there is content. Later launches open on your own pictures. | The setup steps. Photopus needs no permissions and has no settings. The logo that never stops moving. |
| Pixelmator Pro (Apple's guide) | "Browse files on your Mac", the Photos browser, and recent files on the right | Recent files on the first screen | Photos browser: a separate feature |
| Movavi Photo Editor (help page) | "Browse for Images", and the last file with a thumbnail | Thumbnails, not only names | |
| Apple's guidelines | Let people start straight away and continue where they left off. Avoid first screens that look like a splash or About window. | No steps and nothing to dismiss | A separate welcome window |

## The design

One window, as today, with three states. The canvas stays neutral grey (30, 30, 30), and the photos are the colour.

**1. No recent photos**

- The octopus from the app icon, about 150 pt wide, drawn from the same shapes.
- **Photopus**
- Drag in a photo to start. Your original is never changed.
- `[ Open… ]`, large and prominent. Return presses it.
- When the screen appears, the iris in the octopus opens and closes once, in about 0.6 s, and then rests.

**2. With recent photos**

- A top row: the small octopus, "Recent Photos", and Open… on the right.
- A grid of up to 10 photos, newest first, with the file name below. Uncropped, no card or border.
- One click selects a photo and a double-click opens it, as in Finder, so nothing opens by accident. Arrow keys move the selection and Return opens it. With nothing selected, Return presses Open…. Right-click: Open, Show in Finder.
- Nothing is selected at first. VoiceOver's normal press opens the photo.
- Files that no longer exist are left out. If none are left, state 1 shows.

**3. Dragging a photo over the window**

- State 1 or 2 gives way to the octopus and "Drop to Open", with the accent outline we already have.
- The iris opens and stays open until the photo is dropped or leaves.

**The toolbar** hides its editing controls while no photo is open, so they do not sit there dimmed.

**Motion:** only the iris moves. With Reduce Motion it does not, and the states swap without a fade.

## Order of work

### Step 1. The mark
- [x] `PhotopusMark`: body and six blades as SwiftUI shapes, with one value from closed to open. The blades slide outwards, clipped to the lens.
- [x] Hidden from VoiceOver, because the title already says the name.

### Step 2. States 1 and 3
- [x] Move the welcome screen out of `EditorWindow` into `UI/WelcomeView.swift`.
- [x] Use the existing `isDropTarget`, `PhotoOpener.choose` and `PhotoOpener.open`. No new way of opening files.
- [x] Hide the editing controls in the toolbar when there is no photo.

### Step 3. Recent photos
- [x] Read `NSDocumentController.shared.recentDocumentURLs`, which File > Open Recent already uses. No list of our own.
- [x] Refresh when the window appears, when the app becomes active, and after Clear Menu.
- [x] ~~Thumbnails from macOS with `QLThumbnailGenerator`.~~ Tried and dropped, see below. Photopus saves its own small picture one second after a photo is opened or changed. Clear Menu deletes them all.
- [x] Check files and load thumbnails off the main thread, so a sleeping disk or a missing server cannot freeze the window. A grey placeholder keeps the place.

### Step 4. Check
- [x] Update design.md §5, §6, §11.2 and §13, and plan.md.
- [ ] Smallest window, full screen, another accent colour, Increase Contrast, VoiceOver, keyboard only.
- [x] The packaged app: start time against the 410 ms from Phase 10, and no graphics time when idle.

## Results

- **Pictures from macOS made it ask for access to Documents at launch**, and every picture waited for the answer. Without an Apple membership that would return after each update. With our own pictures it does not ask, checked with ten photos in Documents. They also show the edits.
- **Start:** 555 ms until the window shows, against 610 for the version before, measured the same way. No processor time when idle.
- **Ten pictures** take about 0.6 MB, in the Caches folder.
- Photos opened with an older version show a grey box until they are opened again.
- A tap gesture inside a scroll view missed single clicks in the test, so each photo is a normal button.
- A photo that cannot be opened should now leave a normal welcome window, so trying it again does not close the window. Not tested yet.

## Tests

- [x] Missing files are left out, the order stays newest first, and an empty list gives state 1.
- [x] The mark uses the icon's shapes. `package.sh` checks the body, because a test may not read files in Documents without asking.
- [x] One click selects, a double-click opens, and arrows and Return work.
- [x] The saved picture follows the edits, and is deleted when the photo leaves the list.

## Done when

- A photo opened yesterday is one double-click away after launch, and a single click never opens anything.
- The window appears as fast as before, with thumbnails filling in afterwards.

## Risks

| Risk | Early sign | Fallback |
|---|---|---|
| macOS asks for access to Desktop, Documents or a disk as soon as the app starts, because we read thumbnails there | Try the packaged app on a clean user account, with recent photos in each place | Happened, and solved: the photos are never read |
| Quitting within a second of a change keeps the picture from before it | | Accept. Only the picture is old, never the edits |
| Recent names and pictures show when someone else is watching | | File > Open Recent > Clear Menu clears the grid too |

## Left out on purpose

- Setup steps, tips and a "What's New" page: there is nothing to set up.
- Sample photo: adds size to the app, and people come with their own.
- Photos library browser, New from Clipboard, folders and favourites: separate features.
