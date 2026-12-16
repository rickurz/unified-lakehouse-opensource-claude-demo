"""Receptor do log de auditoria do Trino (SEG-17): uma linha JSON por query no stdout.

Sidecar do coordinator. O event listener HTTP do Trino envia cada QueryCompletedEvent por POST em
127.0.0.1; este processo guarda só os campos de auditoria e os imprime, e o Loki (F5) coleta o
stdout do container. Só biblioteca padrão.

O texto da query entra no log porque a auditoria precisa dele. Ele pode conter dado pessoal num
literal (ex.: WHERE cpf = '...'), então o log tem o mesmo nível de acesso dos dados.
"""

from __future__ import annotations

import json
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any, BinaryIO

ADDRESS = ("127.0.0.1", 8099)
# Um evento por vez (LOCK) e corpo limitado: cabe no limite de memória do container.
MAX_BODY = 8 * 1024 * 1024
MAX_QUERY = 8192
LOCK = threading.Lock()


def audit_record(event: dict[str, Any]) -> dict[str, Any]:
    """Campos de auditoria de um QueryCompletedEvent."""
    meta = event.get("metadata") or {}
    ctx = event.get("context") or {}
    stats = event.get("statistics") or {}
    failure = event.get("failureInfo") or {}
    query = meta.get("query") or ""
    return {
        "event": "trino.query",
        "queryId": meta.get("queryId"),
        "user": ctx.get("user"),
        "principal": ctx.get("principal"),
        "groups": ctx.get("groups"),
        "source": ctx.get("source"),
        # Vem de X-Forwarded-For: o cliente pode forjar. Não serve como prova de origem.
        "clientAddress": ctx.get("remoteClientAddress"),
        "state": meta.get("queryState"),
        "errorCode": (failure.get("errorCode") or {}).get("name"),
        "error": failure.get("failureMessage"),
        "tables": [
            {
                "table": f"{t.get('catalog')}.{t.get('schema')}.{t.get('table')}",
                "columns": [c.get("column") for c in t.get("columns") or []],
            }
            for t in meta.get("tables") or []
        ],
        "query": query[:MAX_QUERY],
        "queryTruncated": len(query) > MAX_QUERY,
        "outputRows": stats.get("outputRows"),
        "createTime": event.get("createTime"),
        "endTime": event.get("endTime"),
    }


def read_body(headers: Any, stream: BinaryIO) -> bytes:
    """Corpo com Content-Length ou chunked (o cliente HTTP do Trino pode usar os dois)."""
    if "chunked" in (headers.get("Transfer-Encoding") or "").lower():
        body = bytearray()
        while True:
            size = int(stream.readline().split(b";", 1)[0].strip(), 16)
            if size == 0:
                while stream.readline().strip():  # trailers
                    pass
                return bytes(body)
            if len(body) + size > MAX_BODY:
                raise ValueError("evento maior que o limite")
            body += stream.read(size)
            stream.readline()
    length = int(headers.get("Content-Length") or 0)
    if length > MAX_BODY:
        raise ValueError("evento maior que o limite")
    return stream.read(length)


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def reply(self, status: int) -> None:
        self.send_response(status)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self) -> None:
        self.reply(200 if self.path == "/healthz" else 404)

    def do_POST(self) -> None:
        with LOCK:
            try:
                record = audit_record(json.loads(read_body(self.headers, self.rfile)))
            except (ValueError, AttributeError, TypeError) as exc:
                # Evento perdido também é fato de auditoria: registra sem o conteúdo.
                record = {"event": "trino.audit_error", "error": type(exc).__name__}
                self.close_connection = True
            # ASCII e uma só escrita: sem erro de codificação nem linhas intercaladas.
            sys.stdout.write(json.dumps(record) + "\n")
            sys.stdout.flush()
        self.reply(200)

    def log_message(self, format: str, *args: Any) -> None:
        """Sem log de acesso: o stdout é só auditoria."""


def main() -> None:
    server = ThreadingHTTPServer(ADDRESS, Handler)
    print(
        f"auditoria do Trino em {ADDRESS[0]}:{ADDRESS[1]}", file=sys.stderr, flush=True
    )
    server.serve_forever()


if __name__ == "__main__":
    main()
