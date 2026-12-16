# Imagem do PyIceberg para o smoke da F3 e o cenário 2 (só no Kind; não é componente da plataforma).
# Base: python oficial fixado no versions.lock.yaml (passada por --build-arg). Dependências com
# hash (uv export do uv.lock), instaladas sem cache; roda como usuário sem privilégio.
ARG PYTHON_IMAGE
FROM ${PYTHON_IMAGE}
COPY requirements.txt /tmp/requirements.txt
RUN pip install --no-cache-dir --no-compile --require-hashes --only-binary=:all: -r /tmp/requirements.txt \
    && rm /tmp/requirements.txt
COPY smoke_pyiceberg.py ler_silver.py /app/
USER 65534:65534
ENTRYPOINT ["python", "-I", "-B", "/app/smoke_pyiceberg.py"]
