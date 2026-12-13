"""
PhoneCam Empfaenger (PC) - nimmt die Bilder der iPhone-App entgegen und gibt sie an OBS weiter.

Installation:  pip install aiohttp
Optional:      pip install opencv-python numpy pyvirtualcam      (fuer --virtualcam)

Start:         python phonecam_receiver.py
               python phonecam_receiver.py --virtualcam --mirror

OBS:  Quelle -> Browser -> http://localhost:8080/view   (gespiegelt: ?mirror=1)
      oder Medienquelle -> http://localhost:8080/stream.mjpg
      oder mit --virtualcam: Videoaufnahmegeraet -> "OBS Virtual Camera"
"""
import argparse
import asyncio
import socket
import struct

from aiohttp import web


class Hub:
    frame = None
    cond = None
    vcam = None
    busy = False


hub = Hub()
OPTS = None

VIEW_PAGE = """<!doctype html><html><head><meta charset="utf-8">
<style>html,body{margin:0;background:transparent;overflow:hidden}
img{width:100vw;height:100vh;object-fit:contain;%s}</style></head>
<body><img src="/stream.mjpg"></body></html>"""


def local_ip():
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("8.8.8.8", 80))
        ip = s.getsockname()[0]
        s.close()
        return ip
    except OSError:
        return "127.0.0.1"


def push_virtualcam(jpeg):
    import cv2
    import numpy as np
    import pyvirtualcam
    img = cv2.imdecode(np.frombuffer(jpeg, np.uint8), cv2.IMREAD_COLOR)
    if img is None:
        return
    if OPTS.mirror:
        img = cv2.flip(img, 1)
    img = cv2.cvtColor(img, cv2.COLOR_BGR2RGB)
    h, w = img.shape[:2]
    if hub.vcam is None or (hub.vcam.width, hub.vcam.height) != (w, h):
        if hub.vcam:
            hub.vcam.close()
        hub.vcam = pyvirtualcam.Camera(width=w, height=h, fps=30)
        print(f"Virtuelle Kamera aktiv: {hub.vcam.device} ({w}x{h})")
    hub.vcam.send(img)


async def handle_phone(reader, writer):
    print("iPhone verbunden:", writer.get_extra_info("peername"))
    sock = writer.get_extra_info("socket")
    if sock is not None:
        sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    loop = asyncio.get_running_loop()
    try:
        while True:
            (n,) = struct.unpack(">I", await reader.readexactly(4))
            if n == 0 or n > 20_000_000:
                break
            data = await reader.readexactly(n)
            async with hub.cond:
                hub.frame = data
                hub.cond.notify_all()
            if OPTS.virtualcam and not hub.busy:   # nur das neueste Bild, nie warten
                hub.busy = True
                fut = loop.run_in_executor(None, push_virtualcam, data)
                fut.add_done_callback(lambda _: setattr(hub, "busy", False))
    except (asyncio.IncompleteReadError, ConnectionError):
        pass
    finally:
        writer.close()
        print("iPhone getrennt")


async def mjpeg(request):
    resp = web.StreamResponse(headers={
        "Content-Type": "multipart/x-mixed-replace; boundary=frame",
        "Cache-Control": "no-cache"})
    await resp.prepare(request)
    try:
        while True:
            async with hub.cond:
                await hub.cond.wait()      # immer das NEUESTE Bild, nie eine Warteschlange
                f = hub.frame
            await resp.write(b"--frame\r\nContent-Type: image/jpeg\r\nContent-Length: "
                             + str(len(f)).encode() + b"\r\n\r\n" + f + b"\r\n")
    except (ConnectionResetError, asyncio.CancelledError):
        pass
    return resp


async def view(request):
    flip = "transform:scaleX(-1)" if (request.query.get("mirror") == "1" or OPTS.mirror) else ""
    return web.Response(text=VIEW_PAGE % flip, content_type="text/html")


async def main():
    global OPTS
    p = argparse.ArgumentParser()
    p.add_argument("--port", type=int, default=5000, help="TCP-Port fuer die iPhone-App")
    p.add_argument("--view-port", type=int, default=8080, help="HTTP-Port fuer OBS")
    p.add_argument("--virtualcam", action="store_true", help="als virtuelle Webcam ausgeben")
    p.add_argument("--mirror", action="store_true", help="Bild spiegeln")
    OPTS = p.parse_args()

    hub.cond = asyncio.Condition()
    await asyncio.start_server(handle_phone, "0.0.0.0", OPTS.port)

    app = web.Application()
    app.add_routes([web.get("/stream.mjpg", mjpeg), web.get("/view", view)])
    runner = web.AppRunner(app)
    await runner.setup()
    await web.TCPSite(runner, "127.0.0.1", OPTS.view_port).start()

    print("=" * 56)
    print(f" In der iPhone-App eintragen:  IP {local_ip()}   Port {OPTS.port}")
    print(f" OBS Browser-Quelle:  http://localhost:{OPTS.view_port}/view")
    print(f" OBS Medienquelle:    http://localhost:{OPTS.view_port}/stream.mjpg")
    print(" Windows-Firewall: Python im privaten Netzwerk erlauben!")
    print(" Beenden mit Strg+C")
    print("=" * 56)
    await asyncio.Event().wait()


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
