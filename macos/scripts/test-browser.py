#!/usr/bin/env python3
"""Run the app's native capture / full E2E against an isolated local article."""
import argparse
import http.server
import os
import pathlib
import plistlib
import subprocess
import tempfile
import threading

ARTICLE = """<!doctype html><html lang="zh"><meta charset="utf-8">
<title>Example · 山雀项目周报</title>
<style>body{max-width:680px;margin:8vh auto;padding:24px;font:20px/1.7 system-ui;color:#16243e}
h1{font-size:32px}a{color:#185da9}aside{margin-top:32px;padding:20px;background:#edf6fc}</style>
<article><h1>山雀项目周报</h1>
<p>本次原型评审的唯一验收编号是 7319。林夏负责复验，周四前完成评审。</p>
<h2>试运行计划</h2><p>试运行预算 4620 元。下周一由夏然向设计团队同步交付进度。</p>
<p><a href="/minutes">查看评审记录</a></p></article>
<aside>验证文件交付 · 只在此页本地读取<br><input type="file" multiple id="files">
<pre id="received" style="white-space:pre-wrap;font-size:14px"></pre></aside>
<script>document.getElementById('files').onchange=async event=>{
const lines=await Promise.all([...event.target.files].map(async file=>
file.name+' ('+file.size+' bytes) '+new TextDecoder().decode(await file.slice(0,144).arrayBuffer(),{stream:true})));
document.getElementById('received').innerText=lines.join('\\n');};</script></html>""".encode()


class Article(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        if self.path == "/login":
            self.send_response(403)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.end_headers()
            self.wfile.write(b"<html><body>Login required</body></html>")
            return
        if self.path not in ("/article", "/minutes"):
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(ARTICLE)))
        self.end_headers()
        self.wfile.write(ARTICLE)
        self.server.loaded.set()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=pathlib.Path)
    parser.add_argument("browser", type=pathlib.Path, nargs="?", help="Google Chrome for Testing.app or Chromium.app")
    parser.add_argument("--full", action="store_true")
    parser.add_argument("--live-markdown", choices=["codex", "claude", "gemini"],
                        help="Send the synthetic article to this CLI in background. No browser window.")
    args = parser.parse_args()
    if args.live_markdown:
        if args.full or args.browser:
            parser.error("The live article check runs independently")
        run = pathlib.Path(tempfile.mkdtemp(prefix="molis-drop-article-"))
        print("artifacts=" + str(run), flush=True)
        with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Article) as httpd:
            httpd.loaded = threading.Event()
            threading.Thread(target=httpd.serve_forever, daemon=True).start()
            env = dict(os.environ, MOLIS_DROP_ROOT=str(run / "workspace"),
                       MOLIS_DROP_TEST_PAGE=f"http://127.0.0.1:{httpd.server_port}/article",
                       TMPDIR=str(run) + "/")
            try:
                subprocess.run([str(args.executable.resolve()), "--e2e", "--background", "--live-runtime",
                                args.live_markdown, "--actions", "web"], cwd=run, env=env, check=True, timeout=650)
            finally:
                httpd.shutdown()
        return
    if not args.browser:
        parser.error("Supply an isolated testing browser bundle")
    contents = args.browser.resolve() / "Contents"
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    if info["CFBundleIdentifier"].lower() not in ("com.google.chrome.for.testing", "org.chromium.chromium"):
        parser.error("Supply a dedicated test browser bundle")
    browser = contents / "MacOS" / info["CFBundleExecutable"]
    run = pathlib.Path(tempfile.mkdtemp(prefix="molis-drop-browser-"))
    print("artifacts=" + str(run), flush=True)
    env = os.environ.copy()
    for name in ("CODEX_HOME", "GEMINI_CONFIG_DIR", "CLAUDE_CONFIG_DIR", "MOLIS_DROP_ROOT"):
        folder = run / name
        folder.mkdir(mode=0o700)
        env[name] = str(folder)
    (run / "tmp").mkdir(mode=0o700)
    env["TMPDIR"] = str(run / "tmp") + "/"
    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Article) as httpd, \
            tempfile.TemporaryDirectory(dir=run, prefix="browser-") as profile:
        httpd.loaded = threading.Event()
        threading.Thread(target=httpd.serve_forever, daemon=True).start()
        page = f"http://127.0.0.1:{httpd.server_port}/article"
        chrome = subprocess.Popen([str(browser), "--user-data-dir=" + profile, "--no-first-run",
                                   "--no-default-browser-check", "--disable-sync", "--disable-background-networking",
                                   "--force-renderer-accessibility", "--renderer-process-limit=2", "--window-size=940,720", page],
                                  stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            if not httpd.loaded.wait(50) or chrome.poll() is not None:
                raise SystemExit("Test browser did not open the local article")
            env.update(MOLIS_DROP_CAPTURE_PID=str(chrome.pid), MOLIS_DROP_TEST_PAGE=page)
            # Wait for the AX tree and initial frame, then pin this specific process.
            threading.Event().wait(1.5)
            mode = "--e2e" if args.full else "--capture"
            process = subprocess.run([str(args.executable.resolve()), mode], cwd=run, env=env, timeout=260)
            if process.returncode:
                raise SystemExit(process.returncode)
            if not args.full:
                inbox = run / "MOLIS_DROP_ROOT" / "Inbox"
                bodies = list(inbox.glob("*/page.md"))
                if len(bodies) != 1 or "7319" not in bodies[0].read_text():
                    raise SystemExit("Article not delivered")
                folder = bodies[0].parent
                if (folder / "url.txt").read_text().strip() != page:
                    raise SystemExit("Incorrect article URL")
                if not (folder / "snapshot.png").read_bytes().startswith(b"\x89PNG\r\n\x1a\n"):
                    raise SystemExit("No screenshot")
                print("capture: article, URL and PNG verified")
        finally:
            if chrome.poll() is None:
                chrome.terminate()
                try:
                    chrome.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    chrome.kill()
                    chrome.wait()
            httpd.shutdown()


if __name__ == "__main__":
    main()
