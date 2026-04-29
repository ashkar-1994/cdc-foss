#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# deploy.sh — Apply selected services locally using native Helm & Kubectl
#
# Usage:
#   ./deploy.sh [--env local|staging] [--dry-run]
# ---------------------------------------------------------------------------
set -euo pipefail

# Ensure Helm and Kubectl can talk to MicroK8s automatically
if command -v microk8s &>/dev/null; then
  mkdir -p ~/.kube
  microk8s config > ~/.kube/config
  export KUBECONFIG=~/.kube/config
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV="local"
DRY_RUN=false

while [[ $# -gt 0 ]]; do
  case $1 in
    --env) ENV="$2"; shift 2 ;;
    --dry-run) DRY_RUN=true; shift ;;
    *) echo "Unknown argument: $1"; exit 1 ;;
  esac
done

CONFIG_FILE="$SCRIPT_DIR/services.${ENV}.yaml"

[[ ! -f "$CONFIG_FILE" ]] && { echo "Config not found: $CONFIG_FILE"; exit 1; }

if ! command -v yq &>/dev/null; then
  echo "Error: 'yq' is required."
  echo "Install: snap install yq  OR  brew install yq"
  exit 1
fi

if ! command -v helm &>/dev/null; then
  echo "Error: 'helm' is required."
  echo "Install: sudo snap install helm --classic"
  exit 1
fi

ENABLED=$(yq '.services[] | select(.enabled == true) | .name' "$CONFIG_FILE")

if [[ -z "$ENABLED" ]]; then
  echo "No services enabled in $CONFIG_FILE"
  exit 0
fi

echo "======================================"
echo " Environment : $ENV"
echo " Dry run     : $DRY_RUN"
echo " Services    :"
echo "$ENABLED" | sed 's/^/   - /'
echo "======================================"
echo ""

HELM_DRY=""
KUBECTL_DRY=""
if [[ "$DRY_RUN" == "true" ]]; then
  HELM_DRY="--dry-run"
  KUBECTL_DRY="--dry-run=client"
fi

while IFS= read -r svc; do
  echo ">>> Deploying: $svc"
  
  if [[ "$svc" == "postgresql-source" ]]; then
    helm upgrade --install postgresql-source oci://ghcr.io/imdineshsandaru/postgresql \
      --version 18.6.2 \
      -f "$SCRIPT_DIR/envs/${ENV}/postgresql-source/values.yaml" \
      -n postgresql-source --create-namespace $HELM_DRY
      
  elif [[ "$svc" == "postgresql-sink" ]]; then
    helm upgrade --install postgresql-sink oci://ghcr.io/imdineshsandaru/postgresql \
      --version 18.6.2 \
      -f "$SCRIPT_DIR/envs/${ENV}/postgresql-sink/values.yaml" \
      -n postgresql-sink --create-namespace $HELM_DRY

  elif [[ "$svc" == "strimzi-operator" ]]; then
    helm repo add strimzi https://strimzi.io/charts/ >/dev/null 2>&1 || true
    helm upgrade --install strimzi-operator strimzi/strimzi-kafka-operator \
      --version 0.51.0 \
      -f "$SCRIPT_DIR/envs/${ENV}/strimzi-operator/values.yaml" \
      -n kafka --create-namespace $HELM_DRY
      
  elif [[ "$svc" == "strimzi-cdc" ]]; then
    kubectl apply -f "$SCRIPT_DIR/manifests/${ENV}/strimzi" $KUBECTL_DRY
    
  else
    echo "WARNING: Unknown service '$svc' — skipping"
  fi
  
done <<< "$ENABLED"

echo ""
echo "Done. All services have been applied natively to the cluster from your local disk!"

