# Roteiro de demonstração

`make demo` roda os cenários já implementados do perfil ativo contra o Kind e imprime resultado e tempo de cada um. Um só: `scripts/demo/run.sh 2`. Cada diretório em `scenarios/` tem o teste automatizado e um README com o passo manual para apresentar ao vivo.

| Cenário | O que prova | Fase |
| --- | --- | --- |
| [1 · Ingestão governada](scenarios/01-ingestao-governada/README.md) | Spark grava bronze e silver como `svc-pipeline`, sem chave de storage | F4 |
| [2 · Mesma tabela, várias engines](scenarios/02-mesma-tabela-varias-engines/README.md) | Trino e PyIceberg leem o que o Spark gravou; time travel nas duas | F4 |

Os dados são sintéticos, com seed fixa (`pipelines/spark/jobs/gerador.py`), e a PII é fictícia por construção: CPF com dígito verificador inválido, telefone com DDD 00 e e-mail em `example.com`. `make reset-data` apaga as tabelas e refaz a ingestão.
