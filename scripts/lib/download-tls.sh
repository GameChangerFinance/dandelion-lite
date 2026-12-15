#!/usr/bin/env bash

# Populate TLS options for the existing download clients.
download_tls_options() {
  local url=$1 check_certificate=true
  download_curl_tls=(--proto '=http,https' --proto-redir '=https')

  case "$url" in
    http://*)
      echo "⚠️ HTTP download: data and credentials can be intercepted. Use only on trusted networks." >&2
      ;;
    https://*) ;;
    *)
      echo "❌ Download URL must start with http:// or https://." >&2
      return 1
      ;;
  esac

  if [[ ${TLS_CHECK_OFF:-false} == true ]]; then
    echo "⚠️ TLS_CHECK_OFF=true: certificate verification is disabled. Use only on trusted networks." >&2
    check_certificate=false
    download_curl_tls=(--proto '=http,https' --proto-redir '=http,https' --insecure)
  fi

  download_aria_tls=(--check-certificate="$check_certificate")
  if [[ $check_certificate == true && $url == https://* ]]; then
    # aria2 has no redirect protocol option. Route HTTP only to a non-listening
    # loopback port so a downgrade fails before reaching the remote server.
    download_aria_tls+=(--http-proxy=http://127.0.0.1:0 --no-proxy=)
  fi
}
