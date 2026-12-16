# Cenário 1 · Ingestão governada

Um job Spark rodando como `svc-pipeline` grava clientes e pedidos em `bronze` e `silver` pelo Polaris (RF-01, RF-02, SEG-03).

**Automatizado:** `scripts/demo/run.sh 1`

## Ao vivo

1. Rode `scripts/demo/ingest.sh`. Em outro terminal, acompanhe o driver e o executor (com o `--kubeconfig` que o `make up` mostra no fim):

   ```bash
   kubectl --context kind-lakehouse -n spark get pods -w
   ```

2. Ao fim, o script mostra as linhas por tabela. São dois lotes: o segundo traz registros novos e corrige registros do primeiro (MERGE na silver).

3. Mostre de onde vem o acesso. O driver só recebe o client OIDC `svc-pipeline`:

   ```bash
   kubectl --context kind-lakehouse -n spark get pod -l spark-role=driver -o yaml | grep -A4 secretKeyRef
   ```

**O que a plateia deve ver:** o job termina com 220 clientes e 1.100 pedidos na silver, e o pod não tem chave de storage: o Polaris entrega credenciais temporárias por tabela.
