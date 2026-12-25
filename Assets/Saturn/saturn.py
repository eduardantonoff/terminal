# /// script
# requires-python = ">=3.12,<3.14"
# dependencies = ["openai-agents", "rich"]
# ///
"""One explicit question in, one terminal-formatted answer out."""

import asyncio
import json
import logging
import os
from pathlib import Path
import re
import sys

from pygments.token import Token
from rich import box
from rich.markdown import CodeBlock, Heading, Markdown, TableElement
from rich.panel import Panel
from rich.segment import Segment, Segments
from rich.style import Style
from rich.syntax import ANSISyntaxTheme, Syntax
from rich.text import Text
from rich.theme import Theme

# No model output may supply terminal commands, clipboard escapes or window titles.
CONTROLS = re.compile(r"[\x00-\x08\x0b-\x1f\x7f-\x9f]")


async def answer(question, client):
    from agents import Agent, ModelSettings, OpenAIResponsesModel, Runner, set_tracing_disabled
    from openai.types.shared import Reasoning

    set_tracing_disabled(True)
    agent = Agent(
        name="Saturn",
        instructions=(
            "You are Saturn, a concise assistant in a macOS zsh terminal. "
            "Answer the user's question directly in their language. Use compact Markdown, "
            "short paragraphs and fenced code blocks with language names. Avoid large headings. "
            "Use sh fences for shell commands without a prompt, output fences for example output, "
            "and diff fences for patches. Use Markdown tables for comparisons and block quotes for warnings. "
            "You can only see this message. You cannot inspect the machine or run commands. "
            "Flag destructive actions and never request credentials."
        ),
        model=OpenAIResponsesModel(os.getenv("SATURN_MODEL") or "gpt-6-luna", client),
        model_settings=ModelSettings(store=False, max_tokens=4096, reasoning=Reasoning(effort="low")),
    )
    result = await Runner.run(agent, question, max_turns=1)
    return result.final_output


ACCENT = "#b5e3d5"
BORDER = "#62696e"
MUTED = "#a1aab4"
REPLY_THEME = Theme({
    "markdown.code": f"bold {ACCENT}",
    "markdown.strong": "bold #f0f4f5",
    "markdown.table.header": "bold #f0f4f5",
    "markdown.item.bullet": MUTED,
    "markdown.item.number": MUTED,
    "markdown.block_quote": "#ebc498",
    **{f"markdown.h{i}": "bold #f0f4f5" for i in range(1, 7)},
})

# The viewer and Saturn share Solar. Leave backgrounds to the terminal.
SOLAR = json.loads((Path(__file__).resolve().parent.parent / "solar.json").read_text(encoding="utf-8"))
SYNTAX = ANSISyntaxTheme({
    token: Style(color=color, bold=token == Token.Keyword) for token, color in {
        Token.Text: SOLAR["plain"], Token.Name: SOLAR["plain"], Token.Punctuation: SOLAR["plain"],
        Token.Keyword: SOLAR["keyword"], Token.Keyword.Type: SOLAR["type"],
        Token.Name.Function: SOLAR["function"], Token.Name.Builtin: SOLAR["function"],
        Token.Name.Class: SOLAR["type"], Token.Name.Decorator: SOLAR["decorator"],
        Token.String: SOLAR["string"], Token.Number: SOLAR["number"],
        Token.Comment: SOLAR["comment"], Token.Operator: SOLAR["operator"],
        Token.Generic.Inserted: "#b2debb", Token.Generic.Deleted: "#edaaa9",
        Token.Generic.Heading: "#a4c8f1", Token.Generic.Subheading: MUTED,
    }.items()
})
SHELLS = {"sh", "shell", "bash", "zsh", "fish", "powershell", "pwsh"}
# Rich box rows specify left edge, horizontal stroke, column join and right edge.
TABLE_BOX = box.Box("╭──╮\n│  │\n├──┤\n│  │\n├──┤\n├──┤\n│  │\n╰──╯\n")


class ReplyCode(CodeBlock):
    new_line = False

    def __rich_console__(self, console, options):
        code = self.text.plain.rstrip("\n")
        language = self.lexer_name.lower()
        if not console.is_terminal or options.max_width < 8:
            yield Text(code)
            return
        if language in {"output", "console"}:
            for line in code.split("\n"):
                yield Text.assemble(("│ ", BORDER), (line, MUTED))
            return

        content = Syntax(code, language, theme=SYNTAX, word_wrap=True).highlight(code)
        content.remove_suffix("\n")
        single_command = language in SHELLS and "\n" not in code
        if single_command:
            content.highlight_regex(r"^[\w./-]+", SOLAR["function"])
            content.highlight_regex(r"\b\d+\b", SOLAR["number"])
        title = None if single_command or language == "text" else Text(language, style=MUTED)
        yield Panel(content, box=box.ROUNDED, border_style=BORDER,
                    title=title, title_align="left", padding=(0, 1))


class ReplyTable(TableElement):
    new_line = False

    def __rich_console__(self, console, options):
        # Keep every value readable when a split pane has too few cells per column.
        header = self.header.row if self.header else None
        if header and self.body and self.body.rows and options.max_width < 2 + 7 * len(header.cells):
            for index, row in enumerate(self.body.rows):
                if index:
                    yield Text("")
                for label, cell in zip(header.cells, row.cells):
                    yield Text.assemble((label.content.plain, ACCENT), "  ", cell.content)
            return
        for table in super().__rich_console__(console, options):
            for column in table.columns:
                column.overflow = "fold"
            table.box = TABLE_BOX if console.is_terminal else None
            table.border_style = BORDER
            table.style = "none"
            table.expand = True
            table.pad_edge = True
            table.header_style = "bold #f0f4f5"
            if table.columns:
                table.columns[0].style = ACCENT
            yield table


class ReplyHeading(Heading):
    new_line = False
    LEVEL_ALIGN = {}


class Reply(Markdown):
    elements = {
        **Markdown.elements, "fence": ReplyCode, "code_block": ReplyCode,
        "table_open": ReplyTable, "heading_open": ReplyHeading,
    }


def render(text, console):
    # Sanitize both raw input and decoded Markdown entities before terminal output.
    md = Reply(CONTROLS.sub("", text), hyperlinks=False)
    with console.use_theme(REPLY_THEME):
        if console.is_terminal:
            console.print()
        parts = (Segment(CONTROLS.sub("", part.text), part.style) for part in console.render(md))
        console.print(Segments(parts), end="")


async def main():
    via_keychain = sys.argv[1:] == ["--keychain"]
    key = (sys.stdin.readline() if via_keychain else os.getenv("OPENAI_API_KEY", "")).strip()
    question = sys.stdin.read().strip()
    if not question:
        print("Usage: saturn How do I list listening ports?")
        return 0
    if not key:
        print("Add a key in lumen → Settings → Saturn or export OPENAI_API_KEY.", file=sys.stderr)
        return 1

    # Keep SDK diagnostics, including API error bodies, out of terminal scrollback.
    logging.disable(logging.CRITICAL)
    from openai import APIConnectionError, APIStatusError, AsyncOpenAI, AuthenticationError, RateLimitError
    from rich.console import Console

    terminal = sys.stdout.isatty() or (via_keychain and "COLUMNS" in os.environ)
    console = Console(highlight=False, force_terminal=terminal, color_system="truecolor" if terminal else "auto")
    try:
        async with AsyncOpenAI(api_key=key, base_url="https://api.openai.com/v1", timeout=60, max_retries=0) as client:
            reply = await answer(question, client)
        if not isinstance(reply, str) or not reply.strip():
            print("Saturn returned no text. Try a shorter question.", file=sys.stderr)
            return 1
        render(reply, console)
        return 0
    except AuthenticationError:
        error = "Check the API key in Settings → Saturn." if via_keychain else "Check OPENAI_API_KEY."
    except RateLimitError:
        error = "Rate limit or quota reached. Check your API usage."
    except APIConnectionError:
        error = "Could not reach OpenAI. Check your connection and retry."
    except APIStatusError as exc:
        error = f"OpenAI returned HTTP {exc.status_code}. Check model access and retry."
    except Exception:
        error = "Could not complete the request. Please try again."
    print("Saturn · " + error, file=sys.stderr)
    return 1


if __name__ == "__main__":
    try:
        sys.exit(asyncio.run(main()))
    except KeyboardInterrupt:
        print("Cancelled.", file=sys.stderr)
        sys.exit(130)
