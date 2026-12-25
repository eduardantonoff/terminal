"""Exercise the bundled zsh startup against an isolated local tmux server."""
import fcntl
import os
from pathlib import Path
import pty
import select
import shutil
import signal
import struct
import subprocess
import tempfile
import termios
import time

tmux = shutil.which("tmux")
if not tmux:
    raise SystemExit("tmux is required for this optional test")
startup = Path(".build/test/zsh").resolve()


def read_until(fd, marker):
    data = b""
    deadline = time.monotonic() + 8
    while marker not in data:
        assert time.monotonic() < deadline, f"Missing {marker!r}"
        if select.select([fd], [], [], 0.1)[0]:
            data += os.read(fd, 8192)
    return data


with tempfile.TemporaryDirectory(dir="/tmp") as home:
    socket = str(Path(home, "test.sock"))
    server = [tmux, "-S", socket, "-f", "/dev/null"]
    env = dict(HOME=home, TERM="xterm-256color", SHELL="/bin/sh", HISTFILE="/dev/null",
               PATH=f"{home}:/usr/bin:/bin", PHOSHOR_ASSIST="fixture")
    wrapper = Path(home, "tmux")
    wrapper.write_text(f'#!/bin/sh\nexec "{tmux}" -S "{socket}" -f /dev/null "$@"\n')
    wrapper.chmod(0o700)

    def check(name, restore):
        pid, fd = pty.fork()
        if pid == 0:
            fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 30, 110, 0, 0))
            os.chdir(home)
            os.execve("/bin/zsh", ["zsh", "-i"], dict(
                env, ZDOTDIR=str(startup), PROMPT_TMUX_SESSION=name,
                PHOSHOR_REATTACH="1" if restore else ""))
        try:
            if not restore:
                read_until(fd, b"work-long")
                os.write(fd, b'echo "retained-$((22+20))"\r')
                read_until(fd, b"retained-42")
                # Drop the PTY without a clean detach to simulate an app crash.
                return
            elif name == "work-long":
                read_until(fd, b"retained-42")
            else:
                assert b"Could not restore" in read_until(fd, b"133;B")
                assert subprocess.check_output(server + ["list-sessions", "-F", "#S"], env=env).strip() == b"work-long"
                return
            os.write(fd, b"\x02d")
            read_until(fd, b"133;B")
        finally:
            os.kill(pid, signal.SIGHUP)
            os.close(fd)
            os.waitpid(pid, 0)

    try:
        check("work-long", False)
        check("work-long", True)
        check("work", True)
        print("Abrupt PTY closure, exact tmux reattachment, detach and missing-session fallback passed")
    finally:
        subprocess.run(server + ["kill-server"], env=env, stderr=subprocess.DEVNULL)
        deadline = time.monotonic() + 3
        while Path(socket).exists() and time.monotonic() < deadline:
            time.sleep(0.02)
