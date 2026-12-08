#!/usr/bin/env bash

# check internet connection
if ! ping -c 1 -W 2 google.com >/dev/null 2>&1; then
    echo "ERREUR: pas de connexion internet"
    exit 1
fi

echo "🔌 Branchez le cable réseau à LAN1 de la Xavier et au PC."
read -r -p "🚦 Une fois que les LED s'allument sur l'interface 🟠🟢 (Xavier ou PC), Appuyez sur Entrée pour continuer."

ssh-keygen -f '/root/.ssh/known_hosts' -R '192.168.10.100'

for ((i=0; i<3; i++)); do

    # configure internet sharing
    sudo iptables -t nat -A POSTROUTING -o wlp0s20f3 -j MASQUERADE
    sudo iptables -A FORWARD -i eth0 -o wlp0s20f3 -j ACCEPT
    sudo iptables -A FORWARD -i wlp0s20f3 -o eth0 -m state --state RELATED,ESTABLISHED

    # delete  all former kea leases
    rm -f /var/lib/kea/*

    # configure interface 
    # eth0 with a valid IP
    ip addr flush dev eth0
    ip addr add 192.168.10.1/24 dev eth0
    ip link set eth0 up

    # restart kea service
    systemctl restart kea-dhcp4-server

    # check port listening
    if ! sudo ss -lunp | grep -q ':67'; then
        echo "ERREUR: le serveur dhcp kea n'est pas correctement configuré -> vérifiez que la jetson est correctement flashée, vérifiez que le câble réseau est bien branché sur le LAN1. Sinon, appelez Camille."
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


