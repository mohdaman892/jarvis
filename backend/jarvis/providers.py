from __future__ import annotations

import asyncio
from typing import Any

import httpx

from jarvis import config
from jarvis.language import ConversationLanguageControl
from jarvis.models import AssistantResponse, JarvisError, Message, MessageRole


class ProviderRegistry:
    def __init__(self) -> None:
        self._providers: dict[str, Any] = {}
        self.register(LocalDemoProvider())
        if config.OPENAI_API_KEY:
            self.register(OpenAIProvider(config.OPENAI_API_KEY))
        self.register(OllamaProvider(config.OLLAMA_MODEL, config.OLLAMA_BASE_URL))
        if config.GEMINI_API_KEY:
            self.register(GeminiProvider(config.GEMINI_API_KEY))

    def register(self, provider: Any) -> None:
        self._providers[provider.id] = provider

    def get(self, provider_id: str) -> Any:
        if provider_id not in self._providers:
            raise JarvisError("unavailable", f"Provider {provider_id} is not registered.")
        return self._providers[provider_id]

    def ids(self) -> list[str]:
        return sorted(self._providers.keys())


class LocalDemoProvider:
    id = "local"

    async def respond(self, messages: list[Message], language: ConversationLanguageControl) -> AssistantResponse:
        user = next((m.text for m in reversed(messages) if m.role == MessageRole.user), "")
        if language.is_hindi_mode_enabled():
            text = f"मैंने सुना: {user}. क्लाउड रीज़निंग के लिए OpenAI या Gemini कॉन्फ़िगर करें।"
        else:
            text = f"I heard: {user}. Configure OpenAI or Gemini for cloud reasoning."
        return AssistantResponse(text=text)


class OpenAIProvider:
    def __init__(self, api_key: str, model: str = "gpt-4.1") -> None:
        self.id = "openai"
        self.api_key = api_key
        self.model = model

    async def respond(self, messages: list[Message], language: ConversationLanguageControl) -> AssistantResponse:
        payload = {
            "model": self.model,
            "input": [{"role": m.role.value, "content": m.text} for m in messages],
        }
        async with httpx.AsyncClient(timeout=120) as client:
            response = await client.post(
                "https://api.openai.com/v1/responses",
                headers={"Authorization": f"Bearer {self.api_key}"},
                json=payload,
            )
        if response.status_code >= 300:
            raise JarvisError("provider", f"OpenAI HTTP {response.status_code}: {response.text[:500]}")
        data = response.json()
        chunks = []
        for item in data.get("output", []):
            for content in item.get("content", []):
                if text := content.get("text"):
                    chunks.append(text)
        text = "".join(chunks) or "No text response returned."
        return AssistantResponse(text=text)


class GeminiProvider:
    def __init__(self, api_key: str, model: str = "gemini-2.0-flash") -> None:
        self.id = "gemini"
        self.api_key = api_key
        self.model = model

    async def respond(self, messages: list[Message], language: ConversationLanguageControl) -> AssistantResponse:
        prompt = "\n".join(f"{m.role.value}: {m.text}" for m in messages)
        url = f"https://generativelanguage.googleapis.com/v1beta/models/{self.model}:generateContent"
        async with httpx.AsyncClient(timeout=120) as client:
            response = await client.post(
                url,
                headers={"x-goog-api-key": self.api_key},
                json={"contents": [{"parts": [{"text": prompt}]}]},
            )
        if response.status_code >= 300:
            raise JarvisError("provider", f"Gemini HTTP {response.status_code}: {response.text[:500]}")
        data = response.json()
        parts = data.get("candidates", [{}])[0].get("content", {}).get("parts", [])
        text = "".join(part.get("text", "") for part in parts) or "No text response returned."
        return AssistantResponse(text=text)


class OllamaProvider:
    _in_flight: asyncio.Task | None = None

    def __init__(self, model: str, base_url: str) -> None:
        self.id = "ollama"
        self.model = model
        self.base_url = base_url.rstrip("/")

    @classmethod
    async def cancel_in_flight(cls) -> None:
        if cls._in_flight and not cls._in_flight.done():
            cls._in_flight.cancel()
            try:
                await cls._in_flight
            except asyncio.CancelledError:
                pass
        cls._in_flight = None

    def _ollama_messages(self, messages: list[Message]) -> list[dict[str, str]]:
        payload = []
        for message in messages[-max(config.OLLAMA_MAX_MESSAGES, 2):]:
            role = message.role.value
            if role == "tool":
                payload.append({"role": "user", "content": f"[Tool result]\n{message.text}"})
            else:
                payload.append({"role": role, "content": message.text})
        return payload

    async def respond(self, messages: list[Message], language: ConversationLanguageControl) -> AssistantResponse:
        body = {
            "model": self.model,
            "messages": self._ollama_messages(messages),
            "stream": False,
            "think": config.OLLAMA_THINK,
            "keep_alive": "10m",
        }

        async def _request() -> dict:
            async with httpx.AsyncClient(timeout=120) as client:
                response = await client.post(f"{self.base_url}/api/chat", json=body)
            if response.status_code >= 300:
                raise JarvisError("provider", f"Ollama HTTP {response.status_code}: {response.text[:500]}")
            return response.json()

        await self.cancel_in_flight()
        task = asyncio.create_task(_request())
        self.__class__._in_flight = task
        try:
            data = await task
        except httpx.RequestError as exc:
            raise JarvisError(
                "provider",
                f"Cannot reach Ollama at {self.base_url}. Start it with 'ollama serve'. Details: {exc}",
            ) from exc
        finally:
            if self.__class__._in_flight is task:
                self.__class__._in_flight = None

        text = (data.get("message") or {}).get("content", "").strip()
        if not text:
            raise JarvisError("provider", f"Ollama returned an empty reply for model {self.model}.")
        return AssistantResponse(text=text)
