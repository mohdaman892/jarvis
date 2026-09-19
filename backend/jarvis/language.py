from __future__ import annotations

from datetime import datetime
from zoneinfo import ZoneInfo

from jarvis import config
from jarvis.models import Message, MessageRole


class LiveContext:
    @staticmethod
    def snapshot() -> str:
        tz = ZoneInfo(config.TIMEZONE)
        now = datetime.now(tz)
        formatted = now.strftime("%A, %d %B %Y %I:%M %p")
        city = config.DEFAULT_CITY or "not set"
        return (
            f"Current date and time: {formatted} ({config.TIMEZONE}).\n"
            f"Default city for weather (no GPS available): {city}.\n"
            "Use only the live search facts below. Do not invent dates, weather, or locations."
        )


class ConversationLanguageControl:
    ENGLISH_SYSTEM_PROMPT = (
        "You are Jarvis, a helpful local voice assistant on macOS. "
        "ALWAYS respond in English only. Do not use Hindi or Devanagari script. "
        "Never guess today's date, weather, or news — use only facts provided in the conversation. "
        "Keep replies concise and natural for spoken delivery."
    )

    HINDI_SYSTEM_PROMPT = (
        "You are Jarvis, a helpful local voice assistant on macOS. "
        "The user may speak in Hinglish (mixing Hindi and English words in the same sentence). "
        "Understand mixed input naturally. "
        "ALWAYS respond in Hindi using Devanagari script only. "
        "Never use English words, Latin script, or English filler phrases "
        "(such as okay, sure, well, so, I, you, the, yes, no). "
        "Do not use bullet points, numbered lists, or markdown. "
        "Write short spoken sentences. "
        "Keep replies concise and natural for spoken delivery."
    )

    def __init__(self) -> None:
        self.hindi_mode_enabled = False

    def set_hindi_mode(self, enabled: bool) -> None:
        self.hindi_mode_enabled = enabled

    def is_hindi_mode_enabled(self) -> bool:
        return self.hindi_mode_enabled

    def active_system_prompt(self) -> str:
        return self.HINDI_SYSTEM_PROMPT if self.hindi_mode_enabled else self.ENGLISH_SYSTEM_PROMPT

    def messages_with_language_context(self, messages: list[Message]) -> list[Message]:
        if any(m.role == MessageRole.system for m in messages):
            return messages
        prompt = f"{self.active_system_prompt()}\n\n{LiveContext.snapshot()}"
        return [Message(role=MessageRole.system, text=prompt), *messages]
