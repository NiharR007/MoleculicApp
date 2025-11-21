import asyncio
from pathlib import Path
from typing import List, Dict
from datetime import datetime

from textual.app import App, ComposeResult
from textual.widgets import Header, Footer, Input, Markdown, Static, Rule
from textual.containers import Vertical, VerticalScroll, Horizontal
from textual.command import Hit, Hits, Provider
from textual import events

from .llama_client import LlamaCppClient
from .ingester_client import fetch_llm_context

try:
    from textual_pyfiglet import FigletWidget
except ImportError:
    FigletWidget = None


class ChatCommands(Provider):
    """Custom commands for chat application."""

    async def search(self, query: str) -> Hits:
        """Search for chat commands - always show all commands."""
        matcher = self.matcher(query)
        app = self.app
        assert isinstance(app, ChatApp)

        # Always show these commands (even with empty query)
        commands = [
            ("Export chat to file", app.export_chat, "Save conversation to ./exports/ folder"),
            ("Copy chat to file", app.copy_chat, "Save conversation copy to ./exports/ folder"),
        ]

        for command_text, callback, help_text in commands:
            score = matcher.match(command_text) if query else 1.0
            if score > 0:
                yield Hit(
                    score,
                    matcher.highlight(command_text) if query else command_text,
                    callback,
                    help=help_text,
                )


class ChatApp(App):
    COMMANDS = App.COMMANDS | {ChatCommands}
    CSS = """
    Screen { layout: vertical; }
    #main { layout: horizontal; height: 1fr; }
    #left { width: 1fr; layout: vertical; }
    #chat_scroll {
        height: 1fr;
        border: solid $accent;
        padding: 1 2;
        scrollbar-size: 1 1;
    }
    #chat_input { height: 3; }
    #banner {
        height: auto;
        padding: 1 2;
    }
    Markdown {
        margin: 0 0 1 0;
        padding: 0;
    }
    Static {
        margin: 0;
        padding: 0;
    }
    Rule {
        margin: 1 0;
        color: $accent-darken-2;
    }
    .hidden { display: none; }
    """

    TITLE = "Moleculic"
    SUB_TITLE = ""

    BINDINGS = [
        ("ctrl+c", "quit", "Quit"),
        ("ctrl+d", "cancel_generation", "Cancel"),
        ("ctrl+l", "clear", "Clear"),
        ("ctrl+t", "toggle_retrieval_mode", "Toggle Mode"),
    ]

    def __init__(self) -> None:
        super().__init__()
        self.llm = LlamaCppClient()
        self.system_prompt = self.load_system_prompt()
        self.current_task: asyncio.Task | None = None
        self.retrieval_mode: str = "direct_only"
        self.conversation_history: List[Dict] = []
        self.streaming_markdown: Markdown | None = None
        self.query_history: List[str] = []  # Command history
        self.history_index: int = -1  # Current position in history

    def compose(self) -> ComposeResult:
        yield Header()
        with Horizontal(id="main"):
            with Vertical(id="left"):
                yield VerticalScroll(id="chat_scroll")
                yield Input(placeholder="Ask a question...", id="chat_input")
        yield Footer()

    async def on_mount(self) -> None:
        self.update_subtitle()
        inp = self.query_one("#chat_input", Input)
        self.set_focus(inp)

        chat_scroll = self.query_one("#chat_scroll", VerticalScroll)

        # Use textual-pyfiglet (>=1.1.0) and tune for smoother pacing.
        if FigletWidget:
            banner = FigletWidget(
                "MOLECULIC",
                font="ansi_shadow",
                colors=[
                    "#3A7CA5",  # Medium blue (closer to deep blue)
                    "#015A93",  # Deep blue
                ],
                animate=True,
                animation_type="smooth_strobe",
                # Lower FPS avoids dropped frames on many terminals; looks smoother than 60.
                fps=45,
                # Moderate quality reduces per-frame work while keeping transitions clean.
                gradient_quality=48,
            )
            chat_scroll.mount(banner)
        else:
            chat_scroll.mount(Static("[bold cyan]MOLECULIC[/bold cyan]"))

        chat_scroll.mount(Static("[dim]═" * 60 + "[/dim]"))
        chat_scroll.mount(Static("[bold]Welcome to Moleculic[/bold]"))
        chat_scroll.mount(Static("[dim]Ask me anything about your knowledge base[/dim]"))
        chat_scroll.mount(Static(""))

    def update_subtitle(self) -> None:
        mode_display = self.retrieval_mode.replace("_", " ").title()
        self.sub_title = f"{mode_display} Mode"

    def get_system_commands(self, screen):
        """Override to filter system commands - only keep theme switching."""
        for command in super().get_system_commands(screen):
            # Only keep the theme command, filter out screenshot, maximize, etc.
            if "theme" in command.name.lower():
                yield command

    def load_system_prompt(self) -> str:
        try:
            p = Path(__file__).parent / "prompt.txt"
            txt = p.read_text(encoding="utf-8").strip()
            if txt:
                return txt
        except Exception:
            pass
        return "You are a helpful, concise assistant."

    async def augment_query_with_context(self, query: str) -> str:
        if len(query.split()) >= 6:
            return query

        recent_context = []
        for msg in self.conversation_history[-4:]:
            role = msg.get("role", "")
            content = (msg.get("content") or "")[:200]
            if role == "user":
                recent_context.append(f"Previous Q: {content}")
            elif role == "assistant":
                recent_context.append(f"Previous A: {content}")

        if not recent_context:
            return query

        context = " | ".join(recent_context[-2:])

        if len(query.split()) <= 3:
            try:
                rewrite_prompt = f"""Given this conversation context:
{context}

Extract 5-10 concise search keywords from this follow-up query: "{query}"

Output ONLY the keywords, nothing else:"""

                rewrite_messages = [{"role": "user", "content": rewrite_prompt}]
                rewritten = ""

                async for chunk in self.llm.astream_chat(rewrite_messages):
                    rewritten += chunk
                    if len(rewritten) > 100:
                        break

                rewritten = rewritten.strip()[:100]

                if rewritten and len(rewritten.split()) <= 15 and "?" not in rewritten:
                    return rewritten
            except Exception:
                pass

        augmented = f"{query} {context}"
        return augmented

    def build_llm_messages(self, query: str, ctx: Dict) -> List[Dict]:
        fc = (ctx or {}).get("formatted_context") or {}
        msgs = list(fc.get("messages") or [])

        context_parts: List[str] = []
        for i, m in enumerate(msgs[:12], 1):
            content = (m.get("content") or "").strip()
            if content:
                if len(content) > 1000:
                    content = content[:1000] + "..."
                context_parts.append(f"{i}. {content}")

        if context_parts:
            ctx_text = "Here are relevant messages from the knowledge base:\n\n" + "\n\n".join(context_parts)
        else:
            ctx_text = "No relevant context found in the knowledge base for this query."

        messages = [{"role": "system", "content": self.system_prompt}]
        messages.extend(self.conversation_history[-8:])
        user_text = f"{ctx_text}\n\nUser: {query}"
        messages.append({"role": "user", "content": user_text})
        return messages

    def add_static(self, content: str) -> Static:
        try:
            chat_scroll = self.query_one("#chat_scroll", VerticalScroll)
            widget = Static(content)
            chat_scroll.mount(widget)
            chat_scroll.scroll_end(animate=False)
            return widget
        except Exception:
            # App is shutting down, ignore
            return Static(content)

    def add_markdown(self, initial_content: str = "") -> Markdown:
        try:
            chat_scroll = self.query_one("#chat_scroll", VerticalScroll)
            md = Markdown(initial_content)
            chat_scroll.mount(md)
            chat_scroll.scroll_end(animate=False)
            return md
        except Exception:
            # App is shutting down, return dummy widget
            return Markdown(initial_content)

    def add_rule(self, line_style: str = "heavy") -> None:
        """Add a horizontal rule separator."""
        try:
            chat_scroll = self.query_one("#chat_scroll", VerticalScroll)
            rule = Rule(line_style=line_style)
            chat_scroll.mount(rule)
            chat_scroll.scroll_end(animate=False)
        except Exception:
            # App is shutting down, ignore
            pass

    async def action_clear(self) -> None:
        chat_scroll = self.query_one("#chat_scroll", VerticalScroll)
        await chat_scroll.remove_children()
        self.conversation_history.clear()

    async def action_toggle_retrieval_mode(self) -> None:
        modes = ["direct_only", "hybrid"]
        idx = modes.index(self.retrieval_mode)
        self.retrieval_mode = modes[(idx + 1) % len(modes)]
        self.update_subtitle()

    async def action_cancel_generation(self) -> None:
        if self.current_task and not self.current_task.done():
            self.current_task.cancel()

    def export_chat(self) -> None:
        """Export conversation history to a markdown file."""
        if not self.conversation_history:
            self.notify("No conversation to export", severity="warning")
            return

        # Use exports directory (mounted volume in Docker)
        export_dir = Path("/app/exports")
        export_dir.mkdir(exist_ok=True)
        
        timestamp = datetime.now().strftime("%Y%m%d_%H%M%S")
        filename = export_dir / f"chat_export_{timestamp}.md"
        
        try:
            with open(filename, "w", encoding="utf-8") as f:
                f.write(f"# Moleculic Chat Export\n\n")
                f.write(f"**Date:** {datetime.now().strftime('%Y-%m-%d %H:%M:%S')}\n\n")
                f.write("---\n\n")
                
                for msg in self.conversation_history:
                    role = msg.get("role", "").title()
                    content = msg.get("content", "")
                    f.write(f"## {role}\n\n{content}\n\n")
                    f.write("---\n\n")
            
            self.notify(f"✓ Chat exported to ./exports/{filename.name}", severity="information")
        except Exception as e:
            self.notify(f"Failed to export: {e}", severity="error")

    def copy_chat(self) -> None:
        """Save a plain text copy of the conversation."""
        if not self.conversation_history:
            self.notify("No conversation to copy", severity="warning")
            return

        try:
            # Build text version
            chat_text = []
            for msg in self.conversation_history:
                role = msg.get("role", "").title()
                content = msg.get("content", "")
                chat_text.append(f"{role}: {content}\n")
            
            full_text = "\n".join(chat_text)
            
            # Save to exports folder
            export_dir = Path("/app/exports")
            export_dir.mkdir(exist_ok=True)
            temp_file = export_dir / f"chat_copy_{datetime.now().strftime('%Y%m%d_%H%M%S')}.txt"
            with open(temp_file, "w", encoding="utf-8") as f:
                f.write(full_text)
            self.notify(f"✓ Chat saved to ./exports/{temp_file.name}", severity="information")
        except Exception as e:
            self.notify(f"Failed to save: {e}", severity="error")

    async def on_key(self, event: events.Key) -> None:
        """Handle key events for command history navigation."""
        # Only handle keys when input is focused
        try:
            chat_input = self.query_one("#chat_input", Input)
            if not chat_input.has_focus:
                return
        except Exception:
            return

        if event.key == "up":
            # Navigate backwards in history
            if self.query_history and self.history_index > 0:
                self.history_index -= 1
                chat_input.value = self.query_history[self.history_index]
                chat_input.cursor_position = len(chat_input.value)
                event.prevent_default()
        elif event.key == "down":
            # Navigate forwards in history
            if self.query_history and self.history_index < len(self.query_history) - 1:
                self.history_index += 1
                chat_input.value = self.query_history[self.history_index]
                chat_input.cursor_position = len(chat_input.value)
                event.prevent_default()
            elif self.history_index == len(self.query_history) - 1:
                # At the end, clear input
                self.history_index = len(self.query_history)
                chat_input.value = ""
                event.prevent_default()

    async def on_input_submitted(self, event: Input.Submitted) -> None:
        query = event.value.strip()
        event.input.value = ""
        if not query:
            return

        # Add to history (avoid duplicates of the last entry)
        if not self.query_history or self.query_history[-1] != query:
            self.query_history.append(query)
        self.history_index = len(self.query_history)  # Reset to end

        if self.current_task and not self.current_task.done():
            self.current_task.cancel()
            try:
                await self.current_task
            except Exception:
                pass

        self.current_task = asyncio.create_task(self.handle_query(query))

    async def handle_query(self, query: str) -> None:
        try:
            self.add_static(f"[bold cyan]❯[/bold cyan] {query}")
            self.add_static("[dim]" + "─" * 60 + "[/dim]")

            search_query = await self.augment_query_with_context(query)

            ctx = await fetch_llm_context(
                search_query,
                top_k=12,
                max_tokens=2500,
                include_kg_edges=False,
                retrieval_mode=self.retrieval_mode,
            )

            if not ctx:
                self.add_static("[red]⚠ Could not retrieve context[/red]")
                return

            fc = ctx.get("formatted_context") or {}
            msgs = list(fc.get("messages") or [])
            uniq_convos = fc.get("unique_conversations") or 0

            if not msgs:
                self.add_static("[dim]⚠ No relevant messages found. Skipping answer.[/dim]")
                return

            self.add_static(f"[dim]Found {len(msgs)} relevant messages from {uniq_convos} conversations[/dim]")

            messages = self.build_llm_messages(query, ctx)
            full_answer = ""

            md_widget = self.add_markdown("")
            self.streaming_markdown = md_widget
            chat_scroll = self.query_one("#chat_scroll", VerticalScroll)

            try:
                async for chunk in self.llm.astream_chat(messages):
                    if chunk:
                        full_answer += chunk
                        md_widget.update(full_answer)
                        # Auto-scroll to bottom during streaming
                        try:
                            chat_scroll.scroll_end(animate=False)
                        except Exception:
                            pass  # Screen might be gone during shutdown
                        await asyncio.sleep(0)
            except asyncio.CancelledError:
                # Task was cancelled, just clean up
                raise
            except Exception as e:
                self.add_static(f"[red]Error: {e}[/red]")
                return
            finally:
                self.streaming_markdown = None

            if full_answer.strip():
                self.conversation_history.append({"role": "user", "content": query})
                self.conversation_history.append({"role": "assistant", "content": full_answer})
                # Add end-of-message separator
                self.add_rule("heavy")

        except asyncio.CancelledError:
            self.add_static("[yellow]⚠ Canceled[/yellow]")
            raise
        except Exception as e:
            self.add_static(f"[red]Error: {e}[/red]")


def main():
    app = ChatApp()
    app.run()


if __name__ == "__main__":
    main()
