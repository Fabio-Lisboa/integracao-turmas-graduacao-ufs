#!/usr/bin/env bash
# Executa a carga completa no RDS pelo workflow hop/00_carga_completa.hwf, usando o Hop em Docker.
# Na apresentacao, o mesmo workflow pode ser aberto e executado pelo Hop GUI (veja o README).
#
# Variaveis opcionais (ou o script pergunta):
#   RDS_HOST     endpoint do RDS (dw_turmas e universidade_db)
#   RDS_PORT     porta do RDS (padrao 5432; com tunel SSH use 15432 e RDS_HOST=localhost)
#   MONGO_HOST   IP ou DNS da EC2 com o MongoDB
#   MONGO_PORT   porta do MongoDB (padrao 27017)
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")"

test -r hop/00_carga_completa.hwf || { echo 'Arquivo ausente: hop/00_carga_completa.hwf' >&2; exit 1; }

host="${RDS_HOST:-}"
[ -n "$host" ] || read -r -p 'Endpoint do RDS: ' host
porta="${RDS_PORT:-5432}"
mongo_host="${MONGO_HOST:-}"
[ -n "$mongo_host" ] || read -r -p 'IP da EC2 do MongoDB: ' mongo_host
mongo_porta="${MONGO_PORT:-27017}"

read -r -s -p 'Senha do hop_etl (destino dw_turmas): ' senha_dw; printf '\n'
read -r -s -p 'Senha do hop_reader (PostgreSQL da Parte 1): ' senha_pg; printf '\n'
read -r -s -p 'Senha do hop_reader (MongoDB da Parte 2): ' senha_mongo; printf '\n'
test -n "$host" && test -n "$mongo_host" && test -n "$senha_dw" && test -n "$senha_pg" && test -n "$senha_mongo"

# Com tunel SSH (localhost) o Docker precisa usar a rede do host.
rede_docker=()
case "$host" in localhost|127.0.0.1) rede_docker=(--network host) ;; esac

psql_dw() {
    PGPASSWORD="$senha_dw" docker run --rm -i "${rede_docker[@]}" -e PGPASSWORD postgres:16 psql \
        -X -v ON_ERROR_STOP=1 \
        "host=$host port=$porta dbname=dw_turmas user=hop_etl sslmode=require connect_timeout=10" "$@"
}

# A carga parte das tabelas vazias (rode sql/00_resetar_dw.sql antes, se preciso).
psql_dw <<'SQL'
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM dw.dim_semestre)
       OR EXISTS (SELECT 1 FROM dw.dim_departamento)
       OR EXISTS (SELECT 1 FROM dw.dim_disciplina)
       OR EXISTS (SELECT 1 FROM dw.dim_professor)
       OR EXISTS (SELECT 1 FROM dw.fato_turma)
       OR EXISTS (SELECT 1 FROM dw.turma_professor) THEN
        RAISE EXCEPTION 'O dw ja tem registros. Rode sql/00_resetar_dw.sql antes da carga.';
    END IF;
END;
$$;
SQL

temporario="$(mktemp -d)"
limpar() {
    rm -f -- "$temporario/env.json"
    rmdir -- "$temporario"
}
trap limpar EXIT

DW_HOST="$host" DW_PORT="$porta" DW_PASSWORD="$senha_dw" PG_ORIGEM_PASSWORD="$senha_pg" \
MONGO_HOST="$mongo_host" MONGO_PORT="$mongo_porta" MONGO_PASSWORD="$senha_mongo" \
python3 - "$temporario/env.json" <<'PY'
import json
import os
import sys

valores = {chave: os.environ[chave] for chave in (
    "DW_HOST", "DW_PORT", "DW_PASSWORD", "PG_ORIGEM_PASSWORD",
    "MONGO_HOST", "MONGO_PORT", "MONGO_PASSWORD",
)}
valores["PG_ORIGEM_HOST"] = valores["DW_HOST"]
valores["PG_ORIGEM_PORT"] = valores["DW_PORT"]
valores["PG_ORIGEM_SSLMODE"] = "require"
with open(sys.argv[1], "w", encoding="utf-8") as arquivo:
    json.dump({"variables": [
        {"name": chave, "value": valor} for chave, valor in valores.items()
    ]}, arquivo)
PY
chmod 644 "$temporario/env.json"

docker run --rm -i "${rede_docker[@]}" --entrypoint bash \
    --mount "type=bind,src=$PWD,dst=/projeto" \
    --mount "type=bind,src=$temporario/env.json,dst=/tmp/dw-variaveis.json,readonly" \
    apache/hop:2.20.0 -s <<'HOP'
set -euo pipefail
cd /opt/hop
./hop-conf.sh --project=integracao-turmas --project-create --project-home=/projeto \
    --project-config-file=project-config.json --project-keep-config-file
./hop-conf.sh --environment-create --environment=carga-rds \
    --environment-project=integracao-turmas --environment-config-files=/tmp/dw-variaveis.json
./hop-run.sh -j integracao-turmas -e carga-rds -r local -f /projeto/hop/00_carga_completa.hwf -l Basic
HOP

psql_dw <<'SQL'
SELECT origem, CASE WHEN chave_oferta LIKE 'MONGO:%' THEN 'MongoDB' ELSE 'CSV/PostgreSQL' END AS fonte,
       count(*) AS ofertas, sum(matriculados) AS matriculas, count(media_notas) AS ofertas_com_notas
FROM dw.fato_turma GROUP BY 1, 2 ORDER BY 1, 2;

SELECT f.origem, count(*) AS vinculos
FROM dw.turma_professor tp JOIN dw.fato_turma f USING (turma_id)
GROUP BY f.origem ORDER BY f.origem;

SELECT count(*) FILTER (WHERE compartilhada) AS turmas_compartilhadas,
       count(*) FILTER (WHERE NOT compartilhada) AS turmas_exclusivas_mongo
FROM etl_mongo.oferta;
SQL
