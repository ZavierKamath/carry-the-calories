#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")"
ip=$(tailscale ip -4)
[[ "$ip" == 100.* ]] || exit 1
export CTC_BIND="$ip:3107"
CTC_TOKEN=$(secret-tool lookup service carry-the-calories account phone)
OPENROUTER_API_KEY=$(secret-tool lookup service openrouter project carry-the-calories)
DATABASE_URL=$(secret-tool lookup service carry-the-calories account database)
: "${DATABASE_URL:?Missing database URL}" "${CTC_TOKEN:?Missing device credential}" "${OPENROUTER_API_KEY:?Missing API key}"
export CTC_TOKEN OPENROUTER_API_KEY DATABASE_URL
exec ./target/debug/api
