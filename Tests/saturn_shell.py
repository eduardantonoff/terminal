"""Run after Tests/check.sh. Uses a stub uv executable and no real API key."""
import json
import os
from pathlib import Path
import pty
import select
import signal
import tempfile
import time


def until(fd, marker):
    data = b""
    deadline = time.monotonic() + 6
    while marker not in data and time.monotonic() < deadline:
        if select.select([fd], [], [], 0.1)[0]:
            data += os.read(fd, 8192)
    assert marker in data, "Timed out waiting for " + repr(marker)
    return data


with tempfile.TemporaryDirectory() as home:
    stub = Path(home, "uv")
    stub.write_text(
        '#!/bin/sh\ncat > "$HOME/input"\n'
        'if grep -q "^ wait" "$HOME/input"; then echo waiting; exec sleep 20; fi\n'
        'echo response-ok\n'
    )
    stub.chmod(0o700)
    startup = Path(".build/test/zsh").resolve()
    pid, fd = pty.fork()
    if pid == 0:
        os.execve("/bin/zsh", ["zsh", "-il"], dict(
            HOME=home, ZDOTDIR=str(startup), PATH=f"{home}:/usr/bin:/bin",
            TERM="xterm-256color", LUMEN_ASSIST="fixture", OPENAI_API_KEY="fixture",
        ))
    try:
        prompt = b"\x1b]133;B\x07"
        until(fd, prompt)
        # Exercise highlighting and Saturn's input widget in the same ZLE session.
        palette = json.loads((startup.parent / "solar.json").read_text())

        def foreground(role):
            rgb = bytes.fromhex(palette[role][1:])
            return b"\x1b[38;2;" + b";".join(str(value).encode() for value in rgb) + b"m"

        os.write(fd, b'echo --help | grep "test"')
        rendered = until(fd, foreground("string"))
        assert all(foreground(role) in rendered for role in ("function", "decorator", "operator"))
        os.write(fd, b"\x15")
        for question in ["What does $(touch $HOME/unsafe) do? | cat; echo *", "What's !foo `pwd`?", "a > b && c"]:
            os.write(fd, ("saturn " + question + "\r").encode())
            output = until(fd, prompt)
            assert output.index(b"6974;fixture:start") < output.index(b"response-ok") < output.index(b"6974;fixture:stop")
            assert Path(home, "input").read_text().strip() == question
            assert not Path(home, "unsafe").exists()
        os.write(fd, b"saturn wait\r")
        until(fd, b"waiting")
        os.write(fd, b"\x03")
        assert b"6974;fixture:stop" in until(fd, prompt)
        os.write(fd, b"echo $((20+22))\r")
        assert b"42" in until(fd, prompt)
        os.write(fd, b"fc -l -6\r")
        assert b"saturn" not in until(fd, prompt)
        print("Solar input colors, literal questions, cancellation, prompt recovery and history verified")
    finally:
        os.kill(pid, signal.SIGHUP)
        os.close(fd)
        os.waitpid(pid, 0)
