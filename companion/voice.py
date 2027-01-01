"""Turns voice notes into text with a small speech model, without leaving this Mac.

The model is Cohere Transcribe 2 Nano, served by llama.cpp on localhost. It loads
in under a second, so it turns on with the first note and off after a while.
"""

import array
import io
import json
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request
import uuid
import wave
from pathlib import Path

RATE = 16000
FRAME = RATE * 30 // 1000
# The model takes 35 seconds at a time.
LONGEST = 30
SHORTEST = 18
IDLE = 10 * 60

MODEL = "cohere-transcribe-2.0-nano-Q8_0.gguf"
ENCODER = "mmproj-cohere-transcribe-2.0-nano-Q8_0.gguf"


class Failure(Exception):
    pass


def samples(path):
    """Any recording as 16 kHz mono, with the system's own converter."""
    with tempfile.TemporaryDirectory() as folder:
        target = Path(folder) / "note.wav"
        converted = subprocess.run(
            ["/usr/bin/afconvert", "-f", "WAVE", "-d", f"LEI16@{RATE}", "-c", "1", str(path), str(target)],
            stdin=subprocess.DEVNULL, capture_output=True, timeout=120, check=False,
        )
        if converted.returncode != 0:
            raise Failure("The recording can't be read")
        data = target.read_bytes()
    # `wave` in older Pythons refuses the header that afconvert writes.
    start = data.find(b"data") + 8
    if start < 8:
        raise Failure("The recording can't be read")
    audio = array.array("h")
    audio.frombytes(data[start:start + (len(data) - start) // 2 * 2])
    if sys.byteorder == "big":
        audio.byteswap()
    return audio


def loudness(audio):
    """The power of each 30 ms, from one of every four samples."""
    return [
        sum(value * value for value in audio[start:start + FRAME:4]) * 4 / FRAME
        for start in range(0, len(audio) - FRAME + 1, FRAME)
    ]


def has_speech(levels):
    """Speech goes up and down; silence and a fan don't.

    The model makes up a sentence out of pure silence, and what it writes is an
    order for another one that can run commands.
    """
    if len(levels) < 5:
        return False
    ordered = sorted(levels)
    quiet, loud = ordered[len(ordered) // 10], ordered[len(ordered) * 95 // 100]
    # Power: 1000 is -60 dB, and ten times is 10 dB.
    return loud > 1000 and loud > 10 * quiet


def pieces(audio, levels):
    """Cuts a long note where it is quietest, so no word is split."""
    longest, shortest = LONGEST * RATE // FRAME, SHORTEST * RATE // FRAME
    start = 0
    while len(levels) - start > longest:
        cut = min(range(start + shortest, start + longest), key=lambda frame: sum(levels[frame - 3:frame + 4]))
        yield audio[start * FRAME:cut * FRAME], levels[start:cut]
        start = cut
    yield audio[start * FRAME:], levels[start:]


def wav(audio):
    output = io.BytesIO()
    with wave.open(output, "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(RATE)
        file.writeframes(audio.tobytes())
    return output.getvalue()


class Transcriber:
    def __init__(self, folder, port):
        self.folder = Path(folder)
        self.port = port
        self.process = None
        self.timer = None
        self.busy = threading.Lock()

    def is_installed(self):
        return all((self.folder / file).is_file() for file in (MODEL, ENCODER))

    def transcribe(self, path):
        """What a recording says, or nothing when nobody speaks in it."""
        audio = samples(path)
        levels = loudness(audio)
        spoken = [piece for piece, heard in pieces(audio, levels) if has_speech(heard)]
        if not spoken:
            return ""
        with self.busy:
            self.start()
            try:
                return " ".join(filter(None, (self.ask(wav(piece)) for piece in spoken)))
            finally:
                self.rest_later()

    def ask(self, recording):
        # Without a language it follows the person, also when they mix two.
        boundary = uuid.uuid4().hex
        body = (
            f'--{boundary}\r\nContent-Disposition: form-data; name="file"; filename="note.wav"\r\n'
            "Content-Type: audio/wav\r\n\r\n"
        ).encode() + recording + f"\r\n--{boundary}--\r\n".encode()
        request = urllib.request.Request(
            f"http://127.0.0.1:{self.port}/v1/audio/transcriptions", data=body,
            headers={"Content-Type": f"multipart/form-data; boundary={boundary}"},
        )
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                return json.loads(response.read())["text"].strip()
        except (OSError, ValueError, KeyError) as error:
            raise Failure("The speech model didn't answer") from error

    def is_ready(self):
        try:
            with urllib.request.urlopen(f"http://127.0.0.1:{self.port}/health", timeout=2) as response:
                return response.status == 200
        except OSError:
            return False

    def start(self):
        if self.timer:
            self.timer.cancel()
        if self.process and self.process.poll() is None and self.is_ready():
            return
        self.stop()
        if not self.is_installed():
            raise Failure("The speech model isn't downloaded")
        try:
            self.process = subprocess.Popen(
                # --cors-origins localhost: other web pages can't use the model.
                ["llama-server", "-m", str(self.folder / MODEL), "--mmproj", str(self.folder / ENCODER),
                 "--host", "127.0.0.1", "--port", str(self.port), "--cors-origins", "localhost", "-np", "1"],
                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            )
        except OSError as error:
            raise Failure("llama-server isn't installed") from error
        for _ in range(150):
            if self.process.poll() is not None:
                break
            if self.is_ready():
                return
            time.sleep(0.1)
        self.stop()
        raise Failure("The speech model didn't start")

    def rest_later(self):
        self.timer = threading.Timer(IDLE, self.rest)
        self.timer.daemon = True
        self.timer.start()

    def rest(self):
        with self.busy:
            # A note that came in meanwhile set a new timer.
            if self.timer is threading.current_thread():
                self.stop()

    def stop(self):
        process, self.process = self.process, None
        if process and process.poll() is None:
            process.terminate()
            try:
                process.wait(timeout=10)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
