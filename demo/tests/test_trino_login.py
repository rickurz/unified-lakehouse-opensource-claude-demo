"""Testes do cliente Trino dos cenários que não precisam de cluster."""

from __future__ import annotations

import pytest
from lakehouse_demo.trino import acao_do_formulario, desafio


def test_desafio_de_login_externo() -> None:
    cabecalho = (
        'Bearer x_redirect_server="https://trino.x/oauth2/token/initiate/abc", '
        'x_token_server="https://trino.x/oauth2/token/def"'
    )
    assert desafio(cabecalho) == {
        "redirect": "https://trino.x/oauth2/token/initiate/abc",
        "token": "https://trino.x/oauth2/token/def",
    }


def test_401_sem_desafio() -> None:
    assert desafio('Basic realm="Trino"') == {}


def test_acao_do_formulario_desfaz_o_escape_html() -> None:
    pagina = '<form action="https://kc/login-actions/authenticate?a=1&amp;b=2">'
    assert acao_do_formulario(pagina) == "https://kc/login-actions/authenticate?a=1&b=2"


def test_pagina_sem_formulario() -> None:
    with pytest.raises(AssertionError):
        acao_do_formulario("<html>erro</html>")
