# Jarvis Mac v1 Plan

## Goal

Build a personal Mac assistant that can:

1. Take voice input.
2. Respond with voice.
3. Open and close apps.
4. Run terminal commands.
5. Do web search.
6. Search local files.
7. Understand screenshots and the current screen.

The v1 should be practical, safe, and easy to evolve from one model provider to another, including OpenAI, Gemini, and other cloud models.

## Core Design Principles

1. Keep the intelligence layer separate from the Mac automation layer.
2. Treat every model as a pluggable provider behind a strict interface.
3. Prefer native OS APIs and explicit tools over brittle UI clicking whenever possible.
4. Use voice-first interaction, but keep a text debug mode for development.
5. Make unsafe actions require confirmation.
6. Build local-first where possible so private files and desktop state stay on-device.

## Recommended v1 Architecture

### 1. Frontend app

Use a native macOS app for:

- microphone capture
- speaker playback
- screen capture
- permission prompts
- a small chat/status UI
- wake button / push-to-talk / stop button
- showing what the agent is about to do

Best fit: SwiftUI app.

Why:

- it integrates cleanly with macOS permissions
- ScreenCaptureKit and Accessibility APIs are native
- app lifecycle and audio handling are simpler on the Mac

### 2. Local agent core

Run the orchestration layer as a local service or daemon.

Best fit: TypeScript or Python, with a strong preference for TypeScript if you want good API ergonomics and fast iteration.

This layer handles:

- conversation state
- tool routing
- provider abstraction
- safety checks
- retries and fallbacks
- logging
- file search indexing
- shell execution
- model selection

### 3. Provider adapters

Create one adapter per provider family:

- OpenAI adapter
- Gemini adapter
- later: Anthropic, local models, or other cloud models

Each adapter should expose the same internal interface:

- `transcribe_audio`
- `speak_text`
- `chat`
- `chat_with_tools`
- `vision_chat`
- `web_search`
- `file_search`
- `stream_response`

That way, the rest of the app never depends on provider-specific request shapes.

### 4. Tool execution layer

Do not let the model run commands directly.

The model should only be able to request structured actions. Your app validates the request, applies policy, and then executes it.

## Best Way To Implement Each Capability

### A. Voice input and voice output

#### Best approach

Use a two-stage or hybrid voice pipeline:

1. Speech-to-text or realtime audio transcription.
2. Agent reasoning.
3. Text-to-speech or realtime speech response.

For the highest quality and lowest latency, support a realtime voice path when the chosen provider supports it.

For providers that do not support true speech-to-speech, fall back to:

- local audio capture
- transcription
- model reasoning
- TTS playback

#### Why this is best

- It keeps the architecture portable across providers.
- It gives you a low-latency path when available.
- It avoids locking the whole assistant to one vendor.

#### Recommended implementation details

- Use push-to-talk in v1.
- Add wake word later, not first.
- Add voice activity detection only after the base pipeline works reliably.
- Keep transcripts in the log for debugging.
- Support interruption so the user can stop the assistant mid-response.

#### Provider notes

- OpenAI supports audio transcription, text-to-speech, and realtime multimodal sessions.
- Gemini supports Live API for real-time audio and also TTS and audio understanding.

#### Practical v1 choice

Use one model provider for speech I/O if it gives you the best latency, but do not bake that into the app. Wrap it behind a `SpeechProvider` interface.

### B. Open and close apps

#### Best approach

Use native macOS automation first, UI automation second.

Priority order:

1. LaunchServices / `open -a` for opening apps.
2. Apple Events / AppleScript / Scripting Bridge for scriptable apps.
3. Accessibility API for apps that expose UI elements.
4. GUI fallback only when no better route exists.

#### Why this is best

- `open -a` is reliable for app launch.
- Scriptable apps are far more stable than simulated clicks.
- Accessibility-based control is much less brittle than image-only automation.

#### Recommended implementation details

- Maintain an allowlist of apps you are willing to control.
- Map app names to bundle identifiers.
- Support:
  - open app
  - quit app
  - focus app
  - hide app
  - reopen app
- For close/quit, prefer graceful quit before force quit.
- If an app is unsaved or prompts for confirmation, ask the user before proceeding.

#### Best practice for v1

Implement app control as explicit tools:

- `open_app(name)`
- `close_app(name, mode)`
- `focus_app(name)`
- `toggle_app(name)`

This is much safer than asking the model to invent shell commands or arbitrary AppleScript.

### C. Terminal commands

#### Best approach

Use a structured command runner that executes validated shell commands in a controlled environment.

#### Why this is best

- It lets the assistant do real work.
- It keeps command execution observable.
- It is easier to secure than letting the model freeform a shell session.

#### Recommended implementation details

- Use a strict JSON schema for command requests.
- Require:
  - command
  - working directory
  - timeout
  - whether network is required
  - whether the command is destructive
- Stream stdout and stderr back to the model.
- Redact secrets from logs.
- Support safe defaults such as:
  - limited timeout
  - explicit cwd
  - no silent background jobs

#### Safety policy

Ask for confirmation before:

- deleting files
- modifying system settings
- installing packages globally
- running anything with `sudo`
- changing shell config files

#### Best practice for v1

Treat terminal execution as an explicit tool with a whitelist of safe patterns, not as a generic free-form capability.

### D. Web search

#### Best approach

Use provider-native web search when available, but keep it behind a common `WebSearchProvider` interface.

#### Why this is best

- native web tools often return grounded answers faster
- the provider can manage retrieval and citations
- the app stays portable if you switch models later

#### Recommended implementation details

- Support search query plus result fetch.
- Return:
  - title
  - URL
  - snippet
  - publication date when available
- Prefer search over the public web only when the task needs current information.
- For any factual response, keep source citations attached to the answer.

#### Best practice for v1

Use web search only when needed.

For everything else, let the model answer from conversation context or local file search.

### E. Local file search

#### Best approach

Build a hybrid local retrieval system.

Use both:

- lexical search for exact matches
- semantic search for meaning-based retrieval

#### Why this is best

- `rg` is unbeatable for exact search and fast source inspection.
- semantic search catches files where the wording differs.
- hybrid retrieval gives the best recall and precision for personal data.

#### Recommended implementation details

- Index:
  - filenames
  - file paths
  - file contents
  - metadata such as modification time and type
- Split large files into chunks.
- Rebuild or incrementally update the index on file changes.
- Keep per-file provenance so the model can cite exact paths.
- Exclude:
  - build artifacts
  - caches
  - secrets
  - binary blobs unless explicitly needed

#### Retrieval flow

1. Run lexical search for direct hits.
2. Run semantic search for concept matches.
3. Merge and rerank results.
4. Pass only the most relevant chunks to the model.

#### Best practice for v1

Do not rely on the model to "remember" your filesystem.

Give it a real index and a constrained retrieval tool.

### F. Screenshot understanding

#### Best approach

Use a multimodal vision model on top of high-quality screen capture, but do not depend on screenshots alone.

The best stack is:

1. Accessibility tree first.
2. Screenshot second.
3. OCR or image understanding only when needed.

#### Why this is best

- Accessibility data is structured and often more reliable than raw vision.
- Screenshots help when an app is not accessible or the layout is visual.
- Combining both reduces hallucination.

#### Recommended implementation details

- Capture the active display or active window using ScreenCaptureKit.
- Keep the screenshot small enough for fast inference, but clear enough to read text.
- Send a cropped region when you only need one area of the screen.
- Include:
  - active app name
  - window title
  - accessibility tree summary
  - screenshot image

#### Best practice for v1

Do not make screenshot understanding the primary control path.

Use it as a perception layer that informs the agent when the accessibility tree or structured app APIs are insufficient.

## Model-Portable Design

This part is the most important if you want to switch between OpenAI, Gemini, and other cloud models later.

### 1. Define a provider-neutral message format

Represent everything internally as:

- system instructions
- user messages
- assistant messages
- tool requests
- tool results
- audio input
- image input

Do not let provider-specific payloads leak into the rest of the app.

### 2. Normalize tool calls

Use one canonical tool-call schema internally:

- tool name
- tool arguments
- tool result
- tool status
- tool error

Then write adapters:

- OpenAI tool call format to internal format
- Gemini function call format to internal format
- future providers to internal format

### 3. Normalize multimodal support

All providers should map to the same abstract capabilities:

- text in
- text out
- audio in
- audio out
- image in
- tool calls
- structured output

If a provider cannot do one of those natively, the adapter can emulate it with a fallback pipeline.

### 4. Normalize structured output

Every task that matters should return JSON from the model.

Examples:

- `intent`
- `confidence`
- `tool_calls`
- `clarifying_question`
- `final_answer`

That makes orchestration deterministic and provider-agnostic.

### 5. Normalize streaming

Your app should not care whether a provider streams:

- tokens
- audio chunks
- partial tool calls

Convert all of it into one internal event stream.

## Recommended v1 System Flow

1. User presses a mic button or uses a hotkey.
2. App records audio.
3. Audio is transcribed or handled in realtime.
4. Orchestrator interprets intent.
5. If the task is simple, answer directly.
6. If a tool is needed, emit a structured tool request.
7. Policy engine checks the action.
8. Tool runs.
9. Tool result returns to the model.
10. Model produces the final answer.
11. TTS plays the response.
12. Logs and artifacts are stored for review.

## Safety Rules For V1

1. Require confirmation for destructive terminal actions.
2. Require confirmation before quitting apps that might lose unsaved work.
3. Restrict app control to an allowlist.
4. Restrict shell commands to a controlled runner.
5. Redact secrets from logs and from model context.
6. Never send full private files unless the user explicitly asked for them.
7. Make screen capture permission explicit.
8. Add a manual stop button and a keyboard interrupt.

## Suggested Tech Stack

### Best practical stack

- macOS app: SwiftUI
- screen capture: ScreenCaptureKit
- app automation: Apple Events, AppleScript, Accessibility API
- assistant core: TypeScript
- local file search: hybrid index with lexical search plus embeddings
- audio: system audio capture plus provider TTS
- storage: local SQLite for metadata and logs

### Why this stack

- Swift is best for macOS integration.
- TypeScript is convenient for model/provider orchestration.
- SQLite is simple and durable for local state.

## Step-By-Step Implementation Plan

### Phase 0: Define the contract

1. Write the canonical tool schemas.
2. Define internal message and event formats.
3. Define provider adapter interfaces.
4. Define the safety policy.
5. Define what v1 can and cannot do.

Deliverable:

- a shared types file for the whole project

### Phase 1: Build the local shell of the app

1. Create the SwiftUI macOS app.
2. Add microphone permission handling.
3. Add screen-recording permission handling.
4. Add accessibility permission guidance.
5. Add a minimal chat and status UI.
6. Add push-to-talk and stop controls.

Deliverable:

- a working desktop shell with permissions and UI

### Phase 2: Add the voice loop

1. Implement audio capture.
2. Implement transcription.
3. Implement model response streaming.
4. Implement TTS playback.
5. Add interruption handling.
6. Add text fallback if voice fails.

Deliverable:

- speak in, speak out loop

### Phase 3: Add app control

1. Implement open app.
2. Implement quit app.
3. Implement focus app.
4. Implement app allowlisting.
5. Add confirmation for risky app close actions.
6. Add fallback accessibility or AppleScript control for scriptable apps.

Deliverable:

- can control basic apps reliably

### Phase 4: Add terminal execution

1. Implement a structured command request schema.
2. Add a command executor.
3. Add streaming stdout and stderr.
4. Add command approval prompts.
5. Add timeout and cancellation support.
6. Add command history and logs.

Deliverable:

- safe terminal tool with observable output

### Phase 5: Add web search

1. Implement a search adapter.
2. Return source metadata.
3. Add citations to final answers.
4. Support search only when the assistant decides it needs fresh information.
5. Cache popular results briefly to reduce cost.

Deliverable:

- grounded web answers with sources

### Phase 6: Add file search

1. Build a file indexer.
2. Add file watching and incremental updates.
3. Add lexical search.
4. Add semantic search.
5. Add reranking.
6. Add path and snippet citations.

Deliverable:

- fast search across local files

### Phase 7: Add screenshot understanding

1. Capture active window or display.
2. Summarize accessibility context.
3. Send screenshots to the vision-capable provider.
4. Add UI understanding prompts.
5. Add region cropping for precision.
6. Add a safe review step before any UI action.

Deliverable:

- can interpret what is on the screen and describe it back

### Phase 8: Add the model router

1. Implement OpenAI adapter.
2. Implement Gemini adapter.
3. Add a default provider config.
4. Add provider failover rules.
5. Add test cases that run against multiple providers.

Deliverable:

- provider switching without rewriting the app

### Phase 9: Add observability and evaluation

1. Log every user request.
2. Log every tool request and tool result.
3. Log model latency and tool latency.
4. Create a small benchmark suite:
   - open app
   - quit app
   - simple shell command
   - file lookup
   - web search
   - screenshot reading
5. Measure success rate and time-to-completion.

Deliverable:

- a measurable assistant instead of a black box

## Suggested v1 Milestone Order

1. Voice in and voice out.
2. App open and close.
3. Safe shell execution.
4. Web search.
5. Local file search.
6. Screenshot understanding.
7. Model provider switching.

This order gives you a usable assistant early while keeping the hardest parts safe and incremental.

## What To Avoid In v1

1. Fully autonomous mouse control as the main control path.
2. Unrestricted shell access.
3. Hidden background automation without confirmation.
4. Hard-coding the project to a single model vendor.
5. Building a huge memory system before the core loop works.
6. Relying on screenshots alone for app control.

## Research Basis

Official docs and source material used for this plan:

- OpenAI Responses API, tools, structured outputs, web search, file search, and realtime audio: https://platform.openai.com/docs/quickstart/make-your-first-api-request
- OpenAI audio transcription and text-to-speech API: https://platform.openai.com/docs/api-reference/audio/voice-consent-list
- OpenAI realtime API: https://platform.openai.com/docs/api-reference/realtime
- Gemini function calling and tools: https://ai.google.dev/gemini-api/docs/function-calling
- Gemini tools overview and structured output: https://ai.google.dev/gemini-api/docs/tools
- Gemini Google Search grounding: https://ai.google.dev/gemini-api/docs/google-search
- Gemini file search: https://ai.google.dev/gemini-api/docs/file-search
- Gemini computer use: https://ai.google.dev/gemini-api/docs/computer-use
- Gemini live API: https://ai.google.dev/gemini-api/docs/live-api/get-started-sdk
- Apple Scriptable app automation: https://developer.apple.com/library/archive/documentation/LanguagesUtilities/Conceptual/MacAutomationScriptingGuide/index.html
- Apple AXUIElement and Accessibility APIs: https://developer.apple.com/documentation/applicationservices/axuielement_h
- Apple ScreenCaptureKit: https://developer.apple.com/documentation/ScreenCaptureKit
- Apple Scripting Bridge: https://developer.apple.com/documentation/scriptingbridge

## Final Recommendation

For a strong v1, build the assistant around:

- native macOS permissions and capture
- structured tool calling
- a provider-neutral model adapter layer
- hybrid local search
- accessibility-first app control
- screenshot understanding as a fallback, not the default

That gives you a real Jarvis-style foundation without locking the project to one AI provider.
