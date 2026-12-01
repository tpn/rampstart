"""War Thunder localhost telemetry -> native-preserving TARGET LED receiver.

Only aircraft gear and airbrake position are reported. No game memory access,
injection, combat automation, or fabricated RWR/electrical indications.
"""
import argparse,json,math,socket,struct,time,urllib.request
HTTP=urllib.request.build_opener(urllib.request.ProxyHandler({}))
def percent(state,key):
    v=state.get(key)
    if isinstance(v,bool) or not isinstance(v,(float,int)) or not math.isfinite(v):return None
    return max(0,min(100,round(v)))
def payload(state):
    if not isinstance(state,dict) or state.get('valid') is not True:return None
    gear=percent(state,'gear, %');brake=percent(state,'airbrake, %')
    # Missing data remains dark rather than being treated as a valid zero.
    down=int(gear is not None and gear>=99)
    transit=int(gear is not None and 1<gear<99)
    return f'uN1{down}L1{down}R1{down}W1{transit}B3{brake or 0:03d}'
def send(sock,text):
    data=text.encode('ascii');sock.sendall(struct.pack('<H',len(data)+2)+data)
def run(stop_file=None,port=29915):
    from pathlib import Path
    sock=None;active=False;last=None;last_send=0
    while not stop_file or not Path(stop_file).exists():
        try:
            if sock is None:
                sock=socket.create_connection(('127.0.0.1',port),timeout=1)
                send(sock,'vWWarThunder-1.0');send(sock,'q')
                active=False;last=None;last_send=0
            try:
                # The hangar returns valid aircraft state too. An active map is
                # required so a parked hangar model cannot light the gear lamps.
                with HTTP.open('http://127.0.0.1:8111/map_info.json',timeout=0.6) as r:map_info=json.load(r)
                if isinstance(map_info,dict) and map_info.get('valid') is True:
                    with HTTP.open('http://127.0.0.1:8111/state',timeout=0.6) as r:state=json.load(r)
                    data=payload(state)
                else:data=None
            except (OSError,ValueError):data=None
            now=time.monotonic()
            if data is None:
                if active:send(sock,'q');active=False;last=None
            else:
                if not active:
                    send(sock,'mF-16C_50');active=True
                if data!=last or now-last_send>=1:
                    send(sock,data);last=data;last_send=now
        except OSError:
            if sock:sock.close()
            sock=None;active=False
        time.sleep(0.2)
    if sock:
        try:send(sock,'q')
        except OSError:pass
        sock.close()
if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('--stop-file');p.add_argument('--port',type=int,default=29915)
    a=p.parse_args();run(a.stop_file,a.port)
