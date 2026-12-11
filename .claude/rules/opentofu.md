# Regras de OpenTofu

## Versões e providers
- `required_version = "~> 1.12"` em todo módulo e stack; providers com `required_providers` e versão restrita.
- `.terraform.lock.hcl` é versionado em cada stack (`infra/envs/*/*`); módulos não têm lock.
- Versão do binário em `.mise.toml`. Não use `terraform`.

## Stacks e state
- Uma stack por camada (PRD, "Divisão de responsabilidades"): `cluster` → `bootstrap` → `secrets` → `config` (ADR 0003); Prod tem `aws` no lugar de `cluster`. Cada uma com state próprio.
- Dependências entre stacks via `terraform_remote_state` ou outputs passados pelo Makefile. Nada de `depends_on` entre stacks.
- Dev: backend `local` em `infra/envs/dev/.state/<stack>.tfstate` (ignorado pelo Git).
- Prod (referência): backend `s3` com `use_lockfile = true`; nunca inicializado no projeto.
- Criptografia de state e plan sempre ligada: bloco `terraform { encryption { ... } }` com `key_provider "pbkdf2"` em Dev (passphrase vinda de variável de ambiente, nunca do Git) e `key_provider "aws_kms"` em Prod.

## Módulos
- `infra/modules/<nome>/` com `main.tf`, `variables.tf`, `outputs.tf`, `versions.tf` e `tests/*.tftest.hcl`.
- Toda variável com `type`, `description` e `validation` quando o domínio for restrito (ex.: `profile` ∈ {min, full}).
- Todo output com `description`.
- Módulos de Dev e Prod equivalentes expõem a **mesma interface de outputs** (ex.: storage: `endpoint`, `region`, `bucket`), para que os values e o Polaris não mudem por ambiente.
- Módulos `aws-*`: testados só com `tofu test` + `mock_provider "aws"`. Sem credenciais, sem `plan` real, sem `apply`.

## Limites de responsabilidade
- OpenTofu não gerencia releases Helm da camada 2 (plataforma): isso é do Argo CD. Na stack `bootstrap` só entram Cilium, namespaces base (`k8s-base`), cert-manager, OpenBao, External Secrets, Argo CD e a Application raiz. O Envoy Gateway é camada 2 (ADR 0002).
- Versões vêm do `versions.lock.yaml` via `yamldecode(file(...))`; nunca repita versão ou digest em `.tf`.
- Configuração lógica do OpenBao (provider `vault`) fica na stack `secrets`; a do Keycloak (provider `keycloak/keycloak`), na stack `config`.

## Execução
- `tofu apply`/`destroy` só em `infra/envs/dev`, normalmente via `make up`/`make down`. O hook `guard-commands.sh` bloqueia o resto.
- Antes de concluir: `tofu fmt`, `tofu validate`, `tflint` e `tofu test` do módulo alterado (`make lint test`).
