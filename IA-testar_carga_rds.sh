#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
host=database-1.cb8swc2sww3h.us-east-1.rds.amazonaws.com
pipelines=(
    03_carregar_semestres_ufs.hpl
    04_carregar_departamentos_ufs.hpl
    05_carregar_disciplinas_ufs.hpl
    06_carregar_professores_ufs.hpl
    07_carregar_fato_turmas_ufs.hpl
    08_vincular_turmas_professores_ufs.hpl
    09_departamentos_semestres_pg.hpl
    10_disciplinas_professores_pg.hpl
    11_fato_turmas_pg.hpl
    12_vinculos_pg.hpl
    13_matriculas_pg_reconciliacao.hpl
    14_dimensoes_basicas_mongo.hpl
    15_disciplinas_professores_mongo.hpl
    16_fato_turmas_mongo.hpl
    17_vinculos_mongo.hpl
)

for arquivo in "${pipelines[@]}"; do
    test -r "hop/$arquivo" || { printf 'Arquivo ausente: hop/%s\n' "$arquivo" >&2; exit 1; }
done
for arquivo in sql/02_preparar_mongodb.sql scripts/extrair_mongodb.js \
               metadata/rdbms/dw_turmas.json metadata/rdbms/universidade_db.json; do
    test -r "$arquivo" || { printf 'Arquivo ausente: %s\n' "$arquivo" >&2; exit 1; }
done

read -r -s -p 'Senha do hop_etl (destino no RDS): ' senha_dw
printf '\n'
read -r -s -p 'Senha do hop_reader (PostgreSQL de origem): ' senha_pg
printf '\n'
test -n "$senha_dw" && test -n "$senha_pg"

psql_dw() {
    PGPASSWORD="$senha_dw" docker run --rm -i -e PGPASSWORD postgres:16 psql \
        -X -v ON_ERROR_STOP=1 \
        "host=$host port=5432 dbname=dw_turmas user=hop_etl sslmode=require connect_timeout=10" "$@"
}

# O ensaio parte do esquema já criado e das tabelas vazias.
psql_dw <<'SQL'
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM dw.dim_semestre)
       OR EXISTS (SELECT 1 FROM dw.dim_departamento)
       OR EXISTS (SELECT 1 FROM dw.dim_disciplina)
       OR EXISTS (SELECT 1 FROM dw.dim_professor)
       OR EXISTS (SELECT 1 FROM dw.fato_turma)
       OR EXISTS (SELECT 1 FROM dw.turma_professor) THEN
        RAISE EXCEPTION 'O dw já tem registros. Use um destino vazio para o ensaio.';
    END IF;
    IF EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'etl_mongo') THEN
        RAISE EXCEPTION 'O schema etl_mongo já existe. Confira se houve uma carga anterior.';
    END IF;
END;
$$;
SQL

temporario="$(mktemp -d)"
limpar() {
    rm -f -- "$temporario/mongo.json" "$temporario/env.json"
    rmdir -- "$temporario"
}
trap limpar EXIT

touch "$temporario/mongo.json"
chmod 666 "$temporario/mongo.json"
printf 'Informe agora a senha do hop_reader do MongoDB.\n'
docker run --rm -it \
    --mount "type=bind,src=$PWD/scripts/extrair_mongodb.js,dst=/extrair_mongodb.js,readonly" \
    --mount "type=bind,src=$temporario/mongo.json,dst=/mongo-dados.json" \
    mongo:7.0 mongosh \
    'mongodb://54.82.14.250:27017/universidade_mongo?directConnection=true&serverSelectionTimeoutMS=8000' \
    --username hop_reader --authenticationDatabase universidade_mongo \
    --authenticationMechanism SCRAM-SHA-1 --quiet --file /extrair_mongodb.js
test -s "$temporario/mongo.json"

DW_HOST="$host" DW_PASSWORD="$senha_dw" PG_ORIGEM_PASSWORD="$senha_pg" \
python3 - "$temporario/env.json" <<'PY'
import json
import os
import sys

valores = {chave: os.environ[chave] for chave in (
    "DW_HOST", "DW_PASSWORD", "PG_ORIGEM_PASSWORD",
)}
valores["DW_PORT"] = "5432"
valores["PG_ORIGEM_HOST"] = valores["DW_HOST"]
with open(sys.argv[1], "w", encoding="utf-8") as arquivo:
    json.dump({"variables": [
        {"name": chave, "value": valor} for chave, valor in valores.items()
    ]}, arquivo)
PY
chmod 644 "$temporario/env.json"

{
    printf 'BEGIN;\n'
    cat sql/02_preparar_mongodb.sql
    python3 - "$temporario/mongo.json" <<'PYSQL'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as arquivo:
    dados = json.load(arquivo)
valor = json.dumps(dados, ensure_ascii=False, allow_nan=False)
print("SET LOCAL standard_conforming_strings = on;")
print("INSERT INTO etl_mongo.snapshot(dados) VALUES ('" + valor.replace("'", "''") + "'::jsonb);")
PYSQL
    printf 'COMMIT;\n'
} | psql_dw

docker run --rm -i --entrypoint bash \
    --mount "type=bind,src=$PWD,dst=/projeto" \
    --mount "type=bind,src=$temporario/env.json,dst=/tmp/dw-variaveis.json,readonly" \
    apache/hop:2.20.0 -s -- "${pipelines[@]}" <<'HOP'
set -euo pipefail
cd /opt/hop
./hop-conf.sh --project=integracao-turmas --project-create --project-home=/projeto \
    --project-config-file=project-config.json --project-keep-config-file
./hop-conf.sh --environment-create --environment=carga-rds \
    --environment-project=integracao-turmas --environment-config-files=/tmp/dw-variaveis.json
for arquivo in "$@"; do
    printf '\n=== %s ===\n' "$arquivo"
    ./hop-run.sh -j integracao-turmas -e carga-rds -r local -f "/projeto/hop/$arquivo" -l Basic
done
HOP

psql_dw <<'SQL'
SELECT origem, count(*) AS ofertas, sum(matriculados) AS matriculas,
       count(media_notas) AS ofertas_com_notas
FROM dw.fato_turma GROUP BY origem ORDER BY origem;

SELECT f.origem, count(*) AS vinculos
FROM dw.turma_professor tp JOIN dw.fato_turma f USING (turma_id)
GROUP BY f.origem ORDER BY f.origem;

SELECT count(*) FILTER (WHERE compartilhada) AS turmas_compartilhadas,
       count(*) FILTER (WHERE NOT compartilhada) AS turmas_exclusivas_mongo
FROM etl_mongo.oferta;
SQL
