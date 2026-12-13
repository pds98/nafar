FROM python:3.12-slim
WORKDIR /app
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
COPY pyproject.toml ./
RUN pip install --no-cache-dir . 2>/dev/null || pip install --no-cache-dir \
    "fastapi>=0.115" "uvicorn[standard]>=0.30" "sqlalchemy>=2.0.30" "alembic>=1.13" "psycopg[binary]>=3.2" \
    "pydantic-settings>=2.4" "email-validator>=2.2" "pyjwt>=2.9" "argon2-cffi>=23.1" "redis>=5.0"
COPY . .
RUN useradd -m nafar && chown -R nafar /app
USER nafar
EXPOSE 8000
CMD ["sh", "-c", "alembic upgrade head && uvicorn app.main:app --host 0.0.0.0 --port 8000"]
