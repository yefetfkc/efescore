# efeScore: tek kap — site dosyaları + ESPN aktarıcısı (serve.py) + isteğe bağlı gol bildirimi (bildirim.py)
FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 \
    HOST=0.0.0.0 PORT=8765 PUSH_DIR=/data

WORKDIR /app
COPY web/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt \
 && useradd --system --uid 10001 --home /app efescore \
 && mkdir -p /data && chown efescore /data && chmod 700 /data

COPY web/ /app/
USER efescore
EXPOSE 8765
VOLUME ["/data"]
CMD ["python3", "serve.py"]
