"""Ingestão de vendas: bronze e silver no Apache Iceberg pelo Polaris (cenário 1; RF-01, RF-02).

Roda como svc-pipeline num SparkApplication (gitops/charts/spark-jobs). A configuração do catálogo
vem do sparkConf; a credencial OIDC, das variáveis CLIENT_ID e CLIENT_SECRET do driver. O job nunca
tem chave de storage: o Polaris entrega credenciais temporárias por tabela (cenário 6).

Para cada lote do gerador:
  bronze  regrava a partição do lote (_lote) com os dados como chegaram;
  silver  MERGE pela chave, só com registros mais novos, com CPF e e-mail normalizados.
Depois do lote 1, a tag lote_1 marca o snapshot usado na demonstração de time travel (cenário 2).
Repetir o job não duplica nem altera dados.

Argumentos:
  --reset   apaga as tabelas antes (make reset-data)
"""

from __future__ import annotations

import argparse
import json
import os
import sys

import gerador
from pyspark.sql import DataFrame, SparkSession
from pyspark.sql import functions as F

CATALOGO = "lakehouse"

ESQUEMAS = {
    "clientes": (
        "cliente_id BIGINT, nome STRING, cpf STRING, email STRING, telefone STRING, "
        "uf STRING, dominio STRING, atualizado_em TIMESTAMP"
    ),
    "pedidos": (
        "pedido_id BIGINT, cliente_id BIGINT, dominio STRING, valor DECIMAL(12,2), "
        "status STRING, atualizado_em TIMESTAMP"
    ),
}
CHAVES = {"clientes": "cliente_id", "pedidos": "pedido_id"}
FONTES = {"clientes": gerador.clientes, "pedidos": gerador.pedidos}


def cria_sessao() -> SparkSession:
    vazadas = [k for k in os.environ if k.startswith(("AWS_", "S3_"))]
    if vazadas:
        sys.exit(f"o job não deveria ter credencial de storage no ambiente: {vazadas}")
    credencial = f"{os.environ['CLIENT_ID']}:{os.environ['CLIENT_SECRET']}"
    return (
        SparkSession.builder.appName("ingestao-vendas")
        .config(f"spark.sql.catalog.{CATALOGO}.credential", credencial)
        .getOrCreate()
    )


def cria_tabelas(spark: SparkSession, tabela: str) -> None:
    propriedades = "TBLPROPERTIES ('format-version' = '2')"
    spark.sql(
        f"CREATE TABLE IF NOT EXISTS {CATALOGO}.bronze.{tabela} "
        f"({ESQUEMAS[tabela]}, _lote INT, _ingerido_em TIMESTAMP) "
        f"USING iceberg PARTITIONED BY (_lote) {propriedades}"
    )
    spark.sql(
        f"CREATE TABLE IF NOT EXISTS {CATALOGO}.silver.{tabela} ({ESQUEMAS[tabela]}) "
        f"USING iceberg PARTITIONED BY (dominio) {propriedades}"
    )


def grava_bronze(spark: SparkSession, tabela: str, lote: int) -> None:
    colunas = [c.split()[0] for c in ESQUEMAS[tabela].split(", ")]
    linhas = [tuple(linha[c] for c in colunas) for linha in FONTES[tabela](lote)]
    (
        spark.createDataFrame(linhas, ESQUEMAS[tabela])
        .withColumn("_lote", F.lit(lote).cast("int"))
        .withColumn("_ingerido_em", F.current_timestamp())
        .writeTo(f"{CATALOGO}.bronze.{tabela}")
        .overwritePartitions()
    )


def para_silver(bronze: DataFrame) -> DataFrame:
    """Normalização da silver (gerador.silver aplica as mesmas regras para o resultado esperado)."""
    df = bronze.drop("_lote", "_ingerido_em")
    if "cpf" in df.columns:
        df = df.withColumn("cpf", F.regexp_replace("cpf", "[^0-9]", "")).withColumn(
            "email", F.lower(F.trim("email"))
        )
    return df


def grava_silver(spark: SparkSession, tabela: str, lote: int) -> None:
    bronze = spark.table(f"{CATALOGO}.bronze.{tabela}").where(F.col("_lote") == lote)
    alvo = f"{CATALOGO}.silver.{tabela}"
    chave = CHAVES[tabela]
    # mergeInto, e não MERGE com view temporária: no Spark 4.1.4 a view de um DataFrame sobre tabela
    # Iceberg não é resolvida no MERGE copy-on-write ("No plan for TableReference").
    (
        para_silver(bronze)
        .alias("s")
        .mergeInto(alvo, F.expr(f"{alvo}.{chave} = s.{chave}"))
        .whenMatched(F.expr(f"s.atualizado_em > {alvo}.atualizado_em"))
        .updateAll()
        .whenNotMatched()
        .insertAll()
        .merge()
    )


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--reset", action="store_true")
    args = parser.parse_args()

    spark = cria_sessao()
    contagens: dict[str, int] = {}
    for tabela in ESQUEMAS:
        if args.reset:
            for camada in ("silver", "bronze"):
                spark.sql(f"DROP TABLE IF EXISTS {CATALOGO}.{camada}.{tabela} PURGE")
        cria_tabelas(spark, tabela)
        for lote in gerador.LOTES:
            grava_bronze(spark, tabela, lote)
            grava_silver(spark, tabela, lote)
            if lote == 1:
                spark.sql(
                    f"ALTER TABLE {CATALOGO}.silver.{tabela} "
                    "CREATE TAG IF NOT EXISTS lote_1"
                )
        for camada in ("bronze", "silver"):
            nome = f"{camada}.{tabela}"
            contagens[nome] = spark.table(f"{CATALOGO}.{nome}").count()

    # Linha lida pelo teste do cenário 1 (só contagens, nenhum dado).
    resultado = {"client": os.environ["CLIENT_ID"], "linhas": contagens}
    print("INGESTAO-OK " + json.dumps(resultado), flush=True)
    spark.stop()


if __name__ == "__main__":
    main()
