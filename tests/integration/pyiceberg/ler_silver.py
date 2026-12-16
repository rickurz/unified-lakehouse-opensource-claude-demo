"""Leitura da silver com PyIceberg (cenário 2; RF-09): estado atual e time travel pela tag lote_1.

Roda num pod do namespace smoke-tests como svc-smoke (scripts/demo/pyiceberg-pod.sh), com as mesmas
variáveis de smoke_pyiceberg.py. Imprime só contagens e o SHA-256 do conteúdo, calculado como em
pipelines/spark/jobs/gerador.py (resumo); quem chama compara com o estado esperado.
"""

from __future__ import annotations

import hashlib
import importlib.util
import json
import os
from pathlib import Path

from pyiceberg.catalog.rest import RestCatalog

# python -I não põe o diretório do script no sys.path: carrega o módulo vizinho pelo caminho.
_spec = importlib.util.spec_from_file_location(
    "smoke_pyiceberg", Path(__file__).with_name("smoke_pyiceberg.py")
)
assert _spec and _spec.loader
_smoke = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_smoke)

COLUNAS = {
    "clientes": ("cliente_id", "nome", "cpf", "email", "telefone", "uf", "dominio"),
    "pedidos": ("pedido_id", "cliente_id", "dominio", "valor", "status"),
}
TAG = "lote_1"


def main() -> None:
    catalog = RestCatalog(
        "lakehouse",
        uri=os.environ["POLARIS_URI"],
        warehouse=os.environ.get("WAREHOUSE", "lakehouse"),
        token=_smoke.token(),
        **{"header.X-Iceberg-Access-Delegation": "vended-credentials"},
    )
    saida = {}
    for tabela, colunas in COLUNAS.items():
        table = catalog.load_table(f"silver.{tabela}")
        anterior = table.snapshot_by_name(TAG)
        if anterior is None:
            _smoke.fail(f"silver.{tabela} sem a tag {TAG}")
        for versao, snapshot_id in (("atual", None), (TAG, anterior.snapshot_id)):
            scan = table.scan(selected_fields=colunas, snapshot_id=snapshot_id)
            linhas = scan.to_arrow().to_pylist()
            textos = sorted("|".join(str(r[c]) for c in colunas) for r in linhas)
            saida[f"{tabela}@{versao}"] = {
                "linhas": len(linhas),
                "resumo": hashlib.sha256("\n".join(textos).encode()).hexdigest(),
            }
    print("LEITURA-OK " + json.dumps(saida), flush=True)


if __name__ == "__main__":
    main()
