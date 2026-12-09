-- Executado pelo workflow hop/00_carga_completa.hwf (acao SQL, conexao dw_turmas, usuario hop_etl).
-- Pode ser executado varias vezes: cria a area de staging se faltar e a esvazia a cada carga.
-- O pipeline 13b le o MongoDB com MongoDB Input e grava nestas tabelas.

CREATE SCHEMA IF NOT EXISTS etl_mongo;

CREATE TABLE IF NOT EXISTS etl_mongo.departamento (cod_depto text, nome text);

CREATE TABLE IF NOT EXISTS etl_mongo.semestre (ano integer, semestre integer);

CREATE TABLE IF NOT EXISTS etl_mongo.disciplina (
    cod_disc text, nome text, creditos integer, depto_responsavel text
);

CREATE TABLE IF NOT EXISTS etl_mongo.professor (
    mat_professor text, cpf text, departamento text, formacao text, tipo_jornada_trabalho text
);

CREATE TABLE IF NOT EXISTS etl_mongo.usuario (cpf text, nome text);

CREATE TABLE IF NOT EXISTS etl_mongo.turma (
    id_turma integer, cod_disc text, numero integer, ano integer, semestre integer
);

CREATE TABLE IF NOT EXISTS etl_mongo.cursa (id_turma integer, mat_estudante text, nota numeric);

CREATE TABLE IF NOT EXISTS etl_mongo.leciona (id_turma integer, mat_professor text);

-- Notas da Parte 1 (PostgreSQL) para recompor as metricas das ofertas que estao nos dois bancos.
CREATE TABLE IF NOT EXISTS etl_mongo.cursa_pg (
    id_turma integer,
    mat_estudante text,
    nota numeric,
    PRIMARY KEY (id_turma, mat_estudante)
);

TRUNCATE etl_mongo.departamento, etl_mongo.semestre, etl_mongo.disciplina, etl_mongo.professor,
         etl_mongo.usuario, etl_mongo.turma, etl_mongo.cursa, etl_mongo.leciona, etl_mongo.cursa_pg;

-- O mesmo id so identifica a mesma oferta se os atributos conferirem.
CREATE OR REPLACE VIEW etl_mongo.oferta AS
SELECT t.*,
       CASE WHEN f.turma_id IS NULL THEN 'MONGO:' || t.id_turma ELSE f.chave_oferta END AS chave_oferta,
       f.turma_id IS NOT NULL AS compartilhada
FROM etl_mongo.turma t
LEFT JOIN (
    SELECT ft.turma_id, ft.chave_oferta, d.codigo, ft.codigo_turma, s.ano, s.periodo
    FROM dw.fato_turma ft
    JOIN dw.dim_disciplina d USING (disciplina_id)
    LEFT JOIN dw.dim_semestre s USING (semestre_id)
    WHERE ft.origem = 'UNIVERSIDADE' AND ft.chave_oferta NOT LIKE 'MONGO:%'
) f ON f.chave_oferta = t.id_turma::text
   AND f.codigo = t.cod_disc
   AND f.codigo_turma IS NOT DISTINCT FROM t.numero::text
   AND f.ano IS NOT DISTINCT FROM t.ano
   AND f.periodo IS NOT DISTINCT FROM t.semestre;

CREATE OR REPLACE VIEW etl_mongo.fato AS
WITH matriculas AS (
    SELECT o.id_turma, c.mat_estudante, c.nota, 2 AS prioridade
    FROM etl_mongo.oferta o JOIN etl_mongo.cursa c USING (id_turma)
    UNION ALL
    SELECT o.id_turma, p.mat_estudante, p.nota, 1
    FROM etl_mongo.oferta o JOIN etl_mongo.cursa_pg p USING (id_turma)
    WHERE o.compartilhada
), por_aluno AS (
    SELECT DISTINCT ON (id_turma, mat_estudante) id_turma, mat_estudante, nota
    FROM matriculas
    ORDER BY id_turma, mat_estudante, (nota IS NULL), prioridade
), metricas AS (
    SELECT id_turma, count(*)::integer AS matriculados, count(nota) AS notas,
           round(avg(nota), 2) AS media_notas,
           count(*) FILTER (WHERE nota >= 5)::integer AS aprovados,
           count(*) FILTER (WHERE nota < 5)::integer AS reprovados
    FROM por_aluno GROUP BY id_turma
)
SELECT 'UNIVERSIDADE'::text AS origem, t.chave_oferta, t.numero::text AS codigo_turma,
       t.ano, t.semestre AS periodo, 'UNIVERSIDADE:' || t.cod_disc AS chave_disciplina,
       coalesce(m.matriculados, 0) AS matriculados, m.media_notas,
       CASE WHEN m.notas > 0 THEN m.aprovados END AS aprovados,
       CASE WHEN m.notas > 0 THEN m.reprovados END AS reprovados
FROM etl_mongo.oferta t LEFT JOIN metricas m USING (id_turma);
