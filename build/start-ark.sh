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
    # ASE atual baixa mods pela CurseForge; -mods= acelera/garante o download
    EXTRA_ARGS+=("-mods=${GAME_MOD_IDS}")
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
