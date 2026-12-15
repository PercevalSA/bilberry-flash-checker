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
Les métadonnées identifient Bilberry SAS comme éditeur et mainteneur, renvoient
vers le dépôt GitHub et déclarent le logiciel propriétaire. Le texte de licence
est fourni dans `/usr/share/doc/bilberry-flash-checker/copyright`.

Pour chaque interface, les scripts utilisent d'abord NetworkManager si celui-ci
est actif et gère l'interface. L'adresse fixe est appliquée via un profil
NetworkManager non persistant (`save no`); au nettoyage, ce profil temporaire
est supprimé puis le profil initial est réactivé par son UUID. Si NetworkManager
ne gère pas l'interface mais qu'une configuration Netplan existe, les scripts
appliquent un fichier Netplan temporaire, le retirent puis réappliquent la
configuration d'origine en redémarrant le lien. En dernier recours, ils
conservent la configuration existante via `ip addr`.
