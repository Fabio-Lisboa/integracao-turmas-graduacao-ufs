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
3. **MongoDB da Parte 2 (`universidade_mongo`):** Coleções lidas pelo próprio Hop com **MongoDB Input** (pipeline `13b`) e gravadas no schema intermediário `etl_mongo` ([`sql/02_preparar_mongodb.sql`](sql/02_preparar_mongodb.sql)) antes da conciliação.

Os pipelines em `hop/` estão organizados por fonte e ordem de dependência (dimensões antes da tabela de fatos). O workflow [`hop/00_carga_completa.hwf`](hop/00_carga_completa.hwf) executa toda a carga em ordem: esvazia o esquema estrela, prepara o staging do MongoDB e roda os pipelines `03` a `17`.

| Sequência | Pipelines | Responsabilidade |
| :--- | :--- | :--- |
| **Exploração UFS** | `01` a `02` (`*_ufs.hpl`) | Conferência dos períodos nos CSVs e filtragem exclusiva das turmas de graduação (gerando auxiliares em `saida/`). |
| **Carga UFS** | `03` a `08` (`*_ufs.hpl`) | Povoamento das dimensões (`semestre`, `departamento`, `disciplina`, `professor`), carga de `fato_turma` e vinculação em `turma_professor`. Gravação em lote (*Table Output*), porque a carga parte do esquema vazio. |
| **Carga PostgreSQL** | `09` a `13` (`*_pg.hpl`) | Extração de dimensões, ofertas, vínculos docentes e cálculo de métricas de aprovação/reprovação a partir de `cursa`. |
| **Extração MongoDB** | `13b_extrair_mongodb.hpl` | Leitura de 8 coleções com *MongoDB Input* e gravação no staging `etl_mongo`. |
| **Integração MongoDB** | `14` a `17` (`*_mongo.hpl`) | Leitura do schema de staging `etl_mongo`, conciliação das turmas compartilhadas com o PostgreSQL (evitando duplicidade) e carga consolidada sob a origem `UNIVERSIDADE`. |

---

## Estrutura do Repositório

```text
├── config/                 # ambiente-exemplo.json (copiar para ambiente.json, fora do Git)
├── dados/ufs/              # CSVs oficiais do portal dados.ufs.br (2020–2026)
├── hop/                    # workflow 00_carga_completa.hwf e pipelines ETL (.hpl)
├── metadata/               # conexões (PostgreSQL e MongoDB) e run configurations do Hop
├── saida/                  # CSVs auxiliares de validação de períodos da UFS
├── sql/                    # reset (00), esquema estrela (01) e staging do MongoDB (02)
├── IA-testar_carga_rds.sh  # carga completa no Amazon RDS (Hop em Docker)
└── IA-testar_*.sh          # scripts automatizados de validação por entidade
```

## Como Executar e Validar

### 1. Variáveis de Conexão

As conexões em `metadata/` usam variáveis de ambiente do Hop. Copie [`config/ambiente-exemplo.json`](config/ambiente-exemplo.json) para `config/ambiente.json` (ignorado pelo Git), preencha as senhas e crie um ambiente no Hop apontando para esse arquivo.

| Conexão | Banco | Usuário | Variáveis |
| :--- | :--- | :--- | :--- |
| `dw_turmas` | destino (RDS) | `hop_etl` | `DW_HOST`, `DW_PORT`, `DW_PASSWORD` |
| `universidade_db` | Parte 1 (RDS) | `hop_reader` | `PG_ORIGEM_HOST`, `PG_ORIGEM_PORT`, `PG_ORIGEM_SSLMODE`, `PG_ORIGEM_PASSWORD` |
| `universidade_mongo` | Parte 2 (EC2) | `hop_reader` | `MONGO_HOST`, `MONGO_PORT`, `MONGO_PASSWORD` |

### 2. Execução da Carga

No **Hop GUI**: abra `hop/00_carga_completa.hwf`, selecione o projeto e o ambiente e clique em *Run*.

Pelo terminal, com o Docker ativo (o script pergunta as senhas que não forem passadas):

```bash
RDS_HOST=ENDPOINT_DO_RDS MONGO_HOST=IP_DA_EC2 bash IA-testar_carga_rds.sh
```

O workflow começa esvaziando o esquema estrela, então pode ser executado várias vezes sem duplicar dados. Para deixar as tabelas vazias antes da apresentação, use [`sql/00_resetar_dw.sql`](sql/00_resetar_dw.sql).

**Rede da UFS:** a rede derruba conexões TLS na porta 5432. Use o hotspot do celular ou um túnel SSH pela EC2 e aponte `DW_HOST`/`PG_ORIGEM_HOST` para `localhost` e as portas para `15432`:

```bash
ssh -f -N -i chave.pem -L 127.0.0.1:15432:ENDPOINT_DO_RDS:5432 ubuntu@IP_DA_EC2
RDS_HOST=localhost RDS_PORT=15432 MONGO_HOST=IP_DA_EC2 bash IA-testar_carga_rds.sh
```

### 3. Testes por Entidade

Cada script usa um PostgreSQL temporário como destino:

```bash
bash IA-testar_vinculos_ufs.sh
bash IA-testar_carga_postgresql.sh
bash IA-testar_mongodb.sh
bash IA-testar_fato_turmas.sh
```

## Resultados Consolidados no Data Warehouse

Após a execução completa do ETL no `dw_turmas`, a base analítica apresenta os seguintes volumes:

* **Dimensões:** 30 semestres, 238 departamentos, 13.021 disciplinas e 1.820 professores.
* **Fatos e Vínculos:** 72.962 ofertas em `dw.fato_turma` e 79.956 associações em `dw.turma_professor`:
  * **UFS:** 72.934 ofertas e 1.405.168 matrículas (notas em `NULL`).
  * **UNIVERSIDADE** (PostgreSQL + MongoDB conciliados): 28 ofertas e 77 matrículas, sendo 17 ofertas com média, aprovados e reprovados (registros originais e inseridos via CRUD).

## Consultas de Demonstração

```sql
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
```
