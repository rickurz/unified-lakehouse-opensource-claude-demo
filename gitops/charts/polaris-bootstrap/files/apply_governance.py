"""Aplica governance/polaris/*.yaml no Polaris pela API de management (camada 4 do PRD).

Roda como Job do chart polaris-bootstrap, com a imagem oficial do Python e só a biblioteca padrão.
O Helm junta os YAMLs de governance/polaris/ (chave `governance`) e o storage do ambiente num JSON
que este script lê. A credencial é a do principal root (bootstrap do realm), vinda de um Secret.

Reconciliação (idempotente; pode rodar quantas vezes for preciso):
  - cria o catálogo (ou corrige o storage e o local base) e os namespaces;
  - cria principal roles, principals e catalog roles declarados;
  - para os principals, principal roles e catalog roles declarados, deixa as ligações e os grants
    iguais aos do Git: o que falta é concedido e o que sobra é revogado;
  - o que não é declarado (root, service_admin, catalog_admin e objetos criados à mão) não é
    alterado: aparece só como aviso de divergência.

Segurança: as credenciais que o Polaris devolve ao criar um principal são descartadas e nunca vão
para o log. Os usuários autenticam pelo Keycloak (SEG-04); o principal só ancora as roles.
"""

from __future__ import annotations

import argparse
import json
import logging
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass, field
from typing import Any

LOG = logging.getLogger("polaris-governance")

MGMT = "/api/management/v1"
CATALOG_API = "/api/catalog/v1"
# Objetos que o Polaris cria no bootstrap: nunca gerenciados (nem revogados) por este script.
RESERVED_PRINCIPALS = {"root"}
RESERVED_PRINCIPAL_ROLES = {"service_admin"}
RESERVED_CATALOG_ROLES = {"catalog_admin"}
# Lista de permitidos (SEG-05): no catálogo inteiro e nos namespaces protegidos, uma principal
# role humana só recebe estes privilégios de leitura. Qualquer outro (escrita, DDL, metadados,
# CATALOG_MANAGE_ACCESS, privilégios novos de versões futuras) faz a configuração ser recusada.
HUMAN_ALLOWED_PRIVILEGES = {
    "CATALOG_LIST",
    "CATALOG_READ_PROPERTIES",
    "NAMESPACE_LIST",
    "NAMESPACE_READ_PROPERTIES",
    "TABLE_LIST",
    "TABLE_READ_PROPERTIES",
    "TABLE_READ_DATA",
    "VIEW_LIST",
    "VIEW_READ_PROPERTIES",
}
# Namespaces sempre protegidos, mesmo que o YAML não os liste (o YAML só pode acrescentar).
ALWAYS_PROTECTED = {"gold"}
SERVICE_ROLE_PREFIX = "svc-"
SERVICE_PRINCIPAL_PREFIX = "service-account-"


class GovernanceError(Exception):
    """Configuração inválida ou chamada recusada pelo Polaris."""


# --- Modelo desejado (puro, testado sem Polaris) ---------------------------------------------


# (tipo, caminho, privilégio). Caminho: () no catálogo, (ns,) no namespace, (ns, nome) em
# tabela ou view.
Grant = tuple[str, tuple[str, ...], str]


@dataclass(frozen=True)
class Desired:
    catalog: dict[str, Any]
    namespaces: list[str]
    principal_roles: set[str]
    principals: dict[str, set[str]]
    catalog_roles: dict[str, set[Grant]]
    assignments: dict[str, set[str]]


def build_desired(config: dict[str, Any]) -> Desired:
    """Valida a configuração e devolve o estado desejado."""
    gov = config.get("governance") or {}
    storage = config.get("storage") or {}
    cat = gov.get("catalog") or {}
    for key in ("name", "prefix", "namespaces"):
        if not cat.get(key):
            raise GovernanceError(f"governance.catalog.{key} é obrigatório")
    # Sem estes blocos (arquivo renomeado ou ausente), a reconciliação revogaria todos os grants.
    for key in ("principalRoles", "principals", "catalogRoles", "assignments"):
        if not gov.get(key):
            raise GovernanceError(
                f"governance.{key} é obrigatório e não pode ser vazio"
            )
    for key in ("bucket", "region", "endpoint", "roleArn"):
        if not storage.get(key):
            raise GovernanceError(f"storage.{key} é obrigatório")

    prefix = str(cat["prefix"]).strip("/")
    location = f"s3://{storage['bucket']}/{prefix}"
    storage_info: dict[str, Any] = {
        "storageType": "S3",
        "allowedLocations": [f"{location}/"],
        "roleArn": storage["roleArn"],
        "region": storage["region"],
        "endpoint": storage["endpoint"],
        "pathStyleAccess": bool(storage.get("pathStyleAccess", False)),
        "kmsUnavailable": bool(storage.get("kmsUnavailable", False)),
    }
    for optional in ("stsEndpoint", "endpointInternal", "externalId"):
        if storage.get(optional):
            storage_info[optional] = storage[optional]
    catalog = {
        "type": "INTERNAL",
        "name": cat["name"],
        # Propriedades extras do YAML (strings na API); o local base sempre vem do prefixo.
        "properties": {
            **{str(k): str(v) for k, v in (cat.get("properties") or {}).items()},
            "default-base-location": location,
        },
        "storageConfigInfo": storage_info,
    }
    namespaces = [str(n) for n in cat["namespaces"]]

    principal_roles = set(gov.get("principalRoles") or [])
    reserved = principal_roles & RESERVED_PRINCIPAL_ROLES
    if reserved:
        raise GovernanceError(
            f"principal roles reservadas não são gerenciadas: {sorted(reserved)}"
        )

    principals: dict[str, set[str]] = {}
    for name, roles in (gov.get("principals") or {}).items():
        if name in RESERVED_PRINCIPALS:
            raise GovernanceError(f"principal reservado não é gerenciado: {name}")
        unknown = set(roles or []) - principal_roles
        if unknown:
            raise GovernanceError(
                f"principal {name}: principal roles não declaradas {sorted(unknown)}"
            )
        principals[name] = set(roles or [])
        check_service_principal(name, principals[name])

    sets = {k: list(v or []) for k, v in (gov.get("privilegeSets") or {}).items()}
    catalog_roles: dict[str, set[Grant]] = {}
    for role, grants in (gov.get("catalogRoles") or {}).items():
        if role in RESERVED_CATALOG_ROLES:
            raise GovernanceError(f"catalog role reservado não é gerenciado: {role}")
        resolved: set[Grant] = set()
        for g in grants or []:
            set_name = g.get("set")
            if set_name not in sets:
                raise GovernanceError(
                    f"catalog role {role}: conjunto de privilégios desconhecido {set_name!r}"
                )
            if g.get("scope") == "catalog":
                target: tuple[str, str | None] = ("catalog", None)
            elif g.get("namespace"):
                if g["namespace"] not in namespaces:
                    raise GovernanceError(
                        f"catalog role {role}: namespace não declarado {g['namespace']!r}"
                    )
                target = ("namespace", g["namespace"])
            else:
                raise GovernanceError(
                    f"catalog role {role}: grant sem scope: catalog nem namespace"
                )
            for privilege in sets[set_name]:
                ns = (target[1],) if target[1] else ()
                resolved.add((target[0], ns, privilege))
        catalog_roles[role] = resolved

    assignments: dict[str, set[str]] = {}
    for prole, croles in (gov.get("assignments") or {}).items():
        if prole not in principal_roles:
            raise GovernanceError(
                f"assignments: principal role não declarada {prole!r}"
            )
        unknown = set(croles or []) - set(catalog_roles)
        if unknown:
            raise GovernanceError(
                f"assignments.{prole}: catalog roles não declarados {sorted(unknown)}"
            )
        assignments[prole] = set(croles or [])

    desired = Desired(
        catalog, namespaces, principal_roles, principals, catalog_roles, assignments
    )
    protected = ALWAYS_PROTECTED | set(gov.get("writeProtectedNamespaces") or [])
    check_policies(desired, protected=protected)
    return desired


def check_service_principal(name: str, roles: set[str]) -> None:
    """Role svc-<x> só no principal service-account-svc-<x>, e esse principal só com ela."""
    service_roles = {r for r in roles if r.startswith(SERVICE_ROLE_PREFIX)}
    is_service = name.startswith(SERVICE_PRINCIPAL_PREFIX + SERVICE_ROLE_PREFIX)
    if not service_roles and not is_service:
        return
    expected = name.removeprefix(SERVICE_PRINCIPAL_PREFIX)
    if roles != {expected}:
        raise GovernanceError(
            f"principal {name}: principal roles svc-* são exclusivas do service account do "
            f"Keycloak (service-account-svc-<nome> só com svc-<nome>); recebeu {sorted(roles)}"
        )


def check_policies(desired: Desired, protected: set[str]) -> None:
    """Regras do PRD que nenhum YAML pode quebrar (falha antes de qualquer chamada)."""
    for prole, croles in desired.assignments.items():
        if prole.startswith(SERVICE_ROLE_PREFIX):
            continue
        for crole in croles:
            for kind, path, privilege in desired.catalog_roles[crole]:
                if privilege in HUMAN_ALLOWED_PRIVILEGES:
                    continue
                # No catálogo inteiro o privilégio alcança os namespaces protegidos.
                if kind == "catalog" or (path and path[0] in protected):
                    where = "o catálogo inteiro" if kind == "catalog" else path[0]
                    raise GovernanceError(
                        f"SEG-05: a principal role humana {prole} recebe {privilege} em {where} "
                        f"(via {crole}); em {sorted(protected)} e no catálogo, humanos só leem"
                    )


# Grants por objeto: o Git só declara catálogo e namespace, então grants em tabela ou view nos
# catalog roles gerenciados são sempre revogados.
OBJECT_NAME_FIELD = {"table": "tableName", "view": "viewName"}


def grant_key(grant: dict[str, Any]) -> Grant | None:
    """Normaliza um grant da API; None para tipos que este script não sabe revogar (ex.: policy)."""
    kind = grant.get("type")
    if kind == "catalog":
        return ("catalog", (), grant["privilege"])
    if kind == "namespace":
        return ("namespace", tuple(grant["namespace"]), grant["privilege"])
    if kind in OBJECT_NAME_FIELD:
        name = grant[OBJECT_NAME_FIELD[kind]]
        return (kind, (*grant["namespace"], name), grant["privilege"])
    return None


def grant_body(key: Grant) -> dict[str, Any]:
    kind, path, privilege = key
    body: dict[str, Any] = {"type": kind, "privilege": privilege}
    if kind == "namespace":
        body["namespace"] = list(path)
    elif kind in OBJECT_NAME_FIELD:
        body["namespace"] = list(path[:-1])
        body[OBJECT_NAME_FIELD[kind]] = path[-1]
    return body


# --- Cliente HTTP ------------------------------------------------------------------------------


class Http:
    def __init__(self, base_url: str, realm: str, timeout: float = 15.0) -> None:
        self.base_url = base_url.rstrip("/")
        self.realm = realm
        self.timeout = timeout
        self.token: str | None = None

    def request(
        self,
        method: str,
        path: str,
        body: Any = None,
        *,
        form: dict[str, str] | None = None,
        ok: tuple[int, ...] = (200, 201, 204),
        allow: tuple[int, ...] = (),
    ) -> tuple[int, Any]:
        headers = {"Accept": "application/json", "Polaris-Realm": self.realm}
        data = None
        if form is not None:
            data = urllib.parse.urlencode(form).encode()
            headers["Content-Type"] = "application/x-www-form-urlencoded"
        elif body is not None:
            data = json.dumps(body).encode()
            headers["Content-Type"] = "application/json"
        if self.token:
            headers["Authorization"] = f"Bearer {self.token}"
        req = urllib.request.Request(
            self.base_url + path, data=data, method=method, headers=headers
        )
        try:
            with urllib.request.urlopen(req, timeout=self.timeout) as resp:
                status, raw = resp.status, resp.read()
        except urllib.error.HTTPError as exc:
            status, raw = exc.code, exc.read()
        if status not in ok + allow:
            # A resposta de erro do Polaris não traz segredos; o corpo da requisição não é logado.
            raise GovernanceError(
                f"{method} {path}: HTTP {status}: {raw[:300].decode(errors='replace')}"
            )
        payload = json.loads(raw) if raw else None
        return status, payload

    def login(self, client_id: str, client_secret: str) -> None:
        _, payload = self.request(
            "POST",
            f"{CATALOG_API}/oauth/tokens",
            form={
                "grant_type": "client_credentials",
                "client_id": client_id,
                "client_secret": client_secret,
                "scope": "PRINCIPAL_ROLE:ALL",
            },
        )
        self.token = payload["access_token"]


def q(value: str) -> str:
    return urllib.parse.quote(value, safe="")


# --- Reconciliação -----------------------------------------------------------------------------


@dataclass
class Report:
    changes: list[str] = field(default_factory=list)
    drift: list[str] = field(default_factory=list)

    def change(self, msg: str) -> None:
        self.changes.append(msg)
        LOG.info("alteração: %s", msg)

    def warn(self, msg: str) -> None:
        self.drift.append(msg)
        LOG.warning("divergência fora do escopo gerenciado: %s", msg)


def reconcile(http: Http, desired: Desired) -> Report:
    report = Report()
    cat_name = desired.catalog["name"]
    c = q(cat_name)

    # Catálogo.
    status, current = http.request("GET", f"{MGMT}/catalogs/{c}", allow=(404,))
    if status == 404:
        http.request("POST", f"{MGMT}/catalogs", {"catalog": desired.catalog})
        report.change(f"catálogo {cat_name} criado")
    else:
        want_storage = desired.catalog["storageConfigInfo"]
        have_storage = current.get("storageConfigInfo") or {}
        want_props = desired.catalog["properties"]
        have_props = current.get("properties") or {}
        storage_diff = any(have_storage.get(k) != v for k, v in want_storage.items())
        props_diff = any(have_props.get(k) != v for k, v in want_props.items())
        if storage_diff or props_diff:
            update: dict[str, Any] = {"currentEntityVersion": current["entityVersion"]}
            if storage_diff:
                update["storageConfigInfo"] = want_storage
            if props_diff:
                update["properties"] = {**have_props, **want_props}
            http.request("PUT", f"{MGMT}/catalogs/{c}", update)
            report.change(f"catálogo {cat_name}: storage/local base atualizados")

    # Namespaces (409 = já existe).
    for ns in desired.namespaces:
        status, _ = http.request(
            "POST",
            f"{CATALOG_API}/{c}/namespaces",
            {"namespace": [ns], "properties": {}},
            allow=(409,),
        )
        if status != 409:
            report.change(f"namespace {cat_name}.{ns} criado")

    # Principal roles.
    _, payload = http.request("GET", f"{MGMT}/principal-roles")
    existing_proles = {r["name"] for r in payload["roles"]}
    for role in sorted(desired.principal_roles - existing_proles):
        http.request(
            "POST", f"{MGMT}/principal-roles", {"principalRole": {"name": role}}
        )
        report.change(f"principal role {role} criada")
    for role in sorted(
        existing_proles - desired.principal_roles - RESERVED_PRINCIPAL_ROLES
    ):
        report.warn(f"principal role {role} existe no Polaris e não está no Git")

    # Principals e suas principal roles.
    _, payload = http.request("GET", f"{MGMT}/principals")
    existing_principals = {p["name"] for p in payload["principals"]}
    for name in sorted(set(desired.principals) - existing_principals):
        # A resposta traz credenciais internas geradas pelo Polaris: descartadas, nunca logadas.
        http.request(
            "POST",
            f"{MGMT}/principals",
            {"principal": {"name": name}, "credentialRotationRequired": False},
        )
        report.change(f"principal {name} criado")
    for name in sorted(
        existing_principals - set(desired.principals) - RESERVED_PRINCIPALS
    ):
        report.warn(f"principal {name} existe no Polaris e não está no Git")
    for name, want in sorted(desired.principals.items()):
        _, payload = http.request("GET", f"{MGMT}/principals/{q(name)}/principal-roles")
        have = {r["name"] for r in payload["roles"]}
        for role in sorted(want - have):
            http.request(
                "PUT",
                f"{MGMT}/principals/{q(name)}/principal-roles",
                {"principalRole": {"name": role}},
            )
            report.change(f"principal {name} recebe a principal role {role}")
        for role in sorted(have - want):
            http.request(
                "DELETE", f"{MGMT}/principals/{q(name)}/principal-roles/{q(role)}"
            )
            report.change(f"principal {name} perde a principal role {role}")

    # Catalog roles e grants.
    _, payload = http.request("GET", f"{MGMT}/catalogs/{c}/catalog-roles")
    existing_croles = {r["name"] for r in payload["roles"]}
    for role in sorted(set(desired.catalog_roles) - existing_croles):
        http.request(
            "POST",
            f"{MGMT}/catalogs/{c}/catalog-roles",
            {"catalogRole": {"name": role}},
        )
        report.change(f"catalog role {role} criado")
    for role in sorted(
        existing_croles - set(desired.catalog_roles) - RESERVED_CATALOG_ROLES
    ):
        report.warn(
            f"catalog role {role} existe no catálogo {cat_name} e não está no Git"
        )
    for role, want in sorted(desired.catalog_roles.items()):
        path = f"{MGMT}/catalogs/{c}/catalog-roles/{q(role)}/grants"
        _, payload = http.request("GET", path)
        have: set[Grant] = set()
        for g in payload["grants"]:
            key = grant_key(g)
            if key is None:
                report.warn(
                    f"catalog role {role}: grant de tipo {g.get('type')!r} não gerenciado"
                )
            else:
                have.add(key)
        for key in sorted(want - have):
            http.request("PUT", path, {"grant": grant_body(key)})
            report.change(
                f"catalog role {role} recebe {key[2]} em {'.'.join(key[1]) or cat_name}"
            )
        for key in sorted(have - want):
            http.request("POST", f"{path}?cascade=false", {"grant": grant_body(key)})
            report.change(
                f"catalog role {role} perde {key[2]} em {'.'.join(key[1]) or cat_name}"
            )

    # Principal role -> catalog roles (todas as principal roles declaradas, mesmo sem assignments).
    for prole in sorted(desired.principal_roles):
        want = desired.assignments.get(prole, set())
        path = f"{MGMT}/principal-roles/{q(prole)}/catalog-roles/{c}"
        _, payload = http.request("GET", path)
        have = {r["name"] for r in payload["roles"]}
        for crole in sorted(want - have):
            http.request("PUT", path, {"catalogRole": {"name": crole}})
            report.change(f"principal role {prole} recebe o catalog role {crole}")
        for crole in sorted(have - want):
            http.request("DELETE", f"{path}/{q(crole)}")
            report.change(f"principal role {prole} perde o catalog role {crole}")

    return report


def wait_ready(http: Http, timeout: float, interval: float = 5.0) -> None:
    """Espera o Polaris aceitar conexões (o job sobe junto com ele, na mesma wave)."""
    deadline = time.monotonic() + timeout
    while True:
        try:
            http.request("GET", "/api/catalog/v1/config", ok=(200, 400, 401, 403))
            return
        except (OSError, GovernanceError) as exc:
            if time.monotonic() >= deadline:
                raise GovernanceError(
                    f"Polaris não respondeu em {timeout:.0f}s: {exc}"
                ) from exc
            LOG.info("aguardando o Polaris (%s)", exc)
            time.sleep(interval)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--config", required=True, help="JSON com governance e storage")
    parser.add_argument(
        "--polaris-url", default=os.environ.get("POLARIS_URL", "http://polaris:8181")
    )
    parser.add_argument("--realm", default=os.environ.get("POLARIS_REALM", "POLARIS"))
    parser.add_argument(
        "--wait",
        type=float,
        default=float(os.environ.get("POLARIS_WAIT_SECONDS", "600")),
    )
    parser.add_argument(
        "--dry-run", action="store_true", help="só valida a configuração"
    )
    args = parser.parse_args(argv)
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s %(levelname)s %(message)s",
        stream=sys.stdout,
    )

    try:
        with open(args.config, encoding="utf-8") as fh:
            desired = build_desired(json.load(fh))
        if args.dry_run:
            LOG.info("configuração válida (dry-run)")
            return 0
        client_id = os.environ["POLARIS_CLIENT_ID"]
        client_secret = os.environ["POLARIS_CLIENT_SECRET"]
        http = Http(args.polaris_url, args.realm)
        wait_ready(http, args.wait)
        http.login(client_id, client_secret)
        report = reconcile(http, desired)
    except (GovernanceError, KeyError, OSError, ValueError) as exc:
        LOG.error("falha ao aplicar a governança do Polaris: %s", exc)
        return 1
    LOG.info(
        "governança aplicada: %d alteração(ões), %d divergência(s) fora do escopo",
        len(report.changes),
        len(report.drift),
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
