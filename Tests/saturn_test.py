"""Run with the dependencies locked for Assets/Saturn/saturn.py."""
import asyncio
from io import StringIO
import json
import re
from pathlib import Path
import sys
from unittest.mock import patch

import httpx2 as httpx
from openai import AsyncOpenAI
from rich.console import Console

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Assets" / "Saturn"))
from saturn import SOLAR, answer, main, render


async def check():
    question = "What's $(whoami)? | <test> * & $HOME"
    message = "**Answer**\n\n- example\n\n```python\nprint('hello')\n```\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\n\x1b]52;c;bad\x07 &#27;[2J"

    def respond(request):
        assert request.url.path == "/v1/responses"
        payload = json.loads(request.content)
        assert question in request.content.decode()
        assert not payload.get("tools") and payload["store"] is False
        return httpx.Response(200, json={
            "id": "resp_fixture", "object": "response", "created_at": 1,
            "status": "completed", "model": payload["model"], "output": [{
                "type": "message", "role": "assistant", "id": "msg_fixture",
                "status": "completed", "content": [{"type": "output_text", "text": message, "annotations": []}]
            }]
        })

    async with AsyncOpenAI(api_key="fixture", base_url="https://example.invalid/v1",
                           http_client=httpx.AsyncClient(transport=httpx.MockTransport(respond))) as client:
        reply = await answer(question, client)
    assert reply == message
    out = StringIO()
    render(reply, Console(file=out, width=60, force_terminal=True, color_system="256"))
    text = out.getvalue()
    assert "hello" in text and "Answer" in text and "**" not in text and "```" not in text
    assert "\x1b]52" not in text and "\x1b[2J" not in text
    sample = message + """
```sh
git diff --staged
```

```diff
- old
+ new
```

```output
example output
```
"""
    for width in (32, 80):
        output = StringIO()
        console = Console(file=output, width=width, height=24, force_terminal=True, no_color=False,
                          color_system="truecolor", force_jupyter=False)
        render(sample, console)
        ansi = output.getvalue()
        plain = re.sub(r"\x1b\[[0-9;]*m", "", ansi)
        assert plain.startswith("\nAnswer") and "saturn" not in plain
        assert "48;2;" not in ansi
        assert plain.count("╭") == plain.count("╯") == 4
        assert "╭─ python " in plain and "╭─ diff " in plain
        assert "│ git diff --staged" in plain and "│ example output" in plain
        assert "├─" in plain and "┬" not in plain and "┼" not in plain
        assert "38;2;178;222;187" in ansi and "38;2;237;170;169" in ansi
        for role in ("function", "string"):
            rgb = bytes.fromhex(SOLAR[role][1:])
            assert "38;2;" + ";".join(map(str, rgb)) in ansi
        assert all(len(line) <= width for line in plain.splitlines())
        assert "hello" in plain and "1" in plain and "2" in plain
    narrow = StringIO()
    render("| Name | State | Count |\n|---|---|---|\n| app | running | 12345 |",
           Console(file=narrow, width=18, height=24, force_terminal=True, color_system=None))
    assert "running" in narrow.getvalue() and "12345" in narrow.getvalue()
    plain_output = StringIO()
    render(sample, Console(file=plain_output, force_terminal=False))
    assert "git diff --staged" in plain_output.getvalue() and "╭" not in plain_output.getvalue()
    with (patch.object(sys, "argv", ["saturn.py", "--keychain"]),
          patch.object(sys, "stdin", StringIO("temporary-fixture\n" + question)),
          patch.object(sys, "stdout", StringIO()) as output,
          patch("saturn.answer", return_value="Success") as mock):
        assert await main() == 0
        prompt, client = mock.await_args.args
        assert prompt == question and client.api_key == "temporary-fixture"
        assert "temporary-fixture" not in output.getvalue()
    print("Mocked SDK response and Markdown output verified")


if __name__ == "__main__":
    asyncio.run(check())
