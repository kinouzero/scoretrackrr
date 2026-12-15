FROM python:3.14-alpine3.24

LABEL org.opencontainers.image.licenses="MIT"
COPY LICENSE /usr/share/licenses/scoretrackrr/LICENSE

WORKDIR /app
RUN apk upgrade --no-cache \
    && python -m pip install --no-cache-dir --only-binary=:all: bleak==3.1.0 \
    && python -m pip uninstall -y pip
COPY docker/granboard/relay.py /app/relay.py
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
USER 1000:1000
EXPOSE 8081
HEALTHCHECK --interval=30s --timeout=5s --start-period=5s --retries=3 \
    CMD ["python", "-c", "from urllib.request import urlopen; urlopen('http://127.0.0.1:8081/_granboard_lan/status', timeout=3).close()"]
CMD ["python", "/app/relay.py"]
