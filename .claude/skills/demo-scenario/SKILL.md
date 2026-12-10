---
name: demo-scenario
description: Cria ou ajusta um cenário do roteiro de demonstração (1 a 11) em demo/, com teste automatizado executado por make demo e passo manual equivalente para apresentação ao vivo. Use ex.: /demo-scenario 4.
argument-hint: <número do cenário, 1 a 11>
---

Crie ou ajuste o **cenário $ARGUMENTS** do roteiro de demonstração.

1. Leia o cenário $ARGUMENTS em `docs/PRD.md` ("Roteiro de demonstração") e os requisitos que ele prova (RF-/SEG-).
2. Identifique o perfil: cenários 1–7 rodam no `min`; 8–11 só no `full`.
3. Estrutura em `demo/`:
   - `demo/scenarios/<NN>-<slug>/test_*.py`: teste automatizado (pytest) com o resultado esperado. Teste positivo **e** negativo quando o cenário é de acesso (ex.: analista vê CPF mascarado *e* steward vê em claro).
   - `demo/scenarios/<NN>-<slug>/README.md`: passo manual para apresentação ao vivo (URL, usuário de demo, o que clicar ou digitar, o que a plateia deve ver).
   - Dados: só sintéticos com PII fictícia, gerados com seed fixa pelo gerador em `demo/`. Nunca dados reais.
4. Os testes usam os usuários de demonstração (credenciais lidas do OpenBao em tempo de execução, como em `make credentials`), nunca senhas fixas.
5. Cada cenário é independente e idempotente: pode rodar sozinho e repetido sem `make reset-data`.
6. `make demo` precisa listar o cenário com o resultado (ok/falha) e o tempo.
7. Rode o cenário no Kind e confirme verde; então atualize o `docs/STATUS.md`.
