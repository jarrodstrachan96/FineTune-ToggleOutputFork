#!/bin/zsh
# Builds FineTune (scripts/build-app.sh) and installs it to /Applications.
set -euo pipefail
cd "${0:A:h}/.."
scripts/build-app.sh
osascript -e 'tell application id "com.finetuneapp.FineTune" to quit' 2>/dev/null || true
for i in {1..10}; do pgrep -x FineTune >/dev/null || break; sleep 1; done
rm -rf /Applications/FineTune.app
ditto build/FineTune.app /Applications/FineTune.app
open /Applications/FineTune.app
sleep 4
pgrep -x FineTune >/dev/null && echo "Installed and running" || { echo "Not running after launch"; exit 1; }
