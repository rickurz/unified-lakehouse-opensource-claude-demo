"""Testes do aplicador de governança do Polaris (SEG-04, SEG-05, cenário 5), sem cluster.

Um Polaris falso em memória responde às rotas da API de management usadas pelo script.
"""

from __future__ import annotations

import copy
import importlib.util
import json
import re
import sys
import urllib.parse
from pathlib import Path
from typing import Any

import pytest
import yaml

CHART = Path(__file__).resolve().parents[1]
REPO = CHART.parents[2]
spec = importlib.util.spec_from_file_location(
    "apply_governance", CHART / "files" / "apply_governance.py"
)
ag = importlib.util.module_from_spec(spec)
sys.modules["apply_governance"] = ag
assert spec.loader is not None
spec.loader.exec_module(ag)

STORAGE = {
    "bucket": "lakehouse-dev",
    "region": "us-east-1",
    "endpoint": "http://seaweedfs-all-in-one.seaweedfs.svc.cluster.local:8333",
    "stsEndpoint": "http://seaweedfs-all-in-one.seaweedfs.svc.cluster.local:8333",
    "roleArn": "arn:aws:iam::000000000000:role/polaris-catalog-lakehouse",
    "pathStyleAccess": True,
    "kmsUnavailable": True,
}


def load_config() -> dict[str, Any]:
    """Mesma junção que o Helm faz: governance/polaris/*.yaml + storage do Dev."""
    governance: dict[str, Any] = {}
    for name in ("catalog.yaml", "principals.yaml", "grants.yaml"):
        data = yaml.safe_load(
            (REPO / "governance" / "polaris" / name).read_text(encoding="utf-8")
        )
        governance.update(data["governance"])
    return {"governance": governance, "storage": dict(STORAGE)}


class FakePolaris:
    """Estado mínimo do Polaris: catálogo, namespaces, principals, roles, ligações e grants."""

    def __init__(self) -> None:
        self.catalogs: dict[str, dict[str, Any]] = {}
        self.namespaces: set[str] = set()
        self.principals = {"root": {"service_admin"}}
        self.principal_roles = {"service_admin"}
        self.catalog_roles: dict[str, list[dict[str, Any]]] = {}
        self.prole_croles: dict[str, set[str]] = {}
        self.calls: list[tuple[str, str]] = []
        self.responses: list[Any] = []

    def request(
        self, method: str, path: str, body: Any = None, **kw: Any
    ) -> tuple[int, Any]:
        self.calls.append((method, path))
        path = path.split("?")[0]
        parts = [urllib.parse.unquote(p) for p in path.strip("/").split("/")]
        allow = kw.get("allow", ())
        # Cópia, como num servidor real: o fake não pode compartilhar objetos com o script.
        status, payload = self._route(method, parts, copy.deepcopy(body))
        self.responses.append(payload)
        if status >= 400 and status not in allow:
            raise ag.GovernanceError(f"{method} {path}: HTTP {status}")
        return status, payload

    def _route(self, method: str, p: list[str], body: Any) -> tuple[int, Any]:
        m = "/".join(p)
        if re.fullmatch(r"api/management/v1/catalogs/[^/]+", m):
            name = p[-1]
            if method == "GET":
                return (
                    (200, copy.deepcopy(self.catalogs[name]))
                    if name in self.catalogs
                    else (404, None)
                )
            if method == "PUT":
                cat = self.catalogs[name]
                assert body["currentEntityVersion"] == cat["entityVersion"]
                cat.update(
                    {k: v for k, v in body.items() if k != "currentEntityVersion"}
                )
                cat["entityVersion"] += 1
                return 200, cat
        if m == "api/management/v1/catalogs" and method == "POST":
            cat = dict(body["catalog"], entityVersion=1)
            self.catalogs[cat["name"]] = cat
            self.catalog_roles.setdefault("catalog_admin", [])
            return 201, cat
        if re.fullmatch(r"api/catalog/v1/[^/]+/namespaces", m) and method == "POST":
            ns = body["namespace"][0]
            if ns in self.namespaces:
                return 409, None
            self.namespaces.add(ns)
            return 200, {}
        if m == "api/management/v1/principal-roles":
            if method == "GET":
                return 200, {"roles": [{"name": r} for r in self.principal_roles]}
            self.principal_roles.add(body["principalRole"]["name"])
            return 201, None
        if m == "api/management/v1/principals":
            if method == "GET":
                return 200, {"principals": [{"name": n} for n in self.principals]}
            self.principals[body["principal"]["name"]] = set()
            return 201, {
                "principal": body["principal"],
                "credentials": {"clientSecret": "nao-logar"},
            }
        if re.fullmatch(r"api/management/v1/principals/[^/]+/principal-roles", m):
            name = p[4]
            if method == "GET":
                return 200, {"roles": [{"name": r} for r in self.principals[name]]}
            self.principals[name].add(body["principalRole"]["name"])
            return 201, None
        if re.fullmatch(r"api/management/v1/principals/[^/]+/principal-roles/[^/]+", m):
            self.principals[p[4]].discard(p[6])
            return 204, None
        if re.fullmatch(r"api/management/v1/catalogs/[^/]+/catalog-roles", m):
            if method == "GET":
                return 200, {"roles": [{"name": r} for r in self.catalog_roles]}
            self.catalog_roles[body["catalogRole"]["name"]] = []
            return 201, None
        if re.fullmatch(
            r"api/management/v1/catalogs/[^/]+/catalog-roles/[^/]+/grants", m
        ):
            grants = self.catalog_roles[p[6]]
            if method == "GET":
                return 200, {"grants": copy.deepcopy(grants)}
            if method == "PUT":
                grants.append(body["grant"])
                return 201, None
            grants.remove(body["grant"])
            return 201, None
        if re.fullmatch(
            r"api/management/v1/principal-roles/[^/]+/catalog-roles/[^/]+", m
        ):
            have = self.prole_croles.setdefault(p[4], set())
            if method == "GET":
                return 200, {"roles": [{"name": r} for r in have]}
            have.add(body["catalogRole"]["name"])
            return 201, None
        if re.fullmatch(
            r"api/management/v1/principal-roles/[^/]+/catalog-roles/[^/]+/[^/]+", m
        ):
            self.prole_croles[p[4]].discard(p[7])
            return 204, None
        raise AssertionError(f"rota não simulada: {method} {m}")


@pytest.fixture
def desired() -> Any:
    return ag.build_desired(load_config())


def test_aplica_o_estado_do_git(desired: Any) -> None:
    fake = FakePolaris()
    ag.reconcile(fake, desired)

    cat = fake.catalogs["lakehouse"]
    assert cat["properties"]["default-base-location"] == "s3://lakehouse-dev/lakehouse"
    assert cat["storageConfigInfo"]["allowedLocations"] == [
        "s3://lakehouse-dev/lakehouse/"
    ]
    # Credential vending com STS (ADR 0004): nada de stsUnavailable.
    assert "stsUnavailable" not in cat["storageConfigInfo"]
    assert cat["storageConfigInfo"]["roleArn"].endswith(
        ":role/polaris-catalog-lakehouse"
    )
    assert fake.namespaces == {"raw", "bronze", "silver", "gold"}
    assert fake.principals["alice.analista"] == {"analyst-vendas"}
    assert fake.principals["service-account-svc-pipeline"] == {"svc-pipeline"}
    assert "gold_writer" in fake.prole_croles["svc-pipeline"]


def test_segunda_execucao_nao_altera_nada(desired: Any) -> None:
    fake = FakePolaris()
    ag.reconcile(fake, desired)
    report = ag.reconcile(fake, desired)
    assert report.changes == []


def test_analista_nao_le_raw_nem_escreve_em_gold(desired: Any) -> None:
    """Cenário 5: as roles do analista não alcançam raw e não escrevem em lugar nenhum."""
    grants = set().union(
        *(desired.catalog_roles[c] for c in desired.assignments["analyst-vendas"])
    )
    assert not any(ns == ("raw",) for _, ns, _ in grants)
    assert all(priv in ag.HUMAN_ALLOWED_PRIVILEGES for _, _, priv in grants)


def test_so_o_pipeline_escreve_em_gold(desired: Any) -> None:
    """SEG-05: nenhuma principal role humana tem escrita em gold."""
    writers = {
        prole
        for prole, croles in desired.assignments.items()
        for c in croles
        for _, ns, priv in desired.catalog_roles[c]
        if ns == ("gold",) and priv not in ag.HUMAN_ALLOWED_PRIVILEGES
    }
    assert writers == {"svc-pipeline"}


def test_grupo_humano_com_escrita_em_gold_e_recusado() -> None:
    config = load_config()
    config["governance"]["assignments"]["data-eng"].append("gold_writer")
    with pytest.raises(ag.GovernanceError, match="SEG-05"):
        ag.build_desired(config)


def test_escrita_no_catalogo_inteiro_para_humano_e_recusada() -> None:
    config = load_config()
    config["governance"]["privilegeSets"]["browse"].append("TABLE_WRITE_DATA")
    with pytest.raises(ag.GovernanceError, match="SEG-05"):
        ag.build_desired(config)


def test_revoga_grant_e_ligacao_fora_do_git(desired: Any) -> None:
    fake = FakePolaris()
    ag.reconcile(fake, desired)
    # Alterações à mão: grant extra no raw_reader e gold_writer ligado ao data-eng.
    fake.catalog_roles["raw_reader"].append(
        {"type": "namespace", "namespace": ["raw"], "privilege": "TABLE_DROP"}
    )
    fake.prole_croles["data-eng"].add("gold_writer")
    fake.principals["alice.analista"].add("data-eng")

    report = ag.reconcile(fake, desired)

    assert {
        "type": "namespace",
        "namespace": ["raw"],
        "privilege": "TABLE_DROP",
    } not in fake.catalog_roles["raw_reader"]
    assert "gold_writer" not in fake.prole_croles["data-eng"]
    assert fake.principals["alice.analista"] == {"analyst-vendas"}
    assert len(report.changes) == 3


def test_objetos_reservados_e_avulsos_nao_sao_tocados(desired: Any) -> None:
    fake = FakePolaris()
    fake.principals["manual"] = set()
    ag.reconcile(fake, desired)
    report = ag.reconcile(fake, desired)
    assert fake.principals["root"] == {"service_admin"}
    assert "manual" in fake.principals
    assert any("manual" in d for d in report.drift)
    assert not any(m == "DELETE" and "catalog_admin" in path for m, path in fake.calls)


def test_corrige_storage_divergente(desired: Any) -> None:
    fake = FakePolaris()
    ag.reconcile(fake, desired)
    fake.catalogs["lakehouse"]["storageConfigInfo"]["roleArn"] = (
        "arn:aws:iam::000000000000:role/outra"
    )
    report = ag.reconcile(fake, desired)
    assert fake.catalogs["lakehouse"]["storageConfigInfo"]["roleArn"].endswith(
        "polaris-catalog-lakehouse"
    )
    assert report.changes == ["catálogo lakehouse: storage/local base atualizados"]


def test_credenciais_do_principal_nao_vao_para_o_log(
    desired: Any, caplog: pytest.LogCaptureFixture
) -> None:
    fake = FakePolaris()
    with caplog.at_level("DEBUG"):
        ag.reconcile(fake, desired)
    assert "nao-logar" not in caplog.text


@pytest.mark.parametrize(
    ("mutate", "message"),
    [
        (lambda g: g["principals"].update({"root": ["data-eng"]}), "reservado"),
        (lambda g: g["principals"].update({"x": ["inexistente"]}), "não declaradas"),
        (
            lambda g: g["catalogRoles"].update(
                {"r": [{"namespace": "sandbox", "set": "read"}]}
            ),
            "namespace",
        ),
        (
            lambda g: g["catalogRoles"].update(
                {"r": [{"namespace": "raw", "set": "tudo"}]}
            ),
            "conjunto",
        ),
        (
            lambda g: g["assignments"].update({"steward": ["nao_existe"]}),
            "não declarados",
        ),
    ],
)
def test_configuracao_invalida_falha_antes_de_chamar_o_polaris(
    mutate: Any, message: str
) -> None:
    config = load_config()
    mutate(config["governance"])
    with pytest.raises(ag.GovernanceError, match=message):
        ag.build_desired(config)


def test_principals_espelham_os_usuarios_de_demonstracao() -> None:
    """Todo usuário de demonstração tem principal com a role do seu grupo (SEG-04)."""
    users = yaml.safe_load(
        (REPO / "infra" / "envs" / "dev" / "demo-users.yaml").read_text(
            encoding="utf-8"
        )
    )
    principals = load_config()["governance"]["principals"]
    for user, cfg in users["users"].items():
        assert principals.get(user) == [cfg["group"]], user


def test_dry_run_valida_sem_rede(tmp_path: Path) -> None:
    cfg = tmp_path / "governance.json"
    cfg.write_text(json.dumps(load_config()), encoding="utf-8")
    assert ag.main(["--config", str(cfg), "--dry-run"]) == 0


# --- Revisão de segurança da F3 ---------------------------------------------------------------


@pytest.mark.parametrize(
    "privilege",
    [
        "CATALOG_MANAGE_ACCESS",
        "VIEW_CREATE",
        "NAMESPACE_DROP",
        "CATALOG_MANAGE_METADATA",
    ],
)
def test_humano_so_le_no_catalogo_inteiro(privilege: str) -> None:
    """Lista de permitidos: nada além de leitura no escopo catalog para humanos (SEG-05)."""
    config = load_config()
    config["governance"]["privilegeSets"]["browse"].append(privilege)
    with pytest.raises(ag.GovernanceError, match="SEG-05"):
        ag.build_desired(config)


def test_humano_nao_cria_view_em_gold() -> None:
    config = load_config()
    config["governance"]["privilegeSets"]["read"].append("VIEW_CREATE")
    with pytest.raises(ag.GovernanceError, match="SEG-05"):
        ag.build_desired(config)


@pytest.mark.parametrize(
    ("principal", "roles"),
    [
        ("eduardo.eng", ["data-eng", "svc-pipeline"]),
        ("service-account-svc-pipeline", ["svc-pipeline", "data-eng"]),
        ("service-account-svc-smoke", ["svc-pipeline"]),
    ],
)
def test_role_de_servico_e_exclusiva_do_seu_service_account(
    principal: str, roles: list[str]
) -> None:
    config = load_config()
    config["governance"]["principals"][principal] = roles
    with pytest.raises(ag.GovernanceError, match="exclusivas"):
        ag.build_desired(config)


def test_yaml_nao_desliga_a_protecao_de_gold() -> None:
    config = load_config()
    config["governance"]["writeProtectedNamespaces"] = ["bronze"]
    config["governance"]["assignments"]["data-eng"].append("gold_writer")
    with pytest.raises(ag.GovernanceError, match="SEG-05"):
        ag.build_desired(config)


@pytest.mark.parametrize(
    "key", ["principalRoles", "principals", "catalogRoles", "assignments"]
)
def test_arquivo_de_governanca_ausente_nao_revoga_tudo(key: str) -> None:
    config = load_config()
    config["governance"].pop(key)
    with pytest.raises(ag.GovernanceError, match=key):
        ag.build_desired(config)


def test_revoga_grant_em_tabela_dado_a_mao(desired: Any) -> None:
    fake = FakePolaris()
    ag.reconcile(fake, desired)
    manual = {
        "type": "table",
        "namespace": ["gold"],
        "tableName": "vendas",
        "privilege": "TABLE_WRITE_DATA",
    }
    fake.catalog_roles["gold_reader"].append(manual)
    report = ag.reconcile(fake, desired)
    assert manual not in fake.catalog_roles["gold_reader"]
    assert any("gold.vendas" in c for c in report.changes)


def test_grant_de_tipo_desconhecido_vira_divergencia(desired: Any) -> None:
    fake = FakePolaris()
    ag.reconcile(fake, desired)
    fake.catalog_roles["raw_reader"].append(
        {"type": "policy", "privilege": "POLICY_READ"}
    )
    report = ag.reconcile(fake, desired)
    assert any("policy" in d for d in report.drift)


def test_extra_value_files_do_app_existem() -> None:
    """ignoreMissingValueFiles não pode esconder um arquivo de governança renomeado."""
    apps = yaml.safe_load(
        (REPO / "gitops" / "apps" / "values.yaml").read_text(encoding="utf-8")
    )
    files = [
        f for app in apps["catalog"].values() for f in app.get("extraValueFiles") or []
    ]
    assert files, "polaris-bootstrap deveria declarar extraValueFiles"
    for f in files:
        assert (REPO / f).is_file(), f


def test_volumes_do_bootstrap_iguais_em_base_e_dev() -> None:
    """O Helm substitui listas: o dev repete os volumes do base e só soma a CA de Dev."""
    values = REPO / "gitops" / "values"
    base = yaml.safe_load(
        (values / "base" / "polaris.yaml").read_text(encoding="utf-8")
    )
    dev = yaml.safe_load((values / "dev" / "polaris.yaml").read_text(encoding="utf-8"))
    for vol in base["extraVolumes"]:
        assert vol in dev["extraVolumes"], vol["name"]


def test_arquivos_de_governanca_so_declaram_governance() -> None:
    """Um patch em governance/polaris não pode mexer em imagem, storage, rede ou secrets do chart."""
    for f in sorted((REPO / "governance" / "polaris").glob("*.yaml")):
        data = yaml.safe_load(f.read_text(encoding="utf-8"))
        assert set(data) == {"governance"}, f.name


def test_propriedades_do_catalogo_vem_do_yaml(desired: Any) -> None:
    """drop-with-purge ligado (limpeza dos arquivos); o local base não pode ser sobrescrito."""
    props = desired.catalog["properties"]
    assert props["polaris.config.drop-with-purge.enabled"] == "true"
    config = load_config()
    config["governance"]["catalog"]["properties"] = {
        "default-base-location": "s3://outro/"
    }
    assert ag.build_desired(config).catalog["properties"]["default-base-location"] == (
        "s3://lakehouse-dev/lakehouse"
    )


def test_liga_propriedade_nova_em_catalogo_existente(desired: Any) -> None:
    fake = FakePolaris()
    ag.reconcile(fake, desired)
    fake.catalogs["lakehouse"]["properties"].pop(
        "polaris.config.drop-with-purge.enabled"
    )
    report = ag.reconcile(fake, desired)
    assert any("local base" in c for c in report.changes)
    props = fake.catalogs["lakehouse"]["properties"]
    assert props["polaris.config.drop-with-purge.enabled"] == "true"
