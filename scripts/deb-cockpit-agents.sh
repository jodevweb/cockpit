#!/usr/bin/env bash
#
# Renomme le paquet .deb « cockpit » en « cockpit-agents ».
#
# « cockpit » est déjà le nom de la console d'administration de serveur
# (cockpit-project.org) dans les dépôts Debian et Ubuntu, en version 264 et
# au-delà : apt voyait la nôtre (0.x) comme plus ancienne, et le premier
# `apt upgrade` remplaçait l'app par la console. Son paquet installe aussi
# usr/share/icons/hicolor/128x128/apps/cockpit.png, le chemin de notre icône :
# dpkg refuserait d'installer l'un à côté de l'autre (#103).
#
# Tauri tire le nom du paquet du `productName` et celui de l'icône du binaire :
# les changer renommerait aussi l'app sous macOS et Windows. On ne retouche
# donc que le .deb, après coup. L'app, son binaire et l'AppImage gardent leur
# nom.
#
# Pas de `Conflicts: cockpit (<< 1)` pour reprendre les installations de l'app
# en 0.x : apt le satisfait en mettant `cockpit` à jour vers la console (264 et
# au-delà) plutôt qu'en le retirant, et installe une trentaine de paquets
# d'administration (vu en CI). Pas de `Replaces` non plus : l'ancienne app
# garderait ses icônes, et `apt upgrade` la remplacerait encore par la console.
# Sans eux, dpkg refuse d'installer ce paquet tant que l'ancienne app est là
# (même /usr/bin/cockpit) : on la retire d'abord, `sudo apt remove cockpit`.
#
# Usage : scripts/deb-cockpit-agents.sh <fichier.deb>

set -euo pipefail

DEB="$(realpath "$1")"
SIGNATURE="$DEB.sig"
RACINE="$(cd "$(dirname "$0")/.." && pwd)"
ANCIEN="cockpit"
NOUVEAU="cockpit-agents"

TRAVAIL="$(mktemp -d)"
trap 'rm -rf "$TRAVAIL"' EXIT
ARBRE="$TRAVAIL/paquet"

dpkg-deb -R "$DEB" "$ARBRE"
CONTROLE="$ARBRE/DEBIAN/control"

paquet="$(sed -n 's/^Package: //p' "$CONTROLE")"
if [[ "$paquet" == "$NOUVEAU" ]]; then
	echo "▸ Paquet déjà nommé $NOUVEAU : .deb inchangé."
	exit 0
fi
if [[ "$paquet" != "$ANCIEN" ]]; then
	echo "✗ Paquet inattendu : « $paquet » (attendu : $ANCIEN)." >&2
	exit 1
fi

sed -i "s/^Package: $ANCIEN\$/Package: $NOUVEAU/" "$CONTROLE"

# Les icônes, et la ligne Icon= du lanceur qui les désigne.
shopt -s nullglob
icones=("$ARBRE"/usr/share/icons/hicolor/*/apps/"$ANCIEN".*)
if [[ ${#icones[@]} -eq 0 ]]; then
	echo "✗ Aucune icône $ANCIEN.* dans le paquet." >&2
	exit 1
fi
for icone in "${icones[@]}"; do
	mv "$icone" "$(dirname "$icone")/$NOUVEAU.${icone##*.}"
done
lanceurs=("$ARBRE"/usr/share/applications/*.desktop)
if [[ ${#lanceurs[@]} -eq 0 ]]; then
	echo "✗ Aucun lanceur .desktop dans le paquet." >&2
	exit 1
fi
sed -i "s/^Icon=$ANCIEN\$/Icon=$NOUVEAU/" "${lanceurs[@]}"
if ! grep -q "^Icon=$NOUVEAU\$" "${lanceurs[@]}"; then
	echo "✗ Le lanceur ne désigne pas l'icône $NOUVEAU." >&2
	exit 1
fi

# Les sommes de contrôle reprennent les chemins des fichiers : on les refait.
if [[ -f "$ARBRE/DEBIAN/md5sums" ]]; then
	(cd "$ARBRE" && find . -path ./DEBIAN -prune -o -type f -printf '%P\0' \
		| sort -z | xargs -0 md5sum > DEBIAN/md5sums)
fi

dpkg-deb --root-owner-group -Zxz --build "$ARBRE" "$TRAVAIL/renomme.deb" >/dev/null
install -m 644 "$TRAVAIL/renomme.deb" "$DEB"
echo "▸ Paquet renommé : $(dpkg-deb -f "$DEB" Package) ($(dpkg-deb -f "$DEB" Version))"

# Comme pour l'AppImage (voir appimage-sans-wayland.sh) : la signature porte
# sur le fichier entier.
if [[ -f "$SIGNATURE" ]]; then
	rm -f "$SIGNATURE"
	if [[ -z "${TAURI_SIGNING_PRIVATE_KEY:-}${TAURI_SIGNING_PRIVATE_KEY_PATH:-}" ]]; then
		echo "✗ $SIGNATURE est à refaire, mais aucune clé de signature n'est fournie." >&2
		exit 1
	fi
	(cd "$RACINE" && pnpm --silent tauri signer sign "$DEB" >/dev/null)
	echo "▸ Signature refaite : $(basename "$SIGNATURE")"
fi
