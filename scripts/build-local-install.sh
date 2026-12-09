#!/bin/zsh
# Builds FinerTune (scripts/build-app.sh) and installs it to /Applications.
set -euo pipefail
cd "${0:A:h}/.."
scripts/build-app.sh
# Quit FinerTune, and FineTune (this app's old name) so the two don't both run.
for id in com.finetuneapp.FinerTune com.finetuneapp.FineTune; do
  osascript -e "tell application id \"$id\" to quit" 2>/dev/null || true
done
for i in {1..10}; do pgrep -x FinerTune >/dev/null || pgrep -x FineTune >/dev/null || break; sleep 1; done
rm -rf /Applications/FinerTune.app
ditto build/FinerTune.app /Applications/FinerTune.app
open /Applications/FinerTune.app
sleep 4
pgrep -x FinerTune >/dev/null && echo "Installed and running" || { echo "Not running after launch"; exit 1; }
if [[ -d /Applications/FineTune.app ]]; then
  echo "Note: /Applications/FineTune.app (the old name) is still installed. FinerTune copied its settings; move it to the Trash when you're happy."
fi
