# Integração de Turmas de Graduação da UFS — Engenharia de Dados

Projeto prático desenvolvido para a disciplina de **Engenharia de Dados** (DCOMP/UFS — Prof. André Britto de Carvalho). O repositório concentra a **Parte 3** do trabalho, responsável por integrar dados heterogêneos em um **Data Warehouse (esquema estrela)** hospedado no Amazon RDS utilizando **Apache Hop**.

---

## Contextualização das Etapas Anteriores

O projeto completo foi dividido em três fases evolutivas sobre o domínio acadêmico universitário:

* **Parte 1 — Persistência Relacional (`universidade_db`):** Modelagem e implementação de uma aplicação CRUD (inserção, consulta, atualização e remoção) sobre o esquema relacional da universidade (`usuario`, `professor`, `leciona`, `turma`, `cursa`, entre outras) em um banco **PostgreSQL** hospedado no Amazon RDS.
* **Parte 2 — Persistência NoSQL (`universidade_mongo`):** Mapeamento lógico do esquema relacional para o modelo orientado a documentos no **MongoDB** (hospedado em instância na AWS), garantindo restrições de integridade e domínio na aplicação e implementando operações CRUD para `usuario`, `estudante`, `vinculo` e `curso`.
* **Parte 3 — Data Warehouse e ETL (`dw_turmas`):** Integração dos dados gerados nas Partes 1 e 2 (tanto a carga inicial quanto os registros inseridos via CRUD) com os dados abertos de graduação da UFS (2020 a 2026) em um modelo dimensional no Amazon RDS.

---

## Modelagem do Esquema Estrela (`dw_turmas`)

O banco analítico `dw_turmas` foi estruturado no schema `dw` (criado por [`sql/01_esquema_estrela.sql`](sql/01_esquema_estrela.sql)) e é alimentado pelo usuário dedicado `hop_etl`.

* **Tabela de Fatos (`dw.fato_turma`):** Possui granularidade de **uma linha por oferta de turma de graduação**. Armazena as chaves estrangeiras das dimensões, a coluna `origem` (`UFS` ou `UNIVERSIDADE`) e as métricas acadêmicas:
  * `matriculados`: total de discentes matriculados na oferta.
  * `media_notas`, `aprovados` ($\text{nota} \ge 5$) e `reprovados` ($\text{nota} < 5$): calculados a partir das matrículas quando disponíveis na origem. Nos dados abertos da UFS, esses campos permanecem como `NULL`.
* **Tabelas de Dimensão:**
  * `dw.dim_semestre`: ano e período letivo da oferta.
  * `dw.dim_departamento`: código (sigla) e nome das unidades acadêmicas/departamentos.
  * `dw.dim_disciplina`: código, nome, departamento responsável e carga/créditos (`cr_total`).
  * `dw.dim_professor`: nome, tipo de jornada de trabalho, formação e departamento de lotação.
* **Tabela Associativa (`dw.turma_professor`):** Resolve o relacionamento $N:N$ entre ofertas e docentes, permitindo que uma turma possua múltiplos professores sem duplicar o quantitativo de matriculados na `fato_turma`.

---

## Arquitetura do ETL e Pipelines (`hop/`)

A integração consome três fontes distintas:
1. **CSVs Abertos da UFS (`dados/ufs/`):** Arquivos de unidades acadêmicas, componentes curriculares, docentes e turmas de graduação de **2020 a 2026**.
2. **PostgreSQL da Parte 1 (`universidade_db`):** Tabelas relacionais originais somadas aos registros manipulados pelo CRUD.
3. **MongoDB da Parte 2 (`universidade_mongo`):** Coleções de documentos extraídas via [`scripts/extrair_mongodb.js`](scripts/extrair_mongodb.js) para o schema intermediário `etl_mongo` ([`sql/02_preparar_mongodb.sql`](sql/02_preparar_mongodb.sql)) antes da conciliação no Hop.

Os **17 pipelines** em `hop/` estão organizados por fonte e ordem de dependência (dimensões antes da tabela de fatos):

| Sequência | Pipelines | Responsabilidade |
| :--- | :--- | :--- |
| **Exploração UFS** | `01` a `02` (`*_ufs.hpl`) | Conferência dos períodos nos CSVs e filtragem exclusiva das turmas de graduação (gerando auxiliares em `saida/`). |
| **Carga UFS** | `03` a `08` (`*_ufs.hpl`) | Povoamento das dimensões (`semestre`, `departamento`, `disciplina`, `professor`), carga de `fato_turma` e vinculação em `turma_professor`. |
| **Carga PostgreSQL** | `09` a `13` (`*_pg.hpl`) | Extração de dimensões, ofertas, vínculos docentes e cálculo de métricas de aprovação/reprovação a partir de `cursa`. |
| **Integração MongoDB** | `14` a `17` (`*_mongo.hpl`) | Leitura do schema de staging `etl_mongo`, conciliação das turmas compartilhadas com o PostgreSQL (evitando duplicidade) e carga consolidada sob a origem `UNIVERSIDADE`. |

---

## Estrutura do Repositório

```text
├── dados/ufs/              # CSVs oficiais do portal dados.ufs.br (2020–2026)
├── hop/                    # 17 pipelines ETL (.hpl) do Apache Hop
├── metadata/rdbms/         # Definições de conexão (dw_turmas.json e universidade_db.json)
├── saida/                  # CSVs auxiliares de validação de períodos da UFS
├── scripts/                # Script Node/mongosh para extração do MongoDB (extrair_mongodb.js)
├── sql/                    # DDLs do esquema estrela (01) e do staging MongoDB (02)
├── IA-executar_carga_rds.sh # Script orquestrador da carga completa no Amazon RDS
└── testar_*.sh             # Scripts automatizados de validação por entidade
Como Executar e Validar
1. Variáveis de Conexão
As conexões configuradas em metadata/rdbms/ utilizam variáveis de ambiente para apontar para as instâncias na AWS:

Destino (dw_turmas): DW_HOST, DW_PORT e DW_PASSWORD (usuário hop_etl).

Origem Relacional (universidade_db): PG_ORIGEM_HOST e PG_ORIGEM_PASSWORD (usuário hop_reader).

Origem NoSQL (universidade_mongo): URI/credenciais do usuário hop_reader informadas durante a extração do MongoDB.

2. Execução da Carga e Testes
Com o Docker ativo no ambiente (Codespace ou máquina local):

Bash
# Executar o fluxo completo de extração e carga no RDS
bash IA-executar_carga_rds.sh

# Rodar baterias individuais de validação
bash testar_vinculos_ufs.sh
bash testar_carga_postgresql.sh
bash testar_mongodb.sh
bash testar_fato_turmas.sh
Resultados Consolidados no Data Warehouse
Após a execução completa do ETL no dw_turmas, a base analítica apresenta os seguintes volumes:

Dimensões: 30 semestres, 238 departamentos, 13.021 disciplinas e 1.820 professores.

Fatos e Vínculos: 72.962 ofertas em dw.fato_turma e 79.956 associações em dw.turma_professor:

UFS: 72.934 ofertas e 1.405.168 matrículas (notas em NULL).

UNIVERSIDADE (PostgreSQL + MongoDB conciliados): 28 ofertas e 77 matrículas, sendo 17 ofertas consolidadas com cálculo de média, aprovados e reprovados (contemplando os registros originais e os inseridos via CRUD).

Consultas de Demonstração
SQL
-- 1. Totais de ofertas, matrículas e notas por fonte integrada
SELECT origem,
       COUNT(*) AS ofertas,
       SUM(matriculados) AS matriculas,
       COUNT(media_notas) AS ofertas_com_nota,
       ROUND(AVG(media_notas), 2) AS media_geral
FROM dw.fato_turma
GROUP BY origem
ORDER BY origem;

-- 2. Conferência da conciliação entre PostgreSQL e MongoDB
SELECT COUNT(*) AS total_mongo,
       COUNT(*) FILTER (WHERE compartilhada) AS compartilhadas_pg,
       COUNT(*) FILTER (WHERE NOT compartilhada) AS exclusivas_mongo
FROM etl_mongo.oferta;

-- 3. Análise de matrículas por departamento e semestre
SELECT dep.codigo AS sigla,
       dep.nome AS departamento,
       COUNT(*) AS ofertas,
       SUM(f.matriculados) AS total_matriculados
FROM dw.fato_turma f
JOIN dw.dim_departamento dep ON dep.departamento_id = f.departamento_responsavel_id
JOIN dw.dim_semestre s ON s.semestre_id = f.semestre_id
WHERE s.ano = 2025 AND s.periodo = 1
GROUP BY dep.departamento_id, dep.codigo, dep.nome
ORDER BY total_matriculados DESC;