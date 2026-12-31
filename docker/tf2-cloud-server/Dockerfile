# Layered Docker image for TF2 cloud servers
# Inspired by melkortf/tf2-servers architecture:
#   tf2-base → tf2-sourcemod → tf2-plugins → tf2-configs → final
#
# Each stage can be built independently with --target for debugging:
#   docker build --target tf2-base -t serveme/tf2-base .
#   docker build --target tf2-sourcemod -t serveme/tf2-sourcemod .
#
# BuildKit caches each stage independently, so plugin updates don't
# rebuild the TF2 base, and config changes don't rebuild plugins.

# ============================================================
# Stage: rcon-build (compile rcon CLI tool)
# ============================================================
FROM ubuntu:26.04 AS rcon-build
RUN apt-get update && apt-get install -y build-essential git cmake libglib2.0-dev \
    && git clone https://github.com/n0la/rcon.git /tmp/rcon \
    && cd /tmp/rcon && sed -i '/ADD_SUBDIRECTORY(tests)/d' CMakeLists.txt && cmake -DCMAKE_POLICY_VERSION_MINIMUM=3.5 . && make \
    && apt-get clean && rm -rf /var/lib/apt/lists/*

# ============================================================
# Stage: tf2-base (Ubuntu + SteamCMD + TF2 dedicated server)
# ============================================================
FROM ubuntu:26.04 AS tf2-base

RUN echo steam steam/question select "I AGREE" | debconf-set-selections \
    && echo steam steam/license note '' | debconf-set-selections \
    && apt-get -y update \
    && apt-get -y install software-properties-common \
    && add-apt-repository --no-update multiverse \
    && dpkg --add-architecture i386 \
    && apt-get update && DEBIAN_FRONTEND=noninteractive apt-get -y install \
        libstdc++6 libcurl3-gnutls wget libncurses6 bzip2 unzip vim nano \
        lib32gcc-s1 lib32stdc++6 steamcmd \
        ca-certificates lib32z1 libncurses6:i386 libbz2-1.0:i386 \
        libtinfo6:i386 libcurl3-gnutls:i386 \
        openssh-server iptables curl sudo iproute2 locales \
    && locale-gen en_US.UTF-8 \
    && apt-get clean && rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/* \
    # No account on a docker host may have this UID
    && groupadd -g 52000 tf2 \
    && useradd -l -m -u 52000 -g tf2 tf2 \
    && su tf2 -c '/usr/games/steamcmd +quit' \
    && mkdir -p /run/sshd \
    && ssh-keygen -A \
    && echo "tf2 ALL=(ALL) NOPASSWD: /sbin/iptables, /usr/sbin/iptables" > /etc/sudoers.d/tf2 \
    && chmod 0440 /etc/sudoers.d/tf2

ENV HOME=/home/tf2
ENV USER=tf2
USER tf2

# Install TF2 dedicated server + strip maps/resources to minimize image
# SteamCMD sometimes fails with 0x426 on first attempt, retry once
ARG TF2_VERSION=0
RUN echo "Building for TF2 version: ${TF2_VERSION}" \
    && (/usr/games/steamcmd +force_install_dir /home/tf2/hlserver/tf2 +login anonymous +app_update 232250 +quit || \
        /usr/games/steamcmd +force_install_dir /home/tf2/hlserver/tf2 +login anonymous +app_update 232250 +quit) \
    && cd /home/tf2/hlserver/tf2/tf/maps && find . -maxdepth 1 -name '*.bsp' ! -name ctf_turbine.bsp -delete && test -f ctf_turbine.bsp \
    && rm -f /home/tf2/hlserver/tf2/tf/resource/tf_*.txt

COPY --from=rcon-build /tmp/rcon/rcon /home/tf2/hlserver/rcon

# ============================================================
# Stage: tf2-sourcemod (MetaMod + SourceMod)
# ============================================================
FROM tf2-base AS tf2-sourcemod

# SOURCEMOD_CACHEBUST invalidates this stage (and everything downstream) so the
# "stable" MetaMod/SourceMod downloads below are refreshed. The worker only sets a
# unique value on a no_cache build, so by default this stage stays cached while the
# tf2-base steamcmd game download is always kept. Keeps tf2-base out of the rebuild.
ARG SOURCEMOD_CACHEBUST=0

RUN echo "Sourcemod cache bust: ${SOURCEMOD_CACHEBUST}" \
    && cd /home/tf2/hlserver/tf2/tf \
    # Download pages link to GitHub release assets now (previously smdrop/mmsdrop), so match on filename only
    && mm_url=$(wget -q -O - "https://www.metamodsource.net/downloads.php?branch=stable" | grep -oP -m1 "https://[a-zA-Z0-9./_-]+/mmsource-[0-9.]+-git[0-9]+-linux\.tar\.gz") \
    && sm_url=$(wget -q -O - "http://www.sourcemod.net/downloads.php?branch=stable" | grep -oP -m1 "https://[a-zA-Z0-9./_-]+/sourcemod-[0-9.]+-git[0-9]+-linux\.tar\.gz") \
    && wget -nv $mm_url \
    && wget -nv $sm_url \
    && tar -xzf mmsource-*-linux.tar.gz \
    && tar -xzf sourcemod-*-linux.tar.gz \
    && rm *.tar.gz \
    # Stock sdktools can set the slot-8191 entity as a player's owner (SetEntityCollisionGroup), which crashes
    # on the next rocket splash. Built from Arie/sourcemod fix-collision-rules-owner-lookup-1.12; remove once upstream has it
    && wget -nv "https://github.com/Arie/sourcemod/releases/download/1.12.0.7264-collision-owner-fix/sdktools.ext.2.tf2.so" -O addons/sourcemod/extensions/sdktools.ext.2.tf2.so \
    && echo "4215050cbe9e5055c5bbea2bf6f955022b9f2cf552063bc73b9392c1fb8d87fd  addons/sourcemod/extensions/sdktools.ext.2.tf2.so" | sha256sum -c - \
    && rm -f addons/sourcemod/plugins/nextmap.smx \
           addons/sourcemod/plugins/funvotes.smx

# ============================================================
# Stage: tf2-plugins (competitive + utility plugins)
# ============================================================
FROM tf2-sourcemod AS tf2-plugins

# CACHEBUST invalidates this stage (and the dependent tf2-configs/final stages) on
# every build so the "latest"/master downloads below — plugins plus the ETF2L, RGL
# and ozfortress configs — are always refreshed, while the expensive TF2 base and
# sourcemod layers stay cached. The worker sets it to a unique value per build.
ARG CACHEBUST=0

COPY --chown=tf2:tf2 ExtendHumiliation.smx /tmp/ExtendHumiliation.smx
RUN echo "Cache bust: ${CACHEBUST}" \
    && cd /home/tf2/hlserver/tf2/tf \
    # SteamWorks
    && wget -nv "https://github.com/KyleSanderson/SteamWorks/releases/download/1.2.3c/package-lin.tgz" -O "steamworks.tar.gz" \
    && tar -xf steamworks.tar.gz --strip-components 1 \
    && rm steamworks.tar.gz \
    # SOAP-DM
    && wget -nv "https://github.com/sapphonie/SOAP-TF2DM/releases/download/v4.5.0/soap.zip" -O "soap-dm.zip" \
    && unzip -o soap-dm.zip \
    && rm soap-dm.zip \
    # Enhanced-Match-Timer
    && wget -nv "https://github.com/ozfortress/Enhanced-Match-Timer/releases/latest/download/enhanced_match_timer.zip" -O "enhanced-match-timer.zip" \
    && unzip -o enhanced-match-timer.zip -d addons/sourcemod \
    && rm enhanced-match-timer.zip \
    # Socket
    && wget -nv "https://raw.githubusercontent.com/spiretf/docker-comp-server/master/socket_3.0.1.zip" -O "socket.zip" \
    && unzip -o socket.zip \
    && rm socket.zip \
    # srctvplus
    && cd /home/tf2/hlserver/tf2/tf/addons \
    && wget -nv https://github.com/dalegaard/srctvplus/releases/download/v3.0/srctvplus.vdf \
    # neocurl
    && cd /home/tf2/hlserver/tf2/tf/addons/sourcemod \
    && wget -nv "https://github.com/sapphonie/SM-neocurl-ext/releases/download/v2.0.1-beta1/sm-neocurl-repack.zip" -O "sm-neocurl.zip" \
    && unzip -o sm-neocurl.zip \
    && rm sm-neocurl.zip \
    # Websockets
    && wget -nv "https://github.com/peace-maker/sm-websocket/archive/master.zip" -O "sm-websocket.zip" \
    && unzip -o sm-websocket.zip \
    && cp -r sm-websocket-master/* ./ \
    && rm -r sm-websocket-master \
    && rm sm-websocket.zip \
    # F2 plugins (MedicStats, SupStats, LogsTF, RecordSTV, WaitForStv, AFK, RestoreScore, FixStvSlot, Updater)
    && cd /home/tf2/hlserver/tf2/tf/addons/sourcemod/plugins \
    && wget -nv "https://github.com/F2/F2s-sourcemod-plugins/releases/latest/download/f2-sourcemod-plugins.zip" -O "f2-sourcemod-plugins.zip" \
    && unzip -o f2-sourcemod-plugins.zip \
    && rm f2-sourcemod-plugins.zip \
    # mapdownloader
    && wget -nv https://codeberg.org/spire/mapdownloader/raw/master/plugin/mapdownloader.smx \
    # demos.tf uploader
    && wget -nv https://codeberg.org/demostf/plugin/raw/467a8858e642729c2bdbc769a28c7d450a2c1123/demostf.smx \
    # SdrConnect
    && wget -nv https://codeberg.org/spire/sdrconnect/raw/main/plugin/sdrconnect.smx \
    # SetTeam
    && wget -nv https://codeberg.org/spire/setteam/raw/master/plugin/setteam.smx \
    # ProperPregame
    && wget -nv https://github.com/AJagger/ProperPregame/raw/master/addons/sourcemod/plugins/properpregame.smx \
    # ExtendHumiliation
    && cp /tmp/ExtendHumiliation.smx . \
    && rm /tmp/ExtendHumiliation.smx \
    # SOAP config for ProperPregame
    && printf "\nsm plugins unload properpregame\n" >> /home/tf2/hlserver/tf2/tf/cfg/sourcemod/soap_live.cfg \
    && printf "\nsm plugins load properpregame\n" >> /home/tf2/hlserver/tf2/tf/cfg/sourcemod/soap_notlive.cfg \
    # WebRCON
    && cd /home/tf2/hlserver/tf2/tf/addons/sourcemod/plugins \
    && wget -nv "https://github.com/Arie/serveme/raw/refs/heads/master/doc/web_rcon.smx" -O "web_rcon.smx" \
    # STAC anti-cheat (zip contents are relative to addons/sourcemod/)
    && cd /home/tf2/hlserver/tf2/tf/addons/sourcemod \
    && wget -nv "https://github.com/sapphonie/StAC-tf2/releases/download/v6.4.0/stac.zip" -O "stac.zip" \
    && unzip -o stac.zip \
    && rm stac.zip \
    # SourceMod execs cfg/sourcemod/stac.cfg after servercfgfile on every map load, so this
    # must live here rather than in reservation.cfg (StAC generates it with "0" otherwise)
    && printf 'stac_work_with_sv_cheats "1"\n' > /home/tf2/hlserver/tf2/tf/cfg/sourcemod/stac.cfg \
    # MGE Mod (zip contents are relative to tf/)
    && cd /home/tf2/hlserver/tf2/tf \
    && wget -nv "https://github.com/mgetf/MGEMod/releases/latest/download/mge.zip" -O "mge.zip" \
    && unzip -o mge.zip \
    && rm mge.zip \
    # tf2rue (TFTrue replacement, zip contents are relative to addons/sourcemod/)
    && cd /home/tf2/hlserver/tf2/tf/addons/sourcemod \
    && wget -nv "https://github.com/sapphonie/tf2rue/releases/latest/download/tf2rue.zip" -O "tf2rue.zip" \
    && unzip -o tf2rue.zip \
    && rm tf2rue.zip \
    # The release zip still has the pre-11267535 mempatch offsets; main has the fix
    && wget -nv "https://raw.githubusercontent.com/sapphonie/tf2rue/refs/heads/main/gamedata/tf2.rue.txt" -O gamedata/tf2.rue.txt \
    # Remove whitelisttf.smx (conflicts with tf2rue which replaces its functionality)
    && rm -f /home/tf2/hlserver/tf2/tf/addons/sourcemod/plugins/whitelisttf.smx \
    # TF2Items (voided's build, the limetech one stopped loading after TF2 11267535), for sm_giveweapon in serveme_tools
    && cd /home/tf2/hlserver/tf2/tf \
    && wget -nv "https://github.com/voided/SM-TF2Items/releases/download/v1.6.4.300/TF2Items-1.6.4.300-sm1.12-linux.tar.gz" -O tf2items.tar.gz \
    && echo "94fab03d3aa3cfab977441053d707f71300f58da08992e3534512e4ae1d72337  tf2items.tar.gz" | sha256sum -c - \
    && tar -xzf tf2items.tar.gz addons/sourcemod/extensions addons/sourcemod/gamedata \
    && rm tf2items.tar.gz \
    # Accelerator crash reporter (upstream build from limetech)
    && cd /home/tf2/hlserver/tf2/tf \
    && wget -nv "https://builds.limetech.io/files/accelerator-2.6.0-git165-dcf3449-linux.zip" -O "accelerator.zip" \
    && unzip -o accelerator.zip -d /tmp/accel \
    && cp -r /tmp/accel/linux/addons/. /home/tf2/hlserver/tf2/tf/addons/ \
    && rm -rf /tmp/accel accelerator.zip \
    && chmod 0664 /home/tf2/hlserver/tf2/tf/addons/sourcemod/plugins/*.smx \
    # Set MinidumpAccount for Accelerator crash reporting (steamID64 of ariekanarie);
    # replace the final closing `}` with MinidumpAccount entry + `}`.
    && CORE_CFG=/home/tf2/hlserver/tf2/tf/addons/sourcemod/configs/core.cfg \
    && if ! grep -q 'MinidumpAccount' "$CORE_CFG"; then \
           sed -i '$d' "$CORE_CFG" && \
           printf '\t"MinidumpAccount"\t"76561197960497430"\n}\n' >> "$CORE_CFG"; \
       fi

# ============================================================
# Stage: tf2-configs (league configs + base configs)
# ============================================================
FROM tf2-plugins AS tf2-configs

# ETF2L configs
RUN cd /home/tf2/hlserver/tf2/tf/cfg \
    && wget -nv "https://github.com/ETF2L/gameserver-configs/releases/latest/download/etf2l_configs.zip" \
    && unzip etf2l_configs.zip \
    && rm *.zip \
    # WaitForSTV handles the stv delay better
    && sed -i 's/tv_delaymapchange_protect\s*"\?1"\?/tv_delaymapchange_protect 0/g' *.cfg

# RGL + ozfortress configs
RUN cd /home/tf2/hlserver/tf2/tf \
    && wget -nv "https://github.com/RGLgg/server-resources-updater/releases/latest/download/server-resources-updater.zip" -O rgl.zip \
    # Skip RGL's 2020 SteamWorks: it would replace the 1.2.167 that StAC and tf2rue ship
    && unzip -o rgl.zip -x 'addons/sourcemod/extensions/SteamWorks.ext.*' \
    && rm rgl.zip \
    && sed -i '/^sm_updater/d' cfg/rgl_base.cfg \
    && rm -f addons/sourcemod/plugins/rglqol.smx addons/sourcemod/plugins/rglupdater.smx \
    # RGL bundles the old Improved Match Timer and Roundtimer Override, both superseded by Enhanced Match Timer
    && rm -f addons/sourcemod/plugins/improved_match_timer.smx addons/sourcemod/plugins/disabled/roundtimer_override.smx \
    && wget -nv "https://github.com/ozfortress/server-configs/archive/refs/heads/master.tar.gz" -O ozfortress.tar.gz \
    && tar xzf ozfortress.tar.gz --strip-components=1 server-configs-master/cfg/ \
    && rm ozfortress.tar.gz \
    # tf2-comp-fixes must land AFTER the RGL pack, which bundles an older copy of it
    && wget -nv https://github.com/ldesgoui/tf2-comp-fixes/releases/download/v1.18.2/tf2-comp-fixes.zip \
    && unzip -o tf2-comp-fixes.zip \
    && rm tf2-comp-fixes.zip \
    # v1.18.2's RestartTournament/SetWinningTeam (TF2 11267535) and DeflectEntity vtable offsets are off by one
    && wget -nv "https://raw.githubusercontent.com/Arie/tf2-comp-fixes/d62652bfcd3f73e056618e1dfdfb44f36523929e/gamedata/tf2-comp-fixes.games.txt" -O addons/sourcemod/gamedata/tf2-comp-fixes.games.txt \
    # srctvplus must also land AFTER the RGL pack, which bundles v3.0; that one fails on TF2 11267535 (_ZdlPv)
    && wget -nv "https://github.com/Arie/srctvplus/releases/download/v3.1/srctvplus.so" -O addons/srctvplus.so \
    && echo "80ccc6c542750ff6390387c480f9e91e8ccd7f8cb2e60d9ef562726347238f50  addons/srctvplus.so" | sha256sum -c - \
    # StAC bundles an older sourcetvmanager that crashes on SourceTV chat since TF2 11267535
    && wget -nv "https://github.com/peace-maker/sourcetvmanager/releases/download/v1.3-beta2/sourcetvmanager-sm1.12-linux-v1.3-beta2.tar.gz" -O sourcetvmanager.tar.gz \
    && echo "17c4e83c2d5d8866c323814b7d8d48f94a697b806feff32ad5741cb24270dd8c  sourcetvmanager.tar.gz" | sha256sum -c - \
    && tar -xzf sourcetvmanager.tar.gz addons/sourcemod/extensions/sourcetvmanager.ext.2.tf2.so addons/sourcemod/gamedata/sourcetvmanager.games.txt \
    && rm sourcetvmanager.tar.gz

COPY --chown=tf2:tf2 base-configs/ /home/tf2/hlserver/tf2/tf/

# ============================================================
# Final stage: serveme-specific setup
# ============================================================
FROM tf2-configs

# Runs on every build: CACHEBUST has already invalidated the stages above.
USER root
RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get -y upgrade \
    && apt-get clean && rm -rf /var/lib/apt/lists/*
USER tf2

# Bake in map list for maplist_override plugin (refreshed at container start)
RUN curl -sf --max-time 30 "https://direct.serveme.tf/api/maps.txt" -o /home/tf2/hlserver/tf2/tf/cfg/maplist_full.txt

# Serveme-specific plugins (.smx files copied from live server)
COPY --chown=tf2:tf2 serveme-plugins/ /home/tf2/hlserver/tf2/tf/addons/sourcemod/plugins/
COPY --chown=tf2:tf2 serveme_tools.games.txt /home/tf2/hlserver/tf2/tf/addons/sourcemod/gamedata/serveme_tools.games.txt

COPY --chown=tf2:tf2 healthcheck.sh /home/tf2/hlserver/healthcheck.sh
COPY --chown=tf2:tf2 entrypoint.sh /home/tf2/hlserver/entrypoint.sh
RUN chmod +x /home/tf2/hlserver/entrypoint.sh /home/tf2/hlserver/healthcheck.sh

HEALTHCHECK --interval=30s --timeout=10s --start-period=60s --retries=3 \
    CMD /home/tf2/hlserver/healthcheck.sh

EXPOSE 27015/udp 27015/tcp 27020/udp 22/tcp

WORKDIR /home/tf2/hlserver

ENTRYPOINT ["./entrypoint.sh"]
CMD ["+sv_pure", "2", "+maxplayers", "24"]
