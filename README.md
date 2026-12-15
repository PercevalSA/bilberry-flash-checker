# bilberry-flash-checker

## Paquet Ubuntu

La pipeline GitHub Actions construit un paquet `.deb` à chaque push et pull
request. Le paquet est disponible comme artefact de workflow; lors d'un tag,
il est également publié dans la release GitHub correspondante. Utilisez des
tags de version Debian, par exemple `v1.2.3`.

Le paquet `Architecture: all` installe les deux scripts sous les commandes
`jetson-get-cloud` et `console-get-cloud`. Il vise Ubuntu 20.04 à 26.10 et
déclare ses dépendances runtime dans les métadonnées du paquet. Pour l'installer
directement depuis un fichier `.deb` avec ses dépendances:

```sh
sudo apt install ./bilberry-flash-checker_VERSION_all.deb
```

Le paquet peut aussi être construit localement avec
`./packaging/build-deb.sh VERSION`; le fichier résultant est placé dans `dist/`.

## Dépôt APT GitHub Pages

Les pushes sur la branche principale et les tags de version publient le paquet
dans un dépôt APT signé, hébergé par GitHub Pages. Les builds de branche sont
des préversions; les tags publient les versions de release. Ce dépôt n'est pas
un PPA Launchpad, mais il s'utilise avec `apt` de la même façon. Les instructions
d'installation sont disponibles sur le
[site Bilberry Flash Checker](https://percevalsa.github.io/bilberry-flash-checker/).

Pour activer la publication, configurez le dépôt GitHub pour utiliser **GitHub
Actions** comme source de déploiement Pages et ajoutez les secrets
`APT_GPG_PRIVATE_KEY` (clé privée ASCII-armored dédiée à la signature APT) et,
si la clé est protégée par une phrase secrète, `APT_GPG_PASSPHRASE`. La clé
publique est publiée avec le dépôt; la clé privée ne doit jamais être ajoutée
au dépôt Git. Pour créer la clé, utilisez `gpg --full-generate-key`, puis
repérez son empreinte avec `gpg --list-secret-keys --keyid-format LONG`. Ajoutez
la clé privée aux secrets Actions sans créer de fichier intermédiaire:

```sh
gpg --armor --export-secret-keys EMPREINTE | gh secret set APT_GPG_PRIVATE_KEY
```

Si la clé est protégée, ajoutez aussi sa phrase secrète comme secret
`APT_GPG_PASSPHRASE` depuis **Settings > Secrets and variables > Actions**.
Le déploiement a lieu à chaque push sur la branche principale et à chaque tag
de version, par exemple `v1.2.3`.
