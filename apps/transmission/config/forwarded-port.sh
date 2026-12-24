#!/bin/sh
# Keeps Transmission listening on the port Proton VPN forwards. gluetun writes
# it to a file, empty while the tunnel is down; it changes when the tunnel
# reconnects. A loop, not gluetun's "port is up" command: that one runs once,
# maybe before Transmission answers, and a restarted Transmission is back on
# settings.json's port.
set -u
trap 'exit 0' TERM INT
while :; do
  port=$(cat /forwarded/forwarded_port 2>/dev/null)
  if [ -n "$port" ]; then
    current=$(transmission-remote 127.0.0.1:9091 --session-info 2>/dev/null | sed -n 's/^ *Listen port: *//p')
    if [ -n "$current" ] && [ "$current" != "$port" ]; then
      echo "peer port $current -> $port"
      transmission-remote 127.0.0.1:9091 --port "$port"
    fi
  fi
  sleep 15 &
  wait $!
done
