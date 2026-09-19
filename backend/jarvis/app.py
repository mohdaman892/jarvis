from __future__ import annotations

import os
from pathlib import Path

from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware

from jarvis import config
from jarvis.models import (
    AssistantResponse,
    ChatRequest,
    HealthResponse,
    HindiModeRequest,
    IndexRequest,
    ProviderRequest,
)
from jarvis.orchestrator import JarvisAgent

app = FastAPI(title="Jarvis Backend", version="1.0.0")
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)

agent = JarvisAgent()


def _default_roots() -> list[str]:
    if config.INDEX_ROOTS:
        return [part for part in config.INDEX_ROOTS.split(":") if part]
    return [str(Path.home() / "Documents")]


@app.on_event("startup")
async def startup() -> None:
    await agent.set_provider(agent.selected_provider)
    await agent.index_files(_default_roots())


@app.get("/health", response_model=HealthResponse)
async def health() -> HealthResponse:
    return HealthResponse(
        status="ok",
        provider=agent.selected_provider,
        providers=agent.registry.ids(),
        hindi_mode=agent.language.is_hindi_mode_enabled(),
        indexed_files=agent.tools.file_indexer.count(),
    )


@app.get("/v1/providers")
async def providers() -> dict:
    return {"providers": agent.registry.ids(), "selected": agent.selected_provider}


@app.put("/v1/provider")
async def set_provider(request: ProviderRequest) -> dict:
    try:
        await agent.set_provider(request.provider_id)
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    return {"provider": agent.selected_provider}


@app.put("/v1/language/hindi")
async def set_hindi_mode(request: HindiModeRequest) -> dict:
    await agent.set_hindi_mode(request.enabled)
    return {"hindi_mode": agent.language.is_hindi_mode_enabled()}


@app.post("/v1/index")
async def index_files(request: IndexRequest) -> dict:
    roots = request.roots or _default_roots()
    count = await agent.index_files(roots)
    return {"indexed_files": count, "roots": roots}


@app.post("/v1/chat", response_model=AssistantResponse)
async def chat(request: ChatRequest) -> AssistantResponse:
    await agent.set_hindi_mode(request.hindi_mode)
    try:
        return await agent.submit(request.text)
    except Exception as exc:
        raise HTTPException(status_code=500, detail=str(exc)) from exc


@app.post("/v1/chat/cancel")
async def cancel_chat() -> dict:
    await agent.cancel()
    return {"cancelled": True}


def main() -> None:
    import uvicorn

    uvicorn.run("jarvis.app:app", host=config.HOST, port=config.PORT, reload=False)


if __name__ == "__main__":
    main()
