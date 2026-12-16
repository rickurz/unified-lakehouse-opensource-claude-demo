"""Gerador de dados sintéticos de vendas (clientes e pedidos), com seed fixa.

Só biblioteca padrão: roda no driver do Spark (jobs/ingestao.py) e nos testes de demo/, que
comparam o que cada engine lê com o estado esperado calculado aqui.

Toda PII é fictícia por construção: o CPF tem dígitos verificadores inválidos, o telefone usa o
DDD 00 (não existe) e o e-mail fica em example.com (reservado pela RFC 2606).

O lote 1 é a carga inicial. O lote 2 traz registros novos e correções de registros do lote 1.
"""

from __future__ import annotations

import datetime as dt
import hashlib
import random
from collections.abc import Iterable, Mapping, Sequence
from decimal import Decimal
from typing import Any

SEED = 20260701
LOTES = (1, 2)
DOMINIOS = ("vendas", "financeiro", "marketing")
UFS = ("SP", "RJ", "MG", "BA", "PR", "PE", "RS", "AM")
STATUS_FINAIS = ("entregue", "cancelado")

CLIENTES_LOTE_1 = 200
CLIENTES_NOVOS = 20
CLIENTES_CORRIGIDOS = 10
PEDIDOS_LOTE_1 = 1000
PEDIDOS_NOVOS = 100
PEDIDOS_ATUALIZADOS = 50

NOMES = ("Ana", "Bruno", "Carla", "Diego", "Elisa", "Fábio", "Gabi", "Hugo", "Íris")
SOBRENOMES = ("Alves", "Barros", "Costa", "Dias", "Esteves", "Farias", "Gomes", "Lima")

# Colunas comparadas entre engines (os timestamps ficam de fora: cada engine os formata de um jeito).
COLUNAS_CLIENTES = ("cliente_id", "nome", "cpf", "email", "telefone", "uf", "dominio")
COLUNAS_PEDIDOS = ("pedido_id", "cliente_id", "dominio", "valor", "status")

Linha = dict[str, Any]


def _int(rng: random.Random, n: int) -> int:
    """Inteiro em [0, n). random() é a única parte estável entre versões do Python."""
    return int(rng.random() * n)


def _escolhe(rng: random.Random, opcoes: Sequence[str]) -> str:
    return opcoes[_int(rng, len(opcoes))]


def digitos_verificadores(base: str) -> str:
    """Dígitos verificadores válidos de um CPF de 9 dígitos (usados para gerar um inválido)."""
    digitos = [int(c) for c in base]
    for _ in range(2):
        peso = len(digitos) + 1
        resto = sum(d * (peso - i) for i, d in enumerate(digitos)) * 10 % 11
        digitos.append(resto % 10)
    return f"{digitos[-2]}{digitos[-1]}"


def _cpf(rng: random.Random) -> str:
    base = f"{_int(rng, 10**9):09d}"
    invalido = (int(digitos_verificadores(base)) + 1 + _int(rng, 98)) % 100
    return f"{base[:3]}.{base[3:6]}.{base[6:]}-{invalido:02d}"


def _instante(lote: int, segundos: int) -> dt.datetime:
    inicio = dt.datetime(2026, 7, lote, 8, 0, 0, tzinfo=dt.timezone.utc)  # noqa: UP017 (Python 3.10)
    return inicio + dt.timedelta(seconds=segundos)


def _cliente(cliente_id: int) -> Linha:
    rng = random.Random(SEED * 1_000_003 + cliente_id)
    nome = f"{_escolhe(rng, NOMES)} {_escolhe(rng, SOBRENOMES)}"
    return {
        "cliente_id": cliente_id,
        "nome": nome,
        "cpf": _cpf(rng),
        # Maiúsculas e espaços de propósito: a silver normaliza.
        "email": f" Cliente{cliente_id:04d}@Example.com ",
        "telefone": f"+55 00 9{_int(rng, 10**4):04d}-{_int(rng, 10**4):04d}",
        "uf": _escolhe(rng, UFS),
        "dominio": DOMINIOS[cliente_id % len(DOMINIOS)],
    }


def _pedido(pedido_id: int, total_clientes: int) -> Linha:
    rng = random.Random(SEED * 2_000_003 + pedido_id)
    cliente_id = 1 + _int(rng, total_clientes)
    return {
        "pedido_id": pedido_id,
        "cliente_id": cliente_id,
        "dominio": DOMINIOS[cliente_id % len(DOMINIOS)],
        "valor": Decimal(1000 + _int(rng, 500_000)).scaleb(-2),
        "status": "aberto",
    }


def clientes(lote: int) -> list[Linha]:
    """Clientes como chegam na bronze (texto cru)."""
    if lote == 1:
        ids = range(1, CLIENTES_LOTE_1 + 1)
        return [_cliente(i) | {"atualizado_em": _instante(1, i)} for i in ids]
    novos = range(CLIENTES_LOTE_1 + 1, CLIENTES_LOTE_1 + CLIENTES_NOVOS + 1)
    linhas = [_cliente(i) | {"atualizado_em": _instante(2, i)} for i in novos]
    for i in range(1, CLIENTES_CORRIGIDOS + 1):
        telefone = f"+55 00 90000-{i:04d}"
        linhas.append(
            _cliente(i) | {"telefone": telefone, "atualizado_em": _instante(2, i)}
        )
    return linhas


def pedidos(lote: int) -> list[Linha]:
    """Pedidos como chegam na bronze."""
    if lote == 1:
        ids = range(1, PEDIDOS_LOTE_1 + 1)
        return [
            _pedido(i, CLIENTES_LOTE_1) | {"atualizado_em": _instante(1, i)}
            for i in ids
        ]
    total = CLIENTES_LOTE_1 + CLIENTES_NOVOS
    novos = range(PEDIDOS_LOTE_1 + 1, PEDIDOS_LOTE_1 + PEDIDOS_NOVOS + 1)
    linhas = [_pedido(i, total) | {"atualizado_em": _instante(2, i)} for i in novos]
    for i in range(1, PEDIDOS_ATUALIZADOS + 1):
        status = STATUS_FINAIS[i % len(STATUS_FINAIS)]
        linhas.append(
            _pedido(i, CLIENTES_LOTE_1)
            | {"status": status, "atualizado_em": _instante(2, i)}
        )
    return linhas


def _normaliza(linha: Linha) -> Linha:
    """As mesmas regras da silver em jobs/ingestao.py."""
    saida = dict(linha)
    if "cpf" in saida:
        saida["cpf"] = "".join(c for c in saida["cpf"] if c.isdigit())
        saida["email"] = saida["email"].strip().lower()
    return saida


def silver(tabela: str, ate_lote: int) -> list[Linha]:
    """Estado esperado da silver depois de processar os lotes 1..ate_lote."""
    fonte, chave = {
        "clientes": (clientes, "cliente_id"),
        "pedidos": (pedidos, "pedido_id"),
    }[tabela]
    estado: dict[int, Linha] = {}
    for lote in LOTES[:ate_lote]:
        for linha in fonte(lote):
            estado[linha[chave]] = _normaliza(linha)
    return [estado[k] for k in sorted(estado)]


def resumo(linhas: Iterable[Mapping[str, Any]], colunas: Sequence[str]) -> str:
    """SHA-256 do conteúdo (independe da ordem): igual em toda engine que leia os mesmos dados."""
    textos = sorted("|".join(str(linha[c]) for c in colunas) for linha in linhas)
    return hashlib.sha256("\n".join(textos).encode("utf-8")).hexdigest()
