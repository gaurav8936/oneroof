#!/usr/bin/env bash
# LAB-2806 · install (or rotate) the APNs key for roof-relay as Secret oneroof-relay-apns (key.p8, key_id, team_id)
# in oneroof-relay-staging and oneroof-relay-prod on the platform cluster. The relay re-reads it within a minute:
# no restart, no deploy. Argo CD never renders this Secret, so a sync never blanks it. Never prints the key.
#
#   bash relay/scripts/add-apns-key.sh [path/to/AuthKey_<KEYID>.p8] [staging|prod|both]
#   (default: the newest *AuthKey_*.p8 in $ONEROOF_KEY_DIR, the private key folder; both stages)
set -euo pipefail
AA="${ONEROOF_KEY_DIR:?set ONEROOF_KEY_DIR to the private folder that holds AuthKey_*.p8 and kubeconfig-platform.yaml}"; TEAM_ID="${APNS_TEAM_ID:-NP93NS36XB}"
KEY="${1:-$(ls -t "$AA"/*AuthKey_*.p8 2>/dev/null | head -1)}"; STAGES="${2:-both}"
[ -n "$KEY" ] && [ -s "$KEY" ] || { echo "✗ no APNs key (*AuthKey_*.p8) in $AA" >&2; exit 1; }
KEY_ID="$(basename "$KEY" | sed -n 's/.*AuthKey_\([A-Z0-9]\{10\}\)\.p8$/\1/p')"
[ -n "$KEY_ID" ] || { echo "✗ cannot read the 10-character key id from $(basename "$KEY")" >&2; exit 1; }
openssl pkey -in "$KEY" -noout 2>/dev/null || { echo "✗ $(basename "$KEY") is not a PKCS#8 PEM key" >&2; exit 1; }
export KUBECONFIG="${KUBECONFIG:-$AA/kubeconfig-platform.yaml}"
case "$STAGES" in both) STAGES="staging prod";; staging|prod) ;; *) echo "✗ stage: staging|prod|both" >&2; exit 2;; esac
for st in $STAGES; do
  ns="oneroof-relay-$st"
  kubectl get ns "$ns" >/dev/null 2>&1 || { echo "✗ namespace $ns missing (apply oneroof-relay.yaml first)" >&2; exit 1; }
  kubectl -n "$ns" create secret generic oneroof-relay-apns --from-file=key.p8="$KEY" \
    --from-literal=key_id="$KEY_ID" --from-literal=team_id="$TEAM_ID" --dry-run=client -o yaml \
    | kubectl apply -f - >/dev/null
  echo "✓ $ns: Secret oneroof-relay-apns (key id $KEY_ID, team $TEAM_ID); /v1/info shows push:true within ~1 min"
done
