#!/usr/bin/env bash
# Mandatory FinOps protocol before closing each AWS Academy Learner Lab session (4h)
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
AWS_REGION="${AWS_REGION:-us-east-1}"
INCIDENTS_BUCKET="shopops-incidents-fay13"

echo "[1/5] Removing Kubernetes LoadBalancer services in namespace 'retail'..."
kubectl delete svc --all -n retail --ignore-not-found || true
sleep 15

echo "[2/5] Removing monitoring Helm release and PVCs (if installed)..."
helm uninstall monitoring -n monitoring || true
kubectl delete pvc --all -n monitoring --ignore-not-found || true

echo "[3/5] Emptying and deleting CLI-managed incidents S3 bucket (${INCIDENTS_BUCKET})..."
echo "      (Terraform state bucket 'shopops-tfstate-fay13' is intentionally preserved)"
if aws s3api head-bucket --bucket "${INCIDENTS_BUCKET}" --region "${AWS_REGION}" 2>/dev/null; then
  aws s3 rb "s3://${INCIDENTS_BUCKET}" --force --region "${AWS_REGION}" || true
fi

echo "[4/5] Running Terraform destroy..."
cd "${REPO_ROOT}/terraform"
terraform destroy -auto-approve

echo "[5/5] FinOps teardown complete."