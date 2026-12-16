"""Testes do gerador de dados sintéticos: determinismo, PII fictícia e estado esperado da silver."""

from __future__ import annotations

import re
import sys
from pathlib import Path

PROJETO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(PROJETO / "jobs"))

import gerador as g


def test_mesma_seed_mesmos_dados() -> None:
    assert g.clientes(1) == g.clientes(1)
    assert g.pedidos(2) == g.pedidos(2)


def test_resumo_independe_da_ordem() -> None:
    linhas = g.silver("pedidos", 2)
    assert g.resumo(linhas, g.COLUNAS_PEDIDOS) == g.resumo(
        reversed(linhas), g.COLUNAS_PEDIDOS
    )


def test_pii_ficticia() -> None:
    for c in g.clientes(1) + g.clientes(2):
        digitos = "".join(ch for ch in c["cpf"] if ch.isdigit())
        assert len(digitos) == 11
        assert digitos[9:] != g.digitos_verificadores(digitos[:9]), "CPF válido"
        assert c["telefone"].startswith("+55 00 9")
        assert c["email"].strip().lower().endswith("@example.com")


def test_digitos_verificadores_conhecidos() -> None:
    # Exemplo clássico da documentação do algoritmo (111.444.777-35).
    assert g.digitos_verificadores("111444777") == "35"


def test_contagens_por_lote() -> None:
    assert len(g.silver("clientes", 1)) == g.CLIENTES_LOTE_1
    assert len(g.silver("clientes", 2)) == g.CLIENTES_LOTE_1 + g.CLIENTES_NOVOS
    assert len(g.silver("pedidos", 1)) == g.PEDIDOS_LOTE_1
    assert len(g.silver("pedidos", 2)) == g.PEDIDOS_LOTE_1 + g.PEDIDOS_NOVOS


def test_lote_2_corrige_registros_do_lote_1() -> None:
    antes = {p["pedido_id"]: p["status"] for p in g.silver("pedidos", 1)}
    depois = {p["pedido_id"]: p["status"] for p in g.silver("pedidos", 2)}
    mudaram = [i for i in antes if antes[i] != depois[i]]
    assert len(mudaram) == g.PEDIDOS_ATUALIZADOS


def test_valor_com_duas_casas_como_nas_engines() -> None:
    assert all(str(p["valor"])[-3] == "." for p in g.silver("pedidos", 2))


def test_integridade_e_dominios() -> None:
    clientes = {c["cliente_id"]: c for c in g.silver("clientes", 2)}
    for p in g.silver("pedidos", 2):
        assert p["dominio"] == clientes[p["cliente_id"]]["dominio"]
    assert {c["dominio"] for c in clientes.values()} == set(g.DOMINIOS)


def test_jars_do_iceberg_seguem_o_lock() -> None:
    lock = (PROJETO.parents[1] / "versions.lock.yaml").read_text(encoding="utf-8")
    achado = re.search(r'\n  iceberg:\n(?:    .*\n)*?    version: "([^"]+)"', lock)
    assert achado
    jars = (PROJETO / "jars.sha256").read_text(encoding="utf-8")
    versoes = re.findall(r"org/apache/iceberg/[^/]+/([^/]+)/", jars)
    assert versoes == [achado.group(1)] * 2
