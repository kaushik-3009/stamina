#!/bin/zsh
# Dev install of the privileged helper as a launchd daemon (until SMAppService
# + Developer ID signing in M6).
#   sudo Tools/helper.sh install <path-to-batteryhelper>
#   sudo Tools/helper.sh uninstall
#   Tools/helper.sh log
set -euo pipefail
label=app.getstamina.helper
dest=/Library/PrivilegedHelperTools/$label
plist=/Library/LaunchDaemons/$label.plist
logfile=/var/log/$label.log

case ${1:-} in
install)
  [[ $EUID -eq 0 ]] || { echo "run with sudo"; exit 1; }
  src=${2:?path to batteryhelper binary}
  launchctl bootout system/$label 2>/dev/null || true
  # Remove helpers installed under earlier names.
  for old in dev.batterytoolkit.helper app.joulie.helper; do
    if [[ -f /Library/LaunchDaemons/$old.plist ]]; then
      launchctl bootout system/$old 2>/dev/null || true
      rm -f /Library/LaunchDaemons/$old.plist /Library/PrivilegedHelperTools/$old
      echo "removed old helper $old"
    fi
  done
  mkdir -p /Library/PrivilegedHelperTools
  install -m 755 -o root -g wheel "$src" "$dest"
  cat > "$plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key><array><string>$dest</string></array>
  <key>MachServices</key><dict><key>$label</key><true/></dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ProcessType</key><string>Background</string>
  <key>StandardErrorPath</key><string>$logfile</string>
</dict>
</plist>
EOF
  chown root:wheel "$plist"; chmod 644 "$plist"
  launchctl bootstrap system "$plist"
  sleep 1
  launchctl print system/$label | grep -E "state|pid" | head -3
  ;;
uninstall)
  [[ $EUID -eq 0 ]] || { echo "run with sudo"; exit 1; }
  # bootout sends SIGTERM → the helper restores CHIE/ACLC before exiting.
  launchctl bootout system/$label 2>/dev/null || true
  rm -f "$plist" "$dest"
  echo "helper removed (config kept in /Library/Application Support/Stamina)"
  ;;
log)
  tail -n ${2:-30} $logfile
  ;;
*)
  echo "usage: sudo $0 install <binary> | sudo $0 uninstall | $0 log"; exit 1 ;;
esac
