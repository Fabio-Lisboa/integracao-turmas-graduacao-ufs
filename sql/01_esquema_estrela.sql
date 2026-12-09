--executar no banco dw_turmas com o usuário hop_etl existindo
BEGIN;

CREATE SCHEMA dw;

CREATE TABLE dw.dim_semestre (
    semestre_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    ano integer NOT NULL,
    periodo integer NOT NULL,
    UNIQUE (ano, periodo)
);

CREATE TABLE dw.dim_departamento (
    departamento_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    chave_cadastro text UNIQUE NOT NULL,
    codigo text NOT NULL,
    nome text NOT NULL
);

CREATE TABLE dw.dim_disciplina (
    disciplina_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    chave_cadastro text UNIQUE NOT NULL,
    codigo text NOT NULL,
    nome text NOT NULL,
    cr_total integer CHECK (cr_total >= 0),
    departamento_responsavel_id bigint REFERENCES dw.dim_departamento (departamento_id)
);

CREATE TABLE dw.dim_professor (
    professor_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    chave_cadastro text UNIQUE NOT NULL,
    nome text,
    tipo_jornada_trabalho text,
    formacao text,
    departamento_lotacao_id bigint REFERENCES dw.dim_departamento (departamento_id)
);

CREATE TABLE dw.fato_turma (
    turma_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    origem text NOT NULL CHECK (origem IN ('UFS', 'UNIVERSIDADE')),
    chave_oferta text NOT NULL,
    codigo_turma text,
    campus text,
    semestre_id bigint REFERENCES dw.dim_semestre (semestre_id),
    disciplina_id bigint NOT NULL REFERENCES dw.dim_disciplina (disciplina_id),
    departamento_responsavel_id bigint REFERENCES dw.dim_departamento (departamento_id),
    matriculados integer CHECK (matriculados >= 0),
    media_notas numeric,
    aprovados integer CHECK (aprovados >= 0),
    reprovados integer CHECK (reprovados >= 0),
    UNIQUE (origem, chave_oferta),
    CHECK (aprovados + reprovados <= matriculados)
);

--uma turma pode ter mais de um professor e as matrículas ficam na fato_turma
CREATE TABLE dw.turma_professor (
    turma_id bigint REFERENCES dw.fato_turma (turma_id),
    professor_id bigint REFERENCES dw.dim_professor (professor_id),
    PRIMARY KEY (turma_id, professor_id)
);

GRANT USAGE ON SCHEMA dw TO hop_etl;
GRANT SELECT, INSERT, UPDATE, DELETE, TRUNCATE ON ALL TABLES IN SCHEMA dw TO hop_etl;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA dw TO hop_etl;

COMMIT;
