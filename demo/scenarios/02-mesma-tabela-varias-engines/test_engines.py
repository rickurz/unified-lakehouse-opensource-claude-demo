"""Cenário 2 · Mesma tabela, várias engines (RF-08, RF-09).

A tabela que o Spark gravou é lida no Trino e no PyIceberg, com o mesmo conteúdo. O time travel (tag
lote_1) devolve o estado anterior nas duas.
"""

from __future__ import annotations

import json

import pytest
from lakehouse_demo import ambiente
from lakehouse_demo.trino import ErroTrino, Trino

import gerador  # isort: skip  (o caminho vem de lakehouse_demo.ambiente)

COLUNAS = {
    "clientes": gerador.COLUNAS_CLIENTES,
    "pedidos": gerador.COLUNAS_PEDIDOS,
}
# Versão da tabela -> quantos lotes ela contém. None é o estado atual.
VERSOES = {"atual": 2, "lote_1": 1}


def esperado(tabela: str, versao: str) -> dict:
    linhas = gerador.silver(tabela, VERSOES[versao])
    return {
        "linhas": len(linhas),
        "resumo": gerador.resumo(linhas, COLUNAS[tabela]),
    }


@pytest.fixture(scope="module")
def steward() -> Trino:
    """Login no Trino; sem os dados do cenário 1, roda a ingestão (cenário independente)."""
    trino = Trino("sergio.steward")
    try:
        trino.query("SELECT 1 FROM lakehouse.silver.pedidos LIMIT 1")
    except ErroTrino as erro:
        if erro.nome not in ("TABLE_NOT_FOUND", "SCHEMA_NOT_FOUND"):
            raise
        ambiente.script("scripts/demo/ingest.sh", timeout=1500)
    return trino


@pytest.fixture(scope="module")
def pyiceberg(steward: Trino) -> dict:
    """Leituras do PyIceberg, num pod do cluster (o storage não é publicado fora dele)."""
    saida = ambiente.script(
        "scripts/demo/pyiceberg-pod.sh", "demo-pyiceberg", "ler_silver.py"
    )
    return json.loads(saida.split("LEITURA-OK ", 1)[1].splitlines()[0])


@pytest.mark.parametrize("versao", VERSOES)
@pytest.mark.parametrize("tabela", COLUNAS)
def test_trino_le_o_que_o_spark_gravou(
    steward: Trino, tabela: str, versao: str
) -> None:
    tempo = "" if versao == "atual" else f" FOR VERSION AS OF '{versao}'"
    linhas = steward.query(
        f"SELECT {', '.join(COLUNAS[tabela])} FROM lakehouse.silver.{tabela}{tempo}"
    )
    obtido = {
        "linhas": len(linhas),
        "resumo": gerador.resumo(linhas, COLUNAS[tabela]),
    }
    assert obtido == esperado(tabela, versao)


@pytest.mark.parametrize("versao", VERSOES)
@pytest.mark.parametrize("tabela", COLUNAS)
def test_pyiceberg_le_o_mesmo_conteudo(
    pyiceberg: dict, tabela: str, versao: str
) -> None:
    assert pyiceberg[f"{tabela}@{versao}"] == esperado(tabela, versao)


def test_trino_so_le_o_que_o_grupo_pode(steward: Trino) -> None:
    """Negativo: a analista lê a silver, mas não a bronze, que o steward lê."""
    assert steward.query("SELECT count(*) AS n FROM lakehouse.bronze.pedidos")
    alice = Trino("alice.analista")
    assert alice.query("SELECT count(*) AS n FROM lakehouse.silver.pedidos")
    with pytest.raises(ErroTrino) as negado:
        alice.query("SELECT count(*) AS n FROM lakehouse.bronze.pedidos")
    assert negado.value.nome == "PERMISSION_DENIED"
