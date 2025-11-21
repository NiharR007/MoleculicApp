FROM python:3.11-slim

WORKDIR /app

# Install runtime deps
ENV PYTHONUNBUFFERED=1

# Copy requirements and install
COPY scripts/requirements.txt /app/requirements.txt
RUN pip install --no-cache-dir --upgrade pip \
    && pip install --no-cache-dir -r /app/requirements.txt

# Copy script(s)
COPY scripts/ /app/scripts/

# Default envs (can be overridden by compose)
ENV AGE_GRAPH=sem_graph

# No default command; compose will set it
