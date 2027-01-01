# Security

## Report a problem

Please do not open a public issue. On GitHub, go to this repository's **Security** tab and choose **Report a vulnerability**. Only the maintainer sees it.

Include the steps, the version, and the file that causes it if there is one. One person looks after Photopus in their spare time, so there is no promised reply time.

Only the newest version gets fixes.

## What matters most

Photopus opens files that may come from strangers. These are the reports that help most:

- a photo that runs code, or makes the app read or write other files
- an edits file (`.photopus`) that does the same
- an export that contains the location, or other personal details, when it should not

A file that only crashes the app is a normal bug, unless you think it can do more.

## What the app does

- It accepts a fixed list of common image formats plus RAW, and limits the file size and number of pixels.
- It checks values read from edits files.
- The packaged app uses the hardened runtime and extra memory protections.
- It collects nothing. Its only networking code is the optional AI provider in Settings, which is off until you set one:
  - Test sends a 64-pixel picture made in code, never one of your photos.
  - A provider outside your Mac and home network must use `https`, and Settings warns that photos go to it. API keys are kept in the Keychain.
  - No extra headers and no telemetry. Nothing identifies you to the provider beyond your API key.
- Describe an Edit uses Apple's on-device Foundation Models. Only the words you type go to it, not the photo, and nothing leaves your Mac.
- The first time Photopus looks for sky or water, macOS downloads Apple's segmentation model for Vision. That is Apple's own download, like other system models, and it sends no photo.

## What it does not do

- **It is not sandboxed.** If a harmful file did take over the app, it could reach what your user account can reach, within the limits macOS sets.
- **It is not notarised.** Apple has not checked it. Build it yourself, or only use a copy from a source you trust.
- macOS decodes the photos. A flaw there is fixed by a macOS update, not by Photopus.
