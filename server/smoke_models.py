"""Private live smoke test using only a synthetic recording and local Whisper."""
import json
import sys
import time
import uuid
from pathlib import Path
from smoke import request

if __name__ == "__main__":
    info = request("/health")
    assert set(info["providers"]) >= {"DeepSeek", "OpenAI", "Gemini", "Groq"}
    assert all(set(a) == {"name", "id", "provider"} for a in info["accounts"])
    assert info["key"] and any(a["id"] == "deepseek" for a in info["accounts"])
    print("PASS: existing key registered, public metadata only")
    chat = {"model": "unconfigured:test", "question": "Wat?", "turns": [],
            "sources": [{"kind":"Chat", "title":"Test", "text":"Test"}]}
    assert "error" in request("/chat", "POST", json.dumps(chat).encode())
    print("PASS: missing model rejected")
    path = "/" + str(uuid.uuid4()) + "/"
    data = Path(sys.argv[1]).read_bytes()
    options = {"audioModel":"local", "notesModel":"none"}
    try:
        assert request(path+"part", "POST", data)["offset"] == len(data)
        assert request(path+"start", "POST", json.dumps(options).encode(),len(data))["status"] == "working"
        for _ in range(90):
            r = request(path+"job")
            if r["status"] not in ("working","notes"):
                break
            time.sleep(1)
        assert r["status"]=="transcript" and r["segments"] and not r.get("notes")
        print("PASS: private upload, local Whisper, transcript only")
    finally:
        request(path+"job", "DELETE")
        assert request(path+"job")["offset"] == 0
