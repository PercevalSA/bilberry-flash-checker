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

if [ "$EUID" -ne 0 ]; then
    echo "Requesting root privileges..."
    exec sudo -E bash "$0" "$@"
fi

# check internet connection
if ! ping -c 1 -W 2 google.com >/dev/null 2>&1; then
    echo "ERREUR: pas de connexion internet"
    exit 1
fi

INTERNET_INTERFACE=$(ip route get 8.8.8.8 | awk '{for(i=1;i<=NF;i++) if($i=="dev") print $(i+1)}')
echo "Internet interface: $INTERNET_INTERFACE"

echo "🔌 Branchez le cable réseau à LAN1 de la Xavier et au PC."
read -r -p "🚦 Une fois que les LED s'allument sur l'interface 🟠🟢 (Xavier ou PC), Appuyez sur Entrée pour continuer."

ssh-keygen -f "$HOME/.ssh/known_hosts" -R '192.168.10.100'

# configure internet sharing
sudo iptables -t nat -A POSTROUTING -o ${INTERNET_INTERFACE} -j MASQUERADE
sudo iptables -A FORWARD -i eth0 -o ${INTERNET_INTERFACE} -j ACCEPT
sudo iptables -A FORWARD -i ${INTERNET_INTERFACE} -o eth0 -m state --state RELATED,ESTABLISHED

for interface_path in /sys/class/net/*; do
    interface=$(basename "$interface_path")

    # Exclude loopback
    [ "$interface" = "lo" ] && continue

    # Check interface type (1 = Ethernet)
    interface_type=$(cat "$interface_path/type" 2>/dev/null)
    # exclude non ethernet interface
    [ "$interface_type" != "1" ] && continue

    echo "Ethernet interface detected: $interface" 

    # configure interface with a valid IP
    ip address save > addr.dump
    ip addr flush dev ${interface}
    ip addr add 192.168.10.1/24 dev ${interface}
    ip link set ${interface} up

    echo "configuring kea dhcp server..."

    # delete  all former kea leases
    rm -f /var/lib/kea/*

    # configure kea with the eth internet name
    configure_kea ${interface}

    # restart kea service
    systemctl restart kea-dhcp4-server

    sleep 5

    # check port listening
    if ! ss -lunp | grep -q ':67'; then
        echo "ERREUR: le serveur dhcp kea n'est pas correctement configuré -> vérifiez que la jetson est correctement flashée, vérifiez que le câble réseau est bien branché sur le LAN1 de la Jetson. Sinon, appelez Camille."
        exit 1
    fi

    echo "Configuration réseau terminée, en attente de réponse de la jetson."
    sleep 5

    for ((j=0; j<3; j++)); do
        # check internet again
        if ! ping -c 1 -W 2 google.com >/dev/null 2>&1; then
	    echo "ERREUR: connexion internet perdue, nouvel essai"
	    break
        fi
	# check IP present on interface
	if ! ip a show eth0 | grep -q 'inet 192\.168\.10\.1/'; then
	    echo "ERREUR: configuration réseau perdue, nouvel essai"
	    break
	fi
	# check the jetson has internet
	if ssh -o StrictHostKeyChecking=no -i /home/xdeviro/.ssh/prod_key -q bilberry@192.168.10.100 "ping -c 1 -W 2 google.com &>/dev/null"; then
	    echo "Internet OK sur la xavier"
	else
	    echo "Pas de connexion internet sur la xavier, nouvel essai"
	    break
	fi
	
	# check status of device activation
	echo "Vérification de l'activation du device dans le cloud"
	if ssh -i /home/xdeviro/.ssh/prod_key -q bilberry@192.168.10.100 "sudo systemctl status device-activation-agent 2>/dev/null | grep -qE 'Great Success|Succeeded'"; then
	    echo "🎉 Great Success"
	    echo "Merci de vous connecter à Mender et de vérifier que le nouveau device $(ssh -i /home/xdeviro/.ssh/prod_key -q bilberry@192.168.10.100 'mender-device-identity') est bien présent."
	    exit 0
	fi
	if ssh -i /home/xdeviro/.ssh/prod_key -q bilberry@192.168.10.100 "sudo systemctl status device-activation-agent 2>/dev/null | grep -q 'FAILURE'"; then
	    ssh -i /home/xdeviro/.ssh/prod_key -q bilberry@192.168.10.100 "sudo systemctl restart device-activation-agent"
	
	    echo "Activation du device en cours.."
	fi
	sleep 5
    done
done

echo "Failure. Retry a few times then call Camille."
exit 1

