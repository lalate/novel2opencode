#!/usr/bin/env python3
"""
OpenCode MoA Dispatch — 複数の無料OpenCodeモデルに同一プロンプトを並列送信する。
Hermes Fake MoA の multi-chat.py と互換の panels.json 形式を使用し、
`hermes chat -q` の代わりに `opencode run --format json` で実行する。

Usage:
  python3 moa-dispatch.py --panel free --prompt "review this text"
  python3 moa-dispatch.py --panel free --file prompt.txt
  python3 moa-dispatch.py --panel free < prompt.txt
"""

import argparse
import json
import os
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from datetime import datetime
from pathlib import Path

TIMEOUT = 300  # 1プロセスあたり最大秒数


def load_panel(name: str, cwd: str | None = None) -> list[dict]:
    panels_file = Path(cwd or ".") / "panels.json"
    if not panels_file.exists():
        print(f"❌ {panels_file} が見つかりません", file=sys.stderr)
        sys.exit(1)
    data = json.loads(panels_file.read_text())
    panels = data.get("panels", {})
    if name not in panels:
        avail = ", ".join(panels.keys()) if panels else "(なし)"
        print(f"❌ パネル '{name}' は存在しません。利用可能: {avail}", file=sys.stderr)
        sys.exit(1)
    return panels[name]


def run_model(model_id: str, prompt: str, idx: int) -> dict:
    """opencode run -m MODEL --format json を呼び出し、結果を返す。"""
    label = f"[{idx}] {model_id}"
    print(f"🚀 {label} 送信中...", file=sys.stderr)

    cmd = [
        "opencode", "run",
        "-m", model_id,
        "--format", "json",
        "--dangerously-skip-permissions",
    ]

    start = time.time()
    try:
        r = subprocess.run(
            cmd,
            input=prompt,
            capture_output=True,
            text=True,
            timeout=TIMEOUT,
        )
        elapsed = time.time() - start
        stdout = r.stdout.strip()

        # JSON Lines から text フィールドを抽出
        responses = []
        session_id = ""
        for line in stdout.splitlines():
            if not line.strip():
                continue
            try:
                obj = json.loads(line)
                if obj.get("type") == "text":
                    text = obj.get("part", {}).get("text", "")
                    if text:
                        responses.append(text)
                if obj.get("part", {}).get("sessionID"):
                    session_id = obj["part"]["sessionID"]
            except json.JSONDecodeError:
                pass

        output = "\n".join(responses)
        status = "✅" if r.returncode == 0 else "❌"
        print(f"{status} {label} ({elapsed:.0f}s)", file=sys.stderr)

        return {
            "model": model_id,
            "exit_code": r.returncode,
            "elapsed": round(elapsed, 1),
            "output": output,
            "error": r.stderr.strip() if r.returncode != 0 else "",
            "session_id": session_id,
        }

    except subprocess.TimeoutExpired:
        elapsed = time.time() - start
        print(f"⏰ {label} タイムアウト ({TIMEOUT}s)", file=sys.stderr)
        return {
            "model": model_id,
            "exit_code": -1,
            "elapsed": round(elapsed, 1),
            "output": "[TIMEOUT]",
            "error": f"Timeout after {TIMEOUT}s",
        }
    except Exception as e:
        elapsed = time.time() - start
        print(f"❌ {label} 例外: {e}", file=sys.stderr)
        return {
            "model": model_id,
            "exit_code": -2,
            "elapsed": round(elapsed, 1),
            "output": f"[ERROR: {e}]",
            "error": str(e),
        }


def run_parallel(panel: list[dict], prompt: str) -> list[dict]:
    """全モデルを並列起動。"""
    results = []
    with ThreadPoolExecutor(max_workers=len(panel)) as executor:
        futures = {
            executor.submit(run_model, m["id"], prompt, i + 1): m
            for i, m in enumerate(panel)
        }
        for future in as_completed(futures):
            results.append(future.result())

    # パネル順に並べ替え
    order = {m["id"]: i for i, m in enumerate(panel)}
    results.sort(key=lambda r: order.get(r["model"], 99))
    return results


def save_results(results: list[dict], panel_name: str, prompt: str):
    """結果を results/ に保存。"""
    results_dir = Path("results")
    results_dir.mkdir(exist_ok=True)
    ts = datetime.now().strftime("%Y%m%d_%H%M%S")
    base = results_dir / f"{panel_name}_{ts}"

    # 個別ファイル
    for r in results:
        safe_name = r["model"].replace("/", "_")
        fname = f"{base}_{safe_name}.txt"
        content = f"Model: {r['model']}\n"
        content += f"Exit: {r['exit_code']}  Time: {r['elapsed']}s\n"
        content += f"Session: {r['session_id']}\n{'='*60}\n\n"
        content += r["output"]
        if r["error"]:
            content += f"\n\n{'='*60}\nSTDERR:\n{r['error']}"
        Path(fname).write_text(content)

    # サマリー Markdown
    summary = f"# MoA Results — `{panel_name}`\n\n"
    summary += f"**Time**: {ts}  \n"
    summary += f"**Models**: {len(results)}  \n"
    summary += f"**Prompt** ({len(prompt)} chars):\n"
    summary += f"> {prompt[:300]}{'...' if len(prompt)>300 else ''}\n\n"

    summary += "## Status\n\n"
    summary += "| # | Model | Status | Time |\n"
    summary += "|---|-------|--------|------|\n"
    for i, r in enumerate(results, 1):
        s = "✅" if r["exit_code"] == 0 else "❌"
        summary += f"| {i} | `{r['model']}` | {s} | {r['elapsed']}s |\n"
    summary += "\n"

    ok_results = [r for r in results if r["exit_code"] == 0]
    if len(ok_results) >= 2:
        summary += "## Comparison\n\n"
        summary += "| Model | Preview |\n"
        summary += "|-------|--------|\n"
        for r in ok_results:
            preview = r["output"][:120].replace("\n", " ").replace("|", "\\|")
            summary += f"| `{r['model']}` | {preview}... |\n"
        summary += "\n"

    summary += "## Responses\n\n"
    for r in results:
        s = "✅" if r["exit_code"] == 0 else "❌"
        summary += f"### {s} {r['model']} ({r['elapsed']}s)\n\n"
        if r["exit_code"] == 0:
            summary += f"{r['output']}\n\n"
        else:
            summary += f"```\n{r['output']}\n```\n"
            if r["error"]:
                summary += f"**Error**: `{r['error'][:200]}`\n"
        summary += "\n---\n\n"

    Path(f"{base}_summary.md").write_text(summary)
    return base


def main():
    parser = argparse.ArgumentParser(description="OpenCode MoA Dispatch — 並列マルチモデル実行")
    parser.add_argument("--panel", "-p", default="free", help="パネル名 (default: free)")
    parser.add_argument("--prompt", "-q", help="プロンプト文字列")
    parser.add_argument("--file", "-f", help="プロンプトファイル")
    args = parser.parse_args()

    # プロンプト取得
    if args.file:
        prompt = Path(args.file).read_text().strip()
    elif args.prompt:
        prompt = args.prompt
    elif not sys.stdin.isatty():
        prompt = sys.stdin.read().strip()
    else:
        print("❌ --prompt / --file / 標準入力のいずれかでプロンプトを指定", file=sys.stderr)
        sys.exit(1)

    if not prompt:
        print("❌ プロンプトが空です", file=sys.stderr)
        sys.exit(1)

    panel = load_panel(args.panel)

    print(f"\n📡 MoA: {args.panel} ({len(panel)}モデル)", file=sys.stderr)
    for m in panel:
        print(f"   `{m['id']}`", file=sys.stderr)
    print(file=sys.stderr)

    results = run_parallel(panel, prompt)
    base = save_results(results, args.panel, prompt)

    print(f"\n{'='*60}")
    print(f"MoA Results — {args.panel}")
    print(f"Saved: {base}_*")
    print(f"{'='*60}\n")
    for r in results:
        s = "✅" if r["exit_code"] == 0 else "❌"
        print(f"{s} `{r['model']}` ({r['elapsed']}s)")
        if r["output"] and r["output"] not in ("[TIMEOUT]", "") and not r["output"].startswith("[ERROR"):
            preview = r["output"][:200]
            print(f"   {preview}{'...' if len(r['output'])>200 else ''}")
        elif r["error"]:
            print(f"   ❌ {r['error'][:150]}")
        print()


if __name__ == "__main__":
    main()
