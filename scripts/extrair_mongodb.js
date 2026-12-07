const fs = require("fs");
const campos = {
  departamento: ["nome"],
  semestre: ["ano", "semestre"],
  disciplina: ["nome", "creditos", "depto_responsavel"],
  professor: ["cpf", "departamento", "formacao", "tipo_jornada_trabalho"],
  usuario: ["nome"],
  turma: ["cod_disc", "numero", "ano", "semestre"],
  cursa: ["mat_estudante", "id_turma", "nota"],
  leciona: ["id_turma", "mat_professor"]
};

const dados = {};
for (const [colecao, colunas] of Object.entries(campos)) {
  const projecao = Object.fromEntries(colunas.map(campo => [campo, 1]));
  dados[colecao] = db.getCollection(colecao).find({}, projecao).toArray();
}
fs.writeFileSync("/mongo-dados.json", EJSON.stringify(dados, { relaxed: true }));
printjson(Object.fromEntries(Object.entries(dados).map(([nome, docs]) => [nome, docs.length])));
