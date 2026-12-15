# bilberry-flash-checker

## Paquet Ubuntu

La pipeline GitHub Actions construit un paquet `.deb` à chaque push et pull
request. Le paquet est disponible comme artefact de workflow; lors d'un tag,
il est également publié dans la release GitHub correspondante. Utilisez des
tags de version Debian, par exemple `v1.2.3`.

Le paquet `Architecture: all` installe les deux scripts sous les commandes
`jetson-get-cloud` et `console-get-cloud`. Il vise Ubuntu 20.04 à 26.10 et
déclare ses dépendances runtime dans les métadonnées du paquet. Pour l'installer
avec ses dépendances:

```sh
sudo apt install ./bilberry-flash-checker_VERSION_all.deb
```

Le paquet peut aussi être construit localement avec
`./packaging/build-deb.sh VERSION`; le fichier résultant est placé dans `dist/`.

Les scripts détectent Netplan lorsqu'il est installé et qu'une configuration
existe sous `/etc/netplan`. Dans ce cas, l'adresse IP fixe est appliquée avec un
fichier Netplan temporaire, retiré puis réappliqué au nettoyage du script; le
port réseau est ensuite éteint et rallumé. Si NetworkManager avait un profil
actif sur cette interface, le script le réactive avec `nmcli` pour restaurer la
configuration sélectionnée dans l'interface graphique Ubuntu. Si Netplan n'est
pas utilisé, les scripts conservent la configuration existante via `ip addr`.
