"""Testes do receptor de auditoria do Trino (SEG-17), sem cluster."""

from __future__ import annotations

import hashlib
import http.client
import importlib.util
import json
import threading
from http.server import ThreadingHTTPServer
from pathlib import Path
from typing import Any

import pytest

CHART = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location(
    "audit_log", CHART / "files" / "audit_log.py"
)
assert spec and spec.loader
al = importlib.util.module_from_spec(spec)
spec.loader.exec_module(al)

EVENT: dict[str, Any] = {
    "metadata": {
        "queryId": "20261216_120000_00001_abcde",
        "query": "SELECT cpf FROM lakehouse.silver.clientes",
        "queryState": "FINISHED",
        "tables": [
            {
                "catalog": "lakehouse",
                "schema": "silver",
                "table": "clientes",
                "columns": [{"column": "cpf"}],
            }
        ],
    },
    "context": {
        "user": "alice.analista",
        "principal": "alice.analista",
        "groups": ["analyst-vendas"],
        "source": "demo",
    },
    "statistics": {"outputRows": 10},
    "createTime": "2026-12-16T12:00:00Z",
    "endTime": "2026-12-16T12:00:01Z",
}


@pytest.fixture
def server() -> Any:
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), al.Handler)
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    yield httpd.server_address[1]
    httpd.shutdown()
    httpd.server_close()


def post(port: int, body: Any, **kwargs: Any) -> int:
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
    conn.request("POST", "/", body=body, **kwargs)
    status = conn.getresponse().status
    conn.close()
    return status


def test_registra_usuario_tabelas_e_colunas() -> None:
    record = al.audit_record(EVENT)
    assert record["user"] == "alice.analista"
    assert record["state"] == "FINISHED"
    assert record["errorCode"] is None
    assert record["tables"] == [
        {"table": "lakehouse.silver.clientes", "columns": ["cpf"]}
    ]


def test_registra_negacao() -> None:
    event = {
        **EVENT,
        "failureInfo": {
            "errorCode": {"code": 4, "name": "PERMISSION_DENIED"},
            "failureMessage": "Access Denied",
        },
    }
    assert al.audit_record(event)["errorCode"] == "PERMISSION_DENIED"


def test_query_longa_e_truncada_com_aviso() -> None:
    event = {**EVENT, "metadata": {**EVENT["metadata"], "query": "x" * 10_000}}
    record = al.audit_record(event)
    assert len(record["query"]) == al.MAX_QUERY
    assert record["queryTruncated"] is True


def test_uma_linha_por_evento_com_content_length_e_chunked(
    server: int, capsys: pytest.CaptureFixture[str]
) -> None:
    raw = json.dumps(EVENT).encode()
    assert post(server, raw) == 200
    chunked = {"headers": {"Transfer-Encoding": "chunked"}, "encode_chunked": True}
    assert post(server, iter([raw[:50], raw[50:]]), **chunked) == 200
    lines = capsys.readouterr().out.splitlines()
    assert [json.loads(line)["user"] for line in lines] == ["alice.analista"] * 2


def test_evento_invalido_vira_registro_de_erro(
    server: int, capsys: pytest.CaptureFixture[str]
) -> None:
    assert post(server, b"nao-e-json") == 200
    assert json.loads(capsys.readouterr().out.strip())["event"] == "trino.audit_error"


def test_values_do_trino_reiniciam_o_pod_quando_o_receptor_muda() -> None:
    """O Trino relê regras e grupos, mas o receptor só muda com um pod novo."""
    script = (CHART / "files" / "audit_log.py").read_text(encoding="utf-8")
    sha = hashlib.sha256(script.encode()).hexdigest()[:12]
    values = CHART.parents[1] / "values" / "base" / "trino.yaml"
    assert f'lakehouse/audit-log-sha: "{sha}"' in values.read_text(encoding="utf-8")
