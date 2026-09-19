import os
from pathlib import Path

from dotenv import load_dotenv

load_dotenv(Path(__file__).resolve().parents[2] / ".env")

HOST = os.getenv("JARVIS_BACKEND_HOST", "127.0.0.1")
PORT = int(os.getenv("JARVIS_BACKEND_PORT", "8765"))
PROVIDER = os.getenv("JARVIS_PROVIDER", "local")
OLLAMA_MODEL = os.getenv("OLLAMA_MODEL", "llama3.2")
OLLAMA_BASE_URL = os.getenv("OLLAMA_BASE_URL", "http://127.0.0.1:11434")
OLLAMA_THINK = os.getenv("OLLAMA_THINK", "false").lower() == "true"
OLLAMA_MAX_MESSAGES = int(os.getenv("OLLAMA_MAX_MESSAGES", "8"))
OPENAI_API_KEY = os.getenv("OPENAI_API_KEY", "")
GEMINI_API_KEY = os.getenv("GEMINI_API_KEY", "")
DEFAULT_CITY = os.getenv("JARVIS_DEFAULT_CITY", "Delhi")
TIMEZONE = os.getenv("JARVIS_TIMEZONE", "Asia/Kolkata")
INDEX_ROOTS = os.getenv("JARVIS_INDEX_ROOTS", "")
