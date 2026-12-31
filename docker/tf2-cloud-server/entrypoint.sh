#!/bin/bash
set -e

# 1. Setup SSH for remote file management (config push, log/demo extraction)
mkdir -p ~/.ssh && chmod 700 ~/.ssh
if [ -n "$SSH_AUTHORIZED_KEYS" ]; then
    echo "$SSH_AUTHORIZED_KEYS" > ~/.ssh/authorized_keys
    chmod 600 ~/.ssh/authorized_keys
fi
SSH_PORT="${SSH_PORT:-22}"
SSHD_DIR="$HOME/.sshd"
mkdir -p "$SSHD_DIR" && chmod 700 "$SSHD_DIR"
[ -f "$SSHD_DIR/host_key" ] || ssh-keygen -q -t rsa -b 4096 -N "" -f "$SSHD_DIR/host_key"
SSH_HOST_KEY="$(cut -d' ' -f1,2 "$SSHD_DIR/host_key.pub")"
cat > "$SSHD_DIR/sshd_config" <<SSHDCFG
Port $SSH_PORT
HostKey $SSHD_DIR/host_key
PidFile $SSHD_DIR/sshd.pid
AuthorizedKeysFile .ssh/authorized_keys
PasswordAuthentication no
KbdInteractiveAuthentication no
UsePAM no
Subsystem sftp internal-sftp
SSHDCFG
# sshd runs as tf2: the container has no root and no capabilities.
/usr/sbin/sshd -f "$SSHD_DIR/sshd_config"

# Supervise sshd: restart it if it dies (check every 30s)
(
    while true; do
        sleep 30
        if ! ss -tln | grep -q ":${SSH_PORT}[[:space:]]"; then
            echo "sshd on port $SSH_PORT is down, restarting..."
            /usr/sbin/sshd -f "$SSHD_DIR/sshd_config"
        fi
    done
) &

# 2. Check if TF2 needs updating
if [ -n "$EXPECTED_TF2_VERSION" ]; then
    STEAM_INF="$HOME/hlserver/tf2/tf/steam.inf"
    if [ -f "$STEAM_INF" ]; then
        INSTALLED_VERSION=$(grep -oP 'PatchVersion=\K[0-9.]+' "$STEAM_INF" | tr -d '.')
    fi
    if [ "$INSTALLED_VERSION" != "$EXPECTED_TF2_VERSION" ]; then
        echo "TF2 outdated (installed: ${INSTALLED_VERSION:-unknown}, expected: $EXPECTED_TF2_VERSION), updating..."
        /usr/games/steamcmd +force_install_dir /home/tf2/hlserver/tf2 +login anonymous +app_update 232250 +quit || \
        /usr/games/steamcmd +force_install_dir /home/tf2/hlserver/tf2 +login anonymous +app_update 232250 +quit
        echo "TF2 update complete"
    else
        echo "TF2 is up to date (version: $INSTALLED_VERSION)"
    fi
fi

# 3. Remove plugins that conflict with serveme's config management
rm -f "$HOME/hlserver/tf2/tf/addons/sourcemod/plugins/autoexec.smx"

# 3a. Honour the reservation's "enable plugins" and "enable demos.tf" settings.
# SourceMod and the demos.tf uploader are baked into the image, so they have to
# be removed before srcds starts when the reservation doesn't want them.
if [ "$ENABLE_PLUGINS" = "0" ]; then
    echo "Plugins disabled for this reservation, unloading SourceMod"
    rm -f "$HOME/hlserver/tf2/tf/addons/metamod/sourcemod.vdf"
fi
if [ "$ENABLE_DEMOS_TF" = "0" ]; then
    echo "demos.tf disabled for this reservation, removing the uploader plugin"
    rm -f "$HOME/hlserver/tf2/tf/addons/sourcemod/plugins/demostf.smx"
fi

# 3b. Write discord.cfg for STAC → Discord webhook, if configured
if [ -n "$DISCORD_STAC_WEBHOOK_URL" ]; then
    DISCORD_CFG="$HOME/hlserver/tf2/tf/addons/sourcemod/configs/discord.cfg"
    printf '"Discord"\n{\n\t"stac"\n\t{\n\t\t"url"\t"%s"\n\t}\n}\n' \
        "$DISCORD_STAC_WEBHOOK_URL" > "$DISCORD_CFG"
    echo "Wrote discord.cfg for STAC webhook"
fi

# 4. Write server.cfg with rcon password and reservation.cfg exec
cat > "$HOME/hlserver/tf2/tf/cfg/server.cfg" <<SERVERCFG
hostname "serveme cloud server"
sv_downloadurl "https://fastdl.serveme.tf"
rcon_password "${RCON_PASSWORD:-changeme}"
log on
tv_autorecord 1
sv_rcon_minfailuretime 1
sv_rcon_minfailures 20
sv_rcon_maxfailures 20
sv_rcon_banpenalty 1
exec aliases.cfg
exec ctf_turbine.cfg
exec reservation.cfg
SERVERCFG

# 5. Start TF2 without a map, step 10 loads it once the configs are there
# Disable set -e: from here on we need signal traps to work reliably
set +e
PORT="${PORT:-27015}"
cd "$HOME/hlserver"
TV_PORT="${TV_PORT:-$((PORT + 5))}"
CLIENT_PORT="${CLIENT_PORT:-40001}"
STEAM_PORT="${STEAM_PORT:-30001}"
FAKEIP_FLAG="${ENABLE_FAKEIP:+-enablefakeip}"
RCON_PASSWORD="${RCON_PASSWORD:-changeme}"

# srcds_run splits arguments on spaces and reuses them after a crash
BOOT_CFG="$HOME/hlserver/tf2/tf/cfg/serveme_boot.cfg"
printf 'rcon_password "%s"\n' "$RCON_PASSWORD" > "$BOOT_CFG"

rcon() {
    timeout "$1" "$HOME/hlserver/rcon" -H 127.0.0.1 -p "$PORT" -P "$RCON_PASSWORD" "$2"
}

# reservation.cfg replaces a warm pool container's password
reservation_rcon_password() {
    sed -n 's/^rcon_password "\(.*\)"$/\1/p' "$HOME/hlserver/tf2/tf/cfg/reservation.cfg" 2>/dev/null | tail -1
}

# Graceful shutdown: flush logs, stop STV, then exit.
# The container runtime will clean up child processes after we exit.
graceful_shutdown() {
    echo "Received shutdown signal, stopping STV recording..."
    if [ -x "$HOME/hlserver/rcon" ]; then
        CFG_PASSWORD="$(reservation_rcon_password)"
        RCON_PASSWORD="${CFG_PASSWORD:-$RCON_PASSWORD}"
        rcon 5 tv_stoprecord 2>/dev/null || true
        rcon 5 "sv_logflush 1" 2>/dev/null || true
        sleep 2
    fi
    echo "Shutdown complete, exiting."
    exit 0
}
trap graceful_shutdown TERM INT

# shellcheck disable=SC2086 # an empty flag must not become an argument
tf2/srcds_run -game tf -ip 0.0.0.0 -port "$PORT" $FAKEIP_FLAG \
    +clientport "$CLIENT_PORT" -steamport "$STEAM_PORT" \
    +exec serveme_boot.cfg +tv_port "$TV_PORT" +tv_maxclients 32 +tv_enable 1 \
    "$@" &
SRCDS_PID=$!

# 6. Phone home: SSH is ready, serveme can push config files
if [ -n "$CALLBACK_URL" ]; then
    echo "SSH ready, phoning home..."
    for attempt in 1 2 3; do
        if curl -sf --connect-timeout 5 --max-time 10 -X POST "$CALLBACK_URL" \
            -H "X-Callback-Token: ${CALLBACK_TOKEN}" \
            -H "Content-Type: application/json" \
            -d "{\"status\":\"ssh_ready\",\"ssh_host_key\":\"$SSH_HOST_KEY\"}"; then
            echo "SSH ready callback successful"
            break
        else
            echo "SSH ready callback attempt $attempt failed, retrying in 5s..."
            sleep 5
        fi
    done
fi

# 7. Refresh map list from serveme API (fall back to baked-in list)
MAPLIST_PATH="$HOME/hlserver/tf2/tf/cfg/maplist_full.txt"
MAPLIST_URL="${MAPLIST_URL:-https://direct.serveme.tf/api/maps.txt}"
echo "Refreshing map list from $MAPLIST_URL..."
if curl -sf --connect-timeout 5 --max-time 15 "$MAPLIST_URL" -o "${MAPLIST_PATH}.tmp" && [ -s "${MAPLIST_PATH}.tmp" ]; then
    mv "${MAPLIST_PATH}.tmp" "$MAPLIST_PATH"
    echo "Map list updated: $(wc -l < "$MAPLIST_PATH") maps"
else
    rm -f "${MAPLIST_PATH}.tmp"
    echo "Could not refresh map list, keeping baked-in version"
fi

# 8. Wait for reservation.cfg to be pushed by serveme (max 5 minutes)
RESERVATION_CFG="$HOME/hlserver/tf2/tf/cfg/reservation.cfg"
echo "Waiting for reservation.cfg..."
for _ in $(seq 1 3000); do
    if [ -f "$RESERVATION_CFG" ]; then
        echo "reservation.cfg found"
        break
    fi
    sleep 0.1
done
if [ ! -f "$RESERVATION_CFG" ]; then
    echo "Warning: reservation.cfg not found after 5 minutes, starting anyway"
fi

# 9. Read the first map and download it if missing
FIRST_MAP_FILE="$HOME/hlserver/tf2/tf/cfg/first_map.txt"
if [ -f "$FIRST_MAP_FILE" ]; then
    FIRST_MAP="$(cat "$FIRST_MAP_FILE")"
    echo "Using first map from file: $FIRST_MAP"
fi
FIRST_MAP="${FIRST_MAP:-ctf_turbine}"
MAP_PATH="$HOME/hlserver/tf2/tf/maps/${FIRST_MAP}.bsp"
if [ ! -f "$MAP_PATH" ]; then
    echo "Downloading map: $FIRST_MAP"
    wget -nv "https://fastdl.serveme.tf/maps/${FIRST_MAP}.bsp" -O "$MAP_PATH" || \
    wget -nv "http://fakkelbrigade.eu/maps/${FIRST_MAP}.bsp" -O "$MAP_PATH" || \
    echo "Warning: Could not download $FIRST_MAP"
fi

# 10. Load the first map as soon as TF2 answers rcon
echo "Waiting for TF2 to start on port $PORT..."
MAP_STARTED=""
MAP_DEADLINE=$((SECONDS + 300))
while [ "$SECONDS" -lt "$MAP_DEADLINE" ]; do
    if ss -tln | grep -q ":${PORT}[[:space:]]" && rcon 120 "map $FIRST_MAP" >/dev/null 2>&1; then
        echo "TF2 is up, loaded $FIRST_MAP"
        echo "map $FIRST_MAP" >> "$BOOT_CFG"
        MAP_STARTED=1
        break
    fi
    kill -0 "$SRCDS_PID" 2>/dev/null || break
    sleep 0.1
done

# 11. Phone home: TF2 has loaded the map
if [ -n "$CALLBACK_URL" ] && [ -n "$MAP_STARTED" ]; then
    for attempt in 1 2 3; do
        if curl -sf --connect-timeout 5 --max-time 10 -X POST "$CALLBACK_URL" \
            -H "X-Callback-Token: ${CALLBACK_TOKEN}" \
            -H "Content-Type: application/json" \
            -d "{\"status\":\"tf2_ready\",\"port\":\"$PORT\"}"; then
            echo "TF2 ready callback successful"
            break
        else
            echo "TF2 ready callback attempt $attempt failed, retrying in 5s..."
            sleep 5
        fi
    done
fi

# 12. Wait on srcds process
wait $SRCDS_PID
