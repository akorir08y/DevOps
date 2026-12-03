# Use a slim Python image for a smaller, cleaner container footprint.
FROM python:3.12-slim

# Prevent Python from writing .pyc files and buffer stdout/stderr so logs appear immediately.
ENV PYTHONDONTWRITEBYTECODE=1
ENV PYTHONUNBUFFERED=1

WORKDIR /app

# Install dependencies first so Docker caches this layer unless requirements.txt changes.
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# Copy the rest of the application files into the container.
COPY app.py schema.sql ./

# Document the port the Flask app listens on.
EXPOSE 8000

# Start the Flask application.
CMD ["python", "app.py"]