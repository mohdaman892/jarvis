from __future__ import annotations

from datetime import datetime
from enum import Enum
from typing import Any
from uuid import uuid4

from pydantic import BaseModel, Field


class MessageRole(str, Enum):
    system = "system"
    user = "user"
    assistant = "assistant"
    tool = "tool"


class Message(BaseModel):
    id: str = Field(default_factory=lambda: str(uuid4()))
    role: MessageRole
    text: str
    created_at: datetime = Field(default_factory=datetime.now)


class Citation(BaseModel):
    title: str
    location: str
    snippet: str = ""


class AssistantResponse(BaseModel):
    text: str
    display_text: str = ""
    speech_text: str = ""
    citations: list[Citation] = Field(default_factory=list)
    searched_web: bool = False


class ChatRequest(BaseModel):
    text: str
    hindi_mode: bool = False


class ProviderRequest(BaseModel):
    provider_id: str


class HindiModeRequest(BaseModel):
    enabled: bool


class IndexRequest(BaseModel):
    roots: list[str] = Field(default_factory=list)


class HealthResponse(BaseModel):
    status: str
    provider: str
    providers: list[str]
    hindi_mode: bool
    indexed_files: int


class JarvisError(Exception):
    def __init__(self, kind: str, message: str, recoverable: bool = True):
        self.kind = kind
        self.message = message
        self.recoverable = recoverable
        super().__init__(message)


class ToolCall(BaseModel):
    id: str = Field(default_factory=lambda: str(uuid4()))
    name: str
    arguments: dict[str, Any] = Field(default_factory=dict)


class ToolResult(BaseModel):
    tool_call_id: str
    success: bool
    content: str
    metadata: dict[str, Any] = Field(default_factory=dict)
