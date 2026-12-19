#!/usr/bin/env python3
"""Load generator for the 3-tier app (stdlib only — no pip install needed).

Simulates users browsing topics, reading the wiki, checking the leaderboard and
taking quizzes end-to-end (start -> submit). Optionally injects errors and slow
requests via the backend's /api/chaos endpoints so every golden signal moves.

Examples:
  python3 load_test.py                                   # 20 users, 5 min, http://localhost
  python3 load_test.py --users 50 --duration 600 --ramp 60
  python3 load_test.py --error-rate 0.1 --slow-rate 0.05 # 10% 5xx, 5% slow (1-3s)
  python3 load_test.py --spike                           # triple users in the middle third
"""
import argparse
import json
import random
import string
import threading
import time
import urllib.error
import urllib.request
from collections import Counter

lock = threading.Lock()
stats = Counter()          # status code -> count
latencies = []             # seconds, reset each report window
total_latencies = []
stop = threading.Event()


def request(base, method, path, body=None, timeout=15):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(base + path, data=data, method=method,
                                 headers={"Content-Type": "application/json",
                                          "User-Agent": "obs-loadtest/1.0"})
    start = time.perf_counter()
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            status, payload = resp.status, resp.read()
    except urllib.error.HTTPError as e:
        status, payload = e.code, e.read()
    except Exception:
        status, payload = "conn_err", b""
    elapsed = time.perf_counter() - start
    with lock:
        stats[status] += 1
        latencies.append(elapsed)
        total_latencies.append(elapsed)
    try:
        return status, json.loads(payload) if payload else None
    except ValueError:
        return status, None


def player_name():
    return "load-" + "".join(random.choices(string.ascii_lowercase + string.digits, k=6))


# ----------------------------------------------------------------- scenarios
def browse_home(base, ctx):
    request(base, "GET", "/")
    request(base, "GET", "/api/topics")


def browse_wiki(base, ctx):
    _, pages = request(base, "GET", "/api/wiki")
    request(base, "GET", "/api/wiki/categories")
    if isinstance(pages, list) and pages:
        slug = random.choice(pages).get("slug")
        if slug:
            request(base, "GET", f"/api/wiki/{slug}")


def leaderboard(base, ctx):
    request(base, "GET", "/api/leaderboard")
    request(base, "GET", "/api/leaderboard/stats")


def take_quiz(base, ctx):
    topics = ctx.get("topics")
    if not topics:
        return browse_home(base, ctx)
    topic = random.choice(topics)
    name = player_name()
    status, quiz = request(base, "POST", f"/api/quiz/{topic}/start", {"player_name": name})
    if status != 200 or not quiz or not quiz.get("questions"):
        return
    time.sleep(random.uniform(0.2, 1.0))  # "thinking"
    answers = {str(q["id"]): random.randrange(len(q["options"])) for q in quiz["questions"]}
    request(base, "POST", "/api/quiz/submit",
            {"session_id": quiz["session_id"], "answers": answers,
             "time_taken_seconds": random.randint(30, 300)})
    request(base, "GET", f"/api/leaderboard/player/{name}/history")


def client_errors(base, ctx):
    """Realistic 4xx noise: missing pages and bad input."""
    random.choice([
        lambda: request(base, "GET", f"/api/wiki/does-not-exist-{random.randint(1, 999)}"),
        lambda: request(base, "POST", "/api/quiz/linux/start", {"player_name": "!"}),
        lambda: request(base, "POST", "/api/quiz/submit", {}),
    ])()


def chaos_error(base, ctx):
    request(base, "GET", "/api/chaos/error?rate=1")


def chaos_slow(base, ctx):
    request(base, "GET", f"/api/chaos/slow?ms={random.randint(1000, 3000)}")


def build_weights(args):
    weights = [(browse_home, 30), (browse_wiki, 20), (leaderboard, 15),
               (take_quiz, 25), (client_errors, 5)]
    base_total = sum(w for _, w in weights)
    # error/slow rate are expressed as a fraction of all scenario picks
    if args.error_rate > 0:
        weights.append((chaos_error, base_total * args.error_rate / max(1e-9, 1 - args.error_rate)))
    if args.slow_rate > 0:
        weights.append((chaos_slow, base_total * args.slow_rate / max(1e-9, 1 - args.slow_rate)))
    return weights


def user_loop(base, ctx, weights, think, active):
    fns, ws = zip(*weights)
    while not stop.is_set():
        if not active():
            time.sleep(0.5)
            continue
        random.choices(fns, ws)[0](base, ctx)
        time.sleep(random.uniform(0, think))


def pct(values, p):
    if not values:
        return 0.0
    values = sorted(values)
    return values[min(len(values) - 1, int(len(values) * p))]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--url", default="http://localhost", help="app base URL (default: %(default)s)")
    ap.add_argument("--users", type=int, default=20, help="concurrent virtual users (default: %(default)s)")
    ap.add_argument("--duration", type=int, default=300, help="seconds to run (default: %(default)s)")
    ap.add_argument("--ramp", type=int, default=30, help="seconds to ramp up to --users (default: %(default)s)")
    ap.add_argument("--think", type=float, default=0.5, help="max think time between actions, s (default: %(default)s)")
    ap.add_argument("--error-rate", type=float, default=0.02, help="fraction of actions hitting /api/chaos/error (default: %(default)s)")
    ap.add_argument("--slow-rate", type=float, default=0.02, help="fraction of actions hitting /api/chaos/slow (default: %(default)s)")
    ap.add_argument("--spike", action="store_true", help="run 3x users during the middle third of the test")
    ap.add_argument("--report", type=int, default=5, help="seconds between progress lines (default: %(default)s)")
    args = ap.parse_args()
    base = args.url.rstrip("/")

    status, topics = request(base, "GET", "/api/topics")
    if status != 200:
        raise SystemExit(f"cannot reach {base}/api/topics (status={status}). Is the app up?")
    ctx = {"topics": [t["id"] for t in topics if t.get("question_count")]}
    print(f"target={base} topics={ctx['topics']} users={args.users} duration={args.duration}s "
          f"ramp={args.ramp}s error_rate={args.error_rate} slow_rate={args.slow_rate} spike={args.spike}")

    weights = build_weights(args)
    t0 = time.time()
    total_users = args.users * (3 if args.spike else 1)

    def make_active(i):
        def active():
            elapsed = time.time() - t0
            if i < args.users:  # baseline users ramp in linearly
                return args.ramp <= 0 or elapsed >= args.ramp * i / args.users
            third = args.duration / 3  # spike users only in the middle third
            return third <= elapsed < 2 * third
        return active

    threads = [threading.Thread(target=user_loop, args=(base, ctx, weights, args.think, make_active(i)), daemon=True)
               for i in range(total_users)]
    for t in threads:
        t.start()

    try:
        while time.time() - t0 < args.duration:
            time.sleep(args.report)
            with lock:
                window, n = list(latencies), len(latencies)
                latencies.clear()
                codes = dict(stats)
            errs = sum(v for k, v in codes.items() if k == "conn_err" or (isinstance(k, int) and k >= 500))
            total = sum(codes.values())
            print(f"[{int(time.time() - t0):4d}s] rps={n / args.report:6.1f} "
                  f"p50={pct(window, .5) * 1000:6.0f}ms p95={pct(window, .95) * 1000:6.0f}ms "
                  f"5xx%={100 * errs / max(total, 1):5.2f} codes={dict(sorted(codes.items(), key=str))}",
                  flush=True)
    except KeyboardInterrupt:
        print("\ninterrupted")
    stop.set()

    total = sum(stats.values())
    print("\n==== summary ====")
    print(f"requests={total} avg_rps={total / max(time.time() - t0, 1):.1f}")
    print(f"latency p50={pct(total_latencies, .5) * 1000:.0f}ms p95={pct(total_latencies, .95) * 1000:.0f}ms "
          f"p99={pct(total_latencies, .99) * 1000:.0f}ms")
    print(f"status codes={dict(sorted(stats.items(), key=str))}")


if __name__ == "__main__":
    main()
