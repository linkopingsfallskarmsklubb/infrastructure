# syntax=docker/dockerfile:1@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183
FROM cgr.dev/chainguard/python:latest-dev@sha256:4c61dd87ad071360d0e20300b582792acdf241620ca7ff2e94d9906ef783fb98 AS builder

USER root
RUN apk add --no-cache build-base libffi-dev pkgconf
ENV UV_CACHE_DIR=/cache \
    UV_PYTHON_DOWNLOADS=never \
    UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy

WORKDIR /app
COPY pyproject.toml uv.lock README.md ./
RUN --mount=type=cache,target=/cache \
    uv sync --frozen --no-dev --no-install-project

COPY app ./app
RUN rm -f /app/.lock /app/.venv/.lock \
    && chown -R root:root /app \
    && chmod -R a-w /app

FROM cgr.dev/chainguard/python:latest@sha256:7a4e243d92ce8af16120ca813b7ce38df49cc2c1c1e90d7a605b32a7c12f9146 AS runtime

ENV HOME=/tmp \
    PATH=/app/.venv/bin:$PATH \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /app
COPY --from=builder /app/.venv /app/.venv
COPY --from=builder /app/app /app/app

USER 65532:65532
ENTRYPOINT []
CMD ["/app/.venv/bin/python", "-m", "app.main"]
