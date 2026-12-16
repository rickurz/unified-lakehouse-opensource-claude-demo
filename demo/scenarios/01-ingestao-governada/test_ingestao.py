"""Cenário 1 · Ingestão governada (RF-01, RF-02, SEG-03).

Um job Spark rodando como svc-pipeline grava clientes e pedidos em bronze e silver pelo Polaris.
"""

from __future__ import annotations

import json

import pytest
from lakehouse_demo import ambiente

import gerador  # isort: skip  (o caminho vem de lakehouse_demo.ambiente)

SELETOR = "spark-role in (driver,executor)"


@pytest.fixture(scope="module")
def resultado() -> dict:
    saida = ambiente.script("scripts/demo/ingest.sh", timeout=1500)
    return json.loads(saida.split("INGESTAO-OK ", 1)[1].splitlines()[0])


def test_job_roda_como_svc_pipeline(resultado: dict) -> None:
    assert resultado["client"] == "svc-pipeline"


def test_bronze_e_silver_com_as_contagens_esperadas(resultado: dict) -> None:
    assert resultado["linhas"] == {
        "bronze.clientes": sum(len(gerador.clientes(n)) for n in gerador.LOTES),
        "bronze.pedidos": sum(len(gerador.pedidos(n)) for n in gerador.LOTES),
        "silver.clientes": len(gerador.silver("clientes", 2)),
        "silver.pedidos": len(gerador.silver("pedidos", 2)),
    }


def test_job_sem_credencial_de_storage(resultado: dict) -> None:
    """Negativo: o driver só recebe o client OIDC; executors, nenhum Secret de credencial."""
    pods = json.loads(
        ambiente.kubectl("-n", "spark", "get", "pods", "-l", SELETOR, "-o", "json")
    )["items"]
    assert {p["metadata"]["labels"]["spark-role"] for p in pods} == {
        "driver",
        "executor",
    }
    for pod in pods:
        papel = pod["metadata"]["labels"]["spark-role"]
        segredos = {
            v["secret"]["secretName"] for v in pod["spec"]["volumes"] if "secret" in v
        }
        for conteiner in pod["spec"]["containers"]:
            assert not conteiner.get("envFrom")
            for env in conteiner.get("env", []):
                assert not env["name"].startswith(("AWS_", "S3_")), env["name"]
                ref = (env.get("valueFrom") or {}).get("secretKeyRef")
                if ref:
                    segredos.add(ref["name"])
        esperados = {"lakehouse-dev-ca-bundle"}
        if papel == "driver":
            esperados.add("spark-svc-pipeline")
        assert segredos == esperados, papel
