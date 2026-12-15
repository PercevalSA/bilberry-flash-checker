#!/usr/bin/env bash

function SSH() {
    ssh -o StrictHostKeyChecking=no -i "$HOME"/.ssh/prod_key -q bilberry@192.168.0.5 "$@"
}

function configure_kea() {

KEA_CONFIG="/etc/kea/kea-dhcp4.conf"
ETH_INTERFACE="$1"
GATEWAY_ADDR="$2"

python3 - "$KEA_CONFIG" "$ETH_INTERFACE" "$GATEWAY_ADDR" <<'PY'
import json
import re
import sys

config_file = sys.argv[1]
interface = sys.argv[2]
gateway = sys.argv[3]

with open(config_file, "r") as f:
    content = f.read()

# Remove JSON comments (Kea supports JSON comments)
content = re.sub(r"(?m)^\s*//.*$", "", content)
config = json.loads(content)

config["Dhcp4"]["interfaces-config"]["interfaces"] = [interface]

subnet = config["Dhcp4"]["subnet4"][0]
subnet["subnet"] = "192.168.0.0/24"
subnet["pools"] = [{"pool": "192.168.0.5 - 192.168.0.5"}]
for option in subnet["option-data"]:
    if option["name"] == "routers":
        option["data"] = gateway

config["Dhcp4"]["valid-lifetime"] = 60
config["Dhcp4"]["min-valid-lifetime"] = 60
config["Dhcp4"]["max-valid-lifetime"] = 60

with open(config_file, "w") as f:
    json.dump(config, f, indent=4)
PY
}

USE_NETPLAN=false
NETWORK_CONFIG_METHOD=""
NETPLAN_CONFIG_FILE=""
ACTIVE_NETWORK_INTERFACE=""
ACTIVE_NETWORK_ADDRESS=""
ACTIVE_NM_CONNECTION_UUID=""
ACTIVE_NM_TEMP_CONNECTION_NAME=""
ACTIVE_NM_TEMP_CONNECTION_UUID=""

function configure_interface_address() {
    local interface="$1"
    local address="$2"
    local python_status

    if command -v nmcli >/dev/null 2>&1 && systemctl is-active --quiet NetworkManager; then
        local nm_managed
        if ! nm_managed="$(nmcli -g GENERAL.NM-MANAGED device show "$interface")"; then
            echo "🔴 ERREUR: impossible de détecter si NetworkManager gère ${interface}" >&2
            return 1
        fi

        if [[ "$nm_managed" == "yes" ]]; then
            local nm_connection_uuid
            if ! nm_connection_uuid="$(nmcli -g GENERAL.CON-UUID device show "$interface")"; then
                echo "🔴 ERREUR: impossible de lire le profil NetworkManager de ${interface}" >&2
                return 1
            fi

            if [[ -z "$nm_connection_uuid" || "$nm_connection_uuid" == "--" ]]; then
                if ! nmcli device connect "$interface"; then
                    echo "🔴 ERREUR: impossible d'activer une connexion NetworkManager sur ${interface}" >&2
                    return 1
                fi
                if ! nm_connection_uuid="$(nmcli -g GENERAL.CON-UUID device show "$interface")"; then
                    echo "🔴 ERREUR: impossible de lire le profil NetworkManager activé sur ${interface}" >&2
                    return 1
                fi
            fi

            if [[ -z "$nm_connection_uuid" || "$nm_connection_uuid" == "--" ]]; then
                echo "🔴 ERREUR: aucun profil NetworkManager actif sur ${interface}" >&2
                return 1
            fi

            NETWORK_CONFIG_METHOD="network-manager"
            ACTIVE_NETWORK_INTERFACE="$interface"
            ACTIVE_NETWORK_ADDRESS="$address"
            ACTIVE_NM_CONNECTION_UUID="$nm_connection_uuid"
            local nm_temp_connection_name="bilberry-flash-checker-${BASHPID}-${interface}"
            if ! nmcli connection add save no type ethernet ifname "$interface" \
                con-name "$nm_temp_connection_name" connection.autoconnect no \
                ipv4.method manual ipv4.addresses "$address" ipv4.never-default yes \
                ipv6.method ignore; then
                echo "🔴 ERREUR: impossible d'appliquer l'adresse fixe avec NetworkManager sur ${interface}" >&2
                NETWORK_CONFIG_METHOD=""
                ACTIVE_NETWORK_INTERFACE=""
                ACTIVE_NETWORK_ADDRESS=""
                ACTIVE_NM_CONNECTION_UUID=""
                return 1
            fi
            ACTIVE_NM_TEMP_CONNECTION_NAME="$nm_temp_connection_name"
            if ! ACTIVE_NM_TEMP_CONNECTION_UUID="$(nmcli -g connection.uuid connection show "$ACTIVE_NM_TEMP_CONNECTION_NAME")"; then
                echo "🔴 ERREUR: impossible de retrouver le profil NetworkManager temporaire sur ${interface}" >&2
                return 1
            fi
            if [[ -z "$ACTIVE_NM_TEMP_CONNECTION_UUID" || "$ACTIVE_NM_TEMP_CONNECTION_UUID" == "--" ]]; then
                echo "🔴 ERREUR: le profil NetworkManager temporaire n'a pas d'UUID valide" >&2
                return 1
            fi
            if ! nmcli connection up uuid "$ACTIVE_NM_TEMP_CONNECTION_UUID" ifname "$interface"; then
                echo "🔴 ERREUR: impossible d'activer le profil NetworkManager temporaire sur ${interface}" >&2
                return 1
            fi
            return 0
        fi
    fi

    if [[ "$USE_NETPLAN" == true ]]; then
        NETWORK_CONFIG_METHOD="netplan"
        NETPLAN_CONFIG_FILE="/etc/netplan/zz-bilberry-flash-checker-${BASHPID}-${interface}.yaml"
        if [[ -e "$NETPLAN_CONFIG_FILE" ]]; then
            echo "🔴 ERREUR: le fichier Netplan existe déjà: $NETPLAN_CONFIG_FILE" >&2
            NETWORK_CONFIG_METHOD=""
            NETPLAN_CONFIG_FILE=""
            return 1
        fi

        ACTIVE_NETWORK_INTERFACE="$interface"
        ACTIVE_NETWORK_ADDRESS="$address"
        python3 - "$NETPLAN_CONFIG_FILE" "$interface" "$address" <<'PY'
import json
import sys

with open(sys.argv[1], "w") as config:
    config.write(
        "network:\n"
        "  version: 2\n"
        "  ethernets:\n"
        f"    {json.dumps(sys.argv[2])}:\n"
        "      dhcp4: false\n"
        "      addresses:\n"
        f"        - {json.dumps(sys.argv[3])}\n"
    )
PY
        python_status=$?
        if [[ "$python_status" -ne 0 ]]; then
            echo "🔴 ERREUR: impossible de générer la configuration Netplan temporaire" >&2
            if ! rm -f -- "$NETPLAN_CONFIG_FILE"; then
                echo "🔴 ERREUR: impossible de supprimer la configuration Netplan temporaire" >&2
                return 1
            fi
            NETPLAN_CONFIG_FILE=""
            NETWORK_CONFIG_METHOD=""
            ACTIVE_NETWORK_INTERFACE=""
            ACTIVE_NETWORK_ADDRESS=""
            ACTIVE_NM_CONNECTION_UUID=""
            ACTIVE_NM_TEMP_CONNECTION_NAME=""
            ACTIVE_NM_TEMP_CONNECTION_UUID=""
            return 1
        fi

        if ! chmod 600 "$NETPLAN_CONFIG_FILE"; then
            echo "🔴 ERREUR: impossible de sécuriser la configuration Netplan temporaire" >&2
            return 1
        fi

        if ! netplan generate || ! netplan apply; then
            echo "🔴 ERREUR: impossible d'appliquer la configuration Netplan" >&2
            if ! rm -f -- "$NETPLAN_CONFIG_FILE"; then
                echo "🔴 ERREUR: impossible de supprimer la configuration Netplan temporaire" >&2
                return 1
            fi
            NETPLAN_CONFIG_FILE=""
            if ! netplan generate || ! netplan apply; then
                echo "🔴 ERREUR: impossible de restaurer la configuration Netplan précédente" >&2
            else
                ACTIVE_NETWORK_INTERFACE=""
                ACTIVE_NETWORK_ADDRESS=""
                ACTIVE_NM_CONNECTION_UUID=""
                ACTIVE_NM_TEMP_CONNECTION_NAME=""
                ACTIVE_NM_TEMP_CONNECTION_UUID=""
                NETWORK_CONFIG_METHOD=""
            fi
            return 1
        fi
    else
        NETWORK_CONFIG_METHOD="ip"
        ACTIVE_NETWORK_INTERFACE="$interface"
        ACTIVE_NETWORK_ADDRESS="$address"
        if ! ip addr flush dev "$interface"; then
            NETWORK_CONFIG_METHOD=""
            ACTIVE_NETWORK_INTERFACE=""
            ACTIVE_NETWORK_ADDRESS=""
            return 1
        fi
        if ! ip addr add "$address" dev "$interface"; then
            NETWORK_CONFIG_METHOD=""
            ACTIVE_NETWORK_INTERFACE=""
            ACTIVE_NETWORK_ADDRESS=""
            return 1
        fi
        ip link set "$interface" up || return 1
    fi
}

function reset_interface_address() {
    if [[ "$NETWORK_CONFIG_METHOD" == "network-manager" ]]; then
        if [[ -n "$ACTIVE_NM_TEMP_CONNECTION_UUID" ]]; then
            if ! nmcli connection delete uuid "$ACTIVE_NM_TEMP_CONNECTION_UUID"; then
                echo "🔴 ERREUR: impossible de supprimer le profil NetworkManager temporaire" >&2
                return 1
            fi
        elif [[ -n "$ACTIVE_NM_TEMP_CONNECTION_NAME" ]]; then
            if ! nmcli connection delete id "$ACTIVE_NM_TEMP_CONNECTION_NAME"; then
                echo "🔴 ERREUR: impossible de supprimer le profil NetworkManager temporaire" >&2
                return 1
            fi
        fi

        if ! nmcli connection up uuid "$ACTIVE_NM_CONNECTION_UUID" ifname "$ACTIVE_NETWORK_INTERFACE"; then
            echo "🔴 ERREUR: impossible de réactiver le profil NetworkManager d'origine sur ${ACTIVE_NETWORK_INTERFACE}" >&2
            return 1
        fi
    elif [[ "$NETWORK_CONFIG_METHOD" == "netplan" ]]; then
        if [[ -n "$NETPLAN_CONFIG_FILE" ]]; then
            rm -f -- "$NETPLAN_CONFIG_FILE" || return 1
            NETPLAN_CONFIG_FILE=""
        fi

        if ! netplan generate || ! netplan apply; then
            echo "🔴 ERREUR: impossible de restaurer la configuration réseau Netplan" >&2
            return 1
        fi
        if ! ip link set "$ACTIVE_NETWORK_INTERFACE" down; then
            echo "🔴 ERREUR: impossible d'éteindre l'interface ${ACTIVE_NETWORK_INTERFACE}" >&2
            return 1
        fi
        if ! ip link set "$ACTIVE_NETWORK_INTERFACE" up; then
            echo "🔴 ERREUR: impossible de rallumer l'interface ${ACTIVE_NETWORK_INTERFACE}" >&2
            return 1
        fi
    elif [[ "$NETWORK_CONFIG_METHOD" == "ip" && -n "$ACTIVE_NETWORK_INTERFACE" ]]; then
        ip address del "$ACTIVE_NETWORK_ADDRESS" dev "$ACTIVE_NETWORK_INTERFACE" || return 1
    fi

    NETWORK_CONFIG_METHOD=""
    ACTIVE_NETWORK_INTERFACE=""
    ACTIVE_NETWORK_ADDRESS=""
    ACTIVE_NM_CONNECTION_UUID=""
    ACTIVE_NM_TEMP_CONNECTION_NAME=""
    ACTIVE_NM_TEMP_CONNECTION_UUID=""
}

function cleanup_network_configuration() {
    if [[ -n "$ACTIVE_NETWORK_INTERFACE" || -n "$NETPLAN_CONFIG_FILE" ]]; then
        if ! reset_interface_address; then
            echo "🔴 ERREUR: la configuration réseau temporaire n'a pas pu être réinitialisée" >&2
            trap - EXIT
            exit 1
        fi
    fi
}

trap cleanup_network_configuration EXIT

# MAIN

if [ "$EUID" -ne 0 ]; then
    echo "🫚 Obtention des privilèges root"
    exec sudo -E bash "$0" "$@"
fi

# check internet connection
if ! ping -c 1 -W 2 google.com >/dev/null 2>&1; then
    echo "🔴 ERREUR: pas de connexion internet"
    exit 1
fi

INTERNET_INTERFACE=$(ip route get 8.8.8.8 | awk '{for(i=1;i<=NF;i++) if($i=="dev") print $(i+1)}')
echo "☎️ Interface Internet : $INTERNET_INTERFACE"

if command -v netplan >/dev/null 2>&1 \
    && find -L /etc/netplan -maxdepth 1 -type f \( -name '*.yaml' -o -name '*.yml' \) -print -quit 2>/dev/null | grep -q .; then
    USE_NETPLAN=true
    echo "🔧 Netplan est disponible pour les interfaces non gérées par NetworkManager"
else
    echo "🔧 Pas de configuration Netplan : ip addr sera utilisé si NetworkManager ne gère pas l'interface"
fi

echo "🔌 Branchez le cable réseau à LAN1 de la Console et au PC."
echo "🚦 Une fois que les LED s'allument sur l'interface (Console ou PC)"
echo -n "⏳ Appuyez sur Entrée pour continuer... "

while true; do
    echo -n -e "\r⏳ Appuyez sur Entrée pour continuer... 🟠"
    sleep 0.5
    echo -n -e "\r⏳ Appuyez sur Entrée pour continuer... 🟢"
    sleep 0.5
done &
ANIMATION_PID=$!

read -r -s
kill "$ANIMATION_PID" 2>/dev/null
wait "$ANIMATION_PID" 2>/dev/null
echo -e "\r✅ Appuyez sur Entrée pour continuer... OK"

ssh-keygen -f "$HOME/.ssh/known_hosts" -R '192.168.0.5'

for interface_path in /sys/class/net/*; do
    interface=$(basename "$interface_path")

    # Exclude loopback
    [ "$interface" = "lo" ] && continue

    # Exclude wireless interfaces
    if [ -d "$interface_path/wireless" ]; then
        echo "📶 Interface réseau sans fil ignorée: ${interface}";
        continue
    fi

    echo "🔍 Interface réseau detectée: ${interface}"

    # Configure the interface with a valid IP.
    if ! configure_interface_address "$interface" "192.168.0.1/24"; then
        echo "🔴 ERREUR: impossible de configurer l'adresse fixe sur ${interface}"
        exit 1
    fi
    case "$NETWORK_CONFIG_METHOD" in
        network-manager) echo "🔧 Adresse fixe temporaire appliquée via NetworkManager" ;;
        netplan) echo "🔧 Adresse fixe temporaire appliquée via Netplan" ;;
        ip) echo "🔧 Adresse fixe temporaire appliquée via ip addr" ;;
    esac

    # configure internet sharing
    sudo sysctl --write --quiet net.ipv4.ip_forward=1
    sudo iptables -t nat -A POSTROUTING -o "${INTERNET_INTERFACE}" -j MASQUERADE
    sudo iptables -A FORWARD -i "${interface}" -o "${INTERNET_INTERFACE}" -j ACCEPT
    sudo iptables -A FORWARD -i "${INTERNET_INTERFACE}" -o "${interface}" -m state --state RELATED,ESTABLISHED
    sudo iptables -A FORWARD -i "${INTERNET_INTERFACE}" -o "${interface}" -m conntrack --ctstate RELATED,ESTABLISHED

    sudo iptables -A INPUT -i "$interface" -s 192.168.0.0/24 -p udp --dport 123 -j ACCEPT

    echo -n "🔧 Configuration du serveur DHCP Kea"
    # delete all former kea leases
    rm -f /var/lib/kea/*

    configure_kea "${interface}" "192.168.0.1"

    systemctl restart kea-dhcp4-server
    for _ in seq 0 4; do
        echo -n "."
        sleep 1
    done
    echo "✅ Kea DHCP configuré sur l'interface ${interface}"

    if systemctl is-active --quiet kea-dhcp4-server; then
        echo "✅ Le serveur Kea DHCP fonctionne"
    else
        echo "🔴 ERREUR: le serveur dhcp kea n'est pas correctement configuré"
        echo "🔎 Vérifiez que la Console est correctement flashée, vérifiez que le câble réseau est bien branché sur le LAN1 de la Console."
        echo "📞 Sinon, appelez Camille."
        exit 1
    fi

    echo -n "⏳ Configuration réseau terminée, en attente de réponse de la Console"

    for ((j=0; j<4; j++)); do
        echo -n "."
        sleep 1
    done

    for ((j=0; j<3; j++)); do
        # check internet again
        if ! ping -c 1 -W 2 google.com >/dev/null 2>&1; then
            echo "🟠 ERREUR: connexion internet perdue, nouvel essai"
            break
        fi

        # check IP present on interface
        if ! ip a show "${interface}" | grep -q 'inet 192\.168\.0\.1/'; then
            echo "🟠 ERREUR: configuration réseau perdue, nouvel essai"
            break
        fi

        # check for console presence
        if ! ping -c 1 -W 2 192.168.0.5 >/dev/null 2>&1; then
            echo " "
            echo "🔴 ERREUR: la Console n'est pas présente sur le réseau"
            break
        fi

        # check the console has internet
        if SSH "ping -c 1 -W 2 google.com &>/dev/null"; then
            echo "✅ Internet OK sur la Console"
        else
            echo "🟠 Pas de connexion internet sur la Console, nouvel essai"
            sleep 2
            break
        fi

        # restart chrony service on device so that it can sync time with the host
        SSH "sudo systemctl restart chronyd"

        echo -n "⏳ Attente de l'activation du device dans le cloud (cela peut prendre quelques minutes)"
        for ((k=0; k<10; k++)); do
            echo -n "."
            sleep 1
        done
        echo "."

        # check status of device activation
        echo "☁️ Vérification de l'activation du device dans le cloud"
        if SSH "sudo systemctl status device-activation-agent 2>/dev/null | grep -qE 'Great Success|Succeeded'"; then
            echo "🎉 Great Success"
            echo "ℹ️ Merci de vous connecter à https://hosted.mender.io et de vérifier que le nouveau device $(SSH 'mender-device-identity') est bien présent."
            echo "🏷️ All good here. Il faut coller une étiquette avec le gcloud id sur le device."
            exit 0
        fi

        if SSH "sudo systemctl status device-activation-agent 2>/dev/null | grep -q 'FAILURE'"; then
            SSH "sudo systemctl restart device-activation-agent"
            echo -n "⏳ L'activation du device est encore en cours."
            for _ in seq 0 5; do
                echo -n "."
                sleep 1
            done
        fi

        echo "🔴 ERREUR: Impossible de vérifier que la Console est correctement authentifiée dans le cloud et sur Mender"
        echo "🔎 Logs du service device-activation-agent :"
        SSH "sudo journalctl -u device-activation-agent --no-pager -n 50"

        sleep 1
    done

    # CLEANUP
    echo "🧹 Nettoyage des configurations réseau et pare-feu"
    iptables -F
    iptables -t nat -F
    iptables -t mangle -F
    iptables -X

    if ! reset_interface_address; then
        echo "🔴 ERREUR: impossible de réinitialiser la configuration réseau de ${interface}"
    fi
done

echo "🔴 ERREUR. Essayer de nouveau quelques fois puis appelez Camille"
exit 1
