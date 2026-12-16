"""Acesso ao ambiente Dev (Kind) para os cenários: URLs, CA, credenciais e scripts do repositório."""

from __future__ import annotations

import functools
import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
WORK = ROOT / "infra" / "envs" / "dev" / ".state" / "work"
CA_FILE = WORK / "lakehouse-dev-ca.crt"
BASE_DOMAIN = os.environ.get("BASE_DOMAIN", "lakehouse.localtest.me")
HTTPS_PORT = os.environ.get("HTTPS_PORT", "443")

# Gerador dos dados sintéticos: dá o estado esperado que os cenários comparam com cada engine.
sys.path.insert(0, str(ROOT / "pipelines" / "spark" / "jobs"))


def url(servico: str) -> str:
    porta = "" if HTTPS_PORT == "443" else f":{HTTPS_PORT}"
    return f"https://{servico}.{BASE_DOMAIN}{porta}"


def script(caminho: str, *args: str, timeout: int = 900) -> str:
    """Roda um script do repositório e devolve o stdout; a falha mostra o fim do stderr."""
    proc = subprocess.run(
        ["bash", str(ROOT / caminho), *args],
        cwd=ROOT,
        capture_output=True,
        encoding="utf-8",
        errors="replace",
        timeout=timeout,
        check=False,
    )
    if proc.returncode != 0:
        fim = "\n".join((proc.stdout + proc.stderr).splitlines()[-80:])
        raise AssertionError(f"{caminho} saiu com {proc.returncode}:\n{fim}")
    return proc.stdout


@functools.cache
def _senhas() -> dict[str, str]:
    """Senhas de demonstração, lidas do OpenBao em tempo de execução (make credentials)."""
    linhas = script("scripts/cluster/credentials.sh", "--tsv").splitlines()
    return {u: s for u, _grupo, s in (linha.split("\t") for linha in linhas if linha)}


def senha(usuario: str) -> str:
    return _senhas()[usuario]


def kubectl(*args: str) -> str:
    """kubectl sempre no contexto do Kind do projeto (regra do CLAUDE.md)."""
    contexto = os.environ.get("KUBE_CONTEXT", "kind-lakehouse")
    proc = subprocess.run(
        ["kubectl", "--kubeconfig", str(WORK / "kubeconfig"), "--context", contexto]
        + list(args),
        capture_output=True,
        encoding="utf-8",
        errors="replace",
        timeout=120,
        check=False,
    )
    assert proc.returncode == 0, f"kubectl {args[:4]}: {proc.stderr[-500:]}"
    return proc.stdout
