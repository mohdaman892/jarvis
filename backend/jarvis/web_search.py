from __future__ import annotations

import httpx

from jarvis import config
from jarvis.models import JarvisError


class WeatherSearch:
    SIGNALS = ["weather", "temperature", "rain", "forecast", "mausam", "मौसम"]

    @classmethod
    def is_weather_query(cls, text: str) -> bool:
        lower = text.lower()
        return any(s in lower for s in cls.SIGNALS)

    @classmethod
    def location(cls, text: str) -> str:
        lower = text.lower()
        for marker in (" in ", " at ", " for "):
            if marker in lower:
                tail = text.lower().split(marker, 1)[1].strip().rstrip("?")
                words = tail.split()
                if words:
                    return " ".join(words[:3]).title()
        if config.DEFAULT_CITY:
            return config.DEFAULT_CITY
        return "Delhi"

    @classmethod
    async def fetch(cls, location: str) -> str:
        from urllib.parse import quote

        encoded = quote(location.replace(" ", "+"))
        url = f"https://wttr.in/{encoded}?format=j1"
        async with httpx.AsyncClient(timeout=15) as client:
            response = await client.get(url, headers={"User-Agent": "curl/8.0"})
        if response.status_code >= 300:
            raise JarvisError("provider", f"Weather lookup failed for {location}.")
        data = response.json()
        current = (data.get("current_condition") or [{}])[0]
        temp_c = current.get("temp_C", "?")
        desc = ((current.get("weatherDesc") or [{}])[0]).get("value", "unknown")
        humidity = current.get("humidity", "?")
        wind = current.get("windspeedKmph", "?")
        feels = current.get("FeelsLikeC", temp_c)
        return f"{location}: {desc}, {temp_c}°C (feels {feels}°C), humidity {humidity}%, wind {wind} km/h."


class DuckDuckGoSearch:
    async def search(self, query: str) -> list[dict]:
        if not query.strip():
            return []
        async with httpx.AsyncClient(timeout=20) as client:
            response = await client.get(
                "https://api.duckduckgo.com/",
                params={"q": query, "format": "json", "no_html": "1", "no_redirect": "1"},
            )
        if response.status_code >= 300:
            raise JarvisError("provider", "Web search request failed.")
        root = response.json()
        results: list[dict] = []
        abstract_url = root.get("AbstractURL")
        abstract_text = root.get("AbstractText")
        if abstract_url and abstract_text:
            results.append({
                "title": root.get("Heading") or abstract_url,
                "url": abstract_url,
                "snippet": abstract_text,
            })
        self._collect_topics(root.get("RelatedTopics") or [], results)
        return results[:8]

    def _collect_topics(self, topics: list, results: list[dict]) -> None:
        for topic in topics:
            if "Topics" in topic:
                self._collect_topics(topic["Topics"], results)
                continue
            link = topic.get("FirstURL")
            text = topic.get("Text")
            if link and text:
                title = text.split(" - ", 1)[0]
                results.append({"title": title, "url": link, "snippet": text})


class SearchAdvisor:
    LIVE_SIGNALS = [
        "latest", "today", "current", "news", "price", "weather", "release", "documentation", "docs",
        "who is", "what is the", "when did", "how much", "stock", "score", "match result",
    ]
    EXPLICIT_PHRASES = [
        "search for", "search the web", "search online", "web search", "google ",
        "look up", "look online", "find online", "browse for", "internet pe",
        "search karo", "google karo", "web pe dhundo", "online dhundo",
    ]

    @classmethod
    def should_search(cls, text: str) -> bool:
        lower = text.lower().strip()
        if not lower:
            return False
        if any(p in lower for p in cls.EXPLICIT_PHRASES):
            return True
        return any(s in lower for s in cls.LIVE_SIGNALS)

    @classmethod
    def search_query(cls, text: str) -> str:
        query = text.strip()
        lower = query.lower()
        for phrase in sorted(cls.EXPLICIT_PHRASES, key=len, reverse=True):
            if phrase in lower:
                query = query[lower.index(phrase) + len(phrase):].strip()
                break
        for prefix in ("jarvis,", "hey jarvis,", "jarvis"):
            if query.lower().startswith(prefix):
                query = query[len(prefix):].strip()
        return query or text


class CompositeWebSearch:
    def __init__(self) -> None:
        self._ddg = DuckDuckGoSearch()
        self._cache: dict[str, tuple[float, list[dict]]] = {}

    async def search(self, query: str) -> list[dict]:
        key = query.lower().strip()
        import time

        cached = self._cache.get(key)
        if cached and time.time() < cached[0]:
            return cached[1]

        results: list[dict] = []
        if WeatherSearch.is_weather_query(query):
            location = WeatherSearch.location(query)
            try:
                summary = await WeatherSearch.fetch(location)
                results.append({
                    "title": f"Weather: {location}",
                    "url": f"https://wttr.in/{location}",
                    "snippet": summary,
                })
            except JarvisError:
                pass

        results.extend(await self._ddg.search(query))
        results = results[:8]
        self._cache[key] = (time.time() + 300, results)
        return results
