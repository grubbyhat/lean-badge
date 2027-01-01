"""Full-block transport test using an authorized local fixture."""
import asyncio
import base64
import hashlib
import os
import struct
import sys
import time
from pathlib import Path
from unittest.mock import patch
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from websockets.asyncio.client import connect
from websockets.exceptions import InvalidStatus
import server

async def run(raw):
    assert hashlib.sha256(raw).hexdigest()=="57927ad16e421871264a46264395f727cefbaf8634101b37b6fddbbc74c1d426"
    packets=[]
    for off in range(0,len(raw),43408):
        group=raw[off:off+43408]
        packets.extend(group[i:i+1203] for i in range(0,38496,1203))
        packets.extend(group[i:i+1228] for i in range(38496,43408,1228))
    def collect(ps):
        c=server.Slots()
        c.after=488744003
        for p in ps:
            res=c.add(p)
            if res:
                return res
    assert not collect(packets[1:])
    assert not collect([packets[0][:123]+b'bad'+packets[0][126:]]+packets[1:])
    frames,audit=collect(reversed(packets))
    assert audit["payload"]=="121ef2482013a2221d3c8033ee7866ba03ea8595302d79cd8a9b69684749a627"
    assert audit["check"]=="16b423044cf6450fe134595a9b3e7cad6ffc15832d8c5c9c907601130cba6a5e"
    assert len(frames)==233 and max(map(len,frames))<=4096
    for i,frame in enumerate(frames[1:]):
        assert struct.unpack_from("<I",frame)[0]==i
        g=packets[i//8*36:][:36]
        kept=[p[64:1051] for p in g[3:31]]+[p[89:1076] for p in g[32:36]]
        assert frame[4:3952]==b"".join(kept[4*(i%8):4*(i%8+1)])
    print("ok ordered frames, missing and corrupt sets")
    await transport(frames,audit)

async def transport(frames=None,audit=None):
    key=Ed25519PrivateKey.generate()
    server.KEYS["test"]=key.public_key()
    server.PUBLIC=True
    server.PUBLIC_BLOCKS=False
    server.HOST="demo.invalid"
    server.BADGE="AB1111"
    def issue(badge,app):
        fields=[app,badge,badge,str(int(time.time()*1000)),os.urandom(8).hex()]
        sig=key.sign("\n".join(["badge-ws-v1",server.HOST]+fields).encode())
        return "/sample?badge_ticket="+".".join(fields+["test",base64.urlsafe_b64encode(sig).decode().rstrip("=")])
    calls=0
    live_capture=server.whole
    async def fixture():
        nonlocal calls,frames,audit
        calls+=1
        if frames is None:
            with patch.dict(os.environ,ACTIVATE_PROVIDER='1'):
                frames,audit=await live_capture()
        return frames,audit
    with patch.object(server,"whole",fixture), patch.dict(os.environ,ACTIVATE_PROVIDER='0'):
        async with server.serve(server.deliver,"127.0.0.1",0,process_request=server.allow,
                   subprotocols=[server.PROTO],select_subprotocol=server.select_protocol) as srv:
            addr="ws://127.0.0.1:%d"%srv.sockets[0].getsockname()[1]
            def request(badge,app="lean"):
                return connect(addr+issue(badge,app),subprotocols=[server.PROTO],proxy=None)
            try:
                async with request("CD2222"):
                    raise AssertionError("not a private transport")
            except InvalidStatus as e:
                assert e.response.status_code==403
            server.PUBLIC_BLOCKS=True
            async def receive(badge,app):
                async with request(badge,app) as ws:
                    assert ws.subprotocol==server.PROTO
                    return [p async for p in ws]
            a,b=await asyncio.gather(receive('CD2222','lean'),receive('EF3333','lean-bp26'))
            assert a==b==frames and calls==1 and server.FULL_ACTIVE==0
            assert len(a)==1+audit["sets"]*8
            print("ok both identities, one capture",audit["slot"],audit["sets"],audit["size"],audit["check"])
            server.NEXT_CAPTURE=0
            with patch.object(server,'whole',return_value=None):
                assert await receive("GH4444","lean")==[b"WAIT"]
            assert await receive("GH4444","lean")==[b"BUSY"]
            assert server.FULL_ACTIVE==0
            assert server.select_protocol(None,[]) is None
    print("ok private and public scope, WAIT, BUSY, legacy negotiation")

if __name__=="__main__":
    asyncio.run(transport() if sys.argv[1]=="--live" else run(Path(sys.argv[1]).read_bytes()))
