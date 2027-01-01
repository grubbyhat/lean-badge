"""Loopback integration test, using a recorded mainnet group and a local test identity."""
import asyncio
import base64
import hashlib
import socket
import sys
import time
from pathlib import Path
from unittest.mock import patch
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from websockets.asyncio.client import connect
from websockets.exceptions import InvalidStatus
import server


def packets(raw):
    assert hashlib.sha256(raw).hexdigest() == "88def3f0789fa08788b8f3bf73205e8f0972396ce0b64cbb9375b87860d6a824"
    return ([raw[i:i+1203] for i in range(0,38496,1203)] +
            [raw[i:i+1228] for i in range(38496,len(raw),1228) if raw[i+64]])


def collect(ps):
    c = server.Collector()
    for p in ps:
        result = c.add(p)
        if result:
            return result


async def test(rows):
    assert collect(rows) == rows[:36]
    assert collect(rows[1:]) is None
    assert collect(rows[:32]*2) is None
    changed = rows[0][:95]+b"test"+rows[0][99:]
    assert collect([changed]+rows[1:36]) is None
    key = Ed25519PrivateKey.generate()
    server.KEYS["test"] = key.public_key()
    server.PUBLIC = False
    server.BADGE = "EXAMPLE"
    server.HOST = "demo.invalid"
    fields = ["lean",server.BADGE,"test",str(int(time.time()*1000)),"0123456789abcdef"]
    sig = key.sign("\n".join(["badge-ws-v1",server.HOST]+fields).encode())
    ticket = ".".join(fields+["test",base64.urlsafe_b64encode(sig).decode().rstrip("=")])
    with socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as sender:
        sender.bind(("127.0.0.1",0))
        with socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as tmp:
            tmp.bind(("127.0.0.1",0))
            server.PORT = tmp.getsockname()[1]
        async with server.serve(server.deliver,"127.0.0.1",0,process_request=server.allow) as relay:
            path = "ws://127.0.0.1:%d/sample" % relay.sockets[0].getsockname()[1]
            async with connect(path+"?badge_ticket="+ticket,proxy=None) as client:
                await asyncio.sleep(.35)
                for packet in reversed(rows[:36]):
                    sender.sendto(packet,("127.0.0.1",server.PORT))
                received = [p async for p in client]
                assert received == rows[:36]
            try:
                async with connect(path,proxy=None):
                    raise AssertionError("missing ticket was accepted")
            except InvalidStatus as e:
                assert e.response.status_code == 403
    await public_test(rows[:36],key)
    print("ok loopback UDP -> selector -> WebSocket -> 36 matching raw packets")


async def public_test(rows,key):
    # Local-only ticket issuer for the isolated loopback server.
    counter=0
    def issue(app,badge,owner):
        nonlocal counter
        counter+=1
        fields=[app,badge,owner,str(int(time.time()*1000)),f"{counter:016x}"]
        sig=key.sign("\n".join(["badge-ws-v1",server.HOST]+fields).encode())
        return "/sample?badge_ticket="+".".join(fields+["test",base64.urlsafe_b64encode(sig).decode().rstrip("=")])
    issued=issue("lean","AB1111","user1")
    assert not server.permit(issued)
    server.PUBLIC=True
    assert not server.permit(issued.replace("AB1111","AB2222"))
    assert not server.permit(issue("other","AB1111","user1"))
    assert not server.permit(issue("lean","eAB111","user1"))
    server.NEXT_CAPTURE=0
    count=0
    async def group():
        nonlocal count
        count+=1
        return rows
    with patch.object(server,"sample",group):
        async with server.serve(server.deliver,"127.0.0.1",0,process_request=server.allow) as relay:
            host="ws://127.0.0.1:%d" % relay.sockets[0].getsockname()[1]
            async def receive(ticket):
                async with connect(host+ticket,proxy=None) as conn:
                    return [packet async for packet in conn]
            first=asyncio.create_task(receive(issued))
            other=asyncio.create_task(receive(issue("lean-bp26","CD2222","user2")))
            a,b=await asyncio.gather(first,other)
            assert a==b==rows and count==1 and server.ACTIVE==0
            assert not server.permit(issued)
            assert await receive(issue("lean","AB1111","user1"))==[b"BUSY"]
            assert await receive(issue("lean","EF3333","user2"))==[b"BUSY"]
            assert count==1
    print("ok two signed badge identities, one capture, separate deliveries and limits")


if __name__ == "__main__":
    with patch.dict("os.environ",{"ACTIVATE_PROVIDER":"0"}):
        asyncio.run(test(packets(Path(sys.argv[1]).read_bytes())))
