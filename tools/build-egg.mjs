// Gera o JSON do Egg a partir de src/install.template.sh + src/start-ark.sh
// Uso: node tools/build-egg.mjs
import fs from "node:fs";
import path from "node:path";

const root = path.resolve(import.meta.dirname, "..");
const read = (p) => fs.readFileSync(path.join(root, p), "utf8");

const startScript = read("src/start-ark.sh").trim();
const installTemplate = read("src/install.template.sh");

if (startScript.includes("ARK_START_EOF")) {
  throw new Error("start-ark.sh nao pode conter o delimitador do heredoc ARK_START_EOF");
}

const installScript = installTemplate
  .replace("@@START_SCRIPT@@", startScript)
  .replace(/\r\n/g, "\n")
  .trim();

const variables = [
  {
    name: "Server Password",
    description:
      "Senha para os jogadores entrarem no servidor. Deixe vazio para servidor publico.",
    env_variable: "ARK_PASSWORD",
    default_value: "",
    user_viewable: true,
    user_editable: true,
    rules: "nullable|alpha_dash|between:1,100",
    field_type: "text",
  },
  {
    name: "Admin Password",
    description: "Senha de administrador (console in-game e RCON). Troque o valor padrao.",
    env_variable: "ARK_ADMIN_PASSWORD",
    default_value: "PleaseChangeMe",
    user_viewable: true,
    user_editable: true,
    rules: "required|alpha_dash|between:1,100",
    field_type: "text",
  },
  {
    name: "Server Map",
    description:
      "Mapa inicial. Ex.: TheIsland, TheCenter, Ragnarok, ScorchedEarth_P, Aberration_P, Extinction, Valguero_P, Genesis, CrystalIsles, Gen2, LostIsland, Fjordur.",
    env_variable: "SERVER_MAP",
    default_value: "TheIsland",
    user_viewable: true,
    user_editable: true,
    rules: "required|string|max:30",
    field_type: "text",
  },
  {
    name: "Server Name",
    description: "Nome exibido na lista de servidores da ARK.",
    env_variable: "SESSION_NAME",
    default_value: "ARK ARM64 powered by Pterodactyl",
    user_viewable: true,
    user_editable: true,
    rules: "required|string|max:128",
    field_type: "text",
  },
  {
    name: "Max Players",
    description:
      "Maximo de jogadores. Em ARM64 com box64 comece com 8-10; cada jogador consome CPU emulada.",
    env_variable: "MAX_PLAYERS",
    default_value: "10",
    user_viewable: true,
    user_editable: true,
    rules: "required|integer|min:1|max:200",
    field_type: "text",
  },
  {
    name: "Query Port",
    description:
      "Porta UDP de query (steam/lista de servidores). Crie uma allocation UDP para ela no node.",
    env_variable: "QUERY_PORT",
    default_value: "27015",
    user_viewable: true,
    user_editable: true,
    rules: "required|integer|between:1024,65535",
    field_type: "text",
  },
  {
    name: "RCON Port",
    description:
      "Porta TCP do RCON (usada no desligamento gracioso). Crie uma allocation TCP para ela no node.",
    env_variable: "RCON_PORT",
    default_value: "27020",
    user_viewable: true,
    user_editable: true,
    rules: "required|integer|between:1024,65535",
    field_type: "text",
  },
  {
    name: "BattleEye",
    description:
      "1 = tenta habilitar BattlEye (nao funciona emulado). 0 = -NoBattlEye (recomendado em ARM64).",
    env_variable: "BATTLE_EYE",
    default_value: "0",
    user_viewable: true,
    user_editable: true,
    rules: "required|boolean",
    field_type: "text",
  },
  {
    name: "Mods (Steam Workshop IDs)",
    description:
      "IDs de mods do Steam Workshop (o numero depois de id= na URL), separados por virgula e sem espaco. Ex.: 1404697612,895711211. A ordem define a prioridade (o primeiro tem prioridade). Baixados/atualizados automaticamente ao iniciar via SteamCMD 64-bit (box64).",
    env_variable: "GAME_MOD_IDS",
    default_value: "",
    user_viewable: true,
    user_editable: true,
    rules: "nullable|string|max:500",
    field_type: "text",
  },
  {
    name: "Cluster ID",
    description:
      "Identificador do cluster (ex.: arkcluster2026). Deixe vazio para servidor isolado.",
    env_variable: "CLUSTER_ID",
    default_value: "",
    user_viewable: true,
    user_editable: true,
    rules: "nullable|alpha_dash|max:64",
    field_type: "text",
  },
  {
    name: "Cluster Directory",
    description:
      "Pasta compartilhada do cluster (ex.: /home/container/arkcluster). Precisa ser um mount compartilhado entre os servidores.",
    env_variable: "CLUSTER_DIR",
    default_value: "",
    user_viewable: true,
    user_editable: true,
    rules: "nullable|string|max:255",
    field_type: "text",
  },
  {
    name: "Additional Arguments",
    description:
      "Argumentos extras de inicializacao. Ex.: -crossplay -NoHangDetection -UseServerNetSpeedCheck",
    env_variable: "ARGS",
    default_value: "-NoHangDetection",
    user_viewable: true,
    user_editable: true,
    rules: "nullable|string|max:1000",
    field_type: "text",
  },
  {
    name: "Auto Update on Start",
    description:
      "0 = recomendado. Use o botao Reinstall para atualizar. 1 = tenta rodar SteamCMD a cada boot (mais lento e sujeito a falha).",
    env_variable: "AUTO_UPDATE",
    default_value: "0",
    user_viewable: true,
    user_editable: true,
    rules: "required|boolean",
    field_type: "text",
  },
  {
    name: "Xvfb (virtual display)",
    description:
      "1 = inicia um Xvfb dentro do container. A ARK aborta em ambiente headless sem DISPLAY.",
    env_variable: "XVFB_ENABLE",
    default_value: "1",
    user_viewable: true,
    user_editable: true,
    rules: "required|boolean",
    field_type: "text",
  },
  {
    name: "Box64 Extra Env",
    description:
      'Variaveis extras do box64 no formato "CHAVE=valor CHAVE2=valor2". Ajuste com cuidado.',
    env_variable: "BOX64_EXTRA_ENV",
    default_value:
      "BOX64_DYNAREC_BIGBLOCK=0 BOX64_DYNAREC_STRONGMEM=1 BOX64_DYNAREC_SAFEFLAGS=1 BOX64_DYNAREC_CALLRET=1 BOX64_DYNAREC_FASTNAN=1 BOX64_DYNAREC_FASTROUNDING=1 BOX64_DYNAREC_PAUSE=3",
    user_viewable: true,
    user_editable: true,
    rules: "nullable|string|max:1000",
    field_type: "text",
  },
  {
    name: "App ID",
    description: "Steam App ID do servidor dedicado da ARK: Survival Evolved.",
    env_variable: "SRCDS_APPID",
    default_value: "376030",
    user_viewable: true,
    user_editable: false,
    rules: "nullable|numeric",
    field_type: "text",
  },
];

const egg = {
  _comment:
    "Egg comunitario para ARK: Survival Evolved em ARM64 via box64. Nao oficial. Teste antes de producao.",
  meta: {
    version: "PTDL_v2",
    update_url: null,
  },
  exported_at: new Date().toISOString(),
  name: "ARK: Survival Evolved (ARM64 / Box64)",
  author: "ark-arm64@example.com",
  description:
    "ARK: Survival Evolved dedicado em ARM64 (Oracle Ampere A1, Raspberry Pi, etc.) usando box64 para emular o binario x86_64. Imagem com box64/box86, Xvfb e rcon. EXPERIMENTAL: performance menor que x86_64 e nao suportado pela Studio Wildcard. Inclui instalacao via SteamCMD, desligamento gracioso por RCON, suporte a mods do Steam Workshop (com wrapper ARM64 do SteamCMD), cluster e arquivos de configuracao padrao (GameUserSettings.ini, Game.ini, Engine.ini).",
  features: ["steam_disk_space"],
  docker_images: {
    "Emulation box64 box86 Xvfb rcon - ARM64":
      "quintenqvd/pterodactyl_images:emulation",
  },
  file_denylist: [],
  startup: "bash /home/container/start-ark.sh",
  config: {
    files: "{}",
    startup: JSON.stringify({ done: "ARK_SERVER_READY" }),
    logs: "{}",
    stop: "^C",
  },
  scripts: {
    installation: {
      script: installScript,
      container: "quintenqvd/pterodactyl_images:installer_steamcmd",
      entrypoint: "bash",
    },
  },
  variables,
};

const out = path.join(root, "egg-ark-survival-evolved-arm64.json");
fs.writeFileSync(out, JSON.stringify(egg, null, 4) + "\n", "utf8");

// Copias soltas para copiar/colar no painel (Install Script) ou inspecionar.
const buildDir = path.join(root, "build");
fs.mkdirSync(buildDir, { recursive: true });
fs.writeFileSync(path.join(buildDir, "install.sh"), installScript + "\n", "utf8");
fs.writeFileSync(path.join(buildDir, "start-ark.sh"), startScript + "\n", "utf8");

console.log(`Egg gerado: ${out}`);
console.log(`Install script: ${installScript.length} bytes | start-ark.sh: ${startScript.length} bytes`);
console.log(`Scripts soltos: ${path.join(buildDir, "install.sh")} e ${path.join(buildDir, "start-ark.sh")}`);
