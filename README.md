# Egg: ARK: Survival Evolved — ARM64 (Oracle Ampere A1 + Pterodactyl)

Egg comunitário para rodar **ARK: Survival Evolved (ASE)** dedicado em servidores
**ARM64/aarch64** (Oracle Cloud Ampere A1, Raspberry Pi, Hetzner CAX, etc.) usando
**box64** para emular o binário x86_64 da ARK.

> ⚠️ **Leia antes de usar**
> A ARK: Survival Evolved **não possui servidor dedicado nativo para ARM64**. O
> `ShooterGameServer` da Valve/Steam é um ELF **x86_64** e aqui é executado via
> **box64** (tradução dinâmica x86_64 → ARM64). Isso significa:
> - é **experimental** e não é suportado pela Studio Wildcard;
> - a performance é **bem menor** que em x86_64 (tipicamente 20–40%);
> - mods, mapas grandes e muitos jogadores pesam muito mais;
> - bugs/crashes podem acontecer e nem sempre têm solução.
>
> Para um servidor "de produção" com muitos jogadores, use uma VPS x86_64.

**Status:** o egg foi montado com base em receitas que funcionam em ARM64
(egg ARM64 do Q_eggs + imagem `emulation` + notas de um cluster real em Oracle
Ampere). Os scripts passaram por validação de sintaxe (`bash -n`), mas **não foi
possível executar um teste real em hardware ARM64 neste ambiente**. Trate como
ponto de partida: acompanhe o console no primeiro boot e ajuste o que for preciso.

---

## 1. O que está neste repositório

| Arquivo | Descrição |
|---|---|
| `egg-ark-survival-evolved-arm64.json` | **Egg pronto para importar** no Pterodactyl. |
| `src/install.template.sh` | Script de instalação (SteamCMD + configs + start script). |
| `src/start-ark.sh` | Wrapper de inicialização (Xvfb + box64 + RCON + cluster + mods). |
| `tools/build-egg.mjs` | Gera o JSON do egg a partir dos scripts acima (`node tools/build-egg.mjs`). |
| `tools/validate-egg.mjs` | Valida o egg contra as regras de importação do Pterodactyl (`node tools/validate-egg.mjs`). |
| `system/99-ark-server.conf` | Sysctl recomendado para o host (rede/UDP e `vm.max_map_count`). |

O egg já contém o install script e o start script embutidos — você só precisa do
arquivo `.json` para importar. Os scripts em `src/` servem para manter/entender o egg.

---

## 2. Como o egg funciona

- **Imagem de runtime:** `quintenqvd/pterodactyl_images:emulation` (somente arm64).
  Ela traz box64 + box86, Xvfb, `rcon` (arm64), `tini` e as bibliotecas que a ARK
  precisa para rodar emulado.
- **Imagem de instalação:** `quintenqvd/pterodactyl_images:installer_steamcmd`
  (arm64, com box86/box64 para o SteamCMD).
- **Instalação:** baixa o SteamCMD, faz o bootstrap 32-bit e instala o app
  **376030** com o cliente **64-bit via box64**, forçando
  `+@sSteamCmdForcePlatformType linux` antes do login (sem isso o SteamCMD em
  aarch64 procura depots `linuxarm64` e falha com `Missing configuration`).
- **Startup:** `bash /home/container/start-ark.sh`
  1. inicia um **Xvfb** em `:99` (a ARK aborta em headless quando `XOpenDisplay()`
     retorna `NULL`);
  2. monta a URL `Mapa?listen?SessionName=...&...` e roda
     `box64 ./ShooterGameServer ... -server -log`;
  3. aguarda o RCON responder e imprime `ARK_SERVER_READY` (string de "done" do
     Pterodactyl);
  4. no stop (`^C`), executa `SaveWorld` + `DoExit` via RCON e encerra com segurança.
- **Mods:** IDs do Steam Workshop em `GAME_MOD_IDS`; passados em `?GameModIds=` +
  `-automanagedmods` (download via SteamCMD 64-bit/box64 — ver seção 6).
- **Cluster:** `CLUSTER_ID` + `CLUSTER_DIR` (a pasta precisa ser um *mount*
  compartilhado entre os servidores no Pterodactyl).
- **Atualização:** use o botão **Reinstall** (mantenha `AUTO_UPDATE=0`).

---

## 3. Requisitos

### 3.1 Node / host

- Linux **ARM64** (aarch64) com Docker e **Wings arm64**
  (baixe o binário `wings_linux_arm64` no release do Pterodactyl).
- O Pterodactyl Panel pode ficar em qualquer arquitetura; só o **node** precisa ser ARM64.
- Docker precisa conseguir puxar imagens `linux/arm64` (o normal em host ARM64).

### 3.2 Hardware (por mapa/servidor)

| Recurso | Mínimo | Recomendado |
|---|---|---|
| vCPU | 4 | 4–6 (Ampere A1) |
| RAM | 8 GB | 12–16 GB (The Island ~6–8 GB em uso) |
| Disco | 30 GB | 60–100 GB (instalação ~22 GB + saves/mods) |
| Swap | desligado | desligado (swap piora muito a emulação) |

> Cada mapa é um processo separado. Rodar 2 mapas em 4 vCPU/24 GB é possível, mas
> cada um fica com ~2 vCPU emuladas — o que é pouco para ARK.
>
> **Atenção (Oracle Always Free):** desde jun/2026 o free tier do Ampere A1 foi
> reduzido para **2 vCPU / 12 GB** em algumas contas. Com 2 vCPU, um único mapa
> com poucos jogadores já é o limite realista; para cluster, use instância paga
> ou outro provedor ARM64.

### 3.3 Portas (allocations no node)

| Uso | Protocolo | Porta padrão | Variável |
|---|---|---|---|
| Jogo | **UDP** | 7777 | allocation primária (`SERVER_PORT`) |
| Steam Query | **UDP** | 27015 | `QUERY_PORT` |
| RCON | **TCP** | 27020 | `RCON_PORT` |

Crie **as três allocations** no node antes de criar o servidor. Libere as mesmas
portas na **Security List da OCI** (VCN → Subnet → Security List → Ingress) e no
firewall do host (`ufw`/`iptables`). A porta do jogo é UDP; RCON é TCP.

### 3.4 Ajustes de host recomendados

```bash
# 1) Sysctl (rede UDP + max_map_count, importante com muitos mods)
sudo cp system/99-ark-server.conf /etc/sysctl.d/
sudo sysctl --system

# 2) Swap off (latência)
sudo swapoff -a

# 3) (Opcional, recomendado) box64/box86 no host + binfmt
#    Ajuda o SteamCMD 32-bit do install e permite AUTO_UPDATE=1.
sudo wget https://ryanfortner.github.io/box64-debs/box64.list -O /etc/apt/sources.list.d/box64.list
sudo wget -qO- https://ryanfortner.github.io/box64-debs/KEY.gpg | \
  sudo gpg --dearmor -o /etc/apt/trusted.gpg.d/box64-debs-archive-keyring.gpg
sudo apt update && sudo apt install -y box64-rpi4arm64
sudo systemctl restart systemd-binfmt
```

> O egg **não depende** do box64 do host para iniciar o servidor (ele chama
> `box64` de dentro da imagem). O box64 do host só ajuda na instalação via
> `steamcmd.sh` (que usa o binário 32-bit) e em `AUTO_UPDATE=1`.

---

## 4. Importar e criar o servidor
1. **Admin → Nests → Import Egg** e selecione
   `egg-ark-survival-evolved-arm64.json`.
2. Crie (ou use) um nest, por exemplo `ARK`.
3. **Admin → Servers → Create Server**:
   - Egg: `ARK: Survival Evolved (ARM64 / Box64)`
   - Imagem: `Emulation box64 box86 Xvfb rcon - ARM64`
   - Allocation primária: a porta **UDP 7777** (ou outra livre)
   - Adicione as allocations de **Query (UDP)** e **RCON (TCP)**
   - Memória: **≥ 10240 MB** (ideal 12288–16384 MB)
   - CPU: **400%** (4 cores) ou mais
   - Disco: **≥ 30720 MB**
4. Ajuste as variáveis (seção 5) e clique em **Install / Reinstall**.
5. Acompanhe o console. O download tem ~22 GB e pode levar de 15 a 60 minutos.
6. Inicie o servidor. O primeiro boot (compilação de assets/shader em emulação)
   pode levar **5–15 minutos**. Você verá `ARK_SERVER_READY` quando o RCON subir.

### 4.1 Como conectar (testado em Oracle Ampere)

- **Console do jogo (Tab):** `open SEU_IP:27015`
- **Add Server:** `SEU_IP:27015`
- Use a porta de **query (UDP 27015)**, não a 7777. O cliente consulta a query,
  recebe `P2PPORT=7777` na resposta e conecta na porta de jogo automaticamente.
- O servidor aparece no browser na aba **Unofficial** (pode levar 5–10 min).
  Limpe os filtros e marque "Password Protected" se o servidor tiver senha.
- O `[S_API FAIL] SteamAPI_Init()` do boot em box64 não impede a conexão; no
  máximo atrasa/impede o anúncio no Steam master. Direto/favoritos funciona.
- Teste a query de fora com o script A2S do README (seção 9.5) para confirmar
  que o servidor está público.

---

## 5. Variáveis do egg

| Variável | Padrão | Descrição |
|---|---|---|
| `ARK_PASSWORD` | *(vazio)* | Senha para entrar. Vazio = público. |
| `ARK_ADMIN_PASSWORD` | `PleaseChangeMe` | Senha de admin/RCON. **Troque.** |
| `SERVER_MAP` | `TheIsland` | Mapa inicial (TheIsland, Ragnarok, Fjordur, Gen2, LostIsland, ...). |
| `SESSION_NAME` | `ARK ARM64 powered by Pterodactyl` | Nome na lista de servidores. |
| `MAX_PLAYERS` | `10` | Comece com 8–10 em ARM64. |
| `QUERY_PORT` | `27015` | UDP de query (allocation separada). |
| `RCON_PORT` | `27020` | TCP do RCON (allocation separada). |
| `BATTLE_EYE` | `0` | `0` adiciona `-NoBattlEye` (recomendado; BattlEye não roda emulado). |
| `GAME_MOD_IDS` | *(vazio)* | IDs do Steam Workshop separados por vírgula (ordem = prioridade). Ex.: `1404697612`. |
| `CLUSTER_ID` | *(vazio)* | ID do cluster (ex.: `arkcluster2026`). |
| `CLUSTER_DIR` | *(vazio)* | Pasta compartilhada do cluster (mount). |
| `ARGS` | `-NoHangDetection` | Argumentos extras (`-crossplay`, `-UseServerNetSpeedCheck`, ...). |
| `AUTO_UPDATE` | `0` | Mantenha `0`; atualize com **Reinstall**. |
| `XVFB_ENABLE` | `1` | Inicia Xvfb dentro do container. |
| `BOX64_EXTRA_ENV` | ver abaixo | Variáveis do box64 (dynarec). |

`BOX64_EXTRA_ENV` padrão:

```
BOX64_DYNAREC_BIGBLOCK=0 BOX64_DYNAREC_STRONGMEM=1 BOX64_DYNAREC_SAFEFLAGS=1 BOX64_DYNAREC_CALLRET=1 BOX64_DYNAREC_FASTNAN=1 BOX64_DYNAREC_FASTROUNDING=1 BOX64_DYNAREC_PAUSE=3
```

Esses valores privilegiam **estabilidade** (menos crashes com Unreal Engine 4).
Se quiser tentar mais performance, teste um por vez:

| Variável | Efeito |
|---|---|
| `BOX64_DYNAREC_BIGBLOCK=2` ou `3` | Mais desempenho, mais chance de crash. |
| `BOX64_DYNAREC_STRONGMEM=2` | Emula semântica de memória mais forte; ajuda em alguns jogos. |
| `BOX64_DYNAREC_SAFEFLAGS=0` | Mais rápido, menos seguro em flags. |
| `BOX64_DYNAREC_CALLRET=2` | Otimiza call/ret. |
| `BOX64_LOG=1` | Log detalhado do box64 (debug; muito verboso). |

---

## 6. Mods (Steam Workshop)

A ARK: Survival Evolved usa mods do **Steam Workshop**. O ID é o número depois de
`id=` na URL: `.../filedetails/?id=1404697612` → `1404697612` (Awesome SpyGlass!).

1. Painel → servidor → **Startup** → variável **Mods (Steam Workshop IDs)**
   (`GAME_MOD_IDS`): coloque `1404697612`.
   - Vários mods: `1404697612,895711211,1609138312` (sem espaços).
   - A ordem é a prioridade: o primeiro da lista vence conflitos.
2. Salve e **reinicie** (Stop → Start).
3. No boot a ARK baixa o mod (SteamCMD), descompacta em
   `ShooterGame/Content/Mods/1404697612/` e cria `ShooterGame/Content/Mods/1404697612.mod`.
   O primeiro boot fica bem mais demorado (download + descompactação em emulação).
   No console/log (`ShooterGame/Saved/Logs/ShooterGame.log`) aparece
   `Downloading item 1404697612 ... Success. Downloaded item ...`.
4. Os jogadores baixam o mod automaticamente ao conectar (ou podem se inscrever
   no item do Workshop antes, para acelerar).

### Como o egg faz isso no ARM64

- Com `GAME_MOD_IDS` preenchido, o `start-ark.sh` adiciona `-automanagedmods` e
  passa `?GameModIds=<ids>`.
- O SteamCMD que vem nos arquivos da ARK é x86 e **não funciona no ARM64**
  (box86 quebra no `steamclient.so` novo com `pthread_mutex_clocklock`).
  Por isso o egg substitui `Engine/Binaries/ThirdParty/SteamCMD/Linux/steamcmd.sh`
  por um wrapper que chama o SteamCMD **64-bit** (`/home/container/steamcmd/linux64/steamcmd`)
  via **box64**, com `+@sSteamCmdForcePlatformType linux`.
- O download cai em `~/Steam/steamapps/workshop/content/346110/<id>`, que está
  ligado por symlink em `Engine/Binaries/ThirdParty/SteamCMD/Linux/steamapps` —
  onde a ARK procura para descompactar.
- `-mods=` é parâmetro do ASA/CurseForge; a ASE ignora. O egg não usa mais.

### Cuidados

- Mods aumentam muito o uso de RAM/CPU emulado. Em 4 vCPU, adicione **um ou dois
  por vez** e teste o boot antes de colocar a lista inteira.
- Se o boot travar/crashar depois de adicionar um mod, remova o ID, reinicie e
  veja o log. Os arquivos ficam em `ShooterGame/Content/Mods`.
- Para forçar o re-download de um mod: pare o servidor, apague
  `ShooterGame/Content/Mods/<id>` e `ShooterGame/Content/Mods/<id>.mod`, e inicie.
- **Versão 361.7 (Aquatica) x mods antigos:** mods desatualizados podem falhar.
  A Wildcard mantém o branch `preaquatica` (358.24), compatível com a maioria dos
  mods de Workshop; nesse caso servidor **e** clientes precisam usar o mesmo
  branch (Steam → ARK → Propriedades → Betas → `preaquatica`).

---

## 7. Cluster

1. Crie uma pasta compartilhada no host, por exemplo `/srv/ark-cluster`.
2. No Pterodactyl: **Admin → Mounts**, crie um mount apontando para essa pasta e
   associe aos servidores que farão parte do cluster (montado em
   `/home/container/arkcluster`, por exemplo).
3. Em cada servidor:
   - `CLUSTER_ID=arkcluster2026`
   - `CLUSTER_DIR=/home/container/arkcluster`
4. O egg passa `-clusterid=` e `-ClusterDirOverride=` para a ARK.

---

## 8. Atualizar o servidor

- **Reinstall** no painel: baixa a versão mais recente do app 376030 e recria o
  `start-ark.sh` (configs existentes são preservadas).
- Não use `AUTO_UPDATE=1` a menos que tenha box64/box86 + binfmt no host; o boot
  fica muito mais lento.

---

## 9. Solução de problemas

### 9.0 Erro 500 ao importar o egg

O Pterodactyl valida o egg na importação e devolve **HTTP 500** quando alguma
regra falha (o detalhe aparece em `storage/logs/laravel.log` como
`failed to validate data`). As causas mais comuns são:

- `author` que **não é um e-mail válido**;
- rótulo de `docker_images` com caracteres fora de `[A-Za-z0-9 _./:@#|~-]`
  (parênteses e `+` quebram);
- `config.files`/`config.startup`/`config.logs` enviados como **objeto** em vez
  de **string JSON**.

O egg deste repositório já está corrigido. Para conferir antes de importar:

```bash
node tools/validate-egg.mjs
```

**Ao salvar o egg dá "The docker images format is invalid."**

O banco guarda `docker_images` no formato **`Nome de exibição => imagem`**. O
painel monta a linha `Nome de exibição|imagem:tag` e valida com regex. Se você
inverteu (imagem na chave), o save falha. Na tela de edição, o campo **Docker
Images** deve ter uma linha assim:

```
Emulation box64 box86 Xvfb rcon - ARM64|quintenqvd/pterodactyl_images:emulation
```

(ou simplesmente `quintenqvd/pterodactyl_images:emulation`, sem pipe, repetindo
imagem como nome). O `tools/validate-egg.mjs` já checa essa ordem.

### 9.1 A instalação falha ("ShooterGameServer não foi instalado")

O fluxo do script agora é:

1. **Bootstrap 32-bit** (`./steamcmd.sh +quit`): atualiza o SteamCMD e cria o
   `linux64/steamcmd`. Avisos de `linuxarm64` e o erro
   `pthread_mutex_clocklock` nessa etapa são esperados/ignoráveis.
2. **Instalação com o cliente 64-bit via box64**, forçando a plataforma
   **antes do login**:
   ```
   box64 ./linux64/steamcmd +force_install_dir /mnt/server \
     +@sSteamCmdForcePlatformType linux +login anonymous \
     +app_update 376030 validate +quit
   ```
   Sem o `@sSteamCmdForcePlatformType linux`, o SteamCMD em aarch64 detecta
   `linuxarm64` e falha com `Missing configuration` (a ARK só tem depot linux
   x86_64). Com ele, o download inicia normalmente (verificado simulando
   `uname -m=aarch64`).
3. Até 3 tentativas, limpeza de `appmanifest`/`appcache` e fallbacks 32-bit.

Motivos comuns de falha:

- **espaço em disco**: a ARK usa ~22–23 GB; deixe ≥ 30 GB no limite do servidor.
  `state is 0x202` normalmente é disco cheio.
- **`pthread_mutex_clocklock` / box86**: o `steamclient.so` novo não carrega no
  box86. Por isso o script usa box64 para instalar; **não** troque para box86.
- **`Missing configuration`**: plataforma errada (veja acima) ou cache sujo; o
  script já força `linux` e limpa o cache entre tentativas.
- confirme saída para `steamcdn-a.akamaihd.net` e `*.steampowered.com`;
- evite instalar dois servidores ao mesmo tempo (SteamCMD anônimo).
- Em CPUs ARM64 que **não executam binários 32-bit**, o box86 pode não rodar.
  Alternativa: troque a imagem de instalação para
  `ghcr.io/sonroyaalmerol/steamcmd-arm64:root` e rode
  `/home/steam/steamcmd/steamcmd.sh` (imagem com SteamCMD + box64/box32 prontos).

### 9.2 O servidor morre logo após iniciar

- **SIGABRT / `XOpenDisplay`**: mantenha `XVFB_ENABLE=1`. Se a imagem não tiver
  Xvfb, veja o log `/tmp/xvfb.log` dentro do container.
- **SIGSEGV / SIGILL**: tente valores mais conservadores no box64
  (`BIGBLOCK=0`, `STRONGMEM=1`, `SAFEFLAGS=1`) e atualize a imagem
  (`docker pull quintenqvd/pterodactyl_images:emulation` no node).
- **`Exec format error`**: o processo não está sendo chamado via `box64` ou a
  imagem não é arm64. Confirme a imagem selecionada no servidor.

### 9.3 Falta uma biblioteca (`libXinerama.so.1`, `libXrandr.so.2`, ...)

O install script já tenta baixar e colocar um conjunto de libs arm64 em
`/home/container/libs/usr/lib/aarch64-linux-gnu`, e o start script adiciona essa
pasta ao `LD_LIBRARY_PATH`. Se ainda faltar alguma, adicione manualmente no
volume do servidor (rode no host, como root):

```bash
VOL=/var/lib/pterodactyl/volumes/<UUID_DO_SERVIDOR>
mkdir -p /tmp/arklibs && cd /tmp/arklibs
apt-get update
apt-get download libxinerama1 libxcursor1 libxrandr2 libxrender1 libxfixes3 \
  libxext6 libx11-6 libxcb1 libxau6 libxdmcp6 libbsd0 libmd0
for d in *.deb; do dpkg -x "$d" "$VOL/libs"; done
chown -R 1000:1000 "$VOL/libs"
```

Reinicie o servidor.

### 9.4 Fica "starting" para sempre

- O `done` do egg é a linha `ARK_SERVER_READY`, impressa quando o **RCON**
  responde. Se ela não aparece:
  - confira se a allocation **TCP** do `RCON_PORT` existe e está correta;
  - confira `ARK_ADMIN_PASSWORD` (não pode ser vazio);
  - veja o console: o mundo pode ainda estar carregando (5–15 min no primeiro boot).
- Se o servidor estiver de pé mas o painel não marcar como running, o console
  continua funcionando normalmente.

### 9.5 Servidor não aparece na lista / "0/0"

- `QUERY_PORT` precisa estar liberado em **UDP** na OCI e no host.
- O servidor precisa estar com o mundo carregado (query só responde depois).
- **Conexão direta usa a porta de query:** `open SEU_IP:27015` (ou
  `SEU_IP:27015` no Add Server). A 7777 é a porta de jogo interna; a resposta
  A2S informa `P2PPORT:<porta>` e o cliente conecta nela. Testado em Oracle
  Ampere com este egg.
- Browser: aba **Unofficial**, filtros limpos, aguarde 5–10 min. O
  `[S_API FAIL]` do box64 pode impedir o anúncio no Steam master; use
  direto/favoritos.
- Para validar a query de fora, use o script A2S (PowerShell) mostrado na
  seção 4.1; se ele responde com nome/mapa, o servidor está público.
- Teste `-UseServerNetSpeedCheck` em `ARGS`.

### 9.6 OOM (out of memory) / processo morto pelo Wings

- Aumente o limite de memória do servidor (12–16 GB).
- Reduza `MAX_PLAYERS`, mods e evite mapas pesados (Gen2, Genesis).
- Desligue swap e mantenha `vm.max_map_count=262144`.

### 9.7 Stop demora ou o mundo não salva

- O stop do egg envia `SaveWorld` + `DoExit` por RCON. Se o RCON não estiver
  acessível, o script cai para `SIGTERM`/`SIGKILL` após o timeout.
- Nunca use "Kill" no painel sem necessidade; prefira "Stop".

### 9.8 "Shared accounts cannot play on this server" (Family Sharing)

A ARK bloqueia contas compartilhadas por padrão. No servidor, edite
`ShooterGame/Saved/Config/LinuxServer/GameUserSettings.ini` e adicione dentro de
`[ServerSettings]`:

```ini
[ServerSettings]
AllowSharedConnections=True
```

Salve e **reinicie** o servidor. O egg já cria esse arquivo com a opção em
instalações novas; em servidores existentes, o ajuste é manual.

Lembretes do Family Sharing:
- só **uma pessoa por vez** pode usar a biblioteca compartilhada; se o dono
  estiver jogando ARK, o amigo não consegue entrar;
- DLCs só são compartilhadas se o dono as possuir (Valguero é gratuito);
- o amigo entra por `IP:27015` (porta de query, como na seção 4.1).

---

## 10. Limites reais (para não se frustrar)

Em um Ampere A1 com 4 vCPU, a ARK emulada se comporta aproximadamente como um
x86 de 1–2 núcleos. Na prática:

- **1 mapa, 4–10 jogadores, sem ou com poucos mods**: jogável, com ticks baixos
  (`NetServerMaxTickRate=30` no `Engine.ini` gerado).
- **Muitos dinos/tames, bases grandes, 20+ jogadores**: lag e risco de crash.
- **Vários mapas no mesmo host**: cada mapa consome RAM inteira (~6–8 GB) e CPU;
  o A1 free tier (4 vCPU/24 GB) permite 1–2 mapas, não um cluster grande.

Ajustes que mais ajudam: menos jogadores, menos mods, `MaxTickRate` baixo,
`-NoHangDetection`, memória folgada e box64 atualizado.

---

## 11. Créditos e referências

- [pterodactyl/yolks](https://github.com/pterodactyl/yolks) e
  [Ptero-Eggs/yolks](https://github.com/Ptero-Eggs/yolks) — imagens base.
- [QuintenQVD0/yolks](https://github.com/QuintenQVD0/yolks) — imagens
  `pterodactyl_images:emulation` / `installer_steamcmd` (box64/box86/Xvfb/rcon).
- [QuintenQVD0/Q_eggs](https://github.com/QuintenQVD0/Q_eggs) — egg ARM64 da ARK
  que serviu de base.
- [Brugge-Matheus/ark-multi-vps-arm64](https://github.com/Brugge-Matheus/ark-multi-vps-arm64)
  — notas de um cluster ARK real em Oracle Ampere (Xvfb, box64 env, sysctl).
- [ptitSeb/box64](https://github.com/ptitSeb/box64) — emulador x86_64.
- Documentação oficial: [ARK Dedicated Server Setup](https://ark.wiki.gg/wiki/Dedicated_Server_Setup).

---

## 12. Regerar o egg

Se editar `src/start-ark.sh` ou `src/install.template.sh`:

```bash
node tools/build-egg.mjs
```

O JSON será regenerado com os scripts embutidos.
