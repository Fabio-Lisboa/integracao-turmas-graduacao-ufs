#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
test -r sql/01_esquema_estrela.sql
test -r hop/03_carregar_semestres_ufs.hpl
test -r metadata/rdbms/dw_turmas.json
docker info >/dev/null

rede="dw-semestres-teste-$$"
banco="dw-semestres-pg-$$"
senha_admin="$(openssl rand -hex 20)"
DW_PASSWORD="$(openssl rand -hex 20)"

pasta_config="$(mktemp -d)"
limpar() {
    docker rm -fv "$banco" >/dev/null 2>&1 || true
    docker network rm "$rede" >/dev/null 2>&1 || true
    rm -f -- "$pasta_config/variaveis.json"
    rmdir -- "$pasta_config"
}
trap limpar EXIT

cat >"$pasta_config/variaveis.json" <<JSON
{
  "variables": [
    {"name": "DW_HOST", "value": "$banco"},
    {"name": "DW_PORT", "value": "5432"},
    {"name": "DW_PASSWORD", "value": "$DW_PASSWORD"}
  ]
}
JSON
chmod 644 "$pasta_config/variaveis.json"
docker network create "$rede" >/dev/null

docker run -d --name "$banco" --network "$rede" \
    -e POSTGRES_DB=dw_turmas -e POSTGRES_PASSWORD="$senha_admin" postgres:16 >/dev/null

for tentativa in {1..30}; do
    if docker exec "$banco" pg_isready -h 127.0.0.1 -U postgres -d dw_turmas >/dev/null; then
        break
    fi
    sleep 1
done
docker exec "$banco" pg_isready -h 127.0.0.1 -U postgres -d dw_turmas

docker exec -i "$banco" psql -X -v ON_ERROR_STOP=1 -v senha="$DW_PASSWORD" -U postgres -d dw_turmas <<'SQL'
CREATE ROLE hop_etl LOGIN PASSWORD :'senha';
GRANT CONNECT ON DATABASE dw_turmas TO hop_etl;
SQL

docker exec -i "$banco" psql -X -v ON_ERROR_STOP=1 -U postgres -d dw_turmas <sql/01_esquema_estrela.sql

consultar() {
    docker exec "$banco" psql -X -Atq -v ON_ERROR_STOP=1 -U postgres -d dw_turmas -c "$1"
}

test "$(consultar 'SELECT count(*) FROM dw.dim_semestre')" = 0
esperado="$(consultar 'SELECT a, p FROM generate_series(2020, 2026) a CROSS JOIN generate_series(1, 4) p ORDER BY 1, 2')"

for rodada in 1 2; do
    docker run --rm --network "$rede" -v "$PWD:/projeto" \
        -e HOP_PROJECT_NAME=integracao-turmas \
        -e HOP_PROJECT_FOLDER=/projeto \
        -e HOP_FILE_PATH=/projeto/hop/03_carregar_semestres_ufs.hpl \
        -e HOP_RUN_CONFIG=local \
        --mount "type=bind,src=$pasta_config/variaveis.json,dst=/tmp/dw-variaveis.json,readonly" \
        -e HOP_ENVIRONMENT_NAME=teste-local \
        -e HOP_ENVIRONMENT_CONFIG_FILE_NAME_PATHS=/tmp/dw-variaveis.json \
        apache/hop:2.20.0
    obtido="$(consultar 'SELECT ano, periodo FROM dw.dim_semestre ORDER BY ano, periodo')"
    if [[ "$obtido" != "$esperado" ]]; then
        printf 'Rodada %s: a dimensão não contém os 28 pares esperados.\n%s\n' "$rodada" "$obtido" >&2
        exit 1
    fi
    printf 'Rodada %s: os 28 pares esperados estão em dw.dim_semestre.\n' "$rodada"
done
