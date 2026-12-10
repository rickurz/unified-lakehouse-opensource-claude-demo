---
name: implement-phase
description: Implementa uma fase do plano do PRD (F0 a F9). Lê a fase, o STATUS e os ADRs, propõe um plano para aprovação e só então implementa e verifica. Use quando o usuário pedir para implementar/começar uma fase, ex.: /implement-phase F3.
argument-hint: <fase, ex.: F3>
disable-model-invocation: true
---

Implemente a fase **$ARGUMENTS** do projeto Unified Lakehouse.

## 1. Contexto (antes de qualquer edição)
- Leia em `docs/PRD.md`: a seção `### $ARGUMENTS · ...` do "Plano de implementação e gates", a linha da fase no "Roteiro por fase" e os requisitos (RF-/SEG-/RNF-) e cenários citados por ela.
- Leia `docs/STATUS.md`. Se a fase anterior não estiver com o aceite verde, **pare** e informe o usuário.
- Leia os ADRs em `docs/adr/` e as regras em `.claude/rules/` relevantes.
- Confira a branch: deve ser `fase/$ARGUMENTS-<nome>`. Se estiver na `main`, crie a branch (`git switch -c fase/$ARGUMENTS-<nome>`).

## 2. Plano (pare para aprovação)
Apresente ao usuário, de forma objetiva:
- Arquivos e diretórios a criar ou alterar.
- Componentes e versões a fixar em `versions.lock.yaml` (consulte a doc oficial/release notes para a última patch estável; nunca abaixo do piso do PRD).
- Testes que comprovam cada critério de aceite (unidade, integração, cenário).
- Impacto no orçamento de recursos do perfil `min` (RNF-11).
- Riscos e decisões fora do PRD (cada uma vira ADR em `docs/adr/NNNN-titulo.md`).

Espere a aprovação explícita antes de editar.

## 3. Implementação
- Componente novo: siga `/add-component <nome>`.
- Antes de configurar um componente, leia a doc oficial da versão fixada.
- Mantenha o Makefile como interface única: o CI usa os mesmos alvos.
- Alvos de fases futuras continuam falhando com mensagem clara (`not_implemented`).
- Os hooks formatam e bloqueiam o proibido; se um hook bloquear, ajuste a abordagem em vez de contorná-lo.

## 4. Verificação e entrega
- Rode `/verify-phase $ARGUMENTS`.
- Em paralelo, peça revisão aos subagents `k8s-reviewer` e `security-reviewer`; cada achado vira correção ou issue.
- Atualize `docs/STATUS.md` (fase, checklist de aceite, pendências) e `CHANGELOG.md` (seção Unreleased).
- Commits em Conventional Commits citando IDs (ex.: `feat(polaris): grants por domínio [SEG-04]`).
- Só abra o PR (`gh pr create`) se o usuário pedir; o corpo inclui o checklist de aceite da fase.
