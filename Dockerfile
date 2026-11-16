FROM python:3.13-slim

ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
WORKDIR /app

COPY app/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt \
    && mkdir /data \
    && chown 1000:1000 /data

COPY app/app.py .
USER 1000:1000
EXPOSE 8000
CMD ["python", "app.py"]
