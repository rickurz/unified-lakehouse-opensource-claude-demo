---
name: verify-phase
description: Verifica os critérios de aceite de uma fase do PRD delegando ao subagent test-runner (lint, testes, Kind e cenários) e atualiza o docs/STATUS.md. Use depois de implementar uma fase, ex.: /verify-phase F3.
argument-hint: <fase, ex.: F3>
---

Verifique a fase **$ARGUMENTS**.

1. Leia o bloco **Aceite** da fase `$ARGUMENTS` em `docs/PRD.md` e liste os critérios.
2. Monte o pedido ao subagent `test-runner`:
   - sempre: `make lint` e `make test`;
   - a partir da F1: `make up PROFILE=<perfil da fase>` (F0–F5: `min`; F6–F9: `full`, só se a máquina tiver ≥ 32 GB; senão, reporte como pendente de `make gate-full`);
   - os testes de integração e os cenários já disponíveis até esta fase (F4: 1–2; F5: 1–7; F6: 8; F7: 9–10; F8: 11).
3. Compare o resumo do `test-runner` com cada critério de aceite. Critério que o test-runner não cobre (ex.: "CI roda em PR", "Argo CD acessível em HTTPS") precisa de evidência própria ou fica marcado como pendente, nunca como verde.
4. Atualize `docs/STATUS.md`:
   - tabela de fases com o estado de `$ARGUMENTS` (`em andamento`, `aceite verde` ou `bloqueada`);
   - checklist de aceite com evidência curta por item (comando + resultado, data);
   - pendências e falhas abertas.
5. Responda ao usuário com o veredito por critério (verde/vermelho/pendente) e os próximos passos.
