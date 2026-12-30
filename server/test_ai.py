import io
import json
import tempfile
import unittest
import uuid
from pathlib import Path
from unittest.mock import Mock, patch

import ai
import service as s


class ProviderTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        for field, value in (("ROOT", self.root), ("KEY", self.root/"key"),
                             ("LOGIN", self.root/"login"), ("jobs", Mock())):
            change = patch.object(s, field, value)
            change.start()
            self.addCleanup(change.stop)
        s.LOGIN.write_text("test-login")
        s.KEY.write_text("old-secret-test")
        self.job = str(uuid.uuid4())
        self.folder = self.root/self.job
        self.folder.mkdir()
        self.segments = [{"text":"Hello", "ms":20, "endMs":500}]

    def api(self, path, data=None, login="test-login", status=200):
        h = object.__new__(s.Handler)
        h.path = path
        h.command = "POST" if data else "GET"
        content = json.dumps(data).encode() if data else b""
        h.headers = {"Tailscale-User-Login":login, "X-Omi-App":"1", "Content-Length":len(content), "X-Offset":3}
        h.connection = Mock()
        h.rfile = io.BytesIO(content)
        code, result = h.request_data()
        self.assertEqual(code, status)
        self.assertNotIn("secret", json.dumps(result))
        return result

    def add(self, provider="OpenAI", name="Werk"):
        result = self.api("/accounts", {"op":"add","name":name,"provider":provider,"key":name+"-secret-test"})
        return next(a["id"] for a in result["accounts"] if a["name"]==name)

    def test_accounts_isolated(self):
        self.api("/accounts", {"op":"remove","id":"deepseek"}, login="wrong", status=403)
        self.api("/chat", {"question":"?"}, login="", status=403)
        a,b = self.add(), self.add(name="Thuis")
        self.assertEqual(len(self.api("/health")["accounts"]), 3)
        self.api("/accounts", {"op":"replace","id":a,"key":"replacement-secret"})
        self.assertEqual(ai.resolve(s.KEY,a+":gpt-4.1-mini","text")[2], "replacement-secret")
        self.assertEqual(ai.resolve(s.KEY,b+":gpt-transcribe","audio")[2], "Thuis-secret-test")
        self.assertEqual(ai.resolve(s.KEY,ai.LEGACY,"text")[2], "old-secret-test")
        self.api("/accounts", {"op":"remove","id":a})
        with self.assertRaises(ai.MissingKey): ai.resolve(s.KEY,a+":gpt-4.1-mini","text")
        with self.assertRaises(ai.MissingKey): ai.resolve(s.KEY,b+":gpt-transcribe","text")

    def test_chat_context_and_follow_up(self):
        model = self.add()+":gpt-4.1-mini"
        data = {"model":model, "question":"Wanneer?", "turns":[{"question":"Wat?", "answer":"Rapport"}],
                "sources":[{"kind":"Chat","title":"Eerder","text":"Vrijdag","entries":"private"},
                           {"kind":"Opname","title":"Sessie","text":"[01:55] Rapport"}]}
        reply = {"choices":[{"message":{"content":"Vrijdag"}}]}
        with patch("urllib.request.urlopen",return_value=io.BytesIO(json.dumps(reply).encode())) as send:
            self.assertEqual(self.api("/chat",data), {"answer":"Vrijdag"})
            req = send.call_args.args[0]
            self.assertEqual(req.full_url,"https://api.openai.com/v1/chat/completions")
            self.assertEqual(req.get_header("Authorization"),"Bearer Werk-secret-test")
            body = json.loads(req.data)
            self.assertNotIn("private",str(body))
            self.assertNotIn("response_format",body)
            self.assertIn("Vrijdag",body["messages"][1]["content"])
            self.assertIn("[01:55]",body["messages"][1]["content"])
            self.assertEqual(body["messages"][-2], {"role":"assistant","content":"Rapport"})
            self.assertEqual(body["messages"][-1]["content"],"Wanneer?")
            data["model"]="invalid"
            self.assertIn("error",self.api("/chat",data))
            send.assert_called_once()

    def test_audio_and_notes_different_providers(self):
        audio = self.add("Groq")+":whisper-large-v3"
        writer = self.add("Gemini","Thuis")+":gemini-helium"
        (self.folder/"audio").write_bytes(b"abc")
        r = self.api("/"+self.job+"/start", {"audioModel":audio,"notesModel":writer})
        with patch("ai.cloud_audio",return_value=self.segments) as transcribe, patch("ai.complete",return_value=json.dumps(
                {"summary":"OK","decisions":[],"questions":[],"actions":[]})) as complete:
            s.process(self.folder,r["rev"])
            self.assertEqual(transcribe.call_args.args[0],("Groq","whisper-large-v3","Werk-secret-test"))
            self.assertEqual(complete.call_args.args[0],("Gemini","gemini-helium","Thuis-secret-test"))
        self.assertEqual(self.api("/"+self.job+"/job")["status"],"done")

    def test_groq_and_gpt_timing(self):
        import numpy as np
        samples = np.zeros(48000,dtype=np.float32)
        with patch("faster_whisper.audio.decode_audio",return_value=samples), patch(
                "faster_whisper.vad.get_speech_timestamps",return_value=[{"start":16000,"end":48000}]), patch(
                "ai.request",return_value={"segments":[{"text":"Hoi","start":0.5,"end":1.5}]}) as request:
            self.assertEqual(ai.cloud_audio(("Groq","whisper-large-v3","test"),"",lambda:True),
                             [{"text":"Hoi","ms":1500,"endMs":2500}])
            self.assertIn(b"verbose_json",request.call_args.args[3])
            self.assertIn(b"RIFF",request.call_args.args[3])
            request.return_value={"text":"Dag"}
            self.assertEqual(ai.cloud_audio(("OpenAI","gpt-transcribe","test"),"",lambda:True),
                             [{"text":"Dag","ms":1000,"endMs":3000}])
            self.assertNotIn(b"verbose_json",request.call_args.args[3])

    def test_no_fallback_and_transcript_only(self):
        with patch("ai.request") as external,patch("service.transcribe") as local:
            (self.folder/"audio").write_bytes(b"abc")
            r = self.api("/"+self.job+"/start", {"audioModel":"missing:gpt-transcribe"})
            s.process(self.folder,r["rev"])
            self.assertEqual(s.load(self.folder)["status"],"audioKey")
            for model,status in [("none","transcript"),("unknown:model","key")]:
                r = self.api("/"+self.job+"/notes", {"notesModel":model,"segments":self.segments})
                s.process(self.folder,r["rev"])
                self.assertEqual(s.load(self.folder)["status"],status)
            external.assert_not_called()
            local.assert_not_called()
