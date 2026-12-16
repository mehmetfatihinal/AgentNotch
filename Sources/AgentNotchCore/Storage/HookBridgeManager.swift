import Foundation

/// Manages non-destructive official CLI hook and statusLine bridges for Claude Code and Antigravity.
public struct HookBridgeManager: Sendable {
    public static let shared = HookBridgeManager()

    public let homeDirectory: URL

    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.homeDirectory = homeDirectory
    }

    public var cacheDirectory: URL {
        homeDirectory.appendingPathComponent(".cache/agentnotch", isDirectory: true)
    }

    public var shareDirectory: URL {
        homeDirectory.appendingPathComponent(".local/share/agentnotch", isDirectory: true)
    }

    public var bridgeScriptURL: URL {
        shareDirectory.appendingPathComponent("bridge.py")
    }

    public var claudeStatusCacheURL: URL {
        cacheDirectory.appendingPathComponent("claude-status.json")
    }

    public var claudeSettingsURL: URL {
        homeDirectory.appendingPathComponent(".claude/settings.json")
    }

    public var antigravityHooksURL: URL {
        homeDirectory.appendingPathComponent(".gemini/config/hooks.json")
    }

    public func activityCacheURL(for agent: String) -> URL {
        cacheDirectory.appendingPathComponent("\(agent)-activity.json")
    }

    public var sessionsCacheURL: URL {
        cacheDirectory.appendingPathComponent("sessions.json")
    }

    private static let agentNotchMarker = ".local/share/agentnotch/bridge.py"
    private static let antigravityHookGroupName = "app.agentnotch"

    // MARK: - Standalone Bridge Script

    @discardableResult
    public func ensureBridgeScriptInstalled() throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: shareDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)

        let script = Self.bridgePythonScript
        let url = bridgeScriptURL
        try script.write(to: url, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    private static let bridgePythonScript = """
    #!/usr/bin/env python3
    import fcntl
    import json
    import os
    import re
    import socket
    import sys
    import tempfile
    import time
    import uuid
    from pathlib import Path

    CACHE_DIR = Path.home() / ".cache" / "agentnotch"
    SESSIONS_FILE = CACHE_DIR / "sessions.json"
    SESSIONS_LOCK = CACHE_DIR / ".sessions.lock"
    APPROVAL_CONFIG = CACHE_DIR / "approval-config.json"
    QUESTION_TOOLS = {
        "ask_question",
        "askuserquestion",
        "ask_user_question",
        "ask_user",
        "request_user_input",
        "elicitation",
    }


    def atomic_write(path: Path, payload: dict) -> None:
        CACHE_DIR.mkdir(parents=True, exist_ok=True)
        fd, tmp_name = tempfile.mkstemp(prefix=".tmp-", suffix=".json", dir=str(CACHE_DIR))
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as handle:
                json.dump(payload, handle, ensure_ascii=False)
            os.replace(tmp_name, path)
        finally:
            if os.path.exists(tmp_name):
                try:
                    os.unlink(tmp_name)
                except OSError:
                    pass


    def read_stdin_json() -> dict:
        try:
            raw = sys.stdin.read()
            if not raw.strip():
                return {}
            data = json.loads(raw)
            return data if isinstance(data, dict) else {}
        except Exception:
            return {}


    def handle_claude_statusline() -> None:
        data = read_stdin_json()
        data["_capturedAt"] = time.time()
        try:
            atomic_write(CACHE_DIR / "claude-status.json", data)
        except Exception:
            pass

        parts = []
        model = data.get("model")
        if isinstance(model, dict):
            name = model.get("display_name") or model.get("id")
            if name:
                parts.append(str(name))
        elif isinstance(model, str) and model:
            parts.append(model)

        ctx = data.get("context_window")
        if isinstance(ctx, dict) and isinstance(ctx.get("used_percentage"), (int, float)):
            parts.append(f"ctx %{int(round(ctx['used_percentage']))}")

        rl = data.get("rate_limits")
        if isinstance(rl, dict):
            fh = rl.get("five_hour")
            if isinstance(fh, dict) and isinstance(fh.get("used_percentage"), (int, float)):
                rem = max(0, min(100, int(round(100 - fh["used_percentage"]))))
                parts.append(f"5s %{rem}")

        cost = data.get("cost")
        if isinstance(cost, dict) and isinstance(cost.get("total_cost_usd"), (int, float)) and cost["total_cost_usd"] > 0:
            parts.append(f"${cost['total_cost_usd']:.2f}")

        if parts:
            sys.stdout.write(" · ".join(parts) + "\\n")


    def read_tail_lines(path: Path, max_bytes: int = 262144) -> list:
        try:
            size = path.stat().st_size
            with open(path, "rb") as f:
                if size > max_bytes:
                    f.seek(size - max_bytes)
                    # discard partial first line
                    f.readline()
                raw = f.read().decode("utf-8", errors="ignore")
            return [ln for ln in raw.splitlines() if ln.strip()]
        except Exception:
            return []


    def extract_trailing_question(text: str):
        if not isinstance(text, str) or "?" not in text:
            return None
        stripped = re.sub(r"```[\\s\\S]*?```", " ", text)
        lines = [ln.strip() for ln in stripped.splitlines() if ln.strip()]
        if not lines:
            return None
        last_line = lines[-1].strip(" -*•>`\\"_")
        if not last_line.endswith("?") or len(last_line) < 6:
            return None
        # Keep only the final question sentence
        parts = re.split(r"(?<=[.!])\\s+", last_line)
        candidate = parts[-1].strip() if parts else last_line
        candidate = " ".join(candidate.split())
        if len(candidate) < 6 or not candidate.endswith("?"):
            return None
        return candidate[:160]


    def extract_question_details(data: dict) -> tuple:
        args = None
        tc = data.get("toolCall")
        if isinstance(tc, dict) and isinstance(tc.get("args"), dict):
            args = tc["args"]
        elif isinstance(data.get("tool_input"), dict):
            args = data["tool_input"]
        if not isinstance(args, dict):
            msg = data.get("message")
            if isinstance(msg, str) and msg.strip():
                return " ".join(msg.strip().split())[:160], 1
            return None, 1

        q_raw = args.get("questions")
        if isinstance(q_raw, str):
            try:
                q_raw = json.loads(q_raw)
            except Exception:
                q_raw = None
        if isinstance(q_raw, list) and q_raw:
            count = len(q_raw)
            first = q_raw[0]
            if isinstance(first, dict):
                for key in ("question", "text", "prompt", "header", "title"):
                    val = first.get(key)
                    if isinstance(val, str) and val.strip():
                        return " ".join(val.strip().split())[:160], count
            elif isinstance(first, str) and first.strip():
                return " ".join(first.strip().split())[:160], count
            return None, count

        for key in ("question", "prompt", "Prompt", "message", "Message", "title"):
            val = args.get(key)
            if isinstance(val, str) and val.strip():
                return " ".join(val.strip().split())[:160], 1
        return None, 1


    def compute_antigravity_turn_tokens(transcript_path: str) -> dict:
        if not transcript_path:
            return {}
        p = Path(transcript_path).expanduser()
        if not p.is_file():
            return {}
        lines = read_tail_lines(p)
        inp = 0
        out = 0
        cache = 0
        found = False
        trailing_q = None
        for line in reversed(lines):
            try:
                obj = json.loads(line)
            except Exception:
                continue
            step_type = obj.get("type")
            if step_type == "USER_INPUT":
                break
            if step_type == "PLANNER_RESPONSE":
                if not found:
                    content = obj.get("content")
                    if isinstance(content, str) and content.strip():
                        trailing_q = extract_trailing_question(content)
                i_tok = obj.get("input_tokens") or 0
                o_tok = obj.get("output_tokens") or 0
                c_tok = obj.get("cache_read_tokens") or 0
                if isinstance(i_tok, (int, float)):
                    inp += int(i_tok)
                if isinstance(o_tok, (int, float)):
                    out += int(o_tok)
                if isinstance(c_tok, (int, float)):
                    cache += int(c_tok)
                found = True
        if not found:
            return {}
        res = {
            "turnTokens": inp + out,
            "turnInputTokens": inp,
            "turnOutputTokens": out,
            "turnCacheReadTokens": cache,
        }
        if trailing_q:
            res["question"] = trailing_q
        return res


    def compute_claude_turn_tokens(transcript_path: str) -> dict:
        if not transcript_path:
            return {}
        p = Path(transcript_path).expanduser()
        if not p.is_file():
            return {}
        lines = read_tail_lines(p)
        inp = 0
        out = 0
        cache = 0
        found = False
        trailing_q = None
        for line in reversed(lines):
            try:
                obj = json.loads(line)
            except Exception:
                continue
            if obj.get("type") == "user":
                msg = obj.get("message")
                content = msg.get("content") if isinstance(msg, dict) else None
                is_tool_result = isinstance(content, list) and any(
                    isinstance(c, dict) and c.get("type") == "tool_result" for c in content
                )
                if not is_tool_result:
                    break
            msg = obj.get("message")
            if isinstance(msg, dict) and isinstance(msg.get("usage"), dict):
                if not found:
                    c_blocks = msg.get("content")
                    if isinstance(c_blocks, list):
                        texts = [b.get("text", "") for b in c_blocks if isinstance(b, dict) and b.get("type") == "text"]
                        trailing_q = extract_trailing_question("\\n".join(texts))
                    elif isinstance(c_blocks, str):
                        trailing_q = extract_trailing_question(c_blocks)
                u = msg["usage"]
                i_tok = int(u.get("input_tokens") or 0) + int(u.get("cache_creation_input_tokens") or 0)
                o_tok = int(u.get("output_tokens") or 0)
                c_tok = int(u.get("cache_read_input_tokens") or 0)
                inp += i_tok
                out += o_tok
                cache += c_tok
                found = True
        if not found:
            return {}
        res = {
            "turnTokens": inp + out,
            "turnInputTokens": inp,
            "turnOutputTokens": out,
            "turnCacheReadTokens": cache,
        }
        if trailing_q:
            res["question"] = trailing_q
        return res


    def extract_session_meta(data: dict) -> tuple:
        raw_sid = data.get("conversationId") or data.get("session_id") or data.get("sessionId") or "default"
        session_id = str(raw_sid).strip() or "default"
        cwd = data.get("cwd") if isinstance(data.get("cwd"), str) and data.get("cwd").strip() else None
        project_name = None
        if cwd:
            cleaned_cwd = cwd.rstrip("/")
            project_name = os.path.basename(cleaned_cwd) if cleaned_cwd else "/"
        raw_model = data.get("modelName") or data.get("model")
        model_str = None
        if isinstance(raw_model, dict):
            m = raw_model.get("display_name") or raw_model.get("id")
            if m:
                model_str = str(m).strip()
        elif isinstance(raw_model, str) and raw_model.strip():
            model_str = raw_model.strip()
        return session_id, cwd, project_name, model_str


    def update_session_registry(
        agent: str,
        session_id: str,
        cwd,
        project_name,
        model_str,
        phase: str,
        tool_str,
        now: float,
        extra_stats: dict = None,
        question_text = None,
    ) -> tuple:
        key = f"{agent}:{session_id}"
        resolved_project = project_name or "~"
        prev_started = None
        try:
            CACHE_DIR.mkdir(parents=True, exist_ok=True)
            with open(SESSIONS_LOCK, "a+", encoding="utf-8") as lock_file:
                fcntl.flock(lock_file.fileno(), fcntl.LOCK_EX)
                try:
                    sessions = {}
                    if SESSIONS_FILE.is_file():
                        loaded = json.loads(SESSIONS_FILE.read_text(encoding="utf-8"))
                        if isinstance(loaded, dict):
                            sessions = loaded

                    prev_sess = sessions.get(key) if isinstance(sessions.get(key), dict) else {}
                    resolved_cwd = cwd or prev_sess.get("cwd")
                    resolved_project = project_name or prev_sess.get("projectName") or "~"
                    resolved_model = model_str or prev_sess.get("model")

                    prev_phase = prev_sess.get("phase")
                    prev_running = prev_phase in ("thinking", "usingTool", "waitingApproval", "askingQuestion")
                    prev_started = prev_sess.get("turnStartedAt")
                    is_running = phase in ("thinking", "usingTool", "waitingApproval")

                    if is_running:
                        if prev_running and isinstance(prev_started, (int, float)) and (now - prev_started) < 1800:
                            sess_turn_started = prev_started
                        else:
                            sess_turn_started = now
                    elif phase == "askingQuestion":
                        sess_turn_started = prev_started if isinstance(prev_started, (int, float)) else now
                    else:
                        sess_turn_started = None

                    last_tokens = prev_sess.get("lastTurnTokens")
                    last_dur = prev_sess.get("lastTurnDurationSeconds")
                    if extra_stats:
                        if isinstance(extra_stats.get("turnTokens"), (int, float)):
                            last_tokens = int(extra_stats["turnTokens"])
                        if isinstance(extra_stats.get("turnDurationSeconds"), (int, float)):
                            last_dur = int(extra_stats["turnDurationSeconds"])
                    if phase == "completed" and last_dur is None and isinstance(prev_started, (int, float)):
                        if 0 <= (now - prev_started) < 1800:
                            last_dur = max(1, int(round(now - prev_started)))

                    resolved_q = question_text
                    if resolved_q is None and extra_stats and isinstance(extra_stats.get("question"), str):
                        resolved_q = extra_stats["question"]

                    sessions[key] = {
                        "id": key,
                        "agent": agent,
                        "sessionId": session_id,
                        "projectName": resolved_project,
                        "cwd": resolved_cwd,
                        "model": resolved_model,
                        "phase": phase,
                        "toolName": tool_str if phase in ("usingTool", "waitingApproval") else None,
                        "question": resolved_q if phase in ("askingQuestion", "completed") else None,
                        "turnStartedAt": sess_turn_started,
                        "lastTurnTokens": last_tokens,
                        "lastTurnDurationSeconds": last_dur,
                        "updatedAt": now,
                    }

                    # Prune stale sessions (> 4 hours) and cap to 12 most recent
                    fresh = {}
                    for k, v in sessions.items():
                        if isinstance(v, dict):
                            u = v.get("updatedAt")
                            if isinstance(u, (int, float)) and (now - u) <= 14400:
                                fresh[k] = v
                    if len(fresh) > 12:
                        ordered = sorted(fresh.items(), key=lambda kv: kv[1].get("updatedAt", 0), reverse=True)[:12]
                        fresh = dict(ordered)

                    atomic_write(SESSIONS_FILE, fresh)
                finally:
                    fcntl.flock(lock_file.fileno(), fcntl.LOCK_UN)
        except Exception:
            pass
        return resolved_project, prev_started


    def extract_tool_summary(tool_name: str, data: dict) -> str:
        args = None
        tc = data.get("toolCall")
        if isinstance(tc, dict) and isinstance(tc.get("args"), dict):
            args = tc["args"]
        elif isinstance(data.get("tool_input"), dict):
            args = data["tool_input"]
        if not isinstance(args, dict):
            return tool_name
        preferred = (
            "CommandLine", "command", "cmd", "Path", "file_path", "path",
            "TargetFile", "AbsolutePath", "url", "Url", "Prompt", "prompt", "Description"
        )
        for key in preferred:
            val = args.get(key)
            if isinstance(val, str) and val.strip():
                cleaned = " ".join(val.strip().split())
                return cleaned[:180]
        for k, v in args.items():
            if isinstance(v, str) and v.strip():
                cleaned = " ".join(v.strip().split())
                return f"{k}: {cleaned[:160]}"
        return tool_name


    def tool_matches_watch_list(tool_name: str, watched: list) -> bool:
        if not tool_name or not watched:
            return False
        if tool_name in watched:
            return True
        if "browser_action" in watched and tool_name.startswith("browser_"):
            return True
        return False


    def load_active_approval_config(tool_name: str):
        if not tool_name or not APPROVAL_CONFIG.is_file():
            return None
        try:
            cfg = json.loads(APPROVAL_CONFIG.read_text(encoding="utf-8"))
        except Exception:
            return None
        if not isinstance(cfg, dict) or not cfg.get("enabled"):
            return None
        watched = cfg.get("watchedTools")
        if not isinstance(watched, list) or not tool_matches_watch_list(tool_name, watched):
            return None
        pid = cfg.get("pid")
        if not isinstance(pid, int) or pid <= 0:
            return None
        try:
            os.kill(pid, 0)
        except OSError:
            return None
        sock_path = cfg.get("socketPath") or str(CACHE_DIR / "approval.sock")
        if not os.path.exists(sock_path):
            return None
        return sock_path


    def query_approval_socket(
        sock_path: str,
        agent: str,
        session_id: str,
        project_name: str,
        tool_name: str,
        summary: str,
    ):
        req_payload = {
            "id": uuid.uuid4().hex,
            "agent": agent,
            "sessionId": session_id,
            "projectName": project_name,
            "toolName": tool_name,
            "summary": summary,
        }
        sock = None
        try:
            sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            sock.settimeout(0.5)
            sock.connect(sock_path)
            sock.sendall((json.dumps(req_payload, ensure_ascii=False) + "\\n").encode("utf-8"))
            sock.settimeout(95.0)
            chunks = []
            while True:
                chunk = sock.recv(4096)
                if not chunk:
                    break
                chunks.append(chunk)
                if b"\\n" in chunk:
                    break
            raw = b"".join(chunks).decode("utf-8", errors="ignore").strip()
            if not raw:
                return None
            reply = json.loads(raw.splitlines()[0])
            if not isinstance(reply, dict):
                return None
            decision = reply.get("decision")
            if decision not in ("allow", "deny", "ask", "passthrough"):
                return None
            return {"decision": decision, "reason": reply.get("reason")}
        except Exception:
            return None
        finally:
            if sock is not None:
                try:
                    sock.close()
                except Exception:
                    pass


    def emit_approval_response(agent: str, decision: str, reason) -> None:
        if decision == "passthrough":
            sys.stdout.write("{}\\n")
            return
        if agent == "claude":
            if decision in ("allow", "deny"):
                out = {
                    "hookSpecificOutput": {
                        "hookEventName": "PreToolUse",
                        "permissionDecision": decision,
                    }
                }
                if decision == "deny" and reason:
                    out["hookSpecificOutput"]["permissionDecisionReason"] = str(reason)
                sys.stdout.write(json.dumps(out, ensure_ascii=False) + "\\n")
            else:
                sys.stdout.write("{}\\n")
        else:
            if decision == "allow":
                sys.stdout.write('{"decision":"allow"}\\n')
            elif decision == "deny":
                out = {"decision": "deny", "reason": str(reason or "AgentNotch üzerinden reddedildi")}
                sys.stdout.write(json.dumps(out, ensure_ascii=False) + "\\n")
            elif decision == "ask":
                sys.stdout.write('{"decision":"ask"}\\n')
            else:
                sys.stdout.write("{}\\n")


    def handle_hook(agent: str, event: str) -> None:
        data = read_stdin_json()
        now = time.time()
        activity_path = CACHE_DIR / f"{agent}-activity.json"
        session_id, cwd, project_name, model_str = extract_session_meta(data)

        prev = {}
        try:
            if activity_path.is_file():
                loaded = json.loads(activity_path.read_text(encoding="utf-8"))
                if isinstance(loaded, dict):
                    prev = loaded
        except Exception:
            prev = {}

        tool = None
        tool_call = data.get("toolCall")
        if isinstance(tool_call, dict):
            tool = tool_call.get("name")
        if not tool:
            tool = data.get("tool_name") or data.get("toolName") or data.get("tool")
        if isinstance(tool, dict):
            tool = tool.get("name")
        tool_str = str(tool).strip() if tool else None

        question_text = None
        question_count = None
        if event == "PreToolUse" and tool_str and tool_str.lower() in QUESTION_TOOLS:
            phase = "askingQuestion"
            running = False
            question_text, question_count = extract_question_details(data)
        elif event == "Notification":
            ntype = str(data.get("notification_type") or "").lower()
            msg = str(data.get("message") or "").strip()
            if ntype in ("elicitation_dialog", "idle_prompt") or "?" in msg:
                phase = "askingQuestion"
                running = False
                question_text = " ".join(msg.split())[:160] if msg else None
                question_count = 1
            else:
                sys.stdout.write("{}\\n")
                return
        elif event == "PreToolUse":
            phase = "usingTool"
            running = True
        elif event in ("PreInvocation", "PostToolUse", "PostInvocation", "UserPromptSubmit"):
            phase = "thinking"
            running = True
        elif event == "Stop":
            phase = "completed"
            running = False
        else:
            phase = "idle"
            running = False

        # Track start timestamp of the current active turn
        prev_running = bool(prev.get("running")) or prev.get("phase") == "askingQuestion"
        prev_started = prev.get("turnStartedAt")
        if running or phase == "askingQuestion":
            if prev_running and isinstance(prev_started, (int, float)) and (now - prev_started) < 1800:
                turn_started = prev_started
            else:
                turn_started = now
        else:
            turn_started = prev_started if isinstance(prev_started, (int, float)) else None

        # Notch interactive tool approval on PreToolUse (never intercept interactive question tools)
        if event == "PreToolUse" and tool_str and phase != "askingQuestion":
            sock_path = load_active_approval_config(tool_str)
            if sock_path:
                summary = extract_tool_summary(tool_str, data)
                resolved_project, _ = update_session_registry(
                    agent, session_id, cwd, project_name, model_str, "waitingApproval", tool_str, now
                )
                wait_payload = {
                    "agent": agent,
                    "event": event,
                    "phase": "waitingApproval",
                    "tool": tool_str,
                    "running": True,
                    "timestamp": now,
                    "turnStartedAt": turn_started,
                }
                try:
                    atomic_write(activity_path, wait_payload)
                except Exception:
                    pass

                reply = query_approval_socket(sock_path, agent, session_id, resolved_project, tool_str, summary)
                if reply is not None:
                    after_now = time.time()
                    decision = reply["decision"]
                    next_phase = "thinking" if decision == "deny" else "usingTool"
                    update_session_registry(
                        agent, session_id, cwd, project_name, model_str, next_phase, tool_str if next_phase == "usingTool" else None, after_now
                    )
                    after_payload = {
                        "agent": agent,
                        "event": event,
                        "phase": next_phase,
                        "tool": tool_str if next_phase == "usingTool" else None,
                        "running": True,
                        "timestamp": after_now,
                        "turnStartedAt": turn_started,
                    }
                    try:
                        atomic_write(activity_path, after_payload)
                    except Exception:
                        pass
                    emit_approval_response(agent, decision, reply.get("reason"))
                    return

        payload = {
            "agent": agent,
            "event": event,
            "phase": phase,
            "tool": tool_str,
            "running": running,
            "timestamp": now,
        }
        if turn_started is not None:
            payload["turnStartedAt"] = turn_started
        if question_text:
            payload["question"] = question_text
        if question_count is not None:
            payload["questionCount"] = question_count

        extra_stats = {}
        if event == "Stop":
            t_path = data.get("transcriptPath") or data.get("transcript_path")
            if isinstance(t_path, str) and t_path:
                stats = (
                    compute_antigravity_turn_tokens(t_path)
                    if agent == "antigravity"
                    else compute_claude_turn_tokens(t_path)
                )
                payload.update(stats)
                extra_stats.update(stats)

        _, sess_prev_started = update_session_registry(
            agent, session_id, cwd, project_name, model_str, phase, tool_str, now, extra_stats if extra_stats else None, question_text
        )

        if event == "Stop":
            effective_start = sess_prev_started if isinstance(sess_prev_started, (int, float)) else turn_started
            if isinstance(effective_start, (int, float)) and 0 <= (now - effective_start) < 1800:
                dur = max(1, int(round(now - effective_start)))
                payload["turnDurationSeconds"] = dur
            payload.pop("turnStartedAt", None)

        try:
            atomic_write(activity_path, payload)
        except Exception:
            pass
        # Emit strictly valid empty JSON object (fail-open for both Antigravity protojson & Claude hooks)
        sys.stdout.write("{}\\n")


    def main() -> None:
        args = sys.argv[1:]
        if not args:
            sys.stdout.write("{}\\n")
            return
        if args[0] == "--claude-statusline":
            handle_claude_statusline()
        elif args[0] == "--hook" and len(args) >= 3:
            handle_hook(args[1], args[2])
        else:
            sys.stdout.write("{}\\n")


    if __name__ == "__main__":
        try:
            main()
        except Exception:
            try:
                sys.stdout.write("{}\\n")
            except Exception:
                pass
            sys.exit(0)
    """

    // MARK: - Status Checks

    public func isClaudeBridgeInstalled() -> Bool {
        guard let root = readJSONDict(at: claudeSettingsURL) else { return false }
        if let statusLine = root["statusLine"] as? [String: Any],
           let cmd = statusLine["command"] as? String,
           cmd.contains(Self.agentNotchMarker) {
            return true
        }
        if let hooks = root["hooks"] as? [String: Any] {
            for (_, val) in hooks {
                if let list = val as? [[String: Any]], containsAgentNotchHook(in: list) {
                    return true
                }
            }
        }
        return false
    }

    public func isAntigravityBridgeInstalled() -> Bool {
        guard let root = readJSONDict(at: antigravityHooksURL),
              let group = root[Self.antigravityHookGroupName] as? [String: Any] else {
            return false
        }
        return (group["enabled"] as? Bool) ?? true
    }

    // MARK: - Claude Code Non-Destructive Install / Uninstall

    public func installClaudeBridge() throws {
        let scriptURL = try ensureBridgeScriptInstalled()
        let fm = FileManager.default
        try fm.createDirectory(at: claudeSettingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        createBackupIfMissing(for: claudeSettingsURL)

        var root = readJSONDict(at: claudeSettingsURL) ?? [:]

        // Configure statusLine only if unset or already managed by AgentNotch
        let statusLineCmd = "'\(scriptURL.path)' --claude-statusline"
        if let existing = root["statusLine"] as? [String: Any],
           let existingCmd = existing["command"] as? String,
           !existingCmd.contains(Self.agentNotchMarker) {
            // Preserve user's custom statusLine untouched
        } else {
            root["statusLine"] = [
                "type": "command",
                "command": statusLineCmd
            ]
        }

        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        let events: [(name: String, matcher: String)] = [
            ("SessionStart", "*"),
            ("UserPromptSubmit", "*"),
            ("PreToolUse", "*"),
            ("PostToolUse", "*"),
            ("Notification", "*"),
            ("Stop", "*")
        ]

        for item in events {
            var groups = (hooks[item.name] as? [[String: Any]]) ?? []
            groups = removeAgentNotchEntries(from: groups)
            let hookTimeout = (item.name == "PreToolUse") ? 120 : 5
            let hookEntry: [String: Any] = [
                "matcher": item.matcher,
                "hooks": [
                    [
                        "type": "command",
                        "command": "'\(scriptURL.path)' --hook claude \(item.name)",
                        "timeout": hookTimeout
                    ]
                ]
            ]
            groups.append(hookEntry)
            hooks[item.name] = groups
        }

        root["hooks"] = hooks
        try writeJSONDict(root, to: claudeSettingsURL)
    }

    public func uninstallClaudeBridge() throws {
        guard var root = readJSONDict(at: claudeSettingsURL) else { return }

        if let statusLine = root["statusLine"] as? [String: Any],
           let cmd = statusLine["command"] as? String,
           cmd.contains(Self.agentNotchMarker) {
            root.removeValue(forKey: "statusLine")
        }

        if var hooks = root["hooks"] as? [String: Any] {
            for (event, val) in hooks {
                if let groups = val as? [[String: Any]] {
                    let filtered = removeAgentNotchEntries(from: groups)
                    if filtered.isEmpty {
                        hooks.removeValue(forKey: event)
                    } else {
                        hooks[event] = filtered
                    }
                }
            }
            if hooks.isEmpty {
                root.removeValue(forKey: "hooks")
            } else {
                root["hooks"] = hooks
            }
        }

        try writeJSONDict(root, to: claudeSettingsURL)
    }

    // MARK: - Antigravity Non-Destructive Named Group Install / Uninstall

    public func installAntigravityHooks() throws {
        let scriptURL = try ensureBridgeScriptInstalled()
        let fm = FileManager.default
        try fm.createDirectory(at: antigravityHooksURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        createBackupIfMissing(for: antigravityHooksURL)

        var root = readJSONDict(at: antigravityHooksURL) ?? [:]

        func flatHandler(_ event: String, timeout: Int = 5) -> [[String: Any]] {
            [
                [
                    "type": "command",
                    "command": "'\(scriptURL.path)' --hook antigravity \(event)",
                    "timeout": timeout
                ]
            ]
        }

        func groupedHandler(_ event: String, timeout: Int = 5) -> [[String: Any]] {
            [
                [
                    "matcher": "*",
                    "hooks": flatHandler(event, timeout: timeout)
                ]
            ]
        }

        let group: [String: Any] = [
            "enabled": true,
            "SessionStart": flatHandler("SessionStart"),
            "PreInvocation": flatHandler("PreInvocation"),
            "PostInvocation": flatHandler("PostInvocation"),
            "PreToolUse": groupedHandler("PreToolUse", timeout: 120),
            "PostToolUse": groupedHandler("PostToolUse"),
            "Stop": flatHandler("Stop")
        ]

        root[Self.antigravityHookGroupName] = group
        try writeJSONDict(root, to: antigravityHooksURL)
    }

    public func uninstallAntigravityHooks() throws {
        guard var root = readJSONDict(at: antigravityHooksURL) else { return }
        root.removeValue(forKey: Self.antigravityHookGroupName)
        try writeJSONDict(root, to: antigravityHooksURL)
    }

    // MARK: - Cache Reading

    public func readActivity(for agent: String, now: Date = Date(), completedHoldSeconds: TimeInterval = 30) -> LiveActivity? {
        let url = activityCacheURL(for: agent)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return Self.parseActivityJSON(data: data, now: now, completedHoldSeconds: completedHoldSeconds)
    }

    public static func parseActivityJSON(data: Data, now: Date = Date(), completedHoldSeconds: TimeInterval = 30) -> LiveActivity? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let ts: Date
        if let epoch = json["timestamp"] as? Double {
            ts = Date(timeIntervalSince1970: epoch)
        } else if let epochInt = json["timestamp"] as? Int {
            ts = Date(timeIntervalSince1970: Double(epochInt))
        } else {
            return nil
        }

        let age = now.timeIntervalSince(ts)
        let tool = (json["tool"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTool = (tool?.isEmpty == false) ? tool : nil
        let event = (json["event"] as? String) ?? ""
        let rawPhase = (json["phase"] as? String) ?? ""

        // Determine canonical phase with staleness expiration:
        // - thinking / usingTool stay active up to 300s (supports long reasoning turns)
        // - completed (green checkmark) stays highlighted for `completedHoldSeconds` then settles cleanly to idle
        let questionRaw = (json["question"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanQuestion = (questionRaw?.isEmpty == false) ? questionRaw : nil
        let questionCount = (json["questionCount"] as? Int) ?? (json["questionCount"] as? Double).map(Int.init)

        let inferredPhase: ActivityPhase
        if rawPhase == "waitingApproval" {
            inferredPhase = (age >= -5 && age <= 120) ? .waitingApproval : .idle
        } else if rawPhase == "askingQuestion" {
            inferredPhase = (age >= -5 && age <= 1800) ? .askingQuestion : .idle
        } else if rawPhase == "usingTool" || event == "PreToolUse" {
            inferredPhase = (age >= -5 && age <= 300) ? .usingTool : .idle
        } else if rawPhase == "thinking" || event == "PreInvocation" || event == "PostToolUse" || event == "PostInvocation" || event == "UserPromptSubmit" {
            inferredPhase = (age >= -5 && age <= 300) ? .thinking : .idle
        } else if rawPhase == "completed" || event == "Stop" {
            inferredPhase = (age >= -5 && age <= max(5, completedHoldSeconds)) ? .completed : .idle
        } else {
            inferredPhase = .idle
        }

        let isRunning = (inferredPhase == .thinking || inferredPhase == .usingTool || inferredPhase == .waitingApproval)
        let turnTokens = (json["turnTokens"] as? Int) ?? (json["turnTokens"] as? Double).map(Int.init)
        let turnInput = (json["turnInputTokens"] as? Int) ?? (json["turnInputTokens"] as? Double).map(Int.init)
        let turnOutput = (json["turnOutputTokens"] as? Int) ?? (json["turnOutputTokens"] as? Double).map(Int.init)
        let turnCache = (json["turnCacheReadTokens"] as? Int) ?? (json["turnCacheReadTokens"] as? Double).map(Int.init)
        let turnDuration = (json["turnDurationSeconds"] as? Int) ?? (json["turnDurationSeconds"] as? Double).map(Int.init)

        let label: String
        switch inferredPhase {
        case .waitingApproval:
            if let cleanTool {
                label = "Onay bekliyor · \(cleanTool)"
            } else {
                label = "Onay bekliyor"
            }
        case .askingQuestion:
            if let cleanQuestion {
                label = "Soru soruyor · \(cleanQuestion)"
            } else {
                label = "Soru soruyor"
            }
        case .thinking:
            label = "Düşünüyor..."
        case .usingTool:
            if let cleanTool {
                label = "Çalışıyor · \(cleanTool)"
            } else {
                label = "Düşünüyor..."
            }
        case .completed:
            if let cleanQuestion {
                label = "Soru soruyor · \(cleanQuestion)"
            } else {
                var parts: [String] = []
                if let turnTokens, turnTokens > 0 {
                    parts.append(TurkishFormatters.formatTokenCount(turnTokens))
                }
                if let turnDuration, turnDuration > 0 {
                    parts.append("\(turnDuration)s")
                }
                label = parts.isEmpty ? "Tamamlandı" : parts.joined(separator: " · ")
            }
        case .idle:
            if let turnTokens, turnTokens > 0 {
                label = "\(TurkishFormatters.formatTokenCount(turnTokens)) (\(TurkishFormatters.formatRelativeUpdate(from: ts, now: now)))"
            } else {
                label = "Hazır (\(TurkishFormatters.formatRelativeUpdate(from: ts, now: now)))"
            }
        }

        return LiveActivity(
            phase: inferredPhase,
            isRunning: isRunning,
            label: label,
            toolName: cleanTool,
            questionText: (inferredPhase == .askingQuestion || inferredPhase == .completed) ? cleanQuestion : nil,
            questionCount: (inferredPhase == .askingQuestion) ? questionCount : nil,
            lastTurnTokens: turnTokens,
            lastTurnInputTokens: turnInput,
            lastTurnOutputTokens: turnOutput,
            lastTurnCacheReadTokens: turnCache,
            lastTurnDurationSeconds: turnDuration,
            updatedAt: ts
        )
    }

    public func readSessions(now: Date = Date(), completedHoldSeconds: TimeInterval = 30) -> [AgentSessionInfo] {
        guard let data = try? Data(contentsOf: sessionsCacheURL) else { return [] }
        return Self.parseSessionsJSON(data: data, now: now, completedHoldSeconds: completedHoldSeconds)
    }

    public static func parseSessionsJSON(
        data: Data,
        now: Date = Date(),
        completedHoldSeconds: TimeInterval = 30
    ) -> [AgentSessionInfo] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }

        var sessions: [AgentSessionInfo] = []
        for (key, val) in root {
            guard let obj = val as? [String: Any] else { continue }
            let updatedEpoch = (obj["updatedAt"] as? Double) ?? (obj["updatedAt"] as? Int).map(Double.init)
            guard let updatedEpoch else { continue }
            let updatedAt = Date(timeIntervalSince1970: updatedEpoch)
            let age = now.timeIntervalSince(updatedAt)
            if age > 14400 || age < -60 { continue }

            let rawAgent = ((obj["agent"] as? String) ?? "antigravity").lowercased()
            let agent: AgentKind
            switch rawAgent {
            case "claude": agent = .claude
            case "codex": agent = .codex
            default: agent = .gemini
            }

            let rawPhase = (obj["phase"] as? String) ?? "idle"
            let phase: ActivityPhase
            switch rawPhase {
            case "waitingApproval":
                phase = age <= 120 ? .waitingApproval : .idle
            case "askingQuestion":
                phase = age <= 1800 ? .askingQuestion : .idle
            case "usingTool":
                phase = age <= 300 ? .usingTool : .idle
            case "thinking":
                phase = age <= 300 ? .thinking : .idle
            case "completed":
                phase = age <= max(5, completedHoldSeconds) ? .completed : .idle
            default:
                phase = .idle
            }

            let id = (obj["id"] as? String) ?? key
            let sessionId = (obj["sessionId"] as? String) ?? key
            let projectName = (obj["projectName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "~"
            let cwd = obj["cwd"] as? String
            let model = (obj["model"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let toolName = (phase == .usingTool || phase == .waitingApproval)
                ? (obj["toolName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                : nil
            let questionText = (phase == .askingQuestion || phase == .completed)
                ? (obj["question"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                : nil
            let turnStartedEpoch = (obj["turnStartedAt"] as? Double) ?? (obj["turnStartedAt"] as? Int).map(Double.init)
            let turnStartedAt = (phase == .thinking || phase == .usingTool || phase == .waitingApproval)
                ? turnStartedEpoch.map { Date(timeIntervalSince1970: $0) }
                : nil
            let lastTokens = (obj["lastTurnTokens"] as? Int) ?? (obj["lastTurnTokens"] as? Double).map(Int.init)
            let lastDuration = (obj["lastTurnDurationSeconds"] as? Int) ?? (obj["lastTurnDurationSeconds"] as? Double).map(Int.init)

            sessions.append(AgentSessionInfo(
                id: id,
                agent: agent,
                sessionId: sessionId,
                projectName: projectName,
                cwd: cwd,
                model: model,
                phase: phase,
                toolName: toolName,
                questionText: questionText,
                turnStartedAt: turnStartedAt,
                lastTurnTokens: lastTokens,
                lastTurnDurationSeconds: lastDuration,
                updatedAt: updatedAt
            ))
        }

        func priority(_ p: ActivityPhase) -> Int {
            switch p {
            case .waitingApproval: return 5
            case .askingQuestion: return 4
            case .usingTool: return 3
            case .thinking: return 2
            case .completed: return 1
            case .idle: return 0
            }
        }

        return sessions.sorted { lhs, rhs in
            let lp = priority(lhs.phase)
            let rp = priority(rhs.phase)
            if lp != rp { return lp > rp }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    public func latestCacheModificationDate() -> Date? {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        return items.compactMap {
            try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }.max()
    }

    // MARK: - JSON Helpers

    private func containsAgentNotchHook(in groups: [[String: Any]]) -> Bool {
        for group in groups {
            if let cmd = group["command"] as? String, cmd.contains(Self.agentNotchMarker) {
                return true
            }
            if let nested = group["hooks"] as? [[String: Any]] {
                for h in nested {
                    if let cmd = h["command"] as? String, cmd.contains(Self.agentNotchMarker) {
                        return true
                    }
                }
            }
        }
        return false
    }

    private func removeAgentNotchEntries(from groups: [[String: Any]]) -> [[String: Any]] {
        var result: [[String: Any]] = []
        for var group in groups {
            if let cmd = group["command"] as? String, cmd.contains(Self.agentNotchMarker) {
                continue
            }
            if let nested = group["hooks"] as? [[String: Any]] {
                let kept = nested.filter { item in
                    guard let cmd = item["command"] as? String else { return true }
                    return !cmd.contains(Self.agentNotchMarker)
                }
                if kept.isEmpty {
                    continue
                }
                group["hooks"] = kept
            }
            result.append(group)
        }
        return result
    }

    private func createBackupIfMissing(for url: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return }
        let backupURL = url.appendingPathExtension("agentnotch.bak")
        if !fm.fileExists(atPath: backupURL.path) {
            try? fm.copyItem(at: url, to: backupURL)
        }
    }

    private func readJSONDict(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }

    private func writeJSONDict(_ dict: [String: Any], to url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
    }
}
