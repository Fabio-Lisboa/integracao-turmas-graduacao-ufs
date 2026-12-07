CREATE SCHEMA etl_mongo AUTHORIZATION hop_etl;

SET ROLE hop_etl;

CREATE TABLE etl_mongo.snapshot (dados jsonb NOT NULL);

-- Notas da Parte 1 para recompor as métricas das ofertas compartilhadas.
CREATE TABLE etl_mongo.cursa_pg (
    id_turma integer,
    mat_estudante text,
    nota numeric,
    PRIMARY KEY (id_turma, mat_estudante)
);

CREATE VIEW etl_mongo.departamento AS
SELECT x._id AS cod_depto, x.nome
FROM etl_mongo.snapshot s,
     jsonb_to_recordset(s.dados->'departamento') AS x(_id text, nome text);

CREATE VIEW etl_mongo.semestre AS
SELECT x.ano, x.semestre
FROM etl_mongo.snapshot s,
     jsonb_to_recordset(s.dados->'semestre') AS x(ano integer, semestre integer);

CREATE VIEW etl_mongo.disciplina AS
SELECT x._id AS cod_disc, x.nome, x.creditos, x.depto_responsavel
FROM etl_mongo.snapshot s,
     jsonb_to_recordset(s.dados->'disciplina')
         AS x(_id text, nome text, creditos integer, depto_responsavel text);

CREATE VIEW etl_mongo.professor AS
SELECT x._id AS mat_professor, x.cpf, x.departamento, x.formacao, x.tipo_jornada_trabalho
FROM etl_mongo.snapshot s,
     jsonb_to_recordset(s.dados->'professor')
         AS x(_id text, cpf text, departamento text, formacao text, tipo_jornada_trabalho text);

CREATE VIEW etl_mongo.usuario AS
SELECT x._id AS cpf, x.nome
FROM etl_mongo.snapshot s,
     jsonb_to_recordset(s.dados->'usuario') AS x(_id text, nome text);

CREATE VIEW etl_mongo.turma AS
SELECT x._id AS id_turma, x.cod_disc, x.numero, x.ano, x.semestre
FROM etl_mongo.snapshot s,
     jsonb_to_recordset(s.dados->'turma')
         AS x(_id integer, cod_disc text, numero integer, ano integer, semestre integer);

CREATE VIEW etl_mongo.cursa AS
SELECT x.id_turma, x.mat_estudante, x.nota
FROM etl_mongo.snapshot s,
     jsonb_to_recordset(s.dados->'cursa') AS x(id_turma integer, mat_estudante text, nota numeric);

CREATE VIEW etl_mongo.leciona AS
SELECT x.id_turma, x.mat_professor
FROM etl_mongo.snapshot s,
     jsonb_to_recordset(s.dados->'leciona') AS x(id_turma integer, mat_professor text);

-- O mesmo id só identifica a mesma oferta se os atributos conferirem.
CREATE VIEW etl_mongo.oferta AS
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

CREATE VIEW etl_mongo.fato AS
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

RESET ROLE;
