#!/bin/bash
# =============================================================================
# ARK: Survival Evolved - ARM64 installer
# Container: quintenqvd/pterodactyl_images:installer_steamcmd
# Destino:   /mnt/server
# =============================================================================

set -o pipefail

cd /mnt/server || exit 1

STEAM_USER="${STEAM_USER:-anonymous}"
if [ "${STEAM_USER}" = "anonymous" ]; then
    STEAM_PASS=""
    STEAM_AUTH=""
fi
APPID="${SRCDS_APPID:-376030}"

# Garante o dono correto mesmo se a instalacao falhar no meio.
finalize() {
    chown -R 1000:1000 /mnt/server 2>/dev/null || true
}
trap finalize EXIT

# -----------------------------------------------------------------------------
# 1) Start script e configuracoes primeiro
#    Assim o servidor ja pode ser iniciado (e mostrar erros no console) mesmo
#    que o download da Steam falhe.
# -----------------------------------------------------------------------------
echo "==> Escrevendo script de inicializacao..."
cat > /mnt/server/start-ark.sh <<'ARK_START_EOF'
#!/bin/bash
# =============================================================================
# ARK: Survival Evolved - ARM64 (aarch64) startup wrapper
#
# Este arquivo e gerado pelo script de instalacao do Egg em
# /home/container/start-ark.sh. Reinstalar o servidor sobrescreve este arquivo.
#
# O binario ShooterGameServer da ARK e x86_64; aqui ele roda emulado com box64.
# =============================================================================

cd /home/container || exit 1

# A ARK abre muitos arquivos (assets, mods, saves)
ulimit -n 65535 2>/dev/null || true

# --- Bibliotecas arm64 extras (opcional, ver solucao de problemas no README) --
if [ -d /home/container/libs/usr/lib/aarch64-linux-gnu ]; then
    export LD_LIBRARY_PATH="/home/container/libs/usr/lib/aarch64-linux-gnu:${LD_LIBRARY_PATH}"
fi

# --- Ajustes do box64 (dynarec) ----------------------------------------------
export BOX64_LOG="${BOX64_LOG:-0}"
export BOX64_NOBANNER="${BOX64_NOBANNER:-1}"

# Variaveis extras no formato "CHAVE=valor CHAVE2=valor2"
for _kv in ${BOX64_EXTRA_ENV:-}; do
    export "${_kv}" 2>/dev/null || true
done

# --- Display virtual ---------------------------------------------------------
# A ARK aborta (SIGABRT) quando XOpenDisplay() retorna NULL em container
# headless. O Xvfb ja vem na imagem de emulacao.
if [ "${XVFB_ENABLE:-1}" = "1" ]; then
    if command -v Xvfb >/dev/null 2>&1; then
        Xvfb :99 -screen 0 1024x768x24 -nolisten tcp -noreset >/tmp/xvfb.log 2>&1 &
        export DISPLAY=:99
        sleep 2
    else
        echo "[aviso] Xvfb nao encontrado na imagem; iniciando sem DISPLAY."
    fi
fi

cd /home/container/ShooterGame/Binaries/Linux || exit 1

# --- Mods do Workshop (Steam) ------------------------------------------------
# Com -automanagedmods a ARK chama Engine/Binaries/ThirdParty/SteamCMD/Linux/
# steamcmd.sh para baixar/atualizar os mods. Esse SteamCMD empacotado e x86 e
# quebra no ARM64 (o box86 nao carrega o steamclient.so novo). Trocamos o
# script por um wrapper que chama o SteamCMD 64-bit (box64) que instalamos em
# /home/container/steamcmd. Os downloads caem em ~/Steam/steamapps, que ja esta
# ligado por symlink em Engine/Binaries/ThirdParty/SteamCMD/Linux/steamapps.
ARK_STEAMCMD_DIR="/home/container/Engine/Binaries/ThirdParty/SteamCMD/Linux"
if [ -x /home/container/steamcmd/linux64/steamcmd ] && [ -d "${ARK_STEAMCMD_DIR}" ]; then
    cat > "${ARK_STEAMCMD_DIR}/steamcmd.sh" <<'EOF_ARK_STEAMCMD'
#!/bin/bash
exec box64 /home/container/steamcmd/linux64/steamcmd +@sSteamCmdForcePlatformType linux "$@"
EOF_ARK_STEAMCMD
    chmod +x "${ARK_STEAMCMD_DIR}/steamcmd.sh"
    ln -sfn ../../../../../Steam/steamapps "${ARK_STEAMCMD_DIR}/steamapps"
fi

# --- Monta a URL de inicializacao da ARK -------------------------------------
SERVER_URL="${SERVER_MAP}?listen?SessionName=${SESSION_NAME}"
if [ -n "${ARK_PASSWORD}" ]; then
    SERVER_URL="${SERVER_URL}?ServerPassword=${ARK_PASSWORD}"
fi
SERVER_URL="${SERVER_URL}?ServerAdminPassword=${ARK_ADMIN_PASSWORD}"
SERVER_URL="${SERVER_URL}?Port=${SERVER_PORT}"
SERVER_URL="${SERVER_URL}?QueryPort=${QUERY_PORT}"
SERVER_URL="${SERVER_URL}?RCONPort=${RCON_PORT}"
SERVER_URL="${SERVER_URL}?RCONEnabled=True"
SERVER_URL="${SERVER_URL}?MaxPlayers=${MAX_PLAYERS}"
if [ -n "${GAME_MOD_IDS}" ]; then
    SERVER_URL="${SERVER_URL}?GameModIds=${GAME_MOD_IDS}"
fi

EXTRA_ARGS=()
if [ "${BATTLE_EYE}" != "1" ]; then
    EXTRA_ARGS+=("-NoBattlEye")
fi
if [ -n "${CLUSTER_ID}" ]; then
    EXTRA_ARGS+=("-clusterid=${CLUSTER_ID}")
fi
if [ -n "${CLUSTER_DIR}" ]; then
    EXTRA_ARGS+=("-ClusterDirOverride=${CLUSTER_DIR}")
fi
if [ -n "${GAME_MOD_IDS}" ]; then
    # ASE (Steam Workshop): -automanagedmods baixa/instala/atualiza os mods
    # listados em ?GameModIds= antes de subir o servidor. O wrapper de
    # steamcmd.sh acima faz o download via SteamCMD 64-bit + box64.
    EXTRA_ARGS+=("-automanagedmods")
fi

echo "=============================================================="
echo " ARK: Survival Evolved | ARM64 + box64"
echo " Mapa: ${SERVER_MAP} | Jogadores: ${MAX_PLAYERS}"
echo " ${SERVER_URL}"
echo "=============================================================="

if ! command -v box64 >/dev/null 2>&1; then
    echo "ERRO: box64 nao encontrado. Use a imagem quintenqvd/pterodactyl_images:emulation."
    exit 1
fi

box64 ./ShooterGameServer "${SERVER_URL}" -server -log "${EXTRA_ARGS[@]}" ${ARGS} &
ARK_PID=$!

# --- Sinaliza ao Pterodactyl quando o RCON estiver respondendo ----------------
(
    for _i in $(seq 1 240); do
        if rcon -a "127.0.0.1:${RCON_PORT}" -p "${ARK_ADMIN_PASSWORD}" "ListPlayers" >/dev/null 2>&1; then
            echo "ARK_SERVER_READY"
            exit 0
        fi
        sleep 5
    done
) &
READY_PID=$!

# --- Desligamento gracioso (SaveWorld + DoExit) ------------------------------
stop_server() {
    echo ""
    echo "==> Parando ARK: salvando mundo..."
    rcon -a "127.0.0.1:${RCON_PORT}" -p "${ARK_ADMIN_PASSWORD}" "SaveWorld" >/dev/null 2>&1 || true
    sleep 3
    rcon -a "127.0.0.1:${RCON_PORT}" -p "${ARK_ADMIN_PASSWORD}" "DoExit" >/dev/null 2>&1 || true
    for _i in $(seq 1 30); do
        kill -0 "${ARK_PID}" 2>/dev/null || break
        sleep 1
    done
    kill -TERM "${ARK_PID}" 2>/dev/null || true
    sleep 3
    kill -KILL "${ARK_PID}" 2>/dev/null || true
    kill "${READY_PID}" 2>/dev/null || true
    exit 0
}
trap stop_server INT TERM

wait "${ARK_PID}"
ARK_START_EOF
chmod +x /mnt/server/start-ark.sh

echo "==> Criando configuracoes padrao..."
CONFIG_DIR="/mnt/server/ShooterGame/Saved/Config/LinuxServer"
mkdir -p "${CONFIG_DIR}" /mnt/server/ShooterGame/Saved/SavedArks /mnt/server/ShooterGame/Content/Mods

if [ ! -f "${CONFIG_DIR}/GameUserSettings.ini" ]; then
cat > "${CONFIG_DIR}/GameUserSettings.ini" <<'EOF'
[ServerSettings]
RCONEnabled=True
AllowSharedConnections=True
EOF
fi

if [ ! -f "${CONFIG_DIR}/Game.ini" ]; then
cat > "${CONFIG_DIR}/Game.ini" <<'EOF'
[/script/shootergame.shootergamemode]
EOF
fi

if [ ! -f "${CONFIG_DIR}/Engine.ini" ]; then
cat > "${CONFIG_DIR}/Engine.ini" <<'EOF'
[/script/onlinesubsystemutils.ipnetdriver]
NetServerMaxTickRate=30
MaxNetTickRate=120
MaxInternetClientRate=104857600
MinInternetClientRate=4096
EOF
fi

# -----------------------------------------------------------------------------
# 2) SteamCMD
# -----------------------------------------------------------------------------
echo "==> Baixando SteamCMD..."
mkdir -p /mnt/server/steamcmd /mnt/server/steamapps
curl -fsSL -o /tmp/steamcmd.tar.gz "https://steamcdn-a.akamaihd.net/client/installer/steamcmd_linux.tar.gz"
tar -xzf /tmp/steamcmd.tar.gz -C /mnt/server/steamcmd
mkdir -p /mnt/server/Engine/Binaries/ThirdParty/SteamCMD/Linux
tar -xzf /tmp/steamcmd.tar.gz -C /mnt/server/Engine/Binaries/ThirdParty/SteamCMD/Linux

# Wrapper ARM64 do SteamCMD que a ARK usa para baixar mods (-automanagedmods).
# O binario x86 do bundle nao roda bem no ARM64; o wrapper usa o SteamCMD
# 64-bit instalado em /home/container/steamcmd via box64.
ARK_STEAMCMD_DIR="/mnt/server/Engine/Binaries/ThirdParty/SteamCMD/Linux"
cat > "${ARK_STEAMCMD_DIR}/steamcmd.sh" <<'EOF_ARK_STEAMCMD'
#!/bin/bash
exec box64 /home/container/steamcmd/linux64/steamcmd +@sSteamCmdForcePlatformType linux "$@"
EOF_ARK_STEAMCMD
chmod +x "${ARK_STEAMCMD_DIR}/steamcmd.sh"

export HOME=/mnt/server
cd /mnt/server/steamcmd || exit 1

# Bug do SteamCMD no aarch64: o launcher atualizado procura
# linuxarm64/steamcmd, mas o bootstrap so distribui linux32 (x86). Espelhamos
# linux32 -> linuxarm64 para o box86/binfmt executar o binario x86.
mirror_arm64() {
    [ -d /mnt/server/steamcmd/linux32 ] || return 0
    mkdir -p /mnt/server/steamcmd/linuxarm64
    for f in /mnt/server/steamcmd/linux32/*; do
        [ -e "$f" ] || continue
        ln -sfn "../linux32/$(basename "$f")" "/mnt/server/steamcmd/linuxarm64/$(basename "$f")"
    done
}

# Instalacao valida = binario presente + appmanifest com StateFlags "4"
# (fully installed). Evita considerar pronto um download interrompido.
install_ok() {
    [ -x /mnt/server/ShooterGame/Binaries/Linux/ShooterGameServer ] || return 1
    ACF="/mnt/server/steamapps/appmanifest_${APPID}.acf"
    [ -f "${ACF}" ] || return 1
    STATE=$(grep -o '"StateFlags"[[:space:]]*"[0-9]*"' "${ACF}" | head -n1 | grep -o '[0-9]*')
    [ "${STATE}" = "4" ]
}

# Em aarch64 o SteamCMD detecta a plataforma como "linuxarm64" e a ARK nao tem
# depot arm64 -> "Missing configuration". Forcar "linux" ANTES do login resolve.
# (O cliente 64-bit roda via box64; o 32-bit via box86 quebra no steamclient.so
# novo por falta do simbolo pthread_mutex_clocklock.)
STEAM_CMD="+force_install_dir /mnt/server +@sSteamCmdForcePlatformType linux +login ${STEAM_USER} ${STEAM_PASS} ${STEAM_AUTH} +app_update ${APPID} validate +quit"

echo "==> Atualizando o SteamCMD (bootstrap 32-bit; avisos aqui sao esperados)..."
./steamcmd.sh +quit || true
mirror_arm64

if [ ! -x /mnt/server/steamcmd/linux64/steamcmd ]; then
    echo "==> linux64/steamcmd nao apareceu; repetindo o bootstrap..."
    ./steamcmd.sh +quit || true
    mirror_arm64
fi

echo "==> Instalando ARK (app ${APPID}) com SteamCMD 64-bit via box64..."
echo "    ~23 GB, isso pode demorar bastante."
box64 ./linux64/steamcmd ${STEAM_CMD} || true

if ! install_ok; then
    echo "==> Segunda tentativa com SteamCMD 64-bit..."
    box64 ./linux64/steamcmd ${STEAM_CMD} || true
fi

if ! install_ok; then
    echo "==> Limpando cache parcial do app e tentando de novo..."
    rm -f "/mnt/server/steamapps/appmanifest_${APPID}.acf"
    rm -rf /mnt/server/Steam/appcache
    box64 ./linux64/steamcmd ${STEAM_CMD} || true
fi

if ! install_ok; then
    echo "==> Fallback: steamcmd.sh (32-bit/box86)..."
    mirror_arm64
    ./steamcmd.sh ${STEAM_CMD} || true
fi

if ! install_ok; then
    echo "==> Fallback: box86 explicito (32-bit)..."
    mirror_arm64
    box86 ./linux32/steamcmd ${STEAM_CMD} || true
fi

if ! install_ok; then
    echo "=============================================================="
    echo " ERRO: ShooterGameServer nao foi instalado por completo."
    echo " Confira:"
    echo "  - espaco em disco do servidor (>= 30 GB)"
    echo "  - saida para steamcdn-a.akamaihd.net / *.steampowered.com"
    echo "  - log acima: 'Missing configuration' = plataforma/app errados;"
    echo "    'state is 0x202' normalmente = falta de espaco em disco."
    echo " Depois use Reinstall novamente. Detalhes no README (9.1)."
    echo "=============================================================="
    exit 1
fi

echo "==> Copiando steamclient.so..."
mkdir -p /mnt/server/.steam/sdk32 /mnt/server/.steam/sdk64
[ -f linux32/steamclient.so ] && cp -f linux32/steamclient.so /mnt/server/.steam/sdk32/steamclient.so
[ -f linux64/steamclient.so ] && cp -f linux64/steamclient.so /mnt/server/.steam/sdk64/steamclient.so

echo "==> Ajustando estrutura de mods..."
cd /mnt/server/Engine/Binaries/ThirdParty/SteamCMD/Linux || exit 1
ln -sfn ../../../../../Steam/steamapps steamapps

# Bibliotecas arm64 que a ARK costuma pedir via box64 (libXinerama, libXrandr...).
# Sao pequenas e ficam no volume; o start-ark.sh adiciona ao LD_LIBRARY_PATH.
echo "==> Vendorizando bibliotecas arm64 extras (best effort)..."
mkdir -p /mnt/server/libs
cd /tmp || exit 1
apt-get update -qq >/dev/null 2>&1 || true
apt-get download libxinerama1 libxcursor1 libxrandr2 libxrender1 libxfixes3 \
    libxext6 libx11-6 libxcb1 libxau6 libxdmcp6 libbsd0 libmd0 libxi6 \
    libxcomposite1 libxdamage1 libsm6 libice6 >/dev/null 2>&1 || true
for d in *.deb; do
    [ -f "$d" ] || continue
    dpkg -x "$d" /mnt/server/libs || true
    rm -f "$d"
done
cd /mnt/server || exit 1

trap - EXIT
finalize
echo "==> Instalacao concluida com sucesso."
