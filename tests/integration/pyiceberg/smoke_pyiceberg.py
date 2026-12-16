"""Smoke do catálogo Polaris com PyIceberg (F3; RF-01, RF-02, RF-09, cenário 6).

Roda num pod do namespace smoke-tests como o service account svc-smoke (client credentials no
Keycloak). Cria uma tabela em bronze, grava dois lotes, lê, volta ao primeiro snapshot (time
travel) e apaga a tabela. Confere que o pod não tem chave de storage e que o Polaris entrega
credenciais temporárias (STS do SeaweedFS) com escopo da tabela.

Variáveis de ambiente:
  TOKEN_URL       endpoint de token do Keycloak (URL pública, CA de Dev em CA_FILE)
  CLIENT_ID       client de serviço (svc-smoke)
  CLIENT_SECRET   secret do client
  POLARIS_URI     URI do catálogo REST (ex.: http://polaris.polaris.svc.cluster.local:8181/api/catalog)
  WAREHOUSE       catálogo no Polaris (lakehouse)
  CA_FILE         CA de Dev
"""

from __future__ import annotations

import json
import os
import ssl
import sys
import time
import urllib.parse
import urllib.request

import pyarrow as pa
import pyarrow.fs as pafs
from pyiceberg.catalog.rest import RestCatalog
from pyiceberg.exceptions import NoSuchTableError
from pyiceberg.schema import Schema
from pyiceberg.types import LongType, NestedField, StringType


def fail(msg: str) -> None:
    print(f"FALHA: {msg}", flush=True)
    sys.exit(1)


def token() -> str:
    ctx = ssl.create_default_context(cafile=os.environ["CA_FILE"])
    body = urllib.parse.urlencode(
        {
            "grant_type": "client_credentials",
            "client_id": os.environ["CLIENT_ID"],
            "client_secret": os.environ["CLIENT_SECRET"],
        }
    ).encode()
    req = urllib.request.Request(os.environ["TOKEN_URL"], data=body, method="POST")
    with urllib.request.urlopen(req, context=ctx, timeout=20) as resp:
        return json.loads(resp.read())["access_token"]


def check_credential_scope(props: dict[str, str], location: str) -> None:
    """Cenário 6: a credencial vendida expira em até 1 h e só alcança o prefixo da tabela."""
    expires = props.get("s3.session-token-expires-at-ms")
    if expires:
        remaining = int(expires) / 1000 - time.time()
        if remaining > 3600 + 60:
            fail(f"credencial vendida dura {remaining:.0f}s; o limite é 3600s")

    endpoint = urllib.parse.urlparse(props["s3.endpoint"])
    s3 = pafs.S3FileSystem(
        access_key=props["s3.access-key-id"],
        secret_key=props["s3.secret-access-key"],
        session_token=props["s3.session-token"],
        region=props.get("s3.region", "us-east-1"),
        endpoint_override=endpoint.netloc,
        scheme=endpoint.scheme,
        force_virtual_addressing=False,
    )
    bucket = location.removeprefix("s3://").split("/", 1)[0]
    stamp = int(time.time())
    # Fora do prefixo da tabela (outro namespace do catálogo e a raiz do bucket): negado.
    for path in (
        f"{bucket}/lakehouse/silver/escape-{stamp}",
        f"{bucket}/escape-{stamp}",
    ):
        try:
            with s3.open_output_stream(path) as out:
                out.write(b"x")
        except OSError:
            continue
        fail(f"a credencial vendida escreveu fora do prefixo da tabela: s3://{path}")
    try:
        s3.get_file_info(pafs.FileSelector(f"{bucket}/lakehouse/silver/"))
    except OSError:
        pass
    else:
        fail("a credencial vendida listou outro namespace (lakehouse/silver)")
    print("credencial vendida restrita ao prefixo da tabela", flush=True)


def main() -> None:
    # Cenário 6: nenhuma chave de storage no pod da "engine".
    leaked = [k for k in os.environ if k.startswith(("AWS_", "S3_"))]
    if leaked:
        fail(f"o pod não deveria ter credenciais de storage no ambiente: {leaked}")

    catalog = RestCatalog(
        "lakehouse",
        uri=os.environ["POLARIS_URI"],
        warehouse=os.environ.get("WAREHOUSE", "lakehouse"),
        token=token(),
        # Pede credenciais temporárias ao Polaris (padrão do PyIceberg, explícito aqui).
        **{"header.X-Iceberg-Access-Delegation": "vended-credentials"},
    )

    ns = "bronze"
    name = f"{ns}.smoke_f3_{int(time.time())}"
    schema = Schema(
        NestedField(1, "id", LongType(), required=True),
        NestedField(2, "nome", StringType(), required=False),
    )
    table = catalog.create_table(name, schema=schema)
    try:
        # Credential vending: o FileIO da tabela recebeu chave temporária (com session token).
        props = table.io.properties
        if not props.get("s3.session-token"):
            fail(
                "o Polaris não entregou credenciais temporárias (s3.session-token ausente)"
            )
        if not table.location().startswith("s3://lakehouse-dev/lakehouse/bronze/"):
            fail(f"tabela fora do prefixo do catálogo: {table.location()}")
        check_credential_scope(props, table.location())

        arrow_schema = pa.schema(
            [pa.field("id", pa.int64(), nullable=False), pa.field("nome", pa.string())]
        )
        lote1 = pa.Table.from_pylist(
            [{"id": i, "nome": f"cliente-{i}"} for i in range(3)], schema=arrow_schema
        )
        lote2 = pa.Table.from_pylist(
            [{"id": i, "nome": f"cliente-{i}"} for i in range(3, 5)],
            schema=arrow_schema,
        )

        table.append(lote1)
        primeiro = table.current_snapshot()
        table.append(lote2)
        segundo = table.current_snapshot()
        if (
            primeiro is None
            or segundo is None
            or primeiro.snapshot_id == segundo.snapshot_id
        ):
            fail("esperava dois snapshots distintos")

        # Leitura por outro cliente: recarrega a tabela do catálogo (nova credencial vendida).
        relida = catalog.load_table(name)
        atual = relida.scan().to_arrow()
        if atual.num_rows != 5:
            fail(f"leitura atual devolveu {atual.num_rows} linhas, esperava 5")

        # Time travel (RF-09): o snapshot anterior tem só o primeiro lote.
        antes = relida.scan(snapshot_id=primeiro.snapshot_id).to_arrow()
        if antes.num_rows != 3:
            fail(f"time travel devolveu {antes.num_rows} linhas, esperava 3")
        print(
            f"snapshots {primeiro.snapshot_id} -> {segundo.snapshot_id}: 3 -> 5 linhas",
            flush=True,
        )
    finally:
        try:
            # purge: apaga também os arquivos de dados e metadados no bucket.
            catalog.purge_table(name)
        except NoSuchTableError:
            pass

    print("PYICEBERG-OK", flush=True)


if __name__ == "__main__":
    main()
