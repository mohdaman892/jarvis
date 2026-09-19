import Foundation
import JarvisCore

@main
struct Diag {
    static func main() async {
        let registry = ProviderRegistry()
        await registry.register(LocalDemoProvider())
        let ollamaModel = ProcessInfo.processInfo.environment["OLLAMA_MODEL"] ?? "qwen3.5:4b"
        let ollamaURL = URL(string: ProcessInfo.processInfo.environment["OLLAMA_BASE_URL"] ?? "http://127.0.0.1:11434")!
        await registry.register(OllamaProvider(model: ollamaModel, baseURL: ollamaURL))
        let tools = ToolExecutor()
        let agent = JarvisAgent(registry: registry, safety: SafetyPolicy(), tools: tools, selectedProvider: "ollama")

        do {
            print("Submitting first request...")
            let r1 = try await agent.submit(text: "Hello from diag 1")
            print("First response: \(r1.text.prefix(120))")

            print("Submitting second request immediately (should not cancel unless logic cancels)...")
            let r2 = try await agent.submit(text: "Hello from diag 2")
            print("Second response: \(r2.text.prefix(120))")
        } catch {
            print("Diag error: \(error)")
        }
        exit(0)
    }
}
