FROM python:3.12-slim

# The dreaming worker is a single self-contained script that uses only the
# standard library (urllib, json, os, sys). No pip installs needed — same
# discipline as stacks/situation/.
#
# One-shot worker: it runs the dream cycle and exits. Dagu (or `make dream`)
# invokes it on schedule. It never starts or stops containers; it only makes
# HTTP calls to Open Notebook, the agentgateway, and the resident NInfer container.

WORKDIR /app
COPY dream.py /app/dream.py

ENTRYPOINT ["python", "/app/dream.py"]