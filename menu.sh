#!/bin/bash

# ============================================
# Xpro Menu - Free v5
# ============================================

LKPROXY="/opt/mpro/proxy"
LKPROXY_XHTTP="/opt/mpro/proxy-xhttp"
LKPROXY_INTEGRATED="/opt/mpro/proxy-integrated"
BYPASS_DIR="/opt/mpro"
LEGACY_MULTIPROTOCOL_FLAG="${BYPASS_DIR}/multiprotocol.enabled"
SYSTEMD_DIR="/etc/systemd/system"
LANGUAGE_FILE="${BYPASS_DIR}/language"
HCR_PORT="8880"
HCR_SERVICE="hcr-8880.service"
HCR_SSH_TARGET="127.0.0.1:22"
# O hcr-server 0.1.29 aceita até 30s para o polling de download. O cliente
# usa keepalive próprio; manter esse valor evita que a unit rejeite o início.
HCR_DOWNLOAD_POLL_TIMEOUT="30s"
# 16 KiB é o frame mais compatível com clientes HCR e redes móveis.
HCR_DOWNLOAD_FRAME="16384"
# O framing validado pelo APK/servidor aceita até 256 KiB por upload.
HCR_UPLOAD_FRAME="262144"
HCR_MAX_CONNECTIONS="4096"
HCR_MAX_SESSIONS="1024"
HCR_MAX_SESSIONS_PER_IP="1024"
HCR_BINARY_CANDIDATES=("${BYPASS_DIR}/hcr-server" "/opt/hcr-server/hcr-server" "/usr/local/bin/hcr-server" "/usr/bin/hcr-server")
# O binário validado é mantido no próprio repositório Epro; HCR_SOURCE_URL
# ainda pode substituir essa origem por um mirror HTTPS confiável.
HCR_SOURCE_URL="${HCR_SOURCE_URL:-https://raw.githubusercontent.com/Lacasot8/Epro/main/bin/hcr-server}"

# Cores
RED='\033[0;31m'
GREEN='\033[0;33m'
LIGHT_GREEN='\033[1;92m'
YELLOW='\033[0;33m'
CYAN='\033[0;36m'
AQUA='\033[1;36m'
WHITE='\033[0;37m'
BLUE='\033[0;34m'
MAGENTA='\033[0;35m'
BOLD='\033[1m'
NC='\033[0m'

BOX_WIDTH=46
# The box includes four border/padding columns. Keep it within the terminal
# width so narrow mobile terminals do not wrap the English menu lines.
if [[ "${COLUMNS:-}" =~ ^[0-9]+$ ]] && (( COLUMNS >= 28 && COLUMNS < BOX_WIDTH + 4 )); then
    BOX_WIDTH=$((COLUMNS - 4))
fi

get_language() {
    local LANGUAGE="pt-BR"
    if [[ -f "$LANGUAGE_FILE" ]]; then
        LANGUAGE=$(cat "$LANGUAGE_FILE")
    fi
    case "$LANGUAGE" in
        pt-BR|en|es) printf '%s' "$LANGUAGE" ;;
        *) printf 'pt-BR' ;;
    esac
}

language_text() {
    local KEY="$1" LANGUAGE="${2:-$(get_language)}"
    case "${LANGUAGE}:${KEY}" in
        en:running) printf 'RUNNING' ;;
        en:active_ports) printf 'Active port(s):' ;;
        en:multiprotocol) printf 'MULTIPROTOCOL:' ;;
        en:active) printf 'ACTIVE' ;;
        en:offline) printf 'OFFLINE' ;;
        en:open_port) printf 'CONFIGURE PORTS' ;;
        en:close_port) printf 'CLOSE OPEN PORT' ;;
        en:restart_port) printf 'RESTART PORT' ;;
        en:xhttp) printf 'XHTTP + SSL TUNNEL' ;;
        en:integrated) printf 'INTEGRATED PROTOCOL' ;;
        en:update) printf 'UPDATE FROM GITHUB' ;;
        en:status) printf 'MULTIPROTOCOL + STATUS + HCR + BHTTP/IB' ;;
        en:uninstall) printf 'UNINSTALL Xpro' ;;
        en:language) printf 'LANGUAGE / IDIOMA' ;;
        en:exit) printf 'EXIT' ;;
        en:choose) printf 'Choose an option:' ;;
        en:open_title) printf 'Open Port' ;;
        en:default_ports) printf 'Default ports: 80, 8080, 8880, 3128' ;;
        en:port443_hint) printf 'Port 443: use option [04] XHTTP + SSL Tunnel' ;;
        en:port_prompt) printf 'Port:' ;;
        en:https_prompt) printf 'Enable HTTPS/TLS? (y/n):' ;;
        en:http_status_prompt) printf 'HTTP status (Default: @Epro):' ;;
        en:xhttp_title) printf 'xHTTP_SSH / SSL TUNNEL - Port 443' ;;
        en:status_name_prompt) printf 'HTTP status name:' ;;
        en:integrated_title) printf 'CURRENT CONFIGURATION' ;;
        en:port_label) printf 'Port:' ;;
        en:subnet_label) printf 'Subnet:' ;;
        en:tun_label) printf 'TUN interface:' ;;
        en:protocols_label) printf 'Protocols:' ;;
        en:enable_udp_prompt) printf 'Enable UDP on the same port? (y/N)' ;;
        en:enable_quic_prompt) printf 'Enable QUIC? (y/N)' ;;
        en:quic_port_prompt) printf 'QUIC port (Enter for 8001):' ;;
        en:status_http_prompt) printf 'HTTP status name:' ;;
        en:back) printf 'BACK' ;;
        en:select_port) printf 'Select port:' ;;
        en:restart_title) printf 'Restart open port' ;;
        en:close_title) printf 'Close open port' ;;
        en:choose_port_restart) printf 'Choose port to restart:' ;;
        en:choose_port_close) printf 'Choose port to close:' ;;
        en:no_active) printf 'No active Xpro service.' ;;
        en:special_open) printf 'OPEN / CONFIGURE' ;;
        en:special_restart) printf 'RESTART PORT' ;;
        en:special_close) printf 'CLOSE PORT' ;;
        en:choose_action) printf 'Choose an option:' ;;
        en:update_title) printf 'Update Xpro from GitHub' ;;
        en:update_rebuild) printf 'The update recompiles the binaries.' ;;
        en:update_restart) printf 'Services may restart.' ;;
        en:update_reload) printf 'The menu will reload when finished.' ;;
        en:update_confirm) printf 'Continue with the update? (y/N):' ;;
        en:uninstall_title) printf 'UNINSTALL Xpro' ;;
        en:uninstall_desc1) printf 'Stops services and removes proxy binaries.' ;;
        en:uninstall_desc2) printf 'Removes TLS certificates from /opt/mpro.' ;;
        en:uninstall_desc3) printf 'Preserves SSH, Rust, OpenSSL and other files.' ;;
        en:confirm_yes) printf 'To uninstall, type: y' ;;
        en:confirm_no) printf 'To cancel, type: n' ;;
        es:running) printf 'EN EJECUCIÓN' ;;
        es:active_ports) printf 'Puerto(s) activo(s):' ;;
        es:multiprotocol) printf 'MULTIPROTOCOLO:' ;;
        es:active) printf 'ACTIVO' ;;
        es:offline) printf 'DESCONECTADO' ;;
        es:open_port) printf 'CONFIGURAR PUERTOS' ;;
        es:close_port) printf 'CERRAR PUERTO ABIERTO' ;;
        es:restart_port) printf 'REINICIAR PUERTO' ;;
        es:xhttp) printf 'XHTTP + TÚNEL SSL' ;;
        es:integrated) printf 'PROTOCOLO INTEGRADO' ;;
        es:update) printf 'ACTUALIZAR DESDE GITHUB' ;;
        es:status) printf 'MULTIPROTOCOLO + ESTADO + HCR + BHTTP/IB' ;;
        es:uninstall) printf 'DESINSTALAR Xpro' ;;
        es:language) printf 'IDIOMA / LANGUAGE' ;;
        es:exit) printf 'SALIR' ;;
        es:choose) printf 'Seleccione una opción:' ;;
        es:open_title) printf 'Abrir puerto' ;;
        es:default_ports) printf 'Puertos predeterminados: 80, 8080, 8880, 3128' ;;
        es:port443_hint) printf 'Puerto 443: use la opción [04] XHTTP + SSL Tunnel' ;;
        es:port_prompt) printf 'Puerto:' ;;
        es:https_prompt) printf '¿Activar HTTPS/TLS? (s/n):' ;;
        es:http_status_prompt) printf 'Estado HTTP (Predeterminado: @Epro):' ;;
        es:xhttp_title) printf 'xHTTP_SSH / TÚNEL SSL - Puerto 443' ;;
        es:status_name_prompt) printf 'Nombre del estado HTTP:' ;;
        es:integrated_title) printf 'CONFIGURACIÓN ACTUAL' ;;
        es:port_label) printf 'Puerto:' ;;
        es:subnet_label) printf 'Subred:' ;;
        es:tun_label) printf 'Interfaz TUN:' ;;
        es:protocols_label) printf 'Protocolos:' ;;
        es:enable_udp_prompt) printf '¿Activar UDP en el mismo puerto? (s/N)' ;;
        es:enable_quic_prompt) printf '¿Activar QUIC? (s/N)' ;;
        es:quic_port_prompt) printf 'Puerto QUIC (Enter para 8001):' ;;
        es:status_http_prompt) printf 'Nombre del estado HTTP:' ;;
        es:back) printf 'VOLVER' ;;
        es:select_port) printf 'Seleccione el puerto:' ;;
        es:restart_title) printf 'Reiniciar puerto abierto' ;;
        es:close_title) printf 'Cerrar puerto abierto' ;;
        es:choose_port_restart) printf 'Elija el puerto para reiniciar:' ;;
        es:choose_port_close) printf 'Elija el puerto para cerrar:' ;;
        es:no_active) printf 'Ningún servicio Xpro activo.' ;;
        es:special_open) printf 'ABRIR / CONFIGURAR' ;;
        es:special_restart) printf 'REINICIAR PUERTO' ;;
        es:special_close) printf 'CERRAR PUERTO' ;;
        es:choose_action) printf 'Seleccione una opción:' ;;
        es:update_title) printf 'Actualizar Xpro desde GitHub' ;;
        es:update_rebuild) printf 'La actualización recompila los binarios.' ;;
        es:update_restart) printf 'Los servicios pueden reiniciarse.' ;;
        es:update_reload) printf 'El menú se recargará al terminar.' ;;
        es:update_confirm) printf '¿Continuar con la actualización? (s/N):' ;;
        es:uninstall_title) printf 'DESINSTALAR Xpro' ;;
        es:uninstall_desc1) printf 'Detiene servicios y elimina binarios del proxy.' ;;
        es:uninstall_desc2) printf 'Elimina certificados TLS de /opt/mpro.' ;;
        es:uninstall_desc3) printf 'Conserva SSH, Rust, OpenSSL y otros archivos.' ;;
        es:confirm_yes) printf 'Para desinstalar, escriba: s' ;;
        es:confirm_no) printf 'Para cancelar, escriba: n' ;;
        pt-BR:running) printf 'EM EXECUÇÃO' ;;
        pt-BR:active_ports) printf 'Porta(s) ativa(s):' ;;
        pt-BR:multiprotocol) printf 'MULTIPROTOCOLO:' ;;
        pt-BR:active) printf 'ATIVO' ;;
        pt-BR:offline) printf 'OFFLINE' ;;
        pt-BR:open_port) printf 'CONFIGURAR PORTAS' ;;
        pt-BR:close_port) printf 'FECHAR PORTA ABERTA' ;;
        pt-BR:restart_port) printf 'REINICIAR PORTA' ;;
        pt-BR:xhttp) printf 'XHTTP + SSL TUNNEL' ;;
        pt-BR:integrated) printf 'PROTOCOLO INTEGRADO' ;;
        pt-BR:update) printf 'ATUALIZAR PELO GITHUB' ;;
        pt-BR:status) printf 'Multiprotocolo + Status + HCR + BHTTP/IB' ;;
        pt-BR:uninstall) printf 'DESINSTALAR Xpro' ;;
        pt-BR:language) printf 'IDIOMA / LANGUAGE' ;;
        pt-BR:exit) printf 'SAIR' ;;
        pt-BR:choose) printf 'Escolha uma opção:' ;;
        pt-BR:open_title) printf 'Abrir Porta' ;;
        pt-BR:default_ports) printf 'Portas padrão: 80, 8080, 8880, 3128' ;;
        pt-BR:port443_hint) printf 'Porta 443: use opção [04] XHTTP + SSL Tunnel' ;;
        pt-BR:port_prompt) printf 'Porta:' ;;
        pt-BR:https_prompt) printf 'Habilitar o HTTPS/TLS? (s/n):' ;;
        pt-BR:http_status_prompt) printf 'Status HTTP (Padrão: @Epro):' ;;
        pt-BR:xhttp_title) printf 'xHTTP_SSH / SSL TUNNEL - Porta 443' ;;
        pt-BR:status_name_prompt) printf 'Nome do status HTTP:' ;;
        pt-BR:integrated_title) printf 'CONFIGURAÇÕES ATUAIS' ;;
        pt-BR:port_label) printf 'Porta:' ;;
        pt-BR:subnet_label) printf 'Sub-rede:' ;;
        pt-BR:tun_label) printf 'Interface TUN:' ;;
        pt-BR:protocols_label) printf 'Protocolos:' ;;
        pt-BR:enable_udp_prompt) printf 'Deseja ativar UDP na mesma porta? (s/N)' ;;
        pt-BR:enable_quic_prompt) printf 'Deseja ativar QUIC? (s/N)' ;;
        pt-BR:quic_port_prompt) printf 'Porta para QUIC (Enter para 8001):' ;;
        pt-BR:status_http_prompt) printf 'Nome do status HTTP:' ;;
        pt-BR:back) printf 'VOLTAR' ;;
        pt-BR:select_port) printf 'Selecione a porta:' ;;
        pt-BR:restart_title) printf 'Reiniciar porta aberta' ;;
        pt-BR:close_title) printf 'Fechar porta aberta' ;;
        pt-BR:choose_port_restart) printf 'Escolha a porta para reiniciar:' ;;
        pt-BR:choose_port_close) printf 'Escolha a porta para fechar:' ;;
        pt-BR:no_active) printf 'Nenhum serviço Xpro ativo.' ;;
        pt-BR:special_open) printf 'ABRIR / CONFIGURAR' ;;
        pt-BR:special_restart) printf 'REINICIAR PORTA' ;;
        pt-BR:special_close) printf 'FECHAR PORTA' ;;
        pt-BR:choose_action) printf 'Escolha uma opção:' ;;
        pt-BR:update_title) printf 'Atualizar Xpro pelo GitHub' ;;
        pt-BR:update_rebuild) printf 'A atualização recompila os binários.' ;;
        pt-BR:update_restart) printf 'Os serviços podem reiniciar.' ;;
        pt-BR:update_reload) printf 'O menu será recarregado ao terminar.' ;;
        pt-BR:update_confirm) printf 'Continuar com a atualização? (s/N):' ;;
        pt-BR:uninstall_title) printf 'DESINSTALAR Xpro' ;;
        pt-BR:uninstall_desc1) printf 'Para serviços e remove binários do proxy.' ;;
        pt-BR:uninstall_desc2) printf 'Remove certificados TLS de /opt/mpro.' ;;
        pt-BR:uninstall_desc3) printf 'Preserva SSH, Rust, OpenSSL e demais arquivos.' ;;
        pt-BR:confirm_yes) printf 'Para desinstalar, digite: s' ;;
        pt-BR:confirm_no) printf 'Para cancelar, digite: n' ;;
        *) printf '%s' "$KEY" ;;
    esac
}

is_yes() {
    [[ "$1" =~ ^[sSyY]$ ]]
}

strip_len() {
    local clean
    clean=$(echo -ne "$1" | sed -r 's/\x1B\[[0-9;]*[mK]//g')
    echo -n "${#clean}"
}

box_line() {
    local content="$1"
    local visible_len
    visible_len=$(strip_len "$content")
    local pad=$(( BOX_WIDTH - visible_len ))
    [ $pad -lt 0 ] && pad=0
    echo -ne "${CYAN}│${NC} "
    echo -ne "${content}"
    printf '%*s' "$pad" ''
    echo -e " ${CYAN}│${NC}"
}

box_top() {
    printf "${CYAN}╭"
    printf '─%.0s' $(seq 1 $((BOX_WIDTH + 2)))
    printf "╮${NC}\n"
}

box_mid() {
    printf "${CYAN}├"
    printf '─%.0s' $(seq 1 $((BOX_WIDTH + 2)))
    printf "┤${NC}\n"
}

box_bottom() {
    printf "${CYAN}╰"
    printf '─%.0s' $(seq 1 $((BOX_WIDTH + 2)))
    printf "╯${NC}\n"
}

show_banner() {
    echo -e "${CYAN}${BOLD}A Z P R O  P R O T O C O L O 👋シ︎ ᡕᠵ᠊ᡃ່࡚ࠢ࠘ ⸝່ࠡࠣ᠊߯᠆ࠣ࠘ᡁࠣ࠘᠊᠊ࠢ࠘𐡏°°°°°  ༒︎${NC}"
}

has_any_multiprotocol_enabled() {
    local FLAG
    for FLAG in "${BYPASS_DIR}"/multiprotocol-*.enabled; do
        [[ -f "$FLAG" ]] && return 0
    done
    return 1
}

# Versões antigas usavam um único marcador global. Ele não deve mais controlar
# nenhuma porta: o estado atual é exclusivamente multiprotocol-<porta>.enabled.
# Remover o marcador antigo evita que uma instalação atualizada pareça ativa
# quando a opção 7 está desligada.
migrate_legacy_multiprotocol_state() {
    if [[ -f "$LEGACY_MULTIPROTOCOL_FLAG" ]]; then
        rm -f -- "$LEGACY_MULTIPROTOCOL_FLAG" ||
            echo -e "${YELLOW}Aviso: não foi possível remover o marcador global legado do multiprotocolo.${NC}" >&2
    fi
}

has_active_azpro_service() {
    local SERVICE_FILE SERVICE
    for SERVICE_FILE in "${SYSTEMD_DIR}"/proxy-*.service; do
        [[ -f "$SERVICE_FILE" ]] || continue
        grep -Eq '^[[:space:]]*ExecStart=.*/opt/mpro/(proxy|proxy-xhttp|proxy-integrated|proxy-websocket)([[:space:]]|$)' "$SERVICE_FILE" || continue
        SERVICE=$(basename "$SERVICE_FILE")
        systemctl is-active --quiet "$SERVICE" 2>/dev/null && return 0
    done
    systemctl is-active --quiet "$HCR_SERVICE" 2>/dev/null && return 0
    return 1
}

show_execution_status() {
    local LANGUAGE="$(get_language)"
    if has_active_azpro_service; then
        box_line "Status: $(language_text running "$LANGUAGE") • ${LIGHT_GREEN}ONLINE ◉${NC}"
    else
        box_line "Status: $(language_text running "$LANGUAGE") • ${RED}$(language_text offline "$LANGUAGE") ○${NC}"
    fi
}

show_active_ports() {
    local LANGUAGE="$(get_language)"
    ACTIVE=""
    XHTTP_ACTIVE=false
    INTEGRATED_ACTIVE=false
    HCR_ACTIVE=false

    for service_file in ${SYSTEMD_DIR}/proxy-*.service; do
        if [ -f "$service_file" ]; then
            NAME=$(basename "$service_file" .service | sed 's/proxy-//')
            if systemctl is-active --quiet "proxy-${NAME}.service" 2>/dev/null; then
                if [ "$NAME" = "443" ]; then
                    XHTTP_ACTIVE=true
                elif [ "$NAME" = "integrated" ]; then
                    INTEGRATED_ACTIVE=true
                else
                    ACTIVE="$ACTIVE $NAME"
                fi
            fi
        fi
    done
    systemctl is-active --quiet "hcr-8880.service" 2>/dev/null && HCR_ACTIVE=true

    local ports_str=""
    if [ -n "$ACTIVE" ]; then
        ports_str="${AQUA}${ACTIVE# }${NC}"
    fi
    if [ "$XHTTP_ACTIVE" = true ]; then
        ports_str="${ports_str}${ports_str:+ }${AQUA}443${NC}"
    fi
    if [ "$INTEGRATED_ACTIVE" = true ]; then
        ports_str="${ports_str}${ports_str:+ }${AQUA}INTEGRADO${NC}"
    fi
    if [ "$HCR_ACTIVE" = true ]; then
        ports_str="${ports_str}${ports_str:+ }${AQUA}HCR:8880${NC}"
    fi
    if [ -z "$ports_str" ]; then
        ports_str="${RED}$( [[ "$LANGUAGE" == "en" ]] && echo none || [[ "$LANGUAGE" == "es" ]] && echo ninguno || echo nenhuma )${NC}"
    fi

    box_line "${LIGHT_GREEN}$(language_text active_ports "$LANGUAGE")${NC} ${ports_str}"
    if has_any_multiprotocol_enabled; then
        box_line "${CYAN}$(language_text multiprotocol "$LANGUAGE")${NC} ${LIGHT_GREEN}$(language_text active "$LANGUAGE")${NC}"
    else
        box_line "${CYAN}$(language_text multiprotocol "$LANGUAGE")${NC} ${RED}$(language_text offline "$LANGUAGE")${NC}"
    fi
}

create_service() {
    local PORT=$1
    local STATUS=$2
    local SSH_ONLY=$3
    local HTTPS=$4
    local SERVICE_FILE="${SYSTEMD_DIR}/proxy-${PORT}.service"
    EXTRA_ARGS="-p ${PORT}"
    [[ -n "$STATUS" ]] && EXTRA_ARGS="${EXTRA_ARGS} -s ${STATUS}"
    [[ "$SSH_ONLY" == "s" ]] && EXTRA_ARGS="${EXTRA_ARGS} -ssh"
    if [[ "$HTTPS" == "s" ]]; then
        EXTRA_ARGS="${EXTRA_ARGS} -t"
    else
        EXTRA_ARGS="${EXTRA_ARGS} --no-tls"
    fi
    cat > "$SERVICE_FILE" << EOF
[Unit]
Description=Mpro - Porta ${PORT}
After=network.target
[Service]
Type=simple
ExecStart=${LKPROXY} ${EXTRA_ARGS}
Restart=on-failure
RestartSec=5
User=root
WorkingDirectory=/opt/mpro
[Install]
WantedBy=multi-user.target
EOF
}

create_xhttp_service() {
    local PORT=$1
    local STATUS=$2
    local SSH_PORT=$3
    local SERVICE_FILE="${SYSTEMD_DIR}/proxy-${PORT}.service"
    EXTRA_ARGS="-p ${PORT} -s ${STATUS} --ssh-port ${SSH_PORT}"
    cat > "$SERVICE_FILE" << EOF
[Unit]
Description=Mpro xHTTP + SSL Tunnel - Porta ${PORT}
After=network.target
[Service]
Type=simple
ExecStart=${LKPROXY_XHTTP} ${EXTRA_ARGS}
Restart=on-failure
RestartSec=5
User=root
WorkingDirectory=/opt/mpro
[Install]
WantedBy=multi-user.target
EOF
}

open_port() {
    local LANGUAGE="$(get_language)"
    clear
    show_banner
    echo ""
    box_top
    box_line "${WHITE}${BOLD}$(language_text open_title "$LANGUAGE")${NC}"
    box_mid
    box_line "${WHITE}$(language_text default_ports "$LANGUAGE")${NC}"
    box_line "${YELLOW}$(language_text port443_hint "$LANGUAGE")${NC}"
    box_bottom
    echo ""
    read -p "$(language_text port_prompt "$LANGUAGE") " PORT
    [[ -z "$PORT" ]] && return
    if systemctl is-active --quiet "proxy-${PORT}.service" 2>/dev/null; then
        echo -e "${RED}Porta ${PORT} já está em uso!${NC}"; sleep 2; return
    fi
    read -r -p "$(language_text https_prompt "$LANGUAGE") " HTTPS
    HTTPS=${HTTPS,,}
    [[ "$HTTPS" == "y" ]] && HTTPS="s"
    [[ -z "$HTTPS" ]] && HTTPS="n"
    if [[ "$HTTPS" != "s" && "$HTTPS" != "n" ]]; then
        echo -e "${RED}Resposta inválida. Use s ou n.${NC}"
        read -r -p "Enter pra continuar..."
        return
    fi
    read -r -p "$(language_text http_status_prompt "$LANGUAGE") " STATUS
    [[ -z "$STATUS" ]] && STATUS="@Epro"
    read -p "Habilitar somente SSH? (s/n): " SSH_ONLY
    SSH_ONLY=${SSH_ONLY,,}
    [[ "$SSH_ONLY" == "y" ]] && SSH_ONLY="s"
    mkdir -p /opt/mpro
    create_service "$PORT" "$STATUS" "$SSH_ONLY" "$HTTPS"
    systemctl daemon-reload
    systemctl enable "proxy-${PORT}.service" 2>/dev/null
    systemctl start "proxy-${PORT}.service" 2>/dev/null
    sleep 2
    read -p "Enter pra continuar..."
}

hcr_binary_path() {
    local candidate
    for candidate in "${HCR_BINARY_CANDIDATES[@]}"; do
        if [[ -x "$candidate" ]]; then
            printf '%s' "$candidate"
            return 0
        fi
    done
    return 1
}

hcr_arch_ok() {
    case "$(uname -m 2>/dev/null)" in
        x86_64|amd64) return 0 ;;
        *) return 1 ;;
    esac
}

hcr_binary_version() {
    local OUTPUT=""
    OUTPUT=$(timeout 5 "$1" -version 2>&1 </dev/null) || true
    OUTPUT=${OUTPUT%%$'\n'*}
    printf '%s' "${OUTPUT:-desconhecida}"
}

hcr_install_binary() {
    local DEST="${BYPASS_DIR}/hcr-server" TMP="" MAGIC="" SOURCE="${HCR_SOURCE_URL}"
    local PAYLOAD="" EXTRACT_DIR="" MEMBER=""
    if [[ -z "$SOURCE" ]]; then
        echo -e "${RED}Download automático indisponível: a origem antiga do hcr-server retorna 404.${NC}" >&2
        echo "Configure HCR_SOURCE_URL com uma URL HTTPS oficial ou instale o binário manualmente em ${DEST}." >&2
        return 1
    fi
    if [[ "$SOURCE" != https://* ]]; then
        echo -e "${RED}Origem inválida: o download do hcr-server exige uma URL HTTPS.${NC}" >&2
        return 1
    fi

    if ! hcr_arch_ok; then
        echo -e "${RED}O hcr-server oficial só é publicado para Linux amd64. Arquitetura atual: $(uname -m).${NC}" >&2
        echo "Instale o binário manualmente em ${DEST} ou /usr/local/bin/hcr-server." >&2
        return 1
    fi
    if ! command -v curl >/dev/null 2>&1; then
        echo -e "${RED}curl não está instalado; não é possível baixar o hcr-server.${NC}" >&2
        return 1
    fi
    if ! mkdir -p "$BYPASS_DIR"; then
        echo -e "${RED}Não foi possível criar ${BYPASS_DIR}.${NC}" >&2
        return 1
    fi
    TMP=$(mktemp /tmp/azpro-hcr.XXXXXX) || {
        echo -e "${RED}Não foi possível criar arquivo temporário.${NC}" >&2
        return 1
    }

    echo "Baixando hcr-server de ${SOURCE}" >&2
    if ! curl -fsSL --connect-timeout 15 --max-time 180 --retry 3 "$SOURCE" -o "$TMP"; then
        rm -f -- "$TMP"
        echo -e "${RED}Falha ao baixar o hcr-server.${NC}" >&2
        return 1
    fi

    # Aceita o ELF legado e o novo hcr-server-linux-amd64.tar.gz.
    # Os nomes do tar são verificados antes da extração para impedir traversal.
    MAGIC=$(head -c 20 "$TMP" 2>/dev/null | od -An -tx1 | tr -d ' \n')
    if [[ "$MAGIC" == 7f454c46* && "${MAGIC:36:4}" == "3e00" ]]; then
        PAYLOAD="$TMP"
    elif [[ "$MAGIC" == 1f8b* ]]; then
        EXTRACT_DIR=$(mktemp -d /tmp/azpro-hcr-extract.XXXXXX) || {
            rm -f -- "$TMP"
            echo -e "${RED}Não foi possível criar diretório temporário para o HCR.${NC}" >&2
            return 1
        }
        if tar -tzf "$TMP" | grep -Eq '(^/|(^|/)\.\./|(^|/)\.\.$)' || ! tar -xzf "$TMP" -C "$EXTRACT_DIR"; then
            rm -rf -- "$EXTRACT_DIR" "$TMP"
            echo -e "${RED}O pacote HCR é inválido ou contém caminhos inseguros.${NC}" >&2
            return 1
        fi
        while IFS= read -r -d '' MEMBER; do
            MAGIC=$(head -c 20 "$MEMBER" 2>/dev/null | od -An -tx1 | tr -d ' \n')
            if [[ "$MAGIC" == 7f454c46* && "${MAGIC:36:4}" == "3e00" ]]; then
                PAYLOAD="$MEMBER"
                break
            fi
        done < <(find "$EXTRACT_DIR" -type f -name 'hcr-server*' -print0)
        if [[ -z "$PAYLOAD" ]]; then
            rm -rf -- "$EXTRACT_DIR" "$TMP"
            echo -e "${RED}O pacote não contém um hcr-server ELF64 Linux amd64 válido.${NC}" >&2
            return 1
        fi
    else
        rm -f -- "$TMP"
        echo -e "${RED}O download não é um ELF amd64 nem um pacote tar.gz válido.${NC}" >&2
        return 1
    fi
    if ! chmod 755 "$PAYLOAD"; then
        rm -rf -- "$EXTRACT_DIR" "$TMP"
        echo -e "${RED}Não foi possível preparar o binário baixado.${NC}" >&2
        return 1
    fi
    if [[ -f "$DEST" ]]; then
        cp -a -- "$DEST" "${DEST}.bak.$(date +%Y%m%d-%H%M%S)" 2>/dev/null || true
    fi
    if ! install -m 755 "$PAYLOAD" "$DEST"; then
        rm -rf -- "$EXTRACT_DIR" "$TMP"
        echo -e "${RED}Falha ao instalar ${DEST}.${NC}" >&2
        return 1
    fi
    rm -rf -- "$EXTRACT_DIR" "$TMP"
    echo -e "${GREEN}hcr-server instalado em ${DEST}${NC}" >&2
    echo "Versão: $(hcr_binary_version "$DEST")" >&2
    return 0
}

hcr_ensure_binary() {
    local BINARY="" ANSWER=""

    if BINARY=$(hcr_binary_path); then
        printf '%s' "$BINARY"
        return 0
    fi
    echo -e "${YELLOW}Servidor HCR oficial não instalado.${NC}" >&2
    if ! hcr_arch_ok; then
        echo "O binário oficial só existe para Linux amd64; instale manualmente em ${BYPASS_DIR}/hcr-server." >&2
        return 1
    fi
    if [[ -z "$HCR_SOURCE_URL" ]]; then
        echo "A URL pública anterior foi removida (HTTP 404); o download automático está desativado." >&2
        echo "Instale o binário oficial em ${BYPASS_DIR}/hcr-server ou execute o menu com HCR_SOURCE_URL=https://..." >&2
        return 1
    fi
    read -r -p "Baixar e instalar o hcr-server oficial agora? (s/n): " ANSWER
    if ! is_yes "$ANSWER"; then
        echo "Coloque o binário oficial hcr-server em ${BYPASS_DIR}/hcr-server ou /usr/local/bin/hcr-server." >&2
        return 1
    fi
    hcr_install_binary || return 1
    hcr_binary_path
}

# Descobre o formato de argumentos aceito pelo binário instalado.
hcr_exec_args() {
    local PORT="$1" BINARY="$2" HELP="" FRAME_ARGS="" UPLOAD_FRAME_ARGS="" POLL_ARGS="" CAPACITY_ARGS=""

    HELP=$(timeout 5 "$BINARY" -h 2>&1 </dev/null) || true
    if grep -q -- "-max-download-frame" <<<"$HELP"; then
        FRAME_ARGS=" -max-download-frame ${HCR_DOWNLOAD_FRAME}"
    fi
    if grep -q -- "-max-upload-frame" <<<"$HELP"; then
        UPLOAD_FRAME_ARGS=" -max-upload-frame ${HCR_UPLOAD_FRAME}"
    fi
    if grep -q -- "-download-poll-timeout" <<<"$HELP"; then
        POLL_ARGS=" -download-poll-timeout ${HCR_DOWNLOAD_POLL_TIMEOUT}"
    fi
    if grep -q -- "-max-connections" <<<"$HELP"; then
        CAPACITY_ARGS+=" -max-connections ${HCR_MAX_CONNECTIONS}"
    fi
    if grep -q -- "-max-sessions int" <<<"$HELP"; then
        CAPACITY_ARGS+=" -max-sessions ${HCR_MAX_SESSIONS}"
    fi
    if grep -q -- "-max-sessions-per-ip" <<<"$HELP"; then
        CAPACITY_ARGS+=" -max-sessions-per-ip ${HCR_MAX_SESSIONS_PER_IP}"
    fi
    if grep -q -- "-listen" <<<"$HELP"; then
        printf '%s' "-listen :${PORT} -target ${HCR_SSH_TARGET} -transport plain${FRAME_ARGS}${UPLOAD_FRAME_ARGS}${POLL_ARGS}${CAPACITY_ARGS}"
    else
        printf '%s' "--port ${PORT} --transport plain${FRAME_ARGS}${UPLOAD_FRAME_ARGS}${POLL_ARGS}${CAPACITY_ARGS}"
    fi
}

hcr_alternate_args() {
    local ARGS="$1" PORT="$2" FRAME_ARGS="" UPLOAD_FRAME_ARGS="" POLL_ARGS="" CAPACITY_ARGS=""

    if [[ "$ARGS" == *"-max-download-frame"* ]]; then
        FRAME_ARGS=" -max-download-frame ${HCR_DOWNLOAD_FRAME}"
    fi
    if [[ "$ARGS" == *"-max-upload-frame"* ]]; then
        UPLOAD_FRAME_ARGS=" -max-upload-frame ${HCR_UPLOAD_FRAME}"
    fi
    if [[ "$ARGS" == *"-download-poll-timeout"* ]]; then
        POLL_ARGS=" -download-poll-timeout ${HCR_DOWNLOAD_POLL_TIMEOUT}"
    fi
    [[ "$ARGS" == *"-max-connections"* ]] && CAPACITY_ARGS+=" -max-connections ${HCR_MAX_CONNECTIONS}"
    [[ "$ARGS" == *"-max-sessions "* ]] && CAPACITY_ARGS+=" -max-sessions ${HCR_MAX_SESSIONS}"
    [[ "$ARGS" == *"-max-sessions-per-ip"* ]] && CAPACITY_ARGS+=" -max-sessions-per-ip ${HCR_MAX_SESSIONS_PER_IP}"

    if [[ "$ARGS" == -listen* ]]; then
        printf '%s' "--port ${PORT} --transport plain${FRAME_ARGS}${UPLOAD_FRAME_ARGS}${POLL_ARGS}${CAPACITY_ARGS}"
    else
        printf '%s' "-listen :${PORT} -target ${HCR_SSH_TARGET} -transport plain${FRAME_ARGS}${UPLOAD_FRAME_ARGS}${POLL_ARGS}${CAPACITY_ARGS}"
    fi
}

hcr_apply_download_frame_tuning() {
    local BINARY="$1" SERVICE_FILE="$2" HELP="" BACKUP="" HAS_FRAME=false HAS_POLL=false

    [[ -x "$BINARY" && -f "$SERVICE_FILE" ]] || return 0
    HELP=$(timeout 5 "$BINARY" -h 2>&1 </dev/null) || true
    grep -q -- "-max-download-frame" <<<"$HELP" && HAS_FRAME=true
    grep -q -- "-download-poll-timeout" <<<"$HELP" && HAS_POLL=true
    [[ "$HAS_FRAME" == true || "$HAS_POLL" == true ]] || return 0
    grep -Eq '^[[:space:]]*ExecStart=.*hcr-server' "$SERVICE_FILE" || return 0
    if [[ "$HAS_FRAME" == true ]] && grep -Eq "^[[:space:]]*ExecStart=.*-max-download-frame[[:space:]]+${HCR_DOWNLOAD_FRAME}([[:space:]]|$)" "$SERVICE_FILE" &&
        { [[ "$HAS_POLL" != true ]] || grep -Eq "^[[:space:]]*ExecStart=.*-download-poll-timeout[[:space:]]+${HCR_DOWNLOAD_POLL_TIMEOUT}([[:space:]]|$)" "$SERVICE_FILE"; }; then
        return 0
    fi

    BACKUP="${SERVICE_FILE}.bak.$(date +%Y%m%d-%H%M%S)"
    cp -a -- "$SERVICE_FILE" "$BACKUP" || return 1
    if [[ "$HAS_FRAME" == true ]] && grep -Eq '^[[:space:]]*ExecStart=.*max-download-frame([=[:space:]]|$)' "$SERVICE_FILE"; then
        sed -i -E "/^[[:space:]]*ExecStart=.*hcr-server/ { s/(-{1,2}max-download-frame)=([0-9]+)/\\1 ${HCR_DOWNLOAD_FRAME}/; s/(-{1,2}max-download-frame)[[:space:]]+[0-9]+/\\1 ${HCR_DOWNLOAD_FRAME}/; }" "$SERVICE_FILE"
    elif [[ "$HAS_FRAME" == true ]]; then
        sed -i -E "/^[[:space:]]*ExecStart=.*hcr-server/ s/[[:space:]]*$/ -max-download-frame ${HCR_DOWNLOAD_FRAME}/" "$SERVICE_FILE"
    fi
    if [[ "$HAS_POLL" == true ]] && grep -Eq '^[[:space:]]*ExecStart=.*download-poll-timeout([=[:space:]]|$)' "$SERVICE_FILE"; then
        sed -i -E "/^[[:space:]]*ExecStart=.*hcr-server/ { s/(-{1,2}download-poll-timeout)=([^[:space:]]+)/\\1 ${HCR_DOWNLOAD_POLL_TIMEOUT}/; s/(-{1,2}download-poll-timeout)[[:space:]]+[^[:space:]]+/\\1 ${HCR_DOWNLOAD_POLL_TIMEOUT}/; }" "$SERVICE_FILE"
    elif [[ "$HAS_POLL" == true ]]; then
        sed -i -E "/^[[:space:]]*ExecStart=.*hcr-server/ s/[[:space:]]*$/ -download-poll-timeout ${HCR_DOWNLOAD_POLL_TIMEOUT}/" "$SERVICE_FILE"
    fi
    if { [[ "$HAS_FRAME" != true ]] || grep -Eq "^[[:space:]]*ExecStart=.*-max-download-frame[[:space:]]+${HCR_DOWNLOAD_FRAME}([[:space:]]|$)" "$SERVICE_FILE"; } &&
        { [[ "$HAS_POLL" != true ]] || grep -Eq "^[[:space:]]*ExecStart=.*-download-poll-timeout[[:space:]]+${HCR_DOWNLOAD_POLL_TIMEOUT}([[:space:]]|$)" "$SERVICE_FILE"; } &&
        systemctl daemon-reload >/dev/null 2>&1; then
        echo -e "${GREEN}Tuning HCR aplicado: polling em ${HCR_DOWNLOAD_POLL_TIMEOUT} e frame em $((HCR_DOWNLOAD_FRAME / 1024)) KiB; unit anterior salva em ${BACKUP}.${NC}"
        return 0
    else
        cp -a -- "$BACKUP" "$SERVICE_FILE"
        systemctl daemon-reload >/dev/null 2>&1 || true
        return 1
    fi
}

hcr_apply_upload_frame_tuning() {
    local BINARY="$1" SERVICE_FILE="$2" HELP="" BACKUP=""

    [[ -x "$BINARY" && -f "$SERVICE_FILE" ]] || return 0
    HELP=$(timeout 5 "$BINARY" -h 2>&1 </dev/null) || true
    grep -q -- "-max-upload-frame" <<<"$HELP" || return 0
    grep -Eq '^[[:space:]]*ExecStart=.*hcr-server' "$SERVICE_FILE" || return 0
    grep -Eq "^[[:space:]]*ExecStart=.*-max-upload-frame[[:space:]]+${HCR_UPLOAD_FRAME}([[:space:]]|$)" "$SERVICE_FILE" && return 0

    BACKUP="${SERVICE_FILE}.bak.$(date +%Y%m%d-%H%M%S)"
    cp -a -- "$SERVICE_FILE" "$BACKUP" || return 1
    if grep -Eq '^[[:space:]]*ExecStart=.*max-upload-frame([=[:space:]]|$)' "$SERVICE_FILE"; then
        sed -i -E "/^[[:space:]]*ExecStart=.*hcr-server/ { s/(-{1,2}max-upload-frame)=([0-9]+)/\\1 ${HCR_UPLOAD_FRAME}/; s/(-{1,2}max-upload-frame)[[:space:]]+[0-9]+/\\1 ${HCR_UPLOAD_FRAME}/; }" "$SERVICE_FILE"
    else
        sed -i -E "/^[[:space:]]*ExecStart=.*hcr-server/ s/[[:space:]]*$/ -max-upload-frame ${HCR_UPLOAD_FRAME}/" "$SERVICE_FILE"
    fi
    if grep -Eq "^[[:space:]]*ExecStart=.*-max-upload-frame[[:space:]]+${HCR_UPLOAD_FRAME}([[:space:]]|$)" "$SERVICE_FILE" &&
        systemctl daemon-reload >/dev/null 2>&1; then
        echo -e "${GREEN}Limite de upload HCR aplicado: $((HCR_UPLOAD_FRAME / 1024)) KiB.${NC}"
        return 0
    fi
    cp -a -- "$BACKUP" "$SERVICE_FILE"
    systemctl daemon-reload >/dev/null 2>&1 || true
    return 1
}

hcr_apply_capacity_tuning() {
    local BINARY="$1" SERVICE_FILE="$2" HELP="" BACKUP="" HAS_CAPACITY=false

    [[ -x "$BINARY" && -f "$SERVICE_FILE" ]] || return 0
    HELP=$(timeout 5 "$BINARY" -h 2>&1 </dev/null) || true
    grep -q -- "-max-connections" <<<"$HELP" && HAS_CAPACITY=true
    grep -q -- "-max-sessions int" <<<"$HELP" && HAS_CAPACITY=true
    grep -q -- "-max-sessions-per-ip" <<<"$HELP" && HAS_CAPACITY=true
    [[ "$HAS_CAPACITY" == true ]] || return 0
    grep -Eq '^[[:space:]]*ExecStart=.*hcr-server' "$SERVICE_FILE" || return 0

    if grep -q -- "-max-connections" <<<"$HELP" && ! grep -Eq '^[[:space:]]*ExecStart=.*-max-connections[[:space:]]+4096([[:space:]]|$)' "$SERVICE_FILE"; then
        :
    elif grep -q -- "-max-sessions int" <<<"$HELP" && ! grep -Eq '^[[:space:]]*ExecStart=.*-max-sessions[[:space:]]+1024([[:space:]]|$)' "$SERVICE_FILE"; then
        :
    elif grep -q -- "-max-sessions-per-ip" <<<"$HELP" && ! grep -Eq '^[[:space:]]*ExecStart=.*-max-sessions-per-ip[[:space:]]+1024([[:space:]]|$)' "$SERVICE_FILE"; then
        :
    else
        return 0
    fi

    BACKUP="${SERVICE_FILE}.bak.$(date +%Y%m%d-%H%M%S)"
    cp -a -- "$SERVICE_FILE" "$BACKUP" || return 1
    if grep -q -- "-max-connections" <<<"$HELP"; then
        if grep -Eq '^[[:space:]]*ExecStart=.*-max-connections([=[:space:]]|$)' "$SERVICE_FILE"; then
            sed -i -E '/^[[:space:]]*ExecStart=.*hcr-server/ { s/(-{1,2}max-connections)=([0-9]+)/\1 4096/; s/(-{1,2}max-connections)[[:space:]]+[0-9]+/\1 4096/; }' "$SERVICE_FILE"
        else
            sed -i -E '/^[[:space:]]*ExecStart=.*hcr-server/ s/[[:space:]]*$/ -max-connections 4096/' "$SERVICE_FILE"
        fi
    fi
    if grep -q -- "-max-sessions int" <<<"$HELP"; then
        if grep -Eq '^[[:space:]]*ExecStart=.*-max-sessions([=[:space:]]|$)' "$SERVICE_FILE"; then
            sed -i -E '/^[[:space:]]*ExecStart=.*hcr-server/ { s/(-{1,2}max-sessions)=([0-9]+)/\1 1024/; s/(-{1,2}max-sessions)[[:space:]]+[0-9]+/\1 1024/; }' "$SERVICE_FILE"
        else
            sed -i -E '/^[[:space:]]*ExecStart=.*hcr-server/ s/[[:space:]]*$/ -max-sessions 1024/' "$SERVICE_FILE"
        fi
    fi
    if grep -q -- "-max-sessions-per-ip" <<<"$HELP"; then
        if grep -Eq '^[[:space:]]*ExecStart=.*-max-sessions-per-ip([=[:space:]]|$)' "$SERVICE_FILE"; then
            sed -i -E '/^[[:space:]]*ExecStart=.*hcr-server/ { s/(-{1,2}max-sessions-per-ip)=([0-9]+)/\1 1024/; s/(-{1,2}max-sessions-per-ip)[[:space:]]+[0-9]+/\1 1024/; }' "$SERVICE_FILE"
        else
            sed -i -E '/^[[:space:]]*ExecStart=.*hcr-server/ s/[[:space:]]*$/ -max-sessions-per-ip 1024/' "$SERVICE_FILE"
        fi
    fi
    if systemctl daemon-reload >/dev/null 2>&1; then
        echo -e "${GREEN}Limites HCR ajustados: 4096 conexões, 1024 sessões e 1024 sessões por origem.${NC}"
        return 0
    fi
    cp -a -- "$BACKUP" "$SERVICE_FILE"
    systemctl daemon-reload >/dev/null 2>&1 || true
    return 1
}

hcr_port_busy() {
    ss -lntH 2>/dev/null | awk '{print $4}' | grep -Eq "[:.]$1$"
}

hcr_restore_kernel_defaults() {
    local SYSCTL_FILE="/etc/sysctl.d/99-azpro-hcr.conf"

    [[ "$EUID" -eq 0 ]] || return 0
    rm -f -- "$SYSCTL_FILE"
    command -v sysctl >/dev/null 2>&1 || return 0
    # Evita que o tuning agressivo anterior continue ativo após a atualização.
    sysctl -w net.ipv4.tcp_mtu_probing=0 >/dev/null 2>&1 || true
    sysctl -w net.ipv4.tcp_keepalive_time=7200 >/dev/null 2>&1 || true
    sysctl -w net.ipv4.tcp_keepalive_intvl=75 >/dev/null 2>&1 || true
    sysctl -w net.ipv4.tcp_keepalive_probes=9 >/dev/null 2>&1 || true
    if sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null | grep -qw cubic; then
        sysctl -w net.ipv4.tcp_congestion_control=cubic >/dev/null 2>&1 || true
    fi
}

hcr_apply_ssh_keepalive() {
    local SSHD_CONFIG="/etc/ssh/sshd_config"
    local SSHD_DROPIN_DIR="/etc/ssh/sshd_config.d"
    local SSHD_DROPIN="${SSHD_DROPIN_DIR}/50-azpro-hcr-keepalive.conf"
    local SSHD_BIN SSH_UNIT="" HAD_DROPIN=0

    SSHD_BIN=$(command -v sshd) || {
        echo -e "${RED}sshd não encontrado; não foi possível ativar o keepalive SSH do HCR.${NC}" >&2
        return 1
    }
    if ! grep -Eq '^[[:space:]]*Include[[:space:]].*/etc/ssh/sshd_config\.d/\*' "$SSHD_CONFIG"; then
        echo -e "${RED}A configuração do sshd não inclui ${SSHD_DROPIN_DIR}; keepalive do HCR não aplicado.${NC}" >&2
        return 1
    fi

    mkdir -p "$SSHD_DROPIN_DIR" || return 1
    local BACKUP
    BACKUP=$(mktemp) || return 1
    if [[ -f "$SSHD_DROPIN" ]]; then
        HAD_DROPIN=1
        cp -a "$SSHD_DROPIN" "$BACKUP" || { rm -f "$BACKUP"; return 1; }
    else
        : > "$BACKUP"
    fi
    cat > "$SSHD_DROPIN" <<'EOF'
# Keep SSH application traffic flowing through HCR's 120-second idle window.
ClientAliveInterval 30
ClientAliveCountMax 6
EOF
    if ! "$SSHD_BIN" -t; then
        if (( HAD_DROPIN )); then cp -a "$BACKUP" "$SSHD_DROPIN"; else rm -f "$SSHD_DROPIN"; fi
        rm -f "$BACKUP"
        echo -e "${RED}Configuração inválida do sshd; keepalive HCR não aplicado.${NC}" >&2
        return 1
    fi
    if ! "$SSHD_BIN" -T 2>/dev/null | grep -qx 'clientaliveinterval 30' ||
        ! "$SSHD_BIN" -T 2>/dev/null | grep -qx 'clientalivecountmax 6'; then
        if (( HAD_DROPIN )); then cp -a "$BACKUP" "$SSHD_DROPIN"; else rm -f "$SSHD_DROPIN"; fi
        rm -f "$BACKUP"
        echo -e "${RED}O sshd não aplicou os valores de keepalive solicitados; configuração restaurada.${NC}" >&2
        return 1
    fi

    if systemctl is-active --quiet ssh.service 2>/dev/null; then
        SSH_UNIT="ssh.service"
    elif systemctl is-active --quiet sshd.service 2>/dev/null; then
        SSH_UNIT="sshd.service"
    fi
    if [[ -z "$SSH_UNIT" ]] || ! systemctl reload "$SSH_UNIT" >/dev/null 2>&1; then
        if (( HAD_DROPIN )); then cp -a "$BACKUP" "$SSHD_DROPIN"; else rm -f "$SSHD_DROPIN"; fi
        rm -f "$BACKUP"
        echo -e "${RED}Não foi possível recarregar o sshd; keepalive HCR não aplicado.${NC}" >&2
        return 1
    fi
    rm -f "$BACKUP"
    return 0
}

hcr_apply_session_config() {
    local DROPIN_DIR="/etc/systemd/system/${HCR_SERVICE}.d"
    local DROPIN_FILE="${DROPIN_DIR}/20-azpro-persistence.conf"

    [[ "$EUID" -eq 0 ]] || return 0
    mkdir -p "$DROPIN_DIR" || return 1
    cat > "$DROPIN_FILE" <<'EOF'
[Service]
# Requests a long idle timeout when supported by the installed HCR build.
Environment=HCR_SESSION_IDLE_TIMEOUT_SECONDS=86400
Environment=HCR_SESSION_IDLE_TIMEOUT=86400
Environment=HCR_IDLE_TIMEOUT_SECONDS=86400
Environment=HCR_KEEPALIVE_INTERVAL_SECONDS=20
# Não deixe o systemd encerrar uma sessão HCR longa por limite de runtime.
RuntimeMaxSec=infinity
TimeoutStartSec=infinity
EOF
    systemctl daemon-reload >/dev/null 2>&1 || return 1
    hcr_apply_ssh_keepalive || return 1
}

hcr_wait_listening() {
    local PORT="$1" TENTATIVAS="${2:-10}" I
    for ((I = 0; I < TENTATIVAS; I++)); do
        hcr_port_busy "$PORT" && return 0
        sleep 0.5
    done
    return 1
}

hcr_write_unit() {
    local BINARY="$1" ARGS="$2" SERVICE_FILE="${SYSTEMD_DIR}/${HCR_SERVICE}"

    cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=HCR Server - Porta ${HCR_PORT} (plain)
After=network.target
Conflicts=proxy-${HCR_PORT}.service
StartLimitIntervalSec=0

[Service]
Type=simple
ExecStart=${BINARY} ${ARGS}
Restart=always
RestartSec=2
RuntimeMaxSec=infinity
TimeoutStartSec=infinity
TimeoutStopSec=10
User=root
WorkingDirectory=${BYPASS_DIR}

[Install]
WantedBy=multi-user.target
EOF
}

# A instalação oficial do hcr-server pode ter sido criada por outra versão do
# instalador. O drop-in atualiza apenas a política de recuperação, sem
# substituir a unit existente nem mexer nos argumentos escolhidos pelo usuário.
hcr_install_restart_policy() {
    local DROPIN_DIR="${SYSTEMD_DIR}/${HCR_SERVICE}.d"
    local DROPIN_FILE="${DROPIN_DIR}/restart.conf"

    mkdir -p "$DROPIN_DIR" || return 1
    cat > "$DROPIN_FILE" <<'EOF'
[Unit]
StartLimitIntervalSec=0

[Service]
Restart=always
RestartSec=2
TimeoutStopSec=10
EOF
    systemctl daemon-reload >/dev/null 2>&1 || return 1
}

hcr_manage_binary() {
    local BINARY="" ANSWER=""

    clear
    show_banner
    echo ""
    box_top
    box_line "${WHITE}${BOLD}HCR SERVIDOR${NC}"
    box_mid
    if BINARY=$(hcr_binary_path); then
        box_line "Binário: ${BINARY}"
    else
        box_line "${YELLOW}Binário não instalado${NC}"
    fi
    box_bottom
    echo ""
    if [[ -n "$BINARY" ]]; then
        echo "Versão: $(hcr_binary_version "$BINARY")"
        [[ -n "$HCR_SOURCE_URL" ]] && echo "Fonte de atualização: ${HCR_SOURCE_URL}"
        echo ""
    elif [[ -z "$HCR_SOURCE_URL" ]]; then
        echo "A origem antiga do binário retorna 404 e não há uma fonte HTTPS configurada."
        echo "Instale o binário oficial em ${BYPASS_DIR}/hcr-server ou configure HCR_SOURCE_URL."
        read -r -p "Enter para continuar..." _
        return 1
    fi
    read -r -p "Baixar/atualizar o hcr-server oficial agora? (s/n): " ANSWER
    if ! is_yes "$ANSWER"; then
        return 0
    fi
    if [[ "$EUID" -ne 0 ]]; then
        echo -e "${RED}Execute o menu como root para instalar o servidor HCR.${NC}"
        read -r -p "Enter para continuar..." _
        return 1
    fi
    if ! hcr_install_binary; then
        read -r -p "Enter para continuar..." _
        return 1
    fi
    if systemctl is-active --quiet "$HCR_SERVICE" 2>/dev/null; then
        if systemctl restart "$HCR_SERVICE" >/dev/null 2>&1 && hcr_wait_listening "$HCR_PORT"; then
            echo -e "${GREEN}${HCR_SERVICE} reiniciado com o novo binário.${NC}"
        else
            echo -e "${RED}Falha ao reiniciar ${HCR_SERVICE}; confira: journalctl -u ${HCR_SERVICE} -n 50${NC}"
        fi
    fi
    read -r -p "Enter para continuar..." _
}

hcr_open_port() {
    local PORT="${HCR_PORT}" SERVICE="${HCR_SERVICE}" SERVICE_FILE="${SYSTEMD_DIR}/${HCR_SERVICE}"
    local BINARY="" ARGS="" ALT_ARGS="" ANSWER="" ATTEMPT="" ROLLBACK_FILE=""

    clear
    show_banner
    echo ""
    box_top
    box_line "${WHITE}${BOLD}HCR ABRIR PORTA${NC}"
    box_mid
    box_line "Transporte: plain (sem TLS)"
    box_line "Porta padrão: ${PORT}"
    box_line "Destino SSH: ${HCR_SSH_TARGET}"
    box_bottom
    echo ""

    if [[ "$EUID" -ne 0 ]]; then
        echo -e "${RED}Execute o menu como root para iniciar o servidor HCR.${NC}"
        read -r -p "Enter para continuar..." _
        return 1
    fi
    if ! command -v systemctl >/dev/null 2>&1; then
        echo -e "${RED}systemctl não encontrado; não foi possível iniciar o HCR.${NC}"
        read -r -p "Enter para continuar..." _
        return 1
    fi
    hcr_restore_kernel_defaults
    if [[ -e "$SERVICE_FILE" ]]; then
        if ! hcr_install_restart_policy; then
            echo -e "${YELLOW}Não foi possível atualizar a política de recuperação da unit existente.${NC}"
        fi
    fi
    hcr_apply_session_config || {
        echo -e "${RED}Não foi possível aplicar a configuração persistente do HCR.${NC}"
        read -r -p "Enter para continuar..." _
        return 1
    }
    if ! BINARY=$(hcr_ensure_binary); then
        read -r -p "Enter para continuar..." _
        return 1
    fi
    echo "Binário: ${BINARY}"

    if systemctl is-active --quiet "$SERVICE" 2>/dev/null; then
        ROLLBACK_FILE=$(mktemp "${SERVICE_FILE}.rollback.XXXXXX") || {
            echo -e "${RED}Não foi possível salvar a unit HCR antes do tuning.${NC}"
            read -r -p "Enter para continuar..." _
            return 1
        }
        cp -a -- "$SERVICE_FILE" "$ROLLBACK_FILE" || {
            rm -f -- "$ROLLBACK_FILE"
            echo -e "${RED}Não foi possível salvar a unit HCR antes do tuning.${NC}"
            read -r -p "Enter para continuar..." _
            return 1
        }
        if ! hcr_apply_download_frame_tuning "$BINARY" "$SERVICE_FILE"; then
            echo -e "${YELLOW}Não foi possível ajustar o tamanho dos blocos de download HCR; mantendo a configuração atual.${NC}"
        fi
        if ! hcr_apply_upload_frame_tuning "$BINARY" "$SERVICE_FILE"; then
            echo -e "${YELLOW}Não foi possível ajustar o tamanho dos blocos de upload HCR; mantendo a configuração atual.${NC}"
        fi
        if ! hcr_apply_capacity_tuning "$BINARY" "$SERVICE_FILE"; then
            echo -e "${YELLOW}Não foi possível ajustar os limites de sessões HCR; mantendo a configuração atual.${NC}"
        fi
        echo -e "${YELLOW}Aplicando configuração persistente do HCR e reiniciando uma vez...${NC}"
        if systemctl restart "$SERVICE" >/dev/null 2>&1 && hcr_wait_listening "$PORT"; then
            rm -f -- "$ROLLBACK_FILE"
            echo -e "${GREEN}HCR ativo com configuração persistente na porta ${PORT}.${NC}"
        else
            echo -e "${RED}O HCR não voltou a escutar a porta ${PORT}; restaurando a unit anterior.${NC}"
            if [[ -s "$ROLLBACK_FILE" ]]; then
                cp -a -- "$ROLLBACK_FILE" "$SERVICE_FILE"
                systemctl daemon-reload >/dev/null 2>&1 || true
                systemctl restart "$SERVICE" >/dev/null 2>&1 || true
                hcr_wait_listening "$PORT" 10 || true
            fi
            rm -f -- "$ROLLBACK_FILE"
        fi
        read -r -p "Enter para continuar..." _
        return 0
    fi

    if [[ -e "$SERVICE_FILE" ]]; then
        read -r -p "${SERVICE_FILE} já existe e está parado. Iniciar o serviço existente? (s/n): " ANSWER
        if is_yes "$ANSWER"; then
            hcr_apply_session_config || true
            if ! hcr_apply_download_frame_tuning "$BINARY" "$SERVICE_FILE"; then
                echo -e "${YELLOW}Não foi possível ajustar o tamanho dos blocos de download HCR; mantendo a configuração atual.${NC}"
            fi
            if ! hcr_apply_upload_frame_tuning "$BINARY" "$SERVICE_FILE"; then
                echo -e "${YELLOW}Não foi possível ajustar o tamanho dos blocos de upload HCR; mantendo a configuração atual.${NC}"
            fi
            if ! hcr_apply_capacity_tuning "$BINARY" "$SERVICE_FILE"; then
                echo -e "${YELLOW}Não foi possível ajustar os limites de sessões HCR; mantendo a configuração atual.${NC}"
            fi
            if systemctl start "$SERVICE" >/dev/null 2>&1 && hcr_wait_listening "$PORT"; then
                echo -e "${GREEN}HCR iniciado na porta ${PORT} usando a unit existente.${NC}"
            else
                echo -e "${RED}Não foi possível iniciar ${SERVICE}.${NC}"
                journalctl -u "$SERVICE" -n 20 --no-pager 2>/dev/null
            fi
        else
            echo -e "${YELLOW}Unit mantida sem alterações.${NC}"
        fi
        read -r -p "Enter para continuar..." _
        return 0
    fi

    if systemctl is-active --quiet "proxy-${PORT}.service" 2>/dev/null || hcr_port_busy "$PORT"; then
        echo -e "${RED}A porta ${PORT} já está em uso.${NC}"
        read -r -p "Enter para continuar..." _
        return 1
    fi

    ARGS=$(hcr_exec_args "$PORT" "$BINARY")
    ALT_ARGS=$(hcr_alternate_args "$ARGS" "$PORT")

    for ATTEMPT in "$ARGS" "$ALT_ARGS"; do
        [[ -n "$ATTEMPT" ]] || continue
        if ! hcr_write_unit "$BINARY" "$ATTEMPT"; then
            echo -e "${RED}Não foi possível escrever ${SERVICE_FILE}.${NC}"
            read -r -p "Enter para continuar..." _
            return 1
        fi
        if ! systemctl daemon-reload; then
            rm -f -- "$SERVICE_FILE"
            echo -e "${RED}Falha ao recarregar systemd; serviço HCR não iniciado.${NC}"
            read -r -p "Enter para continuar..." _
            return 1
        fi
        systemctl enable "$SERVICE" >/dev/null 2>&1 || true
        systemctl restart "$SERVICE" >/dev/null 2>&1 || true
        if systemctl is-active --quiet "$SERVICE" 2>/dev/null && hcr_wait_listening "$PORT"; then
            echo -e "${GREEN}HCR iniciado na porta ${PORT} com transporte plain (sem TLS).${NC}"
            echo "Comando: ${BINARY} ${ATTEMPT}"
            echo "Serviço: systemctl status ${SERVICE}"
            read -r -p "Enter para continuar..." _
            return 0
        fi
        echo -e "${YELLOW}Os argumentos \"${ATTEMPT}\" não subiram a porta ${PORT}; tentando o formato alternativo...${NC}"
        systemctl stop "$SERVICE" >/dev/null 2>&1 || true
    done

    echo -e "${RED}Falha ao iniciar ${SERVICE}.${NC}"
    journalctl -u "$SERVICE" -n 20 --no-pager 2>/dev/null
    systemctl disable --now "$SERVICE" >/dev/null 2>&1 || true
    rm -f -- "$SERVICE_FILE"
    systemctl daemon-reload >/dev/null 2>&1 || true
    read -r -p "Enter para continuar..." _
    return 1
}

configure_ports() {
    local ACTION LANGUAGE
    while true; do
        clear
        LANGUAGE="$(get_language)"
        show_banner
        echo ""
        box_top
        box_line "${WHITE}${BOLD}$(language_text open_port "$LANGUAGE")${NC}"
        box_mid
        box_line "${WHITE}[01]${NC} - ABRIR PORTA"
        box_line "${WHITE}[02]${NC} - HCR ABRIR PORTA (8880 / PLAIN)"
        box_line "${WHITE}[03]${NC} - HCR INSTALAR / ATUALIZAR SERVIDOR"
        box_mid
        box_line "${WHITE}[00]${NC} - $(language_text back "$LANGUAGE")"
        box_bottom
        echo ""
        read -r -p "$(language_text choose "$LANGUAGE") " ACTION
        case "$ACTION" in
            01|1) open_port ;;
            02|2) hcr_open_port ;;
            03|3) hcr_manage_binary ;;
            00|0|"") return ;;
            *) ;;
        esac
    done
}

open_xhttp() {
    local LANGUAGE="$(get_language)"
    clear
    show_banner
    echo ""
    box_top
    box_line "${WHITE}${BOLD}$(language_text xhttp_title "$LANGUAGE")${NC}"
    box_bottom
    echo ""
    read -r -p "$(language_text status_name_prompt "$LANGUAGE") " STATUS
    [[ -z "$STATUS" ]] && STATUS="@Epro"
    read -p "Porta SSH backend (Padrão: 22): " SSH_PORT
    [[ -z "$SSH_PORT" ]] && SSH_PORT="22"
    mkdir -p /opt/mpro
    # Um serviço já ativo não recebe os novos argumentos com `systemctl start`.
    # Pare-o antes de sobrescrever a unit para garantir que o status novo seja aplicado.
    if systemctl is-active --quiet "proxy-443.service" 2>/dev/null; then
        systemctl stop "proxy-443.service" || {
            echo -e "${RED}Não foi possível parar proxy-443.service; configuração não alterada.${NC}"
            read -r -p "Enter para continuar..." _
            return 1
        }
    fi
    if [ ! -f "/opt/mpro/cert.pem" ]; then
        openssl req -x509 -newkey rsa:2048 -keyout /opt/mpro/key.pem -out /opt/mpro/cert.pem -days 365 -nodes -subj "/CN=mpro" 2>/dev/null
    fi
    create_xhttp_service "443" "$STATUS" "$SSH_PORT"
    systemctl daemon-reload
    systemctl enable "proxy-443.service" 2>/dev/null
    if ! systemctl start "proxy-443.service" 2>/dev/null; then
        echo -e "${RED}Não foi possível iniciar proxy-443.service com o novo status.${NC}"
        read -r -p "Enter para continuar..." _
        return 1
    fi
    echo -e "${GREEN}Status HTTP aplicado: 200 ${STATUS}${NC}"
    sleep 2
    read -p "Enter pra continuar..."
}

open_integrated() {
    local LANGUAGE="$(get_language)"
    clear
    show_banner
    echo ""
    panel_top_color "$YELLOW"
    panel_line_color "$YELLOW" "${YELLOW}${BOLD}⚙ PROTOCOLO INTEGRADO${NC}"
    panel_line_color "$YELLOW" "${WHITE}Porta     :${NC} 8000"
    panel_line_color "$YELLOW" "${WHITE}Sub-rede  :${NC} 10.10.0.0/16"
    panel_line_color "$YELLOW" "${WHITE}Interface :${NC} tun0"
    panel_line_color "$YELLOW" "${WHITE}Protocolos:${NC} tcp:8000, udp:8000, quic:8001"
    panel_bottom_color "$YELLOW"
    echo ""
    read -p "$(language_text port_label "$LANGUAGE") (Enter para manter [8000]): " PORT
    [[ -z "$PORT" ]] && PORT="8000"
    read -p "$(language_text subnet_label "$LANGUAGE") CIDR (Enter para manter [10.10.0.0/16]): " SUBNET
    [[ -z "$SUBNET" ]] && SUBNET="10.10.0.0/16"
    read -p "$(language_text tun_label "$LANGUAGE") (Enter para manter [tun0]): " TUN
    [[ -z "$TUN" ]] && TUN="tun0"
    read -p "$(language_text enable_udp_prompt "$LANGUAGE") " ENABLE_UDP
    UDP_ARG=""
    is_yes "$ENABLE_UDP" && UDP_ARG="--udp"
    read -p "$(language_text enable_quic_prompt "$LANGUAGE") " ENABLE_QUIC
    QUIC_ARG=""
    if is_yes "$ENABLE_QUIC"; then
        read -p "$(language_text quic_port_prompt "$LANGUAGE") " QPORT
        [[ -z "$QPORT" ]] && QPORT="8001"
        QUIC_ARG="--quic --quic-port $QPORT"
    fi
    read -r -p "$(language_text status_http_prompt "$LANGUAGE") " STATUS
    [[ -z "$STATUS" ]] && STATUS="@Epro"
    mkdir -p /opt/mpro
    if [ ! -f "/opt/mpro/cert.pem" ]; then
        openssl req -x509 -newkey rsa:2048 -keyout /opt/mpro/key.pem -out /opt/mpro/cert.pem -days 365 -nodes -subj "/CN=mpro" 2>/dev/null
    fi
    cat > "${SYSTEMD_DIR}/proxy-integrated.service" << EOF
[Unit]
Description=Mpro Integrated
After=network.target
[Service]
Type=simple
ExecStart=${LKPROXY_INTEGRATED} -p ${PORT} -s ${STATUS} --tun ${TUN} --subnet ${SUBNET} ${UDP_ARG} ${QUIC_ARG}
Restart=on-failure
RestartSec=5
User=root
WorkingDirectory=/opt/mpro
[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable proxy-integrated.service 2>/dev/null
    systemctl start proxy-integrated.service 2>/dev/null
    sleep 2
    echo "Servidor protocolo iniciado com sucesso!"
    read -p "Pressione Enter para continuar..."
}

multiprotocol_flag_for_port() {
    printf '%s/multiprotocol-%s.enabled' "$BYPASS_DIR" "$1"
}

hcr_flag_for_port() {
    printf '%s/hcr-%s.enabled' "$BYPASS_DIR" "$1"
}

bhttp_flag_for_port() {
    printf '%s/bhttp-%s.enabled' "$BYPASS_DIR" "$1"
}

bhttp_independent_flag_for_port() {
    printf '%s/bhttp-independent-%s.enabled' "$BYPASS_DIR" "$1"
}

btun_independent_flag_for_port() {
    printf '%s/btun-independent-%s.enabled' "$BYPASS_DIR" "$1"
}

xhttp_independent_flag_for_port() {
    printf '%s/xhttp-independent-%s.enabled' "$BYPASS_DIR" "$1"
}

is_managed_numeric_port_service() {
    local SERVICE_FILE="$1"
    local SERVICE_NAME PORT
    SERVICE_NAME=$(basename "$SERVICE_FILE")
    PORT=${SERVICE_NAME#proxy-}
    PORT=${PORT%.service}
    [[ "$PORT" =~ ^[0-9]+$ ]] || return 1
    grep -Fq "ExecStart=${LKPROXY} " "$SERVICE_FILE"
}

toggle_port_multiprotocol() {
    local PORT="$1" SERVICE="proxy-${1}.service" FLAG CONFIRM="" PREVIOUS=false
    FLAG=$(multiprotocol_flag_for_port "$PORT")
    systemctl is-active --quiet "$SERVICE" 2>/dev/null || {
        echo -e "${RED}A porta ${PORT} não está mais ativa.${NC}"
        read -r -p "Enter para continuar..." _
        return 1
    }

    read -r -p "A porta ${PORT} será reiniciada e as conexões cairão. Continuar? (s/N): " CONFIRM
    is_yes "$CONFIRM" || return 0

    if ! mkdir -p "$BYPASS_DIR"; then
        echo -e "${RED}Não foi possível acessar ${BYPASS_DIR}.${NC}"
        read -r -p "Enter para continuar..." _
        return 1
    fi

    if [[ -f "$FLAG" ]]; then
        PREVIOUS=true
        rm -f -- "$FLAG" || return 1
    else
        touch "$FLAG" || {
            echo -e "${RED}Não foi possível ativar o multiprotocolo na porta ${PORT}.${NC}"
            read -r -p "Enter para continuar..." _
            return 1
        }
    fi

    if systemctl restart "$SERVICE" 2>/dev/null; then
        if [[ "$PREVIOUS" == true ]]; then
            echo -e "${YELLOW}Multiprotocolo desativado na porta ${PORT}.${NC}"
        else
            echo -e "${GREEN}Multiprotocolo ativado na porta ${PORT}; status HTTP configurado preservado.${NC}"
        fi
    else
        if [[ "$PREVIOUS" == true ]]; then
            touch "$FLAG"
        else
            rm -f -- "$FLAG"
        fi
        systemctl restart "$SERVICE" >/dev/null 2>&1 || true
        echo -e "${RED}Falha ao reiniciar ${SERVICE}; configuração anterior restaurada.${NC}"
    fi
    read -r -p "Enter para continuar..." _
}

configure_hcr_proxy_dependency() {
    local PORT="$1" ENABLED="$2"
    local DROPIN_DIR="${SYSTEMD_DIR}/proxy-${PORT}.service.d"
    local DROPIN_FILE="${DROPIN_DIR}/hcr-backend.conf"

    if [[ "$ENABLED" == true ]]; then
        mkdir -p "$DROPIN_DIR" || return 1
        cat > "$DROPIN_FILE" <<EOF
[Unit]
Requires=${HCR_SERVICE}
After=${HCR_SERVICE}
EOF
    else
        rm -f -- "$DROPIN_FILE"
        rmdir "$DROPIN_DIR" 2>/dev/null || true
    fi
    systemctl daemon-reload >/dev/null 2>&1
}

hcr_reconcile_proxy_dependencies() {
    local FLAG PORT
    for FLAG in "${BYPASS_DIR}"/hcr-*.enabled; do
        [[ -f "$FLAG" ]] || continue
        PORT=${FLAG##*/hcr-}
        PORT=${PORT%.enabled}
        [[ "$PORT" =~ ^[0-9]+$ ]] || continue
        [[ -f "${SYSTEMD_DIR}/proxy-${PORT}.service" ]] || continue
        configure_hcr_proxy_dependency "$PORT" true || true
    done
}

toggle_port_hcr() {
    local PORT="$1" SERVICE="proxy-${1}.service" FLAG PREVIOUS_HCR=false CONFIRM=""
    FLAG=$(hcr_flag_for_port "$PORT")
    systemctl is-active --quiet "$SERVICE" 2>/dev/null || {
        echo -e "${RED}A porta ${PORT} não está mais ativa.${NC}"
        read -r -p "Enter para continuar..." _
        return 1
    }

    read -r -p "Ativar/desativar HCR na porta ${PORT}? O serviço será reiniciado e as conexões atuais cairão. (s/N): " CONFIRM
    is_yes "$CONFIRM" || return 0
    mkdir -p "$BYPASS_DIR" || return 1

    [[ -f "$FLAG" ]] && PREVIOUS_HCR=true
    if [[ "$PREVIOUS_HCR" == true ]]; then
        rm -f -- "$FLAG" || return 1
        configure_hcr_proxy_dependency "$PORT" false || true
    else
        if ! systemctl is-active --quiet "$HCR_SERVICE" 2>/dev/null; then
            echo -e "${RED}O servidor HCR oficial (${HCR_SERVICE}, porta ${HCR_PORT}) precisa estar ativo.${NC}"
            read -r -p "Enter para continuar..." _
            return 1
        fi
        if ! touch "$FLAG"; then
            echo -e "${RED}Não foi possível gravar a configuração HCR da porta ${PORT}.${NC}"
            return 1
        fi
        if ! configure_hcr_proxy_dependency "$PORT" true; then
            rm -f -- "$FLAG"
            echo -e "${RED}Não foi possível vincular a porta ${PORT} ao serviço HCR.${NC}"
            return 1
        fi
    fi

    if systemctl restart "$SERVICE" 2>/dev/null; then
        if [[ "$PREVIOUS_HCR" == true ]]; then
            echo -e "${YELLOW}HCR desativado na porta ${PORT}; multiprotocolo não foi alterado.${NC}"
        else
            echo -e "${GREEN}HCR ativado somente na porta ${PORT}; multiprotocolo não foi alterado.${NC}"
        fi
    else
        if [[ "$PREVIOUS_HCR" == true ]]; then
            touch "$FLAG"
            configure_hcr_proxy_dependency "$PORT" true || true
        else
            rm -f -- "$FLAG"
            configure_hcr_proxy_dependency "$PORT" false || true
        fi
        systemctl restart "$SERVICE" >/dev/null 2>&1 || true
        echo -e "${RED}Falha ao reiniciar ${SERVICE}; configuração anterior restaurada.${NC}"
    fi
    read -r -p "Enter para continuar..." _
}

manage_hcr_support() {
    local ACTION SERVICE_FILE SERVICE_NAME PORT FLAG INDEX
    local -a ACTIVE_PORTS=()
    hcr_reconcile_proxy_dependencies
    while true; do
        ACTIVE_PORTS=()
        for SERVICE_FILE in "${SYSTEMD_DIR}"/proxy-*.service; do
            [[ -f "$SERVICE_FILE" ]] || continue
            is_managed_numeric_port_service "$SERVICE_FILE" || continue
            SERVICE_NAME=$(basename "$SERVICE_FILE")
            systemctl is-active --quiet "$SERVICE_NAME" 2>/dev/null || continue
            PORT=${SERVICE_NAME#proxy-}
            PORT=${PORT%.service}
            ACTIVE_PORTS+=("$PORT")
        done
        if ((${#ACTIVE_PORTS[@]} > 0)); then
            mapfile -t ACTIVE_PORTS < <(printf '%s\n' "${ACTIVE_PORTS[@]}" | sort -n)
        fi

        clear
        show_banner
        echo ""
        box_top
        box_line "${WHITE}${BOLD}SUPORTE HCR POR PORTA${NC}"
        box_mid
        box_line "HCR funciona em conjunto com a opção 7 ou IB."
        box_line "Com IB: HCR + BHTTP + protocolos da opção 1."
        if ((${#ACTIVE_PORTS[@]} == 0)); then
            box_line "${YELLOW}Nenhuma porta Xpro ativa.${NC}"
        else
            for ((INDEX=0; INDEX<${#ACTIVE_PORTS[@]}; INDEX++)); do
                PORT=${ACTIVE_PORTS[$INDEX]}
                FLAG=$(hcr_flag_for_port "$PORT")
                printf -v ACTION '%02d' "$((INDEX + 1))"
                if [[ -f "$FLAG" ]]; then
                    box_line "${WHITE}[${ACTION}]${NC} ${PORT} - ATIVAR HCR: ${GREEN}ON${NC}"
                else
                    box_line "${WHITE}[${ACTION}]${NC} ${PORT} - ATIVAR HCR: ${YELLOW}OFF${NC}"
                fi
            done
        fi
        box_mid
        box_line "${WHITE}[00]${NC} - VOLTAR"
        box_bottom
        echo ""
        read -r -p "Escolha a porta para alternar HCR (00 para voltar): " ACTION
        [[ "$ACTION" == "00" || "$ACTION" == "0" || -z "$ACTION" ]] && return
        if [[ "$ACTION" =~ ^[0-9]+$ ]] && ((10#$ACTION >= 1 && 10#$ACTION <= ${#ACTIVE_PORTS[@]})); then
            PORT=${ACTIVE_PORTS[$((10#$ACTION - 1))]}
            toggle_port_hcr "$PORT"
        fi
    done
}

toggle_port_bhttp() {
    local PORT="$1" SERVICE="proxy-${1}.service" FLAG MP_FLAG PREVIOUS_BHTTP=false CONFIRM=""
    FLAG=$(bhttp_flag_for_port "$PORT")
    MP_FLAG=$(multiprotocol_flag_for_port "$PORT")
    systemctl is-active --quiet "$SERVICE" 2>/dev/null || {
        echo -e "${RED}A porta ${PORT} não está mais ativa.${NC}"
        read -r -p "Enter para continuar..." _
        return 1
    }

    [[ -f "$FLAG" ]] && PREVIOUS_BHTTP=true
    if [[ "$PREVIOUS_BHTTP" != true && ! -f "$MP_FLAG" ]]; then
        echo -e "${YELLOW}Ative primeiro o multiprotocolo [7] na porta ${PORT}; o BHTTP funciona dentro da opção 7.${NC}"
        read -r -p "Enter para continuar..." _
        return 1
    fi
    read -r -p "Ativar/desativar BHTTP na porta ${PORT}? O serviço será reiniciado e as conexões atuais cairão. (s/N): " CONFIRM
    is_yes "$CONFIRM" || return 0
    mkdir -p "$BYPASS_DIR" || return 1

    if [[ "$PREVIOUS_BHTTP" == true ]]; then
        rm -f -- "$FLAG" || return 1
    else
        touch "$FLAG" || {
            echo -e "${RED}Não foi possível gravar a configuração BHTTP da porta ${PORT}.${NC}"
            return 1
        }
    fi

    if systemctl restart "$SERVICE" 2>/dev/null; then
        if [[ "$PREVIOUS_BHTTP" == true ]]; then
            echo -e "${YELLOW}BHTTP desativado na porta ${PORT}; HCR e multiprotocolo não foram alterados.${NC}"
        else
            echo -e "${GREEN}BHTTP ativado na porta ${PORT}; HCR e multiprotocolo não foram alterados.${NC}"
        fi
    else
        if [[ "$PREVIOUS_BHTTP" == true ]]; then
            touch "$FLAG"
        else
            rm -f -- "$FLAG"
        fi
        systemctl restart "$SERVICE" >/dev/null 2>&1 || true
        echo -e "${RED}Falha ao reiniciar ${SERVICE}; configuração anterior restaurada.${NC}"
    fi
    read -r -p "Enter para continuar..." _
}

manage_bhttp_support() {
    local ACTION SERVICE_FILE SERVICE_NAME PORT FLAG INDEX
    local -a ACTIVE_PORTS=()
    while true; do
        ACTIVE_PORTS=()
        for SERVICE_FILE in "${SYSTEMD_DIR}"/proxy-*.service; do
            [[ -f "$SERVICE_FILE" ]] || continue
            is_managed_numeric_port_service "$SERVICE_FILE" || continue
            SERVICE_NAME=$(basename "$SERVICE_FILE")
            systemctl is-active --quiet "$SERVICE_NAME" 2>/dev/null || continue
            PORT=${SERVICE_NAME#proxy-}
            PORT=${PORT%.service}
            ACTIVE_PORTS+=("$PORT")
        done
        if ((${#ACTIVE_PORTS[@]} > 0)); then
            mapfile -t ACTIVE_PORTS < <(printf '%s\n' "${ACTIVE_PORTS[@]}" | sort -n)
        fi

        clear
        show_banner
        echo ""
        box_top
        box_line "${WHITE}${BOLD}SUPORTE BHTTP POR PORTA${NC}"
        box_mid
        box_line "Ative o multiprotocolo [7] na mesma porta antes de habilitar o BHTTP."
        if ((${#ACTIVE_PORTS[@]} == 0)); then
            box_line "${YELLOW}Nenhuma porta Xpro ativa.${NC}"
        else
            for ((INDEX=0; INDEX<${#ACTIVE_PORTS[@]}; INDEX++)); do
                PORT=${ACTIVE_PORTS[$INDEX]}
                FLAG=$(bhttp_flag_for_port "$PORT")
                printf -v ACTION '%02d' "$((INDEX + 1))"
                if [[ -f "$FLAG" ]]; then
                    box_line "${WHITE}[${ACTION}]${NC} ${PORT} - ATIVAR BHTTP: ${GREEN}ON${NC}"
                else
                    box_line "${WHITE}[${ACTION}]${NC} ${PORT} - ATIVAR BHTTP: ${YELLOW}OFF${NC}"
                fi
            done
        fi
        box_mid
        box_line "${WHITE}[00]${NC} - VOLTAR"
        box_bottom
        echo ""
        read -r -p "Escolha a porta para alternar BHTTP (00 para voltar): " ACTION
        [[ "$ACTION" == "00" || "$ACTION" == "0" || -z "$ACTION" ]] && return
        if [[ "$ACTION" =~ ^[0-9]+$ ]] && ((10#$ACTION >= 1 && 10#$ACTION <= ${#ACTIVE_PORTS[@]})); then
            PORT=${ACTIVE_PORTS[$((10#$ACTION - 1))]}
            toggle_port_bhttp "$PORT"
        fi
    done
}

toggle_port_bhttp_independent() {
    local PORT="$1" SERVICE="proxy-${1}.service" FLAG PREVIOUS_IB=false CONFIRM=""
    FLAG=$(bhttp_independent_flag_for_port "$PORT")
    systemctl is-active --quiet "$SERVICE" 2>/dev/null || {
        echo -e "${RED}A porta ${PORT} não está mais ativa.${NC}"
        read -r -p "Enter para continuar..." _
        return 1
    }

    [[ -f "$FLAG" ]] && PREVIOUS_IB=true
    read -r -p "Ativar/desativar BHTTP independente (IB) na porta ${PORT}? O serviço será reiniciado e as conexões atuais cairão. (s/N): " CONFIRM
    is_yes "$CONFIRM" || return 0
    mkdir -p "$BYPASS_DIR" || return 1

    if [[ "$PREVIOUS_IB" == true ]]; then
        rm -f -- "$FLAG" || return 1
    else
        touch "$FLAG" || {
            echo -e "${RED}Não foi possível gravar a configuração IB da porta ${PORT}.${NC}"
            return 1
        }
    fi

    if systemctl restart "$SERVICE" 2>/dev/null; then
        if [[ "$PREVIOUS_IB" == true ]]; then
            echo -e "${YELLOW}BHTTP independente (IB) desativado na porta ${PORT}; HCR e multiprotocolo não foram alterados.${NC}"
        else
            echo -e "${GREEN}BHTTP independente (IB) ativado na porta ${PORT}; HCR e multiprotocolo não foram alterados.${NC}"
        fi
    else
        if [[ "$PREVIOUS_IB" == true ]]; then
            touch "$FLAG"
        else
            rm -f -- "$FLAG"
        fi
        systemctl restart "$SERVICE" >/dev/null 2>&1 || true
        echo -e "${RED}Falha ao reiniciar ${SERVICE}; configuração IB anterior restaurada.${NC}"
    fi
    read -r -p "Enter para continuar..." _
}

manage_bhttp_independent_support() {
    local ACTION SERVICE_FILE SERVICE_NAME PORT FLAG INDEX
    local -a ACTIVE_PORTS=()
    while true; do
        ACTIVE_PORTS=()
        for SERVICE_FILE in "${SYSTEMD_DIR}"/proxy-*.service; do
            [[ -f "$SERVICE_FILE" ]] || continue
            is_managed_numeric_port_service "$SERVICE_FILE" || continue
            SERVICE_NAME=$(basename "$SERVICE_FILE")
            systemctl is-active --quiet "$SERVICE_NAME" 2>/dev/null || continue
            PORT=${SERVICE_NAME#proxy-}
            PORT=${PORT%.service}
            ACTIVE_PORTS+=("$PORT")
        done
        if ((${#ACTIVE_PORTS[@]} > 0)); then
            mapfile -t ACTIVE_PORTS < <(printf '%s\n' "${ACTIVE_PORTS[@]}" | sort -n)
        fi

        clear
        show_banner
        echo ""
        box_top
        box_line "${WHITE}${BOLD}BHTTP INDEPENDENTE (IB) POR PORTA${NC}"
        box_mid
        box_line "Não ativa o multiprotocolo."
        box_line "HCR tem prioridade; BHTTP é reconhecido."
        box_line "Demais protocolos seguem a opção 1."
        if ((${#ACTIVE_PORTS[@]} == 0)); then
            box_line "${YELLOW}Nenhuma porta Xpro ativa.${NC}"
        else
            for ((INDEX=0; INDEX<${#ACTIVE_PORTS[@]}; INDEX++)); do
                PORT=${ACTIVE_PORTS[$INDEX]}
                FLAG=$(bhttp_independent_flag_for_port "$PORT")
                printf -v ACTION '%02d' "$((INDEX + 1))"
                if [[ -f "$FLAG" ]]; then
                    box_line "${WHITE}[${ACTION}]${NC} ${PORT} - BHTTP INDEPENDENTE (IB): ${GREEN}ON${NC}"
                else
                    box_line "${WHITE}[${ACTION}]${NC} ${PORT} - BHTTP INDEPENDENTE (IB): ${YELLOW}OFF${NC}"
                fi
            done
        fi
        box_mid
        box_line "${WHITE}[00]${NC} - VOLTAR"
        box_bottom
        echo ""
        read -r -p "Escolha a porta para alternar IB (00 para voltar): " ACTION
        [[ "$ACTION" == "00" || "$ACTION" == "0" || -z "$ACTION" ]] && return
        if [[ "$ACTION" =~ ^[0-9]+$ ]] && ((10#$ACTION >= 1 && 10#$ACTION <= ${#ACTIVE_PORTS[@]})); then
            PORT=${ACTIVE_PORTS[$((10#$ACTION - 1))]}
            toggle_port_bhttp_independent "$PORT"
        fi
    done
}

toggle_port_independent_feature() {
    local PORT="$1" FLAG="$2" LABEL="$3" SERVICE="proxy-${1}.service" PREVIOUS=false CONFIRM=""
    systemctl is-active --quiet "$SERVICE" 2>/dev/null || {
        echo -e "${RED}A porta ${PORT} não está mais ativa.${NC}"
        read -r -p "Enter para continuar..." _
        return 1
    }
    [[ -f "$FLAG" ]] && PREVIOUS=true
    read -r -p "Ativar/desativar ${LABEL} na porta ${PORT}? O serviço será reiniciado e as conexões atuais cairão. (s/N): " CONFIRM
    is_yes "$CONFIRM" || return 0
    mkdir -p "$BYPASS_DIR" || return 1

    if [[ "$PREVIOUS" == true ]]; then
        rm -f -- "$FLAG" || return 1
    else
        touch "$FLAG" || {
            echo -e "${RED}Não foi possível gravar a configuração ${LABEL} da porta ${PORT}.${NC}"
            return 1
        }
    fi

    if systemctl restart "$SERVICE" 2>/dev/null; then
        if [[ "$PREVIOUS" == true ]]; then
            echo -e "${YELLOW}${LABEL} desativado na porta ${PORT}; multiprotocolo não foi alterado.${NC}"
        else
            echo -e "${GREEN}${LABEL} ativado somente na porta ${PORT}; multiprotocolo não foi alterado.${NC}"
        fi
    else
        if [[ "$PREVIOUS" == true ]]; then touch "$FLAG"; else rm -f -- "$FLAG"; fi
        systemctl restart "$SERVICE" >/dev/null 2>&1 || true
        echo -e "${RED}Falha ao reiniciar ${SERVICE}; configuração anterior restaurada.${NC}"
    fi
    read -r -p "Enter para continuar..." _
}

manage_independent_port_feature() {
    local KIND="$1" LABEL="$2" ACTION SERVICE_FILE SERVICE_NAME PORT FLAG INDEX
    local -a ACTIVE_PORTS=()
    while true; do
        ACTIVE_PORTS=()
        for SERVICE_FILE in "${SYSTEMD_DIR}"/proxy-*.service; do
            [[ -f "$SERVICE_FILE" ]] || continue
            is_managed_numeric_port_service "$SERVICE_FILE" || continue
            SERVICE_NAME=$(basename "$SERVICE_FILE")
            systemctl is-active --quiet "$SERVICE_NAME" 2>/dev/null || continue
            PORT=${SERVICE_NAME#proxy-}
            PORT=${PORT%.service}
            ACTIVE_PORTS+=("$PORT")
        done
        if ((${#ACTIVE_PORTS[@]} > 0)); then
            mapfile -t ACTIVE_PORTS < <(printf '%s\n' "${ACTIVE_PORTS[@]}" | sort -n)
        fi

        clear
        show_banner
        echo ""
        box_top
        box_line "${WHITE}${BOLD}${LABEL} INDEPENDENTE POR PORTA${NC}"
        box_mid
        if [[ "$KIND" == "btun" ]]; then
            box_line "BTUN é túnel IP/TUN; encaminha o handshake a 127.0.0.1:7300."
            box_line "O servidor BTUN local deve estar ativo e com autenticação/rotas configuradas."
        else
            box_line "Ativa o modo SSH XHTTP sem exigir multiprotocolo [7]."
        fi
        if ((${#ACTIVE_PORTS[@]} == 0)); then
            box_line "${YELLOW}Nenhuma porta Xpro ativa.${NC}"
        else
            for ((INDEX=0; INDEX<${#ACTIVE_PORTS[@]}; INDEX++)); do
                PORT=${ACTIVE_PORTS[$INDEX]}
                if [[ "$KIND" == "btun" ]]; then FLAG=$(btun_independent_flag_for_port "$PORT"); else FLAG=$(xhttp_independent_flag_for_port "$PORT"); fi
                printf -v ACTION '%02d' "$((INDEX + 1))"
                if [[ -f "$FLAG" ]]; then
                    box_line "${WHITE}[${ACTION}]${NC} ${PORT} - ${LABEL}: ${GREEN}ON${NC}"
                else
                    box_line "${WHITE}[${ACTION}]${NC} ${PORT} - ${LABEL}: ${YELLOW}OFF${NC}"
                fi
            done
        fi
        box_mid
        box_line "${WHITE}[00]${NC} - VOLTAR"
        box_bottom
        echo ""
        read -r -p "Escolha a porta para alternar ${LABEL} (00 para voltar): " ACTION
        [[ "$ACTION" == "00" || "$ACTION" == "0" || -z "$ACTION" ]] && return
        if [[ "$ACTION" =~ ^[0-9]+$ ]] && ((10#$ACTION >= 1 && 10#$ACTION <= ${#ACTIVE_PORTS[@]})); then
            PORT=${ACTIVE_PORTS[$((10#$ACTION - 1))]}
            if [[ "$KIND" == "btun" ]]; then FLAG=$(btun_independent_flag_for_port "$PORT"); else FLAG=$(xhttp_independent_flag_for_port "$PORT"); fi
            toggle_port_independent_feature "$PORT" "$FLAG" "$LABEL"
        fi
    done
}

manage_multiprotocol() {
    local ACTION SERVICE_FILE SERVICE_NAME PORT FLAG HCR_FLAG BHTTP_FLAG IB_FLAG BTUN_FLAG XHTTP_FLAG INDEX LANGUAGE
    local -a ACTIVE_PORTS=()
    while true; do
        ACTIVE_PORTS=()
        for SERVICE_FILE in "${SYSTEMD_DIR}"/proxy-*.service; do
            [[ -f "$SERVICE_FILE" ]] || continue
            is_managed_numeric_port_service "$SERVICE_FILE" || continue
            SERVICE_NAME=$(basename "$SERVICE_FILE")
            systemctl is-active --quiet "$SERVICE_NAME" 2>/dev/null || continue
            PORT=${SERVICE_NAME#proxy-}
            PORT=${PORT%.service}
            ACTIVE_PORTS+=("$PORT")
        done
        if ((${#ACTIVE_PORTS[@]} > 0)); then
            mapfile -t ACTIVE_PORTS < <(printf '%s\n' "${ACTIVE_PORTS[@]}" | sort -n)
        fi

        clear
        LANGUAGE="$(get_language)"
        show_banner
        echo ""
        box_top
        box_line "${WHITE}${BOLD}$(language_text status "$LANGUAGE")${NC}"
        box_mid
        if ((${#ACTIVE_PORTS[@]} == 0)); then
            box_line "${YELLOW}$(language_text no_active "$LANGUAGE")${NC}"
        else
            for ((INDEX=0; INDEX<${#ACTIVE_PORTS[@]}; INDEX++)); do
                PORT=${ACTIVE_PORTS[$INDEX]}
                FLAG=$(multiprotocol_flag_for_port "$PORT")
                HCR_FLAG=$(hcr_flag_for_port "$PORT")
                BHTTP_FLAG=$(bhttp_flag_for_port "$PORT")
                IB_FLAG=$(bhttp_independent_flag_for_port "$PORT")
                BTUN_FLAG=$(btun_independent_flag_for_port "$PORT")
                XHTTP_FLAG=$(xhttp_independent_flag_for_port "$PORT")
                printf -v ACTION '%02d' "$((INDEX + 1))"
                if [[ -f "$FLAG" ]]; then
                    box_line "${WHITE}[${ACTION}]${NC} ${PORT} - M:${GREEN}ON${NC} HCR:$([[ -f "$HCR_FLAG" ]] && echo "${GREEN}ON${NC}" || echo "${YELLOW}OFF${NC}") B:$([[ -f "$BHTTP_FLAG" ]] && echo "${GREEN}ON${NC}" || echo "${YELLOW}OFF${NC}") IB:$([[ -f "$IB_FLAG" ]] && echo "${GREEN}ON${NC}" || echo "${YELLOW}OFF${NC}") BT:$([[ -f "$BTUN_FLAG" ]] && echo "${GREEN}ON${NC}" || echo "${YELLOW}OFF${NC}") X:$([[ -f "$XHTTP_FLAG" ]] && echo "${GREEN}ON${NC}" || echo "${YELLOW}OFF${NC}")"
                else
                    box_line "${WHITE}[${ACTION}]${NC} ${PORT} - M:${YELLOW}OFF${NC} HCR:$([[ -f "$HCR_FLAG" ]] && echo "${GREEN}ON${NC}" || echo "${YELLOW}OFF${NC}") B:$([[ -f "$BHTTP_FLAG" ]] && echo "${GREEN}ON${NC}" || echo "${YELLOW}OFF${NC}") IB:$([[ -f "$IB_FLAG" ]] && echo "${GREEN}ON${NC}" || echo "${YELLOW}OFF${NC}") BT:$([[ -f "$BTUN_FLAG" ]] && echo "${GREEN}ON${NC}" || echo "${YELLOW}OFF${NC}") X:$([[ -f "$XHTTP_FLAG" ]] && echo "${GREEN}ON${NC}" || echo "${YELLOW}OFF${NC}")"
                fi
            done
        fi
        box_mid
        box_line "${WHITE}[H]${NC} - ATIVAR/DESATIVAR HCR POR PORTA"
        box_line "${WHITE}[B]${NC} - BHTTP POR PORTA (COM OPÇÃO 7)"
        box_line "${WHITE}[IB]${NC} - BHTTP INDEPENDENTE POR PORTA"
        box_line "${WHITE}[BT]${NC} - BTUN INDEPENDENTE POR PORTA (TÚNEL TUN)"
        box_line "${WHITE}[X]${NC} - XHTTP SSH INDEPENDENTE POR PORTA"
        box_line "${WHITE}[00]${NC} - $(language_text back "$LANGUAGE")"
        box_bottom
        echo ""
        read -r -p "$(language_text select_port "$LANGUAGE") " ACTION
        [[ "$ACTION" == "00" || "$ACTION" == "0" || -z "$ACTION" ]] && return

        if [[ "$ACTION" == "h" || "$ACTION" == "H" ]]; then
            manage_hcr_support
            continue
        fi
        if [[ "$ACTION" == "b" || "$ACTION" == "B" ]]; then
            manage_bhttp_support
            continue
        fi
        if [[ "${ACTION,,}" == "ib" ]]; then
            manage_bhttp_independent_support
            continue
        fi
        if [[ "${ACTION,,}" == "bt" ]]; then
            manage_independent_port_feature btun "BTUN"
            continue
        fi
        if [[ "${ACTION,,}" == "x" ]]; then
            manage_independent_port_feature xhttp "XHTTP SSH"
            continue
        fi

        if [[ "$ACTION" =~ ^[0-9]+$ ]] && ((10#$ACTION >= 1 && 10#$ACTION <= ${#ACTIVE_PORTS[@]})); then
            PORT=${ACTIVE_PORTS[$((10#$ACTION - 1))]}
            toggle_port_multiprotocol "$PORT"
        fi
    done
}

restart_port() {
    local SERVICE_FILE SERVICE NAME LABEL CHOICE INDEX=0 SELECTED="" LANGUAGE
    local -a ACTIVE_SERVICES=() ACTIVE_LABELS=()

    while true; do
        ACTIVE_SERVICES=()
        ACTIVE_LABELS=()
        for SERVICE_FILE in "${SYSTEMD_DIR}"/proxy-*.service; do
            [[ -f "$SERVICE_FILE" ]] || continue
            SERVICE=$(basename "$SERVICE_FILE")
            systemctl is-active --quiet "$SERVICE" 2>/dev/null || continue
            NAME=${SERVICE#proxy-}
            NAME=${NAME%.service}
            case "$NAME" in
                integrated) LABEL="INTEGRADO" ;;
                443) LABEL="XHTTP (443)" ;;
                *) LABEL="PORTA ${NAME}" ;;
            esac
            ACTIVE_SERVICES+=("$SERVICE")
            ACTIVE_LABELS+=("$LABEL")
        done
        if systemctl is-active --quiet "$HCR_SERVICE" 2>/dev/null; then
            ACTIVE_SERVICES+=("$HCR_SERVICE")
            ACTIVE_LABELS+=("HCR (${HCR_PORT})")
        fi

        clear
        LANGUAGE="$(get_language)"
        show_banner
        echo ""
        box_top
        box_line "${WHITE}${BOLD}$(language_text restart_title "$LANGUAGE")${NC}"
        box_mid
        if ((${#ACTIVE_SERVICES[@]} == 0)); then
            box_line "${YELLOW}$(language_text no_active "$LANGUAGE")${NC}"
        else
            for ((INDEX=0; INDEX<${#ACTIVE_SERVICES[@]}; INDEX++)); do
                printf -v CHOICE '%02d' "$((INDEX + 1))"
                box_line "${WHITE}[${CHOICE}]${NC} - ${ACTIVE_LABELS[$INDEX]}"
            done
        fi
        box_mid
        box_line "${WHITE}[00]${NC} - $(language_text back "$LANGUAGE")"
        box_bottom
        echo ""
        read -r -p "$(language_text choose_port_restart "$LANGUAGE") " CHOICE
        [[ "$CHOICE" == "00" || "$CHOICE" == "0" || -z "$CHOICE" ]] && return

        if [[ "$CHOICE" =~ ^[0-9]+$ ]] && ((10#$CHOICE >= 1 && 10#$CHOICE <= ${#ACTIVE_SERVICES[@]})); then
            SELECTED=${ACTIVE_SERVICES[$((10#$CHOICE - 1))]}
            if systemctl restart "$SELECTED" 2>/dev/null; then
                echo -e "${GREEN}${ACTIVE_LABELS[$((10#$CHOICE - 1))]} reiniciado!${NC}"
            else
                echo -e "${RED}Não foi possível reiniciar ${SELECTED}.${NC}"
            fi
            read -r -p "Enter para continuar..." _
        else
            echo -e "${RED}Opção inválida.${NC}"
            sleep 1
        fi
    done
}

close_service() {
    local SERVICE="$1"
    local SERVICE_FILE="${SYSTEMD_DIR}/${SERVICE}"
    if ! systemctl stop "$SERVICE" 2>/dev/null; then
        echo -e "${RED}Não foi possível parar ${SERVICE}; arquivo mantido.${NC}"
        read -r -p "Enter para continuar..." _
        return 1
    fi
    systemctl disable "$SERVICE" 2>/dev/null || true
    rm -f "$SERVICE_FILE"
    if [[ "$SERVICE" =~ ^proxy-([0-9]+)\.service$ ]]; then
        local PORT="${BASH_REMATCH[1]}"
        rm -f -- "$(multiprotocol_flag_for_port "$PORT")" \
            "$(hcr_flag_for_port "$PORT")" "$(bhttp_flag_for_port "$PORT")" \
            "$(bhttp_independent_flag_for_port "$PORT")" \
            "$(btun_independent_flag_for_port "$PORT")" \
            "$(xhttp_independent_flag_for_port "$PORT")"
        rm -f -- "${SYSTEMD_DIR}/proxy-${PORT}.service.d/hcr-backend.conf"
        rmdir "${SYSTEMD_DIR}/proxy-${PORT}.service.d" 2>/dev/null || true
    fi
    systemctl daemon-reload
    echo -e "${GREEN}${SERVICE} fechado!${NC}"
    read -r -p "Enter para continuar..." _
}

close_port() {
    local SERVICE_FILE SERVICE NAME LABEL CHOICE INDEX=0 SELECTED="" LANGUAGE
    local -a ACTIVE_SERVICES=() ACTIVE_LABELS=()

    while true; do
        ACTIVE_SERVICES=()
        ACTIVE_LABELS=()
        for SERVICE_FILE in "${SYSTEMD_DIR}"/proxy-*.service; do
            [[ -f "$SERVICE_FILE" ]] || continue
            SERVICE=$(basename "$SERVICE_FILE")
            systemctl is-active --quiet "$SERVICE" 2>/dev/null || continue
            NAME=${SERVICE#proxy-}
            NAME=${NAME%.service}
            case "$NAME" in
                integrated) LABEL="INTEGRADO" ;;
                443) LABEL="XHTTP (443)" ;;
                *) LABEL="PORTA ${NAME}" ;;
            esac
            ACTIVE_SERVICES+=("$SERVICE")
            ACTIVE_LABELS+=("$LABEL")
        done
        if systemctl is-active --quiet "$HCR_SERVICE" 2>/dev/null; then
            ACTIVE_SERVICES+=("$HCR_SERVICE")
            ACTIVE_LABELS+=("HCR (${HCR_PORT})")
        fi

        clear
        LANGUAGE="$(get_language)"
        show_banner
        echo ""
        box_top
        box_line "${WHITE}${BOLD}$(language_text close_title "$LANGUAGE")${NC}"
        box_mid
        if ((${#ACTIVE_SERVICES[@]} == 0)); then
            box_line "${YELLOW}$(language_text no_active "$LANGUAGE")${NC}"
        else
            for ((INDEX=0; INDEX<${#ACTIVE_SERVICES[@]}; INDEX++)); do
                printf -v CHOICE '%02d' "$((INDEX + 1))"
                box_line "${WHITE}[${CHOICE}]${NC} - ${ACTIVE_LABELS[$INDEX]}"
            done
        fi
        box_mid
        box_line "${WHITE}[00]${NC} - $(language_text back "$LANGUAGE")"
        box_bottom
        echo ""
        read -r -p "$(language_text choose_port_close "$LANGUAGE") " CHOICE
        [[ "$CHOICE" == "00" || "$CHOICE" == "0" || -z "$CHOICE" ]] && return
        if [[ "$CHOICE" =~ ^[0-9]+$ ]] && ((10#$CHOICE >= 1 && 10#$CHOICE <= ${#ACTIVE_SERVICES[@]})); then
            SELECTED=${ACTIVE_SERVICES[$((10#$CHOICE - 1))]}
            close_service "$SELECTED"
        else
            echo -e "${RED}Opção inválida.${NC}"
            sleep 1
        fi
    done
}

manage_special_service() {
    local TITLE="$1"
    local SERVICE="$2"
    local OPEN_FUNCTION="$3"
    local ACTION

    while true; do
        clear
        show_banner
        echo ""
        panel_top_color "$AQUA"
        panel_line_color "$AQUA" "${AQUA}${BOLD}${TITLE}${NC}"
        panel_line_color "$AQUA" "${WHITE}01${NC}  Abrir / configurar"
        panel_line_color "$AQUA" "${YELLOW}02${NC}  Reiniciar porta"
        panel_line_color "$AQUA" "${RED}03${NC}  Fechar porta"
        panel_mid_color "$AQUA"
        panel_line_color "$AQUA" "${WHITE}00${NC}  Voltar"
        panel_bottom_color "$AQUA"
        echo ""
        read -r -p "Escolha uma opção: " ACTION

        case "$ACTION" in
            01|1)
                "$OPEN_FUNCTION"
                ;;
            02|2)
                if systemctl restart "$SERVICE" 2>/dev/null; then
                    echo -e "${GREEN}${TITLE} reiniciado!${NC}"
                else
                    echo -e "${RED}Não foi possível reiniciar ${SERVICE}.${NC}"
                fi
                read -r -p "Enter para continuar..." _
                ;;
            03|3)
                systemctl stop "$SERVICE" 2>/dev/null
                systemctl disable "$SERVICE" 2>/dev/null
                rm -f "${SYSTEMD_DIR}/${SERVICE}"
                systemctl daemon-reload
                echo -e "${GREEN}${TITLE} fechado!${NC}"
                read -r -p "Enter para continuar..." _
                ;;
            00|0)
                return
                ;;
            *)
                ;;
        esac
    done
}

run_update_step() {
    local LABEL="$1"; shift
    local LOG_FILE PID RESULT FRAME=0
    local -a FRAMES=('|' '/' '-' '\\')
    LOG_FILE=$(mktemp /tmp/azpro-update-step.XXXXXX.log) || return 1

    "$@" >"$LOG_FILE" 2>&1 &
    PID=$!
    while kill -0 "$PID" 2>/dev/null; do
        printf '\r\033[2K  %s [%s]' "$LABEL" "${FRAMES[$FRAME]}"
        FRAME=$(((FRAME + 1) % ${#FRAMES[@]}))
        sleep 0.15
    done
    wait "$PID"
    RESULT=$?
    if [[ "$RESULT" -eq 0 ]]; then
        printf '\r\033[2K  %s [✔]\n' "$LABEL"
    else
        printf '\r\033[2K  %s [✘]\n' "$LABEL"
        sed -n '1,80p' "$LOG_FILE"
    fi
    rm -f "$LOG_FILE"
    return "$RESULT"
}

language_menu() {
    local CURRENT="pt-BR" CHOICE NEW_LANGUAGE LANGUAGE
    [[ -f "$LANGUAGE_FILE" ]] && CURRENT=$(cat "$LANGUAGE_FILE")

    while true; do
        clear
        LANGUAGE="$(get_language)"
        show_banner
        echo ""
        box_top
        box_line "${CYAN}${BOLD}MUDAR IDIOMA / CHANGE LANGUAGE${NC}"
        box_mid
        if [[ "$CURRENT" == "pt-BR" ]]; then
            box_line "${WHITE}1 • Português (Brasil)${NC} ${LIGHT_GREEN}(atual)${NC}"
        else
            box_line "${WHITE}1 • Português (Brasil)${NC}"
        fi
        if [[ "$CURRENT" == "en" ]]; then
            box_line "${WHITE}2 • English${NC} ${LIGHT_GREEN}(current)${NC}"
        else
            box_line "${WHITE}2 • English${NC}"
        fi
        if [[ "$CURRENT" == "es" ]]; then
            box_line "${WHITE}3 • Español${NC} ${LIGHT_GREEN}(actual)${NC}"
        else
            box_line "${WHITE}3 • Español${NC}"
        fi
        box_mid
        if [[ "$LANGUAGE" == "en" ]]; then
            box_line "${RED}0 • Back${NC}"
        elif [[ "$LANGUAGE" == "es" ]]; then
            box_line "${RED}0 • Volver${NC}"
        else
            box_line "${RED}0 • Voltar${NC}"
        fi
        box_bottom
        echo ""
        if [[ "$LANGUAGE" == "en" ]]; then
            read -r -p "Choose an option [0-3]: " CHOICE
        elif [[ "$LANGUAGE" == "es" ]]; then
            read -r -p "Seleccione una opción [0-3]: " CHOICE
        else
            read -r -p "Selecione uma opção [0-3]: " CHOICE
        fi

        case "$CHOICE" in
            1) NEW_LANGUAGE="pt-BR" ;;
            2) NEW_LANGUAGE="en" ;;
            3) NEW_LANGUAGE="es" ;;
            0|"") return ;;
            *) continue ;;
        esac

        mkdir -p "$BYPASS_DIR"
        printf '%s\n' "$NEW_LANGUAGE" > "$LANGUAGE_FILE"
        CURRENT="$NEW_LANGUAGE"
    done
}

update_from_github() {
    local CONFIRM="" UPDATE_SCRIPT="" UPDATE_RESULT=0 LANGUAGE="$(get_language)"
    clear
    show_banner
    echo ""
    box_top
    box_line "${WHITE}${BOLD}$(language_text update_title "$LANGUAGE")${NC}"
    box_mid
    box_line "$(language_text update_rebuild "$LANGUAGE")"
    box_line "$(language_text update_restart "$LANGUAGE")"
    box_line "$(language_text update_reload "$LANGUAGE")"
    box_bottom
    echo ""
    read -r -p "$(language_text update_confirm "$LANGUAGE") " CONFIRM
    is_yes "$CONFIRM" || return

    if [[ "$EUID" -ne 0 ]]; then
        echo -e "${RED}Execute o menu como root para atualizar.${NC}"
        read -r -p "Enter para continuar..." _
        return
    fi
    if ! command -v curl >/dev/null 2>&1; then
        echo -e "${RED}curl não está instalado; não foi possível buscar a atualização.${NC}"
        read -r -p "Enter para continuar..." _
        return
    fi

    UPDATE_SCRIPT=$(mktemp /tmp/azpro-update.XXXXXX.sh) || {
        echo -e "${RED}Não foi possível criar arquivo temporário.${NC}"
        read -r -p "Enter para continuar..." _
        return
    }
    if ! run_update_step "Baixando instalador do GitHub" curl -fsSL --connect-timeout 15 --max-time 60 \
        "https://raw.githubusercontent.com/CT40-77/Axpro/main/install.sh" \
        -o "$UPDATE_SCRIPT"; then
        rm -f "$UPDATE_SCRIPT"
        echo -e "${RED}Falha ao baixar o instalador. Nada foi atualizado.${NC}"
        read -r -p "Enter para continuar..." _
        return
    fi

    if ! run_update_step "Validando fonte do instalador" grep -q 'REPO_URL="https://github.com/CT40-77/Axpro.git"' "$UPDATE_SCRIPT"; then
        rm -f "$UPDATE_SCRIPT"
        echo -e "${RED}O arquivo baixado não passou na validação do repositório.${NC}"
        read -r -p "Enter para continuar..." _
        return
    fi

    run_update_step "Atualizando binários e serviços" bash "$UPDATE_SCRIPT"
    UPDATE_RESULT=$?
    rm -f "$UPDATE_SCRIPT"
    if [[ $UPDATE_RESULT -eq 0 ]]; then
        echo -e "${AQUA}Atualização concluída.${NC}"
    else
        echo -e "${RED}A atualização falhou; confira as mensagens acima.${NC}"
    fi
    read -r -p "Enter para voltar ao menu..." _
    if [[ $UPDATE_RESULT -eq 0 && -x /opt/mpro/menu ]]; then
        exec bash /opt/mpro/menu
    fi
}

remove_owned_link() {
    local LINK="$1"
    local TARGET="$2"
    local CURRENT
    [[ -L "$LINK" ]] || return 0
    CURRENT=$(readlink -- "$LINK") || return 0
    [[ "$CURRENT" == "$TARGET" ]] && rm -f -- "$LINK"
}

uninstall_proxy() {
    local CONFIRM SERVICE_FILE SERVICE STATE BIN FAILED=0 LANGUAGE="$(get_language)"
    local -a OWNED_SERVICES=()
    local -a BINARIES=("$LKPROXY" "$LKPROXY_XHTTP" "$LKPROXY_INTEGRATED" "/opt/mpro/proxy-websocket")

    clear
    show_banner
    echo ""
    box_top
    box_line "${RED}${BOLD}$(language_text uninstall_title "$LANGUAGE")${NC}"
    box_mid
    box_line "$(language_text uninstall_desc1 "$LANGUAGE")"
    box_line "$(language_text uninstall_desc2 "$LANGUAGE")"
    box_line "$(language_text uninstall_desc3 "$LANGUAGE")"
    box_mid
    echo ""

    if [[ "$EUID" -ne 0 ]]; then
        echo -e "${RED}Execute xpro como root para desinstalar.${NC}"
        read -r -p "Enter para voltar..." _
        return 1
    fi
    if ! command -v systemctl >/dev/null 2>&1; then
        echo -e "${RED}systemctl não encontrado; nada foi removido.${NC}"
        read -r -p "Enter para voltar..." _
        return 1
    fi

    echo -e "${YELLOW}Para desinstalar o proxy, digite: s${NC}"
    echo -e "${YELLOW}Para cancelar a desinstalação, digite: n${NC}"
    read -r -p "Escolha (s/n): " CONFIRM
    if ! is_yes "$CONFIRM"; then
        echo -e "${YELLOW}Desinstalação cancelada.${NC}"
        read -r -p "Enter para voltar..." _
        return 0
    fi

    for SERVICE_FILE in "${SYSTEMD_DIR}"/proxy-*.service; do
        [[ -f "$SERVICE_FILE" ]] || continue
        if grep -Eq '^[[:space:]]*ExecStart=.*/opt/mpro/(proxy|proxy-xhttp|proxy-integrated|proxy-websocket)([[:space:]]|$)' "$SERVICE_FILE"; then
            OWNED_SERVICES+=("$(basename "$SERVICE_FILE")")
        fi
    done
    for SERVICE_FILE in "${SYSTEMD_DIR}"/hcr-*.service; do
        [[ -f "$SERVICE_FILE" ]] || continue
        if grep -Eq '^[[:space:]]*ExecStart=.*/opt/mpro/hcr-server([[:space:]]|$)' "$SERVICE_FILE"; then
            OWNED_SERVICES+=("$(basename "$SERVICE_FILE")")
        fi
    done

    for SERVICE in "${OWNED_SERVICES[@]}"; do
        systemctl stop "$SERVICE" >/dev/null 2>&1 || true
        STATE=$(systemctl show --property=ActiveState --value "$SERVICE" 2>/dev/null) || STATE="unknown"
        case "$STATE" in
            inactive|failed) ;;
            *)
                echo -e "${RED}${SERVICE} não parou com segurança (estado: ${STATE}); binários mantidos.${NC}"
                FAILED=1
                ;;
        esac
    done
    if [[ "$FAILED" -ne 0 ]]; then
        read -r -p "Resolva os serviços ativos e tente novamente. Enter para voltar..." _
        return 1
    fi

    for SERVICE in "${OWNED_SERVICES[@]}"; do
        if ! systemctl disable "$SERVICE" >/dev/null 2>&1; then
            echo -e "${RED}Falha ao desabilitar ${SERVICE}; arquivos do proxy foram mantidos.${NC}"
            read -r -p "Enter para voltar..." _
            return 1
        fi
    done
    for SERVICE in "${OWNED_SERVICES[@]}"; do
        rm -f -- "${SYSTEMD_DIR}/${SERVICE}"
    done
    if ! systemctl daemon-reload; then
        echo -e "${RED}Falha ao recarregar systemd; arquivos do proxy foram mantidos.${NC}"
        read -r -p "Enter para voltar..." _
        return 1
    fi

    for BIN in "${BINARIES[@]}"; do
        pkill -f "^${BIN}([[:space:]]|$)" >/dev/null 2>&1 || true
    done
    sleep 1
    for BIN in "${BINARIES[@]}"; do
        if pgrep -f "^${BIN}([[:space:]]|$)" >/dev/null 2>&1; then
            echo -e "${RED}Ainda há um processo ${BIN} ativo; arquivos do proxy foram mantidos.${NC}"
            read -r -p "Enter para voltar..." _
            return 1
        fi
    done

    remove_owned_link "/usr/local/bin/xpro" "/opt/mpro/menu"
    remove_owned_link "/usr/local/bin/azpro" "/opt/mpro/menu"
    remove_owned_link "/usr/local/bin/wzpro" "/opt/mpro/menu"
    remove_owned_link "/usr/local/bin/wspro" "/opt/mpro/menu"
    remove_owned_link "/usr/local/bin/mpro" "/opt/mpro/menu"
    remove_owned_link "/usr/local/bin/mpro-xhttp" "$LKPROXY_XHTTP"
    remove_owned_link "/usr/local/bin/mpro-integrated" "$LKPROXY_INTEGRATED"
    rm -f -- "${BYPASS_DIR}"/bypass-http-ssh-*.enabled \
        "${BYPASS_DIR}"/multiprotocol-*.enabled \
        "${BYPASS_DIR}"/hcr-*.enabled \
        "${BYPASS_DIR}"/bhttp-*.enabled \
        "${BYPASS_DIR}"/bhttp-independent-*.enabled \
        "${BYPASS_DIR}"/btun-independent-*.enabled \
        "${BYPASS_DIR}"/xhttp-independent-*.enabled
    if ! rm -f -- "$LKPROXY" "$LKPROXY_XHTTP" "$LKPROXY_INTEGRATED" \
        "/opt/mpro/proxy-websocket" "/opt/mpro/menu" "/opt/mpro/cert.pem" \
        "/opt/mpro/key.pem" "$LEGACY_MULTIPROTOCOL_FLAG" "${BYPASS_DIR}/hcr-server"; then
        echo -e "${RED}Falha ao remover alguns arquivos; revise /opt/mpro.${NC}"
        read -r -p "Enter para voltar..." _
        return 1
    fi
    rm -rf -- "/var/cache/azpro/cargo-target" "/var/cache/wzpro/cargo-target"
    rmdir /var/cache/azpro /var/cache/wzpro 2>/dev/null || true
    rmdir /opt/mpro 2>/dev/null || true

    echo -e "${GREEN}Xpro desinstalado. SSH e dependências do sistema foram preservados.${NC}"
    echo -e "${YELLOW}Arquivos não reconhecidos em /opt/mpro, se houver, foram preservados.${NC}"
    sleep 3
    exit 0
}

panel_value() {
    local VALUE="$1" FALLBACK="$2"
    [[ -n "$VALUE" ]] && printf '%s' "$VALUE" || printf '%s' "$FALLBACK"
}

panel_os() {
    if [[ -r /etc/os-release ]]; then
        . /etc/os-release
        printf '%s' "${PRETTY_NAME:-Linux}"
    else
        printf 'Linux'
    fi
}

panel_ip() {
    local IP=""
    IP=$(hostname -I 2>/dev/null | tr ' ' '\n' | awk '$0 !~ /^169\.254\./ && NF {print; exit}')
    [[ "$IP" =~ ^[0-9a-fA-F:.]+$ ]] || IP=""
    if [[ -z "$IP" ]] && command -v curl >/dev/null 2>&1; then
        IP=$(curl -4fsS --max-time 1 https://api.ipify.org 2>/dev/null || true)
    fi
    panel_value "$IP" "não detectado"
}

panel_cpu() {
    local LOAD CORES PERCENT
    LOAD=$(awk '{print $1}' /proc/loadavg 2>/dev/null)
    CORES=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)
    PERCENT=$(awk -v loadavg="${LOAD:-0}" -v cores="${CORES:-1}" 'BEGIN {
        value=(loadavg / cores) * 100; if (value < 0) value=0; if (value > 100) value=100; printf "%.1f", value
    }')
    awk -v value="$PERCENT" 'BEGIN {
        filled=int(value/10); printf "[";
        for (i=1; i<=10; i++) printf (i<=filled ? "█" : "░");
        printf "] %.1f%%", value;
    }'
}

panel_ram() {
    awk '/MemTotal:/ {total=$2} /MemAvailable:/ {available=$2} END {
        if (total > 0) {
            percent=(1 - available / total) * 100; used_mb=(total - available) / 1024; total_mb=total / 1024;
            filled=int(percent / 10); printf "[";
            for (i=1; i<=10; i++) printf (i<=filled ? "█" : "░");
            printf "] %.0f%% (%d/%d MB)", percent, used_mb, total_mb;
        } else print "[░░░░░░░░░░] n/d"
    }' /proc/meminfo 2>/dev/null
}

panel_users() {
    local CREATED ONLINE
    CREATED=$(awk -F: '$7 !~ /(nologin|false)$/ {n++} END {print n+0}' /etc/passwd 2>/dev/null)
    ONLINE=$(who 2>/dev/null | wc -l | tr -d ' ')
    printf '%s criados | %s online' "$CREATED" "$ONLINE"
}

btun_port_in_use() {
    local PORT="$1"
    ss -H -lntu 2>/dev/null | awk -v port="$PORT" '{
        address=$5
        sub(/^.*:/, "", address)
        if (address == port) found=1
    } END { exit found ? 0 : 1 }'
}

btun_configured_port() {
    local CONFIG="/etc/btun/server.env"
    [[ -r "$CONFIG" ]] || return 1
    awk -F= '$1 == "BTUN_TCP_LISTEN" {
        value=$2
        sub(/^.*:/, "", value)
        if (value ~ /^[0-9]+$/) print value
        exit
    }' "$CONFIG"
}

btun_next_free_port() {
    local PORT
    for PORT in 7300 17300 27300 37300 47300 57300; do
        if ! btun_port_in_use "$PORT"; then
            printf '%s' "$PORT"
            return 0
        fi
    done
    return 1
}

btun_set_config_value() {
    local KEY="$1" VALUE="$2" CONFIG="/etc/btun/server.env"
    if grep -qE "^${KEY}=" "$CONFIG"; then
        sed -i "s|^${KEY}=.*|${KEY}=${VALUE}|" "$CONFIG"
    else
        printf '%s=%s\n' "$KEY" "$VALUE" >> "$CONFIG"
    fi
}

btun_detect_go_version() {
    local DETECTED
    DETECTED=$(go version 2>/dev/null | awk '{print $3}')
    if [[ -z "$DETECTED" ]]; then
        DETECTED=$(go env GOVERSION 2>/dev/null || true)
    fi
    printf '%s' "$DETECTED"
}

btun_ensure_go_toolchain() {
    local GO_VERSION GO_MAJOR GO_MINOR GO_ARCH GO_META GO_ARCHIVE GO_SHA256 GO_RELEASE
    local GO_TMP GO_HOME

    GO_VERSION=$(btun_detect_go_version)
    if [[ "$GO_VERSION" =~ ^go([0-9]+)\.([0-9]+) ]]; then
        GO_MAJOR=${BASH_REMATCH[1]}
        GO_MINOR=${BASH_REMATCH[2]}
        if (( GO_MAJOR > 1 || (GO_MAJOR == 1 && GO_MINOR >= 21) )); then
            return 0
        fi
        echo -e "${YELLOW}Go ${GO_VERSION} é antigo; instalarei uma versão oficial compatível em /opt/azpro-go, sem substituir o Go do sistema.${NC}"
    else
        echo -e "${YELLOW}Não consegui detectar um Go compatível; instalarei uma versão oficial em /opt/azpro-go.${NC}"
    fi

    case "$(uname -m)" in
        x86_64|amd64) GO_ARCH="amd64" ;;
        aarch64|arm64) GO_ARCH="arm64" ;;
        *)
            echo -e "${RED}Arquitetura não suportada para o Go oficial: $(uname -m).${NC}"
            return 1
            ;;
    esac

    GO_TMP=$(mktemp -d /tmp/azpro-go-toolchain.XXXXXX) || {
        echo -e "${RED}Não foi possível criar diretório temporário para o Go.${NC}"
        return 1
    }
    if ! curl -fsSL --connect-timeout 15 --max-time 90 "https://go.dev/dl/?mode=json" -o "${GO_TMP}/releases.json"; then
        echo -e "${RED}Falha ao consultar os metadados oficiais de download do Go.${NC}"
        rm -rf -- "$GO_TMP"
        return 1
    fi
    GO_META=$(python3 - "${GO_TMP}/releases.json" "$GO_ARCH" <<'PY'
import json
import re
import sys

with open(sys.argv[1], encoding="utf-8") as source:
    releases = json.load(source)
arch = sys.argv[2]
for release in releases:
    if release.get("stable") is not True:
        continue
    version = release.get("version", "")
    for item in release.get("files", []):
        filename = item.get("filename", "")
        checksum = item.get("sha256", "")
        if (item.get("os") == "linux" and item.get("arch") == arch
                and item.get("kind") == "archive"
                and re.fullmatch(r"go1\.\d+\.\d+", version)
                and re.fullmatch(r"go1\.\d+\.\d+\.linux-(amd64|arm64)\.tar\.gz", filename)
                and re.fullmatch(r"[0-9a-fA-F]{64}", checksum)):
            print(filename, checksum, version)
            raise SystemExit(0)
raise SystemExit("no stable official Linux archive found")
PY
    ) || GO_META=""
    if [[ -z "$GO_META" ]]; then
        echo -e "${RED}Não encontrei um arquivo Linux estável do Go com checksum válido.${NC}"
        rm -rf -- "$GO_TMP"
        return 1
    fi
    read -r GO_ARCHIVE GO_SHA256 GO_RELEASE <<< "$GO_META"

    echo "Baixando ${GO_RELEASE} (${GO_ARCH}) do site oficial do Go..."
    if ! curl -fsSL --connect-timeout 15 --max-time 300 "https://go.dev/dl/${GO_ARCHIVE}" -o "${GO_TMP}/${GO_ARCHIVE}"; then
        echo -e "${RED}Falha ao baixar o arquivo oficial ${GO_ARCHIVE}.${NC}"
        rm -rf -- "$GO_TMP"
        return 1
    fi
    if ! printf '%s  %s\n' "$GO_SHA256" "${GO_TMP}/${GO_ARCHIVE}" | sha256sum --check --status; then
        echo -e "${RED}O SHA-256 do arquivo Go não confere; download descartado.${NC}"
        rm -rf -- "$GO_TMP"
        return 1
    fi

    GO_HOME="/opt/azpro-go/${GO_RELEASE}"
    if [[ ! -x "${GO_HOME}/bin/go" ]]; then
        mkdir -p /opt/azpro-go || {
            echo -e "${RED}Não foi possível criar /opt/azpro-go.${NC}"
            rm -rf -- "$GO_TMP"
            return 1
        }
        if ! tar -xzf "${GO_TMP}/${GO_ARCHIVE}" -C "$GO_TMP" || [[ ! -x "${GO_TMP}/go/bin/go" ]]; then
            echo -e "${RED}Falha ao extrair o arquivo oficial do Go.${NC}"
            rm -rf -- "$GO_TMP"
            return 1
        fi
        rm -rf -- "$GO_HOME"
        if ! mv -- "${GO_TMP}/go" "$GO_HOME"; then
            echo -e "${RED}Não foi possível instalar ${GO_RELEASE} em ${GO_HOME}.${NC}"
            rm -rf -- "$GO_TMP"
            return 1
        fi
    fi
    rm -rf -- "$GO_TMP"
    export GOROOT="$GO_HOME"
    export PATH="${GO_HOME}/bin:${PATH}"
    GO_VERSION=$("${GO_HOME}/bin/go" version 2>/dev/null | awk '{print $3}')
    if [[ ! "$GO_VERSION" =~ ^go([0-9]+)\.([0-9]+) ]]; then
        echo -e "${RED}Não foi possível validar o Go instalado em ${GO_HOME}.${NC}"
        return 1
    fi
    GO_MAJOR=${BASH_REMATCH[1]}
    GO_MINOR=${BASH_REMATCH[2]}
    if (( GO_MAJOR < 1 || (GO_MAJOR == 1 && GO_MINOR < 21) )); then
        echo -e "${RED}A versão oficial detectada (${GO_VERSION}) continua abaixo de Go 1.21.${NC}"
        return 1
    fi
    echo -e "${GREEN}Go ${GO_VERSION} pronto para o build BTUN; a versão do sistema foi preservada.${NC}"
}

manage_btun_server() {
    local ANSWER PACKAGE DEFAULT_PORT CURRENT_PORT SELECTED_PORT
    local BUILD_DIR CONFIG="/etc/btun/server.env" UFW_ACTIVE=false
    local -a REQUIRED_PACKAGES=(curl git build-essential libpam0g-dev pkg-config iproute2 iptables python3 ca-certificates)
    local -a MISSING_PACKAGES=()

    clear
    show_banner
    echo ""
    box_top
    box_line "${WHITE}${BOLD}SERVIDOR BTUN (TCP/UDP)${NC}"
    box_mid
    box_line "Instala e inicia o BTUN direto; BHTTP/XHTTP são opcionais."
    box_line "O instalador não para serviços existentes."
    box_bottom
    echo ""

    if [[ "$EUID" -ne 0 ]]; then
        echo -e "${RED}Execute o menu como root para instalar o BTUN.${NC}"
        read -r -p "Enter para continuar..." _
        return 1
    fi
    if systemctl is-active --quiet btun-protocol.service 2>/dev/null; then
        CURRENT_PORT=$(btun_configured_port || true)
        echo -e "${GREEN}BTUN já está ativo na porta ${CURRENT_PORT:-7300}/TCP+UDP.${NC}"
        systemctl --no-pager --full status btun-protocol.service 2>/dev/null | sed -n '1,8p'
        read -r -p "Enter para voltar..." _
        return 0
    fi
    if [[ ! -c /dev/net/tun ]]; then
        echo -e "${RED}/dev/net/tun não está disponível nesta VPS; habilite TUN no provedor.${NC}"
        read -r -p "Enter para continuar..." _
        return 1
    fi
    read -r -p "Compilar, instalar e ativar o servidor BTUN agora? (s/N): " ANSWER
    is_yes "$ANSWER" || return 0

    if ! command -v apt-get >/dev/null 2>&1; then
        echo -e "${RED}Este instalador automático requer apt-get (Debian/Ubuntu).${NC}"
        read -r -p "Enter para continuar..." _
        return 1
    fi
    for PACKAGE in "${REQUIRED_PACKAGES[@]}"; do
        if [[ "$(dpkg-query -W -f='${db:Status-Status}' "$PACKAGE" 2>/dev/null || true)" != "installed" ]]; then
            MISSING_PACKAGES+=("$PACKAGE")
        fi
    done
    if ((${#MISSING_PACKAGES[@]} > 0)); then
        echo "Instalando dependências: ${MISSING_PACKAGES[*]}"
        if ! apt-get update || ! DEBIAN_FRONTEND=noninteractive apt-get install -y "${MISSING_PACKAGES[@]}"; then
            echo -e "${RED}Falha ao instalar dependências do BTUN.${NC}"
            read -r -p "Enter para continuar..." _
            return 1
        fi
    fi
    if ! btun_ensure_go_toolchain; then
        echo -e "${RED}Não foi possível preparar Go 1.21+; o BTUN não será compilado.${NC}"
        read -r -p "Enter para continuar..." _
        return 1
    fi
    export CGO_ENABLED=1

    CURRENT_PORT=$(btun_configured_port || true)
    if [[ -n "$CURRENT_PORT" ]] && ! btun_port_in_use "$CURRENT_PORT"; then
        DEFAULT_PORT="$CURRENT_PORT"
    else
        DEFAULT_PORT=$(btun_next_free_port) || {
            echo -e "${RED}Não encontrei uma porta livre na lista padrão; libere uma porta e tente novamente.${NC}"
            read -r -p "Enter para continuar..." _
            return 1
        }
    fi
    if [[ -n "$CURRENT_PORT" ]] && btun_port_in_use "$CURRENT_PORT"; then
        echo -e "${YELLOW}A porta BTUN configurada (${CURRENT_PORT}) está ocupada; não vou parar o serviço que a utiliza.${NC}"
    fi
    while true; do
        read -r -p "Porta BTUN TCP/UDP [${DEFAULT_PORT}]: " SELECTED_PORT
        SELECTED_PORT=${SELECTED_PORT:-$DEFAULT_PORT}
        if [[ "$SELECTED_PORT" =~ ^[0-9]{1,5}$ ]] && (( 10#$SELECTED_PORT >= 1 && 10#$SELECTED_PORT <= 65535 )); then
            if btun_port_in_use "$SELECTED_PORT"; then
                echo -e "${RED}A porta ${SELECTED_PORT} já está ocupada; escolha outra.${NC}"
                continue
            fi
            break
        fi
        echo -e "${RED}Informe uma porta numérica entre 1 e 65535.${NC}"
    done

    BUILD_DIR=$(mktemp -d /tmp/azpro-btun-install.XXXXXX) || {
        echo -e "${RED}Não foi possível criar diretório temporário de build.${NC}"
        read -r -p "Enter para continuar..." _
        return 1
    }
    echo "Baixando Axpro e compilando os componentes BTUN..."
    if ! git clone --depth 1 --branch main "https://github.com/CT40-77/Axpro.git" "${BUILD_DIR}/Axpro"; then
        echo -e "${RED}Falha ao baixar o repositório Axpro. Arquivos temporários: ${BUILD_DIR}${NC}"
        read -r -p "Enter para continuar..." _
        return 1
    fi
    if ! (cd "${BUILD_DIR}/Axpro/btun-server" && ./build-stack.sh); then
        echo -e "${RED}A compilação BTUN falhou. Arquivos temporários: ${BUILD_DIR}${NC}"
        read -r -p "Enter para continuar..." _
        return 1
    fi
    if ! "${BUILD_DIR}/Axpro/btun-server/deploy/btun/install.sh"; then
        echo -e "${RED}A instalação BTUN falhou; confira os avisos de units existentes.${NC}"
        read -r -p "Enter para continuar..." _
        return 1
    fi
    rm -rf -- "$BUILD_DIR"

    if [[ -f "$CONFIG" ]]; then
        cp -a -- "$CONFIG" "${CONFIG}.bak.$(date +%Y%m%d-%H%M%S)" || {
            echo -e "${RED}Não foi possível salvar backup de ${CONFIG}.${NC}"
            read -r -p "Enter para continuar..." _
            return 1
        }
    fi
    btun_set_config_value BTUN_TCP_LISTEN "0.0.0.0:${SELECTED_PORT}"
    btun_set_config_value BTUN_UDP_LISTEN "0.0.0.0:${SELECTED_PORT}"
    chmod 0600 "$CONFIG"

    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q '^Status: active'; then
        UFW_ACTIVE=true
        if ! ufw allow "${SELECTED_PORT}/tcp" || ! ufw allow "${SELECTED_PORT}/udp"; then
            echo -e "${RED}Não foi possível abrir a porta no UFW; o BTUN não será iniciado.${NC}"
            read -r -p "Enter para continuar..." _
            return 1
        fi
    fi

    if ! systemctl enable --now btun-protocol.service btun-routing.service; then
        echo -e "${RED}Falha ao iniciar o BTUN. Últimos logs:${NC}"
        journalctl -u btun-protocol.service -n 40 --no-pager 2>/dev/null || true
        read -r -p "Enter para continuar..." _
        return 1
    fi
    sleep 1
    if ! systemctl is-active --quiet btun-protocol.service || ! btun_port_in_use "$SELECTED_PORT"; then
        echo -e "${RED}O serviço foi solicitado, mas não confirmou o listener em ${SELECTED_PORT}; confira journalctl.${NC}"
        journalctl -u btun-protocol.service -n 40 --no-pager 2>/dev/null || true
        read -r -p "Enter para continuar..." _
        return 1
    fi
    echo -e "${GREEN}BTUN ativo em ${SELECTED_PORT}/TCP e ${SELECTED_PORT}/UDP.${NC}"
    echo "No painel do app, use servidor=IP desta VPS, porta=${SELECTED_PORT}, protocolo=TCP ou UDP."
    if [[ "$UFW_ACTIVE" == true ]]; then
        echo "Regras UFW TCP/UDP aplicadas."
    else
        echo -e "${YELLOW}Confirme também a liberação TCP/UDP ${SELECTED_PORT} no firewall do provedor/VPS.${NC}"
    fi
    read -r -p "Enter para voltar ao menu..." _
}

panel_service_state() {
    local LABEL="$1" SERVICE="$2" STATE COLOR
    if systemctl is-active --quiet "$SERVICE" 2>/dev/null; then
        STATE="ON"; COLOR="$LIGHT_GREEN"
    else
        STATE="OFF"; COLOR="$RED"
    fi
    printf '%-8s: %b%-3s%b' "$LABEL" "$COLOR" "$STATE" "$NC"
}

panel_proxy_state() {
    local STATE="OFF"
    if has_active_azpro_service; then STATE="ON"; fi
    printf '%-8s: %b%-3s%b' "PROXY" "$([[ "$STATE" == ON ]] && echo "$LIGHT_GREEN" || echo "$RED")" "$STATE" "$NC"
}

panel_multi_state() {
    local STATE="OFF"
    if has_any_multiprotocol_enabled; then STATE="ON"; fi
    printf '%-8s: %b%-3s%b' "MULTI" "$([[ "$STATE" == ON ]] && echo "$LIGHT_GREEN" || echo "$RED")" "$STATE" "$NC"
}

panel_ports_plain() {
    local SERVICE_FILE NAME PORTS=""
    for SERVICE_FILE in "${SYSTEMD_DIR}"/proxy-*.service; do
        [[ -f "$SERVICE_FILE" ]] || continue
        NAME=$(basename "$SERVICE_FILE" .service | sed 's/^proxy-//')
        systemctl is-active --quiet "proxy-${NAME}.service" 2>/dev/null || continue
        PORTS+="${PORTS:+, }${NAME}"
    done
    systemctl is-active --quiet "$HCR_SERVICE" 2>/dev/null && PORTS+="${PORTS:+, }HCR:${HCR_PORT}"
    if systemctl is-active --quiet btun-protocol.service 2>/dev/null; then
        local BTUN_PORT
        BTUN_PORT=$(btun_configured_port || true)
        PORTS+="${PORTS:+, }BTUN:${BTUN_PORT:-7300}"
    fi
    panel_value "$PORTS" "nenhuma"
}

show_panel_group() {
    local TITLE="$1" COLOR="$2"
    box_line "${COLOR}${BOLD}${TITLE}${NC}"
}

panel_top_color() {
    local COLOR="$1"
    printf '%b╭' "$COLOR"; printf '─%.0s' $(seq 1 $((BOX_WIDTH + 2))); printf '╮%b\n' "$NC"
}

panel_mid_color() {
    local COLOR="$1"
    printf '%b├' "$COLOR"; printf '─%.0s' $(seq 1 $((BOX_WIDTH + 2))); printf '┤%b\n' "$NC"
}

panel_bottom_color() {
    local COLOR="$1"
    printf '%b╰' "$COLOR"; printf '─%.0s' $(seq 1 $((BOX_WIDTH + 2))); printf '╯%b\n' "$NC"
}

panel_line_color() {
    local COLOR="$1" CONTENT="$2" VISIBLE PAD
    VISIBLE=$(strip_len "$CONTENT")
    PAD=$((BOX_WIDTH - VISIBLE)); (( PAD < 0 )) && PAD=0
    printf '%b│%b %b' "$COLOR" "$NC" "$CONTENT"
    printf '%*s' "$PAD" ''
    printf ' %b│%b\n' "$COLOR" "$NC"
}

show_menu() {
    local LANGUAGE="$(get_language)" DOMAIN HOST
    HOST=$(hostname -s 2>/dev/null || echo "azpro")
    DOMAIN=$(hostname -f 2>/dev/null || true)
    [[ "$DOMAIN" == "$HOST" ]] && DOMAIN="não configurado"
    clear

    show_banner
    echo ""
    panel_top_color "$AQUA"
    panel_line_color "$AQUA" "${AQUA}${BOLD}▣ INFORMAÇÕES DA VPS${NC}"
    panel_line_color "$AQUA" "${WHITE}OS       :${NC} $(panel_os)"
    panel_line_color "$AQUA" "${WHITE}HOST     :${NC} ${HOST}"
    panel_line_color "$AQUA" "${WHITE}IP       :${NC} $(panel_ip)"
    panel_line_color "$AQUA" "${WHITE}DOMÍNIO  :${NC} ${DOMAIN}"
    panel_line_color "$AQUA" "${WHITE}CPU USAGE:${NC} $(panel_cpu)"
    panel_line_color "$AQUA" "${WHITE}RAM      :${NC} $(panel_ram)"
    panel_line_color "$AQUA" "${WHITE}USUÁRIOS :${NC} $(panel_users)"
    panel_bottom_color "$AQUA"
    echo ""

    panel_top_color "$AQUA"
    panel_line_color "$AQUA" "${AQUA}${BOLD}⚙ GESTÃO DE PORTAS E SERVIÇOS${NC}"
    panel_line_color "$AQUA" "${WHITE}01${NC}  ${GREEN}Configurar / abrir portas${NC}"
    panel_line_color "$AQUA" "${WHITE}02${NC}  ${GREEN}Fechar porta aberta${NC}"
    panel_line_color "$AQUA" "${WHITE}03${NC}  ${GREEN}Reiniciar porta${NC}"
    panel_line_color "$AQUA" "${WHITE}04${NC}  ${GREEN}XHTTP + túnel SSL${NC}"
    panel_line_color "$AQUA" "${WHITE}05${NC}  ${GREEN}BTUN - instalar / ativar TCP+UDP${NC}"
    panel_mid_color "$AQUA"
    panel_line_color "$AQUA" "${YELLOW}${BOLD}⚙ PAINEL E CONFIGURAÇÕES${NC}"
    panel_line_color "$AQUA" "${WHITE}06${NC}  ${GREEN}Atualizar pelo GitHub${NC}"
    panel_line_color "$AQUA" "${WHITE}07${NC}  ${GREEN}Multiprotocolo + Status + HCR + BHTTP/IB${NC}"
    panel_line_color "$AQUA" "${WHITE}09${NC}  ${GREEN}Idioma do painel${NC}"
    panel_bottom_color "$AQUA"
    echo ""

    panel_top_color "$CYAN"
    panel_line_color "$CYAN" "${CYAN}${BOLD}▣ STATUS DOS SERVIÇOS${NC}"
    panel_line_color "$CYAN" "$(panel_service_state SSH ssh.service)  $(panel_service_state HCR "$HCR_SERVICE")"
    panel_line_color "$CYAN" "$(panel_proxy_state)  $(panel_multi_state)"
    panel_line_color "$CYAN" "$(panel_service_state BTUN btun-protocol.service)  $(panel_service_state XHTTP proxy-443.service)"
    panel_line_color "$CYAN" "$(panel_service_state INTEGR proxy-integrated.service)"
    panel_line_color "$CYAN" "${WHITE}PORTAS   :${NC} $(panel_ports_plain)"
    panel_bottom_color "$CYAN"
    echo ""

    panel_top_color "$RED"
    panel_line_color "$RED" "${RED}08  Lixeira  Desinstalar Xpro${NC}"
    panel_line_color "$RED" "${WHITE}00  Sair do painel${NC}"
    panel_bottom_color "$RED"
    echo ""
    echo -ne "${MAGENTA}›${NC} $(language_text choose "$LANGUAGE") ${LIGHT_GREEN}"
}

migrate_legacy_multiprotocol_state

 # Reaplica drop-ins HCR de portas já habilitadas após atualização ou reboot.
hcr_reconcile_proxy_dependencies

while true; do
    show_menu
    read -r OPTION
    OPTION=$(printf '%s' "$OPTION" | tr -d '\r' | sed 's/[[:space:]]//g')
    case $OPTION in
        01|1) configure_ports ;;
        02|2) close_port ;;
        03|3) restart_port ;;
        04|4) manage_special_service "XHTTP + SSL TUNNEL" "proxy-443.service" open_xhttp ;;
        05|5) manage_btun_server ;;
        06|6) update_from_github ;;
        07|7) manage_multiprotocol ;;
        08|8) uninstall_proxy ;;
        09|9) language_menu ;;
        00|0) echo "👋 Saindo..."; exit 0 ;;
        *) sleep 1 ;;
    esac
done
