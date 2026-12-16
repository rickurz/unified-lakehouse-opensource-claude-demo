# Cenário 2 · Mesma tabela, várias engines

A tabela que o Spark gravou é lida no Trino e no PyIceberg, e o time travel volta ao snapshot anterior (RF-08, RF-09).

**Automatizado:** `scripts/demo/run.sh 2` (roda a ingestão antes, se ainda não houver dados)

## Ao vivo

1. Abra <https://trino.lakehouse.localtest.me> e entre como `sergio.steward` (senha em `make credentials`). É a interface de acompanhamento de queries do Trino.

2. Consulte com o [Trino CLI](https://trino.io/docs/current/client/cli.html), que abre o login no navegador:

   ```bash
   trino --server https://trino.lakehouse.localtest.me --external-authentication \
     --truststore-path infra/envs/dev/.state/work/lakehouse-dev-ca.crt
   ```

   ```sql
   SELECT status, count(*) FROM lakehouse.silver.pedidos GROUP BY status;
   SELECT status, count(*) FROM lakehouse.silver.pedidos FOR VERSION AS OF 'lote_1' GROUP BY status;
   ```

3. Leia a mesma tabela com o PyIceberg, num pod do cluster:

   ```bash
   scripts/demo/pyiceberg-pod.sh demo-pyiceberg ler_silver.py
   ```

4. Entre no CLI como `alice.analista` e consulte `lakehouse.bronze.pedidos`: acesso negado. O steward lê a mesma tabela.

**O que a plateia deve ver:** 1.100 pedidos hoje e 1.000 na versão `lote_1`, todos `aberto`; no PyIceberg, as mesmas contagens.

Até a F5 (OPA), quem lê a `silver` vê CPF, e-mail e telefone em claro. A PII é fictícia; a máscara é o cenário 4.
