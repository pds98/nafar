FROM python:3.12-slim
WORKDIR /app
# ffmpeg anonymises audition files (audio only, metadata dropped) in the worker
RUN apt-get update && apt-get install -y --no-install-recommends ffmpeg && rm -rf /var/lib/apt/lists/*
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
COPY pyproject.toml ./
COPY . .
RUN pip install --no-cache-dir .
RUN useradd -m -u 1000 nafar && mkdir -p /media /recordings && chown -R nafar /app /media /recordings
USER nafar
EXPOSE 8000
CMD ["sh", "-c", "alembic upgrade head && uvicorn app.main:app --host 0.0.0.0 --port 8000"]
