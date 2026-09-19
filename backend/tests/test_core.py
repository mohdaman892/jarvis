import pytest

from jarvis.language import LiveContext
from jarvis.spoken_text import plain_text, sanitize_hindi_response
from jarvis.web_search import SearchAdvisor, WeatherSearch


def test_plain_text_strips_emojis():
    output = plain_text("Hello 👍 world!!!")
    assert "👍" not in output
    assert "Hello" in output


def test_search_advisor_detects_weather():
    assert SearchAdvisor.should_search("what is the weather today")


def test_search_advisor_extracts_query():
    assert SearchAdvisor.search_query("search for swift 6").lower() == "swift 6"


def test_weather_location():
    assert WeatherSearch.location("weather in Mumbai") == "Mumbai"


def test_live_context_has_date():
    assert "Current date and time" in LiveContext.snapshot()


def test_hindi_filler_removal():
    text = sanitize_hindi_response("Okay, यह एक जवाब है")
    assert "okay" not in text.lower()
    assert "यह" in text
