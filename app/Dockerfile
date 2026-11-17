# Multi-stage: build stage prepares the tree, runtime stage copies only that.
FROM python:3.12-alpine AS builder

WORKDIR /build
COPY server.py index.html ./


FROM python:3.12-alpine AS runtime

# No root at runtime; 10001 is arbitrary but stable.
RUN addgroup -g 10001 app \
 && adduser -D -u 10001 -G app app

ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    PORT=80

WORKDIR /app
COPY --from=builder /build/server.py /build/index.html ./

USER 10001:10001
EXPOSE 80

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
  CMD python -c "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:80/healthz', timeout=2).status==200 else 1)"

CMD ["python", "server.py"]
