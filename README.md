# Parte 1 e 2 — Partes Anteriores

## Parte 1
A parte 1 consiste no desenvolvimento de um programa que efetua o CRUD
(insert,delete, update e leitura) em tabelas no esquema relacional trabalhado em
aula. As tabelas são usuário, professor, leciona e turma. Essa etapa tem como
objetivo o desenvolvimento de um programa que se comunica com um SGBD e
executa operações de manipulação de dados.
O grupo está livre para escolher a linguagem de programação/framework. Porém, o
SGBD deve ser o postgresql, hospedado na AWS e o banco de dados deve conter
todas as tabelas do esquema.

## Parte 2
A parte 2 consiste no mapeamento das tabelas dos modelos relacional para o banco
de dados MongoDB e em seguida a implementação do CRUD.
Projeto Lógico - NoSQL
O projeto lógico consiste no mapeamento de todas as tabelas do script
universidade do banco de dados relacional trabalhado na disciplina para a
representação do MongoDB. Essa etapa visa a pesquisa e estudo de SGBDs
NoSQL e em seguida a representação de cada estrutura no modelo escolhido
Pesquisa e estudo: o grupo deve fazer uma pesquisa por SGBDs NoSQL e suas
respectivas representações. A partir dessa pesquisa o grupo deverá escolher oSGBD que será utilizado. Além disso, o grupo deve buscar métodos de
mapeamento de um projeto conceitual ou do projeto lógico no modelo relacional
para o NoSQL escolhido.
Mapeamento: Todas as tabelas devem ser representadas no NoSQL. Além disso, o
grupo deverá discutir como garantir as restrições definidas (restrição de chave, de
integridade referencial, de domínio e not null) e implementar a representação das
entidades garantindo essas restrições.
CRUD: CRUD das estruturas referentes às tabelas usuário, estudante, vínculo e
curso. Essa etapa tem como objetivo o desenvolvimento de um programa que se
comunica com um SGBD NoSQL e executar operações de manipulação de dados.
O grupo está livre para escolher a linguagem de programação/framework. Porém, o
SGBD deve ser o MongoDB, hospedado na AWS e o banco de dados deve conter
todas as estruturas do esquema relacional mapeadas.
Relatório
Nesta etapa, é necessário enviar o código fonte, idealmente através de um projeto
no github ou ferramenta similar. Para cada método, é necessário mostrar o efeito
dele no banco de dados. A avaliação da aplicação será através de apresentação
para o professor no fim do semestre.

# Parte 3 — Integração de dados

Aqui está a terceira parte do trabalho de Engenharia de Dados. Usamos o Apache Hop para carregar um banco de turmas de graduação. Os arquivos da UFS vão de 2020 a 2026 e estão em `dados/ufs/`, conforme especificação do projeto prático. As outras fontes são os bancos usados nos CRUDs das Partes 1 e 2.

O banco de destino é o `dw_turmas`, no RDS. As tabelas foram criadas com o arquivo [01_esquema_estrela.sql](sql/01_esquema_estrela.sql).

Na `fato_turma`, cada oferta tem uma linha. Se uma turma tem dois professores, os dois aparecem em `turma_professor` e a quantidade de matriculados fica na fato. Os CSVs da UFS não trazem notas. Para as turmas do PostgreSQL, usamos as notas da tabela `cursa` e contamos como aprovado quem tirou pelo menos 5.

## Como rodamos

Os arquivos do Hop estão em `hop/`. Rodamos do `03` ao `08` para carregar os CSVs e do `09` ao `12` para carregar o PostgreSQL. A ordem importa porque a carga das turmas usa as dimensões que já foram preenchidas. Os arquivos `01` e `02` foram usados para conferir os períodos nos CSVs.

Para repetir os testes que fizemos no Codespace, com o Docker ativo, rode na raiz do projeto:

```bash
bash testar_vinculos_ufs.sh
bash testar_carga_postgresql.sh
```

O teste do PostgreSQL pede o endereço do RDS e a senha do `hop_reader`. Os dois scripts gravam em um PostgreSQL temporário. No teste da UFS, chegamos a 72.934 ofertas, 1.405.168 matrículas e 79.933 vínculos com professores. Na Parte 1, entraram 27 turmas, 77 matrículas e 22 vínculos. Dessas turmas, 17 tinham notas.

## Apresentação

A ideia é começar com as tabelas vazias no `dw_turmas`, rodar as cargas e mostrar os totais por fonte.

```sql
SELECT origem, count(*) AS ofertas, sum(matriculados) AS matriculas
FROM dw.fato_turma
GROUP BY origem
ORDER BY origem;
```

As conexões do Hop ficam em `metadata/rdbms/`. Para o destino, usamos `DW_HOST`, `DW_PORT` e `DW_PASSWORD`. Para ler o PostgreSQL da Parte 1, usamos `PG_ORIGEM_HOST` e `PG_ORIGEM_PASSWORD`. Preencha esses valores no ambiente do Hop, fora do repositório.

Ainda falta conectar a Parte 2 e rodar o teste com as três fontes juntas. Como o MongoDB recebeu uma cópia da carga inicial do PostgreSQL, vamos conferir se as turmas que estão nos dois bancos aparecem uma vez no resultado.
