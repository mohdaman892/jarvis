import AVFoundation
import AppKit
import Speech
import SwiftUI

@main
struct JarvisMacApp: App {
    @StateObject private var model = AssistantViewModel()
    var body: some Scene {
        WindowGroup { ContentView().environmentObject(model).frame(minWidth: 680, minHeight: 520) }
        .commands { CommandGroup(after: .appInfo) { Button("Stop Jarvis") { model.stop() }.keyboardShortcut(.escape, modifiers: []) } }
    }
}

@MainActor
final class AssistantViewModel: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
  private enum ResumeListeningMode { case wakeWord, activeSession, continuous, none }

  @Published var transcript = ""
  @Published var response = ""
  @Published var status = "Initializing..."
  @Published var actionPreview = "No action pending"
  @Published var providerID = ProcessInfo.processInfo.environment["JARVIS_PROVIDER"] ?? "local"
  @Published var isRecording = false
  @Published var isSpeaking = false
  @Published var isAwake = false
  @Published var isReady = false
  @Published var isContinuousMode = false
  @Published var isAwakeSession = false
  @Published var isHindiMode = false
  @Published var needsMicrophone = false
  @Published var needsSpeech = false
  @Published var needsScreenRecording = false
  @Published var liveLogs: [String] = []
  private let voice = VoiceController()
  private let speaker = AVSpeechSynthesizer()
  private let backend = BackendClient()
  private var responseTask: Task<Void, Never>?
  private var silenceTask: Task<Void, Never>?
  private var requestCounter = 0
  private var currentRequestID = 0
  private var wakeListeningSuspended = false
  private var resumeListeningMode: ResumeListeningMode = .wakeWord
  private var isProcessingRequest = false
  private var skipNextSpeechResume = false
  private var speakStartedAt: Date?
  private var speakTask: Task<Void, Never>?
  private var interruptMonitorTask: Task<Void, Never>?
  private var awakeSessionTask: Task<Void, Never>?
  private var currentSpokenText = ""
  private var lastScheduledTranscript = ""
  private var listenDeadlineTask: Task<Void, Never>?
  private var pendingSpeakUtterances = 0

  private static var englishLocale: Locale {
    if let raw = ProcessInfo.processInfo.environment["JARVIS_SPEECH_LOCALE"], !raw.isEmpty {
      return Locale(identifier: raw)
    }
    return Locale(identifier: "en-IN")
  }

  private static var hindiLocale: Locale {
    if let raw = ProcessInfo.processInfo.environment["JARVIS_HINDI_LOCALE"], !raw.isEmpty {
      return Locale(identifier: raw)
    }
    return Locale(identifier: "hi-IN")
  }

  private static var wakeLocale: Locale { englishLocale }

  /// Hindi mode replies in Hindi, but STT stays on en-IN so Hinglish (mixed Hindi + English) is captured.
  private var listeningLocale: Locale { Self.englishLocale }

  private var ttsLanguageCode: String {
    (isHindiMode ? Self.hindiLocale : Self.englishLocale).identifier.replacingOccurrences(of: "_", with: "-")
  }

  private static let wakeWordVariants = ["jarvis", "जार्विस", "जारvis", "जारविस"]

  private static let continuousStartPhrases = [
    "start continuous chat", "continuous chat mode", "let's chat", "lets chat",
    "conversation mode", "start chatting", "chat mode"
  ]
  private static let continuousEndPhrases = [
    "stop chatting", "end conversation", "exit chat mode", "stop continuous chat",
    "end chat mode", "stop conversation", "exit continuous chat"
  ]
  private static let sleepPhrases = [
    "go to sleep jarvis", "go to sleep", "sleep jarvis", "goodbye jarvis",
    "good night jarvis", "goodnight jarvis", "stop listening jarvis", "stand down jarvis"
  ]
  private static let hindiModeStartPhrases = [
    "start hindi mode", "hindi mode on", "enable hindi mode", "hindi mode",
    "chat in hindi", "speak hindi", "talk in hindi", "respond in hindi", "answer in hindi",
    "switch to hindi", "hindi mein baat", "hindi mein baat karo", "hindi me baat karo",
    "hindi mein jawab", "hindi me jawab do"
  ]
  private static let hindiModeEndPhrases = [
    "english mode", "stop hindi mode", "exit hindi mode", "disable hindi mode",
    "switch to english", "talk in english", "speak english", "respond in english",
    "english mein baat", "english me baat karo", "band karo hindi"
  ]

  private var awakeSessionDuration: TimeInterval {
    if let raw = ProcessInfo.processInfo.environment["JARVIS_AWAKE_SECONDS"], let value = Double(raw), value > 0 {
      return value
    }
    return 60
  }

  private var speechRate: Float {
    if let raw = ProcessInfo.processInfo.environment["JARVIS_SPEECH_RATE"], let value = Float(raw) {
      return min(max(value, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
    }
    return 0.35
  }

  private static var englishLocaleID: String {
    englishLocale.identifier.replacingOccurrences(of: "_", with: "-")
  }

  override init() {
    super.init()
    speaker.delegate = self
    appendLog("App started")
    Task { await configure() }
  }

  func configure() async {
    status = "Connecting to backend..."
    do {
      let health = try await backend.health()
      providerID = health.provider
      if !health.providers.contains(providerID) {
        providerID = health.providers.first ?? "local"
        try? await backend.setProvider(providerID)
      }
      isReady = true
      isHindiMode = false
      try? await backend.setHindiMode(false)
      status = "Ready with \(providerID) (Python backend)"
      appendLog("Backend connected: \(health.indexedFiles) files indexed")
      appendLog("Language: English (say \"start hindi mode\" to switch)")
      appendLog(status)
      needsScreenRecording = !CGPreflightScreenCaptureAccess()
      startWakeListening()
    } catch {
      status = error.localizedDescription
      appendLog("ERROR: \(error.localizedDescription)")
    }
  }

  func startWakeListening() {
    guard isReady, !isContinuousMode, !isAwakeSession, !wakeListeningSuspended, !isRecording else { return }
    Task { @MainActor in
      do {
        try await voice.start(
          locale: Self.wakeLocale,
          onTranscript: { @MainActor [weak self] text, isFinal in self?.receiveWakeTranscript(text, isFinal: isFinal) },
          onFailure: { @MainActor [weak self] reason in self?.restartListening(after: reason) }
        )
        isRecording = true
        status = "Listening for 'Jarvis'"
        appendLog("Wake-word listener started (locale: \(Self.wakeLocale.identifier))")
      } catch {
        handleListeningError(error)
      }
    }
  }

  func startActiveListening() {
    guard isReady, !isContinuousMode, isAwakeSession, !wakeListeningSuspended, !isRecording else { return }
    Task { @MainActor in
      do {
        try await voice.start(
          locale: listeningLocale,
          onTranscript: { @MainActor [weak self] text, isFinal in self?.receiveActiveTranscript(text, isFinal: isFinal) },
          onFailure: { @MainActor [weak self] reason in self?.restartListening(after: reason) }
        )
        isRecording = true
        status = isHindiMode ? "Hindi mode — listening" : "Awake — listening"
        appendLog("Active session listener started (locale: \(listeningLocale.identifier))")
      } catch {
        handleListeningError(error)
      }
    }
  }

  func startContinuousListening() {
    guard isReady, isContinuousMode, !wakeListeningSuspended else { return }
    Task { @MainActor in
      do {
        try await voice.start(
          locale: listeningLocale,
          onTranscript: { @MainActor [weak self] text, isFinal in self?.receiveContinuousTranscript(text, isFinal: isFinal) },
          onFailure: { @MainActor [weak self] reason in self?.restartListening(after: reason) }
        )
        isRecording = true
        status = "Continuous chat — listening"
        appendLog("Continuous chat listener started")
      } catch {
        handleListeningError(error)
      }
    }
  }

  private func handleListeningError(_ error: Error) {
    let message = error.localizedDescription
    needsSpeech = message.localizedCaseInsensitiveContains("Speech Recognition")
    needsMicrophone = message.localizedCaseInsensitiveContains("Microphone")
    status = message
    appendLog("ERROR: \(message)")
  }

  func pauseWakeListening() {
    guard isRecording else { return }
    wakeListeningSuspended = true
    voice.stop()
    isRecording = false
    appendLog("Listener paused")
  }

  func resumeWakeListening() {
    guard isReady, wakeListeningSuspended else { return }
    wakeListeningSuspended = false
    resumeListening()
  }

  private func resumeListening() {
    if isContinuousMode {
      startContinuousListening()
    } else if isAwakeSession {
      startActiveListening()
    } else {
      startWakeListening()
    }
  }

  func enterAwakeSession(initialTranscript: String = "") {
    isAwakeSession = true
    isAwake = true
    if !initialTranscript.isEmpty {
      transcript = initialTranscript
    }
    refreshAwakeSessionTimer()
    appendLog("Awake session started (\(Int(awakeSessionDuration))s)")
  }

  func refreshAwakeSessionTimer() {
    awakeSessionTask?.cancel()
    awakeSessionTask = Task { @MainActor [weak self] in
      guard let self else { return }
      try? await Task.sleep(for: .seconds(self.awakeSessionDuration))
      guard !Task.isCancelled, self.isAwakeSession else { return }
      self.exitAwakeSession(reason: "session timed out")
    }
  }

  func exitAwakeSession(reason: String) {
    guard isAwakeSession else { return }
    isAwakeSession = false
    isAwake = false
    transcript = ""
    awakeSessionTask?.cancel()
    appendLog("Awake session ended: \(reason)")
    status = "Listening for 'Jarvis'"
  }

  func receiveWakeTranscript(_ text: String, isFinal: Bool = false) {
    if interruptIfUserSpeaking(text) { return }
    guard let wakeRange = Self.findWakeWord(in: text) else { return }
    let request = String(text[wakeRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    appendLog("Wake word detected")
    enterAwakeSession(initialTranscript: request)
    voice.stop()
    isRecording = false
    status = request.isEmpty ? "Awake — listening" : "Listening: \(request)"
    startActiveListening()
    if !request.isEmpty { scheduleSilenceCheck(isFinal: isFinal) }
  }

  private static func findWakeWord(in text: String) -> Range<String.Index>? {
    for variant in wakeWordVariants {
      if let range = text.range(of: variant, options: .caseInsensitive) {
        return range
      }
    }
    return nil
  }

  func receiveActiveTranscript(_ text: String, isFinal: Bool = false) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    if interruptIfUserSpeaking(text) { return }
    guard !isProcessingRequest, !isSpeaking else { return }
    if handleSleepCommand(trimmed) { return }
    if handleModeCommands(trimmed) { return }
    refreshAwakeSessionTimer()
    updateTranscript(trimmed, isFinal: isFinal)
    status = isHindiMode ? "Hindi mode — \(trimmed)" : "Listening: \(trimmed)"
    scheduleSilenceCheck(isFinal: isFinal)
  }

  private func handleSleepCommand(_ text: String) -> Bool {
    let lower = text.lowercased()
    guard Self.sleepPhrases.contains(where: { lower.contains($0) }) else { return false }
    exitAwakeSession(reason: "sleep command")
    speaker.stopSpeaking(at: .immediate)
    isSpeaking = false
    speakStartedAt = nil
    skipNextSpeechResume = true
    voice.stop()
    isRecording = false
    speak("Goodnight.", then: .wakeWord)
    return true
  }

  func receiveContinuousTranscript(_ text: String, isFinal: Bool = false) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    if interruptIfUserSpeaking(text) { return }
    guard !isProcessingRequest, !isSpeaking else { return }
    if handleModeCommands(trimmed) { return }
    updateTranscript(trimmed, isFinal: isFinal)
    status = "Continuous chat — \(trimmed)"
    scheduleSilenceCheck(isFinal: isFinal)
  }

  private func updateTranscript(_ text: String, isFinal: Bool) {
    transcript = text
    listenDeadlineTask?.cancel()
    let captured = text
    listenDeadlineTask = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(12))
      guard !Task.isCancelled, let self else { return }
      guard self.transcript.trimmingCharacters(in: .whitespacesAndNewlines) == captured else { return }
      guard !self.isProcessingRequest, !self.isSpeaking else { return }
      self.appendLog("Listen deadline reached; processing request")
      self.submit()
    }
  }

  private func interruptIfUserSpeaking(_ text: String) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard isSpeaking || isProcessingRequest else { return false }
    if isSpeaking {
      if let started = speakStartedAt, Date().timeIntervalSince(started) < 0.4 { return false }
      guard SpeechInterruptFilter.shouldInterruptSpeech(trimmed, ignoringSpokenText: currentSpokenText) else { return false }
    } else {
      guard SpeechInterruptFilter.shouldInterruptSpeech(trimmed, ignoringSpokenText: "") else { return false }
    }
    interruptConversation(captureTranscript: trimmed)
    return true
  }

  func interruptConversation(captureTranscript: String?) {
    guard isSpeaking || isProcessingRequest else { return }
    appendLog("Interrupted by user")
    skipNextSpeechResume = true
    speakTask?.cancel()
    interruptMonitorTask?.cancel()
    voice.stopInterruptMonitor()
    interruptCandidate = ""
    interruptCandidateUpdatedAt = nil
    speaker.stopSpeaking(at: .immediate)
    isSpeaking = false
    speakStartedAt = nil
    currentSpokenText = ""
    responseTask?.cancel()
    Task { try? await backend.cancel() }
    silenceTask?.cancel()
    isProcessingRequest = false
    wakeListeningSuspended = false

    if let captureTranscript {
      let trimmed = captureTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty {
        transcript = trimmed
        if isContinuousMode {
          status = "Continuous chat — \(trimmed)"
        } else if isAwakeSession {
          refreshAwakeSessionTimer()
          isAwake = true
          status = "Listening: \(trimmed)"
        } else {
          isAwake = true
          status = "Listening: \(trimmed)"
        }
        scheduleSilenceCheck(isFinal: true)
        resumeListening()
        return
      }
    }

    if isContinuousMode {
      status = "Continuous chat — listening"
    } else if isAwakeSession {
      refreshAwakeSessionTimer()
      isAwake = true
      status = "Awake — listening"
    } else {
      status = "Listening for 'Jarvis'"
    }
    resumeListening()
  }

  private func handleModeCommands(_ text: String) -> Bool {
    let lower = text.lowercased()
    if handleHindiModeCommands(lower) { return true }
    if Self.continuousStartPhrases.contains(where: { lower.contains($0) }) {
      enterContinuousMode()
      return true
    }
    if isContinuousMode && Self.continuousEndPhrases.contains(where: { lower.contains($0) }) {
      exitContinuousMode()
      return true
    }
    return false
  }

  private func handleHindiModeCommands(_ lower: String) -> Bool {
    if !isHindiMode && Self.hindiModeStartPhrases.contains(where: { lower.contains($0) }) {
      enterHindiMode()
      return true
    }
    if isHindiMode && Self.hindiModeEndPhrases.contains(where: { lower.contains($0) }) {
      exitHindiMode()
      return true
    }
    return false
  }

  func enterHindiMode() {
    Task { @MainActor in
      try? await backend.setHindiMode(true)
      isHindiMode = true
      if !isContinuousMode && !isAwakeSession {
        enterAwakeSession()
      }
      silenceTask?.cancel()
      listenDeadlineTask?.cancel()
      lastScheduledTranscript = ""
      transcript = ""
      voice.stop()
      isRecording = false
      appendLog("Hindi mode enabled (listening for Hinglish, replying in Hindi)")
      let resume: ResumeListeningMode = isContinuousMode ? .continuous : .activeSession
      speak("ठीक है अब मैं हिंदी में बात करूँगा", then: resume)
    }
  }

  func exitHindiMode() {
    Task { @MainActor in
      try? await backend.setHindiMode(false)
      isHindiMode = false
      silenceTask?.cancel()
      transcript = ""
      voice.stop()
      isRecording = false
      appendLog("Hindi mode disabled")
      let resume: ResumeListeningMode = isContinuousMode ? .continuous : (isAwakeSession ? .activeSession : .wakeWord)
      speak("English mode on. I'm listening in English.", then: resume)
    }
  }

  func toggleHindiMode() {
    if isHindiMode { exitHindiMode() } else { enterHindiMode() }
  }

  func enterContinuousMode() {
    silenceTask?.cancel()
    responseTask?.cancel()
    isContinuousMode = true
    isAwakeSession = false
    awakeSessionTask?.cancel()
    transcript = ""
    isAwake = false
    wakeListeningSuspended = false
    voice.stop()
    isRecording = false
    appendLog("Continuous chat mode started")
    speak("Continuous chat mode started. I'm listening.", then: .continuous)
  }

  func exitContinuousMode() {
    silenceTask?.cancel()
    isContinuousMode = false
    transcript = ""
    isAwake = false
    wakeListeningSuspended = false
    voice.stop()
    isRecording = false
    appendLog("Continuous chat mode ended")
    speak("Ending continuous chat.", then: .wakeWord)
  }

  func toggleContinuousMode() {
    if isContinuousMode { exitContinuousMode() } else { enterContinuousMode() }
  }

  func scheduleSilenceCheck(isFinal: Bool = false) {
    guard !isProcessingRequest, !isSpeaking else { return }
    let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }

    let pauseSeconds: TimeInterval
    if isFinal {
      pauseSeconds = isContinuousMode ? 0.8 : 1.0
    } else if isHindiMode {
      pauseSeconds = isContinuousMode ? 1.5 : 2.0
    } else {
      pauseSeconds = isContinuousMode ? 2.0 : 3.5
    }

    if text == lastScheduledTranscript, silenceTask != nil {
      return
    }
    lastScheduledTranscript = text

    silenceTask?.cancel()
    let expectedText = text
    silenceTask = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(pauseSeconds))
      guard !Task.isCancelled, let self else { return }
      guard !self.isProcessingRequest, !self.isSpeaking else { return }
      let current = self.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
      guard current == expectedText, !current.isEmpty else { return }
      if self.handleModeCommands(current) { return }
      if !self.isContinuousMode && self.isAwakeSession && self.handleSleepCommand(current) { return }
      self.isAwake = self.isAwakeSession || self.isContinuousMode
      self.status = "Thinking"
      self.appendLog("Pause detected; processing request")
      self.lastScheduledTranscript = ""
      self.listenDeadlineTask?.cancel()
      self.submit()
    }
  }

  func restartListening(after reason: String) {
    guard !wakeListeningSuspended, !isSpeaking else { return }
    appendLog("Speech listener restarted: \(reason)")
    voice.stop()
    isRecording = false
    Task { @MainActor [weak self] in
      try? await Task.sleep(for: .milliseconds(500))
      guard let self else { return }
      if self.isContinuousMode {
        self.startContinuousListening()
      } else if self.isAwakeSession {
        self.startActiveListening()
      } else {
        self.startWakeListening()
      }
    }
  }

  func submit() {
    let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    silenceTask?.cancel()
    listenDeadlineTask?.cancel()
    lastScheduledTranscript = ""
    transcript = ""
    appendLog("Submitting request to \(providerID)")
    status = "Thinking..."
    actionPreview = "Thinking"
    responseTask?.cancel()
    isProcessingRequest = true
    if isContinuousMode || isAwakeSession {
      wakeListeningSuspended = false
    } else {
      pauseWakeListening()
    }
    requestCounter += 1
    let myID = requestCounter
    currentRequestID = myID
    let hindiMode = isHindiMode
    responseTask = Task { [weak self] in
      let watchdog = Task {
        try? await Task.sleep(for: .seconds(180))
        await MainActor.run { [weak self] in
          guard let self, self.isProcessingRequest, myID == self.currentRequestID else { return }
          self.appendLog("Request timed out after 180s")
          self.responseTask?.cancel()
          self.isProcessingRequest = false
          self.status = "Request timed out"
          self.resumeAfterResponse()
        }
      }
      do {
        let result = try await self?.backend.submit(text: text, hindiMode: hindiMode)
        watchdog.cancel()
        guard !Task.isCancelled, let result else { return }
        await MainActor.run { [weak self] in
          guard let self, myID == self.currentRequestID else { return }
          self.isProcessingRequest = false
          self.response = result.displayText.isEmpty ? result.text : result.displayText
          if result.searchedWeb {
            self.actionPreview = "Web search used"
            self.appendLog("Web search used for this reply")
          } else if result.citations.isEmpty {
            self.actionPreview = "No action pending"
          } else {
            self.actionPreview = "Sources: \(result.citations.prefix(3).map(\.title).joined(separator: ", "))"
          }
          self.appendLog("Backend response received")
          self.status = "Speaking"
          self.transcript = ""
          let spoken = result.speechText.isEmpty ? result.displayText : result.speechText
          self.speak(spoken)
        }
      } catch is CancellationError {
        watchdog.cancel()
        try? await self?.backend.cancel()
        await MainActor.run { [weak self] in
          guard let self else { return }
          self.isProcessingRequest = false
          self.resumeAfterResponse()
        }
      } catch {
        watchdog.cancel()
        await MainActor.run { [weak self] in
          guard let self else { return }
          self.isProcessingRequest = false
          self.status = error.localizedDescription
          self.appendLog("ERROR: \(error.localizedDescription)")
          self.resumeAfterResponse()
        }
      }
    }
  }

  func selectProvider(_ id: String) {
    Task { [weak self] in
      do {
        try await self?.backend.setProvider(id)
        await MainActor.run {
          self?.providerID = id
          self?.appendLog("Provider changed to \(id)")
        }
      } catch {
        await MainActor.run {
          self?.appendLog("ERROR: \(error.localizedDescription)")
          self?.providerID = "local"
        }
      }
    }
  }

  func appendLog(_ message: String) {
    liveLogs.append("\(Date.now.formatted(date: .omitted, time: .standard)): \(LogRedactor.redact(message))")
  }

  private func pauseListeningForSpeech() {
    silenceTask?.cancel()
    interruptMonitorTask?.cancel()
    voice.stopInterruptMonitor()
    voice.stop()
    isRecording = false
  }

  private var interruptCandidate = ""
  private var interruptCandidateUpdatedAt: Date?

  private func startSpeechInterruptMonitor(for spokenText: String) {
    interruptMonitorTask?.cancel()
    interruptMonitorTask = Task { @MainActor [weak self] in
      guard let self, self.isSpeaking else { return }
      do {
        try await self.voice.startInterruptMonitor(
          locale: self.listeningLocale,
          ignoringSpokenText: spokenText
        ) { @MainActor [weak self] heard, isFinal in
          guard let self, self.isSpeaking else { return }
          guard self.shouldAcceptInterruptCandidate(heard, isFinal: isFinal, spokenResponse: spokenText) else { return }
          self.appendLog("Voice interrupt detected")
          self.interruptConversation(captureTranscript: heard)
        }
        self.appendLog("Interrupt monitor active")
      } catch {
        self.appendLog("Interrupt monitor unavailable: \(error.localizedDescription)")
      }
    }
  }

  private func shouldAcceptInterruptCandidate(_ heard: String, isFinal: Bool, spokenResponse: String) -> Bool {
    if SpeechInterruptFilter.isImmediateStopPhrase(heard) { return true }

    guard SpeechInterruptFilter.shouldInterruptSpeech(heard, ignoringSpokenText: spokenResponse) else {
      interruptCandidate = ""
      interruptCandidateUpdatedAt = nil
      return false
    }
    if isFinal { return true }

    let now = Date()
    if heard == interruptCandidate, let started = interruptCandidateUpdatedAt,
       now.timeIntervalSince(started) >= 0.5 {
      return true
    }

    interruptCandidate = heard
    interruptCandidateUpdatedAt = now
    return false
  }

  private func voiceForLanguage(_ languageCode: String) -> AVSpeechSynthesisVoice? {
    if let voice = AVSpeechSynthesisVoice(language: languageCode) { return voice }
    let prefix = languageCode.prefix(2)
    return AVSpeechSynthesisVoice.speechVoices().first { $0.language.hasPrefix(prefix) }
  }

  private func preferredSpeechVoice() -> AVSpeechSynthesisVoice? {
    voiceForLanguage(ttsLanguageCode) ?? voiceForLanguage(Self.englishLocaleID)
  }

  private func speak(_ text: String, then resume: ResumeListeningMode? = nil) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      appendLog("Empty speech text; skipping TTS")
      resumeAfterResponse()
      return
    }
    resumeListeningMode = resume ?? (isContinuousMode ? .continuous : (isAwakeSession ? .activeSession : .wakeWord))
    currentSpokenText = trimmed
    pauseListeningForSpeech()

    speakTask?.cancel()
    speakTask = Task { @MainActor [weak self] in
      guard let self else { return }
      try? await Task.sleep(for: .milliseconds(150))
      guard !Task.isCancelled else { return }
      self.speakStartedAt = Date()
      let segments = BilingualSpeech.segments(in: trimmed, fallbackLanguage: self.ttsLanguageCode)
      self.pendingSpeakUtterances = segments.count
      self.isSpeaking = true
      self.status = "Speaking (say stop or speak to interrupt)"
      self.appendLog("Speaking response (\(trimmed.count) chars, \(segments.count) segment(s))")
      self.startSpeechInterruptMonitor(for: trimmed)
      for segment in segments {
        let utterance = AVSpeechUtterance(string: segment.text)
        utterance.rate = self.speechRate
        utterance.pitchMultiplier = 1.0
        utterance.volume = 1.0
        utterance.voice = self.voiceForLanguage(segment.voiceLanguage)
        self.speaker.speak(utterance)
      }
    }
  }

  private func resumeAfterResponse() {
    wakeListeningSuspended = false
    resumeListening()
  }

  func stop() {
    silenceTask?.cancel()
    speakTask?.cancel()
    interruptMonitorTask?.cancel()
    awakeSessionTask?.cancel()
    skipNextSpeechResume = true
    wakeListeningSuspended = false
    isContinuousMode = false
    isAwakeSession = false
    isHindiMode = false
    isProcessingRequest = false
    Task { try? await backend.setHindiMode(false) }
    voice.stopInterruptMonitor()
    voice.stop()
    speaker.stopSpeaking(at: .immediate)
    pendingSpeakUtterances = 0
    responseTask?.cancel()
    isRecording = false
    isAwake = false
    isSpeaking = false
    speakStartedAt = nil
    currentSpokenText = ""
    transcript = ""
    status = "Stopped"
    appendLog("Emergency stop")

    Task { @MainActor [weak self] in
      try? await Task.sleep(for: .milliseconds(400))
      guard let self else { return }
      self.skipNextSpeechResume = false
      self.startWakeListening()
      self.status = "Listening for 'Jarvis'"
      self.appendLog("Ready after stop")
    }
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
    Task { @MainActor in
      guard self.pendingSpeakUtterances > 0 else { return }
      self.appendLog("TTS started")
    }
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
    Task { @MainActor in self.handleSpeechFinished(wasCancelled: false) }
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
    Task { @MainActor in self.handleSpeechFinished(wasCancelled: true) }
  }

  private func handleSpeechFinished(wasCancelled: Bool) {
    if wasCancelled {
      pendingSpeakUtterances = 0
    } else if pendingSpeakUtterances > 0 {
      pendingSpeakUtterances -= 1
    }
    guard pendingSpeakUtterances <= 0 else {
      appendLog("TTS segment finished; \(pendingSpeakUtterances) remaining")
      return
    }

    interruptMonitorTask?.cancel()
    voice.stopInterruptMonitor()
    isSpeaking = false
    speakStartedAt = nil
    currentSpokenText = ""
    if skipNextSpeechResume {
      skipNextSpeechResume = false
      return
    }
    transcript = ""
    lastScheduledTranscript = ""
    listenDeadlineTask?.cancel()
    voice.stop()
    isRecording = false
    wakeListeningSuspended = false
    switch resumeListeningMode {
    case .wakeWord:
      startWakeListening()
    case .activeSession:
      if isAwakeSession {
        refreshAwakeSessionTimer()
        startActiveListening()
      } else {
        startWakeListening()
      }
    case .continuous:
      startContinuousListening()
    case .none:
      break
    }
    resumeListeningMode = .wakeWord
  }

  func requestScreenPermission() { _ = CGRequestScreenCaptureAccess(); needsScreenRecording = false }
  func openSpeechPrivacySettings() { openPrivacyPane("Privacy_SpeechRecognition") }
  func openMicrophonePrivacySettings() { openPrivacyPane("Privacy_Microphone") }
  private func openPrivacyPane(_ pane: String) {
    guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
    NSWorkspace.shared.open(url)
  }
}

struct ContentView: View {
  @EnvironmentObject private var model: AssistantViewModel
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack {
        VStack(alignment: .leading) {
          Text("Jarvis Mac").font(.system(size: 28, weight: .bold))
          Text(model.status).foregroundStyle(.secondary)
        }
        Spacer()
        Picker("Provider", selection: $model.providerID) {
          Text("Local").tag("local")
          Text("OpenAI").tag("openai")
          Text("Gemini").tag("gemini")
          Text("Ollama").tag("ollama")
        }
        .frame(width: 180)
        .disabled(!model.isReady)
        .onChange(of: model.providerID) { _, value in model.selectProvider(value) }
      }
      GroupBox("Conversation") {
        VStack(alignment: .leading, spacing: 12) {
          Text("You: \(model.transcript.isEmpty ? "Waiting for voice input" : model.transcript)")
          Divider()
          Text("Jarvis: \(model.response.isEmpty ? "Ready to help." : model.response)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(4)
      }
      GroupBox("Action Preview") { Text(model.actionPreview).frame(maxWidth: .infinity, alignment: .leading).padding(4) }
      GroupBox("Live Logs") {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 4) {
            ForEach(Array(model.liveLogs.enumerated()), id: \.offset) { _, entry in
              Text(entry)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
          }
        }
        .frame(height: 110)
      }
      if model.needsScreenRecording { Button("Allow Screen Recording") { model.requestScreenPermission() } }
      if model.needsSpeech { Button("Allow Speech Recognition") { model.openSpeechPrivacySettings() } }
      if model.needsMicrophone { Button("Allow Microphone") { model.openMicrophonePrivacySettings() } }
      HStack {
        Label(statusLabel, systemImage: statusIcon)
          .foregroundStyle(statusColor)
        Button(model.isHindiMode ? "English Mode" : "Hindi Mode") {
          model.toggleHindiMode()
        }
        .disabled(!model.isReady || model.isSpeaking)
        Button(model.isContinuousMode ? "End Chat Mode" : "Continuous Chat") {
          model.toggleContinuousMode()
        }
        .disabled(!model.isReady || model.isSpeaking)
        Button("Stop Jarvis") { model.stop() }.keyboardShortcut(.escape, modifiers: [])
        Spacer()
        Text(footerHint).font(.footnote).foregroundStyle(.secondary)
      }
    }
    .padding(24)
  }

  private var statusLabel: String {
    if model.isHindiMode { return model.isRecording ? "Hindi mode — listening" : model.status }
    if model.isContinuousMode { return model.isRecording ? "Continuous chat — listening" : model.status }
    if model.isAwakeSession { return model.isRecording ? "Awake — listening" : model.status }
    if model.isRecording { return "Listening for 'Jarvis'" }
    return model.status
  }

  private var statusIcon: String {
    if model.isSpeaking { return "speaker.wave.2" }
    if model.isRecording { return "ear.and.waveform" }
    if model.isReady { return "checkmark.circle" }
    return "hourglass"
  }

  private var statusColor: Color {
    if model.isSpeaking { return .blue }
    if model.isRecording { return .green }
    if model.isReady { return .secondary }
    return .orange
  }

  private var footerHint: String {
    let languageHint = model.isHindiMode
      ? "Hindi replies; speak naturally in Hinglish. Say \"english mode\" to switch back."
      : "English by default — say \"hindi mode\" or tap Hindi Mode to switch."
    if model.isContinuousMode {
      return "Continuous mode: speak naturally. Pause ~2s to send. \(languageHint)"
    }
    if model.isAwakeSession {
      return "Awake for ~1 min: speak without \"Jarvis\". \(languageHint)"
    }
    return "Say \"Jarvis\" then your request. \(languageHint)"
  }
}

// AVFoundation invokes its audio tap on a realtime queue. This wrapper never touches UI state;
// its only cross-actor output is the explicitly main-actor transcript callback.
final class VoiceController: NSObject, ObservableObject, SFSpeechRecognizerDelegate, @unchecked Sendable {
  private let engine = AVAudioEngine()
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var task: SFSpeechRecognitionTask?
  private var interruptEngine: AVAudioEngine?
  private var interruptRequest: SFSpeechAudioBufferRecognitionRequest?
  private var interruptTask: SFSpeechRecognitionTask?
  private var interruptHandler: (@MainActor (String, Bool) -> Void)?

  private func speechRecognizer(for locale: Locale) throws -> SFSpeechRecognizer {
    guard let recognizer = SFSpeechRecognizer(locale: locale) else {
      throw VoicePermissionError("Speech Recognition is unavailable for \(locale.identifier).")
    }
    guard recognizer.isAvailable else {
      throw VoicePermissionError(
        "Speech Recognition for \(locale.identifier) is not installed. Open System Settings > Keyboard > Dictation (or Siri language) and add the language."
      )
    }
    return recognizer
  }

  func start(
    locale: Locale,
    onTranscript: @escaping @MainActor @Sendable (String, Bool) -> Void,
    onFailure: (@MainActor @Sendable (String) -> Void)?
  ) async throws {
    guard Bundle.main.bundleURL.pathExtension == "app" else {
      throw VoicePermissionError("Voice permissions require the app bundle. Launch with: bash Scripts/run-app.sh")
    }
    let speechStatus = await Self.requestSpeechAuthorization()
    guard speechStatus == .authorized else { throw VoicePermissionError("Speech Recognition permission is required.") }
    let microphone = await AVAudioApplication.requestRecordPermission()
    guard microphone else { throw VoicePermissionError("Microphone permission is required.") }

    stop()
    let speechRecognizer = try speechRecognizer(for: locale)
    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    self.request = request
    let input = engine.inputNode
    task = speechRecognizer.recognitionTask(with: request) { result, error in
      if let result {
        let text = result.bestTranscription.formattedString
        let isFinal = result.isFinal
        Task { @MainActor in onTranscript(text, isFinal) }
      }
      if let error, !Self.isBenignSpeechError(error), let onFailure {
        Task { @MainActor in onFailure(error.localizedDescription) }
      }
    }
    input.removeTap(onBus: 0)
    input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
      request.append(buffer)
    }
    engine.prepare()
    try engine.start()
  }

  func stop() {
    stopInterruptMonitor()
    if engine.isRunning { engine.stop() }
    engine.inputNode.removeTap(onBus: 0)
    request?.endAudio()
    task?.cancel()
    request = nil
    task = nil
  }

  func startInterruptMonitor(
    locale: Locale,
    ignoringSpokenText spokenText: String,
    onInterrupt: @escaping @MainActor @Sendable (String, Bool) -> Void
  ) async throws {
    stopInterruptMonitor()
    interruptHandler = onInterrupt

    let speechRecognizer = try speechRecognizer(for: locale)
    let monitorEngine = AVAudioEngine()
    let monitorRequest = SFSpeechAudioBufferRecognitionRequest()
    monitorRequest.shouldReportPartialResults = true
    interruptEngine = monitorEngine
    interruptRequest = monitorRequest

    let input = monitorEngine.inputNode
    interruptTask = speechRecognizer.recognitionTask(with: monitorRequest) { [weak self] result, _ in
      guard let self, let result, let handler = self.interruptHandler else { return }
      let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !text.isEmpty else { return }
      let isFinal = result.isFinal
      Task { @MainActor in handler(text, isFinal) }
    }
    input.removeTap(onBus: 0)
    input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
      monitorRequest.append(buffer)
    }
    monitorEngine.prepare()
    try monitorEngine.start()
  }

  func stopInterruptMonitor() {
    if let interruptEngine, interruptEngine.isRunning { interruptEngine.stop() }
    interruptEngine?.inputNode.removeTap(onBus: 0)
    interruptRequest?.endAudio()
    interruptTask?.cancel()
    interruptEngine = nil
    interruptRequest = nil
    interruptTask = nil
    interruptHandler = nil
  }

  private static func isBenignSpeechError(_ error: Error) -> Bool {
    let nsError = error as NSError
    if nsError.domain == "kAFAssistantErrorDomain" && (nsError.code == 1110 || nsError.code == 216 || nsError.code == 301) {
      return true
    }
    let message = error.localizedDescription.lowercased()
    return message.contains("cancel") || message.contains("no speech")
  }

  private static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
    await withCheckedContinuation { continuation in
      SFSpeechRecognizer.requestAuthorization { status in
        continuation.resume(returning: status)
      }
    }
  }
}

private enum BilingualSpeech {
  struct Segment {
    let text: String
    let voiceLanguage: String
  }

  static func segments(in text: String, fallbackLanguage: String) -> [Segment] {
    var segments: [Segment] = []
    var buffer = ""
    var bufferIsDevanagari: Bool?

    func flush() {
      let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else {
        buffer = ""
        bufferIsDevanagari = nil
        return
      }
      let voiceLanguage = (bufferIsDevanagari == true) ? "hi-IN" : "en-IN"
      segments.append(Segment(text: trimmed, voiceLanguage: voiceLanguage))
      buffer = ""
      bufferIsDevanagari = nil
    }

    for character in text {
      if character.isWhitespace {
        buffer.append(character)
        continue
      }
      let isDevanagari = containsDevanagari(character)
      if let current = bufferIsDevanagari, current != isDevanagari {
        flush()
      }
      bufferIsDevanagari = isDevanagari
      buffer.append(character)
    }
    flush()

    if segments.isEmpty {
      return [Segment(text: text, voiceLanguage: fallbackLanguage)]
    }
    return segments
  }

  private static func containsDevanagari(_ character: Character) -> Bool {
    character.unicodeScalars.contains { (0x0900...0x097F).contains($0.value) }
  }
}

private struct VoicePermissionError: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}

private enum SpeechInterruptFilter {
  static let noiseTokens: Set<String> = [
    "uh", "um", "ah", "oh", "hmm", "hm", "er", "eh", "mm", "mhm", "ha", "he",
    "a", "i", "the", "and", "or", "to", "in", "on", "at", "it", "is", "be", "as", "an"
  ]

  static let explicitStopPhrases = [
    "stop", "wait", "hold on", "pause", "cancel", "quiet", "enough", "stop jarvis", "jarvis stop",
    "ruko", "ruk", "bas", "band karo", "band kar", "chup", "sunno"
  ]

  static func tokenize(_ text: String) -> [String] {
    text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
  }

  static func isImmediateStopPhrase(_ heard: String) -> Bool {
    let heardLower = heard.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    guard !heardLower.isEmpty else { return false }
    return explicitStopPhrases.contains { heardLower == $0 || heardLower.hasPrefix($0 + " ") || heardLower.contains($0) }
  }

  static func shouldInterruptSpeech(_ heard: String, ignoringSpokenText: String) -> Bool {
    if isImmediateStopPhrase(heard) { return true }
    return isDeliberateInstruction(heard, ignoringSpokenText: ignoringSpokenText)
  }

  static func isDeliberateInstruction(_ heard: String, ignoringSpokenText: String) -> Bool {
    let heardLower = heard.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    guard heardLower.count >= 4 else { return false }

    let heardWords = tokenize(heardLower)
    guard heardWords.count >= 2 else { return false }

    let meaningfulWords = heardWords.filter { !noiseTokens.contains($0) && $0.count >= 2 }
    guard meaningfulWords.count >= 2 else { return false }

    guard !ignoringSpokenText.isEmpty else { return true }

    let spokenLower = ignoringSpokenText.lowercased()
    if spokenLower.contains(heardLower) { return false }

    let spokenWords = Set(tokenize(spokenLower))
    let novelWords = meaningfulWords.filter { !spokenWords.contains($0) }
    return novelWords.count >= 1
  }
}
