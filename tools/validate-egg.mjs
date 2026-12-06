// Valida o egg contra as regras de importacao do Pterodactyl.
// Uso: node tools/validate-egg.mjs [caminho-do-egg.json]
//
// Referencia: app/Models/Egg.php (Egg::$validationRules) e
//             app/Models/EggVariable.php (EggVariable::$validationRules).
// Quando uma dessas regras falha, o painel responde HTTP 500.
import fs from "node:fs";
import path from "node:path";

const file =
  process.argv[2] ||
  path.join(path.resolve(import.meta.dirname, ".."), "egg-ark-survival-evolved-arm64.json");

const errors = [];
const fail = (msg) => errors.push(msg);

let egg;
try {
  egg = JSON.parse(fs.readFileSync(file, "utf8"));
} catch (e) {
  console.error(`JSON invalido: ${e.message}`);
  process.exit(1);
}

// --- meta / campos gerais ----------------------------------------------------
if (!["PTDL_v1", "PTDL_v2"].includes(egg?.meta?.version)) {
  fail("meta.version deve ser PTDL_v1 ou PTDL_v2");
}
if (typeof egg.name !== "string" || !egg.name || egg.name.length > 191) {
  fail("name: obrigatorio, string, max 191");
}
if (egg.description != null && typeof egg.description !== "string") {
  fail("description: deve ser string ou null");
}
if (
  typeof egg.author !== "string" ||
  !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(egg.author)
) {
  fail(`author: precisa ser um e-mail valido (recebido: ${JSON.stringify(egg.author)})`);
}
if (egg.features != null && !Array.isArray(egg.features)) {
  fail("features: deve ser array ou null");
}
if (egg.file_denylist != null) {
  if (!Array.isArray(egg.file_denylist)) fail("file_denylist: deve ser array");
  else if (egg.file_denylist.some((v) => typeof v !== "string")) {
    fail("file_denylist: todos os itens devem ser string");
  }
}
if (typeof egg.startup !== "string" || !egg.startup) {
  fail("startup: obrigatorio, string");
}

// --- docker images -----------------------------------------------------------
// O Pterodactyl armazena docker_images como "Nome de exibicao => imagem".
// A tela de edicao renderiza cada par como "chave|valor" (ou so "chave" quando
// iguais) e valida essa string com o regex abaixo. Inverter a ordem quebra o
// save com "The docker images format is invalid.".
const imageRegex = /^[\w#.\/\- ]*\|?~?[\w.\/\-:@ ]*$/;
if (!egg.docker_images || typeof egg.docker_images !== "object") {
  fail("docker_images: obrigatorio, objeto nao vazio");
} else {
  const entries = Object.entries(egg.docker_images);
  if (entries.length === 0) fail("docker_images: precisa de pelo menos 1 imagem");
  for (const [label, image] of entries) {
    if (typeof image !== "string" || image.length === 0 || image.length > 191) {
      fail(`docker_images["${label}"]: valor (imagem) deve ser string de 1..191 chars`);
      continue;
    }
    if (typeof label !== "string" || label.length === 0 || label.length > 191) {
      fail(`docker_images["${label}"]: chave (nome de exibicao) deve ter 1..191 chars`);
      continue;
    }
    const line = label === image ? label : `${label}|${image}`;
    if (!imageRegex.test(line)) {
      fail(
        `docker_images["${label}"]: a linha gerada "${line}" nao passa no regex do painel. ` +
          `Use "Nome de exibicao" => "imagem:tag" (a imagem nao pode ir na chave).`
      );
    }
  }
}

// --- config -------------------------------------------------------------------
if (!egg.config || typeof egg.config !== "object") {
  fail("config: obrigatorio");
} else {
  for (const key of ["files", "startup", "logs"]) {
    const value = egg.config[key];
    if (value == null) {
      fail(`config.${key}: obrigatorio`);
      continue;
    }
    if (typeof value !== "string") {
      fail(`config.${key}: deve ser uma STRING contendo JSON (nao objeto)`);
      continue;
    }
    try {
      JSON.parse(value);
    } catch {
      fail(`config.${key}: JSON invalido`);
    }
  }
  if (typeof egg.config.stop !== "string" || egg.config.stop.length > 191) {
    fail("config.stop: obrigatorio, string, max 191");
  }
}

// --- install script ----------------------------------------------------------
const install = egg.scripts?.installation;
if (!install || typeof install !== "object") {
  fail("scripts.installation: obrigatorio");
} else {
  if (typeof install.script !== "string" || !install.script.trim()) {
    fail("scripts.installation.script: obrigatorio");
  }
  if (typeof install.container !== "string" || !install.container.trim()) {
    fail("scripts.installation.container: obrigatorio");
  }
  if (typeof install.entrypoint !== "string" || !install.entrypoint.trim()) {
    fail("scripts.installation.entrypoint: obrigatorio");
  }
}

// --- variaveis ---------------------------------------------------------------
const reserved = new Set(
  "SERVER_MEMORY,SERVER_IP,SERVER_PORT,ENV,HOME,USER,STARTUP,SERVER_UUID,UUID".split(",")
);
if (!Array.isArray(egg.variables) || egg.variables.length === 0) {
  fail("variables: precisa ser um array com pelo menos 1 variavel");
} else {
  const seen = new Set();
  egg.variables.forEach((v, i) => {
    const at = `variables[${i}]`;
    if (typeof v.name !== "string" || !v.name || v.name.length > 191) {
      fail(`${at}.name: obrigatorio, string, max 191`);
    }
    if (typeof v.description !== "string") {
      fail(`${at}.description: deve ser string`);
    }
    if (typeof v.env_variable !== "string" || !/^\w{1,191}$/.test(v.env_variable)) {
      fail(`${at}.env_variable: apenas \\w, 1..191 (recebido: ${JSON.stringify(v.env_variable)})`);
    } else {
      if (reserved.has(v.env_variable)) {
        fail(`${at}.env_variable: "${v.env_variable}" e reservado pelo Pterodactyl`);
      }
      if (seen.has(v.env_variable)) {
        fail(`${at}.env_variable: duplicado ("${v.env_variable}")`);
      }
      seen.add(v.env_variable);
    }
    if (typeof v.default_value !== "string") {
      fail(`${at}.default_value: deve ser string`);
    }
    if (typeof v.rules !== "string" || !v.rules.trim()) {
      fail(`${at}.rules: obrigatorio, string`);
    }
    for (const boolField of ["user_viewable", "user_editable"]) {
      if (typeof v[boolField] !== "boolean") {
        fail(`${at}.${boolField}: deve ser boolean`);
      }
    }
    if (v.field_type != null && typeof v.field_type !== "string") {
      fail(`${at}.field_type: deve ser string`);
    }
  });
}

if (errors.length > 0) {
  console.error(`Egg invalido (${errors.length} problema(s)):`);
  for (const e of errors) console.error(` - ${e}`);
  process.exit(1);
}

console.log(`Egg valido: ${path.basename(file)}`);
console.log(` - ${egg.variables.length} variaveis`);
for (const [label, image] of Object.entries(egg.docker_images)) {
  console.log(` - imagem: ${label} => ${image}`);
}
console.log(` - install: ${install.container} (${install.entrypoint})`);
