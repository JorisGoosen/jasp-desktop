#!/usr/bin/env python3
"""CDP smoke test for the accessibility hardening of the JASP results page.

Standalone script (NOT wired into ctest): it attaches to an already-running
JASP over the Chrome DevTools Protocol and asserts four properties of the
rendered results document:

  1. every <th aria-label="..."> also has non-empty textContent (header text
     lives inside the cell again; the allowlist via --allow-empty-label is for
     labels that are legitimately decorative),
  2. zero duplicate id values in the document (per-table header-/cell- ids are
     namespaced; error-path DOM clones are stripped),
  3. no [aria-label] contains raw HTML entities ("&minus;1.200") or "<" tags
     (labels are derived from rendered text, not formatted HTML),
  4. at least one table[role="table"] exists and ArrowDown moves the focus
     between the narratable blocks of the a11y engine.

Usage
-----
1. Launch JASP headless with the WebEngine debugging port and a fixture that
   has rendered analyses (a Descriptives run with several tables is a good
   stress test for the id/label checks):

       ./build/Desktop/JASP -platform offscreen \
           --webEngineArgs --remote-debugging-port=9223 \
           /path/to/fixture.jasp

   (note: --remote-debugging-port must be passed after --webEngineArgs, see
   parsedarguments.cpp; any .jasp with results works as fixture)

2. Run this script against it:

       python3 Tests/cdp_results_smoke.py [--host 127.0.0.1] [--port 9223]
                                          [--url-substring index-jasp]
                                          [--wait 60]
                                          [--allow-empty-label LABEL] ...

Dependencies: Python 3 stdlib plus one of `websocket-client` (preferred) or
`websockets` for the CDP websocket transport.

Exit codes: 0 = all checks passed, 1 = one or more checks failed,
2 = could not connect to the debugging endpoint (also what argparse exits
with on a bad command line), 3 = missing websocket dependency.
"""

import argparse
import json
import os
import re
import sys
import time
import urllib.request
from collections import Counter

ENTITY_RE = re.compile(r"&[a-zA-Z]+;")


class CdpWebsocketClient:
    """CDP transport over `websocket-client` (sync)."""

    def __init__(self, url):
        import websocket  # websocket-client

        self._timeout_exception = websocket.WebSocketTimeoutException
        self._ws = websocket.create_connection(url, timeout=10)
        self._ws.settimeout(1.0)  # recv loop granularity
        self._next_id = 0

    def evaluate(self, expression, timeout=20):
        self._next_id += 1
        request_id = self._next_id
        message = json.dumps({
            "id": request_id,
            "method": "Runtime.evaluate",
            "params": {"expression": expression, "returnByValue": True},
        })
        self._ws.send(message)

        deadline = time.time() + timeout
        while time.time() < deadline:
            try:
                raw = self._ws.recv()
            except (self._timeout_exception, TimeoutError, OSError):
                continue  # keep polling; the page emits events between replies
            data = json.loads(raw)
            if data.get("id") != request_id:
                continue  # ignore Runtime.* events
            if "error" in data:
                raise RuntimeError("CDP error: %s" % data["error"])
            result = data.get("result", {}).get("result", {})
            if result.get("subtype") == "error":
                raise RuntimeError("Page exception: %s" % result.get("description"))
            return result.get("value")
        raise TimeoutError("no response to Runtime.evaluate #%d" % request_id)

    def close(self):
        try:
            self._ws.close()
        except Exception:
            pass


class CdpWebsocketsClient:
    """CDP transport over the asyncio `websockets` package."""

    def __init__(self, url):
        import asyncio
        import websockets

        self._asyncio = asyncio
        self._loop = asyncio.new_event_loop()
        self._conn = self._loop.run_until_complete(
            websockets.connect(url, open_timeout=10))
        self._next_id = 0

    def evaluate(self, expression, timeout=20):
        asyncio = self._asyncio
        conn = self._conn

        async def run():
            self._next_id += 1
            request_id = self._next_id
            message = json.dumps({
                "id": request_id,
                "method": "Runtime.evaluate",
                "params": {"expression": expression, "returnByValue": True},
            })
            await conn.send(message)

            deadline = self._loop.time() + timeout
            while True:
                remaining = deadline - self._loop.time()
                if remaining <= 0:
                    raise TimeoutError(
                        "no response to Runtime.evaluate #%d" % request_id)
                raw = await asyncio.wait_for(conn.recv(), timeout=remaining)
                data = json.loads(raw)
                if data.get("id") != request_id:
                    continue  # ignore Runtime.* events
                if "error" in data:
                    raise RuntimeError("CDP error: %s" % data["error"])
                result = data.get("result", {}).get("result", {})
                if result.get("subtype") == "error":
                    raise RuntimeError(
                        "Page exception: %s" % result.get("description"))
                return result.get("value")

        return self._loop.run_until_complete(run())

    def close(self):
        try:
            self._loop.run_until_complete(self._conn.close())
        except Exception:
            pass
        finally:
            self._loop.close()


def open_cdp(url):
    """Return a CDP client, or None when no websocket package is available."""
    try:
        import websocket  # noqa: F401  (websocket-client)
        return CdpWebsocketClient(url)
    except ImportError:
        pass
    try:
        import websockets  # noqa: F401
        return CdpWebsocketsClient(url)
    except ImportError:
        return None


def find_results_target(host, port, url_substring, wait_seconds):
    """Poll /json until a target whose url contains url_substring shows up."""
    listing_url = "http://%s:%d/json" % (host, port)
    deadline = time.time() + wait_seconds
    last_error = None
    while time.time() < deadline:
        try:
            with urllib.request.urlopen(listing_url, timeout=5) as response:
                targets = json.loads(response.read().decode("utf-8"))
            for target in targets:
                if url_substring in target.get("url", ""):
                    return target
            last_error = "no target with url containing '%s' (have %d targets)" % (
                url_substring, len(targets))
        except Exception as exc:  # endpoint not up yet
            last_error = str(exc)
        time.sleep(1.0)
    raise ConnectionError(last_error or "debugging endpoint never answered")


EXPR_HEADER_LABELS = """
(() => Array.from(document.querySelectorAll("th[aria-label]")).map(th => ({
    label: th.getAttribute("aria-label"),
    text: th.textContent.trim()
})))()
"""

EXPR_ALL_IDS = """
(() => Array.from(document.querySelectorAll("[id]")).map(el => el.id))()
"""

EXPR_ALL_ARIA_LABELS = """
(() => Array.from(document.querySelectorAll("[aria-label]")).map(el => ({
    tag: el.tagName,
    label: el.getAttribute("aria-label")
})))()
"""

EXPR_BLOCK_NAVIGATION = """
(() => {
    const describe = el => el && el !== document
        ? el.tagName + "|" + (el.className || "") + "|" + (el.getAttribute("aria-label") || "")
        : null;
    const before = describe(document.activeElement);
    document.dispatchEvent(new KeyboardEvent("keydown", {key: "ArrowDown", bubbles: true, cancelable: true}));
    const first = describe(document.activeElement);
    document.dispatchEvent(new KeyboardEvent("keydown", {key: "ArrowDown", bubbles: true, cancelable: true}));
    const second = describe(document.activeElement);
    return {
        tables: document.querySelectorAll('table[role="table"]').length,
        before: before, first: first, second: second
    };
})()
"""


def check_header_labels(page, allow_empty_labels, failures):
    headers = page.evaluate(EXPR_HEADER_LABELS) or []
    empty = [h["label"] for h in headers if not h["text"]]
    offenders = [label for label in empty if label not in allow_empty_labels]
    print("check 1: %d <th aria-label> elements, %d with empty textContent"
          % (len(headers), len(empty)))
    if offenders:
        failures.append("th elements with empty textContent: %s" % offenders)
    else:
        print("check 1: PASS")


def check_duplicate_ids(page, failures):
    ids = page.evaluate(EXPR_ALL_IDS) or []
    duplicates = sorted(identifier for identifier, count in Counter(ids).items() if count > 1)
    print("check 2: %d id-carrying elements, %d duplicated id values"
          % (len(ids), len(duplicates)))
    if duplicates:
        failures.append("duplicate ids: %s" % duplicates)
    else:
        print("check 2: PASS")


def check_label_hygiene(page, failures):
    labels = page.evaluate(EXPR_ALL_ARIA_LABELS) or []
    offenders = [
        {"tag": entry["tag"], "label": entry["label"]}
        for entry in labels
        if ENTITY_RE.search(entry["label"] or "") or "<" in (entry["label"] or "")
    ]
    print("check 3: %d [aria-label] elements, %d with entities or tags"
          % (len(labels), len(offenders)))
    if offenders:
        failures.append("aria-labels containing entities/tags: %s" % offenders[:20])
    else:
        print("check 3: PASS")


def check_block_navigation(page, failures):
    state = page.evaluate(EXPR_BLOCK_NAVIGATION) or {}
    tables = state.get("tables", 0)
    print("check 4: %d table[role=table] elements; focus %r -> %r -> %r"
          % (tables, state.get("before"), state.get("first"), state.get("second")))
    problems = []
    if tables < 1:
        problems.append("no table[role=table] found (is the fixture loaded?)")
    if not state.get("first"):
        problems.append("first ArrowDown did not move focus into a block")
    elif state.get("first") == state.get("before"):
        problems.append("first ArrowDown did not move focus at all")
    if state.get("second") in (None, state.get("first")):
        problems.append("second ArrowDown did not move to another block")
    if problems:
        failures.extend(problems)
    else:
        print("check 4: PASS")


# ---------------------------------------------------------------------------
# Synthetic plot mode: no R, no analyses - inject a results JSON through the
# real window.analysisChanged entry point and assert plots render.
# ---------------------------------------------------------------------------

def _tiny_png():
    """An 8x8 blue RGB PNG, built by hand so the test needs no assets."""
    import struct, zlib
    def chunk(typ, data):
        return (struct.pack(">I", len(data)) + typ + data
                + struct.pack(">I", zlib.crc32(typ + data) & 0xffffffff))
    ihdr = struct.pack(">IIBBBBB", 8, 8, 8, 2, 0, 0, 0)
    raw = b"".join(b"\x00" + bytes([30, 60, 200]) * 8 for _ in range(8))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr)
            + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


def _image_entry(name, title, error_type):
    return {
        "name": name, "title": title, "status": "complete", "revision": 0,
        "data": "resources/0/%s.png" % name, "width": 320, "height": 240,
        "editStatus": error_type, "editable": error_type == "success",
        "interactive": False, "interactiveJsonData": "",
        "interactiveConvertError": "", "aspectRatio": 0.0, "convertible": True,
        "export": None, "reasonNotEditable": "unknown reason",
    }


def _synthetic_analysis_json():
    """Results shape captured from a real RPC analysis run (the SPA is picky
    about the exact collection/entry structure) with the plot entries rewritten
    to the synthetic pngs and one entry flipped to fatalError."""
    fixture_path = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                                "Tests", "TestLibrary", "cdp", "synthetic-plot-results.json")
    results = json.load(open(fixture_path))
    return {
        "id": 424242, "name": "SyntheticPlotSmoke", "title": "Synthetic Plot Smoke",
        "titleDef": "Synthetic Plot Smoke", "filterId": 1, "dataSetId": -1,
        "dataSet": "", "dataSpec": "", "filter": "", "filterTitle": "",
        "rfile": "", "isReport": False, "hasReport": False, "progress": 1,
        "options": {"": ""}, "status": "complete",
        "results": results,
    }


def run_synthetic_plot(args, failures):
    """Launch JASP, drop a png in the session temp, inject the analysis, assert."""
    import subprocess, shlex, tempfile, glob

    repo = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    jasp_bin = args.jasp_bin or os.path.join(repo, "build", "Desktop", "JASP")
    if not os.path.isfile(jasp_bin):
        failures.append("jasp binary not found: %s" % jasp_bin)
        return

    log_path = os.path.join(tempfile.gettempdir(), "jasp-synthetic-plot-smoke.log")
    if os.path.exists(log_path):
        os.remove(log_path)
    env = dict(os.environ, QTWEBENGINE_CHROMIUM_FLAGS="--remote-debugging-port=%d" % args.port)
    proc = subprocess.Popen([jasp_bin, "-platform", "offscreen"], stdout=open(log_path, "ab"),
                            stderr=subprocess.STDOUT, start_new_session=True, env=env)
    try:
        target = find_results_target(args.host, args.port, args.url_substring, args.wait)
        ws_url = target.get("webSocketDebuggerUrl")
        page = open_cdp(ws_url)
        if page is None:
            failures.append("websocket package missing for the CDP transport")
            return

        try:
            # session dir shows up in the log once the workspace is created
            session_dir = None
            deadline = time.time() + 60
            while time.time() < deadline and session_dir is None:
                m = re.search(r"Creating session dir at (\S+)", open(log_path).read())
                if m:
                    session_dir = m.group(1).rstrip("/")
                else:
                    time.sleep(1.0)
            if not session_dir:
                failures.append("could not discover the session dir from the JASP log")
                return
            os.makedirs(os.path.join(session_dir, "resources", "0"), exist_ok=True)
            with open(os.path.join(session_dir, "resources", "0", "synthetic_static.png"), "wb") as f:
                f.write(_tiny_png())
            with open(os.path.join(session_dir, "resources", "0", "synthetic_fatal.png"), "wb") as f:
                f.write(_tiny_png())
            with open(os.path.join(session_dir, "resources", "0", "synthetic_oldstamp.png"), "wb") as f:
                f.write(_tiny_png())

            payload = json.dumps(_synthetic_analysis_json()).replace("\\", "\\").replace("'", "\\'")
            page.evaluate("window.__errs = []; var __oe = console.error; console.error = function(){ var e = arguments[1]; window.__errs.push((e && e.stack) ? e.stack : Array.prototype.join.call(arguments, ' ')); __oe.apply(console, arguments); };")
            inject_result = page.evaluate(
                "(function(){ try { window.analysisChanged(JSON.parse('%s')); "
                "return 'ok'; } catch(e) { return 'ERR ' + e.message; } })();" % payload)
            stack = page.evaluate(
                "(function(){ var v = analysesGlobal.analyses[0]; "
                "try { v.render(); return 'render ok'; } catch(e) { return (e && e.stack ? e.stack : String(e)).slice(0, 600); } })();")
            print("render stack:", stack)
            print("console errors:", page.evaluate("JSON.stringify(window.__errs)"))
            print("inject:", inject_result)
            print("page state:", page.evaluate("""(() => {
                var v = analysesGlobal.analyses[0];
                var m = v && v.model;
                return {
                    count: analysesGlobal.analyses.length,
                    modelKeys: m ? Object.keys(m.attributes) : 'no model',
                    resultsType: m ? typeof m.get('results') : '-',
                    resultsKeys: m && m.get('results') ? Object.keys(m.get('results')) : '-',
                    status: m ? m.get('status') : '-',
                    synthAnywhere: document.body.innerHTML.indexOf('Synthetic') >= 0,
                    analysisEls: document.querySelectorAll('.jasp-analysis').length
                };
            })()"""))

            # static plots are CSS background-image divs; the plot:// resource only
            # appears in the resource timing once it actually loaded
            page.evaluate("window.__plotLoaded = ''; const __i = new Image(); "
                          "__i.onload = () => { window.__plotLoaded = 'loaded'; }; "
                          "__i.onerror = () => { window.__plotLoaded = 'error'; }; "
                          "__i.src = 'plot://resources/0/synthetic_static.png?rev=0';")
            # and the entry shaped exactly like the CURRENT bundles emit it (fatalError
            # stamp, no error object) must also render visibly - the stamp never blocked
            # rendering, only editability
            page.evaluate("window.__oldstampLoaded = ''; const __i2 = new Image(); "
                          "__i2.onload = () => { window.__oldstampLoaded = 'loaded'; }; "
                          "__i2.onerror = () => { window.__oldstampLoaded = 'error'; }; "
                          "__i2.src = 'plot://resources/0/synthetic_oldstamp.png?rev=0';")
            loaded = ""
            deadline = time.time() + 30
            while time.time() < deadline and loaded == "":
                loaded = page.evaluate("window.__plotLoaded")
                time.sleep(1.0)

            stats = page.evaluate("""(() => ({
                divs: document.querySelectorAll('.jasp-image-image').length,
                oldstampDiv: !!document.querySelector('.jasp-image-image#resources-0-synthetic-oldstamp-png'),
                errorBoxes: document.querySelectorAll('.error-message-box').length,
                staticBg: [...document.querySelectorAll('.jasp-image-image')]
                            .filter(d => (d.style.backgroundImage || '').indexOf('plot://') >= 0).length
            }))()""")
            print("synthetic plot state: %s" % json.dumps(stats))
            print("fatal div:", page.evaluate("""(() => {
                var d = document.querySelector('.jasp-image-image#resources-0-synthetic-fatal-png');
                return d ? d.outerHTML.slice(0, 400) : 'not found';
            })()"""))
            print("error boxes:", page.evaluate("document.querySelectorAll('.error-message-box').length"))
            if stats.get("divs", 0) < 3:
                failures.append("expected 3 synthetic plot divs (incl. the old-stamp one), saw %s" % stats.get("divs"))
            if not stats.get("oldstampDiv"):
                failures.append("the old-bundle-stamped plot div did not render")
            if stats.get("errorBoxes", 0) != 1:
                failures.append("expected exactly 1 rendered error box (fatalError entry), saw %s"
                                % stats.get("errorBoxes"))
            if stats.get("staticBg", 0) < 1:
                failures.append("expected a static plot with a plot:// background image, saw %s"
                                % stats.get("staticBg"))
            if loaded != "loaded":
                failures.append("the plot:// image did not load through the scheme handler (got '%s')" % loaded)
            oldstamp = page.evaluate("window.__oldstampLoaded")
            if oldstamp != "loaded":
                failures.append("the old-bundle-stamped plot image did not load (got '%s')" % oldstamp)
        finally:
            page.close()
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            proc.kill()


def main():
    parser = argparse.ArgumentParser(
        description="CDP smoke test for the JASP results page accessibility (see module docstring).")
    parser.add_argument("--host", default="127.0.0.1", help="CDP host (default 127.0.0.1)")
    parser.add_argument("--port", type=int, default=9223, help="CDP port (default 9223)")
    parser.add_argument("--url-substring", default="index-jasp",
                        help="select the DevTools target whose url contains this (default 'index-jasp')")
    parser.add_argument("--wait", type=int, default=60,
                        help="seconds to wait for the target to appear (default 60)")
    parser.add_argument("--allow-empty-label", action="append", default=[],
                        help="th aria-label that may legitimately have empty textContent (repeatable)")
    parser.add_argument("--synthetic-plot", action="store_true",
                        help="launch JASP and inject a synthetic results JSON with plots; "
                             "asserts they render without needing R or analyses")
    parser.add_argument("--jasp-bin", default="",
                        help="JASP binary for --synthetic-plot (default <repo>/build/Desktop/JASP)")
    args = parser.parse_args()

    if args.synthetic_plot:
        failures = []
        try:
            run_synthetic_plot(args, failures)
        except Exception as exc:
            print("FAIL: synthetic plot run error: %s" % exc, file=sys.stderr)
            return 2
        if failures:
            print("\nSMOKE FAILED (%d problem(s)):" % len(failures))
            for failure in failures:
                print("  - %s" % failure)
            return 1
        print("\nSMOKE PASSED: synthetic plots render")
        return 0

    try:
        target = find_results_target(args.host, args.port, args.url_substring, args.wait)
    except ConnectionError as exc:
        print("FAIL: could not find the results page target: %s" % exc, file=sys.stderr)
        return 2

    ws_url = target.get("webSocketDebuggerUrl")
    if not ws_url:
        print("FAIL: target has no webSocketDebuggerUrl: %s" % target, file=sys.stderr)
        return 2

    page = open_cdp(ws_url)
    if page is None:
        print("FAIL: need the 'websocket-client' or 'websockets' package for the CDP transport",
              file=sys.stderr)
        return 3

    failures = []
    try:
        # Give the page a moment to finish its async loading/rendering before
        # the first assertion round.
        deadline = time.time() + args.wait
        while time.time() < deadline:
            if page.evaluate("document.querySelectorAll('[aria-label]').length") > 0:
                break
            time.sleep(1.0)

        check_header_labels(page, set(args.allow_empty_label), failures)
        check_duplicate_ids(page, failures)
        check_label_hygiene(page, failures)
        check_block_navigation(page, failures)
    except Exception as exc:
        print("FAIL: evaluation error: %s" % exc, file=sys.stderr)
        return 2
    finally:
        page.close()

    if failures:
        print("\nSMOKE FAILED (%d problem(s)):" % len(failures))
        for failure in failures:
            print("  - %s" % failure)
        return 1

    print("\nSMOKE PASSED: all checks OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
