"""Prometheus metrics for the backend.

Golden signals exposed:
  * Traffic    -> http_requests_total{method,route,status}
  * Errors     -> http_requests_total{status=~"5.."}
  * Latency    -> http_request_duration_seconds (histogram)
  * Saturation -> http_requests_in_progress + DB pool gauges (+ container CPU/mem from cAdvisor)

Gunicorn runs several worker processes, so when PROMETHEUS_MULTIPROC_DIR is set
we use prometheus_client's multiprocess mode and aggregate on scrape.
"""
import os

from prometheus_client import (
    CONTENT_TYPE_LATEST,
    REGISTRY,
    CollectorRegistry,
    Counter,
    Gauge,
    Histogram,
    generate_latest,
)

MULTIPROC = bool(os.getenv("PROMETHEUS_MULTIPROC_DIR"))

HTTP_REQUESTS = Counter(
    "http_requests_total",
    "Total HTTP requests handled by the backend",
    ["method", "route", "status"],
)

HTTP_LATENCY = Histogram(
    "http_request_duration_seconds",
    "HTTP request latency in seconds",
    ["method", "route"],
    buckets=(0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10),
)

HTTP_IN_PROGRESS = Gauge(
    "http_requests_in_progress",
    "HTTP requests currently being processed",
    ["method"],
    multiprocess_mode="livesum",
)

DB_POOL_CHECKED_OUT = Gauge(
    "db_pool_connections_in_use",
    "SQLAlchemy pool connections currently checked out",
    multiprocess_mode="livesum",
)

QUIZ_SUBMISSIONS = Counter(
    "quiz_submissions_total",
    "Quiz submissions by topic and result",
    ["topic", "result"],
)

HEALTH_CHECK_FAILURES = Counter(
    "health_check_failures_total",
    "Failed health checks by check type",
    ["check"],
)


def record_request(method, route, status, duration_seconds):
    # label is "route", not "endpoint": prometheus-operator already sets an
    # "endpoint" target label (the Service port name) which would clash.
    HTTP_REQUESTS.labels(method=method, route=route, status=str(status)).inc()
    HTTP_LATENCY.labels(method=method, route=route).observe(duration_seconds)


def record_quiz_submission(topic, passed):
    QUIZ_SUBMISSIONS.labels(topic=topic, result="pass" if passed else "fail").inc()


def record_health_check_failure(check="database"):
    HEALTH_CHECK_FAILURES.labels(check=check).inc()


def instrument_db_pool(engine):
    """Track checked-out pool connections via SQLAlchemy pool events."""
    from sqlalchemy import event

    @event.listens_for(engine, "checkout")
    def _checkout(*_):
        DB_POOL_CHECKED_OUT.inc()

    @event.listens_for(engine, "checkin")
    def _checkin(*_):
        DB_POOL_CHECKED_OUT.dec()


def metrics_response():
    if MULTIPROC:
        from prometheus_client import multiprocess

        registry = CollectorRegistry()
        multiprocess.MultiProcessCollector(registry)
    else:
        registry = REGISTRY
    return generate_latest(registry), 200, {"Content-Type": CONTENT_TYPE_LATEST}
