#!/bin/bash
set -e

echo "=== Updating DNF Packages ==="
sudo dnf update -y

echo "=== Updating Pacman Packages ==="
sudo pacman -Syu || echo "--> Pacman database sync or update failed. Skipping..."

echo "=== Updating Flatpak Apps ==="
flatpak update -y

echo "=== Updating Global NPM Packages ==="
sudo npm update -g --unsafe-perm

echo "=== Updating Homebrew ==="
brew update && brew upgrade

echo "=== Updating Ollama ==="
# Temporarily drop error detection in case github isn't cooperating
set +e
# Pull latest release version from github
LATEST_OLLAMA=$(gh release view --repo ollama/ollama --json tagName --template '{{.tagName}}' 2>/dev/null)
LOCAL_OLLAMA="v$(ollama --version 2>/dev/null | awk '{print $NF}')"
set -e

echo "--> Local Version: ${LOCAL_OLLAMA:-Unknown}"
echo "--> Latest Version: ${LATEST_OLLAMA:-Unknown}"

# Check against installed version and update if necessary, otherwise skip
if [ -z "$LATEST_OLLAMA" ]; then
  echo "--> GitHub CLI couldn't fetch version. Skipping check..."
elif [ "$LOCAL_OLLAMA" == "$LATEST_OLLAMA" ]; then
  echo "--> Ollama is already up to date ($LOCAL_OLLAMA). Skipping download!"
else
  echo "--> New version found! Upgrading Ollama..."
  curl -fsSL https://ollama.com/install.sh | sudo sh
fi

echo "=== System Housekeeping ==="
sudo dnf autoremove -y
brew cleanup

echo "=== All Updates Complete! ==="
