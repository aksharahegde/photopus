# Contributing

## Report a bug

Open an issue with:

- what you did, what happened and what you expected
- the Photopus version (Photopus > About Photopus), macOS version and Mac model
- the photo's format and size, and the camera if it is a RAW file
- after a crash, the newest report that starts with Photopus, from Console > Crash Reports

**Issues are public.** Photos often hold the place they were taken, and crash reports can hold your user name and file names. Remove what you do not want to share.

For a security problem, follow [SECURITY.md](SECURITY.md) instead.

## Suggest a change

For anything bigger than a small fix, open an issue first. The app is small on purpose: [docs/prd.md](docs/prd.md) lists what is out of scope.

## Set up

Follow "Build it" in the [README](README.md).

| Folder | What is in it |
|---|---|
| `Photopus/App` | Windows, menus and toolbar |
| `Photopus/UI` | The canvas, inspector, export sheet and welcome screen |
| `Photopus/Model` | The edits, undo, and saving them |
| `Photopus/Masks` | Subject, depth, brush and gradients |
| `Photopus/Render` | Opening, drawing and exporting |
| `Photopus/Kernels` | Metal code |
| `Prototypes` | Experiments from before the app. Not part of it |

New files in `Photopus/` and `PhotopusTests/` join the project by themselves.

## Test

```sh
./scripts/test.sh
```

This takes about a minute. Leave the mouse alone meanwhile: some tests open windows and send clicks. The full output is in `build/most.log` and `build/alone.log`.

The tests make their own photos. To also run them on real ones, point to a folder with a few JPEG, HEIC or RAW files:

```sh
TEST_RUNNER_PHOTOPUS_TEST_PHOTOS=~/Pictures/test-photos ./scripts/test.sh
```

Keep that folder outside Documents, Desktop and Downloads, or macOS stops the tests to ask for permission. Some of these tests were written for one set of photos and may not suit yours. Never commit photos.

## Rules that keep edits safe

- The original photo is never written to.
- Preview and export use the same steps. If you add an effect, add it to the test that compares them.
- Sizes and positions are stored as fractions of the photo, never as pixels.
- Values above 1.0 are HDR highlights. Do not use filters that cut them off.
- Edits files from older versions must keep opening. A file from a newer version is refused and never overwritten.
- Check values read from a file before using them.

## Pull requests

- One change per pull request, without unrelated clean-up.
- Add a test if you change behaviour, and run all tests.
- Add a line to [CHANGELOG.md](CHANGELOG.md) if people using the app will notice.
- For anything visible, add a screenshot with a photo you may share.

Your contribution is published under the project's [MIT licence](LICENSE).
