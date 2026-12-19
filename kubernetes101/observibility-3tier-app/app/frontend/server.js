const express = require('express');
const path = require('path');
const { createProxyMiddleware } = require('http-proxy-middleware');
const client = require('prom-client');

const app = express();
const PORT = process.env.PORT || 80;
const BACKEND_URL = process.env.BACKEND_URL || 'http://backend:8000';

// ---------------------------------------------------------------------------
// Structured JSON logging (one line per event) so Loki can parse fields.
// ---------------------------------------------------------------------------
function log(level, message, fields = {}) {
  process.stdout.write(
    JSON.stringify({ time: new Date().toISOString(), level, logger: 'frontend', message, ...fields }) + '\n'
  );
}

// ---------------------------------------------------------------------------
// Prometheus metrics — golden signals for the frontend tier.
// ---------------------------------------------------------------------------
const register = new client.Registry();
client.collectDefaultMetrics({ register }); // CPU, memory, event-loop lag (saturation)

const httpRequests = new client.Counter({
  name: 'http_requests_total',
  help: 'Total HTTP requests handled by the frontend',
  labelNames: ['method', 'route', 'status'],
  registers: [register],
});

const httpDuration = new client.Histogram({
  name: 'http_request_duration_seconds',
  help: 'HTTP request latency in seconds (includes backend time for /api)',
  labelNames: ['method', 'route'],
  buckets: [0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10],
  registers: [register],
});

const httpInProgress = new client.Gauge({
  name: 'http_requests_in_progress',
  help: 'HTTP requests currently being processed',
  registers: [register],
});

const proxyErrors = new client.Counter({
  name: 'proxy_errors_total',
  help: 'Errors while proxying requests to the backend',
  registers: [register],
});

// Bounded set of route labels to keep cardinality low.
function routeLabel(p) {
  if (p.startsWith('/api')) return '/api/*';
  if (p.startsWith('/static')) return '/static/*';
  if (p === '/health') return '/health';
  return 'spa';
}

const SKIP = new Set(['/health', '/metrics']);

app.use((req, res, next) => {
  if (SKIP.has(req.path)) return next();
  const route = routeLabel(req.path);
  const end = httpDuration.startTimer({ method: req.method, route });
  httpInProgress.inc();
  res.on('finish', () => {
    const seconds = end();
    httpInProgress.dec();
    httpRequests.inc({ method: req.method, route, status: String(res.statusCode) });
    const level = res.statusCode >= 500 ? 'ERROR' : res.statusCode >= 400 ? 'WARNING' : 'INFO';
    log(level, 'request processed', {
      method: req.method,
      path: req.originalUrl,
      route,
      status: res.statusCode,
      duration_ms: Math.round(seconds * 100000) / 100,
    });
  });
  next();
});

app.get('/metrics', async (req, res) => {
  res.set('Content-Type', register.contentType);
  res.end(await register.metrics());
});

app.get('/health', (req, res) => res.status(200).send('healthy'));

// Proxy API requests to backend
app.use(
  '/api',
  createProxyMiddleware({
    target: BACKEND_URL,
    changeOrigin: true,
    logLevel: 'warn',
    onError: (err, req, res) => {
      proxyErrors.inc();
      log('ERROR', 'proxy error', { error: err.message, path: req.originalUrl, backend: BACKEND_URL });
      if (!res.headersSent) {
        res.status(502).json({ error: 'Proxy error', message: err.message });
      }
    },
  })
);

// Serve static files, fall back to the React app for client-side routes
app.use(express.static(path.join(__dirname, 'build')));
app.get('*', (req, res) => res.sendFile(path.join(__dirname, 'build', 'index.html')));

app.use((err, req, res, next) => {
  log('ERROR', 'express error', { error: err.message, stack: err.stack });
  res.status(500).send('Internal Server Error');
});

app.listen(PORT, '0.0.0.0', () => {
  log('INFO', 'frontend server started', { port: PORT, backend: BACKEND_URL });
});
