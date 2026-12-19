# Gunicorn config — needed so Prometheus metrics work across multiple workers.
# Each worker writes its metric values to PROMETHEUS_MULTIPROC_DIR; /metrics
# aggregates them. When a worker dies we mark it dead so its gauges are dropped.
import os

bind = "0.0.0.0:8000"
workers = int(os.getenv("GUNICORN_WORKERS", "2"))
threads = int(os.getenv("GUNICORN_THREADS", "2"))
timeout = 60
accesslog = None  # the app already emits one JSON log line per request


def child_exit(server, worker):
    if os.getenv("PROMETHEUS_MULTIPROC_DIR"):
        from prometheus_client import multiprocess

        multiprocess.mark_process_dead(worker.pid)
