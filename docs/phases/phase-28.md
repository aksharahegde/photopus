# Phase 28: AI provider settings

**Goal:** A Settings window (⌘,) where you can connect Photopus to any OpenAI-compatible vision model: a local one (Ollama, LM Studio) or a remote one (OpenAI, OpenRouter, anything else with the same API). You choose a provider, check or change its URL, add an API key if it needs one, pick a model, and press Test to see whether it works. Nothing else uses the provider yet. Phase 29 adds **Scan with AI**, which uses it for scene parts and Auto advice.

Done. Built and tested; see **What building changed**. Decided with the user on 1 January 2027: any URL with a warning when it is remote; scene parts and Auto advice (in Phase 29); the scan runs only when asked; presets plus Custom.

## Why

Phase 27 measured that DETR and Vision find the parts of a scene well but can only name DETR's fixed ~130 kinds of things, and can't tell when a part shouldn't be there. A local 9B vision model (Qwen 3.5 based, in Ollama) named and boxed every part of the test photos, with any name ("awning", "boats"), and judged whether a photo had sky. It took 13 s per photo warm and 48 s cold, so it can't be the default: it is an extra the user asks for. See phase-27.md, "What measuring changed".

## What changes for the user

- **Photopus ▸ Settings… (⌘,)** opens a window with one pane, **AI**. Until now there was no Settings window (design.md: "No Settings window in v1. Nothing needs one."). design.md is updated.
- **Off by default.** Without a provider, Photopus works exactly as today and never touches the network.
- **Photos leave the Mac only if the user sets a remote provider and asks for a scan.** The Settings pane says so in words while a remote URL is set. This phase sends no photos at all: Test sends a small made-up picture.

## Design

### The pane

```text
AI
  Provider     [ Off | Ollama | LM Studio | OpenAI | OpenRouter | Custom ]
  URL          http://localhost:11434/v1            (filled in by the provider, can be edited; Custom starts empty)
  API key      ••••••••••••                         (optional; "Not needed for Ollama" as the hint on local providers)
  Model        [ mimo-v2.6            ▾ ] ↻          (the provider's list from /models, or type a name)
  [ Test ]     ✓ Works: mimo-v2.6 read the test picture in 2.1 s
  ⚠ Photos you scan are sent to api.openai.com, at most 1024 px. Edits stay on this Mac.   (only for a remote URL)
```

| Provider | URL filled in |
|---|---|
| Ollama | `http://localhost:11434/v1` |
| LM Studio | `http://localhost:1234/v1` |
| OpenAI | `https://api.openai.com/v1` |
| OpenRouter | `https://openrouter.ai/api/v1` |
| Custom | empty |

- Changing the provider fills in the URL only if the user hasn't edited it, and never clears a key or model the user typed.
- **Model list:** `GET {url}/models`, the standard `{"data": [{"id": …}]}`. Ollama, LM Studio, OpenAI and OpenRouter all answer it. It is fetched when the URL or key changes (debounced) and by ↻. The field always takes free text, because some providers list hundreds of models and some list none.
- **Test** sends one chat request: a 64 × 64 picture made in code (blue top, green bottom) and "Reply only with JSON: {\"top\": colour, \"bottom\": colour}". It passes if the answer parses and names blue and green. That checks, in one go, that the URL answers, the key is accepted, the model exists, **it accepts images**, and it returns JSON. The time taken is shown, since a local model's first answer includes loading it.

### Local or remote

- **Local:** `localhost`, `127.0.0.0/8`, `::1`, `*.local`, and private ranges (`10/8`, `172.16/12`, `192.168/16`, `fc00::/7`). So Ollama on another Mac at home counts as local.
- **Remote:** everything else. It shows the warning above, and **must be `https`**: an API key or a photo over plain `http` across the internet is refused with a message. App Transport Security enforces the same thing anyway. Info.plist gains `NSAppTransportSecurity ▸ NSAllowsLocalNetworking = YES`, so plain `http` to local providers works.
- The check runs on the URL's host. A name like `myserver.example.com` is remote even if it points at a home server. Safe side.

### Stored where

| Value | Where | Why |
|---|---|---|
| Provider, URL, model | `UserDefaults` (`ai.provider`, `ai.url`, `ai.model`), like the inspector's sections | Not secret |
| API key | **Keychain**, a generic password: service `Photopus AI`, account = the URL's host | Secret. One key per host, so switching between OpenAI and OpenRouter keeps both |

Nothing AI-related goes in `.photopus` edits files in this phase.

### The client

```text
AIProvider            struct: kind, url, model, key lookup; `isRemote`; Codable settings without the key
AIClient              async, URLSession, no other dependency
  models()            GET  {url}/models                         → [String]
  ask(prompt, image)  POST {url}/chat/completions
                        messages: [{role: user, content: [{type: text}, {type: image_url, image_url: {url: data:image/jpeg;base64,…}}]}]
                        response_format: {type: json_object}, temperature: 0
                        Authorization: Bearer <key>, only if there is a key
                      → the reply's text, and the JSON object in it
                      if the provider rejects response_format (HTTP 400 naming it), retry once without it and take the
                      first {…} in the text, with or without a ``` fence
  timeout             120 s; cancellable
  errors              plain words: can't connect ("Is Ollama running?"), key refused (401/403), model not found (404),
                      model can't read pictures, reply wasn't JSON, too slow
```

- No extra headers and no telemetry. OpenRouter's optional `HTTP-Referer` and `X-Title` are left out, so nothing identifies the user.
- Images are JPEG, at most 1024 px on the long edge. Phase 29 uses the same path for real photos, without their metadata (no location).

### Files

- `Photopus/AI/AIProvider.swift`, `Photopus/AI/AIClient.swift`, `Photopus/AI/Keychain.swift` (about 40 lines over `SecItem*`)
- `Photopus/UI/SettingsView.swift`, plus a `Settings { SettingsView() }` scene in `PhotopusApp`
- Info.plist: `NSAllowsLocalNetworking`
- Docs: prd.md's "Privacy: Everything runs on the Mac" becomes "Everything runs on the Mac, unless you connect a remote AI provider and scan a photo". SECURITY.md's "It has no networking code" is rewritten to say exactly what is sent, when, and where. design.md gains the Settings pane. README gets a short "AI provider (optional)" section.

## Tests

- `AIProviderTests`:
  - local or remote for a table of URLs (localhost, 127.0.0.1, [::1], 192.168.1.20, 10.0.0.5, mac.local, api.openai.com, openrouter.ai, 172.32.0.1 is remote);
  - a remote `http` URL is refused;
  - a provider preset fills in the URL only while it is unedited.
- `AIClientTests`, over a stub `URLProtocol`, with no network:
  - the request body matches the OpenAI format (text and image parts, `response_format`, no auth header without a key);
  - it parses `/models` in OpenAI's and Ollama's shapes;
  - it takes JSON from a plain reply, a fenced reply and one with text around it;
  - it retries without `response_format` on a 400 that names it;
  - it maps 401, 404, a timeout and "connection refused" to their messages.
- `KeychainTests`: save, read, replace and delete a key under a test service name.
- **By hand:** Test passes with Ollama `mimo-v2.6` and `bonsai-2` (both on this Mac); it fails with a clear message when Ollama is stopped, with a text-only model, and with a wrong key; OpenAI or OpenRouter with a real key if one is available.
- `SecurityTests` stay green. Add one: with the provider Off, opening, editing and exporting a photo makes no network request (stub `URLProtocol` counts zero).

## Keychain and ad-hoc signing

The user accepted on 1 January 2027 that macOS may ask once after an update before a new ad-hoc-signed build can read a saved key. README says so. A file in Application Support stays the fallback if the prompts become a nuisance.

## What building changed

- **Live, against Ollama 0.40 on this Mac:** `mimo-v2.6` passed Test in 10.8 s and `bonsai-2` in 7.7 s. Both are thinking models, so most of that time is thinking about a 64 px picture. Failures came out in words:
  - an embedding model: "The provider said: "mxbai-embed-large" does not support chat";
  - a made-up model name: "doesn't know this URL or model";
  - a port with nothing on it: "Is Ollama running?";
  - OpenAI without a key: "refused the API key".
- **The model list also accepts `{"models": […]}`**, as well as OpenAI's `{"data": […]}`.
- **A `</think>` block is skipped** before looking for the JSON, because a thinking model may put its reasoning in the answer.
- **The no-network test** counts `AIClient.requestsSent` around opening, editing with a Sky mask, and exporting a photo. AIClient is the only code that sends anything.
- **No `reasoning_effort` or `think: false` is sent.** They would make local thinking models faster, but they aren't part of the common API and OpenAI refuses them on some models. Phase 29 can revisit this if scans are too slow.

## Deferred

**To Phase 29, Scan with AI** (needs this phase and Phase 27's scene map):
- **Image ▸ Scan with AI** (only when a provider is set) sends the photo, at most 1024 px with no metadata, and asks for one JSON reply:
  - the parts, with a name, one of Photopus's kinds (sky, water, plants, ground, buildings, people, other) and a box. The boxes seed Vision's segmenter, which draws the exact edges; parts DETR missed are added and parts the model says aren't there are dropped;
  - **Auto advice**, as hints Auto already understands, never slider values: the kind of photo (portrait, subject, landscape, other), its scenes (night, snow, food, sunset, document) and the sky (blue, cloud, sunset, night), each with a confidence. They join `AutoFacts.labels` and are weighed like Vision's labels, so Auto's rules stay the same and testable.
- The reply is kept with the photo's edits, so a scan isn't repeated, and the photo still opens the same without a provider.
- Progress, Cancel, and what happens if the reply is late or wrong.

**Later:**
- Apple's Foundation Models as a built-in provider. It can name parts and judge scenes but returns no boxes, so it could do the Auto advice half only.
- Several saved providers to switch between. One is enough to start.
- Streaming, and image detail settings for remote providers.
