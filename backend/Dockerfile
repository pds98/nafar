FROM python:3.12-slim
WORKDIR /app
# ffmpeg anonymises audition files (audio only, metadata dropped) in the worker
RUN apt-get update && apt-get install -y --no-install-recommends ffmpeg && rm -rf /var/lib/apt/lists/*
# The model that listens to a recitation ("Tiens-moi ma leçon"): HisnLabs Tajweed v2, Apache-2.0, 23 MB,
# pinned to one revision and checked, so that what runs is what was tested.
ADD --chmod=644 --checksum=sha256:79cca1a2fc7ef81e325a3071a5f26cfec69203ef2c63177549065cdc1022c373 \
    https://huggingface.co/Hisnlabs/tajweed-v2/resolve/b3b0503d32b4d9a8a0447880b4564fd3e9d69c15/onnx/model-int8.onnx \
    /opt/nafar-models/tajweed-v2.onnx
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
COPY pyproject.toml ./
COPY . .
RUN pip install --no-cache-dir .
RUN chmod 755 /opt/nafar-models && chmod 644 /opt/nafar-models/tajweed-v2.onnx
RUN useradd -m -u 1000 nafar && mkdir -p /media /recordings && chown -R nafar /app /media /recordings
USER nafar
# Smoke test with the runtime user's permissions before replacing a working image.
RUN python -c "from app.services.recite import ear; ear._load('/opt/nafar-models/tajweed-v2.onnx')"
EXPOSE 8000
CMD ["sh", "-c", "alembic upgrade head && uvicorn app.main:app --host 0.0.0.0 --port 8000"]
