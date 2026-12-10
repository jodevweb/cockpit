#!/usr/bin/env bash
#
# `pnpm tauri <arguments>`, puis l'AppImage produite passe par
# appimage-sans-wayland.sh (voir ce script pour la raison).
#
# release.yml le donne à tauri-action comme `tauriScript` : l'action dépose les
# fichiers qu'elle trouve une fois le script terminé, donc l'AppImage corrigée
# et sa nouvelle signature.

set -euo pipefail

cd "$(dirname "$0")/.."

pnpm tauri "$@"

shopt -s nullglob
for appimage in src-tauri/target/release/bundle/appimage/*.AppImage \
	src-tauri/target/*/release/bundle/appimage/*.AppImage; do
	bash scripts/appimage-sans-wayland.sh "$appimage"
done
