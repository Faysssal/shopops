#!/usr/bin/env bash
# Mandatory FinOps protocol before closing each Learner Lab session (4h)
kubectl delete svc --all -n retail || true
helm uninstall monitoring -n monitoring || true
kubectl delete pvc --all -n monitoring || true
cd terraform && terraform destroy -auto-approve
