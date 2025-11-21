import asyncio
from textual.app import App, ComposeResult
from textual import events
from typing import List, Dict
from pathlib import Path
from .llama_client import LlamaCppClient
from textual.widgets import Header, Footer, Input, RichLog, Markdown

from textual.containers import Vertical, Horizontal
from .ingester_client import (
    query_similar,
    summarize_similarity,
    fetch_llm_context,
    summarize_llm_context,
    fetch_messages_by_ids,
    check_service_health,
)
try:
    from pyfiglet import Figlet
except Exception:
    Figlet = None


class ChatApp(App):
    CSS = """
    Screen { layout: vertical; }
    #main { layout: horizontal; height: 1fr; }
    #left { width: 1fr; layout: vertical; }
    #chat_log { height: 1fr; border: solid $accent; }
    #chat_input { height: 3; }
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
        self.conversation_history: List[Dict] = []  # Store conversation context

    def compose(self) -> ComposeResult:
        yield Header()
        with Horizontal(id="main"):
            with Vertical(id="left"):
                yield RichLog(id="chat_log", wrap=True, markup=True, auto_scroll=True, max_lines=5000)
                yield Input(placeholder="Ask a question...", id="chat_input")
        yield Footer()

    async def on_mount(self) -> None:
        self.update_subtitle()
        inp = self.query_one("#chat_input", Input)
        self.set_focus(inp)
        chat = self.query_one("#chat_log", RichLog)
        # Welcome banner
        if Figlet is not None:
            try:
                f = Figlet(font="ansi_shadow")
                art = f.renderText(" MOLECULIC")
                chat.write(f"[bold cyan]{art}[/bold cyan]")
            except Exception:
                chat.write("[bold cyan]MOLECULIC[/bold cyan]")
        else:
            chat.write("[bold cyan]MOLECULIC[/bold cyan]")
        
        chat.write("[dim]═" * 60 + "[/dim]")
        chat.write("[bold]Welcome to Moleculic[/bold]")
        chat.write("[dim]Ask me anything about your knowledge base[/dim]")
        chat.write("")

    def update_subtitle(self) -> None:
        """Update subtitle to show current retrieval mode."""
        mode_display = self.retrieval_mode.replace("_", " ").title()
        self.sub_title = f"{mode_display} Mode"

    def load_system_prompt(self) -> str:
        try:
            p = Path(__file__).parent / "prompt.txt"
            txt = p.read_text(encoding="utf-8").strip()
            if txt:
                return txt
        except Exception:
            pass
        # Last-resort minimal default if file missing
        return "You are a helpful, concise assistant."

    async def augment_query_with_context(self, query: str) -> str:
        """
        Augment vague queries with recent conversation context for better search.
        Uses lightweight LLM query rewriting for complex references.
        """
        
        # Get recent conversation (both user queries and bot answers)
        recent_context = []
        for msg in self.conversation_history[-4:]:  # Last 2 exchanges = 4 messages
            content = msg["content"]
            # Truncate long answers, keep full queries
            if msg["role"] == "assistant" and len(content) > 200:
                content = content[:200]  # First 200 chars of answer
            elif msg["role"] == "user":
                content = content  # Keep full user query
            recent_context.append(content)
        
        # If no context or query is specific enough, return as-is
        if not recent_context:
            return query
        
        # For very short/vague queries, use LLM to recraft into better search query
        if len(query.split()) < 8:
            try:
                context_str = "\n".join(recent_context[-3:])
                recraft_prompt = [
                    {
                        "role": "system", 
                        "content": "Extract 5-10 search keywords. Output ONLY the keywords separated by spaces. No sentences, no explanations."
                    },
                    {
                        "role": "user", 
                        "content": f"Context:\n{context_str}\n\nQuery: {query}\n\nKeywords:"
                    }
                ]
                
                # Use LLM to extract keywords (fast, small output)
                recrafted = await self.llm.achat(recraft_prompt)
                # Strict validation: must be short (< 80 chars) and not have too many words
                if recrafted and recrafted.strip():
                    recrafted = recrafted.strip()
                    word_count = len(recrafted.split())
                    if len(recrafted) < 80 and word_count <= 15:
                        return recrafted
            except Exception:
                pass  # Fall back to simple augmentation
        
        # Fallback: simple string augmentation with aggressive truncation
        context_parts = []
        for ctx in recent_context[-2:]:  # Only last 2 messages
            # Keep only first 100 chars of each message
            context_parts.append(ctx[:100])
        context = " ".join(context_parts)
        augmented = f"{query} {context}"
        return augmented
    
    def build_llm_messages(self, query: str, ctx: Dict) -> List[Dict]:
        fc = (ctx or {}).get("formatted_context") or {}
        msgs = list(fc.get("messages") or [])
        
        # Build a natural context from messages
        context_parts: List[str] = []
        for i, m in enumerate(msgs[:12], 1):  # Increased for more context
            content = (m.get("content") or "").strip()
            if content:
                # Keep more content per message
                if len(content) > 1000:  # Increased from 500
                    content = content[:1000] + "..."
                context_parts.append(f"{i}. {content}")
        
        if context_parts:
            ctx_text = "Here are relevant messages from the knowledge base:\n\n" + "\n\n".join(context_parts)
        else:
            ctx_text = "No relevant context found in the knowledge base for this query."
        
        # Build messages with conversation history
        messages = [{"role": "system", "content": self.system_prompt}]
        
        # Add conversation history (last 8 exchanges for good memory)
        messages.extend(self.conversation_history[-8:])
        
        # Add current query with context
        user_text = f"{ctx_text}\n\nUser: {query}"
        messages.append({"role": "user", "content": user_text})
        
        return messages

    def write_log(self, content: str) -> None:
        """Write content to the log with Rich markup support."""
        try:
            chat = self.query_one("#chat_log", RichLog)
            chat.write(content)
        except Exception:
            pass
    
    def write_md(self, md: str) -> None:
        """Write markdown content to the log."""
        try:
            chat = self.query_one("#chat_log", RichLog)
            from rich.markdown import Markdown as RichMarkdown
            chat.write(RichMarkdown(md))
        except Exception:
            # Fallback to plain text
            self.write_log(md)

    async def action_clear(self) -> None:
        """Clear the chat log and conversation history."""
        log = self.query_one("#chat_log", RichLog)
        log.clear()
        self.conversation_history.clear()  # Reset conversation memory

    async def on_input_submitted(self, event: Input.Submitted) -> None:
        query = event.value.strip()
        event.input.value = ""
        if not query:
            return
        # cancel previous task if still running
        if self.current_task and not self.current_task.done():
            self.current_task.cancel()
            try:
                await self.current_task
            except Exception:
                pass
        self.current_task = asyncio.create_task(self.handle_query(query))

    async def handle_query(self, query: str) -> None:
        try:
            self.write_log("")
            self.write_log(f"[bold cyan]❯[/bold cyan] {query}")
            self.write_log("[dim]" + "─" * 60 + "[/dim]")
            
            # Augment query with recent conversation context for better search
            search_query = await self.augment_query_with_context(query)
            
            # Fetch context using augmented query
            ctx = await fetch_llm_context(
                search_query,
                top_k=12,  # Increased for more context
                max_tokens=2500,  # Increased for richer context
                include_kg_edges=False,  # Keep disabled for speed
                retrieval_mode=self.retrieval_mode,
            )
            if not ctx:
                self.write_log("[red]⚠ Could not retrieve context from the knowledge base[/red]")
                return
            
            # Show a brief source indicator
            fc = ctx.get("formatted_context") or {}
            msgs = list(fc.get("messages") or [])
            uniq_convos = fc.get("unique_conversations") or 0
            if msgs:
                self.write_log(f"[dim]Found {len(msgs)} relevant messages from {uniq_convos} conversations[/dim]")
                self.write_log("")

            # Generate answer with native Markdown streaming (Textual 4.0+)
            messages = self.build_llm_messages(query, ctx)
            
            full_answer = ""
            chat = self.query_one("#chat_log", RichLog)
            
            # Create a Markdown widget for streaming
            md_widget = Markdown("")
            chat.write(md_widget)
            
            try:
                # Stream tokens with native markdown rendering using append()
                async for chunk in self.llm.astream_chat(messages):
                    if chunk:
                        full_answer += chunk
                        # Use Textual's native markdown streaming - append() is super efficient!
                        md_widget.append(chunk)
                        # Yield control to event loop for smooth updates
                        await asyncio.sleep(0)
                        
            except Exception as e:
                self.write_log(f"[red]Error generating response: {e}[/red]")
                return
            
            # Add to conversation history
            if full_answer.strip():
                self.conversation_history.append({"role": "user", "content": query})
                self.conversation_history.append({"role": "assistant", "content": full_answer})
            else:
                self.write_log("[dim]No answer generated[/dim]")
            
            self.write_log("")
        except asyncio.CancelledError:
            self.write_log("[yellow]⚠ Canceled[/yellow]")
            raise
        except Exception as e:
            self.write_log(f"[bold red]Error:[/bold red] {e}")
            self.write_log("[dim]Check that RustIngester and LLM services are running[/dim]")
        finally:
            self.current_task = None

    async def action_cancel_generation(self) -> None:
        """Cancel ongoing generation task."""
        if self.current_task and not self.current_task.done():
            self.current_task.cancel()
            try:
                await self.current_task
            except Exception:
                pass

    async def action_toggle_retrieval_mode(self) -> None:
        """Toggle between direct_only and hybrid retrieval modes."""
        if self.retrieval_mode == "direct_only":
            self.retrieval_mode = "hybrid"
        else:
            self.retrieval_mode = "direct_only"
        self.update_subtitle()
        mode_name = self.retrieval_mode.replace('_', ' ').title()
        self.write_log(f"[dim]Switched to {mode_name} Mode[/dim]")

    # RichLog handles scrolling and resize automatically


if __name__ == "__main__":
    ChatApp().run()
