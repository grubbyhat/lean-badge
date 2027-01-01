"""Fresh Solana sets or a full slot for authorized BP26 clients."""
import asyncio
import base64
import collections
import hashlib
import json
import logging
import os
import re
import socket
import struct
import time
import urllib.parse
import urllib.request
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
from cryptography.exceptions import InvalidSignature
from websockets.asyncio.server import serve

HOST = os.getenv("RELAY_HOST", "")
BADGE = os.getenv("RELAY_BADGE", "")
# Private by default. Opt in only with permission to share samples.
PUBLIC = os.getenv("RELAY_PUBLIC_BP26") == "1"
PUBLIC_BLOCKS = PUBLIC and os.getenv("RELAY_PUBLIC_BLOCKS") == "1"
APPS = {"lean", "lean-bp26"}
PORT = 18787
SEEN = {}
KEYS = {}
RECENT = {}
ADMITTED = collections.deque()
ACTIVE = 0
IN_FLIGHT = None
NEXT_CAPTURE = 0.0
MAX_CLIENTS = 8

def load_key():
    with urllib.request.urlopen("https://badge-api.solana.com/api/http/key", timeout=5) as r:
        v = json.loads(r.read(4096))
    if v["alg"] != "Ed25519":
        raise ValueError("unexpected ticket algorithm")
    return v["id"], Ed25519PublicKey.from_public_bytes(base64.b64decode(v["key"], validate=True))

def permit(url):
    try:
        path = urllib.parse.urlsplit(url)
        if path.path != "/sample" or not HOST or not (PUBLIC or BADGE) or len(url)>512:
            return False
        q = urllib.parse.parse_qs(path.query, strict_parsing=True, max_num_fields=1)
        app, badge, owner, stamp, nonce, kid, signature = q["badge_ticket"][0].split(".")
        now = int(time.time() * 1000)
        if PUBLIC:
            if app not in APPS or not re.fullmatch(r"[A-Z0-9]{6}",badge):
                return False
        elif app != "lean" or badge != BADGE:
            return False
        if (not re.fullmatch(r"[a-zA-Z0-9_-]{1,128}",owner)
            or not re.fullmatch(r"[0-9a-f]{16}",nonce) or not re.fullmatch(r"\d{13}",stamp)
            or abs(now-int(stamp)) >= 60000 or not re.fullmatch(r"[a-zA-Z0-9_-]{86}",signature)):
            return False
        message = "\n".join(("badge-ws-v1", HOST, app, badge, owner, stamp, nonce)).encode()
        KEYS[kid].verify(base64.urlsafe_b64decode(signature+"=="),message)
        for k,expiry in list(SEEN.items()):
            if expiry <= now:
                del SEEN[k]
        if nonce in SEEN or len(SEEN) >= 4096:
            return False
        SEEN[nonce] = int(stamp)+60000
        return (badge,owner)
    except (ValueError, KeyError, IndexError, InvalidSignature):
        return False

# Same format as Solana Shred.lean in Lean Client. A common Merkle root checks
# group consistency. It isn't a leader signature or consensus verification.
def root(p, i):
    end = len(p) - 120 - (64 if p[64] in (0xB6,0x76) else 0)
    node = hashlib.sha256(b"\0SOLANA_MERKLE_SHREDS_LEAF"+p[64:end]).digest()
    for pos in range(end,end+120,20):
        other = p[pos:pos+20]
        pair = other+node[:20] if i&1 else node[:20]+other
        node = hashlib.sha256(b"\x01SOLANA_MERKLE_SHREDS_NODE"+pair).digest()
        i >>= 1
    return node

def parse(p):
    if len(p) not in (1203,1228):
        return
    kind,slot,index,version,group=struct.unpack_from("<BQIH I",p,64)
    if not 0 < slot < 2**31 or group >= 32768 or group % 32 or not group <= index < group+32:
        return
    i=index-group
    if kind in (0x96,0xB6) and len(p)==1203:
        if not 88 <= int.from_bytes(p[86:88],"little") <= (1051 if kind==0x96 else 987):
            return
    elif kind in (0x66,0x76) and len(p)==1228:
        if struct.unpack_from("<HHH",p,83) != (32,32,i):
            return
        i += 32
    else:
        return
    return (slot,group,version,kind in (0xB6,0x76),p[:64]),i

class Collector:
    def __init__(self):
        self.groups = collections.OrderedDict()

    def add(self,p):
        item=parse(p)
        if item is None:
            return
        key,i=item
        data,code=self.groups.setdefault(key,({},{}))
        if len(self.groups)>32:
            self.groups.popitem(last=False)
        (data if i<32 else code).setdefault(i,p)
        if len(data)!=32 or len(code)<4:
            return
        del self.groups[key]
        group = list(sorted(data.items())) + list(sorted(code.items()))[:4]
        if len({root(b,pos) for pos,b in group}) != 1:
            return
        return [b for _,b in group]

async def sample():
    # Bind only on demand. A locally running provider client forwards raw
    # datagrams to this loopback address. No API key passes through this service.
    collector=Collector()
    loop=asyncio.get_running_loop()
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.bind(("127.0.0.1",PORT))
        sock.setblocking(False)
        # Only the separate short-lived provider unit can read its credential.
        # The badge and this WebSocket process never receive it.
        if os.getenv("ACTIVATE_PROVIDER")=="1":
            with open("/run/lean-shreds/request","w",encoding="ascii") as event:
                event.write("sample\n")
        deadline=time.monotonic()+7
        for n in range(60000):
            if n%128==0:
                await asyncio.sleep(0)
                if time.monotonic()>deadline:
                    break
            packet=await loop.sock_recv(sock,1400)
            rows=collector.add(packet)
            if rows:
                return rows

def admit(identity):
    now = time.monotonic()
    while ADMITTED and ADMITTED[0] <= now-60:
        ADMITTED.popleft()
    if len(ADMITTED)>=80 or ACTIVE>=MAX_CLIENTS:
        return False
    for key in list(RECENT):
        times = RECENT[key]
        while times and times[0] <= now-60:
            times.popleft()
        if not times:
            del RECENT[key]
    # Rate-limit both the device and its owner, even across app IDs.
    for key in enumerate(identity):
        times = RECENT.get(key)
        if times and (now-times[-1]<3 or len(times)>=6):
            return False
    for key in enumerate(identity):
        RECENT.setdefault(key,collections.deque()).append(now)
    ADMITTED.append(now)
    return True

async def allow(ws,req):
    identity=permit(req.path)
    if not identity:
        return ws.respond(403, "Badge ticket required\n")
    ws.full_allowed=PUBLIC_BLOCKS or bool(BADGE and identity[0]==BADGE)
    wants_block=any(PROTO in h for h in req.headers.get_all("Sec-WebSocket-Protocol"))
    if wants_block and not ws.full_allowed:
        return ws.respond(403, "Full blocks disabled for this badge\n")
    ws.admitted=admit(identity)

# Coalesce while waiting to capture, never after the first packet.
PROTO = "lean-slot-v1"
FULL_ACTIVE = 0
FULL_TASK = None
MAX_FULL = 4
CAPTURE_LOCK = asyncio.Lock()

def select_protocol(ws, offered):
    return PROTO if PROTO in offered else None

def digest(data):
    return hashlib.sha256(data).digest()

def pack_slot(slot, sets):
    payloads, frames, proofs = [], [], []
    prev = None
    for g, group in enumerate(sets):
        rows = [group[i] for i in range(36)]
        current = root(rows[0],0)
        for i,p in enumerate(rows):
            if (parse(p) != ((slot,32*g,rows[0][77] | rows[0][78]<<8,False,rows[0][:64]),i)
                or root(p,i)!=current or (prev is not None and p[-152:-120]!=prev)):
                raise ValueError("inconsistent set")
            if i<32 and bool(p[85]&128)!=(g==len(sets)-1 and i==31):
                raise ValueError("invalid terminal flag")
        prev=current
        proofs.append([current.hex(),rows[0][:64].hex()])
        payload=b"".join(p[88:int.from_bytes(p[86:88],"little")] for p in rows[:32])
        if not payload:
            raise ValueError("empty set")
        payloads.append(payload)
        missing=digest(b"".join(rows[i][64:1051] for i in (0,1,2,31)))
        kept=[p[64:1051] for p in rows[3:31]]+[p[89:1076] for p in rows[32:36]]
        for k in range(8):
            frames.append(struct.pack("<I",8*g+k)+b"".join(kept[4*k:4*k+4])+(missing if k==0 else b""))
    full=b"".join(payloads)
    check=digest(b"".join(map(digest,payloads)))
    header=struct.pack("<4sIII",b"LB01",slot,len(sets),len(full))+check
    audit=dict(slot=slot,sets=len(sets),size=len(full),payload=digest(full).hex(),
               check=check.hex(),last=full[-40:-8].hex(),proofs=proofs)
    return [header]+frames,audit

class Slots:
    def __init__(self):
        self.after=None
        self.pending={}
        self.ends={}

    def add(self,p):
        item=parse(p)
        if item is None:
            return
        (slot,index,version,tail,sig),i=item
        if self.after is None:
            self.after=slot
        if slot<=self.after or tail or index>=40*32 or i>=36:
            return
        if slot not in self.pending and len(self.pending)>=3:
            oldest=min(self.pending)
            if slot<oldest:
                return
            del self.pending[oldest]
            self.ends.pop(oldest,None)
        groups=self.pending.setdefault(slot,{})
        g=index//32
        group=groups.setdefault(g,{})
        group.setdefault(i,p)
        if i==31 and p[85]&192==192:
            self.ends[slot]=g+1
        n=self.ends.get(slot)
        if n and len(groups)==n and all(len(groups.get(j,{}))==36 for j in range(n)):
            del self.pending[slot]
            self.ends.pop(slot)
            try:
                return pack_slot(slot,[groups[j] for j in range(n)])
            except ValueError:
                return

async def whole():
    collector=Slots()
    loop=asyncio.get_running_loop()
    with socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as sock:
        sock.setsockopt(socket.SOL_SOCKET,socket.SO_RCVBUF,4*1024*1024)
        sock.bind(("127.0.0.1",PORT))
        sock.setblocking(False)
        if os.getenv("ACTIVATE_PROVIDER")=="1":
            with open("/run/lean-shreds/request","w",encoding="ascii") as event:
                event.write("sample\n")
        for i in range(100000):
            if i%128==0:
                await asyncio.sleep(0)
            result=collector.add(await loop.sock_recv(sock,1400))
            if result:
                return result

async def capture_slot():
    global NEXT_CAPTURE,FULL_TASK
    try:
        async with CAPTURE_LOCK:
            await asyncio.sleep(max(.2,NEXT_CAPTURE-time.monotonic()))
            NEXT_CAPTURE=time.monotonic()+5
            FULL_TASK=None
            result=await asyncio.wait_for(whole(),10)
        if result:
            frames,audit=result
            if os.getenv("ACTIVATE_PROVIDER")=="1":
                with open("/run/lean-shreds/latest.json.tmp","w",encoding="ascii") as f:
                    json.dump(audit,f)
                os.replace("/run/lean-shreds/latest.json.tmp","/run/lean-shreds/latest.json")
            print("Fresh slot",audit["slot"],"sets",audit["sets"],"bytes",audit["size"],flush=True)
            return frames,audit
    except (OSError,TimeoutError):
        return None

async def deliver_slot(ws):
    global FULL_ACTIVE,FULL_TASK
    if FULL_ACTIVE>=MAX_FULL:
        await ws.send(b"BUSY")
        return
    FULL_ACTIVE+=1
    try:
        if FULL_TASK is None or FULL_TASK.done():
            FULL_TASK=asyncio.create_task(capture_slot())
        result=await asyncio.shield(FULL_TASK)
        if not result:
            await ws.send(b"WAIT")
            print("No complete fresh slot",flush=True)
            return
        frames,audit=result
        async with asyncio.timeout(42):
            for frame in frames:
                await ws.send(frame)
                await asyncio.sleep(.065)
        print("Sent Wi-Fi block",audit["slot"],flush=True)
    finally:
        FULL_ACTIVE-=1

async def capture_group():
    async with CAPTURE_LOCK:
        return await capture_one()

async def capture_one():
    global NEXT_CAPTURE
    # Coalesce simultaneous presses into one new group. No cache or backlog.
    await asyncio.sleep(max(0.1, NEXT_CAPTURE-time.monotonic()))
    NEXT_CAPTURE=time.monotonic()+5
    try:
        return await asyncio.wait_for(sample(),8)
    except (OSError,TimeoutError):
        return None

async def deliver(ws):
    global ACTIVE,IN_FLIGHT
    if not ws.admitted or ACTIVE>=MAX_CLIENTS:
        await ws.send(b"BUSY")
        return
    ACTIVE+=1
    try:
        if ws.subprotocol==PROTO:
            if ws.full_allowed:
                await deliver_slot(ws)
            return
        if IN_FLIGHT is None or IN_FLIGHT.done():
            IN_FLIGHT=asyncio.create_task(capture_group())
        rows=await asyncio.shield(IN_FLIGHT)
        if not rows:
            await ws.send(b"WAIT")
            print("No complete fresh set",flush=True)
            return
        async with asyncio.timeout(6):
            for p in rows:
                await ws.send(p)
                await asyncio.sleep(0.055)
        print("Sent 36 shreds, slot",parse(rows[0])[0][0],flush=True)
    finally:
        ACTIVE-=1

async def main():
    if not HOST or not (PUBLIC or BADGE):
        raise RuntimeError("configure RELAY_HOST and RELAY_BADGE or opt in to public BP26 access")
    if os.getenv("ACTIVATE_PROVIDER")=="1":
        # The path trigger needs an existing file after service restarts.
        with open("/run/lean-shreds/request","a",encoding="ascii"):
            pass
    key_id,key=await asyncio.to_thread(load_key)
    KEYS[key_id]=key
    async with serve(deliver,"127.0.0.1",18786,process_request=allow,
                     subprotocols=[PROTO],select_subprotocol=select_protocol,
                     server_header=None,compression=None,max_size=256,max_queue=2,
                     close_timeout=2,open_timeout=5):
        while True:
            await asyncio.sleep(3600)
            try:
                key_id,key=await asyncio.to_thread(load_key)
                KEYS.clear()
                KEYS[key_id]=key
            except Exception:
                print("Ticket key refresh unavailable",flush=True)

if __name__=="__main__":
    logging.getLogger("websockets").disabled=True
    logging.getLogger("websockets.server").disabled=True
    asyncio.run(main())
