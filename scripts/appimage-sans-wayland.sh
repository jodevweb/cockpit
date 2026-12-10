#!/usr/bin/env bash
#
# Retire de l'AppImage les bibliothèques Wayland que linuxdeploy y embarque.
#
# Ce sont celles de la machine de compilation (Ubuntu 22.04). Sur un système
# plus récent, le Mesa du système les charge à la place des siennes : WebKit
# n'obtient pas d'affichage EGL (« Could not create default EGL display:
# EGL_BAD_PARAMETER »), son processus de rendu s'arrête et la fenêtre reste
# vide. Tout système qui a GTK 3 a déjà libwayland, dont GTK dépend.
#
# Tauri ne transmet aucune option à linuxdeploy (--exclude-library), et la
# version qu'il télécharge ignore LINUXDEPLOY_EXCLUDED_LIBRARIES : l'AppImage
# est donc reconditionnée après coup, puis re-signée pour l'updater.
#
# Usage : scripts/appimage-sans-wayland.sh <fichier.AppImage>

set -euo pipefail

APPIMAGE="$(realpath "$1")"
SIGNATURE="$APPIMAGE.sig"
RACINE="$(cd "$(dirname "$0")/.." && pwd)"

APPIMAGETOOL_URL="https://github.com/AppImage/appimagetool/releases/download/1.9.1/appimagetool-x86_64.AppImage"
APPIMAGETOOL_SHA256="ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0"
RUNTIME_URL="https://github.com/AppImage/type2-runtime/releases/download/20251108/runtime-x86_64"
RUNTIME_SHA256="2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d"

OUTILS="${XDG_CACHE_HOME:-$HOME/.cache}/cockpit-appimage"
mkdir -p "$OUTILS"

telecharger() {
	local url="$1" empreinte="$2" cible="$3"
	if [[ ! -f "$cible" ]] || ! echo "$empreinte  $cible" | sha256sum -c --quiet - 2>/dev/null; then
		curl -fsSL -o "$cible.part" "$url"
		echo "$empreinte  $cible.part" | sha256sum -c --quiet -
		mv "$cible.part" "$cible"
	fi
	chmod +x "$cible"
}

telecharger "$APPIMAGETOOL_URL" "$APPIMAGETOOL_SHA256" "$OUTILS/appimagetool"
telecharger "$RUNTIME_URL" "$RUNTIME_SHA256" "$OUTILS/runtime-x86_64"

TRAVAIL="$(mktemp -d)"
trap 'rm -rf "$TRAVAIL"' EXIT

(cd "$TRAVAIL" && "$APPIMAGE" --appimage-extract >/dev/null)

retirees=("$TRAVAIL"/squashfs-root/usr/lib/libwayland-*.so*)
if [[ ! -e "${retirees[0]}" ]]; then
	echo "▸ Aucune bibliothèque Wayland embarquée : AppImage inchangée."
	exit 0
fi
echo "▸ Retirées de l'AppImage : $(basename -a "${retirees[@]}" | tr '\n' ' ')"
rm -f "${retirees[@]}"

# Sur les machines de CI, FUSE manque : l'outil s'extrait au lieu de se monter.
# En release, ce script hérite de la clé de l'updater et du jeton qui dépose
# les binaires : l'outil, binaire tiers, n'en a pas besoin et ne les voit pas.
env -u TAURI_SIGNING_PRIVATE_KEY -u TAURI_SIGNING_PRIVATE_KEY_PATH \
	-u TAURI_SIGNING_PRIVATE_KEY_PASSWORD -u GITHUB_TOKEN -u GH_TOKEN \
	APPIMAGE_EXTRACT_AND_RUN=1 ARCH=x86_64 "$OUTILS/appimagetool" --no-appstream \
	--runtime-file "$OUTILS/runtime-x86_64" \
	"$TRAVAIL/squashfs-root" "$TRAVAIL/reconditionnee.AppImage" >/dev/null
install -m 755 "$TRAVAIL/reconditionnee.AppImage" "$APPIMAGE"

# La signature de l'updater porte sur le fichier entier : l'ancienne ne vaut
# plus. Sans clé, on ne laisse pas une signature qui ne correspond à rien.
if [[ -f "$SIGNATURE" ]]; then
	rm -f "$SIGNATURE"
	if [[ -z "${TAURI_SIGNING_PRIVATE_KEY:-}${TAURI_SIGNING_PRIVATE_KEY_PATH:-}" ]]; then
		echo "✗ $SIGNATURE est à refaire, mais aucune clé de signature n'est fournie." >&2
		exit 1
	fi
	(cd "$RACINE" && pnpm --silent tauri signer sign "$APPIMAGE" >/dev/null)
	echo "▸ Signature refaite : $(basename "$SIGNATURE")"
fi
