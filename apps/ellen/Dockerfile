# syntax=docker/dockerfile:1@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183
FROM cgr.dev/chainguard/python:latest-dev@sha256:7987572490c3fd25cff98c4eb1ed5b5c55ff242a903317b46457f819fff3907c AS builder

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

FROM cgr.dev/chainguard/python:latest@sha256:13cbd50081a43ebafdd75a287f6a05de939b11dc2bd21f1ecfbe269d58fb8776 AS runtime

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
