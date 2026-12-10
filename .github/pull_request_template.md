## O quê e por quê

<!-- Resumo da mudança. Cite a fase (F0–F9) e os IDs do PRD (RF-, SEG-, RNF-, cenários). -->

Fase: <!-- ex.: F3 -->
Requisitos: <!-- ex.: RF-02, SEG-04 -->

## Checklist de aceite da fase

<!-- Copie o bloco "Aceite" da fase em docs/PRD.md e marque com evidência. -->

- [ ] ...

## Verificação

- [ ] `make lint` verde
- [ ] `make test` verde
- [ ] `make up PROFILE=min && make demo` verde (a partir da fase em que existe)
- [ ] `docs/STATUS.md` e `CHANGELOG.md` atualizados
- [ ] ADR criado para decisões fora do PRD
- [ ] Nenhum segredo, imagem Bitnami ou versão sem fixar
