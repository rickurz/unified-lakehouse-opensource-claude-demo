#!/usr/bin/env bash
# Monta uma imagem própria, varre com o Trivy, publica no registro local do Kind e imprime a
# referência por digest (única linha no stdout). Uso: scripts/images/build.sh <spark|smoke-pyiceberg>
# O pod nunca roda uma tag que outro processo possa ter sobrescrito no registro local.
set -euo pipefail

ROOT="$(git rev-parse --show-toplevel)"
name="${1:-}"
registry="localhost:${REGISTRY_PORT:-5001}"

die() { echo "erro: $*" >&2; exit 1; }
for t in docker trivy curl; do
  command -v "$t" >/dev/null || die "$t não encontrado (make tools)"
done

# repo:tag@digest de uma imagem do versions.lock.yaml.
lock_image() {
  local found
  found="$(awk -v r="$1" '
    $1 == "-" && $2 == "repo:" { hit = ($3 == r); next }
    hit && $1 == "tag:" { gsub(/"/, "", $2); tag = $2 }
    hit && $1 == "digest:" { gsub(/"/, "", $2); print tag "@" $2; exit }
  ' "$ROOT/versions.lock.yaml")"
  [ -n "$found" ] || die "imagem $1 não está no versions.lock.yaml"
  printf '%s:%s' "$1" "$found"
}

# Baixa do Maven Central os jars de jars.sha256 para .jars/ e confere cada checksum.
fetch_jars() {
  local dir="$1/.jars" sum path file
  mkdir -p "$dir"
  while read -r sum path; do
    case "$sum" in '' | '#'*) continue ;; esac
    file="$dir/${path##*/}"
    if ! echo "$sum  $file" | sha256sum --check --status 2>/dev/null; then
      curl -fsSL --retry 3 --max-time 300 -o "$file" "https://repo1.maven.org/maven2/$path" || die "download falhou: $path"
      echo "$sum  $file" | sha256sum --check --status || die "checksum divergente: $path"
    fi
  done <"$1/jars.sha256"
  # Um jar que saiu da lista não pode continuar no contexto do build.
  for file in "$dir"/*.jar; do
    grep -q -F -e "/${file##*/}" "$1/jars.sha256" || rm -f "$file"
  done
}

case "$name" in
  spark)
    src="$ROOT/pipelines/spark"
    build_arg="SPARK_IMAGE=$(lock_image docker.io/apache/spark)"
    fetch_jars "$src"
    ;;
  smoke-pyiceberg)
    command -v uv >/dev/null || die "uv não encontrado (make tools)"
    src="$ROOT/tests/integration/pyiceberg"
    build_arg="PYTHON_IMAGE=$(lock_image docker.io/library/python)"
    (cd "$src" && uv export --frozen --no-dev --no-emit-project --quiet -o requirements.txt)
    ;;
  *) die "uso: build.sh <spark|smoke-pyiceberg>" ;;
esac

image="$registry/lakehouse/$name:dev"
docker build -q --build-arg "$build_arg" -t "$image" "$src" >/dev/null || die "build de $name falhou"
# Supply chain (security.md): imagem própria bloqueia CRITICAL com correção disponível.
report="$(trivy image --quiet --scanners vuln --exit-code 1 --severity CRITICAL --ignore-unfixed "$image" 2>&1)" || {
  printf '%s\n' "$report" >&2
  die "trivy: vulnerabilidade CRITICAL corrigível em $name"
}
pushed="$(docker push "$image")" || die "push de $name para o registro local falhou"
digest="$(grep -o -e 'sha256:[a-f0-9]\{64\}' <<<"$pushed" | tail -n 1)"
[ -n "$digest" ] || die "push de $name sem digest"
printf '%s/lakehouse/%s@%s\n' "$registry" "$name" "$digest"
