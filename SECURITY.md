# Política de segurança

## Reportando vulnerabilidades

**Não abra issue pública.** Use o [reporte privado de vulnerabilidade do GitHub](https://github.com/rickurz/unified-lakehouse-opensource-claude-demo/security/advisories/new) (aba *Security* → *Report a vulnerability*).

Inclua: componente e versão afetados, passos para reproduzir, impacto e, se possível, uma sugestão de correção. Respondemos em até 7 dias.

Vulnerabilidades dos projetos upstream (Polaris, Trino, Keycloak etc.) devem ser reportadas também aos respectivos projetos.

## Escopo e avisos

- Este repositório é uma **prova de conceito** para demonstração e estudo, não um produto pronto para produção.
- **As credenciais de demonstração não são para uso real.** Elas são geradas no bootstrap de cada cluster local, guardadas no OpenBao e exibidas por `make credentials`; nenhuma senha fica no repositório.
- Os dados de demonstração são sintéticos, com PII fictícia. Nunca carregue dados reais num ambiente de demonstração.
- O ambiente Dev (Kind) usa simplificações documentadas que **não** devem ir para produção: SeaweedFS com chaves estáticas (`stsUnavailable: true`), OpenBao em modo dev, CA self-signed.
- Os módulos AWS são referência validada só estaticamente. Quem implantar deve seguir o checklist em `docs/aws.md` (F9).

## Versões suportadas

Só a última release recebe correções de segurança.
