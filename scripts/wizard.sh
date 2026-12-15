#!/bin/bash

# Exit script on ctrl-c
set -e
trap "exit 130" INT

# Load the environment variables
script_dir=$(dirname "$(realpath "${BASH_SOURCE[@]}")")
# Remove the last folder from the path and rename it to KLITE_HOME
KLITE_HOME=$(dirname "$script_dir")

show_splash_screen(){
  # Clear the screen before displaying UI
  clear
  
  combined_layout1=$(gum style --foreground 121 --align center "$(cat ./scripts/.logo_wizard)")

  combined_layout2=$(gum join --horizontal \
    "$(gum style --bold --align center "${NODE_NAME} | ")" \
    "$(gum style --faint --foreground 229 --align center "${NODE_TICKER}")" \
    "$(gum style --faint --foreground 121 --align center " | ${FULL_DOMAIN_NAME}")")

  combined_layout=$(gum join --vertical \
    "$combined_layout1 " \
    "$combined_layout2")
  
  # Display the combined layout with a border
  gum style \
    --border none \
    --border-foreground 121 \
    --margin "1" \
    --padding "1 2" \
    --background black \
    --foreground 121 \
    "$combined_layout"


}

check_env_file() {
  if [ ! -f ".env" ]; then  # Check if .env does not exist
	show_splash_screen
	action=$(gum choose --height 15 --item.foreground 39 --cursor.foreground 121 "Setup a Cardano Mainnet Network Node" "Setup a Cardano Pre-Production Network Node" )
	case "$action" in
		"Setup a Cardano Mainnet Network Node")
			cp .env.example.mainnet .env  # Copy .env.example to .env
			echo ".env file created from .env.example.mainnet ... please inspect the .env file and adjust variables (e.g. network) accordingly"
			read -p "Press key to continue.." -n1 -s

		;;
		"Setup a Cardano Pre-Production Network Node")
			cp .env.example.preprod .env  # Copy .env.example to .env
			echo ".env file created from .env.example.preprod ... please inspect the .env file and adjust variables (e.g. network) accordingly"
			read -p "Press key to continue.." -n1 -s
		;;
	esac
  fi
}

check_env_file

source_env() {
  cd "$KLITE_HOME" || exit
  source .env
}

source_env

update_env_var() {
  local file="$1"
  local var="$2"
  local val="$3"

  if [[ ! -f "$file" ]]; then
    echo "File '$file' does not exist!"
    return 1
  fi

  awk -v var="$var" -v val="$val" '
  BEGIN { updated=0 }
  $0 ~ "^"var"=" {
    print var"="val
    updated=1
    next
  }
  { print }
  END { if (!updated) print var"="val }
  ' "$file" > "${file}.tmp" && mv "${file}.tmp" "$file"
}

show_splash_screen

echo 'When you have other deployments of the same network type. Please input a different project name.'
PROJ_NAME_INPUT=$(gum input --prompt "Project name: " --placeholder "${PROJ_NAME}" --prompt.foreground 99 --cursor.foreground 99 --width 50)
if [[ -n "$PROJ_NAME_INPUT" ]]; then
   update_env_var ".env" "PROJ_NAME" ${PROJ_NAME_INPUT}
   PROJ_NAME=$PROJ_NAME_INPUT
fi

show_splash_screen

echo 'When you have other deployments of the same network type. Please input a different port offset.'
PORT_OFFSET_INPUT=$(gum input --prompt "Port offset: " --placeholder "${PORT_OFFSET}" --prompt.foreground 99 --cursor.foreground 99 --width 50)
if [[ -n "$PORT_OFFSET_INPUT" ]]; then
   update_env_var ".env" "PORT_OFFSET" ${PORT_OFFSET_INPUT}
   PORT_OFFSET=$PORT_OFFSET_INPUT
fi

show_splash_screen

echo 'Please input your node name'
NODE_NAME_INPUT=$(gum input --prompt "Node name: " --placeholder "${NODE_NAME}" --prompt.foreground 99 --cursor.foreground 99 --width 50)
if [[ -n "$NODE_NAME_INPUT" ]]; then
   update_env_var ".env" "NODE_NAME" ${NODE_NAME_INPUT}
   NODE_NAME=$NODE_NAME_INPUT
fi

show_splash_screen

echo 'Please input your node ticker'
NODE_TICKER_INPUT=$(gum input --prompt "Ticker: " --placeholder "${NODE_TICKER}" --prompt.foreground 99 --cursor.foreground 99 --width 50)
if [[ -n "$NODE_TICKER_INPUT" ]]; then
  update_env_var ".env" "NODE_TICKER" ${NODE_TICKER_INPUT}
  NODE_TICKER=${NODE_TICKER_INPUT}
fi

show_splash_screen

echo 'Please input your node treasury cardano address (must be for the same network!)'
NODE_TREASURY_ADDRESS_INPUT=$(gum input --prompt "Ticker: " --placeholder "${NODE_TREASURY_ADDRESS}" --prompt.foreground 99 --cursor.foreground 99 --width 50)
if [[ -n "$NODE_TREASURY_ADDRESS_INPUT" ]]; then
  update_env_var ".env" "NODE_TREASURY_ADDRESS" ${NODE_TREASURY_ADDRESS_INPUT}
  NODE_TREASURY_ADDRESS=${NODE_TREASURY_ADDRESS_INPUT}
fi

show_splash_screen

if gum confirm "Generate new postgres db password?" --default=true --affirmative "Generate" --negative "Skip"; then
    POSTGRES_PASSWORD_GEN=`tr -dc 'A-Za-z0-9' </dev/urandom | fold -w 16 | head -n1`
    update_env_var ".env" "POSTGRES_PASSWORD" ${POSTGRES_PASSWORD_GEN}
fi

show_splash_screen

source_env

echo 'Press enter to use myaddr (default). If you want to use your own domain enter it'
DOMAIN_INPUT=$(gum input --prompt "Domain: " --placeholder "myaddr.io" --prompt.foreground 99 --cursor.foreground 99 --width 50)

FULL_DOMAIN_NAME=${NODE_TICKER}-${PROJ_NAME}.myaddr.io

if [[ $DOMAIN_INPUT ]]; then
    
    DOMAIN=${DOMAIN_INPUT}
else
    DOMAIN='myaddr.io'
    MYADDR_DOMAIN="${NODE_TICKER}-${PROJ_NAME}"
    update_env_var ".env" "MYADDR_DOMAIN" "$MYADDR_DOMAIN"

    show_splash_screen
    echo "Go to the link below and claim this domain: ${NODE_TICKER}-${PROJ_NAME}.myaddr.io"
    echo ""
    echo "${NODE_TICKER}-${PROJ_NAME}"
    echo ""
    echo 'https://myaddr.tools/claim'
    echo 'Copy the token and paste it in the input below'

    MYADDR_TOKEN_INPUT=$(gum input --prompt "MyAddr token: " --placeholder "${MYADDR_TOKEN}" --prompt.foreground 99 --cursor.foreground 99 --width 50) 
    if [[ -n "$MYADDR_TOKEN_INPUT" ]]; then
      update_env_var ".env" "MYADDR_TOKEN" ${MYADDR_TOKEN_INPUT}
      MYADDR_TOKEN=${MYADDR_TOKEN_INPUT}
    fi
fi    
echo ${MYADDR_DOMAIN}

show_splash_screen

TLS_ENABLED=false
ACME_ENABLED=false
if [[ "$DOMAIN" = myaddr.io ]] && gum confirm "Enable automatic SSL using MyAddr DNS-01?" --default=true --affirmative "Enable" --negative "Skip"; then
    if [[ -n "$MYADDR_TOKEN" && -n "$MYADDR_DOMAIN" ]]; then
        TLS_ENABLED=true
        ACME_ENABLED=true
        echo 'HAProxy will issue, renew and apply SSL automatically after deployment. No SSL rotation or challenge port is needed.'
        echo 'TLS_ENABLED=true will use the same HAProxy port. Public APIs still need your selected ingress port to be reachable.'
    else
        echo 'Missing MYADDR_TOKEN or MYADDR_DOMAIN; automatic SSL remains disabled.' >&2
    fi
fi
update_env_var ".env" "TLS_ENABLED" "$TLS_ENABLED"
update_env_var ".env" "ACME_ENABLED" "$ACME_ENABLED"
echo 'Manual/self-signed TLS uses TLS_ENABLED=true with secrets/ssl/server.pem. For plaintext, set TLS_ENABLED=false or leave it empty.'

show_splash_screen

source_env

check_local_port() {
  echo "Checking if port ${HAPROXY_PORT} is listening locally..."
  if ss -tuln | grep -q ":${HAPROXY_PORT}"; then
    echo "✅ Port ${HAPROXY_PORT} is active locally."
  else
    echo "❌ Port ${HAPROXY_PORT} is not active locally."
  fi
}

check_firewall() {
  echo
  echo "Checking firewall rules..."
  if command -v ufw >/dev/null 2>&1; then
    if sudo ufw status | grep -q "${HAPROXY_PORT}"; then
      echo "✅ Firewall already allows port ${HAPROXY_PORT}."
    else
      echo "❌ Port ${HAPROXY_PORT} is blocked by firewall."
      if gum confirm "Open port ${HAPROXY_PORT} using ufw?"; then
        sudo ufw allow ${HAPROXY_PORT}
      fi
    fi
  elif command -v firewall-cmd >/dev/null 2>&1; then
    if sudo firewall-cmd --list-ports | grep -q "${HAPROXY_PORT}"; then
      echo "✅ FirewallD allows port ${HAPROXY_PORT}."
    else
      echo "❌ Port ${HAPROXY_PORT} not open in FirewallD."
      if gum confirm "Open port ${HAPROXY_PORT} using firewall-cmd?"; then
        sudo firewall-cmd --add-port=${HAPROXY_PORT}/tcp --permanent
        sudo firewall-cmd --reload
      fi
    fi
  else
    echo "⚠️ No supported firewall manager found."
  fi
}

check_external_access() {
  echo
  echo "Checking external access to ${MYADDR_DOMAIN}.myaddr.io:${HAPROXY_PORT}..."
  if curl -s --connect-timeout 5 "http://${MYADDR_DOMAIN}.myaddr.io:${HAPROXY_PORT}" >/dev/null; then
    echo "✅ Port ${HAPROXY_PORT} is reachable from outside."
    return 0  # true
  else
    echo "❌ Port ${HAPROXY_PORT} not reachable externally."
    gum style --foreground 99 "You may need to forward port ${HAPROXY_PORT} on your router to this computer."
    gum style --foreground 99 "Typical guide: https://portforward.com"
    return 1  # false
  fi
}

show_splash_screen

if gum confirm "Check if local port: ${HAPROXY_PORT} is active?" --default=true --affirmative "Check port" --negative "Skip"; then
  check_local_port
fi

if gum confirm "Check if firewall port: ${HAPROXY_PORT} is open?" --default=true --affirmative "Check port" --negative "Skip"; then
  check_firewall
fi

if gum confirm "Check dando is reachable on: ${HAPROXY_PORT}?" --default=true --affirmative "Check port" --negative "Skip"; then
  while ! check_external_access; do
    gum confirm "Continue?" --default=true --affirmative "Retry" --negative "Continue";
  done
fi

## Download CSnapshot

download_csnapshot() {
  DB_DATA=$(docker volume inspect ${PROJ_NAME}_node-db | jq -r '.[0].Mountpoint')
  VOLUME_FOLDER="${DB_DATA%/*}"
  # /home/maarten/.local/share/containers/storage/volumes/dandosnap-preprod_node-db/_data

  echo ${VOLUME_FOLDER}

  echo "Network: ${NETWORK}"

  local snapshot_base snapshot_index snapshot_metadata snapshot_file
  source "$script_dir/lib/download-tls.sh" || return 1
  if [[ "$NETWORK" == mainnet ]]; then
    snapshot_base=https://downloads.csnapshots.io/mainnet/
    snapshot_index=mainnet-db-snapshot.json
  else
    snapshot_base=https://downloads.csnapshots.io/testnet/
    snapshot_index=testnet-db-snapshot.json
  fi
  download_tls_options "$snapshot_base" || return 1
  snapshot_metadata=$(curl -q "${download_curl_tls[@]}" -fsSL "$snapshot_base$snapshot_index") || return 1
  snapshot_file=$(jq -er '.[].file_name' <<< "$snapshot_metadata") || return 1
  SNAPSHOT_URL="$snapshot_base$snapshot_file"

  echo "Snapshot URL: ${SNAPSHOT_URL}"
  size=$(curl -q "${download_curl_tls[@]}" -fsSI "$SNAPSHOT_URL" | awk 'BEGIN{IGNORECASE=1} /^content-length:/ {print $2}' | tr -d '\r')
  docker compose down || return 1
  (set -o pipefail; curl -q "${download_curl_tls[@]}" -fsSL "$SNAPSHOT_URL" | pv -s "$size" | zstd -d -c | tar -x -C "${VOLUME_FOLDER}/") || return 1


  cd ${VOLUME_FOLDER} && rm -rf _data 
  cd ${VOLUME_FOLDER} && mv db _data

  cd "$KLITE_HOME" || exit
}

show_splash_screen

if gum confirm "Download Cardano DB Sync bootstrap snapshot? (non-official, community maintained sources)" --default=true --affirmative "Download" --negative "Skip"; then
    download_csnapshot
    docker compose up -d
fi



# clear
