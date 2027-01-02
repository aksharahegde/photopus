# Changelog

What people using Photopus will notice. Before 1.0, anything may still change, but edits you have saved should keep opening.

## Unreleased

- Undo and Redo are in the toolbar. After each one, a short message over the photo says what changed, such as "Undid Exposure · Subject, +0.85 → +0.40".
- History (the clock in the toolbar, or ⌥⌘Z) lists every change. Point at one to see the photo as it was then, and click to go there. What you went back past stays in the list until you change something.
- Remove This Change (the minus on a row in History, or Delete) takes out one change and keeps the later ones. Point at the minus to see the photo without it. What you changed again later stays as it is.
- You can still undo after going to another photo and back, or closing and reopening a window, until you quit Photopus.

## 1.7.2 (2 January 2027)

- Exporting a photo with many edits needs much less memory: about 3 GB at its highest instead of 5, for a 12-megapixel photo with five local edits.

## 1.7.1 (2 January 2027)

- Opening a second photo while another is open no longer crashes Photopus.
- Closing a window, or going to the next photo, while Auto is still looking no longer edits the photo you left.
- Photopus uses less memory: the models behind Auto, Sky and Lens Blur are freed after a minute without use, and a zoomed photo's full-size images while its window is in the Dock.

## 1.7 (2 January 2027)

- A histogram at the top of the Adjust tab, with a triangle at each end that lights when part of the photo is pure black or pure white. Show Clipping (J, or click a triangle) paints those parts blue and red on the photo, and it shows by itself while you drag Whites or Blacks. View ▸ Show Histogram hides it.
- Copy Edits and Paste Edits (⇧⌘C, ⇧⌘V) carry a look from one photo to another: the sliders, every local edit, Lens Blur, Black & White and Vignette, but not the crop. Subject, Sky and the others are found again on the new photo.
- Save as Preset…, in the Presets card and Image ▸ Presets, keeps your whole-photo sliders as a preset of your own, in a Mine group. Right-click one to delete it.
- Previous Photo and Next Photo (⌘[, ⌘]) go through the photos in a folder in the same window, in Finder's order.
- Before & After (Y, or the toolbar button that used to be Show Original) shows the original and your edits either side of a divider you drag. Holding M still shows the whole original.
- Resting the pointer on a preset shows it on the photo before you click.
- A row above the sliders says whether they change the whole photo or one edit, and switches between them.
- With no local edits yet, buttons under the list offer Subject, Background, Sky, Brush and the gradients. A mask that wasn't found says "(None Found)" in the menus.
- After an export, a message says where it went, with Show in Finder. Share, in the toolbar and the File menu, sends a JPEG of the edits to Messages, Mail, AirDrop or Photos, without its location.
- The zoom level shows at the bottom left of the photo; click it for Fit, 50%, 100% or 200%.
- Cancel and Done buttons in the Crop tab.
- Help ▸ Keyboard Shortcuts (⌘/) lists every key.

## 1.6 (2 January 2027)

- Dehaze below 0 adds haze by distance, from the depth map: the far hills fade and the near water stays clear, where before a pale wall in front got as much haze as the far ridge. The haze takes a tint from the far part of the photo, so it is bluish over a valley and warm at sunset. The first time a photo gets it, finding the depth takes a moment. Dehaze above 0 is unchanged. Edits you saved with negative Dehaze look different, the new way.

## 1.5 (2 January 2027)

- Describe an Edit (Image ▸ Describe an Edit…, ⌘K): type what you want, such as "make the sky bluer and the trees greener" or "darken the background a lot", and Photopus makes the edits: sliders for the whole photo, and Sky, Plants, Background and other edits for the parts you name. It is one undo step, and everything it sets is an ordinary slider you can move after. It uses Apple Intelligence on your Mac, and only your words, never the photo.

## 1.4 (2 January 2027)

- Plants, Buildings and Ground, in Add Edit: edit the trees and grass, the walls and roofs, or the sand, rock and roads on their own, with the same exact edges as Sky and Water. They never overlap the subject, the sky, the water or each other. The first such edit on a photo takes a moment longer while its edges are drawn. Edits that use them need this version or later.

## 1.3 (2 January 2027)

- Sky, Water and Land edits meet the subject and each other exactly. A strong Sky edit no longer leaves a light band around a boat or a roof, spills onto the tops of trees, or misses the shallows at the edge of a beach. Sky and water now follow branches, leaves and reflections, and no part of the photo gets two of these edits or none. The first time, macOS downloads a Vision model; until then, photos use the old outlines.
- Settings (⌘,), with an AI pane: connect Ollama, LM Studio, OpenAI, OpenRouter or any OpenAI-compatible vision model, and press Test to check it works. It is off until you choose one, and without one nothing leaves your Mac. Test answers several times faster with models that think first, such as many in Ollama. Nothing uses the provider yet.

## 1.2 (1 January 2027)

- Dehaze, in Detail: brings back the depth and colour that haze takes from distant hills, a city in smog or a misty shore. Negative adds haze. Auto sets it when the far part of a landscape is clearly hazier than the near part, and leaves fog that covers everything, pale sand and portraits alone. Edits that use Dehaze need this version or later.
- Presets, at the top of the Effects tab: 21 looks such as Vivid, Dramatic, Teal & Orange, Warm Film, Moody and Noir, each shown on your photo. An Amount slider sets how strong it is. A preset adds to the edits you already made and only moves sliders, so you can change anything after. Also in Image ▸ Presets.

## 1.1 (1 January 2027)

- Auto Crop, in the Crop tab: straightens a tilted horizon or wall and suggests a crop by the rules photographers use, such as the rule of thirds and room in front of a face. It keeps the whole photo when no crop is clearly better.
- Auto also straightens a photo you have not cropped, but only when it is sure. It still never crops.
- Auto measures the light inside your crop, and puts less warmth and tint on landscapes with people in them.
- Noise Reduction, in Detail. Auto sets it for photos with a sensor's colour speckles, such as night or high-ISO shots, and leaves clean photos alone.
- After Auto, an Amount slider at the top of the Adjust tab sets how strong its edit is, from none to all of it.
- Auto lifts a face in shadow, such as one against a bright window or under a hat, with a soft Face edit you can move or delete. Faces in even light are left as they are, whatever the skin tone.
- Auto knows the scene. It keeps snow bright and white, keeps night photos dark instead of bringing out noise, warms food a little, and fixes only the light of a scanned page.
- Auto learns your taste. If you keep making its edits brighter or warmer, or soften its darker background or cooler sky, it starts doing that on similar photos. Turn it off or make it forget in the Image menu. What it learns stays on your Mac.
- Auto removes a clear colour cast, such as the blue of shade or the orange of indoor bulbs, with Temperature and Tint. When it isn't sure, it leaves the colour alone, and it never cools a sunset. It now needs three separate guesses at the light's colour to agree, so it mistakes a cream wall or a yellow room for a cast less often.

## 1.0 (1 January 2027)

- The first stable version. Checked by hand on every screen and tried by people editing their own photos. Edits saved with earlier versions keep opening.

## 0.10 (1 January 2027)

- Auto: one click looks at the photo and makes the edits it needs, such as light, separate edits for the subject and background or for sky, water and land, lens blur and a vignette. They are ordinary edits, so you can change them or undo them all at once.
- Sky and Water masks, next to Subject and Background in Add Edit. Photos that use them need this version or later; Photopus 0.9 leaves their edits alone and says they are newer.
- A bar of icons above the Adjust sections: click one to open that section and scroll to it. A dot shows where you have changed something.
- Dragging sliders is smoother, most of all with several sections open and local edits.
- Cleaner edges for Subject, Background and lens blur in photos with very smooth areas, such as a clear sky.

## 0.9 (31 December 2026)

The first public version.

- Local edits with subject, background, brush and gradient masks
- Light, colour, colour grading, clarity and sharpening
- Lens blur, black & white, vignette and crop
- HDR photos: open, edit, view and export
- Export as JPEG, HEIF, PNG and 16-bit TIFF, without the location unless you turn it on
- A welcome screen with recent photos
- Edits are kept in one folder, and found again after a photo is renamed or moved
