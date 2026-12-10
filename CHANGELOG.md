# Changelog

Formato baseado em [Keep a Changelog](https://keepachangelog.com/pt-BR/1.1.0/); versões em [SemVer](https://semver.org/lang/pt-BR/). Cada release passa pelos dois gates.

## [Unreleased]

### Adicionado
- F0: estrutura do repositório, `Makefile` (`PROFILE=min|full`, `ENV=dev|prod`), `.mise.toml`, `versions.lock.yaml`, perfis `gitops/profiles/{min,full}.yaml`.
- F0: configuração do Claude Code em `.claude/` (regras, subagents `test-runner`, `k8s-reviewer` e `security-reviewer`, skills `/implement-phase`, `/verify-phase`, `/add-component` e `/demo-scenario`, hooks de guarda, formatação, lint e reinjeção de status) e testes dos hooks.
- F0: pre-commit e CI de lint (`lint.yml`) e do gate mínimo (`gate-min.yml`, ainda vazio).
- F0: ADR 0001 (stack base), README, LICENSE (Apache 2.0), CONTRIBUTING, SECURITY, CODE_OF_CONDUCT, templates de issue e PR, Dependabot.
- F1: cluster Kind (registro local, sem kube-proxy) e stacks OpenTofu `cluster` e `bootstrap` com state criptografado [RNF-06].
- F1: Cilium 1.20.5, cert-manager v1.21.3 com CA de Dev, Argo CD 3.6.6 (cache Valkey, AppProject `lakehouse`) e app-of-apps por perfil com versões do `versions.lock.yaml` [RNF-09].
- F1: Envoy Gateway v1.10.1 e chart `platform-ingress`: Argo CD em `https://argocd.lakehouse.localtest.me` [SEG-13, SEG-14].
- F1: `make up`, `make down`, `make smoke`, testes de integração em `tests/smoke/f1/` e `gate-min` subindo o perfil `min` [RNF-11].
- F1: ADR 0002 (base do cluster e layout GitOps).

### Alterado
- F1: perfis usam a chave `enabled` (antes `components`); `guard-commands.sh` resolve variáveis em cadeia, recusa nomes de comando não literais e exige todas as ocorrências de `--context` no Kind.
