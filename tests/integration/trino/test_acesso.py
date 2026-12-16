"""Integração da F4: login, autorização e auditoria do Trino (RF-08, SEG-02, SEG-05, SEG-17).

Chamado por tests/smoke/f4/02-trino-acesso.sh, que cria as tabelas vazias smoke_trino_* como
svc-smoke e passa os nomes em TABELA_<CAMADA>. Cada negação tem o positivo correspondente, para
provar que ela vem da regra e não de uma falha geral.
"""

from __future__ import annotations

import json
import os
import re
import time

import pytest
from lakehouse_demo import ambiente
from lakehouse_demo.trino import ErroTrino, Trino

RAW, BRONZE, SILVER = (os.environ[f"TABELA_{c}"] for c in ("RAW", "BRONZE", "SILVER"))


@pytest.fixture(scope="module")
def alice() -> Trino:
    return Trino("alice.analista")


@pytest.fixture(scope="module")
def steward() -> Trino:
    return Trino("sergio.steward")


@pytest.fixture(scope="module")
def engenheiro() -> Trino:
    return Trino("eduardo.eng")


@pytest.fixture(scope="module")
def admin() -> Trino:
    return Trino("ana.admin")


def negada(trino: Trino, sql: str, **cabecalhos: str) -> ErroTrino:
    with pytest.raises(ErroTrino) as erro:
        trino.query(sql, **cabecalhos)
    assert erro.value.nome == "PERMISSION_DENIED", str(erro.value)
    return erro.value


def test_usuario_vem_do_token(alice: Trino) -> None:
    linhas = alice.query("SELECT current_user AS u, current_groups() AS g")
    assert linhas == [{"u": "alice.analista", "g": ["analyst-vendas"]}]


def test_nao_personifica_outro_usuario(alice: Trino) -> None:
    with pytest.raises(ErroTrino) as erro:
        alice.query("SELECT 1", **{"X-Trino-User": "ana.admin"})
    assert "impersonate" in str(erro.value).lower()
    # Sem declarar a capacidade, o Trino recusa antes de conferir a permissão.
    negada(
        alice,
        "SET SESSION AUTHORIZATION 'ana.admin'",
        **{"X-Trino-Client-Capabilities": "SESSION_AUTHORIZATION"},
    )


def test_analista_le_silver_e_nao_bronze(alice: Trino, steward: Trino) -> None:
    assert alice.query(f"SELECT count(*) AS n FROM lakehouse.silver.{SILVER}")
    assert steward.query(f"SELECT count(*) AS n FROM lakehouse.bronze.{BRONZE}")
    negada(alice, f"SELECT count(*) AS n FROM lakehouse.bronze.{BRONZE}")
    # As tabelas de metadados (arquivos, snapshots) seguem a mesma regra da tabela.
    negada(alice, f'SELECT * FROM lakehouse.bronze."{BRONZE}$files"')


def test_ninguem_le_raw(engenheiro: Trino) -> None:
    """O data-eng lê raw no Polaris, mas não pelo Trino: o svc-trino não tem esse grant."""
    with pytest.raises(ErroTrino) as erro:
        engenheiro.query(f"SELECT count(*) AS n FROM lakehouse.raw.{RAW}")
    assert re.search("forbidden|not authorized", str(erro.value), re.IGNORECASE), str(
        erro.value
    )


def test_ninguem_escreve_pelo_trino(engenheiro: Trino) -> None:
    negada(engenheiro, "CREATE TABLE lakehouse.gold.smoke_trino_f4 (id bigint)")
    negada(engenheiro, f"INSERT INTO lakehouse.silver.{SILVER} VALUES (1)")


def test_admin_administra_mas_nao_le_dados(admin: Trino, alice: Trino) -> None:
    assert admin.query("SELECT count(*) AS n FROM system.runtime.queries")
    negada(alice, "SELECT count(*) AS n FROM system.runtime.queries")
    negada(admin, f"SELECT count(*) AS n FROM lakehouse.silver.{SILVER}")


def test_auditoria_registra_acesso_e_negacao(alice: Trino) -> None:
    alice.query(f"SELECT count(*) AS n FROM lakehouse.silver.{SILVER}")
    permitida = alice.ultima_query
    recusada = negada(alice, f"SELECT * FROM lakehouse.bronze.{BRONZE}").query_id

    registros: dict[str, dict] = {}
    for _ in range(15):
        log = ambiente.kubectl(
            "-n", "trino", "logs", "deploy/trino-coordinator", "-c", "audit-log"
        )
        linhas = [json.loads(x) for x in log.splitlines() if x.startswith("{")]
        registros = {r["queryId"]: r for r in linhas if r["event"] == "trino.query"}
        if {permitida, recusada} <= registros.keys():
            break
        time.sleep(2)
    assert {permitida, recusada} <= registros.keys(), "queries ausentes da auditoria"
    assert registros[permitida]["user"] == "alice.analista"
    assert registros[permitida]["state"] == "FINISHED"
    assert registros[permitida]["tables"][0]["table"] == f"lakehouse.silver.{SILVER}"
    assert registros[recusada]["user"] == "alice.analista"
    assert registros[recusada]["errorCode"] == "PERMISSION_DENIED"
