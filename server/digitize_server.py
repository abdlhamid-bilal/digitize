#!/usr/bin/env python3
"""AI service for the Digitize app: takes page images and has Claude Code (your own subscription) read them.

Optionally falls back to Antigravity CLI (agy) when the Claude limit is used up.
Only images and text in, JSON out, no writing tools. Nothing is stored and no content is logged.
"""
import base64, hmac, json, os, re, shutil, subprocess, sys, tempfile, threading
from datetime import date
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

TOKEN = os.environ["DIGITIZE_TOKEN"]
HOST, PORT = os.environ.get("DIGITIZE_HOST", "127.0.0.1"), int(os.environ.get("DIGITIZE_PORT", "8772"))
MODEL = os.environ.get("DIGITIZE_MODEL", "sonnet")
EFFORT = os.environ.get("DIGITIZE_EFFORT", "medium")
FALLBACK_MODEL = os.environ.get("DIGITIZE_FALLBACK_MODEL", "").strip()
DAILY = int(os.environ.get("DIGITIZE_MAX_PER_DAY", "100"))
MAX_BODY = 40_000_000

AGY_DENY_SETTINGS = json.dumps({
    "permissions": {
        "deny": [
            "run_command", "write_file", "edit_file", "search_web",
            "call_mcp_tool", "invoke_subagent", "run_workflow",
            "manage_task", "schedule", "ask_question", "swarm",
            "send_message", "define_subagent", "manage_subagents",
            "list_resources", "read_resource",
        ]
    }
})

used = {"day": None, "n": 0}
lock = threading.Lock()
slots = threading.BoundedSemaphore(2)


def _is_limit_error(text: str, status=None) -> bool:
    if status == 429:
        return True
    low = text.lower()
    return any(w in low for w in ("limit", "quota", "rate_limit", "rate limit", "overloaded", "usage"))


def _cleanup_agy_conversation(cid: str):
    if not cid or not re.fullmatch(r"[0-9a-fA-F-]+", cid):
        return
    base = os.path.expanduser("~/.gemini/antigravity-cli")
    for path in (
        os.path.join(base, "conversations", f"{cid}.db"),
        os.path.join(base, "presence", f"{cid}.lock"),
    ):
        try:
            os.remove(path)
        except OSError:
            pass
    shutil.rmtree(os.path.join(base, "brain", cid), ignore_errors=True)


def _run_agy(job: dict, images: list[str], env: dict) -> tuple[int, dict]:
    cid = ""
    try:
        with tempfile.TemporaryDirectory(prefix="digitize-") as td:
            paths = []
            for idx, b64 in enumerate(images, start=1):
                p = os.path.join(td, f"page_{idx:02d}.jpg")
                with open(p, "wb") as f:
                    f.write(base64.b64decode(b64))
                paths.append(p)
            file_list = "\n".join(f"- Page {i}: {p}" for i, p in enumerate(paths, start=1))
            full_prompt = (
                f"{job['system']}\n\n"
                f"The page images are available as files. Read ALL of the following image files in order with read_file "
                f"and evaluate them together. Do not use any other tools.\n{file_list}\n\n"
                f"{job['prompt']}"
            )
            with slots:
                done = subprocess.run(
                    [
                        "agy", "--model", FALLBACK_MODEL, "--disable-slash-commands", "--no-server",
                        "--settings", AGY_DENY_SETTINGS,
                        "--output-format", "json", "--json-schema", json.dumps(job["schema"]),
                        "--print-timeout", "150s", "-p", full_prompt,
                    ],
                    capture_output=True, text=True, timeout=170, env=env, cwd=td,
                )
        answer = json.loads(done.stdout.strip().splitlines()[-1])
        cid = str(answer.get("conversation_id", ""))
    except subprocess.TimeoutExpired:
        return 504, {"error": "The fallback AI took too long."}
    except (ValueError, IndexError):
        print("agy unreadable:", done.stderr[-300:], file=sys.stderr, flush=True)
        return 502, {"error": "The fallback AI did not answer properly."}
    finally:
        _cleanup_agy_conversation(cid)
    ok = answer.get("status") == "SUCCESS" and isinstance(answer.get("structured_output"), dict)
    print(len(images), "pages", f"[agy:{FALLBACK_MODEL}]", "ok" if ok else "ERROR",
          f"{answer.get('duration_seconds', 0):.0f}s", flush=True)
    if not ok:
        err = str(answer.get("error", ""))
        print("agy error:", answer.get("status"), err[:200], file=sys.stderr, flush=True)
        if _is_limit_error(err):
            return 429, {"error": "Your AI quota (Claude and fallback) is used up right now."}
        return 502, {"error": "The fallback AI is unavailable right now."}
    return 200, {"data": answer["structured_output"]}


def analyze(job: dict) -> tuple[int, dict]:
    images = job["images"]
    if not (isinstance(images, list) and 1 <= len(images) <= 50 and all(isinstance(i, str) for i in images)):
        return 400, {"error": "Invalid images."}
    with lock:
        if used["day"] != date.today():
            used.update(day=date.today(), n=0)
        if used["n"] >= DAILY:
            return 429, {"error": f"Daily limit of {DAILY} requests reached."}
        used["n"] += 1
    content = [{"type": "image", "source": {"type": "base64", "media_type": "image/jpeg", "data": i}} for i in images]
    content.append({"type": "text", "text": str(job["prompt"])})
    message = {"type": "user", "message": {"role": "user", "content": content}}
    env = {k: v for k, v in os.environ.items() if not k.startswith(("ANTHROPIC", "DIGITIZE"))}
    req_model = str(job.get("model") or "").strip()
    model = req_model if re.fullmatch(r"[a-zA-Z0-9._-]{1,64}", req_model) else MODEL
    req_effort = str(job.get("effort") or "").strip().lower()
    effort = req_effort if req_effort in ("low", "medium", "high", "max") else EFFORT
    cmd = ["claude", "-p", "--model", model]
    if effort:
        cmd.extend(["--effort", effort])
    cmd.extend([
        "--tools", "", "--strict-mcp-config", "--setting-sources", "",
        "--no-session-persistence", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
        "--system-prompt", str(job["system"]), "--json-schema", json.dumps(job["schema"]),
    ])
    try:
        with slots:
            done = subprocess.run(
                cmd, input=json.dumps(message) + "\n", capture_output=True, text=True, timeout=150, env=env, cwd="/tmp")
        answer = json.loads(done.stdout.strip().splitlines()[-1])
    except subprocess.TimeoutExpired:
        return 504, {"error": "Claude took too long."}
    except (ValueError, IndexError):
        err = done.stderr[-300:]
        print("unreadable:", err, file=sys.stderr, flush=True)
        if FALLBACK_MODEL and shutil.which("agy") and _is_limit_error(err):
            print(f"Claude limit reached, falling back to {FALLBACK_MODEL}", flush=True)
            return _run_agy(job, images, env)
        return 502, {"error": "Claude did not answer properly."}
    print(len(images), "pages", f"[claude:{model}/{effort or 'default'}]",
          "ERROR" if answer.get("is_error") else "ok", f"{answer.get('duration_ms', 0) / 1000:.0f}s", flush=True)
    if answer.get("is_error") or not isinstance(answer.get("structured_output"), dict):
        text = str(answer.get("result", ""))
        print("Error type:", answer.get("subtype"), file=sys.stderr, flush=True)
        if _is_limit_error(text, answer.get("api_error_status")):
            if FALLBACK_MODEL and shutil.which("agy"):
                print(f"Claude limit reached, falling back to {FALLBACK_MODEL}", flush=True)
                return _run_agy(job, images, env)
            return 429, {"error": "Your Claude quota is used up right now."}
        return 502, {"error": "Claude is unavailable right now."}
    return 200, {"data": answer["structured_output"]}


class Handler(BaseHTTPRequestHandler):
    timeout = 60

    def reply(self, status: int, body: dict):
        data = json.dumps(body, ensure_ascii=False).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(data)
        self.close_connection = True

    def do_GET(self):
        """/v1/info tells the app which model is active."""
        if self.path.split("?")[0] != "/v1/info":
            return self.reply(404, {"error": "Unknown address."})
        if not hmac.compare_digest(self.headers.get("Authorization", "").encode(), f"Bearer {TOKEN}".encode()):
            return self.reply(401, {"error": "Wrong access code."})
        self.reply(200, {"model": MODEL, "effort": EFFORT, "fallback_model": FALLBACK_MODEL})

    def do_POST(self):
        if not hmac.compare_digest(self.headers.get("Authorization", "").encode(), f"Bearer {TOKEN}".encode()):
            return self.reply(401, {"error": "Wrong access code."})
        if self.path != "/v1/analyze":
            return self.reply(404, {"error": "Unknown address."})
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= MAX_BODY:
                return self.reply(413, {"error": "The document is too large."})
            job = json.loads(self.rfile.read(size))
            status, body = analyze(job)
        except (ValueError, KeyError, TypeError):
            status, body = 400, {"error": "Invalid request."}
        except Exception as exc:
            print("Error:", type(exc).__name__, file=sys.stderr, flush=True)
            status, body = 500, {"error": "The AI service has an error."}
        self.reply(status, body)

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    fb = f", fallback=agy:{FALLBACK_MODEL}" if FALLBACK_MODEL else ""
    print(f"digitize-ai ready: claude:{MODEL}/{EFFORT or 'default'}{fb}", flush=True)
    ThreadingHTTPServer((HOST, PORT), Handler).serve_forever()
