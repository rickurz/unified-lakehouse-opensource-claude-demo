---
name: add-component
description: Checklist para adicionar um componente novo à plataforma (versão fixada, chart, values base/dev/prod, NetworkPolicy, ServiceMonitor, perfis, teste de integração, README). Use ao introduzir qualquer componente, ex.: /add-component trino.
argument-hint: <nome do componente>
---

Adicione o componente **$ARGUMENTS** seguindo o checklist. Ao final, mostre o checklist marcado.

## Antes
- [ ] O componente está na "Stack tecnológica" do PRD? Se não, pare: componente fora do PRD exige ADR e aprovação.
- [ ] Licença aprovada pela OSI confirmada. Nada de Bitnami, nada de MinIO.
- [ ] Em qual perfil ele entra (`min`, `full`, opcional)? Entrar no `min` exige ADR com o impacto em RAM e disco (RNF-11: ≤ 12 GB de RAM e ≤ 10 GB de imagens).
- [ ] Doc oficial **da versão a fixar** lida (chart values, requisitos, segurança).

## Arquivos
- [ ] `versions.lock.yaml`: chart (repo, nome, versão) e imagens (repo, tag e digest), com a última patch estável e nunca abaixo do piso do PRD.
- [ ] Chart: oficial do upstream; próprio só se não houver, em `gitops/charts/$ARGUMENTS/` com `helm unittest`.
- [ ] Values: `gitops/values/base/$ARGUMENTS.yaml` (comum), `dev/` (Kind: 1 réplica, recursos enxutos) e `prod/` (HA, S3/RDS/KMS, Pod Identity).
- [ ] Entrada no `catalog` de `gitops/apps/values.yaml` (wave, namespace, source, lockComponent/lockValues), chave em `enabled` de `gitops/profiles/{min,full}.yaml` e caso novo em `gitops/apps/tests/apps_test.yaml`.
- [ ] Namespace no `k8s-base` da stack `bootstrap` (o Argo CD não cria namespaces).
- [ ] Segredos via `ExternalSecret` (OpenBao). Nenhum valor sensível em values.
- [ ] Namespace com labels PSA `restricted` e `NetworkPolicy` default-deny + liberações mínimas (incluindo DNS e, se precisar, Polaris/Keycloak/S3).
- [ ] Workloads com securityContext restricted, requests/limits, probes e tag fixa.
- [ ] `ServiceMonitor` (e dashboard no Grafana, se o PRD pedir).
- [ ] Login OIDC no Keycloak, se tiver UI (client na stack `config`).
- [ ] Logs de auditoria indo para o Loki, se o componente decide acesso.

## Testes e docs
- [ ] Teste de integração em `tests/integration/` comprovando que o componente funciona com a segurança ligada (OIDC, grants, NetworkPolicy).
- [ ] `make lint` verde (`helm template | kubeconform` com dev e prod).
- [ ] Linha do componente no `README.md` (tabela da stack) e, se cabível, no `docs/STATUS.md`.
