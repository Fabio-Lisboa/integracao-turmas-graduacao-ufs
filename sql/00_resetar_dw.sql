-- Deixa o esquema estrela vazio antes da apresentacao, como pede o enunciado.
-- Executar no banco dw_turmas (DBeaver ou psql) com o usuario master do RDS ou com o hop_etl.
-- O schema etl_mongo e recriado pelo workflow na proxima carga.

-- Sem RESTART IDENTITY: o hop_etl tem TRUNCATE, mas nao e dono das sequences.
-- Com o usuario master, pode-se acrescentar RESTART IDENTITY para os ids voltarem a 1.
TRUNCATE dw.turma_professor, dw.fato_turma, dw.dim_professor,
         dw.dim_disciplina, dw.dim_departamento, dw.dim_semestre;

DROP SCHEMA IF EXISTS etl_mongo CASCADE;

-- Conferencia: todas as contagens devem ser zero.
SELECT 'dim_semestre' AS tabela, count(*) FROM dw.dim_semestre
UNION ALL SELECT 'dim_departamento', count(*) FROM dw.dim_departamento
UNION ALL SELECT 'dim_disciplina', count(*) FROM dw.dim_disciplina
UNION ALL SELECT 'dim_professor', count(*) FROM dw.dim_professor
UNION ALL SELECT 'fato_turma', count(*) FROM dw.fato_turma
UNION ALL SELECT 'turma_professor', count(*) FROM dw.turma_professor;
