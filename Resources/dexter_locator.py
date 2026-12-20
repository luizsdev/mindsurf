"""Local pointer proposal only. One JSON line in and out. Never controls the desktop."""
import asyncio
import base64
import io
import json
import os
from pathlib import Path
import select
import sys
import time

output = sys.stdout
sys.stdout = sys.stderr
from PIL import Image
import mlx.core as mx
from dexter_server.mlx_runner import MlxRunner
from dexter_server.config import CAPTURE_SIZES
from dexter_server.runner import Fire


async def locate(model, request):
    # Letterbox a copy of the already captured image. Never request a screenshot.
    raw = base64.b64decode(request["image"], validate=True)
    image = Image.open(io.BytesIO(raw))
    if image.format != "JPEG" or image.width * image.height > 16000000:
        return {}
    w, h = min(((1280, 800), (1366, 768), (1024, 768), (1512, 982)),
               key=lambda size: abs(size[0]/size[1]-image.width/image.height))
    scale = min(w/image.width, h/image.height)
    sw, sh = round(scale*image.width), round(scale*image.height)
    ox, oy = (w-sw)//2, (h-sh)//2
    canvas = Image.new("RGB", (w,h), "#444444")
    canvas.paste(image.resize((sw,sh)), (ox,oy))
    buffer = io.BytesIO()
    canvas.save(buffer, format="JPEG", quality=92)
    frames = [buffer.getvalue()]*2
    task = f"Device: pc. Screen: {w}x{h}. Task: Click the " + request["target"]
    history = [[.5,.5,0.,0.,0.]]*60
    # Replay proposed cursor motion virtually. The first coordinate is often
    # only a waypoint. A non-click, scroll or secondary action is not a hit.
    for _ in range(4):
        t = time.monotonic()
        times = [(len(history)-60+i)/30 for i in range(60)]
        result = await model.fire(Fire(frames, history[-60:], times, 0., task))
        if result.task_status[0] <= .5:
            return {}
        history.extend([history[-1]]*min(60,round((time.monotonic()-t)*30)))
        for step in result.actions.tolist():
            history.append(step)
            x,y,left,right,scroll = step
            if right or scroll:
                return {}
            if left:
                x,y = (x*w-ox)/sw, (y*h-oy)/sh
                if 0 < x < 1 and 0 < y < 1:
                    return {"x":x, "y":y}
                return {}
    return {}


async def serve():
    model = MlxRunner.load(Path("weights").resolve(), mx.float16, CAPTURE_SIZES)
    while select.select([sys.stdin], [], [], 75)[0]:
        data = sys.stdin.buffer.readline(12000000)
        if not data:
            break
        try:
            answer = await locate(model, json.loads(data))
        except Exception:
            answer = {"error":True}
        print(json.dumps(answer), file=output, flush=True)
        del data


if __name__ == "__main__":
    asyncio.run(serve())
