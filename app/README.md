# OpenClaw — Hacker wallpaper from the Infratify/ship starter

A tiny, zero-dependency status page. It exists to be containerised, pushed to ECR
and monitored — not to be clever.

```
app/
├── Dockerfile
├── server.py          # stdlib HTTP server, serves index.html on :80
├── index.html         # the page
└── requirements.txt   # empty on purpose
```

## Run locally

```bash
cd app
docker build -t ship:local .
docker run --rm -p 8080:80 ship:local
open http://localhost:8080
```

## Why plain Python

`python:3.12-alpine` image is ~50 MB, starts in under 200 ms, and has no package
cache to poison. The Eloquent multi-stage pattern below still applies:
`builder` stage installs, `runtime` stage copies only the app.

## Notes

- `HEALTHCHECK` hits `/healthz`, which the server answers with `200 ok`.
- The container runs as UID 10001, not root.
- `PYTHONDONTWRITEBYTECODE=1` keeps the layer small; `PYTHONUNBUFFERED=1` keeps
  `docker logs` live.
