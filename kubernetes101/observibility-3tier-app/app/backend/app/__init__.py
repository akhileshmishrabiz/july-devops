import os
import random
import time

from flask import Blueprint, Flask, jsonify, request
from flask_cors import CORS
from flask_migrate import Migrate
from sqlalchemy import text

from .config import Config
from .logging_config import setup_logging
from .metrics import (
    HTTP_IN_PROGRESS,
    instrument_db_pool,
    metrics_response,
    record_health_check_failure,
    record_request,
)
from .models import db
from .routes import api_bp, leaderboard_bp, quiz_bp, topic_bp, wiki_bp

migrate = Migrate()
logger = setup_logging()

# Probes and scrapes would drown the real traffic in both metrics and logs.
SKIP_PATHS = {"/health", "/metrics"}

# Demo-only endpoints so the load test can inject errors and latency.
chaos_bp = Blueprint("chaos", __name__, url_prefix="/api/chaos")


@chaos_bp.route("/error", methods=["GET"])
def chaos_error():
    rate = min(max(float(request.args.get("rate", 1.0)), 0.0), 1.0)
    if random.random() < rate:
        logger.error("chaos: injected failure", extra={"rate": rate})
        return jsonify({"error": "injected failure"}), 500
    return jsonify({"status": "ok"})


@chaos_bp.route("/slow", methods=["GET"])
def chaos_slow():
    ms = min(max(int(request.args.get("ms", 1000)), 0), 5000)
    time.sleep(ms / 1000)
    if ms >= 1000:
        logger.warning("chaos: slow request", extra={"sleep_ms": ms})
    return jsonify({"slept_ms": ms})


def create_app(config_class=Config):
    app = Flask(__name__)
    app.config.from_object(config_class)

    if os.getenv("ALLOWED_ORIGINS"):
        allowed_origins = os.getenv("ALLOWED_ORIGINS").split(",")
        logger.info("CORS allowing specific origins", extra={"origins": allowed_origins})
        CORS(app, origins=allowed_origins, supports_credentials=True)
    else:
        logger.info("CORS allowing all origins (development mode)")
        CORS(app)

    db.init_app(app)
    migrate.init_app(app, db)
    with app.app_context():
        instrument_db_pool(db.engine)

    app.register_blueprint(topic_bp)
    app.register_blueprint(quiz_bp)
    app.register_blueprint(leaderboard_bp)
    app.register_blueprint(wiki_bp)
    app.register_blueprint(api_bp)
    if os.getenv("CHAOS_ENABLED", "false").lower() == "true":
        app.register_blueprint(chaos_bp)
        logger.info("chaos endpoints enabled at /api/chaos/*")

    @app.before_request
    def before_request():
        request.start_time = time.perf_counter()
        request.tracked = request.path not in SKIP_PATHS
        if request.tracked:
            HTTP_IN_PROGRESS.labels(method=request.method).inc()

    @app.teardown_request
    def teardown_request(_exc):
        # teardown always runs, even on unhandled exceptions, so the gauge can't leak
        if getattr(request, "tracked", False):
            HTTP_IN_PROGRESS.labels(method=request.method).dec()

    @app.after_request
    def after_request(response):
        if request.path in SKIP_PATHS:
            return response

        duration = time.perf_counter() - request.start_time
        # Use the route template (e.g. /api/wiki/<string:slug>) so label
        # cardinality stays bounded; unknown URLs collapse into one series.
        route = request.url_rule.rule if request.url_rule else "unmatched"
        record_request(request.method, route, response.status_code, duration)

        status = response.status_code
        log = logger.error if status >= 500 else logger.warning if status >= 400 else logger.info
        log(
            "request processed",
            extra={
                "method": request.method,
                "path": request.path,
                "route": route,
                "status": status,
                "duration_ms": round(duration * 1000, 2),
                "remote_addr": request.headers.get("X-Forwarded-For", request.remote_addr),
            },
        )
        return response

    @app.route("/metrics", methods=["GET"])
    def metrics():
        return metrics_response()

    @app.route("/health", methods=["GET"])
    def health_check():
        try:
            db.session.execute(text("SELECT 1"))
            return {"status": "healthy", "database": "connected"}, 200
        except Exception as exc:
            record_health_check_failure("database")
            logger.error("health check failed", extra={"error": str(exc)})
            return {"status": "unhealthy", "database": "disconnected"}, 503

    return app
