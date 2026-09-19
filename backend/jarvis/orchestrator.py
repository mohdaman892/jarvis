from __future__ import annotations

import asyncio

from jarvis.language import ConversationLanguageControl, LiveContext
from jarvis.models import AssistantResponse, Citation, JarvisError, Message, MessageRole, ToolCall
from jarvis.providers import ProviderRegistry
from jarvis.spoken_text import for_display, prepare_for_speech
from jarvis.tools import ToolExecutor
from jarvis.web_search import SearchAdvisor


class JarvisAgent:
    def __init__(self, provider_id: str | None = None) -> None:
        self.registry = ProviderRegistry()
        self.tools = ToolExecutor()
        self.language = ConversationLanguageControl()
        self.messages: list[Message] = []
        self.selected_provider = provider_id or config_default_provider()
        self._submit_task: asyncio.Task | None = None

    async def set_provider(self, provider_id: str) -> None:
        self.registry.get(provider_id)
        self.selected_provider = provider_id

    async def set_hindi_mode(self, enabled: bool) -> None:
        self.language.set_hindi_mode(enabled)

    async def index_files(self, roots: list[str]) -> int:
        self.tools.file_indexer.index(roots)
        return self.tools.file_indexer.count()

    async def cancel(self) -> None:
        if self._submit_task and not self._submit_task.done():
            self._submit_task.cancel()
        from jarvis.providers import OllamaProvider

        await OllamaProvider.cancel_in_flight()

    async def submit(self, text: str) -> AssistantResponse:
        if self._submit_task and not self._submit_task.done():
            self._submit_task.cancel()
        task = asyncio.create_task(self._submit_inner(text))
        self._submit_task = task
        return await task

    async def _submit_inner(self, text: str) -> AssistantResponse:
        self.messages.append(Message(role=MessageRole.user, text=text))
        provider = self.registry.get(self.selected_provider)
        request_messages = self.language.messages_with_language_context(self.messages)
        citations: list[Citation] = []
        searched_web = False

        if SearchAdvisor.should_search(text):
            searched_web = True
            query = SearchAdvisor.search_query(text)
            search_call = ToolCall(name="web_search", arguments={"query": query})
            search_result = await self.tools.execute(search_call)
            self.messages.append(Message(role=MessageRole.tool, text=search_result.content))

            raw_citations = search_result.metadata.get("citations", "")
            if raw_citations:
                for line in raw_citations.splitlines():
                    if ":" in line:
                        title, location = line.split(":", 1)
                        citations.append(Citation(title=title.strip(), location=location.strip()))

            search_context = Message(
                role=MessageRole.system,
                text=(
                    f"{LiveContext.snapshot()}\n\n"
                    "Live web search results for the user's question. Answer ONLY from these facts. "
                    "You do not have GPS or device location access. "
                    "If weather results include a city name, use that city. "
                    "Keep the reply short for voice. Do not read URLs aloud.\n"
                    f"{search_result.content}"
                ),
            )
            if request_messages and request_messages[0].role == MessageRole.system:
                request_messages = [request_messages[0], search_context, *request_messages[1:]]
            else:
                request_messages = [search_context, *request_messages]

        response = await provider.respond(request_messages, self.language)
        hindi = self.language.is_hindi_mode_enabled()
        display = for_display(response.text, hindi)
        speech = prepare_for_speech(response.text, hindi)
        merged = AssistantResponse(
            text=response.text,
            display_text=display,
            speech_text=speech,
            citations=citations or response.citations,
            searched_web=searched_web,
        )
        self.messages.append(Message(role=MessageRole.assistant, text=merged.text))
        return merged


def config_default_provider() -> str:
    from jarvis import config

    provider = config.PROVIDER
    registry = ProviderRegistry()
    if provider in registry.ids():
        return provider
    return "local"
