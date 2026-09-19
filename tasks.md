# Jarvis Mac v1 Tasks

This file breaks the implementation plan into agent-executable tasks.

## Working Rules

1. Follow tasks in order unless a later task is clearly blocked on missing infrastructure.
2. Keep every task small enough to complete in one focused pass.
3. Prefer native macOS APIs and explicit tool boundaries over brittle automation.
4. Keep provider-specific logic behind adapters.
5. Require confirmation for destructive or risky actions.
6. Add tests or verification steps whenever a task changes behavior.

## Phase 0: Project Contract

### 0.1 Define the core domain model

- Create shared types for messages, tool calls, tool results, audio events, image events, and assistant responses.
- Define a provider-neutral event format for streaming updates.
- Define a standard error shape for tool and provider failures.
- Add a small README section or comment block explaining the contract.

### 0.2 Define the tool schema

- Define the internal schemas for:
  - `open_app`
  - `close_app`
  - `focus_app`
  - `run_command`
  - `web_search`
  - `file_search`
  - `capture_screen`
  - `analyze_screen`
- Mark required fields, optional fields, and safety flags.
- Add validation for tool arguments.

### 0.3 Define the safety policy

- Write the first version of the policy engine rules.
- Classify actions into:
  - allowed
  - require_confirmation
  - blocked
- Include explicit rules for:
  - shell commands
  - app quitting
  - file deletion
  - package installs
  - screen capture permissions

### 0.4 Define provider interfaces

- Create abstract interfaces for:
  - transcription
  - text-to-speech
  - chat
  - tool-calling chat
  - vision chat
  - web search
  - file search
  - streaming
- Ensure every provider adapter must satisfy the same interface.

### 0.5 Initialize project structure

- Create the initial folders for:
  - app UI
  - agent core
  - providers
  - tools
  - storage
  - tests
- Add a bootstrap entrypoint for the local agent core.
- Add a bootstrap entrypoint for the macOS app.

## Phase 1: macOS App Shell

### 1.1 Create the SwiftUI app

- Create the macOS app target.
- Add a minimal window with:
  - push-to-talk button
  - stop button
  - status area
  - transcript area
  - action preview area

### 1.2 Add permissions flow

- Add microphone permission handling.
- Add screen recording permission handling.
- Add accessibility permission guidance.
- Show clear UI states when permissions are missing.

### 1.3 Add app state management

- Add an app state store for:
  - recording state
  - listening state
  - speaking state
  - tool execution state
  - current provider
  - current safety prompt
- Wire the state to the UI.

### 1.4 Add hotkeys and stop control

- Add a global hotkey or local keyboard shortcut for push-to-talk.
- Add an emergency stop action that interrupts audio and cancels pending tool execution.

### 1.5 Verify the shell

- Confirm the app launches cleanly.
- Confirm permissions prompts appear.
- Confirm the UI updates when the app state changes.

## Phase 2: Voice Loop

### 2.1 Implement audio capture

- Capture microphone input from the macOS app.
- Buffer audio into a format the selected provider can accept.
- Support push-to-talk recording first.

### 2.2 Implement transcription

- Add a transcription adapter.
- Send recorded audio to the provider.
- Store the transcript in the conversation log.
- Return the transcript to the orchestrator.

### 2.3 Implement assistant response generation

- Send transcript text to the model.
- Receive a text response or tool call.
- Stream partial text to the UI if supported.

### 2.4 Implement text-to-speech

- Add a TTS adapter.
- Convert final assistant text into spoken audio.
- Play audio back through the Mac speaker.

### 2.5 Add interruption support

- Stop playback when the user presses stop.
- Stop recording when the user cancels.
- Cancel in-flight requests where possible.

### 2.6 Add text fallback

- If voice playback fails, show the text response in the UI.
- If transcription fails, surface the error clearly and let the user retry.

### 2.7 Verify the loop

- Speak a simple prompt.
- Confirm it is transcribed correctly.
- Confirm the assistant replies in voice.
- Confirm playback can be interrupted.

## Phase 3: App Control

### 3.1 Implement app discovery

- Resolve app names to bundle identifiers.
- Support a configurable allowlist.
- Keep a cached list of known apps.

### 3.2 Implement open app

- Launch apps through the safest native route available.
- Fall back to shell `open -a` only when needed.
- Return clear success or failure states.

### 3.3 Implement close app

- Prefer graceful quit.
- Add force quit only as a separate explicit mode.
- Require confirmation when the app may have unsaved work.

### 3.4 Implement focus and hide

- Bring an app to the foreground.
- Hide an app when requested.
- Verify the target app is actually active afterward.

### 3.5 Add app control policy

- Deny control of apps outside the allowlist.
- Require confirmation for risky app close actions.
- Log every app action.

### 3.6 Verify app control

- Test with a few simple apps.
- Confirm open, focus, hide, and quit all work.

## Phase 4: Terminal Execution

### 4.1 Implement the command schema

- Define a structured request format for shell commands.
- Include:
  - command string
  - cwd
  - timeout
  - network required flag
  - destructive flag
  - expected output mode

### 4.2 Implement the command runner

- Execute commands in a controlled process wrapper.
- Capture stdout and stderr separately.
- Capture exit codes and duration.
- Support cancellation and timeout.

### 4.3 Add safety gates

- Require confirmation for destructive commands.
- Require confirmation for `sudo`.
- Require confirmation for global installs and shell config edits.
- Block unsafe commands by policy.

### 4.4 Add logging and redaction

- Log command metadata.
- Redact likely secrets from logs.
- Store command output for later review.

### 4.5 Add terminal response handling

- Feed command results back into the agent.
- Let the model summarize output or request a follow-up command.

### 4.6 Verify terminal execution

- Run a harmless command.
- Run a directory listing.
- Run a command that times out.
- Confirm safety gating works.

## Phase 5: Web Search

### 5.1 Implement the web search adapter

- Add a provider-neutral search interface.
- Implement the first provider-backed search path.
- Return structured results with titles, URLs, snippets, and dates when available.

### 5.2 Add citation handling

- Preserve source metadata in the agent state.
- Attach citations to answers that use web results.

### 5.3 Add search decision logic

- Decide when the assistant should search instead of answering from context.
- Prefer search for current events, recent docs, and live facts.

### 5.4 Add caching

- Cache frequent search results briefly.
- Avoid repeating identical searches unnecessarily.

### 5.5 Verify web search

- Search for a current topic.
- Confirm citations appear.
- Confirm the assistant does not search when it does not need to.

## Phase 6: Local File Search

### 6.1 Define the file index scope

- Choose which folders to index.
- Exclude build artifacts, caches, and secrets.
- Decide how to handle binary files.

### 6.2 Build the file indexer

- Index filenames.
- Index file paths.
- Index file contents.
- Store metadata such as modification time and type.

### 6.3 Add file watching

- Detect file creation, updates, and deletions.
- Update the index incrementally.
- Rebuild the index when needed.

### 6.4 Add lexical search

- Add exact search over filenames and content.
- Use fast local search for direct matches.

### 6.5 Add semantic search

- Chunk documents.
- Create embeddings for chunks.
- Store vectors for retrieval.

### 6.6 Add reranking and citations

- Merge lexical and semantic results.
- Rerank by relevance.
- Return path-level and snippet-level citations.

### 6.7 Verify file search

- Index a small folder.
- Search for exact terms.
- Search for related concepts.
- Confirm the assistant can cite the file path it used.

## Phase 7: Screenshot Understanding

### 7.1 Add screen capture

- Capture the active window or full display.
- Request screen recording permission if needed.
- Produce images the model can inspect.

### 7.2 Add accessibility context extraction

- Read the active app name.
- Read the window title.
- Extract the accessibility tree summary where available.

### 7.3 Add vision analysis

- Send screenshots plus context to the vision-capable provider.
- Ask for structured screen understanding output.
- Capture text, visible controls, and notable UI state.

### 7.4 Add region cropping

- Support screenshot cropping for focused questions.
- Allow the agent to inspect a specific UI area.

### 7.5 Add safe UI review

- Require a review step before any UI automation action based on a screenshot.
- Avoid using screenshot-only control when accessibility data exists.

### 7.6 Verify screenshot understanding

- Capture a screen image.
- Confirm the assistant can describe visible content.
- Confirm the assistant can identify the active app or window.

## Phase 8: Model Provider Routing

### 8.1 Implement the provider registry

- Register OpenAI as a provider.
- Register Gemini as a provider.
- Add room for future providers.

### 8.2 Implement provider configuration

- Allow provider selection from config.
- Allow model selection per task type.
- Add defaults for chat, voice, vision, and search.

### 8.3 Normalize tool calling

- Convert provider-specific tool calls into the internal tool schema.
- Convert tool results back into provider-compatible responses.

### 8.4 Normalize streaming

- Convert streaming text and audio events into one internal event stream.
- Keep the UI independent of provider-specific event formats.

### 8.5 Add fallback rules

- If a provider cannot handle a task type, fall back to a supported provider or a local pipeline.
- Preserve the user experience even when one provider fails.

### 8.6 Verify provider switching

- Run the same prompt against two providers.
- Confirm the tool flow still works.
- Confirm the app does not need code changes to switch providers.

## Phase 9: Observability and Evaluation

### 9.1 Add structured logging

- Log user requests.
- Log model requests.
- Log tool calls.
- Log tool results.
- Log latency and failures.

### 9.2 Add transcript and artifact storage

- Store transcripts locally.
- Store tool outputs locally.
- Store screenshots or references only when needed.

### 9.3 Add evaluation cases

- Create test cases for:
  - voice transcription
  - voice response
  - open app
  - close app
  - command execution
  - web search
  - file search
  - screenshot understanding

### 9.4 Add success metrics

- Track success rate.
- Track time to first response.
- Track time to task completion.
- Track failure modes by task type.

### 9.5 Verify observability

- Confirm logs make failures diagnosable.
- Confirm evaluation cases can be rerun.

## Recommended Build Order

1. Phase 0: Project contract
2. Phase 1: macOS app shell
3. Phase 2: Voice loop
4. Phase 3: App control
5. Phase 4: Terminal execution
6. Phase 5: Web search
7. Phase 6: Local file search
8. Phase 7: Screenshot understanding
9. Phase 8: Model provider routing
10. Phase 9: Observability and evaluation

## Definition of Done for v1

- The assistant can take voice input and speak back.
- The assistant can open and close allowed apps.
- The assistant can run safe terminal commands.
- The assistant can search the web.
- The assistant can search local files.
- The assistant can understand screenshots and describe the screen.
- The assistant can switch between model providers with minimal code changes.
- The assistant logs actions clearly and respects safety confirmations.
