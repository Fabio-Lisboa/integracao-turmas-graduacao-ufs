#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
test -r sql/01_esquema_estrela.sql
test -r metadata/rdbms/dw_turmas.json
test -r metadata/rdbms/universidade_db.json
docker info >/dev/null

PG_ORIGEM_HOST=database-1.cb8swc2sww3h.us-east-1.rds.amazonaws.com
read -r -s -p 'Senha do hop_reader: ' PG_ORIGEM_PASSWORD
printf '\n'
test -n "$PG_ORIGEM_HOST" && test -n "$PG_ORIGEM_PASSWORD"

rede="dw-relacional-teste-$$"
banco="dw-relacional-pg-$$"
senha_admin="$(openssl rand -hex 20)"
DW_PASSWORD="$(openssl rand -hex 20)"

pasta_config="$(mktemp -d)"
limpar() {
    docker rm -fv "$banco" >/dev/null 2>&1 || true
    docker network rm "$rede" >/dev/null 2>&1 || true
    rm -f -- "$pasta_config/variaveis.json"
    rm -f -- "$pasta_config/mongo-dados.json"
    rmdir -- "$pasta_config"
}
trap limpar EXIT

DW_PASSWORD="$DW_PASSWORD" DW_HOST="$banco" PG_ORIGEM_HOST="$PG_ORIGEM_HOST" \
PG_ORIGEM_PASSWORD="$PG_ORIGEM_PASSWORD" python3 - "$pasta_config/variaveis.json" <<'PYTHON'
import json
import os
import sys

variaveis = {chave: os.environ[chave] for chave in (
    "DW_PASSWORD", "DW_HOST", "PG_ORIGEM_HOST", "PG_ORIGEM_PASSWORD",
)}
variaveis["DW_PORT"] = "5432"
with open(sys.argv[1], "w", encoding="utf-8") as arquivo:
    json.dump({"variables": [
        {"name": chave, "value": valor} for chave, valor in variaveis.items()
    ]}, arquivo)
PYTHON
chmod 644 "$pasta_config/variaveis.json"
touch "$pasta_config/mongo-dados.json"
chmod 666 "$pasta_config/mongo-dados.json"
printf 'Informe agora a senha do hop_reader do MongoDB.\n'
docker run --rm -it \
    --mount "type=bind,src=$PWD/scripts/extrair_mongodb.js,dst=/extrair_mongodb.js,readonly" \
    --mount "type=bind,src=$pasta_config/mongo-dados.json,dst=/mongo-dados.json" \
    mongo:7.0 mongosh \
    'mongodb://54.82.14.250:27017/universidade_mongo?directConnection=true&serverSelectionTimeoutMS=8000' \
    --username hop_reader --authenticationDatabase universidade_mongo \
    --authenticationMechanism SCRAM-SHA-1 --quiet --file /extrair_mongodb.js
test -s "$pasta_config/mongo-dados.json"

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

docker exec -i "$banco" psql -X -v ON_ERROR_STOP=1 -U postgres -d dw_turmas <sql/02_preparar_mongodb.sql

python3 - "$pasta_config/mongo-dados.json" <<'PYTHON' | \
docker exec -i "$banco" psql -X -v ON_ERROR_STOP=1 -U postgres -d dw_turmas \
    -c "COPY etl_mongo.snapshot(dados) FROM STDIN WITH (FORMAT csv)"
import csv
import json
import sys

with open(sys.argv[1], encoding="utf-8") as arquivo:
    dados = json.load(arquivo)
csv.writer(sys.stdout, lineterminator="\n").writerow([json.dumps(dados, ensure_ascii=False)])
PYTHON

# Carga relacional seguida pela leitura e conciliacao do snapshot do MongoDB.
for arquivo in \
    09_departamentos_semestres_pg.hpl 10_disciplinas_professores_pg.hpl \
    11_fato_turmas_pg.hpl 12_vinculos_pg.hpl 13_matriculas_pg_reconciliacao.hpl \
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
