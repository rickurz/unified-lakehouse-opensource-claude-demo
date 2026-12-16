"""Cliente mínimo do Trino com o login real do usuário (RF-08, SEG-02).

Faz o mesmo que o CLI e o driver JDBC com externalAuthentication=true: o Trino responde 401 com o
endereço de login e o de onde buscar o token; o "navegador" aqui é uma sessão HTTP que preenche o
formulário do Keycloak. Senhas e tokens nunca vão para mensagens de erro.
"""

from __future__ import annotations

import html
import re
import time
from typing import Any

import requests

from . import ambiente

DESAFIO = re.compile(r'x_(redirect|token)_server="([^"]+)"')
FORMULARIO = re.compile(r'action="([^"]*login-actions/authenticate[^"]*)"')


class ErroTrino(Exception):
    """Query recusada ou com falha; nome é o errorName do Trino (ex.: PERMISSION_DENIED).

    causas traz as mensagens encadeadas: é onde aparece o motivo dado pelo Polaris.
    """

    def __init__(
        self, nome: str, mensagem: str, query_id: str, causas: tuple[str, ...] = ()
    ) -> None:
        super().__init__(" <- ".join((f"{nome}: {mensagem}", *causas)))
        self.nome = nome
        self.query_id = query_id


def desafio(cabecalho: str) -> dict[str, str]:
    """Endereços do WWW-Authenticate de login externo: {'redirect': url, 'token': url}."""
    return {nome: endereco for nome, endereco in DESAFIO.findall(cabecalho)}


def causas(falha: dict[str, Any] | None) -> tuple[str, ...]:
    """Mensagens da cadeia de causas do failureInfo, da mais externa à raiz."""
    mensagens = []
    while falha := (falha or {}).get("cause"):
        mensagens.append(str(falha.get("message") or falha.get("type")))
    return tuple(mensagens)


def acao_do_formulario(pagina: str) -> str:
    achado = FORMULARIO.search(pagina)
    if not achado:
        raise AssertionError("formulário de login do Keycloak não encontrado")
    return html.unescape(achado.group(1))


class Trino:
    def __init__(self, usuario: str) -> None:
        self.usuario = usuario
        self.url = ambiente.url("trino")
        self.http = requests.Session()
        self.http.verify = str(ambiente.CA_FILE)
        self.http.headers["X-Trino-Source"] = "lakehouse-demo"
        self.ultima_query = ""
        self._login()

    def _login(self) -> None:
        # O traceback do requests traz corpo e cabeçalhos (senha, token): só o tipo do erro sai.
        try:
            self._autentica()
        except requests.RequestException as erro:
            falha = type(erro).__name__
        else:
            return
        raise AssertionError(f"login de {self.usuario} no Trino: {falha}")

    def _autentica(self) -> None:
        resposta = self.http.post(
            f"{self.url}/v1/statement", data="SELECT 1", timeout=30
        )
        assert resposta.status_code == 401, (
            f"Trino sem token devolveu {resposta.status_code}; esperava 401"
        )
        enderecos = desafio(resposta.headers.get("WWW-Authenticate", ""))
        assert {"redirect", "token"} <= enderecos.keys(), "401 sem desafio OAuth2"

        navegador = requests.Session()
        navegador.verify = self.http.verify
        pagina = navegador.get(enderecos["redirect"], timeout=30)
        fim = navegador.post(
            acao_do_formulario(pagina.text),
            data={
                "username": self.usuario,
                "password": ambiente.senha(self.usuario),
                "credentialId": "",
            },
            timeout=30,
        )
        assert fim.status_code == 200 and fim.url.startswith(self.url), (
            f"login de {self.usuario} não voltou ao Trino (HTTP {fim.status_code})"
        )

        proximo = enderecos["token"]
        for _ in range(20):
            corpo = self.http.get(proximo, timeout=30).json()
            if "token" in corpo:
                self.http.headers["Authorization"] = f"Bearer {corpo['token']}"
                return
            assert "nextUri" in corpo, f"Trino não entregou token: {corpo.get('error')}"
            proximo = corpo["nextUri"]
        raise AssertionError("tempo esgotado esperando o token do Trino")

    def query(self, sql: str, **cabecalhos: str) -> list[dict[str, Any]]:
        """Executa e devolve as linhas como dicts. Decimais e datas vêm como texto."""
        try:
            return self._executa(sql, cabecalhos)
        except requests.RequestException as erro:
            falha = type(erro).__name__
        raise AssertionError(f"Trino inacessível durante a query: {falha}")

    def _executa(self, sql: str, cabecalhos: dict[str, str]) -> list[dict[str, Any]]:
        resposta = self.http.post(
            f"{self.url}/v1/statement",
            data=sql.encode("utf-8"),
            headers=cabecalhos,
            timeout=60,
        )
        colunas: list[str] = []
        linhas: list[dict[str, Any]] = []
        while True:
            if resposta.status_code in (502, 503, 504):
                time.sleep(0.5)
                resposta = self.http.get(resposta.url, timeout=60)
                continue
            if resposta.status_code != 200:
                raise ErroTrino(f"HTTP_{resposta.status_code}", resposta.text[:300], "")
            corpo = resposta.json()
            self.ultima_query = corpo["id"]
            if erro := corpo.get("error"):
                raise ErroTrino(
                    erro["errorName"],
                    erro["message"],
                    corpo["id"],
                    causas(erro.get("failureInfo")),
                )
            colunas = [c["name"] for c in corpo.get("columns") or []] or colunas
            linhas += [
                dict(zip(colunas, v, strict=True)) for v in corpo.get("data") or []
            ]
            if not (proximo := corpo.get("nextUri")):
                return linhas
            resposta = self.http.get(proximo, timeout=60)
