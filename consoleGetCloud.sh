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

    # configure interface with a valid IP
    ip addr flush dev "${interface}"
    ip addr add 192.168.0.1/24 dev "${interface}"
    ip link set "${interface}" up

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

    ip address del 192.168.0.1/24 dev "${interface}"
done

echo "🔴 ERREUR. Essayer de nouveau quelques fois puis appelez Camille"
exit 1
