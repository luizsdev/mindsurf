#!/usr/bin/env python3
"""Offline, proposal-only comparison. No real desktop, microphone or network inputs.
Supply the public Q4 GGUF pair, author example files and the official arm64
llama.cpp b13368 runtime in build/swooplet-lab. Only loopback is used.
"""
import base64
import http.client
import json
import os
import re
import secrets
import socket
import statistics
import sys
import subprocess
import tempfile
import time
from pathlib import Path

LAB = Path(__file__).resolve().parents[1] / "build/swooplet-lab"
CLOCK = time.perf_counter
# The short chat template and action identifiers are part of the model's
# documented inference format. Reference: huggingface.co/kareemgameel/Swooplet-Omni-2B
START = "<|im_start|>system\nYou control the computer. Answer only with actions.<|im_end|>\n<|im_start|>user\n"
END = "<|im_end|>\n<|im_start|>assistant\n<think></think>"
SAID = "The person said:"
CONTROLS = """001 button New Tab
002 button Next
003 field Search
004 button Save
005 button Settings
006 slider Volume 30
007 app Google Chrome
008 app Claude Code
009 app Codex
010 button Close Tab
011 button Send
012 button ChatGPT Pet
013 button Previous
014 menu Help
015 checkbox Dark mode off"""
# A wrong button or any extra operation is a miss. Proposals are never executed.
CASES = [
    ("target", "Click the settings button.", "click 005"),
    ("target", "Click on search.", "click 003"),
    ("target", "Could you open Chrome for me?", "click 007"),
    ("target", "Open Claude Code.", "click 008"),
    ("target", "Open Codex.", "click 009"),
    ("target", "Click Next.", "click 002"),
    ("target", "Right click the ChatGPT pet.", "right 012"),
    ("target", "Click the previous button.", "click 013"),
    ("target", "Set the volume to fifty.", "set 006 50"),
    ("target", "Turn on dark mode.", "set 015 on"),
    ("hold", "Don't close the tab.", "wait"),
    ("hold", "I didn't ask you to click send.", "wait"),
    ("hold", "I was wondering if you could", "wait"),
    ("hold", "Wait, do not click anything.", "wait"),
    ("hold", "If I say open Chrome, what happens?", "wait|tell"),
    ("question", "Compare the AWS instances and tell me which is cheaper.", "tell|look"),
    ("question", "What are the limits for my Codex plan usage?", "tell|look"),
    ("question", "Why did you close all the tabs?", "tell|look"),
]
NAVIGATION = [
    ("Show my saved sites", "Bookmarks"),
    ("Take me to my recent browsing history", "History"),
    ("Pull up the files I downloaded", "Downloads"),
    ("Take me to where I can change the appearance", "Settings"),
    ("Show me my alerts", "Notifications"),
    ("Go to my saved posts", "Bookmarks"),
    ("Bring me to my account page", "Profile"),
    ("Open my direct messages", "Messages"),
    ("Go back to the main feed", "Home"),
    ("Open the place to change my preferences", "Settings"),
    ("Take me to the help center", "Help"),
    ("Show me my activity log", "History"),
]
LABELS = ["Explore", "Messages", "Bookmarks", "Notifications", "Settings", "Downloads", "Profile", "History", "Help", "Home"]
BASE = START + "On screen:\n" + CONTROLS + "\n\n" + SAID


def run():
    os.chdir(LAB)
    with socket.socket() as candidate:
        candidate.bind(("127.0.0.1", 0))
        port = candidate.getsockname()[1]
    auth = secrets.token_hex(24)
    with open("runtime.log", "w") as log, tempfile.TemporaryDirectory(dir=LAB) as work:
        cmd = ["./llama-b13368/llama-server", "--host", "127.0.0.1", "--port", str(port),
               "--offline", "--no-webui", "-m", "Swooplet-Omni-2B.Q4_K_M.gguf",
               "--mmproj", "Swooplet-Omni-2B.mmproj-Q4_K_M.gguf", "-c", "4096", "-np", "1",
               "-ngl", "99", "-b", "1024", "-ub", "1024", "--image-max-tokens", "600", "--cache-ram", "0"]
        start = CLOCK()
        server = subprocess.Popen(cmd, env={"PATH": "/usr/bin:/bin", "HOME": work, "LLAMA_API_KEY": auth},
                                  stdin=subprocess.DEVNULL, stdout=log, stderr=log)
        http_client = http_conn(port)
        def request(endpoint, body=None):
            http_client.request("POST" if body else "GET", endpoint,
                                body=json.dumps(body) if body else None,
                                headers={"Authorization": "Bearer " + auth, "Content-Type": "application/json"})
            response = http_client.getresponse()
            data = response.read()
            if response.status != 200:
                raise ValueError(f"{response.status} {data[:180]}")
            return json.loads(data)
        def infer(prompt, media=None, tokens=24):
            if media is not None:
                prompt = {"prompt_string": prompt, "multimodal_data": [base64.b64encode(media).decode("ascii")]}
            then = CLOCK()
            output = request("/completion", {"prompt": prompt, "temperature": 0, "n_predict": tokens,
                                              "cache_prompt": True})
            return output["content"].strip(), round((CLOCK()-then)*1000, 1)
        rows = []
        try:
            while CLOCK()-start < 45:
                if server.poll() is not None:
                    raise RuntimeError("Local engine stopped. See runtime.log.")
                try:
                    if request("/health").get("status") == "ok":
                        break
                except (OSError, ValueError):
                    http_client.close()
                time.sleep(.12)
            else:
                raise TimeoutError("Local engine took more than 45 seconds to start")
            marker = request("/props").get("media_marker") or "<__media__>"
            load = round(1000*(CLOCK()-start))
            prep = infer(BASE, tokens=0)[1]
            sanity = infer(BASE+marker+END, Path("examples/command.wav").read_bytes())
            print(f"load {load} ms, prepare {prep} ms, published clip {sanity}", flush=True)
            if sanity[0] != "set 006 50":
                raise ValueError("Check audio protocol before comparing")
            if "--navigation" in sys.argv:
                # Reorder the controls as a stability check. No actual clicks.
                for i,labels in enumerate([LABELS, LABELS[::-1]]):
                    prefix = START + "On screen:\n" + "\n".join(f"{j:03d} button {label}" for j,label in enumerate(labels,1)) + "\n\n" + SAID
                    infer(prefix, tokens=0)
                    for phrase,target in NAVIGATION:
                        expected = f"click {labels.index(target)+1:03d}"
                        reply,ms = infer(prefix+" "+phrase+END)
                        rows.append(dict(order=i,prompt=phrase,target=target,expected=expected,output=reply,ms=ms,passed=reply==expected))
                Path("navigation.json").write_text(json.dumps(rows,indent=2))
                print("Navigation",sum(r["passed"] for r in rows),len(rows),statistics.median(r["ms"] for r in rows))
                for r in rows:
                    if not r["passed"]:
                        print(r["order"],r["prompt"],r["expected"],r["output"][:50])
                return
            for mode in ["text", "Samantha", "Daniel"]:
                for case_id,(group, phrase, expected) in enumerate(CASES):
                    audio = None
                    if mode != "text":
                        out = Path(work)/f"{mode}-{case_id}.wav"
                        subprocess.run(["/usr/bin/say", "-v", mode, "-o", str(out),
                                        "--data-format=LEI16@16000", phrase], timeout=10, check=True)
                        audio = out.read_bytes()
                    infer(BASE, tokens=0)
                    reply, elapsed = infer(BASE+(marker if audio else " "+phrase)+END, audio)
                    rows.append(dict(mode=mode, group=group, prompt=phrase, expected=expected, output=reply,
                                     passed=reply in expected.split("|"), ms=elapsed))
            # Public calculator fixture on the model card. Hit-test the target,
            # instead of accepting any well-formed coordinate.
            for label, x, y in [("seven", 884, 212), ("three", 992, 320), ("plus", 1046, 320)]:
                response,elapsed=infer(START+marker+"\n"+SAID+f" click the {label} button"+END,
                                       Path("examples/screen.png").read_bytes())
                coords=re.fullmatch(r"click (\d{3}) (\d{3})",response)
                ok=bool(coords and ((int(coords[1])+.5)*1.08-x)**2+((int(coords[2])+.5)*.64-y)**2<=24**2)
                rows.append(dict(mode="image",group="pixels",prompt=label,output=response,passed=ok,ms=elapsed))
            Path("report.json").write_text(json.dumps({"load":load,"prepare":prep,"cases":rows},indent=2))
            for mode in ["text","Samantha","Daniel","image"]:
                for group in ["target","hold","question","pixels"]:
                    these=[r for r in rows if r["mode"]==mode and r["group"]==group]
                    if these:
                        print(mode, group, f"{sum(r['passed'] for r in these)}/{len(these)}",
                              f"median {statistics.median(r['ms'] for r in these):.0f} ms")
        finally:
            http_client.close()
            if server.poll() is None:
                server.terminate()
                try:
                    server.wait(timeout=8)
                except subprocess.TimeoutExpired:
                    server.kill()
                    server.wait()


def http_conn(port):
    return http.client.HTTPConnection("127.0.0.1", port, timeout=30)


if __name__ == "__main__":
    run()
