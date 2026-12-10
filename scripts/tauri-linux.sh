#!/usr/bin/env bash
#
# `pnpm tauri <arguments>`, puis l'AppImage produite passe par
# appimage-sans-wayland.sh et le .deb par deb-cockpit-agents.sh (voir ces
# scripts pour les raisons).
#
# release.yml le donne à tauri-action comme `tauriScript` : l'action dépose les
# fichiers qu'elle trouve une fois le script terminé, donc les paquets corrigés
# et leurs nouvelles signatures.

set -euo pipefail

cd "$(dirname "$0")/.."

pnpm tauri "$@"

shopt -s nullglob
for appimage in src-tauri/target/release/bundle/appimage/*.AppImage \
	src-tauri/target/*/release/bundle/appimage/*.AppImage; do
	bash scripts/appimage-sans-wayland.sh "$appimage"
done
for deb in src-tauri/target/release/bundle/deb/*.deb \
	src-tauri/target/*/release/bundle/deb/*.deb; do
	bash scripts/deb-cockpit-agents.sh "$deb"
done
