"""Private end-to-end test. Uses synthetic speech and no external LLM."""
import json,sys,uuid,time,subprocess
from pathlib import Path
from http.client import HTTPSConnection
from socket import create_connection
host=json.loads(subprocess.check_output(['tailscale','status','--json']))['Self']['DNSName'].rstrip('.')
ip=subprocess.check_output(['tailscale','ip','-4'],text=True).strip()
def request(path,method='GET',data=None,offset=0):
    c=HTTPSConnection(host,8443,timeout=35)
    c._create_connection=lambda addr,*args,**kw:create_connection((ip,addr[1]),*args,**kw)
    c.request(method,path,body=data,headers={'X-Omi-App':'1','X-Offset':str(offset)})
    r=c.getresponse()
    body=json.loads(r.read())
    assert r.status==200, (r.status,body)
    c.close()
    return body
if __name__=='__main__':
    assert not request('/health')['key'], 'Test only before configuring a real account'
    path='/'+str(uuid.uuid4())+'/'
    data=Path(sys.argv[1]).read_bytes()
    try:
        assert request(path+'part','POST',data[:8192])['offset']==8192
        assert request(path+'job')['offset']==8192
        assert request(path+'part','POST',data[8192:],8192)['offset']==len(data)
        assert request(path+'start','POST',b'',len(data))['status']=='working'
        for i in range(90):
            r=request(path+'job')
            if r['status']!='working':break
            time.sleep(1)
        print(r)
        assert r['status']=='key' and 'budget' in str(r['segments']).lower()
        print('PASS: private TLS upload/resume, Whisper transcript and no-key mode')
    finally:
        request(path+'job','DELETE')
        assert request(path+'job')['offset']==0
