#!/usr/bin/env bash
# Teste das fontes relacional (Parte 1) e MongoDB (Parte 2) num dw_turmas temporario.
# O MongoDB e lido pelo proprio Hop (pipeline 13b, MongoDB Input).
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
test -r sql/01_esquema_estrela.sql
test -r sql/02_preparar_mongodb.sql
test -r hop/13b_extrair_mongodb.hpl
docker info >/dev/null

read -r -p 'Endpoint do PostgreSQL de origem (RDS): ' PG_ORIGEM_HOST
read -r -s -p 'Senha do hop_reader (PostgreSQL): ' PG_ORIGEM_PASSWORD
printf '\n'
read -r -p 'IP da EC2 do MongoDB: ' MONGO_HOST
read -r -s -p 'Senha do hop_reader (MongoDB): ' MONGO_PASSWORD
printf '\n'
test -n "$PG_ORIGEM_HOST" && test -n "$PG_ORIGEM_PASSWORD" && test -n "$MONGO_HOST" && test -n "$MONGO_PASSWORD"

rede="dw-mongo-teste-$$"
banco="dw-mongo-pg-$$"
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

DW_PASSWORD="$DW_PASSWORD" DW_HOST="$banco" PG_ORIGEM_HOST="$PG_ORIGEM_HOST" \
PG_ORIGEM_PASSWORD="$PG_ORIGEM_PASSWORD" MONGO_HOST="$MONGO_HOST" MONGO_PASSWORD="$MONGO_PASSWORD" \
python3 - "$pasta_config/variaveis.json" <<'PYTHON'
import json
import os
import sys

variaveis = {chave: os.environ[chave] for chave in (
    "DW_PASSWORD", "DW_HOST", "PG_ORIGEM_HOST", "PG_ORIGEM_PASSWORD", "MONGO_HOST", "MONGO_PASSWORD",
)}
variaveis["DW_PORT"] = "5432"
variaveis["PG_ORIGEM_PORT"] = "5432"
variaveis["PG_ORIGEM_SSLMODE"] = "require"
variaveis["MONGO_PORT"] = "27017"
with open(sys.argv[1], "w", encoding="utf-8") as arquivo:
    json.dump({"variables": [
        {"name": chave, "value": valor} for chave, valor in variaveis.items()
    ]}, arquivo)
PYTHON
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

# Como no RDS: o hop_etl e dono do dw_turmas.
docker exec -i "$banco" psql -X -v ON_ERROR_STOP=1 -v senha="$DW_PASSWORD" -U postgres -d dw_turmas <<'SQL'
CREATE ROLE hop_etl LOGIN PASSWORD :'senha';
ALTER DATABASE dw_turmas OWNER TO hop_etl;
SQL
docker exec -i "$banco" psql -X -v ON_ERROR_STOP=1 -U postgres -d dw_turmas <sql/01_esquema_estrela.sql
docker exec -i "$banco" psql -X -v ON_ERROR_STOP=1 -U hop_etl -d dw_turmas <sql/02_preparar_mongodb.sql

rodar_pipeline() {
    docker run --rm --network "$rede" -v "$PWD:/projeto" \
        -e HOP_PROJECT_NAME=integracao-turmas \
        -e HOP_PROJECT_FOLDER=/projeto \
        -e HOP_FILE_PATH="/projeto/hop/$1" \
        -e HOP_RUN_CONFIG=local \
        --mount "type=bind,src=$pasta_config/variaveis.json,dst=/tmp/dw-variaveis.json,readonly" \
        -e HOP_ENVIRONMENT_NAME=teste-local \
        -e HOP_ENVIRONMENT_CONFIG_FILE_NAME_PATHS=/tmp/dw-variaveis.json \
        apache/hop:2.20.0
}

# Carga relacional, extracao do MongoDB pelo Hop e conciliacao.
for arquivo in \
    09_departamentos_semestres_pg.hpl 10_disciplinas_professores_pg.hpl \
    11_fato_turmas_pg.hpl 12_vinculos_pg.hpl 13_matriculas_pg_reconciliacao.hpl \
    13b_extrair_mongodb.hpl \
    14_dimensoes_basicas_mongo.hpl 15_disciplinas_professores_mongo.hpl \
    16_fato_turmas_mongo.hpl 17_vinculos_mongo.hpl; do
    rodar_pipeline "$arquivo"
done

docker exec -i "$banco" psql -X -v ON_ERROR_STOP=1 -U postgres -d dw_turmas <<'SQL'
SELECT count(*) FILTER (WHERE compartilhada) AS turmas_compartilhadas,
       count(*) FILTER (WHERE NOT compartilhada) AS turmas_exclusivas_mongo
FROM etl_mongo.oferta;

SELECT count(*) AS turmas_integradas, sum(matriculados) AS matriculas,
       count(media_notas) AS turmas_com_notas
FROM dw.fato_turma;

SELECT count(*) AS vinculos_integrados FROM dw.turma_professor;
SQL
