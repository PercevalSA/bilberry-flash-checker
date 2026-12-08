#!/usr/bin/env bash

function configure_kea() {

KEA_CONFIG="/etc/kea/kea-dhcp4.conf"
ETH_INTERFACE="$1"

python3 - "$KEA_CONFIG" "$ETH_INTERFACE" <<'PY'
import json
import sys

config_file = sys.argv[1]
interface = sys.argv[2]

with open(config_file, "r") as f:
    content = f.read()

# Remove JSON comments (Kea supports JSON comments)
import re
content = re.sub(r'(?m)^\s*//.*$', '', content)

config = json.loads(content)

config["Dhcp4"]["interfaces-config"]["interfaces"] = [interface]

with open(config_file, "w") as f:
    json.dump(config, f, indent=4)

print(f"Kea interface configured: {interface}")
PY

}

# MAIN

if [ "$EUID" -ne 0 ]; then
    echo "🫚  Obtention des privilèges root"
    exec sudo -E bash "$0" "$@"
fi

# check internet connection
if ! ping -c 1 -W 2 google.com >/dev/null 2>&1; then
    echo "ERREUR: pas de connexion internet 🔴"
    exit 1
fi

INTERNET_INTERFACE=$(ip route get 8.8.8.8 | awk '{for(i=1;i<=NF;i++) if($i=="dev") print $(i+1)}')
echo "☎️  Interface Internet : $INTERNET_INTERFACE"

echo "🔌 Branchez le cable réseau à LAN1 de la Xavier et au PC."
echo "🚦 Une fois que les LED s'allument sur l'interface (Xavier ou PC)"
echo -n "Appuyez sur Entrée pour continuer "

while true; do
    echo -n -e "\rAppuyez sur Entrée pour continuer 🟠"
    sleep 0.5
    echo -n -e "\rAppuyez sur Entrée pour continuer 🟢"
    sleep 0.5
done &
ANIMATION_PID=$!

read -r
kill "$ANIMATION_PID" 2>/dev/null
wait "$ANIMATION_PID" 2>/dev/null
echo "...OK 🟢"

ssh-keygen -f "$HOME/.ssh/known_hosts" -R '192.168.10.1'

for interface_path in /sys/class/net/*; do
    interface=$(basename "$interface_path")

    # Exclude loopback
    [ "$interface" = "lo" ] && continue

    # Exclude wireless interfaces
    if [ -d "$interface_path/wireless" ]; then
        echo "Interface réseau sans fil ignorée: ${interface}";
        continue
    fi

    echo "Interface réseau detectée: ${interface}" 

    # configure interface with a valid IP
    ip addr flush dev "${interface}"
    ip addr add 192.168.10.100/24 dev "${interface}"
    ip link set "${interface}" up

    # configure internet sharing
    sudo sysctl -w net.ipv4.ip_forward=1
    sudo iptables -t nat -A POSTROUTING -o "${INTERNET_INTERFACE}" -j MASQUERADE
    sudo iptables -A FORWARD -i "${interface}" -o "${INTERNET_INTERFACE}" -j ACCEPT
    sudo iptables -A FORWARD -i "${INTERNET_INTERFACE}" -o "${interface}" -m state --state RELATED,ESTABLISHED
    sudo iptables -A FORWARD -i "${INTERNET_INTERFACE}" -o "${interface}" -m conntrack --ctstate RELATED,ESTABLISHED

    sudo iptables -A INPUT -i "$interface" -s 192.168.10.0/24 -p udp --dport 123 -j ACCEPT
    
    echo "Configuration du server DHCP Kea"
    # delete  all former kea leases
    rm -f /var/lib/kea/*

    # configure kea with the eth internet name
    configure_kea "${interface}"

    echo -n "Redémarrage des serveur DHCP kea"
    systemctl restart kea-dhcp4-server    
    # systemctl restart chrony    
    for _ in seq 0 4; do
        echo -n ".";
        sleep 1;
    done
    echo "."

    if systemctl is-active --quiet kea-dhcp4-server; then
        echo "Le server Kea DHCP fonctionne 🟢"
    else
        echo "ERREUR: le serveur dhcp kea n'est pas correctement configuré 🔴";
        echo "vérifiez que la jetson est correctement flashée, vérifiez que le câble réseau est bien branché sur le LAN1 de la Jetson.";
        echo "Sinon, appelez Camille.";
        exit 1
    fi

    # if ! sudo ss -lunp | grep -q ':123'; then
    #     echo "ERROR: Chrony is not listening on UDP 123 🔴"
    #     exit 1
    # fi
    # echo "Chrony NTP server is running 🟢"

    echo -n "Configuration réseau terminée, en attente de réponse de la jetson."
    sleep 5

    for ((j=0; j<3; j++)); do
        # check internet again
        if ! ping -c 1 -W 2 google.com >/dev/null 2>&1; then
            echo "ERREUR: connexion internet perdue, nouvel essai 🟠"
            break
        fi
        # check IP present on interface
        if ! ip a show "${interface}" | grep -q 'inet 192\.168\.10\.100/'; then
            echo "ERREUR: configuration réseau perdue, nouvel essai 🟠"
            break
        fi

        for ((k=0; k<3; k++)); do
            echo -n "."
            # check for jetson presence
            if ! ping -c 1 -W 2 192.168.10.1 >/dev/null 2>&1; then
                echo " ";
                echo "ERREUR: la jetson n'est pas présente sur le réseau 🔴";
                break
            fi
        done

        # check the jetson has internet
        if ssh -o StrictHostKeyChecking=no -i "$HOME"/.ssh/prod_key -q bilberry@192.168.10.1 "ping -c 1 -W 2 google.com &>/dev/null"; then
            echo "Internet OK sur la xavier 🟢"
        else
            echo "Pas de connexion internet sur la xavier, nouvel essai 🟠"
            sleep 5
            break
        fi
        
        # check status of device activation
        echo "Vérification de l'activation du device dans le cloud"
        if ssh -i "$HOME"/.ssh/prod_key -q bilberry@192.168.10.1 "sudo systemctl status device-activation-agent 2>/dev/null | grep -qE 'Great Success|Succeeded'"; then
            echo "🎉 Great Success"
            echo "Merci de vous connecter à Mender et de vérifier que le nouveau device $(ssh -i "$HOME"/.ssh/prod_key -q bilberry@192.168.10.100 'mender-device-identity') est bien présent."
            exit 0
        fi
        if ssh -i "$HOME"/.ssh/prod_key -q bilberry@192.168.10.1 "sudo systemctl status device-activation-agent 2>/dev/null | grep -q 'FAILURE'"; then
            ssh -i "$HOME"/.ssh/prod_key -q bilberry@192.168.10.1 "sudo systemctl restart device-activation-agent"
            echo -n "L'activation du device est encore en cours."
        fi
        for _ in seq 0 5; do
            echo -n ".";
            sleep 1;
        done

        echo "ERREUR: Impossible de vérifier que la Jetson est correctement authentifiée dans le cloud et sur mender 🔴"
    done

    # CLEANUP
    echo "Nettoyage des configurations réseau et pare-feu"
    iptables -F
    iptables -t nat -F
    iptables -t mangle -F
    iptables -X

    ip address del 192.168.10.100/24 dev "${interface}"
done

echo "Failure. Retry a few times then call Camille."
exit 1 


