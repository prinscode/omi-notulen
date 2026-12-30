import io,json,unittest,tempfile,uuid
from pathlib import Path
from unittest.mock import patch
import service as s

class TestService(unittest.TestCase):
    def setUp(self):
        tmp=tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.folder=Path(tmp.name)
        self.segments=[{"ms":400,"text":"Eva deelt vrijdag het rapport."}]
        self.rev=uuid.uuid4().hex
        s.save(self.folder,{"rev":self.rev,"status":"notes","segments":self.segments})
        key=self.folder/"key"
        key.write_text("test-only")
        k=patch.object(s,"KEY",key)
        k.start()
        self.addCleanup(k.stop)
    def test_summary(self):
        notes={"summary":"Rapport","actions":[{"text":"Rapport delen","owner":"Eva","due":"vrijdag","ref":1}],"questions":[],"decisions":[]}
        reply={"choices":[{"message":{"content":json.dumps(notes)}}]}
        with patch("urllib.request.urlopen",return_value=io.BytesIO(json.dumps(reply).encode())) as send:
            s.process(self.folder,self.rev)
            body=json.loads(send.call_args.args[0].data)
            self.assertEqual(body["model"],"deepseek-flash")
            self.assertIn("Eva",body["messages"][1]["content"])
            result=s.load(self.folder)["notes"]
            self.assertEqual(result["title"],"Rapport")
            self.assertEqual(result["chapters"],[{"title":"Rapport","ref":1}])
            self.assertEqual(result["actions"],notes["actions"])

    def test_bookmarks_and_chapters(self):
        segments=[{"ms":0,"endMs":18000,"text":"Intro"},
                  {"ms":40000,"text":"Planning"},
                  {"ms":75000,"text":"Afsluiting"}]
        private={"marks":[42000,150000],"entries":[{"text":"private memo"}]}
        notes={"summary":"Plan","title":"Nieuwe planning","actions":[],"questions":[],"decisions":[],
               "chapters":[{"ref":2,"title":"Planning"},{"ref":1,"title":"Intro"},
                           {"ref":5,"title":"Onbekend"}],
               "highlights":[{"id":1,"text":"Planning besproken"},{"id":2,"text":"Onjuist"}]}
        reply={"choices":[{"message":{"content":json.dumps(notes)}}]}
        with patch("urllib.request.urlopen",return_value=io.BytesIO(json.dumps(reply).encode())) as send:
            result=s.summarize(segments,s.parse_marks(private))
        content=json.loads(send.call_args.args[0].data)["messages"][1]["content"]
        self.assertNotIn("private memo",content)
        self.assertEqual(json.loads(content)["markeringen"],[{"id":1,"from":1,"to":2}])
        self.assertEqual(result["title"],"Nieuwe planning")
        self.assertEqual([x["ref"] for x in result["chapters"]],[1,2])
        self.assertEqual(result["highlights"],[notes["highlights"][0]])

    def test_mark_validation_and_legacy(self):
        self.assertEqual(s.parse_marks(self.segments),[])
        for tags in ([-1],[True],["test"],{}):
            with self.assertRaises(ValueError):
                s.parse_marks({"marks":tags})
        self.assertEqual(s.windows(self.segments,[30400,30401]),[{"id":1,"from":1,"to":1}])

    def test_upload_and_correct_with_markers(self):
        def send(action,body):
            handler=object.__new__(s.Handler)
            handler.command="POST"
            handler.path="/"+mid+"/"+action
            handler.headers={"X-Omi-App":"1","Tailscale-User-Login":"local",
                "X-Offset":"5","Content-Length":str(len(body))}
            handler.rfile=io.BytesIO(body)
            handler.connection=unittest.mock.Mock()
            status, state=handler.request_data()
            self.assertEqual(status,200)
            return state
        mid=str(uuid.uuid4())
        login=self.folder/"login"
        login.write_text("local")
        target=self.folder/mid
        target.mkdir()
        (target/"audio").write_bytes(b"audio")
        with patch.object(s,"ROOT",self.folder),patch.object(s,"LOGIN",login),patch.object(s,"jobs"):
            self.assertEqual(send("start",b'{"marks":[12000]}')["marks"],[12000])
            self.assertEqual(send("notes",json.dumps(self.segments).encode())["marks"],[])
            result=send("notes",json.dumps({"segments":self.segments,"marks":[1000],"entries":["secret"]}).encode())
            self.assertEqual(result["marks"],[1000])
            self.assertNotIn("secret",json.dumps(s.load(target)))

    def test_reject_invented_reference(self):
        with self.assertRaises(ValueError):
            s.validate({"summary":"Test","actions":[],"questions":[],"decisions":[{"text":"a","ref":2}]},1)
    def test_stale_job(self):
        with patch("urllib.request.urlopen") as send:
            s.process(self.folder,"old")
            send.assert_not_called()
    def test_failed_calls_keep_transcript(self):
        with patch("time.sleep"),patch("urllib.request.urlopen",side_effect=TimeoutError()) as send:
            s.process(self.folder,self.rev)
            self.assertEqual(send.call_count,4)
            self.assertEqual(s.load(self.folder)["segments"],self.segments)
            self.assertEqual(s.load(self.folder)["status"],"notesError")

if __name__=="__main__":unittest.main()
